"""Per-user signed Sparkle bridge for an already enrolled Mac.

Install as LocalUpdates/local_update.py alongside the provisioned channel.json,
serve.py and pinned VerifyPublisher. Never put a local feed or identity into the
published bundle. No driver, certificate, key or permission is installed here.
"""
import base64
import hashlib
import json
import os
import plistlib
import re
import shutil
import stat
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parent
BIN = ROOT / 'bin'
APP_NAME = 'NAKU播放器.app'
APP = Path('/Applications') / APP_NAME
PRODUCT = 'com.shenminghao.yingchuan'
CHANNEL = 'com.shenminghao.naku.local-updates.v1'
REMOTE = 'https://raw.githubusercontent.com/NakuTop/NAKU-Player/main/appcast.xml'
ASSETS = 'https://github.com/NakuTop/NAKU-Player/releases/download/'
PRODUCTION_KEY = 'YUEMLwR8yV89ritCwyqyxfmUXnkJ+7CRVPDkrHhAfbk='
NS = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
ET.register_namespace('sparkle', NS[1:-1])


def require(ok, why):
    if not ok:
        raise ValueError(why)


def run(*args, timeout=150):
    # No arguments, response bodies or keychain prompts in the updater log.
    result = subprocess.run(list(map(str, args)), capture_output=True, timeout=timeout)
    if result.returncode:
        raise RuntimeError(Path(args[0]).name + ' failed (' + str(result.returncode) + ')')
    return result.stdout.strip()


def config():
    cfg = json.loads((ROOT / 'channel.json').read_text())
    require(re.fullmatch('[0-9A-F]{40}', cfg['identity']), 'Certificate fingerprint')
    require(re.fullmatch(r'http://127\.0\.0\.1:\d{4,5}/[a-f0-9]{32}/', cfg['url']), 'Local channel')
    require(len(base64.b64decode(cfg['public'], validate=True)) == 32 and
            cfg['public'] != PRODUCTION_KEY, 'Invalid local public key')
    return cfg


def info(app):
    return plistlib.loads((app / 'Contents/Info.plist').read_bytes())


def check_app(app, requirement=None):
    require(not app.is_symlink(), 'Refusing linked app')
    argv = ['/usr/bin/codesign', '--verify', '--strict', '--deep', '--all-architectures']
    if requirement:
        argv.append('-R=' + requirement)
    run(*argv, app)
    p = info(app)
    require(p['CFBundleIdentifier'] == PRODUCT and p['CFBundleExecutable'] == 'NAKUPlayer'
            and p.get('SUVerifyUpdateBeforeExtraction') is True and p.get('SURequireSignedFeed') is True,
            'Unexpected product or update policy')
    return p


def check_audio(app, cfg):
    # Both the bridge and the independent current HAL policy must agree.
    # A missing/stale authorization must never lead to an ad-hoc replacement.
    auth = Path('/Library/Application Support/NAKUAudio/authorization.plist')
    policy = plistlib.loads(auth.read_bytes())['requirement']
    require(isinstance(policy, str) and policy.strip(), 'No active audio authorization')
    run('/usr/bin/codesign', '--verify', '--strict', '-R=' + policy, app)
    with tempfile.TemporaryDirectory() as temp:
        leaf = Path(temp) / 'signer'
        run('/usr/bin/codesign', '-d', '--extract-certificates=' + str(leaf), app)
        # Match the identity reference accepted by codesign, not a new import.
        require(hashlib.sha1(Path(str(leaf)+'0').read_bytes()).hexdigest().upper()
                == cfg['identity'], 'Local identity changed')


def verify_local(app, cfg):
    p = check_app(app, cfg['requirement'])
    check_audio(app, cfg)
    require(p['SUFeedURL'] == cfg['url'] + 'appcast.xml' and p['SUPublicEDKey'] == cfg['public']
            and re.fullmatch('[0-9a-f]{64}', p['NAKUOfficialTreeSHA256']), 'Wrong local channel')
    return p


def verify_publisher(app, build):
    p = check_app(app)
    require(p['SUFeedURL'] == REMOTE and p['SUPublicEDKey'] == PRODUCTION_KEY
            and p['CFBundleVersion'] == str(build), 'Unexpected production baseline')
    return p


def tree_hash(app):
    h = hashlib.sha256()
    for p in sorted(app.rglob('*')):
        mode = p.lstat().st_mode
        m = hashlib.sha256()
        if stat.S_ISLNK(mode):
            m.update(os.fsencode(os.readlink(p)))
        elif stat.S_ISREG(mode):
            with p.open('rb') as stream:
                for chunk in iter(lambda: stream.read(1024 * 1024), b''):
                    m.update(chunk)
        elif not stat.S_ISDIR(mode):
            raise ValueError('Unexpected file type')
        h.update(os.fsencode(p.relative_to(app)) + b'\0' + str(mode).encode() + b'\0' + m.digest())
    return h.hexdigest()


def atomic(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    os.replace(f.name, path)


def fetch(url, dest, limit):
    run('/usr/bin/curl', '-q', '-fsSL', '--proto', '=https', '--proto-redir', '=https',
        '--max-redirs', '6', '--connect-timeout', '10', '--max-time', '200', '--retry', '1',
        '--max-filesize', str(limit), '-o', dest, url, timeout=440)
    require(0 < dest.stat().st_size <= limit, 'Response size')


def read_feed(path):
    run(BIN / 'VerifyPublisher', path)
    items = ET.parse(path).findall('channel/item')
    latest = max(items, key=lambda i: int(i.findtext(NS + 'version')))
    version = latest.findtext(NS + 'shortVersionString')
    build = latest.findtext(NS + 'version')
    require(re.fullmatch(r'\d+\.\d+\.\d+', version) and re.fullmatch('[1-9][0-9]{0,8}', build),
            'Invalid release version')
    return latest


def payload(item, enclosure, dest, get=fetch):
    number = item.findtext(NS + 'version')
    version = item.findtext(NS + 'shortVersionString')
    origin = enclosure.get(NS + 'deltaFrom')
    name = ('NAKUPlayer-' + number + '-' + origin + '.delta' if origin else
            'NAKUPlayer-' + version + '-macOS-universal.zip')
    if not origin and item.findtext(NS+'hardwareRequirements') == 'arm64':
        require(os.uname().machine == 'arm64', 'Incompatible release')
        name = 'NAKUPlayer-' + version + '-macOS-arm64.zip'
    url = ASSETS + 'v' + version + '/' + name
    require(enclosure.get('url') == url, 'Unexpected download origin')
    length = int(enclosure.get('length'))
    require(0 < length < 1024 ** 3, 'Unreasonable archive size')
    get(url, dest, length)
    require(dest.stat().st_size == length, 'Truncated asset')
    run(BIN / 'VerifyPublisher', dest, enclosure.attrib[NS + 'edSignature'])


def restore(item, previous, previous_hash, old, tmp, get=fetch):
    """Apply only to a verified, unaltered publisher copy, never to a signed local install."""
    build, version = item.findtext(NS + 'version'), item.findtext(NS + 'shortVersionString')
    require(int(build) > int(old), 'Rollback or same build')
    delta = next((d for d in item.findall(NS + 'deltas/enclosure')
                  if d.get(NS + 'deltaFrom') == str(old)), None)
    new = tmp / APP_NAME
    if delta is not None and previous.is_dir():
        try:
            verify_publisher(previous, old)
            require(tree_hash(previous) == previous_hash, 'Baseline changed')
            patch = tmp / 'patch.delta'
            payload(item, delta, patch, get)
            run(BIN / 'BinaryDelta', 'apply', previous, new, patch)
            p = verify_publisher(new, build)
            require(p['CFBundleShortVersionString'] == version, 'Delta release mismatch')
            return new, 'delta', patch.stat().st_size
        except (OSError, RuntimeError, ValueError, KeyError, subprocess.SubprocessError) as error:
            print('Delta unavailable:', type(error).__name__, flush=True)
    archive = tmp / 'full.zip'
    payload(item, item.find('enclosure'), archive, get)
    dest = tmp / 'unpacked'
    run('/usr/bin/ditto', '-x', '-k', archive, dest)
    full = dest / APP_NAME
    p = verify_publisher(full, build)
    require(p['CFBundleShortVersionString'] == version, 'Full release mismatch')
    return full, 'full', archive.stat().st_size


def localize(original, out, cfg, digest):
    # The original app is retained byte-for-byte for the next public delta.
    require(tree_hash(original) == digest, 'Publisher copy changed')
    check_app(APP, cfg['requirement'])
    check_audio(APP, cfg)
    run('/usr/bin/ditto', original, out)
    # Carry the optional, already signed decoder only from the authenticated
    # host. It never changes the clean tree used by BinaryDelta.
    codec = Path('Contents/Helpers/ffmpeg')
    if (APP / codec).is_file() and not (out / codec).exists():
        require(not (APP / codec).is_symlink(), 'Unexpected decoder link')
        run('/usr/bin/codesign', '--verify', '--strict', APP / codec)
        run('/usr/bin/ditto', APP / codec, out / codec)
        run('/usr/bin/cmp', APP / codec, out / codec)
    p = info(out)
    p['NAKUOfficialTreeSHA256'] = digest
    p['SUFeedURL'] = cfg['url'] + 'appcast.xml'
    p['SUPublicEDKey'] = cfg['public']
    (out / 'Contents/Info.plist').write_bytes(plistlib.dumps(p, fmt=plistlib.FMT_BINARY))
    run('/usr/bin/codesign', '--force', '--sign', cfg['identity'],
        '--preserve-metadata=entitlements,flags', out)
    verify_local(out, cfg)
    for candidate in (original, APP):
        require(run('/usr/bin/codesign', '-d', '--entitlements', ':-', out) ==
                run('/usr/bin/codesign', '-d', '--entitlements', ':-', candidate),
                'Unexpected entitlement change')


def local_feed(item, cfg, archive, output):
    """Give Sparkle a locally signed, ready-to-install archive. Only the public patch crosses the WAN."""
    signer = [BIN / 'sign_update', '--account', CHANNEL]
    sig = run(*signer, '-p', archive).decode('ascii')
    run(*signer, '--verify', archive, sig)
    xml = ET.Element('rss', version='2.0')
    channel = ET.SubElement(xml, 'channel')
    ET.SubElement(channel, 'title').text = 'NAKU播放器'
    entry = ET.SubElement(channel, 'item')
    for name in ('title', 'pubDate', NS+'version', NS+'shortVersionString',
                 NS+'minimumSystemVersion', NS+'hardwareRequirements', 'description'):
        if item.findtext(name):
            ET.SubElement(entry, name).text = item.findtext(name)
    ET.SubElement(entry, 'enclosure', {
        'url': cfg['url'] + archive.name, 'length': str(archive.stat().st_size),
        'type': 'application/octet-stream', NS + 'edSignature': sig})
    ET.ElementTree(xml).write(output, encoding='utf-8', xml_declaration=True)
    run(*signer, output)
    run(*signer, '--verify', output)


def version_dir(build):
    require(re.fullmatch(r'[1-9]\d{0,8}', str(build)), 'Unexpected version directory')
    return ROOT / 'versions.noindex' / str(build)


def prepare(item, previous, previous_hash, old, tmp, cfg, get=fetch):
    build = item.findtext(NS + 'version')
    target = version_dir(build)
    require(not target.exists(), 'Already prepared')
    new, mode, size = restore(item, previous, previous_hash, old, tmp, get)
    digest = tree_hash(new)
    stage = tmp / 'stage'
    stage.mkdir()
    host = tmp / 'localized' / APP_NAME
    host.parent.mkdir()
    localize(new, host, cfg, digest)
    archive = stage / ('NAKU-' + build + '.zip')
    run('/usr/bin/ditto', '-c', '-k', '--sequesterRsrc', '--keepParent', '--zlibCompressionLevel', '1', host, archive)
    local_feed(item, cfg, archive, stage / 'appcast.xml')
    run('/usr/bin/ditto', '-x', '-k', archive, tmp / 'verify')
    restored = tmp / 'verify' / APP_NAME
    verify_local(restored, cfg)
    require(tree_hash(host) == tree_hash(restored), 'Archive changed during staging')
    new.rename(stage / APP_NAME)
    (stage / 'result.json').write_text(json.dumps(dict(origin=old, build=build, transport=mode, bytes=size)))
    stage.rename(target)
    print('Prepared verified build', build, mode, size, flush=True)


def refresh():
    cfg = config()
    app = verify_local(APP, cfg)
    old = app['CFBundleVersion']
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        tmp = Path(temp)
        xml = tmp / 'production.xml'
        fetch(REMOTE, xml, 4 * 1024 * 1024)
        item = read_feed(xml)
        build = item.findtext(NS + 'version')
        require(int(build) >= int(old), 'Older feed')
        require(int(build) >= int((ROOT/'current').read_text()), 'Stale update')
        require(item.findtext(NS+'hardwareRequirements') in (None, 'arm64'),
                'Incompatible architecture')
        if not version_dir(build).is_dir():
            prepare(item, version_dir(old) / APP_NAME, app['NAKUOfficialTreeSHA256'], old, tmp, cfg)
        require((version_dir(build) / 'appcast.xml').is_file(), 'Missing local feed')
        atomic(ROOT / 'current', build.encode())
        # Only retire our verified, obsolete staging directories after the
        # new release is installed. Keep the last actual rollback, even
        # when the user skipped a build.
        if build != old:
            return build
        prior = [int(d.name) for d in version_dir(old).parent.iterdir()
                 if d.name.isdecimal() and int(d.name) < int(old) and
                 (d / 'result.json').is_file()]
        keep = max(prior, default=0)
        for folder in version_dir(old).parent.iterdir():
            if folder.name.isdecimal() and int(folder.name) < keep and (folder / 'result.json').is_file() and not folder.is_symlink():
                shutil.rmtree(folder)
        return build

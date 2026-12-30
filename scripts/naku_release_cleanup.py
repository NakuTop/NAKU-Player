"""Local NAKU release housekeeping for macOS (Python 3.11+, authenticated gh).
Place config.json alongside this file, e.g.
{"repos":["NakuTop/NAKU-Player"],"projects":["src/naku"],"outputs":["src/naku/outputs"]}
Globs are relative to home. Run without flags for inspection, --apply for cleanup.
Run once after a verified production release. Do not schedule polling. Only local files are touched.
Stable GitHub releases authorize matching old assets. Keep the latest base per
channel. Fetch older bases from GitHub and verify SHA-256 when needed. Rebuildable caches expire separately
after 24 hours of inactivity, including abandoned builds. See last-report.json.
"""
import argparse, fcntl, hashlib, json, os, re, shutil, subprocess, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
HOME = Path.home().resolve()
DAY = 86400

def run(*args):
    return subprocess.check_output(args, text=True, timeout=90, stderr=subprocess.DEVNULL)

def published(rows):
    seen, removable, protected = {}, set(), set()
    for r in sorted(rows, key=lambda x: x.get('published_at') or '', reverse=True):
        if r['draft'] or r['prerelease'] or not r.get('published_at'):
            continue
        for a in r['assets']:
            n = a['name'].lower()
            if not n.startswith(('naku','007naku')) or not n.endswith(('.apk','.zip','.dmg','.delta','.gdiff.gz','.exe')):
                continue
            if a['state'] != 'uploaded' or not a['size']:
                continue
            key = (a['name'], a['size'], a.get('digest'))
            family = re.sub(r'\d+(?:\.\d+)*', '#', n)
            if n.startswith('nakuplayer-') and '-macos-' in n and n.endswith('.zip'):
                family = 'player-mac'
            auxiliary = (n.endswith(('.delta','.gdiff.gz','-source.zip','-delta-setup.exe'))
                         or (n.endswith('.dmg') and n.startswith(('nakuplayer-', 'naku-mini-server-'))))
            if not auxiliary and seen.setdefault(family, r['tag_name']) == r['tag_name']:
                protected.add(key)
            elif a.get('digest'):
                removable.add(key)
    return removable, protected

def safe(p):
    return p.is_relative_to(HOME) and p != HOME and p.resolve()==p and not set(p.relative_to(HOME).parts).intersection({'.git','Downloads','.Trash'}) and not any(x.endswith(('.app','.framework')) for x in p.parts)

def roots(patterns):
    for pattern in patterns:
        for p in HOME.glob(pattern):
            if safe(p) and p.is_dir():
                yield p

def caches(cfg):
    t = HOME/'Library/Caches/NakuPaperBuild/target'
    if safe(t) and (t/'CACHEDIR.TAG').is_file() and (t/'.rustc_info.json').is_file():
        for leaf in ('release/build','debug/build','debug/libagentero_lib.a','debug/libagentero_lib.rlib'):
            yield t/leaf
    for p in roots(cfg['projects']):
        if not (p/'.git').exists() or not safe(p):
            continue
        leaves = []
        if (p/'pubspec.yaml').is_file():
            leaves.extend(('build/test_cache','build/macos','build/app','build/native_assets','build/unit_test_assets','.dart_tool/flutter_build','.dart_tool/hooks_runner'))
        if (p/'Package.swift').is_file():
            leaves.extend(('.build/arm64-apple-macosx/debug','.build/arm64-apple-macosx/release'))
        for leaf in leaves:
            if (p/leaf).is_dir() and not run('git','-C',p,'ls-files','--',leaf) and subprocess.run(['git','-C',p,'check-ignore','-q','--',leaf]).returncode==0:
                yield p/leaf

def packages(cfg):
    old, keep = set(), set()
    for repo in cfg['repos']:
        if not re.fullmatch(r'NakuTop/[\w.-]+', repo):
            raise ValueError('repo')
        a,b = published(json.loads(run('gh','api',f'repos/{repo}/releases?per_page=100')))
        old.update(a)
        keep.update(b)
    eligible = old - keep
    names = {x[0] for x in eligible}
    for p in roots(cfg['outputs']):
        if p.name not in ('dist','outputs'):
            continue
        for base, dirs, files in os.walk(p):
            dirs[:] = [d for d in dirs if not d.startswith('.') and not d.endswith(('.app','.framework','dSYM','bundle'))]
            for name in names.intersection(files):
                f = Path(base)/name
                if safe(f) and f.is_file():
                    with f.open('rb') as stream:
                        digest = 'sha256:'+hashlib.file_digest(stream,'sha256').hexdigest()
                    if (name,f.stat().st_size,digest) in eligible:
                        yield f, digest

def busy():
    return any(Path(x.strip()).name.lower() in {'cargo','rustc','swift','swiftc','swift-frontend','xcodebuild','xcbuildservice','gradle','gradlew','dart','dartvm','flutter','hdiutil','codesign','binarydelta','generate_appcast'} for x in run('ps','-axo','comm=').splitlines())

def idle(p, opened, age=DAY):
    if not safe(p) or not p.exists() or any(f==str(p) or f.startswith(str(p)+'/') for f in opened):
        return False
    if not age:
        return p.is_file()
    cutoff = time.time()-age
    if p.stat().st_mtime >= cutoff:
        return False
    if p.is_dir():
        for item in p.rglob('*'):
            if item.name in {'.git','.env'} or item.suffix.lower() in {'.p12','.key','.jks','.keystore','.mobileprovision'} or item.lstat().st_mtime >= cutoff:
                return False
    return True

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply',action='store_true')
    apply = parser.parse_args().apply
    cfg = json.loads((ROOT/'config.json').read_text())
    report = dict(at=time.time(),apply=apply,items=[],errors=[])
    for group in (packages,caches):
        try:
            candidates = list(group(cfg))
            report[group.__name__] = len(candidates)
            if not candidates:
                continue
            opened = [s[1:] for s in run('lsof','-nP','-Fn','-u',str(os.getuid())).splitlines() if s.startswith('n/')]
            if not opened:
                raise RuntimeError('lsof')
            for candidate in candidates:
                if group is packages:
                    p, expected = candidate
                else:
                    p = candidate
                if idle(p,opened,0 if group is packages else DAY) and not busy() and safe(p):
                    if apply:
                        if group is packages:
                            with p.open('rb') as stream:
                                if 'sha256:'+hashlib.file_digest(stream,'sha256').hexdigest() != expected:
                                    continue
                                if not os.path.samestat(os.fstat(stream.fileno()),p.lstat()):
                                    continue
                                p.unlink()
                        elif p.is_dir():
                            shutil.rmtree(p)
                        else:
                            p.unlink()
                    report['items'].append(str(p.relative_to(HOME)))
        except Exception as e:
            report['errors'].append([group.__name__,type(e).__name__])
    if apply and report['items']:
        history = ROOT/'history.json'
        previous = json.loads(history.read_text()) if history.exists() else []
        temp = ROOT/'history.tmp'
        temp.write_text(json.dumps((previous+[report])[-50:],ensure_ascii=False))
        temp.replace(history)
    tmp = ROOT/'last-report.tmp'
    tmp.write_text(json.dumps(report,ensure_ascii=False,indent=2))
    tmp.replace(ROOT/'last-report.json')
    print(json.dumps(report,ensure_ascii=False))
    return bool(report['errors'])

if __name__=='__main__':
    os.umask(0o077)
    with (ROOT/'run.lock').open('w') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        raise SystemExit(main())

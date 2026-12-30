#!/usr/bin/env python3
"""Exercise the vendored macOS renderer with the packaged mpv and Flutter ABI."""
import argparse
from pathlib import Path
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument('--app', type=Path, default=Path('/Applications/NAKU播放器.app'))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
frameworks = args.app.resolve() / 'Contents/Frameworks'
config = (root / 'macos/Flutter/ephemeral/Flutter-Generated.xcconfig').read_text()
flutter = Path(next(x.split('=', 1)[1] for x in config.splitlines() if x.startswith('FLUTTER_ROOT=')))
engine = flutter / 'bin/cache/artifacts/engine/darwin-x64-release/FlutterMacOS.xcframework/macos-arm64_x86_64'
kit = root / 'third_party/media_kit_video'
mpv = kit / 'common/mpv'
swift = kit / 'macos/media_kit_video/Sources/media_kit_video/plugin'
with tempfile.TemporaryDirectory(prefix='naku-render-') as temp:
    binary = Path(temp) / 'render-test'
    shim = Path(temp) / 'mpv.o'
    subprocess.run(['clang', '-c', str(mpv / 'media_kit_mpv.c'), '-o', str(shim)], check=True)
    subprocess.run([
        'swiftc', '-O', '-swift-version', '5', '-suppress-warnings',
        '-import-objc-header', str(mpv / 'include/media_kit_mpv.h'),
        '-F', str(engine), '-F', str(frameworks), '-framework', 'Mpv', '-framework', 'FlutterMacOS',
        '-Xlinker', '-rpath', '-Xlinker', str(frameworks),
        str(shim), *sorted(map(str, swift.rglob('*.swift'))),
        str(root / 'test/native/macos_video_test.swift'), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), str(frameworks / 'Mpv.framework/Mpv')], cwd=temp,
                   check=True, timeout=45)

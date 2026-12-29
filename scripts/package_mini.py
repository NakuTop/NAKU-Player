#!/usr/bin/env python3
"""Package a prebuilt lib/mini_main.dart release for the Apple Silicon server update channel."""

from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import tempfile

from package_macos import MACH_O_MAGIC
from prepare_mini_ffmpeg import ARCHIVE, SHA256

ROOT = Path(__file__).resolve().parents[1]
DISPLAY_NAME = "NAKU 影音服务器"
IDENTIFIER = "com.nakutop.naku.mini-server"
SERVER = ROOT / "macos/Runner/Mini.entitlements"
INHERIT = ROOT / "macos/OriginalMedia/inherit.plist"
VERSION = "5.0.0"
BUILD = "24"
FEED = "https://raw.githubusercontent.com/NakuTop/NAKU-Player/main/mini-appcast.xml"
DMG_NAME = f"NAKU-Mini-Server-{VERSION}.dmg"


def server_info(original: dict) -> dict:
    """Keep the build's executable name, Flutter loader, icon and minimum OS."""
    if (original.get("CFBundleIdentifier") != "com.shenminghao.yingchuan"
            or original.get("CFBundleExecutable") != "NAKUPlayer"
            or original.get("CFBundleShortVersionString") != VERSION
            or original.get("CFBundleVersion") != BUILD):
        raise ValueError(f"Expected a fresh Mini build with --build-name={VERSION} --build-number={BUILD}")
    remove = {
        "CFBundleURLTypes", "CFBundleDocumentTypes", "UTExportedTypeDeclarations",
        "UTImportedTypeDeclarations", "NSServices", "NSAppleEventsUsageDescription",
        "NSMicrophoneUsageDescription", "NSCameraUsageDescription", "NSAudioCaptureUsageDescription",
    }
    info = {k: v for k, v in original.items() if not k.startswith("SU") and k not in remove}
    info.update(
        CFBundleIdentifier=IDENTIFIER,
        CFBundleName=DISPLAY_NAME,
        CFBundleDisplayName=DISPLAY_NAME,
        NAKUMiniServer=True,
        SUFeedURL=FEED,
        SUPublicEDKey=original["SUPublicEDKey"],
        SUEnableInstallerLauncherService=True,
        SUEnableAutomaticChecks=True,
        SUAutomaticallyUpdate=True,
        SUScheduledCheckInterval=86400,
        SUVerifyUpdateBeforeExtraction=True,
        SURequireSignedFeed=True,
        NSBonjourServices=["_nakuplay._tcp"],
        NSLocalNetworkUsageDescription="发现登录同一 NAS 账号的电视，通过局域网发送影片。",
        LSArchitecturePriority=["arm64"],
        LSRequiresNativeExecution=True,
    )
    return info


def check_ffmpeg(folder: Path) -> None:
    licenses = folder / "licenses"
    for path in (folder / "ffmpeg", licenses / "COPYING.LGPLv2.1", licenses / "LICENSE.md",
                 licenses / "FFmpeg.txt", licenses / "prepare_mini_ffmpeg.py", licenses / ARCHIVE):
        if not path.is_file() or not path.stat().st_size:
            raise ValueError(f"Missing FFmpeg component: {path.name}")
    if hashlib.sha256((licenses / ARCHIVE).read_bytes()).hexdigest() != SHA256:
        raise ValueError("Unexpected FFmpeg source archive")
    subprocess.run(["lipo", folder / "ffmpeg", "-verify_arch", "arm64"], check=True)
    links = subprocess.check_output(["otool", "-L", folder / "ffmpeg"], text=True)
    for line in links.splitlines()[1:]:
        if not line.strip().startswith(("/System/Library/", "/usr/lib/")):
            raise ValueError(f"FFmpeg requires a non-system library: {line.strip()}")


def check_search(contents: Path) -> None:
    """Xcode must embed the pinned one-shot search helper and MIT notice."""
    helper = contents / "Helpers/NakuPanSearch"
    notice = contents / "Resources/OriginalMedia/PanSou-MIT.txt"
    if helper.is_symlink() or not helper.is_file() or not os.access(helper, os.X_OK):
        raise ValueError("Missing executable NakuPanSearch. Rebuild the original media target")
    if notice.is_symlink() or not notice.is_file() or not notice.stat().st_size:
        raise ValueError("Missing PanSou MIT notice")
    text = notice.read_text(encoding="utf-8")
    if "MIT License" not in text or "fish2018" not in text or "Permission is hereby granted" not in text:
        raise ValueError("Invalid PanSou MIT notice")
    subprocess.run(["lipo", helper, "-verify_arch", "arm64"], check=True)


def ensure_arm64(app: Path) -> None:
    """Check all Mach-O slices including Flutter AOT code without executable mode."""
    for path in app.rglob("*"):
        if path.is_symlink():
            if not path.resolve().is_relative_to(app):
                raise ValueError(f"Symlink outside staging app: {path}")
            continue
        if not path.is_file():
            continue
        with path.open("rb") as stream:
            if stream.read(4) not in MACH_O_MAGIC:
                continue
        arches = subprocess.check_output(["lipo", "-archs", path], text=True).split()
        if "arm64" in arches and len(arches) > 1:
            # Some ditto versions leave dylibs without the executable bit untouched.
            thin = path.with_name(path.name + ".arm64")
            subprocess.run(["lipo", path, "-thin", "arm64", "-output", thin], check=True)
            thin.chmod(path.stat().st_mode & 0o777)
            thin.replace(path)
            arches = subprocess.check_output(["lipo", "-archs", path], text=True).split()
        if arches != ["arm64"]:
            raise ValueError(f"Unexpected architecture: {path.relative_to(app)}")


def sign(path: Path, entitlements: Path) -> None:
    subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none",
                    "--entitlements", entitlements, path], check=True)
    actual = subprocess.check_output(["codesign", "-d", "--xml", "--entitlements", "-", path])
    if plistlib.loads(actual) != plistlib.loads(entitlements.read_bytes()):
        raise ValueError(f"Unexpected entitlements: {path.name}")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", path], check=True)


def stage_app(source: Path, ffmpeg: Path, stage: Path) -> None:
    info = server_info(plistlib.loads((source / "Contents/Info.plist").read_bytes()))
    check_ffmpeg(ffmpeg)
    app = stage / f"{DISPLAY_NAME}.app"
    # Keep the original release and all nested signatures intact. Thin the copy only.
    copy = ["ditto", "--arch", "arm64", "--norsrc", "--noextattr", "--noacl"]
    subprocess.run([*copy, source, app], check=True)
    contents = app / "Contents"
    resources = contents / "Resources"
    helper = contents / "Helpers/ffmpeg"
    media = resources / "FFmpeg"
    media.mkdir()
    subprocess.run([*copy, ffmpeg / "ffmpeg", helper], check=True)
    subprocess.run([*copy, ffmpeg / "licenses", media / "licenses"], check=True)
    check_search(contents)
    ensure_arm64(app)
    # Guard against accidentally redistributing the full player with a server name.
    aot = contents / "Frameworks/App.framework/App"
    payload = aot.read_bytes()
    if b"naku/mini-discovery" not in payload or b"mini_quark.json" not in payload:
        raise ValueError("Missing Mini entry point or Quark support. Rebuild with --target lib/mini_main.dart")
    executable = contents / "MacOS" / info["CFBundleExecutable"]
    if b"NakuMiniDiscovery" not in executable.read_bytes():
        raise ValueError("Missing native Mini isolation. Rebuild the macOS Runner")
    for name in ("LICENSE", "Source.txt"):
        if not (resources / "OriginalMedia" / name).stat().st_size:
            raise ValueError(f"Missing TorrServer {name}")
    for name in ("NAKUAudio.pkg", "NAKUAudioAuthorization.pkg"):
        (resources / name).unlink(missing_ok=True)
    (contents / "Info.plist").write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
    helper.chmod(0o755)
    # Never blanket-sign the bundle with --deep: each task inherits the app sandbox.
    for binary in (contents / "Helpers/NakuOriginalHost", contents / "Helpers/TorrServer",
                   contents / "Helpers/NakuPanSearch", helper):
        if not os.access(binary, os.X_OK):
            raise ValueError(f"Missing executable: {binary}")
        sign(binary, INHERIT)
    sign(app, SERVER)
    (stage / "Applications").symlink_to("/Applications")


def package(source: Path, ffmpeg: Path, output: Path) -> Path:
    if source.suffix != ".app" or output.is_relative_to(source) or output.is_relative_to(ffmpeg):
        raise ValueError("Use a built .app and a separate output directory")
    output.mkdir(parents=True, exist_ok=True)
    target = output / DMG_NAME
    if target.exists():
        raise FileExistsError(f"Choose another --output-dir to avoid replacing {target}")
    with tempfile.TemporaryDirectory(prefix=".naku-mini-", dir=output) as tmp:
        work = Path(tmp)
        stage = work / "install"
        stage.mkdir()
        stage_app(source, ffmpeg, stage)
        dmg = work / DMG_NAME
        subprocess.run(["hdiutil", "create", "-volname", DISPLAY_NAME, "-srcfolder", stage,
                        "-format", "UDZO", "-fs", "HFS+", dmg], check=True)
        subprocess.run(["hdiutil", "verify", dmg], check=True)
        dmg.rename(target)
    return target


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--ffmpeg-dir", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, default=ROOT / "build/mini")
    args = parser.parse_args()
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        parser.error("Run on an Apple Silicon Mac")
    for tool in ("ditto", "codesign", "otool", "lipo", "hdiutil"):
        if not shutil.which(tool):
            parser.error(f"Required tool unavailable: {tool}")
    target = package(args.app.resolve(), args.ffmpeg_dir.resolve(), args.output_dir.resolve())
    print(f"{target}\nSHA-256  {hashlib.sha256(target.read_bytes()).hexdigest()}")


if __name__ == "__main__":
    main()

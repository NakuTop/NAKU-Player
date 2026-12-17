#!/usr/bin/env python3
"""Build the standalone Apple Silicon FFmpeg helper and its source bundle."""

import argparse
import hashlib
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

VERSION = "9.1"
ARCHIVE = f"ffmpeg-{VERSION}.tar.xz"
URL = f"https://ffmpeg.org/releases/{ARCHIVE}"
SHA256 = "1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433"
FLAGS = [
    "--cc=clang",
    "--arch=arm64",
    "--disable-debug",
    "--disable-doc",
    "--disable-ffplay",
    "--disable-ffprobe",
    "--disable-avdevice",
    "--disable-autodetect",
    "--disable-everything",
    "--enable-ffmpeg",
    "--enable-zlib",
    "--enable-videotoolbox",
    "--enable-audiotoolbox",
    "--enable-protocol=file,http,tcp,pipe",
    "--enable-demuxer=matroska,mov,mpegts,mpegvideo,hevc,h264",
    "--enable-muxer=hls,mp4,mov,mpegts,null",
    "--enable-decoder=h264,hevc,av1,vp9,mpeg2video,aac,aac_latm,ac3,eac3,truehd,mlp,dca,flac,opus,vorbis,mp3,mp2,alac,pcm_s16le,pcm_s24le,pcm_bluray",
    "--enable-encoder=h264_videotoolbox,hevc_videotoolbox,aac",
    "--enable-hwaccel=h264_videotoolbox,hevc_videotoolbox,av1_videotoolbox,vp9_videotoolbox",
    "--enable-parser=h264,hevc,av1,vp9,mpegvideo,aac,aac_latm,ac3,mlp,dca,flac,opus,vorbis,mpegaudio",
    "--enable-bsf=h264_mp4toannexb,hevc_mp4toannexb,aac_adtstoasc,extract_extradata,av1_frame_merge,vp9_superframe",
    "--enable-filter=scale,format,aresample,aformat,asetpts,setpts,atrim,trim,transpose,hflip,vflip,null,anull,fps,setsar",
    "--extra-cflags=-mmacosx-version-min=13.0",
    "--extra-ldflags=-mmacosx-version-min=13.0"
]


def package(source, archive, output):
    executable = source / "ffmpeg"
    deps = subprocess.check_output(["otool", "-L", executable], text=True)
    for line in deps.splitlines()[1:]:
        if not line.strip().startswith(("/System/Library/", "/usr/lib/")):
            raise RuntimeError(f"Non-system library: {line}")
    subprocess.run(["lipo", executable, "-verify_arch", "arm64"], check=True)
    license_info = subprocess.check_output(
        [executable, "-hide_banner", "-L"], text=True, stderr=subprocess.STDOUT
    )
    if "GNU Lesser General Public License" not in " ".join(license_info.split()):
        raise RuntimeError("Unexpected FFmpeg license")
    licenses = output / "licenses"
    licenses.mkdir(parents=True, exist_ok=True)
    for name in ("COPYING.LGPLv2.1", "LICENSE.md"):
        shutil.copyfile(source / name, licenses / name)
    shutil.copyfile(archive, licenses / ARCHIVE)
    shutil.copyfile(__file__, licenses / "prepare_mini_ffmpeg.py")
    (licenses / "FFmpeg.txt").write_text(
        f"NAKU Mini uses the separate FFmpeg {VERSION} executable.\n"
        "Copyright the FFmpeg developers. Licensed under LGPL 2.1 or later.\n"
        "The unmodified corresponding source, license, and build script are included here.\n"
        f"Source: {URL}\nSHA-256: {SHA256}\n"
        "Rebuild on Apple Silicon with Xcode Command Line Tools and Python 3:\n"
        f"python3 prepare_mini_ffmpeg.py --archive {ARCHIVE} --output dist\n"
        "The external helper can be replaced by the user.\n\n" + license_info,
        encoding="utf-8",
    )
    shutil.copyfile(executable, output / "ffmpeg")
    (output / "ffmpeg").chmod(0o755)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--archive", type=Path, help="Use a verified local source archive offline")
    parser.add_argument("--jobs", type=int, default=6)
    args = parser.parse_args()
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        parser.error("Run on an Apple Silicon Mac without Rosetta")
    if args.jobs < 1:
        parser.error("A positive job count is required")
    with tempfile.TemporaryDirectory(prefix="naku-ffmpeg-") as path:
        build = Path(path)
        archive = build / ARCHIVE
        if args.archive:
            shutil.copyfile(args.archive, archive)
        else:
            subprocess.run(
                ["/usr/bin/curl", "-qfsSL", "--proto", "=https", "--max-time", "180",
                 "--retry", "2", "-o", archive, URL], check=True,
            )
        if hashlib.sha256(archive.read_bytes()).hexdigest() != SHA256:
            raise RuntimeError("FFmpeg source archive failed SHA-256 verification")
        subprocess.run(["/usr/bin/tar", "-xJf", archive], cwd=build, check=True)
        source = build / f"ffmpeg-{VERSION}"
        env = dict(os.environ, MACOSX_DEPLOYMENT_TARGET="13.0")
        subprocess.run(["./configure", *FLAGS], env=env, cwd=source, check=True)
        subprocess.run(["make", f"-j{args.jobs}", "ffmpeg"], env=env, cwd=source, check=True)
        package(source, archive, args.output)


if __name__ == "__main__":
    main()

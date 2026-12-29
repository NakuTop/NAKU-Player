"""Build the offline, Apple silicon bridge from Mini 1.1.12 to 5.0.0."""
import argparse
import hashlib
from pathlib import Path
import plistlib
import re
import shutil
import subprocess as sp
import tempfile

def identity(bundle):
    sp.run(["codesign", "--verify", "--deep", "--strict", bundle], check=True)
    output = sp.check_output(["codesign", "-dv", "--verbose=4", bundle], stderr=sp.STDOUT)
    return re.search(rb"CandidateCDHashFull sha256=([0-9a-f]{64})", output)[1].decode()

def package(old, new, delta, binary, output):
    main = Path(__file__).resolve().parents[1] / "macos/MiniUpgrade/main.swift"
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        image = work / "image"
        app = image / "NAKU 服务器差分升级.app"
        contents = app / "Contents"
        for folder in ("Helpers", "MacOS", "Resources"):
            (contents / folder).mkdir(parents=True)
        (contents / "Info.plist").write_bytes(plistlib.dumps(dict(
            CFBundleIdentifier="com.nakutop.naku.mini-upgrade",
            CFBundleName="NAKU 服务器差分升级", CFBundleVersion="1",
            CFBundleShortVersionString="5.0.0", CFBundleExecutable="Upgrade",
            CFBundlePackageType="APPL", LSMinimumSystemVersion="13.0",
            NSHighResolutionCapable=True)))
        constants = work / "pins.swift"
        constants.write_text(f'let previousIdentity = "{identity(old)}"\n'
                             f'let releaseIdentity = "{identity(new)}"\n'
                             f'let patchSHA = "{hashlib.sha256(delta.read_bytes()).hexdigest()}"\n')
        helper = contents / "Helpers/BinaryDelta"
        exe = contents / "MacOS/Upgrade"
        sp.run(["lipo", binary, "-thin", "arm64", "-output", helper], check=True)
        sp.run(["codesign", "-fs", "-", helper], check=True)
        shutil.copyfile(binary.parent.parent / "LICENSE", contents / "Resources/Sparkle-LICENSE")
        shutil.copyfile(delta, contents / "Resources/mini.delta")
        swift = ["xcrun", "swiftc", "-O", "-target", "arm64-apple-macos13", main, constants, "-o", exe]
        sp.run(swift + ["-D", "NAKU_FIXTURE"], check=True)
        sample = work / "test.app"
        sp.run(["ditto", old, sample], check=True)
        sp.run([exe, sample], check=True)
        assert identity(sample) == identity(new)
        sp.run(swift, check=True)
        sp.run(["codesign", "-fs", "-", app], check=True)
        identity(app)
        sp.run(["hdiutil", "create", "-format", "UDZO", "-volname", "NAKU Mini 5.0.0",
                "-srcfolder", image, output], check=True)
        sp.run(["hdiutil", "verify", output], check=True)

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("old", "new", "delta", "binary", "output"):
        parser.add_argument(name, type=Path)
    package(**vars(parser.parse_args()))

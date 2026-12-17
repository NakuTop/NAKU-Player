#!/usr/bin/env python3
"""Exercise the actual NAS reader and Bonjour delegates with no LAN or Keychain access."""
from pathlib import Path
import subprocess
import sys
import tempfile


def main():
    if sys.platform != "darwin":
        raise SystemExit("Native Mini server fixtures require macOS and swiftc.")
    root = Path(__file__).resolve().parents[1]
    runner = root / "macos/Runner"
    nas = (runner / "NakuNASMovies.swift").read_text()
    window = (runner / "MainFlutterWindow.swift").read_text()
    with tempfile.TemporaryDirectory(prefix="naku-mini-native-") as temp:
        path = Path(temp) / "MiniCore.swift"
        core = nas.replace("import FlutterMacOS", "").split("final class NakuNASMovies", 1)[0]
        path.write_text(core + "\n" + window[window.index("final class NakuMiniDiscovery:"):])
        binary = Path(temp) / "mini-fixtures"
        subprocess.run([
            "swiftc", str(path), str(runner / "NakuNASQR.swift"),
            str(root / "test/native/mini_discovery_test.swift"), "-o", str(binary),
        ], check=True)
        subprocess.run([str(binary)], check=True, timeout=15)


if __name__ == "__main__":
    main()

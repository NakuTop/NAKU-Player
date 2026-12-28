#!/bin/sh
# CocoaPods strips the outer framework but not Sparkle's nested executables.
# Work only on the embedded copy, before Xcode seals the application.
set -eu
[ "${ARCHS:-}" = arm64 ] || { echo 'NAKU macOS requires ARCHS=arm64' >&2; exit 1; }
app=$(cd -P "${TARGET_BUILD_DIR:?}/${WRAPPER_NAME:?}" && pwd -P)
framework="$app/Contents/Frameworks/Sparkle.framework"
root=$(cd -P "$framework/Versions/Current" && pwd -P)
case "$root" in
  "$framework"/Versions/*) ;;
  *) echo 'Unexpected embedded Sparkle path' >&2; exit 1 ;;
esac
for tool in Autoupdate Updater.app/Contents/MacOS/Updater \
    XPCServices/Downloader.xpc/Contents/MacOS/Downloader \
    XPCServices/Installer.xpc/Contents/MacOS/Installer; do
  binary="$root/$tool"
  test -f "$binary" && test ! -L "$binary" || exit 1
  if [ "$(xcrun lipo -archs "$binary")" != arm64 ]; then
    xcrun lipo "$binary" -thin arm64 -output "$binary"
  fi
  codesign --verify --strict "$binary"
done
codesign --verify --deep --strict "$framework"

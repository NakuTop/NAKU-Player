#!/bin/sh
set -eu
app=${1:?path to built NAKUPlayer.app}
cache=${2:?path to build cache}
identity=${NAKU_LOCAL_SIGN_IDENTITY:--}
here=$(cd "$(dirname "$0")" && pwd)
version=MatriX.151
mkdir -p "$cache" "$app/Contents/Helpers" "$app/Contents/Resources/OriginalMedia"
# Release packages serve both Intel and Apple Silicon, independently of the build host.
architectures=${ARCHS:-"arm64 x86_64"}
set --
for architecture in $architectures; do
  case "$architecture" in
    arm64) arch=arm64; digest=3f82946fde29082da4a509f2331b7c1227f8920898318bf361ed06f2a7b370c1 ;;
    x86_64) arch=amd64; digest=299d7367f51d9f37510413df411c040ee970f32dd1a70dd8d87878c24938830e ;;
    *) echo "Unsupported macOS CPU $architecture" >&2; exit 2 ;;
  esac
  artifact="$cache/TorrServer-$version-$arch"
  verify() { [ -f "$1" ] && [ "$(shasum -a 256 "$1" | cut -d ' ' -f 1)" = "$digest" ]; }
  if ! verify "$artifact"; then
    tmp=$(mktemp "$cache/.engine.XXXXXXXX")
    trap 'rm -f "$tmp"' EXIT
    /usr/bin/curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 2 --max-time 120 \
      "https://github.com/YouROK/TorrServer/releases/download/$version/TorrServer-darwin-$arch" -o "$tmp"
    verify "$tmp"
    mv "$tmp" "$artifact"
    trap - EXIT
  fi
  set -- "$@" "$artifact"
done
out="$app/Contents/Helpers"
if [ "$#" -eq 1 ]; then install -m 755 "$1" "$out/TorrServer"; else xcrun lipo -create "$@" -output "$out/TorrServer"; fi
chmod 755 "$out/TorrServer"
set --
for architecture in $architectures; do set -- "$@" -arch "$architecture"; done
xcrun clang "$@" -Wall -Wextra -Werror -Os -mmacosx-version-min=12.0 "$here/supervisor.c" -o "$out/NakuOriginalHost"
for binary in TorrServer NakuOriginalHost; do
    codesign --force --sign "$identity" --entitlements "$here/inherit.plist" "$app/Contents/Helpers/$binary"
done
cp "$here/LICENSE-TorrServer" "$app/Contents/Resources/OriginalMedia/LICENSE"
echo "TorrServer $version — https://github.com/YouROK/TorrServer/tree/$version" > "$app/Contents/Resources/OriginalMedia/Source.txt"
"$here/pansou/build.sh" "$out/NakuPanSearch" "$cache" "$architectures"
codesign --force --sign "$identity" --entitlements "$here/inherit.plist" "$out/NakuPanSearch"

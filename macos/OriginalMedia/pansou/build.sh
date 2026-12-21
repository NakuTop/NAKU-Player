#!/bin/sh
# Native one-shot PanSou worker. Keep the pinned upstream tree outside the app.
set -eu
dest=$1
cache=$2/pansou
archs=$3
here=$(cd "$(dirname "$0")" && pwd)
rev=221665fb2c9279f22af4684ea2d8c0c331eac1cc
sha=f1476c92c7dc9a5bc04836ef36d48993bdea93e37a2032823f1fc08ee533d3fa
mkdir -p "$cache"
cache=$(cd "$cache" && pwd)
archive=$cache/$rev.tar.gz
if [ ! -f "$archive" ]; then
  curl -fsSL --proto '=https' --proto-redir '=https' --max-time 90 --retry 2 \
    "https://codeload.github.com/fish2018/pansou/tar.gz/$rev" -o "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
[ "$(shasum -a 256 "$archive"|cut -d ' ' -f1)" = "$sha" ] || { echo 'PanSou archive integrity error' >&2; exit 1; }
src=$cache/pansou-$rev
if [ ! -f "$src/go.sum" ]; then tar -xzf "$archive" -C "$cache"; fi
export GOTOOLCHAIN=go1.25.5 GOWORK=off CGO_ENABLED=0 GOOS=darwin
# Xcode often runs without a Homebrew PATH. Bootstrap a pinned compiler
# in the build cache only on a cache miss. Never modify the system Go.
prepare_go() {
  if [ -n "${NAKU_GO:-}" ] || command -v go >/dev/null 2>&1; then return; fi
  case "$(uname -m)" in
    arm64) host=arm64; sum=bed8ebe824e3d3b27e8471d1307f803fc6ab8e1d0eb7a4ae196979bd9b801dd3 ;;
    x86_64) host=amd64; sum=b69d51bce599e5381a94ce15263ae644ec84667a5ce23d58dc2e63e2c12a9f56 ;;
    *) exit 2 ;;
  esac
  dir="$cache/go1.25.5-$host"
  if [ ! -x "$dir/go/bin/go" ]; then
    tmp=$(mktemp -d "$cache/.go.XXXXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    curl -fsSL --proto '=https' --proto-redir '=https' --max-time 180 --retry 2       "https://go.dev/dl/go1.25.5.darwin-$host.tar.gz" -o "$tmp/archive"
    [ "$(shasum -a 256 "$tmp/archive"|cut -d ' ' -f1)" = "$sum" ] || exit 1
    tar -xzf "$tmp/archive" -C "$tmp"
    rm "$tmp/archive"
    mv "$tmp" "$dir"
    trap - EXIT
  fi
  NAKU_GO="$dir/go/bin/go"
}
set --
for architecture in $archs; do
  case "$architecture" in
    arm64) arch=arm64 ;;
    x86_64) arch=amd64 ;;
    *) exit 2 ;;
  esac
  artifact="$cache/$arch-$(cat "$here/main.go" "$here/build.sh"|shasum -a 256|cut -d ' ' -f1)"
  if [ ! -x "$artifact" ]; then
    prepare_go
    (cd "$src" && GOARCH="$arch" "${NAKU_GO:-go}" build -mod=readonly -trimpath -ldflags="-s -w" -o "$artifact" "$here/main.go")
  fi
  set -- "$@" "$artifact"
done
if [ "$#" -eq 1 ]; then install -m 755 "$1" "$dest"; else xcrun lipo -create "$@" -output "$dest"; fi
chmod 755 "$dest"
cp "$src/LICENSE" "$(dirname "$dest")/../Resources/OriginalMedia/PanSou-MIT.txt"

#!/bin/sh
# Optional codec helper for a private arm64 Mac preview, before final signing.
# Supply an already installed, trusted standalone FFmpeg build. No downloads.
set -eu
app=${1:?NAKU preview application required}
ffmpeg=${NAKU_CLASSIC_FFMPEG:?Specify an installed FFmpeg executable}
[ -x "$ffmpeg" ]
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" = com.shenminghao.yingchuan ]
lipo "$ffmpeg" -verify_arch arm64
"$ffmpeg" -hide_banner -decoders 2>/dev/null | grep -q ' rv40 '
"$ffmpeg" -hide_banner -encoders 2>/dev/null | grep -q ' libx264 '
"$ffmpeg" -hide_banner -encoders 2>/dev/null | grep -q ' aac '
helper="$app/Contents/Helpers/ffmpeg"
mkdir -p "$app/Contents/Helpers"
/usr/bin/ditto --arch arm64 --norsrc --noextattr --noacl "$ffmpeg" "$helper"
[ "$(lipo -archs "$helper")" = arm64 ]
"$ffmpeg" -L > "$app/Contents/Resources/FFmpeg-license.txt" 2>&1
codesign --force --sign "${NAKU_LOCAL_SIGN_IDENTITY:--}" --timestamp=none --entitlements "$(dirname "$0")/OriginalMedia/inherit.plist" "$helper"
codesign --verify --strict "$helper"

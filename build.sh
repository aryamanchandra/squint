#!/bin/bash
# Builds build/Squint.app for Apple silicon and Intel.
#   ./build.sh           build only
#   ./build.sh install   also copies it to /Applications and reopens it
# Signed with your Apple Development certificate if there is one. Without it, macOS forgets the
# screen recording permission after every build. Set SIGN_IDENTITY to use another.
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Squint.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macosx15.0" *.swift -o "build/Squint-$arch" &
  pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
lipo -create build/Squint-{arm64,x86_64} -output "$APP/Contents/MacOS/Squint"
rm build/Squint-{arm64,x86_64}
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
if [ -z "${SIGN_IDENTITY:-}" ]; then
  SIGN_IDENTITY=-
  if security find-identity -v -p codesigning | grep -q "Apple Development"; then SIGN_IDENTITY="Apple Development"; fi
fi
SIGN=(--force --options runtime --sign "$SIGN_IDENTITY")
[ "$SIGN_IDENTITY" = - ] || SIGN+=(--timestamp)
codesign "${SIGN[@]}" "$APP"
echo "Built $APP"

if [ "${1:-}" = install ]; then
  pkill -x Squint && sleep 1 || true
  rm -rf /Applications/Squint.app
  ditto "$APP" /Applications/Squint.app
  open /Applications/Squint.app
  echo "Installed /Applications/Squint.app"
fi

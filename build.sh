#!/bin/sh
# Builds build/Clipshelf.app. Pass --install to copy it to /Applications.
# UNIVERSAL=1 builds for Apple silicon and Intel; SIGN_IDENTITY=- signs ad hoc.
set -eu
cd "$(dirname "$0")"
ARCHS=""
[ "${UNIVERSAL:-}" = "1" ] && ARCHS="--arch arm64 --arch x86_64"
swift build -c release $ARCHS
APP=build/Clipshelf.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release $ARCHS --show-bin-path)/Clipshelf" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# A stable identity keeps the Accessibility grant across rebuilds; ad-hoc ("-") resets it every build.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -p codesigning -v | awk -F'"' '/Apple Development/ {print $2; exit}')}"
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP"
echo "Built $APP"
if [ "${1:-}" = "--install" ]; then
    pkill -x Clipshelf 2>/dev/null || true
    rm -rf /Applications/Clipshelf.app
    cp -R "$APP" /Applications/
    echo "Installed /Applications/Clipshelf.app"
fi

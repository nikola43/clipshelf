#!/bin/sh
# Builds a universal, ad-hoc signed Clipshelf.app, zips it and publishes a GitHub release.
# Usage: scripts/release.sh 1.0.0
set -eu
cd "$(dirname "$0")/.."
VERSION="$1"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Resources/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git rev-list --count HEAD)" Resources/Info.plist
swift test
UNIVERSAL=1 SIGN_IDENTITY=- ./build.sh
ZIP="build/Clipshelf-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent build/Clipshelf.app "$ZIP"
shasum -a 256 "$ZIP"
git commit -qm "Release $VERSION" Resources/Info.plist || true
git push -q
gh release create "v$VERSION" "$ZIP" --title "Clipshelf $VERSION" --notes-file "${NOTES:-/dev/null}"

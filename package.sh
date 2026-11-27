#!/bin/bash
# Usage: ./package.sh
# Builds a universal (Apple silicon + Intel) Dockfold.app and packages it for
# distribution as:
#   dist/Dockfold.dmg   disk image with a shortcut to /Applications
#   dist/Dockfold.zip   zipped app, handy for GitHub Releases
# File names carry no version, so the "latest release" download links never change.
set -euo pipefail
cd "$(dirname "$0")"

UNIVERSAL=1 ./build.sh "Dockfold"
APP="build/Dockfold.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")

rm -rf dist
mkdir -p dist

# ZIP (ditto keeps the bundle's metadata and signature intact)
ditto -c -k --keepParent "$APP" "dist/Dockfold.zip"

# DMG with the app and an /Applications shortcut to drag it onto
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Dockfold" -srcfolder "$STAGE" -ov -format UDZO \
  "dist/Dockfold.dmg" >/dev/null
rm -rf "$STAGE"

# Checksums to paste into the release notes
( cd dist && shasum -a 256 Dockfold.dmg Dockfold.zip > SHA256SUMS.txt )

echo "✓ dist/Dockfold.dmg  (version $VERSION)"
echo "✓ dist/Dockfold.zip"
echo "✓ dist/SHA256SUMS.txt"

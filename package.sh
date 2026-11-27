#!/bin/bash
# Usage: ./package.sh
# Builds a universal (Apple silicon + Intel) Dockfold.app and packages it for
# distribution as:
#   dist/Dockfold-<version>.dmg   disk image with a shortcut to /Applications
#   dist/Dockfold-<version>.zip   zipped app, handy for GitHub Releases
set -euo pipefail
cd "$(dirname "$0")"

UNIVERSAL=1 ./build.sh "Dockfold"
APP="build/Dockfold.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")

rm -rf dist
mkdir -p dist

# ZIP (ditto keeps the bundle's metadata and signature intact)
ditto -c -k --keepParent "$APP" "dist/Dockfold-$VERSION.zip"

# DMG with the app and an /Applications shortcut to drag it onto
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Dockfold $VERSION" -srcfolder "$STAGE" -ov -format UDZO \
  "dist/Dockfold-$VERSION.dmg" >/dev/null
rm -rf "$STAGE"

# Checksums to paste into the release notes
( cd dist && shasum -a 256 "Dockfold-$VERSION.dmg" "Dockfold-$VERSION.zip" > SHA256SUMS.txt )

echo "✓ dist/Dockfold-$VERSION.dmg"
echo "✓ dist/Dockfold-$VERSION.zip"
echo "✓ dist/SHA256SUMS.txt"

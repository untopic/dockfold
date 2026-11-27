#!/bin/bash
# Usage: ./build.sh ["App name"]   (default: "Dockfold")
# Creates build/<Name>.app.
#
# Optional environment variables:
#   UNIVERSAL=1        build for Apple silicon and Intel (used by package.sh)
#   CREATOR="…"        creator shown in Settings (default: Untopic.com)
#   CREATOR_URL="…"    link opened when clicking the creator (default: https://untopic.com)
set -euo pipefail
cd "$(dirname "$0")"

VERSION="1.0"      # visible version (CFBundleShortVersionString)
BUILD="1"          # build number (CFBundleVersion)

NAME="${1:-Dockfold}"
SLUG=$(echo "$NAME" | iconv -f utf8 -t ascii//TRANSLIT | tr -cs '[:alnum:]' '-' | tr '[:upper:]' '[:lower:]' | sed 's/^-//;s/-$//')
BUNDLE_ID="com.untopic.$SLUG"
APP="build/$NAME.app"

if [ "${UNIVERSAL:-0}" = "1" ]; then ARCHS="arm64 x86_64"; else ARCHS="$(uname -m)"; fi
BIN_CACHE="build/.Dockfold-bin-$(echo $ARCHS | tr ' ' '-')"

mkdir -p build
if [ ! -f "$BIN_CACHE" ] || [ main.swift -nt "$BIN_CACHE" ]; then
  echo "→ Compiling ($ARCHS)…"
  SLICES=()
  for a in $ARCHS; do
    swiftc -O -target "$a-apple-macos14.0" main.swift -o "build/.slice-$a"
    SLICES+=("build/.slice-$a")
  done
  lipo -create "${SLICES[@]}" -output "$BIN_CACHE"
  rm -f "${SLICES[@]}"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_CACHE" "$APP/Contents/MacOS/Dockfold"

# Generic icon (shown when the app is not running)
TMP=$(mktemp -d)
"$BIN_CACHE" --render-icon "$TMP/icon.png"
mkdir "$TMP/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$TMP"

# Creator shown in Settings
CREATOR="${CREATOR:-Untopic.com}"
CREATOR_URL="${CREATOR_URL:-https://untopic.com}"
CREATOR=$(printf '%s' "$CREATOR" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g')
CREATOR_URL=$(printf '%s' "$CREATOR_URL" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g')

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>Dockfold</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>DFCreator</key><string>$CREATOR</string>
  <key>DFCreatorURL</key><string>$CREATOR_URL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>© $(date +%Y) $CREATOR</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>None</string>
      <key>LSItemContentTypes</key><array><string>com.apple.application-bundle</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1
echo "✓ Created: $APP"

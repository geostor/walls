#!/bin/sh
# Build Walls.app and install it to ~/Applications.
set -e
cd "$(dirname "$0")"
APP=build/Walls.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp icon/Walls.icns "$APP/Contents/Resources/Walls.icns"
cp genres.json "$APP/Contents/Resources/genres.json"
swiftc -O -parse-as-library -target arm64-apple-macos15 main.swift -o "$APP/Contents/MacOS/Walls"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Walls</string>
  <key>CFBundleDisplayName</key><string>Walls</string>
  <key>CFBundleIdentifier</key><string>local.walls</string>
  <key>CFBundleExecutable</key><string>Walls</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.3</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleIconFile</key><string>Walls</string>
  <key>NSLocationUsageDescription</key><string>Walls finds wallpaper photos taken near you.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Walls finds wallpaper photos taken near you.</string>
</dict></plist>
EOF
# Sign with a Developer ID if one is in the keychain (override with SIGN_ID), else ad-hoc.
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:.*\)"/\1/p' | head -1)}"
if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --entitlements entitlements.plist --sign "$SIGN_ID" "$APP"
  echo "signed with $SIGN_ID"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1
  echo "signed ad-hoc (no Developer ID found)"
fi
mkdir -p ~/Applications && rm -rf ~/Applications/Walls.app && cp -R "$APP" ~/Applications/
echo "installed ~/Applications/Walls.app"
if [ "$1" = "--zip" ]; then
  mkdir -p dist && rm -f dist/Walls.zip
  ditto -c -k --keepParent "$APP" dist/Walls.zip
  # Notarize with a stored notarytool profile (default "walls-notary"), then staple and re-zip.
  PROFILE="${NOTARY_PROFILE:-walls-notary}"
  if [ -n "$SIGN_ID" ] && xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
    xcrun notarytool submit dist/Walls.zip --keychain-profile "$PROFILE" --wait
    xcrun stapler staple "$APP"
    rm -f dist/Walls.zip && ditto -c -k --keepParent "$APP" dist/Walls.zip
    echo "notarized and stapled"
  else
    echo "not notarized (no notarytool profile \"$PROFILE\")"
  fi
  echo "wrote dist/Walls.zip"
fi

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
codesign --force --sign - "$APP" >/dev/null 2>&1
mkdir -p ~/Applications && rm -rf ~/Applications/Walls.app && cp -R "$APP" ~/Applications/
echo "installed ~/Applications/Walls.app"
if [ "$1" = "--zip" ]; then
  mkdir -p dist && rm -f dist/Walls.zip
  ditto -c -k --keepParent "$APP" dist/Walls.zip
  echo "wrote dist/Walls.zip"
fi

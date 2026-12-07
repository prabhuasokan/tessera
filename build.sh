#!/bin/zsh
# Builds Tessera.app into ./build/ and copies it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release 2>&1 | tail -25
APP=build/Tessera.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Tessera "$APP/Contents/MacOS/Tessera"
[ -f Tessera.icns ] && cp Tessera.icns "$APP/Contents/Resources/Tessera.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Tessera</string>
  <key>CFBundleDisplayName</key><string>Tessera</string>
  <key>CFBundleIdentifier</key><string>local.tessera.app</string>
  <key>CFBundleExecutable</key><string>Tessera</string>
  <key>CFBundleIconFile</key><string>Tessera</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.2</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Tessera sends pictures and animations to your Divoom MiniToo over Bluetooth.</string>
  <key>NSAudioCaptureUsageDescription</key><string>Tessera plays Chrome's sound on your Divoom MiniToo, so it needs to listen to that sound.</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
mkdir -p ~/Applications && rm -rf ~/Applications/Tessera.app && cp -R "$APP" ~/Applications/Tessera.app
echo "built $PWD/$APP and installed ~/Applications/Tessera.app"

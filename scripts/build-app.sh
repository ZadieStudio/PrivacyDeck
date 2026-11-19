#!/usr/bin/env bash
# Builds build/PrivacyDeck.app (release, ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -I scripts/check-profiles.py
swift build -c release
bin="$(swift build -c release --show-bin-path)"
app="build/PrivacyDeck.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/PrivacyDeck" "$app/Contents/MacOS/"
cp -R "$bin/PrivacyDeck_PrivacyDeck.bundle" "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>PrivacyDeck</string>
  <key>CFBundleDisplayName</key><string>PrivacyDeck</string>
  <key>CFBundleIdentifier</key><string>local.privacydeck</string>
  <key>CFBundleExecutable</key><string>PrivacyDeck</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>PrivacyDeck uses AppleScript to request administrator rights for applying settings.</string>
</dict></plist>
PLIST
codesign --force --deep -s - "$app"
echo "Built $app"

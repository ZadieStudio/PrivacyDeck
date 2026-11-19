#!/usr/bin/env bash
# Builds build/PrivacyDeck.app (release).
#   SIGN_IDENTITY  codesigning identity; default "-" (ad-hoc, for local use).
#                  Use a "Developer ID Application: …" identity for distribution.
#   BUNDLE_ID      default com.zadiestudio.PrivacyDeck
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -I scripts/check-profiles.py
version="$(cat VERSION)"
build_number="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
identity="${SIGN_IDENTITY:--}"
bundle_id="${BUNDLE_ID:-com.zadiestudio.PrivacyDeck}"

swift build -c release --arch arm64 --arch x86_64
bin="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
app="build/PrivacyDeck.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/PrivacyDeck" "$app/Contents/MacOS/"
cp -R "$bin/PrivacyDeck_PrivacyDeck.bundle" "$app/Contents/Resources/"
cp packaging/AppIcon.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>PrivacyDeck</string>
  <key>CFBundleDisplayName</key><string>PrivacyDeck</string>
  <key>CFBundleIdentifier</key><string>${bundle_id}</string>
  <key>CFBundleExecutable</key><string>PrivacyDeck</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${version}</string>
  <key>CFBundleVersion</key><string>${build_number}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>PrivacyDeck is free software under the AGPL-3.0. Scripts from privacy.sexy by undergroundwires.</string>
</dict></plist>
PLIST

if [ "$identity" = "-" ]; then
    codesign --force --deep -s - "$app"
else
    # Hardened runtime + secure timestamp are required for notarization.
    codesign --force --options runtime --timestamp -s "$identity" "$app/Contents/Resources/PrivacyDeck_PrivacyDeck.bundle" 2>/dev/null || true
    codesign --force --options runtime --timestamp -s "$identity" "$app"
    codesign --verify --strict --verbose=2 "$app"
fi
echo "Built $app ($version build $build_number, signed with: $identity)"

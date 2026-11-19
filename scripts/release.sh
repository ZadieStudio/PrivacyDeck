#!/usr/bin/env bash
# Builds a Developer ID–signed, notarized, stapled DMG in build/release/.
#
# Settings come from the environment or an untracked ./release.env:
#   SIGN_IDENTITY     "Developer ID Application: Name (TEAMID)"
#   Notarization, either:
#     NOTARY_PROFILE  a keychain profile made with `xcrun notarytool store-credentials`
#   or an App Store Connect API key:
#     ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (path to AuthKey_<id>.p8)
#   SKIP_NOTARIZE=1   build and sign only
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f release.env ] && source release.env
: "${SIGN_IDENTITY:?Set SIGN_IDENTITY to your Developer ID Application identity}"
export SIGN_IDENTITY

version="$(cat VERSION)"
out="build/release"
dmg="$out/PrivacyDeck-$version.dmg"
rm -rf "$out" && mkdir -p "$out"

scripts/build-app.sh

# DMG with the app and an Applications shortcut.
staging="$out/dmg"
mkdir -p "$staging"
cp -R build/PrivacyDeck.app "$staging/"
ln -s /Applications "$staging/Applications"
hdiutil create -volname "PrivacyDeck $version" -srcfolder "$staging" -ov -format UDZO -fs HFS+ "$dmg" >/dev/null
rm -rf "$staging"
codesign --force --timestamp -s "$SIGN_IDENTITY" "$dmg"

if [ "${SKIP_NOTARIZE:-0}" != "1" ]; then
    if [ -n "${NOTARY_PROFILE:-}" ]; then
        auth=(--keychain-profile "$NOTARY_PROFILE")
    else
        : "${ASC_KEY_ID:?Set NOTARY_PROFILE or ASC_KEY_ID/ASC_ISSUER_ID/ASC_KEY_PATH}"
        : "${ASC_ISSUER_ID:?}"; : "${ASC_KEY_PATH:?}"
        auth=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
    fi
    echo "Submitting to Apple notary service (usually a few minutes)…"
    xcrun notarytool submit "$dmg" "${auth[@]}" --wait --timeout 30m | tee "$out/notary.log"
    grep -q "status: Accepted" "$out/notary.log" || { echo "Notarization failed; see $out/notary.log and: xcrun notarytool log <id> <auth options>"; exit 1; }
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    spctl --assess --type open --context context:primary-signature -v "$dmg"
fi

sha="$(shasum -a 256 "$dmg" | awk '{print $1}')"
sed -e "s/__VERSION__/$version/g" -e "s/__SHA256__/$sha/g" packaging/privacydeck.rb.template > "$out/privacydeck.rb"
echo
echo "Release ready: $dmg"
echo "sha256: $sha"
echo "Homebrew cask: $out/privacydeck.rb"

#!/usr/bin/env bash
# Regenerates Resources/catalog.json from the privacy.sexy checkout.
# Usage: exporter/export.sh [path-to-privacy.sexy]   (default: ../privacy.sexy)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
ps="$(cd "${1:-$root/../privacy.sexy}" && pwd)"
out="$root/Sources/PrivacyDeck/Resources/catalog.json"
mkdir -p "$(dirname "$out")"
[ -d "$ps/node_modules" ] || (cd "$ps" && npm ci --ignore-scripts)
tmpdir="$ps/tests/privacydeck-export"
mkdir -p "$tmpdir"
cp "$here/export.spec.ts" "$tmpdir/"
trap 'rm -rf "$tmpdir"' EXIT
(cd "$ps" && PRIVACYDECK_OUT="$out" npx vitest run --dir tests/privacydeck-export --reporter=dot)
echo "Wrote $out"
python3 -I "$root/scripts/check-profiles.py"

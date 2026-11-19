# PrivacyDeck

A native macOS GUI for the [privacy.sexy](https://github.com/undergroundwires/privacy.sexy) macOS scripts,
in the spirit of O&O ShutUp10: every setting categorised, one toggle each, presets and saved profiles.

## What it adds over the privacy.sexy GUI

- **Native SwiftUI app**: sidebar of categories with per-category counts, a toggle per setting, a tri-state
  toggle per group, search across names, categories and docs.
- **Live state dots**: green = already active on this Mac, orange = not active. These are read without admin
  rights for `defaults`-based settings, the Application Firewall and Gatekeeper. One-shot cleanups have no state.
- **Filters**: chips above the list for Recommended / Strict / Not recommended (multi-select, with counts),
  plus a status filter: active on this Mac, not active, revertible, one-way.
- **Presets**: Recommended / Strict / Everything / None, plus "Select what's active on this Mac".
- **Built-in profiles**: Everyday Privacy, Hardened Mac, Spring Clean, Developer, Travel / Public Wi-Fi.
  Read-only; "Duplicate to Edit" copies one into your profiles. Defined in
  `Sources/PrivacyDeck/Resources/builtin-profiles.json`; `scripts/check-profiles.py` (run by the build)
  fails if an id is missing from the catalog or comes from "Privacy over security".
- **Profile switcher** in the toolbar: built-in profiles, your profiles and quick presets in one menu,
  showing which is loaded and whether you've edited it.
- **iCloud sync** (Settings, ⌘,): profiles sync through `iCloud Drive/PrivacyDeck/Profiles`, one JSON file
  per profile (the same format as an exported profile). The newest edit wins, and deletions carry over to your
  other Macs. Turning sync on merges your local and synced profiles together without deleting anything.
  Selection and run history stay on each Mac.
  Test the merge logic with `.build/debug/PrivacyDeck --test-sync <empty-dir>`.
- **Profiles**: save, update, rename, delete, export to JSON and import on another Mac.
- **In-app apply/revert**: one admin password prompt, per-item progress and output, plus a run history.
  "Open in Terminal" and "Export script" are there if you'd rather run it yourself.
- **Safer runs**: warnings before running unrecommended, one-way or security-weakening items.
- **Correct user context**: upstream re-runs the whole script under sudo, so bare `defaults write`
  commands land in root's preferences. PrivacyDeck sends user-domain `defaults` calls to your
  account, and sets `HOME`, `USER` and `$UID` to you.

## Build

```bash
scripts/build-app.sh        # → build/PrivacyDeck.app
open build/PrivacyDeck.app
```

Requires Xcode / Swift 5.10+ and macOS 14+.

## Updating the catalog

The settings are compiled by privacy.sexy's own compiler (so its templated functions expand exactly as upstream):

```bash
(cd ../privacy.sexy && git pull)
exporter/export.sh          # rewrites Sources/PrivacyDeck/Resources/catalog.json
scripts/build-app.sh
```

Profiles store setting ids (the setting names), so they keep working across catalog updates. Missing ids are
reported and skipped when loading.

## Data

- Profiles, selection, history: `~/Library/Application Support/PrivacyDeck/state.json`
- Run scripts and logs: `~/Library/Caches/PrivacyDeck/runs/`

Scripts are from privacy.sexy (AGPL-3.0).

# PrivacyDeck

A native macOS GUI for the [privacy.sexy](https://github.com/undergroundwires/privacy.sexy) macOS scripts,
in the spirit of O&O ShutUp10: every setting categorised, one toggle each, presets and saved profiles.

## What it adds over the privacy.sexy GUI

- **Privacy Checkup** (first launch, the toolbar's Checkup button, or ⇧⌘K): a short wizard in plain language.
  It asks how you use your Mac, then walks through Tracking and ads, Siri, Lock it down and Clean up.
  Every card says what it does, what you might notice, and whether it can be undone. Cards for apps you
  don't have are hidden, and settings already active show "Already on". The result is a normal profile;
  running the checkup again from that profile pre-fills your answers. "Skip to advanced mode" goes straight
  to the full list. The questions, wording and settings live in `Sources/PrivacyDeck/Resources/wizard.json`
  and are checked at build time. The wizard never includes anything from "Privacy over security".
- **Native SwiftUI app**: sidebar of categories with per-category counts, a toggle per setting, a tri-state
  toggle per group, search across names, categories and docs.
- **Live state dots**: green = already active on this Mac, orange = not active. These are read without admin
  rights for `defaults`-based settings, the Application Firewall and Gatekeeper. One-shot cleanups have no state.
- **Filters**: chips above the list for Recommended / Strict / Not recommended (multi-select, with counts),
  plus a status filter: active on this Mac, not active, revertible, one-way.
- **History and restore points** (toolbar's History button, ⌘Y): every run records each setting's state just
  before it ran. "Go Back to Before This" restores any earlier point, leaving alone anything that was already
  on. "Undo everything PrivacyDeck changed" goes back to before the first run. "Reset to Apple's defaults"
  turns off every setting that's on, with a warning. Cleanups can't be restored, and every restore lists them.
  Test the logic with `.build/debug/PrivacyDeck --test-restore`.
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
- **Personal knowledge graph** (Apple Intelligence, strict, included in Hardened Mac): stops the on-device graph described by [Eighth Rank](https://8rank.ai/game/apple-intelligence-personal-knowledge-graph) and deletes the personal rows already stored. Holidays, sports, and world knowledge stay. Needs Full Disk Access. Reverting it lets collection start again and does not restore the old rows. `launchctl disable` is not used. It does not stick.
- **Safer runs**: warnings before running unrecommended, one-way or security-weakening items.
- **Correct user context**: upstream re-runs the whole script under sudo, so bare `defaults write`
  commands land in root's preferences. PrivacyDeck sends user-domain `defaults` calls to your
  account, and sets `HOME`, `USER` and `$UID` to you.

## Install

Download the latest `PrivacyDeck-x.y.z.dmg` from [Releases](https://github.com/ZadieStudio/PrivacyDeck/releases) (signed with a Developer ID and notarized by Apple), or:

```bash
brew tap zadiestudio/privacydeck
brew install --cask privacydeck
```

PrivacyDeck isn't on the Mac App Store and can't be: App Store apps must be sandboxed and may not ask
for root privileges, and applying these settings needs both.

## Build

```bash
scripts/build-app.sh        # → build/PrivacyDeck.app (ad-hoc signed, universal)
open build/PrivacyDeck.app
```

Requires Xcode / Swift 5.10+. Runs on macOS 14+.

Debug builds (`swift build`) include two developer aids: `--snapshot out.png` renders the window offscreen,
and `--test-sync <empty-dir>` runs the profile sync self-test.

## Release

```bash
scripts/release.sh          # → build/release/PrivacyDeck-<VERSION>.dmg + Homebrew cask
```

The script signs with the hardened runtime, builds a DMG, notarizes and staples it, and fills in
`packaging/privacydeck.rb.template`. It reads settings from the environment or an untracked `release.env`:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
NOTARY_PROFILE=my-notary-profile            # from: xcrun notarytool store-credentials
# …or an App Store Connect API key:
# ASC_KEY_ID=… ASC_ISSUER_ID=… ASC_KEY_PATH=~/path/AuthKey_….p8
```

Bump `VERSION` for each release. The build number is the git commit count.

## License

AGPL-3.0, the same as privacy.sexy, whose scripts PrivacyDeck bundles in compiled form. See [LICENSE](LICENSE).

## Updating the catalog

The settings are compiled by privacy.sexy's own compiler (so its templated functions expand exactly as upstream):

```bash
(cd ../privacy.sexy && git pull)
exporter/export.sh          # rewrites Sources/PrivacyDeck/Resources/catalog.json
scripts/build-app.sh
```

Profiles store setting ids (the setting names), so they keep working across catalog updates. Missing ids are
reported and skipped when loading.

PrivacyDeck's own tweaks live in `Sources/PrivacyDeck/Resources/native.json` and are merged in at launch.
A catalog export does not remove them. The personal knowledge graph tweak runs inside the app, as you,
because the databases must stay owned by your account. The same Python program is what an exported script runs.

## Data

- Profiles, selection, history: `~/Library/Application Support/PrivacyDeck/state.json`
- Run scripts and logs: `~/Library/Caches/PrivacyDeck/runs/`

Scripts are from [privacy.sexy](https://github.com/undergroundwires/privacy.sexy) by undergroundwires (AGPL-3.0).

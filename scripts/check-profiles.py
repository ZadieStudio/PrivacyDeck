#!/usr/bin/env python3 -I
"""Fails if a built-in profile references a setting that isn't in catalog.json,
or puts anything from "Privacy over security" into a profile."""
import json, sys, pathlib
res = pathlib.Path(__file__).resolve().parent.parent / "Sources/PrivacyDeck/Resources"
catalog = json.loads((res / "catalog.json").read_text())
ids, forbidden = set(), set()
def walk(cat, top):
    for s in cat["scripts"]:
        ids.add(s["id"])
        if top == "Privacy over security": forbidden.add(s["id"])
    for sub in cat["categories"]: walk(sub, top)
for top in catalog["categories"]: walk(top, top["name"])
errors = []
for p in json.loads((res / "builtin-profiles.json").read_text())["profiles"]:
    for t in p["tweakIDs"]:
        if t not in ids: errors.append(f'{p["name"]}: unknown setting "{t}"')
        if t in forbidden: errors.append(f'{p["name"]}: "{t}" weakens security and must not be in a built-in profile')
    if len(set(p["tweakIDs"])) != len(p["tweakIDs"]): errors.append(f'{p["name"]}: duplicate ids')
if errors:
    print("\n".join(errors)); sys.exit(1)
print("Built-in profiles OK")

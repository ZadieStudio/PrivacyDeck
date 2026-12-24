#!/usr/bin/env python3 -I
"""Fails if a built-in profile or the wizard references a setting that isn't in catalog.json,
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
native = json.loads((res / "native.json").read_text())
for tweak in native["tweaks"]:
    ids.add(tweak["id"])
errors = []
for p in json.loads((res / "builtin-profiles.json").read_text())["profiles"]:
    for t in p["tweakIDs"]:
        if t not in ids: errors.append(f'{p["name"]}: unknown setting "{t}"')
        if t in forbidden: errors.append(f'{p["name"]}: "{t}" weakens security and must not be in a built-in profile')
    if len(set(p["tweakIDs"])) != len(p["tweakIDs"]): errors.append(f'{p["name"]}: duplicate ids')
def check_ids(where, tweak_ids):
    for t in tweak_ids:
        if t not in ids: errors.append(f'{where}: unknown setting "{t}"')
        if t in forbidden: errors.append(f'{where}: "{t}" weakens security and must not be in the wizard')

wizard = json.loads((res / "wizard.json").read_text())
personas = {p["id"] for p in wizard["personas"]}
check_ids("wizard appDetection", wizard.get("appDetection", {}).keys())
item_ids = set()
for step in wizard["steps"]:
    for item in step["items"]:
        where = f'wizard {step["id"]}/{item["id"]}'
        if item["id"] in item_ids: errors.append(f"{where}: duplicate item id")
        item_ids.add(item["id"])
        for persona in item.get("defaultsBy", {}):
            if persona not in personas: errors.append(f'{where}: unknown persona "{persona}"')
        if item["type"] == "toggle":
            check_ids(where, item["tweakIDs"])
            for key in ("what", "notice"):
                if not item.get(key): errors.append(f"{where}: missing {key}")
        elif item["type"] == "choice":
            options = {o["id"] for o in item["options"]}
            for o in item["options"]: check_ids(f'{where}/{o["id"]}', o["tweakIDs"])
            for value in [item["default"], *item.get("defaultsBy", {}).values()]:
                if value not in options: errors.append(f'{where}: default "{value}" is not an option')
        else:
            errors.append(f'{where}: unknown type {item["type"]}')

if errors:
    print("\n".join(errors)); sys.exit(1)
print("Built-in profiles and wizard OK")

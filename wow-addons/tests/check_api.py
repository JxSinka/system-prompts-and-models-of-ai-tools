#!/usr/bin/env python3
"""Checks every game function, event, template and widget method SuffixFlip uses against Blizzard's own UI source.

    python3 tests/check_api.py /path/to/wow-ui-source      (the `forever` branch of Gethe/wow-ui-source)
"""
import pathlib
import re
import sys

source = pathlib.Path(sys.argv[1]) / "Interface" / "AddOns"
addon = pathlib.Path(__file__).parent.parent / "SuffixFlip"
docs = "\n".join(p.read_text(errors="replace") for p in (source / "Blizzard_APIDocumentationGenerated").glob("*.lua"))
code = {p: p.read_text() for p in sorted(addon.rglob("*.lua"))}
text = "\n".join(code.values())
missing = []

events = set(re.findall(r'LiteralName = "([A-Z_0-9]+)"', docs))
messages = set(re.findall(r"ns\.Listen\(\"(\w+)\"", text))
for event in sorted(set(re.findall(r'"([A-Z]+(?:_[A-Z]+)+)"', text)) & set(re.findall(r'ns\.On\("([A-Z_]+)"', text)) | set(re.findall(r'"((?:AUCTION_HOUSE|ITEM_SEARCH|COMMODITY|OWNED)_[A-Z_]+)"', text))):
    if event not in events and event not in messages:
        missing.append("event " + event)

for system in ("C_AuctionHouse", "C_Item", "C_Container"):
    chunks = [p.read_text(errors="replace") for p in (source / "Blizzard_APIDocumentationGenerated").glob("*.lua")]
    names = {n for c in chunks if f'Namespace = "{system}"' in c for n in re.findall(r'Name = "(\w+)",\s*Type = "Function"', c)}
    for name in sorted(set(re.findall(system + r"\.(\w+)", text))):
        if name not in names:
            missing.append(f"{system}.{name}")

methods = {n for c in (source / "Blizzard_APIDocumentationGenerated").glob("*API*Documentation.lua")
           for n in re.findall(r'Name = "(\w+)",\s*Type = "Function"', c.read_text(errors="replace"))}
own = set(re.findall(r"function \w+[:.](\w+)", text))
for name in sorted(set(re.findall(r":([A-Z]\w+)\(", text)) - own):
    if name not in methods:
        blizzard = any(re.search(r"[:.]" + name + r"\b", p.read_text(errors="replace"))
                       for p in list((source / "Blizzard_AuctionHouseUI").rglob("*.lua")) + list((source / "Blizzard_ObjectAPI").rglob("*.lua")))
        if not blizzard:
            missing.append("widget method " + name)

xml = "\n".join(p.read_text(errors="replace") for p in source.rglob("*.xml"))
for template in sorted(set(re.findall(r'"(\w+Template)"', text))):
    if f'name="{template}"' not in xml:
        missing.append("template " + template)
for font in sorted(set(re.findall(r'"(GameFont\w+)"', text))):
    if f'name="{font}"' not in xml:
        missing.append("font " + font)
for group, name in sorted(set(re.findall(r"Enum\.(\w+)\.(\w+)", text))):
    block = re.search(r'Name = "' + group + r'",\s*Type = "Enumeration".*?\n\t\t\},', docs, re.S)
    if not block or f'Name = "{name}"' not in block.group(0):
        missing.append(f"Enum.{group}.{name}")

print("\n".join(missing) or "Everything SuffixFlip uses is in Blizzard's source.")
sys.exit(bool(missing))

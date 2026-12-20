#!/usr/bin/env python3
"""Bring Sources/Localizable.xcstrings up to date with the strings in the code.

There is no Mac to open the project in Xcode, which is what normally fills a String Catalog.
CI runs `xcodebuild -exportLocalizations` (it extracts every localizable string from the code)
and this script reads the exported XLIFF and writes the catalog:
keys found in the code are added, with their translator comments; keys no longer in the code are dropped;
translations already in the catalog are kept.

Usage: sync-strings.py <exported .xliff> <catalog in the repo> <output catalog>
Prints the keys added and removed. Exit code 0 even when the catalog changed (CI only warns).
"""
import json
import sys
import xml.etree.ElementTree as ET

NS = {"x": "urn:oasis:names:tc:xliff:document:1.2"}


def extracted(xliff_path):
    """key -> comment (or None) for the strings of Localizable.xcstrings in the export"""
    strings = {}
    for file in ET.parse(xliff_path).getroot().findall("x:file", NS):
        if not file.get("original", "").endswith("Localizable.xcstrings"):
            continue
        for unit in file.iter("{%s}trans-unit" % NS["x"]):
            key = unit.get("id")
            # Plural or device variants come as "key|==|plural.one": the base key is enough here
            key = key.split("|==|")[0]
            note = unit.find("x:note", NS)
            comment = note.text if note is not None and note.text else None
            if comment == "No comment provided by engineer.":
                comment = None
            strings.setdefault(key, comment)
    return strings


def main():
    xliff, current_path, output_path = sys.argv[1:4]
    with open(current_path, encoding="utf-8") as f:
        catalog = json.load(f)
    old = catalog.get("strings", {})
    found = extracted(xliff)
    if not found:
        sys.exit("no strings of Localizable.xcstrings in the export")
    new = {}
    for key, comment in found.items():
        entry = dict(old.get(key, {}))
        entry.pop("extractionState", None)
        if comment:
            entry["comment"] = comment
        else:
            entry.pop("comment", None)
        new[key] = entry
    # Keys someone added by hand (extractionState manual) stay
    for key, entry in old.items():
        if key not in new and entry.get("extractionState") == "manual":
            new[key] = entry
    catalog["strings"] = new
    with open(output_path, "w", encoding="utf-8") as f:
        json.dump(catalog, f, ensure_ascii=False, indent=2, sort_keys=True, separators=(",", " : "))
        f.write("\n")
    added = sorted(set(new) - set(old))
    removed = sorted(set(old) - set(new))
    for key in added:
        print(f"+ {key}")
    for key in removed:
        print(f"- {key}")
    print(f"{len(new)} keys ({len(added)} added, {len(removed)} removed)")


if __name__ == "__main__":
    main()

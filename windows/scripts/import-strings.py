#!/usr/bin/env python3
"""Imports the Mac app's Russian translations (QueBit/Localizable.xcstrings) into
src/QueBit.App/Strings/ru.mac.json for the Windows app.

Keys stay English; printf placeholders (%@, %lld, %1$@ ...) become .NET composite format items ({0}, {1} ...).
Windows-only strings live in ru.json next to it and win over these.
Run again whenever the Mac catalog changes:  python3 -I windows/scripts/import-strings.py
"""
import json, re, sys, pathlib

root = pathlib.Path(__file__).resolve().parents[2]
catalog = json.loads((root / "QueBit/Localizable.xcstrings").read_text(encoding="utf-8"))
out_path = root / "windows/src/QueBit.App/Strings/ru.mac.json"

TOKEN = re.compile(r"%(?:(\d+)\$)?(@|lld|ld|d|f|\.\d+f)")

def convert(s: str) -> str:
    counter = iter(range(100))
    def repl(m):
        n = int(m.group(1)) - 1 if m.group(1) else next(counter)
        return "{%d}" % n
    s = s.replace("{", "{{").replace("}", "}}")
    s = TOKEN.sub(repl, s)
    return s.replace("%%", "%")

table = {}
for key, entry in catalog["strings"].items():
    unit = entry.get("localizations", {}).get("ru", {}).get("stringUnit")
    if not unit or not key.strip():
        continue
    table[convert(key)] = convert(unit["value"])

out_path.write_text(json.dumps(dict(sorted(table.items())), ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print(f"{len(table)} strings -> {out_path.relative_to(root)}", file=sys.stderr)

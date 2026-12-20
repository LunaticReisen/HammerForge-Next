"""Split hammerforge.pot into translation chunks for delegated translation.

Usage: python tools/i18n/split_pot.py
Outputs: tools/i18n/msgids.json, tools/i18n/chunks/chunk_00.json ...
"""

import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
POT = ROOT / "addons/hammerforge/translations/hammerforge.pot"
OUT = ROOT / "tools/i18n"
CHUNKS = OUT / "chunks"
CHUNK_SIZE = 200

ESCAPES = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\"}


def unescape(s: str) -> str:
    out = []
    i = 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            nxt = s[i + 1]
            if nxt in ESCAPES:
                out.append(ESCAPES[nxt])
                i += 2
                continue
            out.append(nxt)
            i += 2
            continue
        out.append(c)
        i += 1
    return "".join(out)


def parse_po(text: str):
    entries = []
    cur = {"msgid": None, "plural": None, "ref": None}
    field = None
    for raw in text.splitlines():
        line = raw.strip()
        if not line:
            continue
        if line.startswith("#"):
            if line.startswith("#:") and cur["ref"] is None:
                m = re.search(r"([\w./\\-]+\.gd):(\d+)", line)
                if m:
                    cur["ref"] = os.path.basename(m.group(1))
            continue
        m = re.match(r'^(msgid_plural|msgid|msgstr\[\d+\]|msgstr)\s+"(.*)"$', line)
        if m:
            key, val = m.group(1), unescape(m.group(2))
            if key == "msgid":
                if cur["msgid"] is not None:
                    entries.append(cur)
                    cur = {"msgid": None, "plural": None, "ref": None}
                cur["msgid"] = val
                field = "msgid"
            elif key == "msgid_plural":
                cur["plural"] = val
                field = "plural"
            else:
                field = "msgstr"
            continue
        m = re.match(r'^"(.*)"$', line)
        if m and field is not None:
            val = unescape(m.group(1))
            if field == "msgid":
                cur["msgid"] += val
            elif field == "plural":
                cur["plural"] = (cur["plural"] or "") + val
            continue
    if cur["msgid"] is not None:
        entries.append(cur)
    return [e for e in entries if e["msgid"]]


def main():
    raw = POT.read_text(encoding="utf-8")
    entries = parse_po(raw)
    print(f"parsed {len(entries)} entries")
    plurals = [e for e in entries if e["plural"]]
    print(f"  with plural: {len(plurals)}")
    print(f"  refs known : {sum(1 for e in entries if e['ref'])}")

    OUT.mkdir(parents=True, exist_ok=True)
    CHUNKS.mkdir(parents=True, exist_ok=True)
    (OUT / "msgids.json").write_text(
        json.dumps(entries, ensure_ascii=False, indent=0), encoding="utf-8"
    )

    n = (len(entries) + CHUNK_SIZE - 1) // CHUNK_SIZE
    for c in range(n):
        part = entries[c * CHUNK_SIZE : (c + 1) * CHUNK_SIZE]
        payload = []
        for i, e in enumerate(part):
            item = {"i": c * CHUNK_SIZE + i, "en": e["msgid"]}
            if e["ref"]:
                item["src"] = e["ref"]
            if e["plural"]:
                item["plural"] = True
            payload.append(item)
        p = CHUNKS / f"chunk_{c:02d}.json"
        p.write_text(json.dumps(payload, ensure_ascii=False, indent=0), encoding="utf-8")
    print(f"wrote {n} chunks to {CHUNKS}")


if __name__ == "__main__":
    sys.exit(main())

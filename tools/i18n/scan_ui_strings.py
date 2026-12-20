"""Find UI strings the plugin builds from literals, which the .pot misses.

The template's generator only picks up `HFTranslation.t()` calls, the console and
command tables and scene text, so a label handed to `_make_check()` or
`make_label_row()` is not in it. Those strings still auto-translate at runtime, so
they only need an entry in the catalog.

Usage: python tools/i18n/scan_ui_strings.py
Writes: tools/i18n/extra_ui.json  (list of {"en": "..."} ready for translation)
"""

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ADDON = ROOT / "addons/hammerforge"
OUT = ROOT / "tools/i18n"
POT = ADDON / "translations/hammerforge.pot"

# A literal handed to a factory that sets a control's text or a tooltip.
PATTERNS = [
    r'_make_(?:check|button|label_row)\(\s*"((?:[^"\\]|\\.)*)"',
    r'\bmake_(?:check|button|label_row)\(\s*"((?:[^"\\]|\\.)*)"',
    r'collapsible_section\.create\(\s*"((?:[^"\\]|\\.)*)"',
    r'\.text\s*=\s*"((?:[^"\\]|\\.)*)"\s*$',
    r'\.tooltip_text\s*=\s*"((?:[^"\\]|\\.)*)"\s*$',
    r'_set_tooltip\([^,]+,\s*"((?:[^"\\]|\\.)*)"',
    r'\.add_item\(\s*"((?:[^"\\]|\\.)*)"',
    r'\.set_tab_title\(\s*\d+\s*,\s*"((?:[^"\\]|\\.)*)"',
]
COMBINED = re.compile("|".join(f"(?:{p})" for p in PATTERNS), re.MULTILINE)
TSCN = re.compile(r'^text\s*=\s*"((?:[^"\\]|\\.)*)"\s*$', re.MULTILINE)
# `x.text = (` or `x.tooltip_text = (` whose value is several quoted parts joined.
JOINED = re.compile(
    r"\.(?:text|tooltip_text)\s*=\s*\(([^()]*?)\)", re.MULTILINE | re.DOTALL
)
JOINED_PART = re.compile(r'"((?:[^"\\]|\\.)*)"')

ESCAPES = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\"}


def unescape(text: str) -> str:
    out = []
    i = 0
    while i < len(text):
        if text[i] == "\\" and i + 1 < len(text):
            nxt = text[i + 1]
            if nxt == "u" and i + 5 < len(text):
                try:
                    out.append(chr(int(text[i + 2 : i + 6], 16)))
                except ValueError:
                    out.append(nxt)
                i += 6
                continue
            out.append(ESCAPES.get(nxt, nxt))
            i += 2
            continue
        out.append(text[i])
        i += 1
    return "".join(out)


def pot_msgids() -> set:
    found = set()
    current = None
    field = None
    for raw in POT.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        m = re.match(r'^(msgid_plural|msgid)\s+"(.*)"$', line)
        if m:
            field = m.group(1)
            current = unescape(m.group(2))
            if field == "msgid" and current:
                found.add(current)
            continue
        m = re.match(r'^"(.*)"$', line)
        if m and field == "msgid" and current is not None:
            current += unescape(m.group(1))
            found.add(current)
            continue
        if line and not line.startswith('"'):
            field = None
    return {s for s in found if s}


def main() -> int:
    known = pot_msgids()
    found = {}
    files = sorted(ADDON.rglob("*.gd")) + sorted(ADDON.rglob("*.tscn"))
    for path in files:
        text = path.read_text(encoding="utf-8", errors="ignore")
        for match in COMBINED.finditer(text):
            value = next(g for g in match.groups() if g is not None)
            value = unescape(value)
            if value and value not in known and value not in found:
                found[value] = str(path.relative_to(ROOT)).replace("\\", "/")
        for match in JOINED.finditer(text):
            body = match.group(1)
            parts = [unescape(g) for g in JOINED_PART.findall(body)]
            if len(parts) < 2:
                continue
            value = "".join(parts)
            if value and value not in known and value not in found:
                found[value] = str(path.relative_to(ROOT)).replace("\\", "/")
        if path.suffix == ".tscn":
            for match in TSCN.finditer(text):
                value = unescape(match.group(1))
                if value and value not in known and value not in found:
                    found[value] = str(path.relative_to(ROOT)).replace("\\", "/")

    # Words with no letters are units or symbols and stay as they are, and so do
    # the identifiers the plugin prints.
    def wanted(value: str) -> bool:
        if value != value.strip():
            # A part of a joined tooltip, not a whole label.
            return False
        if not re.search(r"[A-Za-z]", value):
            return False
        if value.strip(".{}_- ").lower() in {"", "ok", "glb", "map"}:
            return False
        if re.fullmatch(r"[\w.{}:+\-/ ]*\.(?:map|hflevel|glb|tscn|gd)", value):
            return False
        return True

    items = [{"en": text} for text in found if wanted(text)]
    items.sort(key=lambda item: item["en"].lower())
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "ui_strings.json").write_text(
        json.dumps(items, ensure_ascii=False, indent=0), encoding="utf-8"
    )
    print(f"{len(items)} UI strings not in the template, written to tools/i18n/ui_strings.json")
    for item in items[:15]:
        print("  ", item["en"])
    return 0


if __name__ == "__main__":
    sys.exit(main())

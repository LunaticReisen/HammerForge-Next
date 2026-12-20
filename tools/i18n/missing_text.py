"""Report quoted literals in the files that render text but are not in the catalogue.

A literal counts as rendered text when it reads like a sentence or a label: it
holds a space or an uppercase first letter, and no "/" or "res://" or an
identifier-looking run of characters. Translation never breaks code: an id that
sneaks in simply stays untranslated.
"""

from __future__ import annotations

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
PO = ROOT / "addons" / "hammerforge" / "translations" / "zh_CN.po"
FILES = [
    "addons/hammerforge/hf_status_board.gd",
    "addons/hammerforge/ui/hf_console_panel.gd",
    "addons/hammerforge/ui/hf_tutorial_wizard.gd",
    "addons/hammerforge/dock.gd",
    "addons/hammerforge/ui/hf_context_toolbar.gd",
    "addons/hammerforge/hf_command_registry.gd",
    "addons/hammerforge/ui/hf_status_strip.gd",
]

LITERAL = re.compile(r'"((?:[^"\\]|\\.)*)"')
# A word with an uppercase letter, a space, or sentence punctuation; at least one
# letter. Skips ids, paths, format tokens and empty strings.
HUMAN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 ,.:;!?()/'\-\u2014+&%{}\[\]<>=*_#@|~^]*$")


def human(text: str) -> bool:
    if len(text) < 2 or len(text) > 400:
        return False
    if text.startswith(("res://", "user://")):
        return False
    if "/" in text or "\\" in text:
        return False
    if not re.search(r"[A-Za-z]", text):
        return False
    if not HUMAN.match(text):
        return False
    words = text.split()
    if len(words) == 1:
        word = words[0]
        # one word: a label only when it starts uppercase and is not snake_case
        return word[:1].isupper() and "_" not in word and word.lower() != word
    return True


def catalog() -> set[str]:
    ids: set[str] = set()
    for line in PO.read_text(encoding="utf-8").splitlines():
        if line.startswith("msgid "):
            ids.add(line[6:].strip().strip('"'))
    return ids


def main() -> None:
    known = catalog()
    missing: dict[str, list[str]] = {}
    for rel in FILES:
        path = ROOT / rel
        if not path.exists():
            continue
        found: list[str] = []
        for raw in LITERAL.findall(path.read_text(encoding="utf-8")):
            text = raw.replace('\\"', '"')
            if "#" in text and " " not in text:
                continue
            if not human(text):
                continue
            if text in known or text in found:
                continue
            found.append(text)
        if found:
            missing[rel] = found
    total = sum(len(v) for v in missing.values())
    print(f"{total} literals in {len(missing)} files are not in the catalogue")
    for rel, found in sorted(missing.items(), key=lambda kv: -len(kv[1])):
        print(f"{len(found):4d}  {rel}")
    out = ROOT / "tools" / "i18n" / "missing_text.json"
    out.write_text(json.dumps(missing, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"wrote {out}")


main()

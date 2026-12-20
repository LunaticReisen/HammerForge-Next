"""Merge the translated chunks into the addon's Simplified Chinese catalog.

Usage: python tools/i18n/merge_po.py
Reads : tools/i18n/msgids.json, tools/i18n/out/chunk_*.json,
        tools/i18n/extra_ui_zh.json (UI literals the template never had)
Writes: addons/hammerforge/translations/zh_CN.po
"""

import ast
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "tools/i18n"
POT = ROOT / "addons/hammerforge/translations/hammerforge.pot"
TARGET = ROOT / "addons/hammerforge/translations/zh_CN.po"

# Words the switch itself adds, which the template does not have yet (#1702).
EXTRAS = {
    "Language:": "语言：",
    "Follow editor": "跟随编辑器",
    "English": "英文",
    (
        "Whether HammerForge's words follow the editor's language or are shown\n"
        "in English or Chinese. The dock reloads when this changes."
    ): (
        "HammerForge 的文字跟随编辑器的语言，还是显示为英文或中文。\n修改后停靠面板会重新加载。"
    ),
}

# Words the first machine pass got wrong: the toolbar showed "绘制" twice, and
# "Hide Guide" hid construction guides instead of the getting-started guide.
# Keyed by msgid, applied last, so regenerating the catalogue keeps the fixes.
OVERRIDES = {
    "Draw": "绘制",
    "Paint": "画笔",
    "Hide Guide": "隐藏教程",
}

PLACEHOLDER = re.compile(r"\{[^{}]*\}")


def escape(text: str) -> str:
    out = []
    for ch in text:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\t":
            out.append("\\t")
        else:
            out.append(ch)
    return "".join(out)


def load_extras(known: set[str]) -> dict[str, str]:
    extras = dict(EXTRAS)
    paths = [OUT / "extra_ui_zh.json"] + sorted(OUT.glob("missing_zh_*.json"))
    for path in paths:
        if not path.exists():
            continue
        data = json.loads(path.read_text(encoding="utf-8-sig"))
        for source, text in data.items():
            if source in known:
                # Already a message of the template; one entry per msgid.
                continue
            extras[source] = text
        print(f"extra_ui_zh.json: {len(data)} strings, {len(extras)} kept")
    return extras


def parse_po(text: str) -> dict[str, str]:
    """msgid (and msgid_plural) to its first translation, from a .po file."""
    messages: dict[str, str] = {}
    msgid: str | None = None
    plural: str | None = None
    value: str | None = None
    plural_value: str | None = None
    active: str | None = None

    def commit() -> None:
        nonlocal msgid, plural, value, plural_value, active
        text = value if value is not None else plural_value
        if msgid and text is not None:
            messages[msgid] = text
            if plural and plural_value is not None:
                messages.setdefault(plural, plural_value)
        msgid = plural = value = plural_value = active = None

    for line in text.splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        if line.startswith("msgid "):
            commit()
            msgid = ast.literal_eval(line[6:])
            active = "msgid"
        elif line.startswith("msgid_plural "):
            plural = ast.literal_eval(line[13:])
            active = "plural"
        elif line.startswith("msgstr[0] "):
            plural_value = ast.literal_eval(line[10:])
            active = "plural_value"
        elif line.startswith("msgstr "):
            value = ast.literal_eval(line[7:])
            active = "value"
        elif line.startswith('"'):
            chunk = ast.literal_eval(line)
            if active == "msgid" and msgid is not None:
                msgid += chunk
            elif active == "plural" and plural is not None:
                plural += chunk
            elif active == "value" and value is not None:
                value += chunk
            elif active == "plural_value" and plural_value is not None:
                plural_value += chunk
    commit()
    return messages


def recover_from_po(path: Path, entries: list[dict]) -> dict[int, str]:
    """Translations already in the catalogue, so a checkout without the chunks
    can still rewrite it: the .po is the record once it exists (#1702)."""
    messages = parse_po(path.read_text(encoding="utf-8"))
    recovered: dict[int, str] = {}
    for index, entry in enumerate(entries):
        text = messages.get(entry["msgid"])
        if text is None and entry.get("plural"):
            text = messages.get(entry["plural"])
        if text:
            recovered[index] = text
    return recovered


def main() -> int:
    entries = json.loads((OUT / "msgids.json").read_text(encoding="utf-8"))
    translated = {}
    for path in sorted((OUT / "out").glob("chunk_*.json")):
        data = json.loads(path.read_text(encoding="utf-8-sig"))
        for key, value in data.items():
            translated[int(key)] = value

    missing = [i for i in range(len(entries)) if i not in translated]
    if missing and TARGET.exists():
        recovered = recover_from_po(TARGET, entries)
        for index, text in recovered.items():
            if index not in translated:
                translated[index] = text
        filled = len(recovered) - (len(entries) - len(missing))
        if filled > 0:
            print(f"recovered {filled} entries from {TARGET.name}")
        missing = [i for i in range(len(entries)) if i not in translated]
    if missing:
        print(f"missing {len(missing)} entries, first: {missing[:10]}", file=sys.stderr)
        return 1

    bad_placeholders = []
    for i, entry in enumerate(entries):
        source = entry["msgid"]
        target = translated[i]
        if PLACEHOLDER.findall(source) != PLACEHOLDER.findall(target):
            bad_placeholders.append(
                (i, PLACEHOLDER.findall(source), PLACEHOLDER.findall(target))
            )
    if bad_placeholders:
        print(f"{len(bad_placeholders)} placeholder mismatches:", file=sys.stderr)
        for item in bad_placeholders[:10]:
            print(f"  {item}", file=sys.stderr)
        return 1

    known = {entry["msgid"] for entry in entries}
    extras = load_extras(known)

    # Two buttons read the same and a guide is not a construction guide: the
    # override wins over whatever the chunk pass wrote (#1702).
    by_source = {entry["msgid"]: index for index, entry in enumerate(entries)}
    for source, text in OVERRIDES.items():
        if source in by_source:
            translated[by_source[source]] = text
        if source in extras:
            extras[source] = text

    lines = [
        "# HammerForge's interface, Simplified Chinese (#1702).",
        "# Written by tools/i18n/merge_po.py from the translation chunks.",
        "# docs/translating.md says how a language is kept up to date.",
        'msgid ""',
        'msgstr ""',
        '"Project-Id-Version: HammerForge\\n"',
        '"Language: zh_CN\\n"',
        '"MIME-Version: 1.0\\n"',
        '"Content-Type: text/plain; charset=UTF-8\\n"',
        '"Content-Transfer-Encoding: 8bit\\n"',
        '"Plural-Forms: nplurals=2; plural=(n != 1);\\n"',
        "",
    ]

    for i, entry in enumerate(entries):
        text = translated[i].strip("\n")
        source = entry["msgid"]
        if not text:
            text = source
        if entry["plural"]:
            lines.append(f'msgid "{escape(source)}"')
            lines.append(f'msgid_plural "{escape(entry["plural"])}"')
            lines.append(f'msgstr[0] "{escape(text)}"')
            lines.append(f'msgstr[1] "{escape(text)}"')
        else:
            lines.append(f'msgid "{escape(source)}"')
            lines.append(f'msgstr "{escape(text)}"')
        lines.append("")

    for source, text in extras.items():
        lines.append(f'msgid "{escape(source)}"')
        lines.append(f'msgstr "{escape(text)}"')
        lines.append("")

    TARGET.write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print(f"wrote {TARGET.relative_to(ROOT)}: {len(entries)} entries + {len(extras)} extras")
    return 0


if __name__ == "__main__":
    sys.exit(main())

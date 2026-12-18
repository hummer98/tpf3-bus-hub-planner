#!/usr/bin/env python3
"""Make tests/fixtures/age_forms.json from the game's base.mo files.

    python3 tools/age_forms.py [path/to/base/strings]

A vehicle row shows its age as api.engine.util.formatAge writes it, in
whole years or months, with base.mo's "{} year" / "{} month" (and the
"{count} ..." pair) of the language the game runs in. section.VEH_AGE_WIDEST
holds the widest of these over every language, so the row keeps room for
it in each (tests/run_game.lua). The file lists, per language, every form
(all plural forms) with the widest numbers a game shows: 11 months and 199
years (a vehicle over 199 years is past any game from 1900).
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mo  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "tests", "fixtures", "age_forms.json")
STRINGS_DIR = os.path.expanduser(
    "~/.local/share/Steam/steamapps/common/Transport Fever 3/base/strings")

# msgid -> (its English plural, the number put in its placeholder)
FORMS = {"{} year": ("{} years", "199"), "{} month": ("{} months", "11"),
         "{count} month": ("{count} months", "11")}


def forms(strings_dir):
    out = {}
    for lang in sorted(os.listdir(strings_dir)):
        path = os.path.join(strings_dir, lang, "LC_MESSAGES", "base.mo")
        if not os.path.isfile(path):
            continue
        found = {}
        for ctx, msgid, plural, strs in mo.read_mo(path):
            if ctx is None and msgid in FORMS:
                found[msgid] = [s for s in strs if s]
        got = set()
        for msgid, (plural, num) in FORMS.items():
            # no translation (English's base.mo has none of these): the
            # msgid and its English plural, as gettext gives them
            texts = found.get(msgid) or [msgid, plural]
            for t in texts:
                got.add(t.replace("{count}", num).replace("{}", num))
        out[lang] = sorted(got)
    return out


def main(argv):
    strings_dir = argv[1] if len(argv) > 1 else STRINGS_DIR
    out = forms(strings_dir)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent="\t", sort_keys=True)
        f.write("\n")
    print("wrote %s: %d languages" % (os.path.relpath(OUT, ROOT), len(out)))


if __name__ == "__main__":
    main(sys.argv)

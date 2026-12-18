#!/usr/bin/env python3
"""Look up the game's own words in a language: the entries of its base.mo
whose English msgid holds one of the words given.

    python3 tools/i18n_terms.py <lang> <English word>... [--max N] [--base DIR]

    python3 tools/i18n_terms.py de "Line Manager" depot terminal

Prints "msgid => msgstr" (a plural entry's forms joined by " | "), the
shortest msgids first, at most --max per word (40). The words match
without regard to case. DIR is the game's base/strings (the installed
game's by default). A translation of the planner takes the game's word
where the game has one (路線 = Line, 車庫 = Depot, ...).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mo  # noqa: E402

BASE = os.path.expanduser(
    "~/.local/share/Steam/steamapps/common/Transport Fever 3/base/strings")


def lookup(entries, word, limit=40):
    """The (msgid, text) of the entries whose msgid holds word, shortest
    first."""
    w = word.lower()
    hits = []
    for ctx, msgid, plural, strs in entries:
        if w in msgid.lower() or (plural and w in plural.lower()):
            text = " | ".join(s for s in strs if s) or "(no translation)"
            label = msgid if ctx is None else "%s [%s]" % (msgid, ctx)
            hits.append((label, text))
    hits.sort(key=lambda h: (len(h[0]), h[0]))
    return hits[:limit]


def main(argv):
    args, limit, base = [], 40, BASE
    i = 1
    while i < len(argv):
        if argv[i] == "--max" and i + 1 < len(argv):
            limit = int(argv[i + 1])
            i += 2
        elif argv[i] == "--base" and i + 1 < len(argv):
            base = argv[i + 1]
            i += 2
        else:
            args.append(argv[i])
            i += 1
    if len(args) < 2:
        print(__doc__.strip())
        return 2
    lang, words = args[0], args[1:]
    path = os.path.join(base, lang, "LC_MESSAGES", "base.mo")
    if not os.path.isfile(path):
        print("no base.mo for %s: %s" % (lang, path))
        return 1
    entries = mo.read_mo(path)
    for word in words:
        hits = lookup(entries, word, limit)
        print("== %s (%d)" % (word, len(hits)))
        for msgid, text in hits:
            print("%s => %s" % (msgid.replace("\n", "\\n"),
                                text.replace("\n", "\\n")))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

#!/usr/bin/env python3
"""Check one language's block of strings.json, key by key.

    python3 tools/i18n_check.py <lang> [--quick] [--strings PATH]

What it checks (docs/i18n.md):
  1. the keys are en's, no value is empty, each value has en's
     placeholders ({group}, {n}, ...) and en's number of line breaks;
  2. every character is in the language's font (Lato or Noto Sans CJK),
     and none is U+2011;
  3. the tooltips' lines are within 800 at the tooltip font, and the text
     much wider than its English is listed as a note
     (luajit tests/i18n_widths.lua <lang>);
  4. the window's layout tests in that language
     (luajit tests/run_game.lua, narrowed to it by BHP_LANGS): a row past
     its card, a word past its button. Skipped with --quick (about a
     minute).
Prints one line per problem: "<lang> <key>: <what>". Exit code 0 when there
is none. 3 and 4 read the repository's strings.json, so --strings (another
file) runs 1 and 2 only.
"""
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import i18n_lib  # noqa: E402

ROOT = i18n_lib.ROOT


def static_problems(strings, lang, fonts=None):
    """1 and 2: (lang, key, message) for each problem."""
    fonts = fonts if fonts is not None else i18n_lib.load_fonts()
    out = []
    if lang not in i18n_lib.GAME_LANGUAGES:
        out.append((lang, "-", "not one of the game's languages: %s" %
                    " ".join(i18n_lib.GAME_LANGUAGES)))
    out += i18n_lib.check_structure(strings, lang)
    if not isinstance(strings.get(lang), dict):
        return out
    out += i18n_lib.check_glyphs(strings, lang, fonts)
    if lang == "en":
        out += i18n_lib.check_english_symbols(strings)
    return out


def run(cmd, env=None):
    p = subprocess.run(cmd, cwd=ROOT, env=env, capture_output=True,
                       text=True)
    return p.returncode, p.stdout + p.stderr


def width_lines(lang):
    """3: (problems, notes) as printed by tests/i18n_widths.lua."""
    code, out = run(["luajit", "tests/i18n_widths.lua", lang])
    problems = [l[len("PROBLEM "):] for l in out.splitlines()
                if l.startswith("PROBLEM ")]
    notes = [l[len("NOTE "):] for l in out.splitlines()
             if l.startswith("NOTE ")]
    if code != 0 and not problems:
        problems.append("%s -: tests/i18n_widths.lua failed: %s" % (
            lang, out.strip()[-500:]))
    return problems, notes


def layout_failures(lang):
    """4: the failing tests of tests/run_game.lua in that language, each
    with the line that says why."""
    env = dict(os.environ, BHP_LANGS=lang)
    code, out = run(["luajit", "tests/run_game.lua"], env=env)
    lines = out.splitlines()
    fails = []
    for i, l in enumerate(lines):
        if l.startswith("FAIL "):
            why = lines[i + 1].strip() if i + 1 < len(lines) else ""
            fails.append("%s test: %s\n    %s" % (lang, l[5:], why))
    if code != 0 and not fails:
        fails.append("%s -: tests/run_game.lua failed: %s" % (
            lang, out.strip()[-500:]))
    return fails


def main(argv):
    args = [a for a in argv[1:] if not a.startswith("--")]
    quick = "--quick" in argv
    path = None
    if "--strings" in argv:
        i = argv.index("--strings")
        path = argv[i + 1] if i + 1 < len(argv) else None
        args = [a for a in args if a != path]
    if len(args) != 1:
        print(__doc__.strip())
        return 2
    lang = args[0]
    strings = i18n_lib.load_strings(path or i18n_lib.STRINGS)
    bad = 0
    for l, key, msg in static_problems(strings, lang):
        print("%s %s: %s" % (l, key, msg))
        bad += 1
    if path is None and isinstance(strings.get(lang), dict):
        problems, notes = width_lines(lang)
        for p in problems:
            print(p)
        bad += len(problems)
        for n in notes:
            print("note: " + n)
        if not quick:
            for f in layout_failures(lang):
                print(f)
                bad += 1
    print("%s: %d problem(s)" % (lang, bad))
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))

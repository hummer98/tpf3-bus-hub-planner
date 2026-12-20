"""The checks of strings.json's languages, shared by tools/i18n_check.py and
the unit tests (tests/test_i18n.py, tests/test_glyphs.py).

Each check takes the whole strings.json (language -> key -> text) and the
language to look at, and returns problems as (language, key, message), so
a translator sees which key of which language to change. English is the
reference: every language has its keys, its placeholders and its line
breaks.
"""
import json
import os
import re

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
STRINGS = os.path.join(ROOT, "strings.json")
FONT_TABLES = os.path.join(ROOT, "tests", "fixtures", "font_tables.json")

# The game's 13 languages (base/strings/<code>; locale/<code>.lang.lua).
GAME_LANGUAGES = ("en", "ja", "de", "es", "fr", "it", "ko", "nl", "pl",
                  "pt_BR", "ru", "zh_CN", "zh_TW")
# Drawn with a Noto Sans CJK font: their text is counted as Japanese is
# (section.textWidth) and joins sentences by their own full stop.
CJK_LANGUAGES = ("ja", "ko", "zh_CN", "zh_TW")

# present.format's placeholders: {name}, letters and digits
PLACEHOLDER = re.compile(r"\{([A-Za-z0-9]+)\}")
# What goes between two sentences: "" or spaces (model.sentenceSep); the
# one key whose value may be empty
MAY_BE_EMPTY = {"BHP_SENTENCE_SEP"}
# The replace confirmation's body: the dialog wraps CJK text at any
# character, so a translation may add a break where a word would be cut;
# it keeps every one of en's. en's lines are told apart by their
# placeholders: two that en puts on different lines stay on different
# lines, in en's order (a line of en with none is not followed)
MORE_BREAKS_OK = {"BHP_REPLACE_BODY", "BHP_REPLACE_BODY_NOSELL"}
# U+2011 (the non-breaking hyphen): Lato does not have it
NO_CHARS = {"\u2011": "U+2011 non-breaking hyphen (not in Lato)"}
# The symbols the English text and the Lua code may use past ASCII: Lato
# and every Noto Sans CJK font have them (measured again by
# tests/test_glyphs.py's FontCheck), so they show in every language.
ALLOWED = set("·×–—−←↑→↓↔↗□…•")


def load_strings(path=STRINGS):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def load_fonts(path=FONT_TABLES):
    """language -> set of code points its font has."""
    with open(path, encoding="utf-8") as f:
        t = json.load(f)
    sets = {}
    for key, runs in t["charsets"].items():
        cps = set()
        for a, b in runs:
            cps.update(range(a, b + 1))
        sets[key] = cps
    return {lang: sets[t["charset_of"][fam]]
            for lang, fam in t["languages"].items()}


def languages(strings):
    """strings.json's languages: en, ja, then the rest in name order."""
    first = [l for l in ("en", "ja") if l in strings]
    return first + sorted(l for l in strings if l not in first)


def check_structure(strings, lang):
    """Keys as en's, no empty value, the same placeholders and line breaks
    as en."""
    out = []
    en = strings.get("en", {})
    tr = strings.get(lang)
    if not isinstance(tr, dict):
        return [(lang, "-", "no block for the language")]
    for key in sorted(set(en) - set(tr)):
        out.append((lang, key, "missing (en: %r)" % en[key]))
    for key in sorted(set(tr) - set(en)):
        out.append((lang, key, "not in en (a key en does not have)"))
    for key in sorted(set(en) & set(tr)):
        v, e = tr[key], en[key]
        if not isinstance(v, str):
            out.append((lang, key, "not a string"))
            continue
        if key in MAY_BE_EMPTY:
            if v.strip() != "":
                out.append((lang, key, "only \"\" or spaces: %r" % v))
            continue
        if v.strip() == "":
            out.append((lang, key, "empty"))
            continue
        want, got = sorted(set(PLACEHOLDER.findall(e))), sorted(set(PLACEHOLDER.findall(v)))
        if want != got:
            out.append((lang, key, "placeholders %s, en has %s" % (
                " ".join("{%s}" % p for p in got) or "none",
                " ".join("{%s}" % p for p in want) or "none")))
        if key in MORE_BREAKS_OK and v.count("\n") >= e.count("\n"):
            lost = dropped_break(e, v)
            if lost:
                out.append((lang, key, "{%s} and {%s} not on lines in en's "
                            "order: en breaks the line between them" % lost))
        elif v.count("\n") != e.count("\n"):
            out.append((lang, key, "%d line breaks, en has %d" % (
                v.count("\n"), e.count("\n"))))
    return out


def dropped_break(en, text):
    """The first two placeholders en puts on different lines that text puts
    on one line or in the other order, or None: a break of en's is kept
    when every placeholder of a later line of en is on a later line of
    text."""
    def line_of(s):
        at = {}
        for i, line in enumerate(s.split("\n")):
            for p in PLACEHOLDER.findall(line):
                at.setdefault(p, i)
        return at
    e, t = line_of(en), line_of(text)
    names = sorted(e, key=lambda p: (e[p], en.index("{%s}" % p)))
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            if e[a] < e[b] and a in t and b in t and not t[a] < t[b]:
                return a, b
    return None


def bad_chars(text, have):
    """The characters of text the font (a set of code points) lacks, and
    the ones no language may use."""
    return sorted({c for c in text if c not in "\t\n"
                   and (ord(c) not in have or c in NO_CHARS)})


def check_glyphs(strings, lang, fonts):
    """Every character of the language's text is in its font."""
    out = []
    have = fonts.get(lang)
    if have is None:
        return [(lang, "-", "not a language of the game (no font)")]
    for key, v in sorted(strings.get(lang, {}).items()):
        if not isinstance(v, str):
            continue
        bad = bad_chars(v, have)
        if bad:
            out.append((lang, key, "not in the font: %s" % " ".join(
                NO_CHARS.get(c, "%s U+%04X" % (c, ord(c))) for c in bad)))
    return out


def check_english_symbols(strings):
    """English shows wherever a language lacks a key: ASCII and ALLOWED
    only."""
    out = []
    for key, v in sorted(strings.get("en", {}).items()):
        bad = sorted({c for c in v if not (" " <= c <= "~" or c in "\t\n"
                                          or c in ALLOWED)})
        if bad:
            out.append(("en", key, "not ASCII or ALLOWED: %s" % " ".join(bad)))
    return out

"""The planner's text and the symbols its code puts on screen must be in the
game's fonts: python3 -m unittest discover -s tests

The game draws a glyph its language's font lacks as "?" and does not fall
back to another font (an English game showed "? Stops: 2" for "▸ Stops: 2",
and "?" for ＋ and ⤢). The Latin-script languages and Russian use Lato;
Japanese, Chinese and Korean use Noto Sans CJK (base/content/locale.zip,
locale/*.lang.lua). Each language's strings may use only what its own font
has (tests/fixtures/font_tables.json, made by tools/font_tables.py). The
English strings show wherever a language lacks a key, and the string
literals in the Lua code show in every language: both may use only ASCII
and glyphs that Lato and every Noto Sans CJK font have (ALLOWED). Lua text
that never reaches the screen (the e2e commands' replies, literals only
compared or measured) is left out: NOT_SCANNED and NOT_DRAWN below.
"""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))
import font_tables  # noqa: E402
import i18n_lib  # noqa: E402

# Non-ASCII glyphs found in Lato (Regular, Bold, Light, Medium have one
# charset) and in all eight Noto Sans CJK jp/kr/sc/tc Regular/Bold fonts,
# measured with fc-query on the game's locale.zip (2026-11-28).
# FontCheck below measures it again where the game is installed.
ALLOWED = i18n_lib.ALLOWED

LOCALE_ZIP = os.path.expanduser(
    "~/.local/share/Steam/steamapps/common/Transport Fever 3/base/content/"
    "locale.zip")


def bad_chars(text):
    return sorted({c for c in text
                   if not (" " <= c <= "~" or c in "\t\n" or c in ALLOWED)})


def lua_strings(src):
    """The string literals of Lua source, comments left out."""
    out, i, n = [], 0, len(src)
    long_open = re.compile(r"\[(=*)\[")
    while i < n:
        if src.startswith("--", i):
            m = long_open.match(src, i + 2)
            if m:
                end = src.find("]" + m.group(1) + "]", m.end())
                i = n if end < 0 else end + len(m.group(1)) + 2
            else:
                end = src.find("\n", i)
                i = n if end < 0 else end
            continue
        c = src[i]
        if c in "\"'":
            j, buf = i + 1, []
            while j < n and src[j] != c:
                if src[j] == "\\":
                    buf.append(src[j:j + 2])
                    j += 2
                    continue
                buf.append(src[j])
                j += 1
            out.append("".join(buf))
            i = j + 1
            continue
        m = long_open.match(src, i)
        if m:
            end = src.find("]" + m.group(1) + "]", m.end())
            end = n if end < 0 else end
            out.append(src[m.end():end])
            i = end + len(m.group(1)) + 2
            continue
        i += 1
    return out


# Lua files whose literals never reach the screen: the remote probe's
# commands (e2e_bridge.lua runs them, e2e_proto.lua checks their arguments
# and lists their descriptions). Their text goes back to the probe as a
# reply, an error or a command's description (remote_probe_ext.lua), so a
# Japanese button name in it (1 編成増やす, 両回りループ) is read by the
# e2e, not drawn by the game.
# The skip holds only while these files draw nothing:
# test_skipped_files_draw_nothing fails once one makes a widget
# (builtin.<Widget>, a TextView, a notice), and the file then needs its
# literals checked again.
NOT_SCANNED = re.compile(r"(^|/)e2e_[^/]*\.lua$")
DRAWS = re.compile(r"\bbuiltin\.[A-Z]|TextView|openNotice|createElement")

# Single literals that are compared or measured, not drawn: model.sentenceSep
# looks at the end of a translated sentence (ja 。 ） 」) to leave out the
# space after it; section.JA's words set the route switch's least width
# (section.segWidth; the window draws strings.json's text). Each pair is (file, literal); test_not_drawn_literals_are_still_
# there drops a pair whose literal is gone.
NOT_DRAWN = (
    ("content/gui/bus_hub_planner/model.lua", "\u3002"),
    ("content/gui/bus_hub_planner/model.lua", "\uff09"),
    ("content/gui/bus_hub_planner/model.lua", "\u300d"),
    ("content/gui/bus_hub_planner/section.lua", "\u6a19\u6e96"),
    ("content/gui/bus_hub_planner/section.lua", "\u30ab\u30b9\u30bf\u30e0"),
)


def scan_lua(content, root=ROOT):
    """The literals with glyphs the fonts lack, by file (relative to root),
    and the files scanned."""
    bad, seen = {}, []
    for path in glob.glob(os.path.join(content, "**", "*.lua"),
                          recursive=True):
        rel = os.path.relpath(path, root).replace(os.sep, "/")
        if NOT_SCANNED.search(rel):
            continue
        seen.append(rel)
        with open(path, encoding="utf-8") as f:
            for s in lua_strings(f.read()):
                if bad_chars(s) and (rel, s) not in NOT_DRAWN:
                    bad.setdefault(rel, []).append(s)
    return bad, seen


class LuaStringsTest(unittest.TestCase):
    # the scanner itself: comments out, every kind of literal in
    def test_finds_literals_and_skips_comments(self):
        src = ('-- ▸ a comment\nlocal a = "x\\"▲" .. \'y\' --[[ ⤢\n ]] '
               '.. [[z]] .. [==[w]==]\n')
        self.assertEqual(lua_strings(src), ['x\\"▲', "y", "z", "w"])

    def test_bad_chars_flags_what_the_fonts_lack(self):
        self.assertEqual(bad_chars("▸ Stops: 2 ＋ ⤢ ↶"), ["↶", "▸", "⤢", "＋"])
        self.assertEqual(bad_chars("→ Trams 45 seats × 4 · 0/45 − +"), [])


class GlyphTest(unittest.TestCase):
    def test_english_strings_use_only_glyphs_every_font_has(self):
        self.assertEqual(i18n_lib.check_english_symbols(
            i18n_lib.load_strings()), [])

    def test_every_language_uses_only_its_fonts_glyphs(self):
        strings = i18n_lib.load_strings()
        fonts = i18n_lib.load_fonts()
        for lang in i18n_lib.languages(strings):
            self.assertEqual(i18n_lib.check_glyphs(strings, lang, fonts), [],
                             lang)

    def test_a_glyph_the_language_font_lacks_fails_by_language_and_key(self):
        # the check bites: a made-up German block with ▸, U+2011 and a
        # Hangul syllable (not in Lato); Korean with the same Hangul (in
        # Noto Sans CJK kr), Russian with Cyrillic (in Lato)
        fonts = i18n_lib.load_fonts()
        strings = {"en": {"BHP_A": "Stops", "BHP_B": "a-b", "BHP_C": "x"},
                   "de": {"BHP_A": "\u25b8 Haltestellen",
                          "BHP_B": "a\u2011b", "BHP_C": "\ud55c"},
                   "ko": {"BHP_A": "\uc815\ub958\uc7a5", "BHP_B": "a-b",
                          "BHP_C": "\ud55c"},
                   "ru": {"BHP_A": "\u041e\u0441\u0442\u0430\u043d\u043e\u0432\u043a\u0438 \u00ab\u201e",
                          "BHP_B": "a-b", "BHP_C": "x"}}
        self.assertEqual(i18n_lib.check_glyphs(strings, "de", fonts), [
            ("de", "BHP_A", "not in the font: \u25b8 U+25B8"),
            ("de", "BHP_B", "not in the font: U+2011 non-breaking hyphen "
                            "(not in Lato)"),
            ("de", "BHP_C", "not in the font: \ud55c U+D55C")])
        self.assertEqual(i18n_lib.check_glyphs(strings, "ko", fonts), [])
        self.assertEqual(i18n_lib.check_glyphs(strings, "ru", fonts), [])
        # no such language of the game
        self.assertEqual(i18n_lib.check_glyphs(strings, "xx", fonts),
                         [("xx", "-", "not a language of the game (no font)")])
        # English: ASCII and ALLOWED only
        strings["en"]["BHP_D"] = "\u00e4"
        self.assertEqual(i18n_lib.check_english_symbols(strings),
                         [("en", "BHP_D", "not ASCII or ALLOWED: \u00e4")])

    def test_font_table_has_what_the_fonts_were_measured_to_have(self):
        # the fixture: 13 languages, Lato for the Latin ones and Russian
        # with the letters of their alphabets, not U+2011 nor Hangul (the
        # fonts measured with fc-query, 2026-12-18); Noto CJK with Hangul,
        # the CJK and the symbols of the Latin languages
        fonts = i18n_lib.load_fonts()
        self.assertEqual(sorted(fonts), sorted(i18n_lib.GAME_LANGUAGES))
        lato = fonts["de"]
        for lang in ("en", "es", "fr", "it", "nl", "pl", "pt_BR", "ru"):
            self.assertIs(fonts[lang], lato, lang)
        for c in ("\u00e4\u00f6\u00fc\u00df\u00e9\u00e8\u00ea\u00e0\u00e7\u0142\u0105\u0119\u015b\u017a\u017c"
                  "\u0144\u00f3\u0107\u201e\u201c\u201d\u00ab\u00bb\u201a\u2018\u2019\u20ac"
                  "\u0416\u044f\u0451") + "".join(sorted(ALLOWED)):
            self.assertIn(ord(c), lato, c)
        self.assertNotIn(0x2011, lato)
        self.assertNotIn(0xD55C, lato)
        for lang in ("ja", "ko", "zh_CN", "zh_TW"):
            have = fonts[lang]
            for c in "\ud55c\u4e2d\u7e41\u3042\u00e4\u0416\u00b7\u00d7\u2013\u2014\u2026" + "".join(sorted(ALLOWED)):
                self.assertIn(ord(c), have, (lang, c))

    def test_lua_ui_literals_use_only_glyphs_every_font_has(self):
        bad, seen = scan_lua(os.path.join(ROOT, "content"))
        self.assertTrue(seen)
        self.assertEqual(bad, {})

    def test_skipped_files_draw_nothing(self):
        files = [p for p in glob.glob(os.path.join(ROOT, "content", "**",
                                                   "*.lua"), recursive=True)
                 if NOT_SCANNED.search(p.replace(os.sep, "/"))]
        self.assertTrue(files)
        draws = {}
        for path in files:
            with open(path, encoding="utf-8") as f:
                found = DRAWS.findall(f.read())
            if found:
                draws[os.path.relpath(path, ROOT)] = sorted(set(found))
        self.assertEqual(draws, {})
        self.assertTrue(DRAWS.search('local t = builtin.TextView{ text = "x" }'))

    def test_not_drawn_literals_are_still_there(self):
        # an entry of NOT_DRAWN whose literal is gone would let the same
        # glyph back in elsewhere in that file unnoticed: drop it then
        found = set()
        for rel, s in NOT_DRAWN:
            with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
                if s in lua_strings(f.read()):
                    found.add((rel, s))
        self.assertEqual(set(NOT_DRAWN) - found, set())

    def test_a_drawn_literal_the_fonts_lack_fails(self):
        # the check bites: a UI file with "▸" and a model.lua with "。" in a
        # literal other than the listed ones are caught; e2e_*.lua is not
        with tempfile.TemporaryDirectory() as tmp:
            d = os.path.join(tmp, "content", "gui", "bus_hub_planner")
            os.makedirs(d)
            files = {"ui.lua": 'local t = "\u25b8 Stops"\n',
                     "model.lua": 'if tail == "\u3002" then end\n'
                                  'local x = "a\u3002"\n',
                     "e2e_proto.lua": 'local d = "\u4e21\u56de\u308a"\n'}
            for name, src in files.items():
                with open(os.path.join(d, name), "w", encoding="utf-8") as f:
                    f.write(src)
            bad, seen = scan_lua(os.path.join(tmp, "content"), root=tmp)
            self.assertEqual(sorted(seen), [
                "content/gui/bus_hub_planner/model.lua",
                "content/gui/bus_hub_planner/ui.lua"])
            self.assertEqual(bad, {
                "content/gui/bus_hub_planner/ui.lua": ["\u25b8 Stops"],
                "content/gui/bus_hub_planner/model.lua": ["a\u3002"]})


def charset(path):
    out = subprocess.run(["fc-query", "--format=%{charset}", path],
                         capture_output=True, text=True, check=True).stdout
    cps = set()
    for r in out.split():
        a, _, b = r.partition("-")
        cps.update(range(int(a, 16), int(b or a, 16) + 1))
    return cps


@unittest.skipUnless(os.path.exists(LOCALE_ZIP) and shutil.which("fc-query"),
                     "the game's locale.zip or fc-query is not here")
class FontCheck(unittest.TestCase):
    # ALLOWED must stay what the fonts have: every face of Lato and of Noto
    # Sans CJK (the UI uses Bold too). The Mono fonts are left out: the
    # planner's styles never ask for them.
    def test_allowed_glyphs_are_in_lato_and_noto_cjk(self):
        with tempfile.TemporaryDirectory() as tmp, \
                zipfile.ZipFile(LOCALE_ZIP) as z:
            fonts = [n for n in z.namelist()
                     if n.startswith(("locale/Lato2OFL/Lato-",
                                      "locale/Noto/NotoSansCJK"))
                     and n.endswith((".ttf", ".otf"))]
            self.assertEqual(len(fonts), 20, fonts)
            for name in fonts:
                cps = charset(z.extract(name, tmp))
                missing = sorted(c for c in ALLOWED if ord(c) not in cps)
                self.assertEqual(missing, [], name)

    def test_font_table_is_what_the_fonts_give(self):
        # tests/fixtures/font_tables.json is still the game's fonts (run
        # tools/font_tables.py after a game update that changes them)
        with open(font_tables.OUT, encoding="utf-8") as f:
            have = json.load(f)
        self.assertEqual(have, json.loads(json.dumps(
            font_tables.build(LOCALE_ZIP))))

    def test_font_table_parser_agrees_with_fc_query(self):
        # tools/font_tables.py reads the cmap itself: Lato Regular's and
        # Noto Sans CJK kr Regular's code points as fc-query gives them
        with tempfile.TemporaryDirectory() as tmp, \
                zipfile.ZipFile(LOCALE_ZIP) as z:
            for name in ("locale/Lato2OFL/Lato-Regular.ttf",
                         "locale/Noto/NotoSansCJKkr-Regular.otf"):
                data = z.read(name)
                cm = font_tables.cmap(data, font_tables.tables(data))
                fc = charset(z.extract(name, tmp))
                # (fc-query leaves out the control characters a cmap may
                # map, U+0000 in Lato)
                mine = {c for c in cm if c >= 0x20}
                self.assertEqual(mine ^ {c for c in fc if c >= 0x20}, set(),
                                 name)


if __name__ == "__main__":
    unittest.main()

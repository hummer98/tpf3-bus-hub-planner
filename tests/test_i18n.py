"""strings.json's languages against English, and the translators' tools:
python3 -m unittest discover -s tests

Every language of strings.json has en's keys, no empty value, en's
placeholders and en's line breaks, and no tooltip wider than the screen. What
the window draws is measured in tests/run_game.lua (with section.textWidth, by
which the window gives it its room).
"""
import io
import json
import os
import struct
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))
import age_forms  # noqa: E402
import i18n_check  # noqa: E402
import i18n_lib  # noqa: E402
import i18n_terms  # noqa: E402
import mo  # noqa: E402


def write_mo(path, entries):
    """A .mo file of (msgid, msgstr) pairs; a msgid with "\\0" is a plural
    pair, a msgstr with "\\0" its forms (gettext's layout)."""
    entries = sorted(entries)
    n = len(entries)
    ids = b""
    strs = b""
    id_tab, str_tab = [], []
    for k, v in entries:
        kb, vb = k.encode("utf-8"), v.encode("utf-8")
        id_tab.append((len(kb), len(ids)))
        ids += kb + b"\0"
        str_tab.append((len(vb), len(strs)))
        strs += vb + b"\0"
    head = 28
    o_ids = head
    o_strs = o_ids + 8 * n
    o_data = o_strs + 8 * n
    out = struct.pack("<IIIIIII", 0x950412DE, 0, n, o_ids, o_strs, 0, 0)
    for ln, off in id_tab:
        out += struct.pack("<II", ln, o_data + off)
    for ln, off in str_tab:
        out += struct.pack("<II", ln, o_data + len(ids) + off)
    out += ids + strs
    with open(path, "wb") as f:
        f.write(out)


class StringsTest(unittest.TestCase):
    def test_every_language_has_ens_keys_placeholders_and_line_breaks(self):
        strings = i18n_lib.load_strings()
        self.assertIn("en", strings)
        self.assertIn("ja", strings)
        for lang in i18n_lib.languages(strings):
            self.assertEqual(i18n_lib.check_structure(strings, lang), [], lang)

    def test_only_the_games_languages(self):
        strings = i18n_lib.load_strings()
        self.assertEqual(sorted(set(strings) - set(i18n_lib.GAME_LANGUAGES)),
                         [])
        # the font table knows each of them
        self.assertEqual(sorted(i18n_lib.load_fonts()),
                         sorted(i18n_lib.GAME_LANGUAGES))

    def test_sentence_separator_is_empty_or_spaces(self):
        strings = i18n_lib.load_strings()
        for lang in i18n_lib.languages(strings):
            self.assertEqual(strings[lang]["BHP_SENTENCE_SEP"].strip(), "",
                             lang)

    def test_the_check_names_the_language_and_the_key(self):
        # the checks bite: a made-up language with each kind of fault
        strings = {
            "en": {"BHP_A": "{group}: needs {n} more", "BHP_B": "one\ntwo",
                   "BHP_C": "Stops", "BHP_D": "x", "BHP_SENTENCE_SEP": " "},
            "xx": {"BHP_A": "{gruppe}: {n}", "BHP_B": "eins zwei",
                   "BHP_C": " ", "BHP_E": "y", "BHP_SENTENCE_SEP": "."},
        }
        self.assertEqual(i18n_lib.check_structure(strings, "xx"), [
            ("xx", "BHP_D", "missing (en: 'x')"),
            ("xx", "BHP_E", "not in en (a key en does not have)"),
            ("xx", "BHP_A", "placeholders {gruppe} {n}, en has {group} {n}"),
            ("xx", "BHP_B", "0 line breaks, en has 1"),
            ("xx", "BHP_C", "empty"),
            ("xx", "BHP_SENTENCE_SEP", "only \"\" or spaces: '.'"),
        ])
        # the same placeholders in another order, and a separator "": fine
        strings["yy"] = {"BHP_A": "{n} mehr: {group}", "BHP_B": "a\nb",
                         "BHP_C": "Haltestellen", "BHP_D": "x",
                         "BHP_SENTENCE_SEP": ""}
        self.assertEqual(i18n_lib.check_structure(strings, "yy"), [])
        # no block, a value that is not a string
        self.assertEqual(i18n_lib.check_structure(strings, "zz"),
                         [("zz", "-", "no block for the language")])
        strings["yy"]["BHP_D"] = 3
        self.assertEqual(i18n_lib.check_structure(strings, "yy"),
                         [("yy", "BHP_D", "not a string")])

    def test_the_replace_dialog_may_break_its_first_sentence(self):
        # the dialog wraps CJK text at any character: a translation of its
        # body may add a break between words, never drop one of en's
        key = sorted(i18n_lib.MORE_BREAKS_OK)[0]
        strings = {"en": {key: "a {n}.\nb {c}"},
                   "xx": {key: "{n}\na\nb {c}"},
                   "yy": {key: "a {n}. b {c}"},
                   # as many breaks as en, or more, but en's one dropped
                   "zz": {key: "a\n{n}. b {c}"},
                   "ww": {key: "a\n{n}\nb {c}\nd"},
                   # en's lines the other way round
                   "vv": {key: "b {c}\na {n}."}}
        self.assertEqual(i18n_lib.check_structure(strings, "xx"), [])
        self.assertEqual(i18n_lib.check_structure(strings, "yy"),
                         [("yy", key, "0 line breaks, en has 1")])
        lost = "{n} and {c} not on lines in en's order: en breaks the line between them"
        self.assertEqual(i18n_lib.check_structure(strings, "zz"), [("zz", key, lost)])
        self.assertEqual(i18n_lib.check_structure(strings, "ww"), [])
        self.assertEqual(i18n_lib.check_structure(strings, "vv"), [("vv", key, lost)])
        # a key not in the set keeps en's count exactly
        strings = {"en": {"BHP_X": "a {n}.\nb"}, "xx": {"BHP_X": "{n}\na\nb"}}
        self.assertEqual(i18n_lib.check_structure(strings, "xx"),
                         [("xx", "BHP_X", "2 line breaks, en has 1")])
        # only the dialog's body keys
        self.assertEqual(i18n_lib.MORE_BREAKS_OK,
                         {"BHP_REPLACE_BODY", "BHP_REPLACE_BODY_NOSELL"})

    def test_no_tooltip_is_wider_than_the_screen(self):
        strings = i18n_lib.load_strings()
        widths = i18n_check.table.Table()
        for lang in i18n_lib.languages(strings):
            problems, notes = i18n_check.width_lines(strings, lang, widths)
            self.assertEqual(problems, [], lang)
            # the setting's long tooltip is broken into lines easy to read
            self.assertEqual([n for n in notes if "BHP_SET_TRACE_LOG_TIP: a "
                              "tooltip line" in n], [], lang)

    def test_the_width_check_names_the_language_and_the_key(self):
        # the check bites: made-up tooltips, an em being 19 px at the
        # text size large and 14 at small
        en = {"BHP_TIP_A": "a", "BHP_TIP_B": "a", "BHP_TIP_C": "a",
              "BHP_MODE_BUS": "Buses", "BHP_SET_X_TIP": "a", "BHP_D": "a"}
        em = "\u3042"  # 1 em wide
        xx = dict(en, BHP_TIP_A=em * 101, BHP_TIP_B="a\n" + em * 60,
                  BHP_TIP_C=em * 50 + "\n" + em * 50,
                  BHP_MODE_BUS="Omnibusverkehrsmittel", BHP_D=None)
        problems, notes = i18n_check.width_lines({"en": en, "xx": xx}, "xx")
        self.assertEqual(problems, [
            "xx BHP_TIP_A: a tooltip line is 1919 wide at the text size "
            "large, the screen has room for 1912"])
        self.assertIn("xx BHP_TIP_B: a tooltip line is 840 wide at the text "
                      "size small, hard to read past 800, and wider than the "
                      "original", notes)
        self.assertTrue([n for n in notes
                         if n.startswith("xx BHP_MODE_BUS: ")], notes)
        self.assertFalse([n for n in notes
                          if "BHP_TIP_C: a tooltip" in n], notes)
        # a setting's is measured in the settings window's font too, which is
        # wider for the languages the game draws smaller
        ko = dict(en, BHP_TIP_A=em * 115, BHP_SET_X_TIP=em * 115)
        problems, _ = i18n_check.width_lines({"en": en, "ko": ko}, "ko")
        self.assertEqual([p.split(":")[0] for p in problems],
                         ["ko BHP_SET_X_TIP"])

    def test_languages_order(self):
        self.assertEqual(i18n_lib.languages({"de": {}, "ja": {}, "en": {},
                                             "zh_CN": {}, "ko": {}}),
                         ["en", "ja", "de", "ko", "zh_CN"])
        self.assertEqual(i18n_lib.languages({}), [])


class ToolsTest(unittest.TestCase):
    def test_mo_reader_reads_plain_plural_and_context(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "base.mo")
            write_mo(path, [("Line", "Linie"),
                            ("{} year\0{} years", "{} Jahr\0{} Jahre"),
                            ("menu\x04Back", "Zur\u00fcck"),
                            ("Depot", "")])
            got = {e[1]: e for e in mo.read_mo(path)}
            self.assertEqual(got["Line"], (None, "Line", None, ["Linie"]))
            self.assertEqual(got["{} year"],
                             (None, "{} year", "{} years",
                              ["{} Jahr", "{} Jahre"]))
            self.assertEqual(got["Back"], ("menu", "Back", None,
                                           ["Zur\u00fcck"]))
            # i18n_terms: shortest first, case-blind, the plural's forms
            entries = mo.read_mo(path)
            self.assertEqual(i18n_terms.lookup(entries, "LINE"),
                             [("Line", "Linie")])
            self.assertEqual(i18n_terms.lookup(entries, "year"),
                             [("{} year", "{} Jahr | {} Jahre")])
            self.assertEqual(i18n_terms.lookup(entries, "depot"),
                             [("Depot", "(no translation)")])
            self.assertEqual(i18n_terms.lookup(entries, "back"),
                             [("Back [menu]", "Zur\u00fcck")])
            self.assertEqual(i18n_terms.lookup(entries, "nothing"), [])
            # the command line
            base = os.path.join(tmp, "strings")
            os.makedirs(os.path.join(base, "de", "LC_MESSAGES"))
            os.rename(path, os.path.join(base, "de", "LC_MESSAGES",
                                         "base.mo"))
            buf = io.StringIO()
            with redirect_stdout(buf):
                code = i18n_terms.main(["i18n_terms.py", "de", "line",
                                        "--base", base])
            self.assertEqual(code, 0)
            self.assertEqual(buf.getvalue(), "== line (1)\nLine => Linie\n")
            with redirect_stdout(io.StringIO()):
                self.assertEqual(i18n_terms.main(
                    ["i18n_terms.py", "xx", "line", "--base", base]), 1)
                self.assertEqual(i18n_terms.main(["i18n_terms.py", "de"]), 2)

    def test_mo_reader_refuses_other_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "x.mo")
            with open(path, "wb") as f:
                f.write(b"\0" * 32)
            with self.assertRaises(ValueError):
                mo.read_mo(path)

    def test_age_forms_from_base_mo(self):
        with tempfile.TemporaryDirectory() as tmp:
            for lang, entries in {
                    "de": [("{} year\0{} years", "{} Jahr\0{} Jahre"),
                           ("{} month\0{} months", "{} Monat\0{} Monate"),
                           ("{count} month\0{count} months",
                            "{count} Monat\0{count} Monate")],
                    "en": [("Line", "")]}.items():
                d = os.path.join(tmp, lang, "LC_MESSAGES")
                os.makedirs(d)
                write_mo(os.path.join(d, "base.mo"), entries)
            got = age_forms.forms(tmp)
            self.assertEqual(got["de"], ["11 Monat", "11 Monate",
                                         "199 Jahr", "199 Jahre"])
            # English's base.mo has no translation: gettext's own words
            self.assertEqual(got["en"], ["11 month", "11 months",
                                         "199 year", "199 years"])

    def test_check_tool_on_a_file(self):
        # tools/i18n_check.py with --strings: the static checks, by key,
        # exit 1 on a problem, 0 without
        strings = i18n_lib.load_strings()
        strings["de"] = dict(strings["en"])
        strings["de"]["BHP_TAB_STOPS"] = "Haltestellen\u2011Liste"
        del strings["de"]["BHP_TAB_LINES"]
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "strings.json")
            with open(path, "w", encoding="utf-8") as f:
                json.dump(strings, f, ensure_ascii=False)
            buf = io.StringIO()
            with redirect_stdout(buf):
                code = i18n_check.main(["i18n_check.py", "de", "--strings",
                                        path])
            out = buf.getvalue()
            self.assertEqual(code, 1)
            self.assertIn("de BHP_TAB_LINES: missing", out)
            self.assertIn("de BHP_TAB_STOPS: not in the font: U+2011", out)
            buf = io.StringIO()
            with redirect_stdout(buf):
                code = i18n_check.main(["i18n_check.py", "ja", "--strings",
                                        i18n_lib.STRINGS])
            self.assertEqual(code, 0, buf.getvalue())
            with redirect_stdout(io.StringIO()):
                self.assertEqual(i18n_check.main(["i18n_check.py"]), 2)
            # a code that is no language of the game
            probs = i18n_check.static_problems({"en": {}, "xx": {}}, "xx")
            self.assertEqual(probs[0][:2], ("xx", "-"))


AGE_DIR = age_forms.STRINGS_DIR


@unittest.skipUnless(os.path.isdir(AGE_DIR), "the game's base/strings is not here")
class AgeFormsCheck(unittest.TestCase):
    def test_fixture_is_what_the_games_base_mo_gives(self):
        # run tools/age_forms.py after a game update that changes them
        with open(age_forms.OUT, encoding="utf-8") as f:
            have = json.load(f)
        self.assertEqual(have, age_forms.forms(AGE_DIR))


if __name__ == "__main__":
    unittest.main()

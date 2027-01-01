#!/usr/bin/env python3
"""shared-file table.py ca377f3eb315
Text widths from a table of the game fonts' advance widths, for unit tests
that have neither the game nor a browser.

    python3 table.py [path/to/locale.zip]   makes font_widths.json again

    t = Table()
    t.width("de", "body", "large", "Gewerbe")            a width in UI px
    t.wrapped("de", "body", "large", text, 456, 4)       verdict, lines
    t.tooltip("de", text, [("en", en), ("ja", ja)])      verdict, long
                                       settings=True for a mod's settings

The game does no kerning, so a line is the sum of its letters. A character
the table lacks counts 1 em, and the table holds every one that is wider, so
a line is never counted too narrow; Korean comes out up to 8 px too wide.
Limits: where a line may break is breaks() below, a short form of what a
browser does; a character it does not name may break elsewhere. The bold
widths were never compared with a frame of the game.

The fonts are not kept in the repository (licence and size), only the
numbers. No third-party module: the sfnt tables are read with struct.

This file is a copy kept the same in several places: do not edit it alone.
"""
import hashlib
import json
import os
import re
import shutil
import struct
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rules  # noqa: E402

WIDTHS = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                      "font_widths.json")
LOCALE_ZIP = os.path.expanduser(
    "~/.local/share/Steam/steamapps/common/Transport Fever 3/base/content/"
    "locale.zip")

WEIGHTS = {400: "Regular", 500: "Medium", 700: "Bold"}
FACES = {"lato": "Lato", "noto_cjk": "NotoSansCJKjp"}
# ASCII, Latin-1, Latin Extended-A, Cyrillic, dashes and quotation marks,
# the euro sign, arrows, the minus sign. Of the rest only the characters
# wider than 1 em are kept, as 1 em is what one without a width counts.
RANGES = ((0x0020, 0x007E), (0x00A0, 0x017F), (0x0400, 0x04FF),
          (0x2010, 0x203A), (0x20AC, 0x20AC), (0x2190, 0x2199),
          (0x2212, 0x2212))


# --- the version mark at the head of each shared file

MARK = re.compile(rb"shared-file ([\w.]+) ([0-9a-f-]{12})")


def mark_of(data):
    """(file name, hash written in it, hash of what it holds), or None when
    data has no mark. The hash leaves itself out."""
    m = MARK.search(data[:200])
    if not m:
        return None
    rest = data[:m.start(2)] + data[m.end(2):]
    return (m.group(1).decode(), m.group(2).decode(),
            hashlib.sha256(rest).hexdigest()[:12])


def marked(data):
    """data with its mark brought up to date."""
    m = MARK.search(data[:200])
    return data[:m.start(2)] + mark_of(data)[2].encode() + data[m.end(2):]


# --- making the table

def sfnt(data):
    """The table directory of a font file: tag -> offset."""
    n = struct.unpack(">H", data[4:6])[0]
    return {data[12 + 16 * i:16 + 16 * i].decode("latin-1"):
            struct.unpack(">I", data[20 + 16 * i:24 + 16 * i])[0]
            for i in range(n)}


def cmap(data, base):
    """code point -> glyph id, for every character of the font."""
    def u16(p, n=1):
        return struct.unpack(">%dH" % n, data[p:p + 2 * n])
    subs = {}
    for i in range(u16(base + 2)[0]):
        pid, eid, off = struct.unpack(
            ">HHI", data[base + 4 + 8 * i:base + 12 + 8 * i])
        subs[(pid, eid)] = base + off
    at = next(subs[k] for k in ((3, 10), (0, 4), (0, 6), (3, 1), (0, 3))
              if k in subs)
    fmt = u16(at)[0]
    out = {}
    if fmt == 12:
        for i in range(struct.unpack(">I", data[at + 12:at + 16])[0]):
            s, e, g = struct.unpack(
                ">III", data[at + 16 + 12 * i:at + 28 + 12 * i])
            out.update((c, g + c - s) for c in range(s, e + 1))
    elif fmt == 4:
        n = u16(at + 6)[0] // 2
        ends, starts = u16(at + 14, n), u16(at + 16 + 2 * n, n)
        deltas = u16(at + 16 + 4 * n, n)
        offsets = at + 16 + 6 * n
        for i in range(n):
            off = u16(offsets + 2 * i)[0]
            for c in range(starts[i], ends[i] + 1):
                g = c
                if off:
                    g = u16(offsets + 2 * i + off + 2 * (c - starts[i]))[0]
                    if not g:
                        continue
                out[c] = (g + deltas[i]) & 0xFFFF
    else:
        raise ValueError("cmap format %d" % fmt)
    return {c: g for c, g in out.items() if g and c != 0xFFFF}


def advances(data):
    """(units per em, code point -> advance width in those units), for every
    character of the font."""
    tabs = sfnt(data)
    upem = struct.unpack(">H", data[tabs["head"] + 18:tabs["head"] + 20])[0]
    n = struct.unpack(">H", data[tabs["hhea"] + 34:tabs["hhea"] + 36])[0]
    # (advance, side bearing) pairs; the glyphs past the last share its width
    adv = struct.unpack(">%dH" % (2 * n), data[tabs["hmtx"]:][:4 * n])[::2]
    return upem, {c: adv[min(g, n - 1)]
                  for c, g in cmap(data, tabs["cmap"]).items()}


def kept(upem, widths):
    """The widths the table holds, of a font's."""
    return {str(c): w for c, w in sorted(widths.items())
            if w > upem or any(lo <= c <= hi for lo, hi in RANGES)}


def build(zip_path=LOCALE_ZIP):
    """font_widths.json's bytes, from the game's locale.zip."""
    with zipfile.ZipFile(zip_path) as z:
        path = {os.path.splitext(os.path.basename(n))[0]: n
                for n in z.namelist() if n.endswith((".ttf", ".otf"))}
        upem, widths = {}, {}
        for fam, face in FACES.items():
            for weight, name in WEIGHTS.items():
                upem[fam], w = advances(z.read(path["%s-%s" % (face, name)]))
                w = kept(upem[fam], w)
                widths.setdefault(fam, {})[str(weight)] = w
                # one table stands for the four CJK fonts: it may not once
                # the game changes one of them
                for other in ("kr", "sc", "tc") if fam == "noto_cjk" else ():
                    em, w2 = advances(z.read(
                        path["NotoSansCJK%s-%s" % (other, name)]))
                    if (em, kept(em, w2)) != (upem[fam], w):
                        raise ValueError("NotoSansCJK%s-%s differs from jp"
                                         % (other, name))
    text = json.dumps({
        "version": "shared-file font_widths.json ------------",
        "about": "made by table.py from the game's locale.zip: advance "
                 "widths, font -> weight -> code point, in 1/upem em",
        "upem": upem, "widths": widths}, separators=(",", ":"))
    return marked(text.encode() + b"\n")


# --- where a line may break

GLUE = "\u00a0\u2007\u202f"  # the blanks that do not break
# Written both sides without blanks, these break as the ideographs do: every
# character of the CJK blocks but the ones named below
WIDE = re.compile("[\u1100-\u11ff\u2e80-\ufaff\ufe30-\uffef]")
# never first on a line, but behind a blank
NO_START = frozenset(
    "!%),-./:;?]|}\u00a2\u00b0\u00bb\u2010\u2011\u2012\u2013\u2019\u201d"
    "\u2025\u2026\u2027\u2030\u2031\u2032\u2033\u203a\u203c\u203d\u2103\u2109"
    "\u3001\u3002\u3005\u3009\u300b\u300d\u300f\u3011\u3015\u3017\u3019\u301b"
    "\u301c\u301e\u301f\u303b\u309b\u309c\u309d\u309e\u30a0\u30fb\u30fd\u30fe"
    "\uff01\uff05\uff09\uff0c\uff0e\uff1a\uff1b\uff1f\uff3d\uff5d\uff60\uff61"
    "\uff63\uff64\uff65\uff9e\uff9f\uffe0")
# never last on a line, but before a blank
NO_END = frozenset(
    "([\\{\u00a1\u00a4\u00ab\u00b1\u00bf\u2018\u201a\u201c\u201e\u2039"
    "\u2116\u3008\u300a\u300c\u300e\u3010\u3014\u3016\u3018\u301a\u301d"
    "\uff04\uff08\uff3b\uff5b\uff5f\uff62\uffe1\uffe6")
CURRENCY = "$\u00a2\u00a3\u00a5\u20a9\u20ac\u20bd\uff04\uffe5"


def may_break(lang, text, i):
    """Whether a line may end between text[i - 1] and text[i]. Seen in the
    game: blanks, "-" between letters, "/" in km/h, "\u2212" before "$", between
    ideographs, and no break between a closing quotation mark and "(". The
    rest is what a browser does."""
    a, b = text[i - 1], text[i]
    before = text[i - 2] if i > 1 else ""
    after = text[i + 1:i + 2]
    if b.isspace() and b not in GLUE:
        return False
    if b in "([" and rules.rstrip(text[:i])[-1:] in ('"', "\u201d", "\u2019"):
        return a == "\n"
    if a.isspace() and a not in GLUE:
        return True
    if a in GLUE or b in GLUE:
        return False
    chinese = lang in ("zh_CN", "zh_TW")
    if chinese and b in "\u301c\u30a0":
        return True
    if b in NO_START or a in NO_END or a in "\"'" or b in "\"'":
        return False
    if b in "\u2018\u201c":  # wide in a wide text only
        if chinese and b == "\u201c":
            return bool(WIDE.match(a) or a == "\u201d")
        return bool(WIDE.match(a) and WIDE.match(after))
    if a in "\u2019\u201d":
        return bool(chinese and a == "\u201d"
                    or WIDE.match(b) and WIDE.match(before))
    if a == "-":  # not the sign of a number
        return before.isalnum() and (before.isascii() or not b.isdigit())
    if a == "/":
        return bool(before.isalpha() and b.isalpha() or WIDE.match(b))
    if a in "\u2010\u2013\u2014\u2015\u2026" or b in "\u2014\u2015":
        return a != b
    if a == "\u2212":
        return b in CURRENCY
    if WIDE.match(a) or WIDE.match(b):
        return a not in CURRENCY and a != "+"
    return a in ")]" and b in "(["


def breaks(lang, text):
    """text cut wherever a line may break, for rules.wrap."""
    cuts = [0] + [i for i in range(1, len(text)) if may_break(lang, text, i)]
    return [text[i:j] for i, j in zip(cuts, cuts[1:] + [len(text)])]


# --- measuring with it

class Table:
    def __init__(self, path=WIDTHS):
        with open(path, encoding="utf-8") as f:
            t = json.load(f)
        self.em = {(fam, int(weight)): {chr(int(c)): v / t["upem"][fam]
                                        for c, v in w.items()}
                   for fam, by in t["widths"].items()
                   for weight, w in by.items()}

    def line_px(self, lang, px, weight, line):
        """The width of one line."""
        w = self.em["noto_cjk" if lang in ("ja", "ko", "zh_CN", "zh_TW")
                    else "lato", weight]
        return sum(w.get(c, 1) for c in line) * px

    def lines_px(self, lang, px, weight, text, room):
        """The lines a text wraps into in room."""
        return rules.wrap(breaks(lang, text),
                          lambda s: self.line_px(lang, px, weight, s), room)

    def width(self, lang, cls, size, text, settings=False):
        """The widest line of a text broken at "\\n" only. cls: a key of
        rules.FONT. settings: a text of the settings window."""
        fonts = [(lang, rules.font_px(cls, lang, size),
                  rules.font_weight(cls))]
        if settings and rules.settings_font(lang, size):
            fonts.append(rules.settings_font(lang, size))
        return max(self.line_px(*f, line) for f in fonts
                   for line in text.split("\n"))

    def wrapped(self, lang, cls, size, text, box, max_lines=None,
                over=rules.OVER):
        """(verdict, lines in the box, lines in the narrower one) of a text
        that wraps in box; max_lines and over as in rules.judge_lines."""
        px, weight = rules.font_px(cls, lang, size), rules.font_weight(cls)
        n, narrower = (len(self.lines_px(lang, px, weight, text, room))
                       for room in (box, box - rules.NARROWER))
        return rules.worst(
            [rules.judge_lines(n, narrower, max_lines, over)]
            + [rules.judge_word(w, self.line_px(lang, px, weight, w), box)
               for w in rules.words(text)]), n, narrower

    def tooltip(self, lang, text, sources=(), settings=False):
        """(verdict, rules.long_tooltip's answer) of a tooltip. sources: the
        same text as (language, text) in the languages it was written in,
        none when lang is one of them. settings: a tooltip of the settings
        window; it is cut like any other, but may be drawn in another font."""
        return (rules.judge_tooltip(
                    self.width(lang, "tooltip", "large", text, settings)),
                rules.long_tooltip(
                    self.width(lang, "tooltip", "small", text, settings),
                    [self.width(l, "tooltip", "small", s, settings)
                     for l, s in sources]))


def main(args):
    """Makes the table again. The old one stays whole until the new one takes
    its place, as other tests may be reading it."""
    path = args[0] if args else LOCALE_ZIP
    if len(args) > 1 or path.startswith("-") or not os.path.isfile(path):
        asked = args in (["-h"], ["--help"])
        print("usage: python3 table.py [path/to/locale.zip]   "
              "makes font_widths.json again",
              file=sys.stdout if asked else sys.stderr)
        return 0 if asked else 2
    data = build(path)
    new = "%s.%d.new" % (WIDTHS, os.getpid())
    try:
        with open(new, "wb") as f:
            f.write(data)
        if os.path.exists(WIDTHS):
            shutil.copymode(WIDTHS, new)
        os.replace(new, WIDTHS)
    finally:
        if os.path.exists(new):
            os.remove(new)
    print("wrote", WIDTHS)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

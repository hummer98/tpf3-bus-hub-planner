"""shared-file rules.py ada1f7d6e74d
Whether a text fits its box in the game's windows: the font sizes, and what
a measured width or line count means. All sizes are UI px.

This file only decides; it does not measure. The same lines are drawn here
for every way of measuring, so two checks of one text cannot disagree on
what "fits" means. table.py measures with a table of advance widths.

A verdict is one of
  FITS  it fits
  LOOK  too close to tell from numbers: look at it in the game
  OVER  it does not fit
Only OVER should fail a test. LOOK is a list to read: a box as wide as its
own text always ends there.

This file is a copy kept the same in several places: do not edit it alone.
"""
import math
import re

FITS, LOOK, OVER = "fits", "look", "over"
RANK = {FITS: 0, LOOK: 1, OVER: 2}

SIZES = ("small", "medium", "large")  # the game's text size setting

# font-scale-<class> -> weight, and px at small, medium and large
# (gui/main/font_scaling.css.lua)
FONT = {
    "title-3": (400, 19, 22, 24),
    "title-4": (700, 17, 20, 22),
    "headline": (500, 16, 19, 21),
    "body": (400, 14, 17, 19),
    "annotation": (400, 12, 15, 17),
    "tab-widget-indicator": (400, 16, 19, 21),
    "tooltip": (400, 14, 17, 19),
}
# The game draws these languages smaller than the class says, by this and in
# steps of 0.5. Measured in frames of the game at all three text sizes.
# Japanese is drawn at the full size.
SCALE = {"ko": 0.81, "zh_CN": 0.81, "zh_TW": 0.81}
# The one size that sum is wrong for, px in the class -> px drawn: 12 comes
# out as 9.5, and the game draws 10. Measured in the regular weight only; why
# is not known, and no size below 12 was seen.
ODD = {12: 10}

# A computed width was up to 1.4 off the drawn one, for each part of a row
ROOM = 1.5
# wrap() counts as the game does, but was compared with it at one window
# scale and in the regular weight only, so a wrapping text is laid out in its
# box and in one this much narrower
NARROWER = 4

# A tooltip does not wrap: it breaks at "\n" only, and a line wider than the
# screen loses its start at the left edge. Measured in frames of the game, in
# the settings window too. The number itself was not measured but reckoned:
# the game scales its windows to a height of 1080, so a 16:9 screen, the
# narrowest common one, is 1920 wide; 8 are left for the frame. The cut
# tooltips were seen on a wider screen (21:9), which has room for more.
TIP_CUT = 1912
# The width at which vanilla wraps the tooltips that do wrap. A longer line
# is hard to read, not cut: reported, never a failure.
TIP_LONG = 800


def font_px(cls, lang, size):
    """The px a font class is drawn at in a language, at a text size."""
    px = FONT[cls][1 + SIZES.index(size)]
    if lang in SCALE:
        px = ODD.get(px, int(px * SCALE[lang] * 2 + 0.5) / 2)
    return px


def font_weight(cls):
    return FONT[cls][0]


def settings_font(lang, size):
    """The other font a text of the settings window may be drawn in, as
    (language whose font it is, px, weight), or None.

    That window takes the game's fallback font, the Simplified Chinese one
    at 0.9, for every language. Which of the two is drawn was not measured,
    so measure in both and keep the wider. zh_CN's own font is that font.
    """
    if lang == "zh_CN":
        return None
    return "zh_CN", round(FONT["body"][1 + SIZES.index(size)] * 0.9 * 2) / 2, 400


def judge_line(width, box, parts=1):
    """A text on one line, or a row's total. parts: how many measured texts
    are in width, as each brings its own error."""
    if width > box:
        return OVER
    return LOOK if width > box - ROOM * parts else FITS


def words(text):
    """The words that cannot wrap inside: runs without blanks or CJK
    characters, which break anywhere. A no-break space is part of its word.
    Such a word is followed by its pieces: a mark it may break at is in one
    of them, and says nothing for the others. Judge each, keep the worst."""
    out = []
    for w in re.findall(r"(?:[^\s\u2e80-\uffff]|[\u00a0\u2007\u202f])+",
                        text):
        pieces = w.split()  # at every blank, so at the no-break ones
        out += [w] if pieces == [w] else [w] + pieces
    return out


def judge_word(word, width, box):
    """One word of a wrapping text: wrapping does not make it narrower."""
    v = judge_line(width, box)
    # it may break at the mark; whether the game does was not measured
    return LOOK if v == OVER and re.search(r"[-\u2013/]", word) else v


def up_half(width):
    """A width taken up to the next 0.5; the 0.001 is for sums that come out
    a hair above a step."""
    return math.ceil(width * 2 - 0.001) / 2


def rstrip(text):
    """text without the blanks at its end. A no-break space stays: no line
    ends there."""
    return re.sub(r"[^\S\u00a0\u2007\u202f]+\Z", "", text)


def wrap(pieces, width, room):
    """The lines a text wraps into, without the blanks at their ends.
    pieces: the text cut wherever a line may break, each piece with the
    blanks behind it; a "\\n" always breaks, and one at the end is followed
    by an empty line. width: a function from a text to its width.

    The game takes each piece, its blanks with it, up to the next 0.5 and
    adds those up; the blanks at a line's end need no room. Measured in
    frames of the game. A piece wider than room is cut between letters,
    which was not seen in the game."""
    lines, line, x = [], "", 0
    for piece in pieces:
        for i, part in enumerate(piece.split("\n")):
            if i:  # a "\n" stood before this part
                lines.append(line)
                line, x = "", 0
            word = rstrip(part)
            if line and x + up_half(width(word)) > room:
                lines.append(line)
                line, x = "", 0
            if not line and up_half(width(word)) > room:
                for c in word:
                    if line and width(line + c) > room:
                        lines.append(line)
                        line = ""
                    line += c
                line += part[len(word):]
                x = up_half(width(line))
            else:
                line += part
                x += up_half(width(part))
    return [rstrip(p) for p in lines + [line]]


def judge_lines(n, n_narrower, max_lines=None, over=OVER):
    """A wrapping text's line counts in its box and in box - NARROWER.
    max_lines: the lines there is room for, None for no limit. over: what
    too many lines in both means: OVER, or LOOK where the box takes them in
    some way (it scrolls, or only its look suffers)."""
    if max_lines is None or max(n, n_narrower) <= max_lines:
        return FITS
    return over if min(n, n_narrower) > max_lines else LOOK


def lines_in(height, px):
    """How many lines of a font go in a height (a line is 1.2 x the px)."""
    n = 0
    while (n + 1) * px * 1.2 <= height:
        n += 1
    return n


def worst(verdicts):
    return max(verdicts, key=RANK.get, default=FITS)


def judge_tooltip(width_large):
    """A tooltip's widest line at the text size large: is it cut?"""
    return judge_line(width_large, TIP_CUT)


def long_tooltip(width_small, source_widths=()):
    """Is a tooltip's widest line, at the text size small, hard to read?
    None when it is not; else {"wider": True when it is also wider than the
    same text in every source language}. source_widths: those texts' widths,
    empty for a source language itself. For a list to read, not a failure."""
    if width_small <= TIP_LONG:
        return None
    return {"wider": bool(source_widths) and width_small > max(source_widths)}

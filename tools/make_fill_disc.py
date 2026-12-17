"""Writes content/gui/bus_hub_planner/icons/bhp_fill_disc.tga: a white disc
on a fully transparent ground, 256 px, its edge smoothed over about 1.5 px
and its outer 2 px fully transparent, so no stretching or filtering can
bring a trace of the square's border back.
The range-circle fill (spike, present.FILL) stretches it to the circle and
tints it with backgroundColor1; base's marker.tga, a small dot's picture,
came out blurred with a square's trace when stretched (2026-11-30)."""
import math, struct, sys

N = 256
# the disc's width at its 50 % alpha edge: present.lua's FILL.DISC_PX and
# FILL.DISC_D are these two, and the fill sizes its frame by their ratio so
# the disc's edge meets the range line (BUG.md BHP-31); tests/run_game.lua
# measures the picture's disc against them
DISC = 250
R = DISC / 2
EDGE = 1.5

def main(out):
    rows = []
    for y in range(N):
        row = bytearray()
        for x in range(N):
            d = math.hypot(x + 0.5 - N / 2, y + 0.5 - N / 2)
            a = max(0.0, min(1.0, (R - d) / EDGE + 0.5))
            row += bytes((255, 255, 255, int(round(a * 255))))
        rows.append(bytes(row))
    # uncompressed true colour, 32 bpp, 8 alpha bits, rows bottom to top
    head = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, N, N, 32, 8)
    with open(out, "wb") as f:
        f.write(head)
        for r in reversed(rows):
            f.write(r)

if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "content/gui/bus_hub_planner/icons/bhp_fill_disc.tga")

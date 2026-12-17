"""BHP's own icons: python3 -m unittest discover -s tests"""
import os
import unittest

ICONS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..",
                     "content", "gui", "bus_hub_planner", "icons")


def tga(name):
    """(header, rows, tail) of an uncompressed 8-bit grey TGA."""
    with open(os.path.join(ICONS, name), "rb") as f:
        b = f.read()
    self_id, cmap, kind = b[0], b[1], b[2]
    w = int.from_bytes(b[12:14], "little")
    h = int.from_bytes(b[14:16], "little")
    assert kind == 3 and cmap == 0 and b[16] == 8, (name, kind, cmap, b[16])
    off = 18 + self_id
    px = b[off:off + w * h]
    assert len(px) == w * h, name
    return b[:off], [px[i * w:(i + 1) * w] for i in range(h)], b[off + w * h:]


class LaneIconTest(unittest.TestCase):
    # spec 11.39: a loop both ways' rows lead with the one-way loop's
    # picture (clockwise) and the same picture mirrored left to right
    # (anticlockwise), a file of its own: the game does not flip it
    def test_anticlockwise_is_the_loop_mirrored(self):
        head, rows, tail = tga("bhp_kind_loop@2x.tga")
        head2, rows2, tail2 = tga("bhp_kind_loop_ccw@2x.tga")
        self.assertEqual(head, head2)
        self.assertEqual(tail, tail2)
        self.assertEqual(len(rows), len(rows2))
        for a, b in zip(rows, rows2):
            self.assertEqual(a[::-1], b)
        # not symmetric: the mirror is another picture
        self.assertNotEqual(rows, rows2)


if __name__ == "__main__":
    unittest.main()

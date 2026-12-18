"""Read a gettext .mo file (the game's base/strings/<lang>/LC_MESSAGES/
base.mo) with no other tool: msgunfmt is not everywhere.

    entries = read_mo(path)   # [(context, msgid, msgid_plural, [msgstr...])]
"""
import struct


def read_mo(path):
    with open(path, "rb") as f:
        data = f.read()
    magic = struct.unpack("<I", data[:4])[0]
    if magic == 0x950412DE:
        end = "<"
    elif magic == 0xDE120495:
        end = ">"
    else:
        raise ValueError("not a .mo file: %s" % path)
    n, o_ids, o_strs = struct.unpack(end + "III", data[8:20])
    out = []
    for i in range(n):
        ln, off = struct.unpack(end + "II", data[o_ids + 8 * i:o_ids + 8 * i + 8])
        msgid = data[off:off + ln].decode("utf-8", "replace")
        ln, off = struct.unpack(end + "II", data[o_strs + 8 * i:o_strs + 8 * i + 8])
        msgstr = data[off:off + ln].decode("utf-8", "replace")
        ctx = None
        if "\x04" in msgid:
            ctx, msgid = msgid.split("\x04", 1)
        ids = msgid.split("\x00")
        out.append((ctx, ids[0], ids[1] if len(ids) > 1 else None,
                    msgstr.split("\x00")))
    return out

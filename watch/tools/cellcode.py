"""Tiles in the "cells" format (f=k): what the Instinct app asks for since the end of December 2026.

A tile is cut into cells of 2 x 3 px. A glyph (watch/tools/cellfont.py) is one cell pattern, a run of blank or
black cells, or one of 32 frequent neighbour pairs; the most frequent glyphs have 1-byte code points (U+0001..U+007F
without \\n and \\r), so a tile is ~40% of the bytes of the cut format (fontcode.py), without loss. The tables
(cells.json) were learned once by probes/format-lab/codec.py and are part of the format: phone, server and the
watch's font share them. Kotlin: CellCode.kt; tables there: CellTables.kt, written by cellfont.py.
"""
import json
from pathlib import Path

import numpy as np

TABLES = Path(__file__).resolve().parent / "cells.json"
CW, CH = 2, 3
FULL = (1 << CW * CH) - 1
RUNS = list(range(2, 17)) + list(range(20, 65, 4))  # in cells; 64 cells = a 128 px tile
STRINGS = 2  # Config.mc CUT_N: a line break of the font moves 6 px = 2 rows of cells
# 1..127 without \n and \r are 1 byte in UTF-8; then 2-byte code points from U+0100
CODES = [c for c in range(1, 128) if c not in (10, 13)] + list(range(0x100, 0x200))


def cells(tile):
    """bool tile -> rows of cell values; padded to whole cells (the bitmap clips the rest)"""
    h, w = tile.shape
    t = np.zeros(((h + CH - 1) // CH * CH, (w + CW - 1) // CW * CW), bool)
    t[:h, :w] = tile
    b = t.reshape(t.shape[0] // CH, CH, t.shape[1] // CW, CW).transpose(0, 2, 1, 3)
    b = b.reshape(t.shape[0] // CH, t.shape[1] // CW, CW * CH)
    return (b * (1 << np.arange(CW * CH - 1, -1, -1))).sum(-1).tolist()


def symbols(row):
    """one row of cells -> ('L', pattern) / ('W' | 'B', cells); trailing blank dropped, never empty"""
    n = len(row)
    while n and not row[n - 1]:
        n -= 1
    out, x = [], 0
    while x < n:
        v, r = row[x], 1
        while x + r < n and row[x + r] == v:
            r += 1
        if r >= 2 and v in (0, FULL):
            r = max(k for k in RUNS if k <= r)
            out.append(("W" if v == 0 else "B", r))
        else:
            r = 1
            out.append(("L", v))
        x += r
    return out or [("W", 2)]


def merge_pair(row, a, b, new):
    out, i = [], 0
    while i < len(row):
        if i + 1 < len(row) and row[i] == a and row[i + 1] == b:
            out.append(new)
            i += 2
        else:
            out.append(row[i])
            i += 1
    return out


def tables():
    d = json.loads(TABLES.read_text())
    code = {tuple(s): chr(CODES[i]) for i, s in enumerate(d["alphabet"])}
    return [(tuple(a), tuple(b)) for a, b in d["pairs"]], code


def bits(sym, pairs):
    """the glyph's cells, left to right: what the font paints"""
    kind, v = sym
    if kind == "L":
        return [v]
    if kind in "WB":
        return [0 if kind == "W" else FULL] * v
    a, b = pairs[v]
    return bits(a, pairs) + bits(b, pairs)


def encode(tile, pairs, code):
    """tile -> [2 strings]: string c holds cell rows c, c + 2, ... joined with "\\n" (a line break moves 6 px)"""
    rows = []
    for r in cells(tile):
        s = symbols(r)
        for k, (a, b) in enumerate(pairs):
            s = merge_pair(s, a, b, ("P", k))
        rows.append("".join(code[x] for x in s))
    return ["\n".join(rows[c::2]) for c in range(2)]


def decode(strings, pairs, code, shape):
    sym = {v: k for k, v in code.items()}
    img = np.zeros((shape[0] + CH, shape[1] + CW), bool)
    for c, text in enumerate(strings):
        for n, row in enumerate(text.split("\n")):
            y, x = (2 * n + c) * CH, 0
            for ch in row:
                for v in bits(sym[ch], pairs):
                    px = [(v >> (CW * CH - 1 - i)) & 1 for i in range(CW * CH)]
                    img[y:y + CH, x:x + CW] |= np.array(px, bool).reshape(CH, CW)[:, :img.shape[1] - x]
                    x += CW
    return img[:shape[0], :shape[1]]

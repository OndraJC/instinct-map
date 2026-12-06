"""Encode 1-bit image rows as map-font strings (the glyphs: watch/tools/mapfont.py).

The watch draws a tile with one Dc.drawText() per row into a 1-bit BufferedBitmap; the font is the decoder:

    U+0100 + b   8 px literal, leftmost pixel = bit 7
    U+0200 + n   n white pixels (advance only)
    U+0300 + n   n black pixels
"""
LITERAL = 0x100
WHITE = 0x200
BLACK = 0x300
RUN_MAX = 128  # must match mapfont.py
MIN_RUN = 8  # a shorter run costs more glyphs than literals


def encode_row(row):
    """row: sequence of bools, True = black. Trailing white is dropped (nothing to draw)."""
    n = len(row)
    while n and not row[n - 1]:
        n -= 1
    out = []
    x = 0
    while x < n:
        c = row[x]
        r = 1
        while x + r < n and row[x + r] == c and r < RUN_MAX:
            r += 1
        if r >= MIN_RUN:
            out.append(chr((BLACK if c else WHITE) + r))
            x += r
            continue
        b = 0
        for i in range(8):
            if x + i < n and row[x + i]:
                b |= 0x80 >> i
        out.append(chr(LITERAL + b))
        x += 8
    # an empty string would not be drawn at all; keep every row non-empty
    return "".join(out) or chr(WHITE + 1)


CUT_N = 5  # watch/source/Config.mc CUT_N: a line break of the map font moves 5 px down on the watch


def cut_rows(text, lens, n=CUT_N):
    """A tile's rows (all in `text`, `lens` characters each) as n strings: string c holds rows c, c + n, ...
    joined with "\n". The watch draws string c at y = c - 1 (ROW_DY): one drawText() call paints every n-th row,
    n calls the whole tile (no empty row: encode_row never returns "")."""
    rows, p = [], 0
    for k in lens:
        rows.append(text[p:p + k])
        p += k
    return ["\n".join(rows[c::n]) for c in range(n)]

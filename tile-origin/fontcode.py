"""Encode 1-bit image rows as map-font strings (the glyphs: watch/tools/mapfont.py).

The watch draws a tile with one Dc.drawText() per row into a 1-bit BufferedBitmap; the font is the decoder:

    U+0100 + b   8 px literal, leftmost pixel = bit 7 (b = 1..254: 0 and 255 are always runs)
    U+0200 + i   a white run of RUNS[i] pixels (advance only; U+0200, 8 px, is also a blank row)
    U+0300 + i   a black run of RUNS[i] pixels

RUNS: 8..16 px, then 24, 32, ... 128 (run_glyph), numbered without gaps. The loaded font costs the watch ~7.6 bytes
of memory a glyph and ~13 bytes for each stretch of consecutive code points: these 300 glyphs in 3 stretches take
2.5 KB, the earlier 512 (U+0200 + n: every run 1..128) took 4.1 KB, for tiles ~4% longer (2,813 cached tiles,
13 December 2026).
"""
LITERAL = 0x100
WHITE = 0x200
BLACK = 0x300
RUN_MAX = 128  # must match mapfont.py
MIN_RUN = 8  # a shorter run costs more glyphs than literals
RUN_STEP = 8  # runs longer than 2 * RUN_STEP only in multiples of it
VERSION = 2  # of the encoding, in the names of tile caches: tiles encoded for another font are not reused


def run_glyph(r):
    """the longest run with a glyph of at most r pixels (r >= MIN_RUN)"""
    r = min(r, RUN_MAX)
    return r if r <= 2 * RUN_STEP else r - r % RUN_STEP


RUNS = [n for n in range(MIN_RUN, RUN_MAX + 1) if run_glyph(n) == n]  # the run glyphs' lengths, i = 0..22
RUN_INDEX = {n: i for i, n in enumerate(RUNS)}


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
            r = run_glyph(r)
            out.append(chr((BLACK if c else WHITE) + RUN_INDEX[r]))
            x += r
            continue
        b = 0
        for i in range(8):
            if x + i < n and row[x + i]:
                b |= 0x80 >> i
        out.append(chr(LITERAL + b))
        x += 8
    # an empty string would not be drawn at all; keep every row non-empty
    return "".join(out) or chr(WHITE)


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

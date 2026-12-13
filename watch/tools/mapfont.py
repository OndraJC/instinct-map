"""Generate the map font: a 1 px tall bitmap font that draws 1-bit map rows.

The watch never decodes map pixels itself. A tile arrives as one string per pixel row, and drawText() into
a 1-bit BufferedBitmap paints it; the font is the decoder. Every glyph is one pixel row:

    U+0100 + b        literal: 8 px, pixel i (left to right) black when bit 7-i of b is set, b = 1..254
    U+0200 + i        a white run of RUNS[i] pixels (advance only, no ink; U+0200 is also a blank row)
    U+0300 + i        a black run of RUNS[i] pixels

RUNS = 8..16, 24, 32, ... 128: the run lengths the encoders send (tile-origin/fontcode.py run_glyph), numbered without
gaps. The loaded font costs the watch ~7.6 bytes of app memory a glyph and ~13 bytes for each stretch of
consecutive code points (simulator, 13 December 2026): these 300 glyphs in 3 stretches take 2.5 KB; U+0200 + n for
every run 1..128 took 4.1 KB, the same runs numbered by their length (31 stretches) 2.8 KB. Literals 0 and 255 are
never sent (8 equal pixels are a run).

All code points are 2 bytes in UTF-8 and need no JSON escaping. The compiler wants a line height of at
least 2, and "\n" in a drawText() moves further than that, so the watch draws one row per drawText().
Glyphs are white on transparent (the compiler ignores black ink); a glyph without ink must be 0x0.

    python mapfont.py OUT_DIR       writes mapfont.fnt and mapfont.png
"""
import os
import sys

from PIL import Image

LITERAL = 0x100
WHITE = 0x200
BLACK = 0x300
RUN_MAX = 128  # = the tile size; must match tile-origin/fontcode.py
MIN_RUN = 8
RUN_STEP = 8  # runs longer than 2 * RUN_STEP only in multiples of it (fontcode.run_glyph)
RUNS = [n for n in range(MIN_RUN, RUN_MAX + 1) if n <= 2 * RUN_STEP or n % RUN_STEP == 0]  # = fontcode.RUNS


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    width = 512  # literals in 4 rows of 64 px glyphs
    img = Image.new("RGBA", (width, 6), (0, 0, 0, 0))
    px = img.load()
    chars = []
    for b in range(1, 255):
        x0, y = (b % 64) * 8, b // 64
        for i in range(8):
            if b & (0x80 >> i):
                px[x0 + i, y] = (255, 255, 255, 255)
        chars.append((LITERAL + b, x0, y, 8))
    for x in range(RUN_MAX):
        px[x, 5] = (255, 255, 255, 255)  # row 4 stays empty: white runs, row 5 is full: black runs
    for i, n in enumerate(RUNS):
        chars.append((WHITE + i, 0, 4, n))
        chars.append((BLACK + i, 0, 5, n))
    img.save(os.path.join(out_dir, "mapfont.png"))
    lines = [
        'info face="mapfont" size=1 bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=0 aa=1 '
        'padding=0,0,0,0 spacing=0,0',
        f"common lineHeight=2 base=1 scaleW={width} scaleH=6 pages=1 packed=0",
        'page id=0 file="mapfont.png"',
        f"chars count={len(chars)}",
    ]
    for cid, x, y, w in sorted(chars):
        blank = WHITE <= cid < BLACK
        gw, gh = (0, 0) if blank else (w, 1)
        lines.append(f"char id={cid} x={x} y={y} width={gw} height={gh} xoffset=0 yoffset=0 xadvance={w} page=0 chnl=15")
    with open(os.path.join(out_dir, "mapfont.fnt"), "w") as f:
        f.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1])

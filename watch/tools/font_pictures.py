"""The pictures of the map font in the docs: docs/font-glyphs.png (every glyph) and docs/tile-as-text.png (a real
tile taken apart into its glyphs).

    android/build.sh -d                                  the phone app's server on this PC, for the tile
    python font_pictures.py [Z X Y]                      the tile (128 px grid)
"""
import json
import sys
import urllib.request
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parent))
import cellcode as codec  # noqa: E402

DOCS = Path(__file__).resolve().parents[2] / "docs"
SANS = "/usr/share/fonts/liberation/LiberationSans-%s.ttf"
MONO = "/usr/share/fonts/liberation/LiberationMono-Bold.ttf"
INK, PAPER, GREY, LINE = "#111111", "#ffffff", "#5f6368", "#d5d8dc"
KINDS = {  # name, ink, background
    "L": ("one cell of 2 x 3 px", "#1a5fb4", "#d6e6fa"),
    "P": ("a frequent pair", "#b3540a", "#fde3c8"),
    "W": ("a run of blank cells", "#8a8f94", "#f1f3f4"),
    "B": ("a run of black cells", "#1e6b34", "#cdebd5"),
}


def font(size, bold=False):
    return ImageFont.truetype(SANS % ("Bold" if bold else "Regular"), size)


def draw_cells(d, x, y, vals, s, ink):
    """cells left to right with their top left at x, y, one px as an s x s square"""
    for c, v in enumerate(vals):
        for i in range(codec.CW * codec.CH):
            if v >> (codec.CW * codec.CH - 1 - i) & 1:
                px, py = x + (c * codec.CW + i % codec.CW) * s, y + i // codec.CW * s
                d.rectangle([px, py, px + s - 1, py + s - 1], fill=ink)


def glyph_sheet(pairs, code):
    s, width, m = 8, 1200, 30
    img = Image.new("RGB", (width, 2000), PAPER)
    d = ImageDraw.Draw(img)
    y = m
    groups = [("L", "Cell patterns: every possible cell of 2 x 3 px"), ("P", "Pairs: neighbours that often come together"),
              ("B", "Runs of black cells"), ("W", "Runs of blank cells: no ink, they only move on")]
    for kind, title in groups:
        syms = sorted((x for x in code if x[0] == kind), key=lambda x: x[1])
        d.text((m, y), title, INK, font(24, True))
        d.text((width - m, y + 3), f"{len(syms)} glyphs", GREY, font(20), anchor="ra")
        y += 42
        x = m
        for sym in syms:
            vals = codec.bits(sym, pairs)
            w = len(vals) * codec.CW * s if kind in "LP" else len(vals) * codec.CW * 2
            h = codec.CH * (s if kind in "LP" else 6)
            if x + w > width - m:
                x, y = m, y + h + 14
            d.rectangle([x - 2, y - 2, x + w + 1, y + h + 1], fill=KINDS[kind][2], outline=LINE)
            if kind in "LP":
                draw_cells(d, x, y, vals, s, INK)
            elif kind == "B":
                d.rectangle([x, y, x + w - 1, y + h - 1], fill=INK)
            x += w + 14
        y += h + 34
    img = img.crop((0, 0, width, y - 34 + m))
    img.quantize(32).save(DOCS / "font-glyphs.png", optimize=True)
    print("font-glyphs.png", img.size, {k: sum(x[0] == k for x in code) for k in KINDS})


def best_piece(rows, sym, pairs, span):
    """(row, first px) of the piece of span px, cut between characters, that shows the most kinds of glyph"""
    best = None
    for r, text in enumerate(rows):
        at = [0]
        for ch in text:
            at.append(at[-1] + len(codec.bits(sym[ch], pairs)) * codec.CW)
        for i, px in enumerate(at):
            if px + span in at:
                part = text[i:at.index(px + span)]
                score = (len({sym[ch][0] for ch in part}), min(len(set(part)), 12), -len(part))
                if best is None or score > best[0]:
                    best = (score, r, px)
    return best[1:]


def tile_picture(z, x, y, pairs, code):
    with urllib.request.urlopen(f"http://127.0.0.1:8770/api/watch/i2/tile?z={z}&x={x}&y={y}&f=k") as r:
        strings = json.load(r)["t"]
    sym = {v: k for k, v in code.items()}
    texts = [s.split("\n") for s in strings]
    rows = [texts[i % len(texts)][i // len(texts)] for i in range(sum(map(len, texts)))]
    s, m, gap, n, span = 4, 30, 60, 128, 48
    zoom_row, zoom_x = best_piece(rows, sym, pairs, span)
    side = n * s
    width = 2 * m + 2 * side + gap
    img = Image.new("RGB", (width, 1100), PAPER)
    d = ImageDraw.Draw(img)
    left, right, top = m, m + side + gap, m + 40
    d.text((left, m), "What the watch shows", INK, font(24, True))
    d.text((right, m), "The characters it is made of", INK, font(24, True))
    tile = Image.new("RGB", (side, side), PAPER)
    parts = Image.new("RGB", (side, side), PAPER)
    dt, dp = ImageDraw.Draw(tile), ImageDraw.Draw(parts)
    count = 0
    for r, text in enumerate(rows):
        px = 0
        for ch in text:
            vals = codec.bits(sym[ch], pairs)
            _, ink, back = KINDS[sym[ch][0]]
            w = len(vals) * codec.CW * s
            box = [px, r * codec.CH * s, px + w - 1, (r + 1) * codec.CH * s - 1]
            dp.rectangle(box, fill=back, outline=PAPER)
            draw_cells(dt, px, box[1], vals, s, INK)
            draw_cells(dp, px, box[1], vals, s, ink)
            px += w
            count += 1
    img.paste(tile, (left, top))
    img.paste(parts, (right, top))
    for x0 in (left, right):
        d.rectangle([x0 - 1, top - 1, x0 + side, top + side], outline=GREY)
    # one row of cells, enlarged, with its characters
    ry = top + zoom_row * codec.CH * s
    for x0 in (left, right):
        d.rectangle([x0 + zoom_x * s - 2, ry - 2, x0 + (zoom_x + span) * s + 1, ry + codec.CH * s + 1], outline="#d01c1c", width=2)
    y0 = top + side + 28
    d.text((left, y0), f"The marked piece, {span} x {codec.CH} px, and its text", INK, font(24, True))
    y0 += 42
    zs = (width - 2 * m) // span
    px = 0
    for ch in rows[zoom_row]:
        vals = codec.bits(sym[ch], pairs)
        w = len(vals) * codec.CW
        if px >= zoom_x and px + w <= zoom_x + span:
            _, ink, back = KINDS[sym[ch][0]]
            x0 = left + (px - zoom_x) * zs
            d.rectangle([x0, y0, x0 + w * zs - 1, y0 + codec.CH * zs - 1], fill=back)
            draw_cells(d, x0, y0, vals, zs, ink)
            d.rectangle([x0, y0, x0 + w * zs - 1, y0 + codec.CH * zs - 1], outline=PAPER, width=2)
            shown = ch if 33 <= ord(ch) < 127 else "%02X" % ord(ch)
            d.text((x0 + w * zs / 2, y0 + codec.CH * zs + 20), shown, INK, ImageFont.truetype(MONO, 24 if len(shown) == 1 else 15),
                   anchor="mm")
        px += w
    y0 += codec.CH * zs + 52
    x0 = left
    for name, ink, back in KINDS.values():
        d.rectangle([x0, y0, x0 + 22, y0 + 22], fill=back, outline=ink, width=2)
        d.text((x0 + 32, y0 + 11), name, INK, font(19), anchor="lm")
        x0 += 32 + d.textlength(name, font(19)) + 34
    img = img.crop((0, 0, width, y0 + 22 + m))
    img.quantize(48).save(DOCS / "tile-as-text.png", optimize=True)
    print("tile-as-text.png", img.size, count, "characters,", len("".join(strings).encode()), "bytes")


if __name__ == "__main__":
    a = [int(v) for v in sys.argv[1:]] or [15, 35332, 23218]
    tables = codec.tables()
    glyph_sheet(*tables)
    tile_picture(*a, *tables)

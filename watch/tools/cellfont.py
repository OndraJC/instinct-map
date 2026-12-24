"""The "cells" map font (cellcode.py): 3 px tall glyphs of 2 px cells, one per cell pattern, per run
of blank / black cells, and per entry of the pair dictionary; the code points come from the trained tables.

    python cellfont.py OUT_DIR       writes cellfont.fnt and cellfont.png, and the phone's tables (CellTables.kt)
"""
import json
import os
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
KOTLIN = ROOT / "android/core/src/main/kotlin/app/instinctmap/core/CellTables.kt"
sys.path.insert(0, str(Path(__file__).resolve().parent))
import cellcode as codec  # noqa: E402

WIDTH = 512


def main(out_dir):
    pairs, code = codec.tables()
    chars, ink = [], []
    x = y = 0
    for sym, ch in code.items():
        vals = codec.bits(sym, pairs)
        w = len(vals) * codec.CW
        if not any(vals):
            chars.append((ord(ch), 0, 0, 0, 0, w))  # a glyph without ink must be 0x0
            continue
        if x + w > WIDTH:
            x, y = 0, y + codec.CH + 1
        for c, v in enumerate(vals):
            for i in range(codec.CW * codec.CH):
                if v >> (codec.CW * codec.CH - 1 - i) & 1:
                    ink.append((x + c * codec.CW + i % codec.CW, y + i // codec.CW))
        chars.append((ord(ch), x, y, w, codec.CH, w))
        x += w + 1
    height = y + codec.CH
    img = Image.new("RGBA", (WIDTH, height), (0, 0, 0, 0))
    for p in ink:
        img.putpixel(p, (255, 255, 255, 255))
    os.makedirs(out_dir, exist_ok=True)
    img.save(os.path.join(out_dir, "cellfont.png"))
    lines = [
        'info face="cellfont" size=3 bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=0 aa=1 '
        'padding=0,0,0,0 spacing=0,0',
        f"common lineHeight=3 base=2 scaleW={WIDTH} scaleH={height} pages=1 packed=0",
        'page id=0 file="cellfont.png"',
        f"chars count={len(chars)}",
    ]
    for cid, gx, gy, w, h, adv in sorted(chars):
        lines.append(f"char id={cid} x={gx} y={gy} width={w} height={h} xoffset=0 yoffset=0 xadvance={adv} page=0 chnl=15")
    with open(os.path.join(out_dir, "cellfont.fnt"), "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"{len(chars)} glyphs, atlas {WIDTH}x{height}")


def kotlin():
    d = json.loads(codec.TABLES.read_text())
    sym = lambda s: f"{s[0]}{s[1]}"
    KOTLIN.write_text(f'''package app.instinctmap.core

/** The cells format's tables (watch/tools/cells.json), written by watch/tools/cellfont.py: do not edit. */
internal object CellTables {{
    /** L pattern, W / B a run of blank / black cells, P one of PAIRS; in the order of their code points */
    const val ALPHABET = "{' '.join(sym(s) for s in d["alphabet"])}"
    const val PAIRS = "{' '.join(sym(a) + '+' + sym(b) for a, b in d["pairs"])}"
}}
''')


if __name__ == "__main__":
    main(sys.argv[1])
    kotlin()

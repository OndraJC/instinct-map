"""Round trip: encode random and map-like rows, decode them the way the map font draws them."""
import random
import sys
import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fontcode as fc  # noqa: E402

FONT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "watch", "resources", "fonts", "mapfont.fnt")
GLYPHS = {int(line.split()[1][3:]) for line in open(FONT) if line.startswith("char ")}


def draw(s, width):
    """What drawText() with the map font paints: True = black."""
    out = [False] * width
    x = 0
    for ch in s:
        c = ord(ch)
        assert c in GLYPHS, f"U+{c:04X} is not in the map font (watch/tools/mapfont.py)"
        if c >= fc.BLACK:
            for i in range(fc.RUNS[c - fc.BLACK]):
                if x + i < width:
                    out[x + i] = True
            x += fc.RUNS[c - fc.BLACK]
        elif c >= fc.WHITE:
            x += fc.RUNS[c - fc.WHITE]
        elif fc.LITERAL <= c < fc.LITERAL + 256:
            for i in range(8):
                if (c - fc.LITERAL) & (0x80 >> i) and x + i < width:
                    out[x + i] = True
            x += 8
        else:
            raise AssertionError(f"not a map-font glyph: U+{c:04X}")
    return out


def test_roundtrip():
    rnd = random.Random(1)
    rows = [[False] * 128, [True] * 128, [i % 2 == 0 for i in range(128)]]
    for _ in range(2000):
        p = rnd.choice([0.02, 0.2, 0.5, 0.9])
        row, c = [], rnd.random() < p
        while len(row) < 128:
            row += [c] * rnd.randint(1, 40)
            c = not c if rnd.random() < 0.7 else c
        rows.append(row[:128])
    for row in rows:
        s = fc.encode_row(row)
        assert s, "a row must never be empty (an empty string is not drawn)"
        assert draw(s, len(row)) == row


def test_cut_rows():
    """string c drawn at y = c - 1 with lines CUT_N px apart puts every row back in its place"""
    rnd = random.Random(2)
    rows = [fc.encode_row([rnd.random() < 0.1 for _ in range(128)]) for _ in range(128)]
    cut = fc.cut_rows("".join(rows), [len(r) for r in rows])
    assert len(cut) == fc.CUT_N
    placed = {}
    for c, s in enumerate(cut):
        for k, line in enumerate(s.split("\n")):
            placed[c + k * fc.CUT_N] = line
    assert [placed[y] for y in range(128)] == rows


if __name__ == "__main__":
    test_roundtrip()
    test_cut_rows()
    print("ok")

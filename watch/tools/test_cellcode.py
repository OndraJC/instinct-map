"""The cells format: tiles there and back, and every character has a glyph of the right width in the watch's font.

    uv run --no-project --with numpy python watch/tools/test_cellcode.py
"""
import re
from pathlib import Path

import numpy as np

import cellcode

FONT = Path(__file__).resolve().parents[1] / "resources/fonts/cellfont.fnt"
pairs, code = cellcode.tables()
adv = {int(m[1]): int(m[2]) for m in re.finditer(r"char id=(\d+) .*xadvance=(\d+)", FONT.read_text())}
assert {ord(c): cellcode.CW * len(cellcode.bits(s, pairs)) for s, c in code.items()} == adv

rnd = np.random.default_rng(1)
used = set()
for n in range(60):
    if n % 3 == 0:
        t = rnd.random((128, 128)) < rnd.random()  # noise
    else:  # blocks: runs of every length
        t = np.zeros((128, 128), bool)
        for _ in range(40):
            y, x = rnd.integers(0, 128, 2)
            t[y:y + rnd.integers(1, 60), x:x + rnd.integers(1, 129)] ^= True
    s = cellcode.encode(t, pairs, code)
    assert len(s) == cellcode.STRINGS and all(row for part in s for row in part.split("\n"))
    assert (cellcode.decode(s, pairs, code, t.shape) == t).all()
    used |= set("".join(s))
print(f"cellcode: 60 tiles there and back, {len(used) - 1} of {len(code)} glyphs used")

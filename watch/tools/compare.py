"""Compare a simulator screenshot with a reference screenshot from the watch, pixel by pixel.

    python compare.py REFERENCE SHOT [DIFF.png]

REFERENCE: a screenshot from the watch (1-bit BMP/PNG, 176x176). SHOT: a simulator screenshot (build.sh -a
saves them in bin/shots/). Pixels the simulator covers with its own mask (grey corners, the sub-window's bezel)
are skipped. Prints the number of differing pixels, then each cluster of them with its box and the shift of
the shot that removes it (dx > 0: the shot is drawn too far right, move it left). DIFF.png (4x): red = only in
the reference, green = only in the shot, blue = masked.
"""
import sys

from PIL import Image

GAP = 3  # differing pixels this close belong to one cluster
SHIFT = 4  # shifts tried, in each direction


def load(path):
    im = Image.open(path).convert("RGB")
    if im.size != (176, 176):
        sys.exit(f"{path}: {im.size}, expected 176x176")
    return im.load()


def main(ref_path, shot_path, out=None):
    ref, shot = load(ref_path), load(shot_path)

    def ink_ref(x, y):
        return sum(ref[x, y]) < 384

    def masked(x, y):
        v = sum(shot[x, y]) // 3
        return 40 < v < 215

    def ink_shot(x, y):
        return sum(shot[x, y]) < 384

    diff = [(x, y) for y in range(176) for x in range(176) if not masked(x, y) and ink_ref(x, y) != ink_shot(x, y)]
    total = sum(1 for y in range(176) for x in range(176) if not masked(x, y))
    print(f"{len(diff)} differing pixels of {total} compared")

    # clusters: boxes grown while a differing pixel is within GAP of one
    boxes = []
    for x, y in diff:
        for b in boxes:
            if b[0] - GAP <= x <= b[2] + GAP and b[1] - GAP <= y <= b[3] + GAP:
                b[0], b[1], b[2], b[3] = min(b[0], x), min(b[1], y), max(b[2], x), max(b[3], y)
                b[4] += 1
                break
        else:
            boxes.append([x, y, x, y, 1])
    merged = True
    while merged:
        merged = False
        for i in range(len(boxes)):
            for j in range(i + 1, len(boxes)):
                a, b = boxes[i], boxes[j]
                if a[0] - GAP <= b[2] and b[0] - GAP <= a[2] and a[1] - GAP <= b[3] and b[1] - GAP <= a[3]:
                    boxes[i] = [min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3]), a[4] + b[4]]
                    del boxes[j]
                    merged = True
                    break
            if merged:
                break

    for x0, y0, x1, y1, n in sorted(boxes, key=lambda b: (b[1], b[0])):
        best = None
        for dy in range(-SHIFT, SHIFT + 1):
            for dx in range(-SHIFT, SHIFT + 1):
                d = 0
                for y in range(y0, y1 + 1):
                    for x in range(x0, x1 + 1):
                        sx, sy = x + dx, y + dy
                        if not (0 <= sx < 176 and 0 <= sy < 176) or masked(sx, sy):
                            continue
                        d += ink_ref(x, y) != ink_shot(sx, sy)
                if best is None or d < best[0] or (d == best[0] and abs(dx) + abs(dy) < abs(best[1]) + abs(best[2])):
                    best = (d, dx, dy)
        print(f"  box x {x0}-{x1} y {y0}-{y1}: {n} px; best shift dx {best[1]:+d} dy {best[2]:+d} leaves {best[0]}")

    if out:
        img = Image.new("RGB", (176, 176))
        p = img.load()
        for y in range(176):
            for x in range(176):
                if masked(x, y):
                    p[x, y] = (200, 200, 255)
                elif ink_ref(x, y) == ink_shot(x, y):
                    p[x, y] = (0, 0, 0) if ink_ref(x, y) else (255, 255, 255)
                else:
                    p[x, y] = (255, 0, 0) if ink_ref(x, y) else (0, 170, 0)
        img.resize((704, 704), Image.NEAREST).save(out)


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    main(*sys.argv[1:4])

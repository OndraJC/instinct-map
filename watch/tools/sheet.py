"""Contact sheet of simulator screenshots: python sheet.py OUT.png SHOT.png..."""
import os
import sys

from PIL import Image, ImageDraw

out, files = sys.argv[1], sys.argv[2:]
k, cols = 2, 4
rows = (len(files) + cols - 1) // cols
sheet = Image.new("RGB", (cols * (176 * k + 10), rows * (176 * k + 26)), "#888")
d = ImageDraw.Draw(sheet)
for i, f in enumerate(files):
    x, y = (i % cols) * (176 * k + 10), (i // cols) * (176 * k + 26)
    sheet.paste(Image.open(f).convert("RGB").resize((176 * k, 176 * k), Image.NEAREST), (x, y + 20))
    d.text((x + 4, y + 4), os.path.basename(f)[:-4], fill="black")
sheet.save(out)

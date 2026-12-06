// 1-bit rows -> map-font strings (port of ../tile-origin/fontcode.py; the glyphs: ../watch/tools/mapfont.py).
//   U+0100 + b  8 px literal, leftmost pixel = bit 7
//   U+0200 + n  n white pixels (advance only)
//   U+0300 + n  n black pixels

const LITERAL = 0x100;
const WHITE = 0x200;
const BLACK = 0x300;
const RUN_MAX = 128;
const MIN_RUN = 8;

/** row[start .. start + n), 1 = black. Trailing white is dropped; a blank row is one white pixel. */
export function encodeRow(bits: Uint8Array, start: number, n: number): string {
  while (n > 0 && !bits[start + n - 1]) n--;
  const out: number[] = [];
  let x = 0;
  while (x < n) {
    const c = bits[start + x];
    let r = 1;
    while (x + r < n && bits[start + x + r] === c && r < RUN_MAX) r++;
    if (r >= MIN_RUN) {
      out.push((c ? BLACK : WHITE) + r);
      x += r;
      continue;
    }
    let b = 0;
    for (let i = 0; i < 8; i++) if (x + i < n && bits[start + x + i]) b |= 0x80 >> i;
    out.push(LITERAL + b);
    x += 8;
  }
  return out.length ? String.fromCharCode(...out) : String.fromCharCode(WHITE + 1);
}

/** The JSON the watch takes for one tile: {"t": rows concatenated, "n": row lengths}. */
export function tileJson(bits: Uint8Array, stride: number, x0: number, y0: number, size: number): string {
  const rows: string[] = [];
  for (let y = 0; y < size; y++) rows.push(encodeRow(bits, (y0 + y) * stride + x0, size));
  return JSON.stringify({ t: rows.join(''), n: rows.map((r) => r.length) });
}

/** ../watch/source/Config.mc CUT_N: a line break of the map font moves 5 px down on the watch. */
export const CUT_N = 5;

/**
 * A tile's rows (all in `text`, `lens` characters each) as n strings: string c holds rows c, c + n, ... joined
 * with "\n" (../tile-origin/fontcode.py cut_rows). The watch draws string c at y = c - 1: n drawText() calls a tile.
 */
export function cutRows(text: string, lens: number[], n = CUT_N): string[] {
  const rows: string[] = [];
  let p = 0;
  for (const k of lens) {
    rows.push(text.slice(p, p + k));
    p += k;
  }
  return Array.from({ length: n }, (_, c) => rows.filter((_, y) => y % n === c).join('\n'));
}

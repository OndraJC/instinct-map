// 1-bit rows -> map-font strings (port of ../tile-origin/fontcode.py; the glyphs: ../watch/tools/mapfont.py).
//   U+0100 + b  8 px literal, leftmost pixel = bit 7 (b = 1..254)
//   U+0200 + i  a white run of the i-th run length (advance only; U+0200, 8 px, is also a blank row)
//   U+0300 + i  a black run of the i-th run length
// Run lengths 8..16 px, then 24, 32, ... 128 (runGlyph), numbered without gaps (runIndex): the font has only these
// (../tile-origin/fontcode.py: what each glyph costs the watch).

const LITERAL = 0x100;
const WHITE = 0x200;
const BLACK = 0x300;
const RUN_MAX = 128;
const MIN_RUN = 8;
const RUN_STEP = 8;
/** Of the encoding (tile-origin/fontcode.py VERSION), in tile cache keys: tiles encoded for another font are not reused. */
export const FONT_VERSION = 2;

/** The longest run with a glyph of at most r pixels (r >= MIN_RUN; tile-origin/fontcode.py run_glyph). */
export function runGlyph(r: number): number {
  r = Math.min(r, RUN_MAX);
  return r <= 2 * RUN_STEP ? r : r - (r % RUN_STEP);
}

/** The number of run length g (a runGlyph): 8..16 -> 0..8, 24 -> 9, ... 128 -> 22 (fontcode.py RUN_INDEX). */
export const runIndex = (g: number) => (g <= 2 * RUN_STEP ? g - MIN_RUN : g / RUN_STEP + 6);

/** row[start .. start + n), 1 = black. Trailing white is dropped; a blank row is U+0200 (8 white px). */
export function encodeRow(bits: Uint8Array, start: number, n: number): string {
  while (n > 0 && !bits[start + n - 1]) n--;
  const out: number[] = [];
  let x = 0;
  while (x < n) {
    const c = bits[start + x];
    let r = 1;
    while (x + r < n && bits[start + x + r] === c && r < RUN_MAX) r++;
    if (r >= MIN_RUN) {
      r = runGlyph(r);
      out.push((c ? BLACK : WHITE) + runIndex(r));
      x += r;
      continue;
    }
    let b = 0;
    for (let i = 0; i < 8; i++) if (x + i < n && bits[start + x + i]) b |= 0x80 >> i;
    out.push(LITERAL + b);
    x += 8;
  }
  return out.length ? String.fromCharCode(...out) : String.fromCharCode(WHITE);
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

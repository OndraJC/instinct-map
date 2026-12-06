// Colour map -> 1 bit, ported from ../tile-origin/convert.py (m_lines): a pixel is black when it is darker
// than its 11 x 11 neighbourhood (keeps casings, contours and text, drops flat fills), or simply dark.
// Integer arithmetic only: it runs per tile on a Worker with a tight CPU budget.

import type { Grey } from './png';

const R = 5; // box radius: 11 x 11
const AREA = (2 * R + 1) * (2 * R + 1);
// black when lum < mean - 0.07 * 255, i.e. lum * AREA * 100 < sum * 100 - 1785 * AREA, or lum < 0.32 * 255
const OFFSET = 1785 * AREA;
const DARK = 82; // lum < 81.6

/**
 * 1 = black, for the region (x0, y0, rw, rh) of the image; the result is rw x rh. The box blur sees the
 * image around the region (up to its edges, where the edge pixels repeat, as PIL's BoxBlur).
 */
export function lines(img: Grey, x0 = 0, y0 = 0, rw = img.width, rh = img.height): Uint8Array {
  const { width: w, height: h, lum } = img;
  // horizontal sums for the rows the vertical pass needs
  const ya = Math.max(0, y0 - R), yb = Math.min(h - 1, y0 + rh - 1 + R);
  const rows = new Int32Array((yb - ya + 1) * rw);
  for (let y = ya; y <= yb; y++) {
    const row = y * w;
    let s = 0;
    for (let k = x0 - R; k <= x0 + R; k++) s += lum[row + (k < 0 ? 0 : k >= w ? w - 1 : k)];
    const o = (y - ya) * rw;
    for (let x = 0; x < rw; x++) {
      rows[o + x] = s;
      const add = x0 + x + R + 1, sub = x0 + x - R;
      s += lum[row + (add >= w ? w - 1 : add)] - lum[row + (sub < 0 ? 0 : sub)];
    }
  }
  const at = (y: number) => ((y < 0 ? 0 : y >= h ? h - 1 : y) - ya) * rw;
  const out = new Uint8Array(rw * rh);
  for (let x = 0; x < rw; x++) {
    let s = 0;
    for (let k = y0 - R; k <= y0 + R; k++) s += rows[at(k) + x];
    for (let y = 0; y < rh; y++) {
      const l = lum[(y0 + y) * w + x0 + x];
      out[y * rw + x] = l < DARK || l * AREA * 100 < s * 100 - OFFSET ? 1 : 0;
      s += rows[at(y0 + y + R + 1) + x] - rows[at(y0 + y - R) + x];
    }
  }
  return out;
}

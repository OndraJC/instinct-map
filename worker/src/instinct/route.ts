// The active route for the Instinct 2 app: Web Mercator pixels at zoom 20 (fits a 32-bit Number on the
// watch), thinned to what its memory takes, sent as x0, y0 and then deltas.

import type { WatchPayload } from '../route/watchFormat';
import { ROT_N, rotationPlan, withRamps } from './rotation';

const HALF = 20037508.34; // EPSG:3857 half extent, metres
const WORLD = 2 ** 28; // 256 << 20
export const MAX_POINTS = 300;

/** EPSG:3857 metres -> world pixels at zoom 20 */
export function toWorld(x: number, y: number): [number, number] {
  return [Math.round(((x + HALF) / (2 * HALF)) * WORLD), Math.round(((HALF - y) / (2 * HALF)) * WORLD)];
}

/** Douglas-Peucker; returns the indices kept. */
function dp(pts: [number, number][], tol: number): number[] {
  const keep = new Uint8Array(pts.length);
  keep[0] = keep[pts.length - 1] = 1;
  const stack: [number, number][] = [[0, pts.length - 1]];
  const t2 = tol * tol;
  while (stack.length) {
    const [a, b] = stack.pop()!;
    const [ax, ay] = pts[a];
    const dx = pts[b][0] - ax, dy = pts[b][1] - ay;
    const L = dx * dx + dy * dy;
    let best = -1, bi = -1;
    for (let i = a + 1; i < b; i++) {
      const [px, py] = pts[i];
      const t = L === 0 ? 0 : Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / L));
      const d = (ax + t * dx - px) ** 2 + (ay + t * dy - py) ** 2;
      if (d > best) { best = d; bi = i; }
    }
    if (bi >= 0 && best > t2) {
      keep[bi] = 1;
      stack.push([a, bi], [bi, b]);
    }
  }
  const out: number[] = [];
  keep.forEach((k, i) => k && out.push(i));
  return out;
}

/** The route the watch gets: points (flat) and the route-up plan with its ramps, at most MAX_POINTS points
 * including the ramps' added points: a long route is simplified more, down to MIN_POINTS; if the ramps still
 * do not fit (very many turns), no ramps: the map turns at once at each turn. n: rotation steps (16 or 8, as the
 * watch asks). Must match ../tile-origin/server.py. */
export const MIN_POINTS = 150;
export function instinctRoute(
  payload: WatchPayload,
  max = MAX_POINTS,
  min = MIN_POINTS,
  n = ROT_N,
): { p: number[]; rr: number[] } {
  let limit = max;
  for (;;) {
    const pts = instinctPoints(payload, limit);
    const r = withRamps(pts, rotationPlan(pts, n), n);
    if (r.p.length / 2 <= max) return r;
    if (limit <= min) break;
    limit = Math.max(min, pts.length / 2 - (r.p.length / 2 - max));
  }
  const p = instinctPoints(payload, max);
  return { p, rr: rotationPlan(p, n) };
}

/** Flat [x0, y0, dx1, dy1, ...]; the tolerance starts at ~1 px at zoom 16 and grows until it fits. */
export function instinctPoints(payload: WatchPayload, max = MAX_POINTS): number[] {
  const pts: [number, number][] = [];
  for (let i = 0; i + 1 < payload.c.length; i += 3) {
    pts.push(toWorld(payload.c[i], payload.c[i + 1]));
  }
  let idx = pts.map((_, i) => i);
  if (pts.length > 2) {
    for (let tol = 16; ; tol *= 1.5) {
      idx = dp(pts, tol);
      if (idx.length <= max) break;
    }
  }
  const flat: number[] = [];
  let px = 0, py = 0;
  idx.forEach((i, k) => {
    const [x, y] = pts[i];
    flat.push(k === 0 ? x : x - px, k === 0 ? y : y - py);
    px = x;
    py = y;
  });
  return flat;
}

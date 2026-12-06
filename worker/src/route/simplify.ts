// Route reduction for the watch. The companion app trimmed routes to a point budget with an optional
// Douglas-Peucker pass followed by nth-point sampling. Here Douglas-Peucker is run once to compute,
// for every point, the tolerance at which it would be dropped; keeping the highest-ranked points
// then equals Douglas-Peucker at the tightest tolerance that fits the budget (no nth-point sampling).
import type { Point } from './geo';

const EARTH_RADIUS_M = 6371e3;

/** Local equirectangular projection in metres, accurate enough at route scale. */
function projectLocal(points: Point[]): { xs: Float64Array; ys: Float64Array } {
  let latSum = 0;
  for (const p of points) latSum += p.lat;
  const cosLat = Math.cos(((latSum / Math.max(points.length, 1)) * Math.PI) / 180);
  const k = (EARTH_RADIUS_M * Math.PI) / 180;
  const xs = new Float64Array(points.length);
  const ys = new Float64Array(points.length);
  points.forEach((p, i) => {
    xs[i] = p.lon * k * cosLat;
    ys[i] = p.lat * k;
  });
  return { xs, ys };
}

function segmentDistance(xs: Float64Array, ys: Float64Array, p: number, s: number, e: number): number {
  const dx = xs[e] - xs[s];
  const dy = ys[e] - ys[s];
  const lenSq = dx * dx + dy * dy;
  let t = lenSq === 0 ? 0 : ((xs[p] - xs[s]) * dx + (ys[p] - ys[s]) * dy) / lenSq;
  t = Math.max(0, Math.min(1, t));
  return Math.hypot(xs[p] - (xs[s] + t * dx), ys[p] - (ys[s] + t * dy));
}

/**
 * Douglas-Peucker significance (metres) of every point, evaluated independently within each
 * pair of consecutive anchors. Anchors get Infinity. A point is kept by Douglas-Peucker with
 * tolerance eps exactly when significance > eps.
 */
export function significance(points: Point[], anchors: number[]): Float64Array {
  const { xs, ys } = projectLocal(points);
  const sig = new Float64Array(points.length);
  for (const a of anchors) sig[a] = Infinity;

  const stack: Array<[number, number, number]> = [];
  for (let i = 0; i < anchors.length - 1; i++) {
    stack.push([anchors[i], anchors[i + 1], Infinity]);
  }
  while (stack.length > 0) {
    const [s, e, parent] = stack.pop()!;
    if (e - s < 2) continue;
    let maxD = -1;
    let maxI = -1;
    for (let i = s + 1; i < e; i++) {
      const d = segmentDistance(xs, ys, i, s, e);
      if (d > maxD) {
        maxD = d;
        maxI = i;
      }
    }
    // a point can only survive if the split above it survived
    const eff = Math.min(maxD, parent);
    sig[maxI] = eff;
    stack.push([s, maxI, eff], [maxI, e, eff]);
  }
  return sig;
}

/**
 * Indices (sorted) to keep: all anchors plus the most significant other points, at most
 * `pointLimit` in total, never keeping points less significant than `minToleranceM`.
 */
export function selectIndices(
  points: Point[],
  anchorIndices: number[],
  pointLimit: number,
  minToleranceM: number,
): number[] {
  if (points.length === 0) return [];
  const anchors = [...new Set([0, points.length - 1, ...anchorIndices])].sort((a, b) => a - b);
  const sig = significance(points, anchors);

  const candidates: number[] = [];
  for (let i = 0; i < points.length; i++) {
    if (sig[i] !== Infinity && sig[i] > minToleranceM) candidates.push(i);
  }
  const budget = Math.max(pointLimit - anchors.length, 0);
  const kept =
    candidates.length <= budget
      ? candidates
      : candidates.sort((a, b) => sig[b] - sig[a]).slice(0, budget);

  return [...anchors, ...kept].sort((a, b) => a - b);
}

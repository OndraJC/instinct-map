// Route-up map for the Instinct 2: the map turned so the route ahead points roughly up. The
// turn comes only from the route, in ROT_N steps, so it is planned here once per route. Must match
// ../tile-origin/rotation.py (which renders the rotated tiles and describes the tile grid of each rotation).

export const ROT_N = 16; // rotation steps of 22.5 degrees (the watch ramps through them at a turn)
// The plan minimises, along the route, sum(metres * (misalignment / 45 degrees)^2) + SWITCH_M per turn:
// a turn is worth it when it saves the equivalent of SWITCH_M metres a whole 45 degrees off. A corner turns
// once, at the corner; wiggles and short detours do not turn the map.
const SWITCH_M = 800;
const EARTH = 40075016.686;
const WORLD = 2 ** 28; // 256 << 20

/** real metres per world pixel at a world y (zoom 20) */
function mpp(y: number): number {
  const lat = Math.atan(Math.sinh(Math.PI - (2 * Math.PI * y) / WORLD));
  return (EARTH * Math.cos(lat)) / WORLD;
}

/** flat [x0, y0, dx1, dy1, ...] -> [i0, r0, i1, r1, ...]: from point i_k on (the segment from it to the
 * next point), rotation r_k of n. Dynamic programming over the segments and the n rotations. */
export function rotationPlan(flat: number[], n = ROT_N): number[] {
  const pts: [number, number][] = [];
  let x = 0, y = 0;
  for (let i = 0; i + 1 < flat.length; i += 2) {
    x += flat[i];
    y += flat[i + 1];
    pts.push([x, y]);
  }
  if (pts.length < 2) return [0, 0];
  const step = 360 / n;
  const mod = (a: number, m: number) => ((a % m) + m) % m;
  let best: number[] | null = null; // best[r]: lowest cost of the route so far ending in rotation r
  const back: number[][] = []; // back[i][r]: rotation of segment i - 1 on that best path
  for (let i = 0; i + 1 < pts.length; i++) {
    const [ax, ay] = pts[i], [bx, by] = pts[i + 1];
    const m = Math.hypot(bx - ax, by - ay) * mpp((ay + by) / 2);
    const heading = mod((Math.atan2(bx - ax, -(by - ay)) * 180) / Math.PI, 360); // clockwise from north
    const cost: number[] = [];
    for (let r = 0; r < n; r++) {
      const off = Math.abs(mod(heading - r * step + 180, 360) - 180);
      cost.push(m * (off / 45) ** 2);
    }
    if (best === null) {
      best = cost;
      back.push(new Array<number>(n).fill(0));
      continue;
    }
    const nxt: number[] = [], frm: number[] = [];
    for (let r = 0; r < n; r++) {
      let k = r, v = best[r]; // staying is free; ties keep the rotation, then the lowest r
      for (let q = 0; q < n; q++) {
        if (best[q] + SWITCH_M < v) {
          k = q;
          v = best[q] + SWITCH_M;
        }
      }
      nxt.push(v + cost[r]);
      frm.push(k);
    }
    best = nxt;
    back.push(frm);
  }
  let r = 0;
  for (let q = 1; q < n; q++) if (best![q] < best![r]) r = q;
  const rots = new Array<number>(back.length);
  for (let i = back.length - 1; i >= 0; i--) {
    rots[i] = r;
    r = back[i][r];
  }
  const out: number[] = [];
  rots.forEach((q, i) => {
    if (!out.length || out[out.length - 1] !== q) out.push(i, q);
  });
  return out;
}

// A turn of the plan is not one jump: withRamps() spreads it over the steps between, on a ramp centred on the
// turn's point, RAMP_STEP_M per step and at most RAMP_MAX_M long, each step at a route point of its own.
const RAMP_STEP_M = 20;
const RAMP_MAX_M = 120;

/** flat route and its plan (rotationPlan) -> the route with a point added at each step of each turn's ramp,
 * and the plan with those steps: the watch only looks up the rotation of the segment it is on. A ramp is at
 * most half the way to the turns before and after it. Must match ../tile-origin/rotation.py with_ramps. */
export function withRamps(flat: number[], rr: number[], n = ROT_N): { p: number[]; rr: number[] } {
  const pts: [number, number][] = [];
  let x = 0, y = 0;
  for (let i = 0; i + 1 < flat.length; i += 2) {
    x += flat[i];
    y += flat[i + 1];
    pts.push([x, y]);
  }
  if (pts.length < 2 || rr.length < 4) return { p: flat.slice(), rr: rr.slice() };
  const mod = (a: number, m: number) => ((a % m) + m) % m;
  const s = [0];
  for (let i = 0; i + 1 < pts.length; i++) {
    const [ax, ay] = pts[i], [bx, by] = pts[i + 1];
    s.push(s[i] + Math.hypot(bx - ax, by - ay) * mpp((ay + by) / 2));
  }
  const turns: [number, number, number][] = [];
  for (let k = 2; k + 1 < rr.length; k += 2) {
    const a = rr[k - 1], b = rr[k + 1];
    turns.push([s[rr[k]], a, mod(b - a + Math.floor(n / 2), n) - Math.floor(n / 2)]);
  }
  const switches: [number, number][] = []; // metres along the route, rotation from there on
  turns.forEach(([sk, a, d], t) => {
    let h = Math.min(Math.abs(d) * RAMP_STEP_M, RAMP_MAX_M) / 2;
    if (t > 0) h = Math.min(h, (sk - turns[t - 1][0]) / 2);
    if (t + 1 < turns.length) h = Math.min(h, (turns[t + 1][0] - sk) / 2);
    for (let j = 1; j <= Math.abs(d); j++) {
      const m = sk + ((j - 0.5) * 2 * h) / Math.abs(d) - h;
      switches.push([Math.min(Math.max(m, 0), s[s.length - 1]), mod(a + (d > 0 ? j : -j), n)]);
    }
  });
  // the point of each switch: an existing one within half a metre, else a new one on its segment
  const extra = new Map<number, [number, number][]>(); // segment -> [metres, switch number]
  const at: [string, number][] = [];
  switches.forEach(([m], w) => {
    let i = 0; // the last i with s[i] <= m (bisect_right - 1), within the segments
    while (i + 1 < s.length && s[i + 1] <= m) i++;
    i = Math.max(0, Math.min(pts.length - 2, i));
    if (m - s[i] < 0.5) at[w] = ['p', i];
    else if (s[i + 1] - m < 0.5) at[w] = ['p', i + 1];
    else {
      if (!extra.has(i)) extra.set(i, []);
      extra.get(i)!.push([m, w]);
      at[w] = ['x', -1];
    }
  });
  const out: [number, number][] = [];
  const index: number[] = [];
  pts.forEach(([px, py], i) => {
    index[i] = out.length;
    out.push([px, py]);
    const add = (extra.get(i) ?? []).slice().sort((u, v) => u[0] - v[0] || u[1] - v[1]);
    for (const [m, w] of add) {
      const [ax, ay] = pts[i], [bx, by] = pts[i + 1];
      const f = (m - s[i]) / (s[i + 1] - s[i]);
      at[w] = ['n', out.length];
      out.push([Math.floor(ax + (bx - ax) * f + 0.5), Math.floor(ay + (by - ay) * f + 0.5)]);
    }
  });
  const plan = [0, rr[1]];
  switches.forEach(([, r], w) => {
    const i = at[w][0] === 'p' ? index[at[w][1]] : at[w][1];
    if (plan[plan.length - 2] === i) plan[plan.length - 1] = r;
    else if (plan[plan.length - 1] !== r) plan.push(i, r);
  });
  const p: number[] = [];
  out.forEach(([qx, qy], k) => p.push(k === 0 ? qx : qx - out[k - 1][0], k === 0 ? qy : qy - out[k - 1][1]));
  return { p, rr: plan };
}

/** r of n with the smallest n (2 of 16 = 1 of 8): one cache entry per angle */
export function reduceRotation(r: number, n: number): [number, number] {
  const gcd = (a: number, b: number): number => (b ? gcd(b, a % b) : a);
  const g = gcd(r, n) || 1;
  return [r / g, n / g];
}

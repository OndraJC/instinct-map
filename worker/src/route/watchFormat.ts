// The processed route as the web manager stores it in D1 (the route format of the Breadcrumb datafield,
// BreadcrumbTrack.handleRouteV2 / breadcrumb-mobile Route2.payload(), which this processing was ported from).
// The Instinct route (../instinct/route.ts instinctRoute) is derived from it on every request.
import { toRect, type Point } from './geo';
import type { Turn } from './turns';

export interface WatchPayload {
  /** flat [x, y, altitude, ...] in EPSG:3857 metres */
  c: number[];
  /** packed turns: ((angleDeg + 180) << 16) | coordinateIndex */
  d: number[];
}

export function packTurn(turn: Turn): number {
  const angleOffset = Math.trunc(turn.angleDeg) + 180;
  return ((angleOffset & 0xffff) << 16) | (turn.index & 0xffff);
}

export function unpackTurn(packed: number): Turn {
  return { index: packed & 0xffff, angleDeg: ((packed >>> 16) & 0xffff) - 180 };
}

export function toWatchPayload(points: Point[], turns: Turn[]): WatchPayload {
  const c: number[] = [];
  // a point that cannot be projected is dropped, so turn indices have to follow
  const newIndex = new Map<number, number>();
  points.forEach((p, i) => {
    const r = toRect(p);
    if (!r) return;
    newIndex.set(i, c.length / 3);
    c.push(r.x, r.y, r.alt);
  });
  const d = turns
    .filter((t) => newIndex.has(t.index))
    .map((t) => packTurn({ index: newIndex.get(t.index)!, angleDeg: t.angleDeg }));
  return { c, d };
}

const MAX_POINTS = 2000;

/** Throws if the payload could crash or confuse the watch. */
export function validateWatchPayload(value: unknown): WatchPayload {
  const p = value as Partial<WatchPayload> | null;
  if (!p || !Array.isArray(p.c) || !Array.isArray(p.d)) throw new Error('payload needs arrays c and d');
  if (p.c.length === 0 || p.c.length % 3 !== 0) throw new Error('c must hold x,y,altitude triples');
  if (p.c.length / 3 > MAX_POINTS) throw new Error(`too many points (max ${MAX_POINTS})`);
  if (!p.c.every((v) => typeof v === 'number' && Number.isFinite(v))) throw new Error('c must be finite numbers');
  const pointCount = p.c.length / 3;
  for (const v of p.d) {
    if (typeof v !== 'number' || !Number.isInteger(v)) throw new Error('d must be integers');
    const t = unpackTurn(v);
    if (t.index >= pointCount || t.angleDeg < -180 || t.angleDeg > 180) throw new Error('d has an invalid turn');
  }
  return { c: p.c, d: p.d };
}

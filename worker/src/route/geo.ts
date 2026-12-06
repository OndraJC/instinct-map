// Geometry helpers, ported from breadcrumb-mobile protocol/todevice/Route.kt.
// Coordinates are kept as 32-bit floats (Math.fround) to match what the companion app sent.

export interface Point {
  lat: number;
  lon: number;
  alt: number;
}

export interface RectPoint {
  x: number;
  y: number;
  alt: number;
}

const PI360 = Math.PI / 360;
const PI180 = Math.PI / 180;
// Kotlin: 20037508.34f / 180.0f (float maths)
const LON_CONVERSION = Math.fround(Math.fround(20037508.34) / Math.fround(180));
const EARTH_RADIUS_M = 6371e3;

/** EPSG:4326 -> EPSG:3857 metres (as RectangularPoint.latLon2xy of the Breadcrumb datafield). */
export function toRect(p: Point): RectPoint | null {
  const y = Math.fround((Math.log(Math.tan((90 + p.lat) * PI360)) / PI180) * LON_CONVERSION);
  const x = Math.fround(p.lon * LON_CONVERSION);
  if (!Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(p.alt)) return null;
  return { x, y, alt: Math.fround(p.alt) };
}

/** Haversine distance in metres. */
export function distanceM(a: Point, b: Point): number {
  const lat1 = a.lat * PI180;
  const lat2 = b.lat * PI180;
  const dLat = (b.lat - a.lat) * PI180;
  const dLon = (b.lon - a.lon) * PI180;
  const h =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
  return EARTH_RADIUS_M * 2 * Math.atan2(Math.sqrt(h), Math.sqrt(1 - h));
}

/** Initial bearing in degrees, 0-360. */
export function bearingDeg(a: Point, b: Point): number {
  const lat1 = a.lat * PI180;
  const lat2 = b.lat * PI180;
  const dLon = (b.lon - a.lon) * PI180;
  const y = Math.sin(dLon) * Math.cos(lat2);
  const x = Math.cos(lat1) * Math.sin(lat2) - Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLon);
  return ((Math.atan2(y, x) / PI180) + 360) % 360;
}

/** Perpendicular distance (metres, projected) from p to segment start-end. */
export function distanceToSegmentM(p: Point, start: Point, end: Point): number {
  const pp = toRect(p);
  const s = toRect(start);
  const e = toRect(end);
  if (!pp || !s || !e) return 0;
  const dx = e.x - s.x;
  const dy = e.y - s.y;
  if (dx === 0 && dy === 0) return distanceM(p, start);
  const t = ((pp.x - s.x) * dx + (pp.y - s.y) * dy) / (dx * dx + dy * dy);
  if (t < 0) return distanceM(p, start);
  if (t > 1) return distanceM(p, end);
  const projX = s.x + t * dx;
  const projY = s.y + t * dy;
  return Math.hypot(pp.x - projX, pp.y - projY);
}

export function totalDistanceM(points: Point[]): number {
  let d = 0;
  for (let i = 1; i < points.length; i++) d += distanceM(points[i - 1], points[i]);
  return d;
}

/** Total ascent with a small hysteresis so GPS/DEM noise does not inflate it. */
export function totalAscentM(points: Point[], thresholdM = 3): number {
  if (points.length === 0) return 0;
  let ascent = 0;
  let ref = points[0].alt;
  for (const p of points) {
    if (p.alt - ref >= thresholdM) {
      ascent += p.alt - ref;
      ref = p.alt;
    } else if (ref - p.alt >= thresholdM) {
      ref = p.alt;
    }
  }
  return ascent;
}

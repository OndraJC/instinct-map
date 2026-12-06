import { describe, expect, it } from 'vitest';
import { distanceM, toRect, type Point } from '../src/route/geo';
import { mergeWaypoints, parseGpx } from '../src/route/gpx';
import { DEFAULT_OPTIONS, processGpx, processPoints } from '../src/route/process';
import { detectTurnIndices } from '../src/route/turns';
import { packTurn, unpackTurn, validateWatchPayload } from '../src/route/watchFormat';

/** A synthetic hike: legs of [heading degrees, points] 15 m apart with a little wiggle, climbing and descending. */
function sampleTrack(): string {
  const legs: [number, number][] = [[10, 40], [80, 30], [140, 35], [60, 25], [200, 40], [270, 30], [330, 30]];
  const mLat = 1 / 111_195;
  const mLon = 1 / (111_195 * Math.cos((50 * Math.PI) / 180));
  let lat = 50.08, lon = 14.42, i = 0;
  const pts: string[] = [];
  for (const [heading, n] of legs) {
    for (let k = 0; k < n; k++, i++) {
      const h = ((heading + 12 * Math.sin(i / 3)) * Math.PI) / 180;
      lat += 15 * Math.cos(h) * mLat;
      lon += 15 * Math.sin(h) * mLon;
      const ele = (300 + 80 * Math.sin(i / 40)).toFixed(1);
      pts.push(`<trkpt lat="${lat.toFixed(7)}" lon="${lon.toFixed(7)}"><ele>${ele}</ele></trkpt>`);
    }
  }
  return `<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
<metadata><name>Sample hike</name></metadata>
<trk><name>Sample hike</name><trkseg>
${pts.join('\n')}
</trkseg></trk>
</gpx>`;
}

const sampleGpx = sampleTrack();

/** straight segments meeting at right angles: east 300 m, then north 300 m, then east 300 m */
function zigzag(stepM = 10): Point[] {
  const dLat = stepM / 111_195;
  const dLon = stepM / (111_195 * Math.cos((50 * Math.PI) / 180));
  const pts: Point[] = [];
  let lat = 50;
  let lon = 14;
  for (let i = 0; i < 30; i++) pts.push({ lat, lon: (lon += dLon), alt: 200 });
  for (let i = 0; i < 30; i++) pts.push({ lat: (lat += dLat), lon, alt: 200 + i });
  for (let i = 0; i < 30; i++) pts.push({ lat, lon: (lon += dLon), alt: 230 });
  return pts;
}

describe('projection', () => {
  it('matches the Breadcrumb latLon2xy formula', () => {
    // RectangularPoint.latLon2xy: x = lon * 20037508.34/180, y = ln(tan((90+lat)*pi/360))/(pi/180) * same
    const r = toRect({ lat: 50, lon: 14, alt: 300 })!;
    expect(r.x).toBeCloseTo(1558472.9, 0);
    expect(r.y).toBeCloseTo(6446275.8, 0);
    expect(r.alt).toBe(300);
  });
});

describe('turn packing', () => {
  it('round-trips angle and index (as Breadcrumb DirectionPointArray)', () => {
    for (const t of [
      { index: 0, angleDeg: -180 },
      { index: 399, angleDeg: 90 },
      { index: 65535, angleDeg: 180 },
      { index: 12, angleDeg: -45 },
    ]) {
      expect(unpackTurn(packTurn(t))).toEqual(t);
    }
    // same expression as Route2.payload(): ((angle + 180) and 0xFFFF) shl 16 or (index and 0xFFFF)
    expect(packTurn({ index: 5, angleDeg: 90.7 })).toBe((270 << 16) | 5);
  });
});

describe('payload validation', () => {
  it('rejects malformed payloads', () => {
    expect(() => validateWatchPayload({ c: [1, 2], d: [] })).toThrow();
    expect(() => validateWatchPayload({ c: [1, 2, NaN], d: [] })).toThrow();
    expect(() => validateWatchPayload({ c: [1, 2, 3], d: [packTurn({ index: 1, angleDeg: 0 })] })).toThrow();
    expect(validateWatchPayload({ c: [1, 2, 3], d: [packTurn({ index: 0, angleDeg: 10 })] }).c).toHaveLength(3);
  });
});

describe('turn detection', () => {
  it('finds the two right-angle corners', () => {
    const pts = zigzag();
    const turns = detectTurnIndices(pts);
    expect(turns).toHaveLength(2);
    expect(Math.abs(turns[0] - 29)).toBeLessThanOrEqual(1);
    expect(Math.abs(turns[1] - 59)).toBeLessThanOrEqual(1);
  });

  it('gives left/right signs', () => {
    const r = processPoints('z', zigzag(), [], DEFAULT_OPTIONS);
    // east then north is a left turn (negative), north then east is a right turn (positive).
    // Like the companion app, the first point over the 45 degree threshold is taken, which is
    // just before the corner, so the measured angle is ~70 rather than 90.
    expect(r.turns).toHaveLength(2);
    expect(r.turns[0].angleDeg).toBeLessThan(-45);
    expect(r.turns[1].angleDeg).toBeGreaterThan(45);
  });
});

describe('processing', () => {
  it('keeps corners and drops collinear points', () => {
    const r = processPoints('z', zigzag(), [], DEFAULT_OPTIONS);
    // start, two corners, end - everything else is on a straight line
    expect(r.points.length).toBeLessThanOrEqual(6);
    for (const t of r.turns) expect(t.index).toBeGreaterThan(0);
    expect(r.payload.c.length).toBe(r.points.length * 3);
    expect(r.distanceM).toBeCloseTo(890, -1); // 89 gaps of 10 m
  });

  it('respects the point budget and keeps every turn coordinate', () => {
    const r = processGpx(sampleGpx, 'sample', { ...DEFAULT_OPTIONS, pointLimit: 50 });
    expect(r.original.length).toBeGreaterThan(50);
    expect(r.points.length).toBeLessThanOrEqual(50);
    expect(r.points[0]).toEqual(r.original[0]);
    expect(r.points.at(-1)).toEqual(r.original.at(-1));
    const payload = validateWatchPayload(r.payload);
    for (const packed of payload.d) {
      const t = unpackTurn(packed);
      expect(t.index).toBeLessThan(r.points.length);
    }
  });

  it('reverses the route', () => {
    const fwd = processGpx(sampleGpx, 'sample', DEFAULT_OPTIONS);
    const rev = processGpx(sampleGpx, 'sample', { ...DEFAULT_OPTIONS, reversed: true });
    expect(rev.points[0]).toEqual(fwd.points.at(-1));
    expect(rev.distanceM).toBeCloseTo(fwd.distanceM, 3);
  });

  it('limits turns to the sharpest ones', () => {
    const r = processGpx(sampleGpx, 'sample', { ...DEFAULT_OPTIONS, turnLimit: 2 });
    expect(r.turns.length).toBeLessThanOrEqual(2);
  });
});

describe('gpx parsing', () => {
  it('reads the sample track and its name', () => {
    const g = parseGpx(sampleGpx, 'fallback');
    expect(g.points.length).toBeGreaterThan(10);
    expect(g.name).not.toBe('');
  });

  it('handles routes, waypoint-only files and missing elevation', () => {
    const rte = parseGpx(
      `<?xml version="1.0"?><gpx xmlns="http://www.topografix.com/GPX/1/1"><rte><name>R</name>
       <rtept lat="50.0" lon="14.0"/><rtept lat="50.001" lon="14.0"><ele>210.5</ele></rtept></rte></gpx>`,
      'f',
    );
    expect(rte.name).toBe('R');
    expect(rte.points.map((p) => p.alt)).toEqual([0, Math.fround(210.5)]);

    const wpts = processGpx(
      `<gpx><wpt lat="50.0" lon="14.0"/><wpt lat="50.01" lon="14.0"/><wpt lat="50.01" lon="14.01"/><wpt lat="50.02" lon="14.01"/></gpx>`,
      'file-name',
      DEFAULT_OPTIONS,
    );
    expect(wpts.name).toBe('file-name');
    expect(wpts.points).toHaveLength(4);
    expect(wpts.turns.length).toBeGreaterThan(0);
  });

  it('merges off-track waypoints into the nearest segment', () => {
    const track = zigzag();
    const off = { lat: track[10].lat + 0.00005, lon: track[10].lon + 0.00001, alt: 0 };
    const merged = mergeWaypoints(track, [off]);
    expect(merged.points).toHaveLength(track.length + 1);
    expect(merged.indices).toHaveLength(1);
    expect(distanceM(merged.points[merged.indices[0]], track[10])).toBeLessThan(10);
  });
});

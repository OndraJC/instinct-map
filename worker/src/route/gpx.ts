// GPX parsing, ported from breadcrumb-mobile GpxFileLoader.kt.
import { XMLParser } from 'fast-xml-parser';
import { distanceM, type Point } from './geo';

export interface ParsedGpx {
  name: string;
  points: Point[];
  /** GPX <wpt> elements (empty when the waypoints themselves are the route) */
  waypoints: Point[];
  /** true when the GPX had no track/route and the waypoints form the route */
  waypointsOnly: boolean;
}

type XmlNode = Record<string, unknown>;

const parser = new XMLParser({
  ignoreAttributes: false,
  attributeNamePrefix: '',
  removeNSPrefix: true,
  parseTagValue: false,
  isArray: (name) => ['trk', 'trkseg', 'trkpt', 'rte', 'rtept', 'wpt'].includes(name),
});

function text(value: unknown): string {
  if (typeof value === 'string') return value.trim();
  if (value && typeof value === 'object' && '#text' in value) return String((value as XmlNode)['#text']).trim();
  return '';
}

function toPoint(node: XmlNode): Point | null {
  const lat = parseFloat(String(node.lat));
  const lon = parseFloat(String(node.lon));
  if (!Number.isFinite(lat) || !Number.isFinite(lon)) return null;
  const ele = parseFloat(text(node.ele));
  return { lat: Math.fround(lat), lon: Math.fround(lon), alt: Number.isFinite(ele) ? Math.fround(ele) : 0 };
}

function toPoints(nodes: unknown): Point[] {
  return ((nodes as XmlNode[] | undefined) ?? []).map(toPoint).filter((p): p is Point => p !== null);
}

function samePoint(a: Point, b: Point): boolean {
  return a.lat === b.lat && a.lon === b.lon && a.alt === b.alt;
}

export function parseGpx(xml: string, fallbackName: string): ParsedGpx {
  const doc = parser.parse(xml) as XmlNode;
  const gpx = doc.gpx as XmlNode | undefined;
  if (!gpx) throw new Error('not a GPX file (no <gpx> element)');

  const tracks = (gpx.trk as XmlNode[] | undefined) ?? [];
  const routes = (gpx.rte as XmlNode[] | undefined) ?? [];
  const waypoints = toPoints(gpx.wpt);

  // tracks first, then routes, then the waypoints themselves form the route
  let points: Point[] = [];
  let name = '';
  if (tracks.length > 0) {
    const segments = (tracks[0].trkseg as XmlNode[] | undefined) ?? [];
    points = segments.flatMap((seg) => toPoints(seg.trkpt));
    name = text(tracks[0].name);
  } else if (routes.length > 0) {
    points = toPoints(routes[0].rtept);
    name = text(routes[0].name);
  } else {
    points = waypoints;
  }
  if (!name) name = text((gpx.metadata as XmlNode | undefined)?.name) || fallbackName;
  if (points.length < 2) throw new Error('GPX contains no track, route or waypoints');

  const waypointsOnly = tracks.length === 0 && routes.length === 0;
  return { name, points, waypoints: waypointsOnly ? [] : waypoints, waypointsOnly };
}

/**
 * Insert waypoints that are not on the track into the closest segment (as plotaroute.com style
 * GPX files use waypoints as turn instructions). Returns the new points and the waypoint indices.
 */
export function mergeWaypoints(track: Point[], waypoints: Point[]): { points: Point[]; indices: number[] } {
  const points = [...track];
  for (const wpt of waypoints) {
    if (points.some((p) => samePoint(p, wpt))) continue;
    let best = points.length;
    let minDistance = Infinity;
    for (let i = 0; i < points.length - 1; i++) {
      const d = distanceM(wpt, points[i]) + distanceM(wpt, points[i + 1]);
      if (d < minDistance) {
        minDistance = d;
        best = i + 1;
      }
    }
    points.splice(best, 0, wpt);
  }
  const indices: number[] = [];
  points.forEach((p, i) => {
    if (waypoints.some((w) => samePoint(w, p))) indices.push(i);
  });
  return { points, indices };
}

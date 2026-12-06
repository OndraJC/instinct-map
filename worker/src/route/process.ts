// GPX -> route ready for the watch. Runs in the browser (keeps the Worker within its CPU budget)
// and in tests.
import { totalAscentM, totalDistanceM, type Point } from './geo';
import { mergeWaypoints, parseGpx } from './gpx';
import { selectIndices } from './simplify';
import { computeTurns, type Turn } from './turns';
import { toWatchPayload, type WatchPayload } from './watchFormat';

export interface ProcessOptions {
  /** max coordinates stored (companion app default 400; the Instinct route is thinned further, ../instinct/route.ts) */
  pointLimit: number;
  /** max turn points (companion app default 100); turns are kept as points of the simplified route */
  turnLimit: number;
  /** drop points that deviate less than this from the simplified line */
  minToleranceM: number;
  /** use GPX <wpt> elements as turn points instead of detecting turns from the geometry */
  waypointsAsTurns: boolean;
  /** reverse the direction of travel */
  reversed: boolean;
}

export const DEFAULT_OPTIONS: ProcessOptions = {
  pointLimit: 400,
  turnLimit: 100,
  minToleranceM: 2,
  waypointsAsTurns: false,
  reversed: false,
};

export interface ProcessedRoute {
  name: string;
  /** full-resolution track, for the preview */
  original: Point[];
  /** simplified track sent to the watch */
  points: Point[];
  /** turns, indices into points */
  turns: Turn[];
  distanceM: number;
  ascentM: number;
  payload: WatchPayload;
}

function dropConsecutiveDuplicates(points: Point[]): Point[] {
  return points.filter(
    (p, i) => i === 0 || p.lat !== points[i - 1].lat || p.lon !== points[i - 1].lon,
  );
}

export function processPoints(
  name: string,
  input: Point[],
  waypoints: Point[],
  options: ProcessOptions,
): ProcessedRoute {
  let track = dropConsecutiveDuplicates(input);
  let directionIndices: number[] = [];
  if (options.waypointsAsTurns && waypoints.length > 0) {
    const merged = mergeWaypoints(track, waypoints);
    track = merged.points;
    directionIndices = merged.indices;
  }
  if (options.reversed) {
    directionIndices = directionIndices.map((i) => track.length - 1 - i).reverse();
    track = [...track].reverse();
  }

  let turns = computeTurns(track, directionIndices);
  if (turns.length > options.turnLimit) {
    // keep the sharpest turns rather than every nth one
    turns = [...turns]
      .sort((a, b) => Math.abs(b.angleDeg) - Math.abs(a.angleDeg))
      .slice(0, options.turnLimit)
      .sort((a, b) => a.index - b.index);
  }

  const keep = selectIndices(
    track,
    turns.map((t) => t.index),
    options.pointLimit,
    options.minToleranceM,
  );
  const newIndex = new Map(keep.map((oldIndex, i) => [oldIndex, i]));
  const points = keep.map((i) => track[i]);
  const remappedTurns = turns.map((t) => ({ index: newIndex.get(t.index) ?? 0, angleDeg: t.angleDeg }));

  return {
    name,
    original: track,
    points,
    turns: remappedTurns,
    distanceM: totalDistanceM(track),
    ascentM: totalAscentM(track),
    payload: toWatchPayload(points, remappedTurns),
  };
}

export function processGpx(xml: string, fallbackName: string, options: ProcessOptions): ProcessedRoute {
  const gpx = parseGpx(xml, fallbackName);
  const waypointsAsTurns = options.waypointsAsTurns || gpx.waypointsOnly;
  // a waypoint-only route: every point is a turn
  if (gpx.waypointsOnly) {
    return processPoints(gpx.name, gpx.points, gpx.points, { ...options, waypointsAsTurns });
  }
  return processPoints(gpx.name, gpx.points, gpx.waypoints, options);
}

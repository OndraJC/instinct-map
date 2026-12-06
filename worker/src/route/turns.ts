// Turn detection, ported from processDirectionInfo / calculateDominantBearing in
// breadcrumb-mobile protocol/todevice/Route.kt.
import { bearingDeg, distanceM, type Point } from './geo';

export interface Turn {
  /** index into the route coordinates */
  index: number;
  /** turn angle, -180 (left) .. 180 (right) */
  angleDeg: number;
}

// distance to look behind/ahead of a turn point when building the in/out segments
const BEARING_LOOKAROUND_M = 100;
// final part of a segment analysed for a stable bearing
const BEARING_ANALYSIS_M = 30;
// directions this close to the start/end of the route are ignored
const IGNORE_EDGE_M = 30;
// minimum heading change to count as a turn when generating directions from geometry
const ANGLE_CHANGE_THRESHOLD_DEG = 45;

function dominantBearing(segment: Point[], analysisDistance: number, fromEnd: boolean): number | null {
  if (segment.length < 2) return null;

  if (fromEnd) {
    const endPoint = segment[segment.length - 1];
    let accumulated = 0;
    let start: Point | null = null;
    let analysisIndex = -1;
    for (let i = segment.length - 2; i >= 0; i--) {
      accumulated += distanceM(segment[i], segment[i + 1]);
      if (accumulated >= analysisDistance) {
        start = segment[i];
        analysisIndex = i;
        break;
      }
    }
    // with sparse coordinates prefer a point further back than the immediate neighbour
    if (analysisIndex === segment.length - 2 && segment.length > 2) {
      start = segment[segment.length - 3];
    }
    const effectiveStart = start ?? segment[0];
    return samePoint(effectiveStart, endPoint) ? null : bearingDeg(effectiveStart, endPoint);
  }

  const startPoint = segment[0];
  let accumulated = 0;
  let end: Point | null = null;
  let analysisIndex = -1;
  for (let i = 0; i < segment.length - 1; i++) {
    accumulated += distanceM(segment[i], segment[i + 1]);
    if (accumulated >= analysisDistance) {
      end = segment[i + 1];
      analysisIndex = i + 1;
      break;
    }
  }
  if (analysisIndex === 1 && segment.length > 2) {
    end = segment[2];
  }
  const effectiveEnd = end ?? segment[segment.length - 1];
  return samePoint(startPoint, effectiveEnd) ? null : bearingDeg(startPoint, effectiveEnd);
}

/** Signed turn angle at coordinates[turnIndex], or null if bearings cannot be determined. */
function turnAngleAt(coordinates: Point[], turnIndex: number): number | null {
  const current = coordinates[turnIndex];

  const incoming: Point[] = [coordinates[turnIndex - 1]];
  for (let j = turnIndex - 2; j >= 0; j--) {
    if (distanceM(coordinates[j], current) > BEARING_LOOKAROUND_M) break;
    incoming.unshift(coordinates[j]);
  }
  incoming.push(current);

  const outgoing: Point[] = [current, coordinates[turnIndex + 1]];
  for (let j = turnIndex + 2; j < coordinates.length; j++) {
    if (distanceM(coordinates[j], current) > BEARING_LOOKAROUND_M) break;
    outgoing.push(coordinates[j]);
  }

  const bearingIn = dominantBearing(incoming, BEARING_ANALYSIS_M, true);
  const bearingOut = dominantBearing(outgoing, BEARING_ANALYSIS_M, false);
  if (bearingIn === null || bearingOut === null) return null;

  let angle = bearingOut - bearingIn;
  if (angle <= -180) angle += 360;
  if (angle > 180) angle -= 360;
  return angle;
}

/** Generate turn indices from the track geometry (heading change > 45 degrees). */
export function detectTurnIndices(coordinates: Point[]): number[] {
  const result: number[] = [];
  let i = 1;
  while (i < coordinates.length - 1) {
    const angle = turnAngleAt(coordinates, i);
    if (angle !== null && Math.abs(angle) > ANGLE_CHANGE_THRESHOLD_DEG) {
      result.push(i);
      // skip past this turn so it is not detected several times
      const turnPoint = coordinates[i];
      let next = i + 1;
      while (next < coordinates.length - 1 && distanceM(turnPoint, coordinates[next]) <= BEARING_ANALYSIS_M) {
        next++;
      }
      i = next;
      continue;
    }
    i++;
  }
  return result;
}

/**
 * Turn points for the given direction indices (or generated from geometry when none are given),
 * dropping those within 30 m of the start/end of the route.
 */
export function computeTurns(coordinates: Point[], directionIndices: number[]): Turn[] {
  if (coordinates.length < 2) return [];
  const indices = directionIndices.length > 0 ? directionIndices : detectTurnIndices(coordinates);

  const first = coordinates[0];
  const last = coordinates[coordinates.length - 1];
  return indices
    .filter((index) => {
      if (index >= coordinates.length) return false;
      const p = coordinates[index];
      return distanceM(first, p) > IGNORE_EDGE_M && distanceM(last, p) > IGNORE_EDGE_M;
    })
    .map((index) => {
      if (index <= 0 || index >= coordinates.length - 1) return { index, angleDeg: 0 };
      return { index, angleDeg: turnAngleAt(coordinates, index) ?? 0 };
    });
}

function samePoint(a: Point, b: Point): boolean {
  return a.lat === b.lat && a.lon === b.lon && a.alt === b.alt;
}

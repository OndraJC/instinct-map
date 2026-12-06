import Toybox.Activity;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;

// Positions (1 per second) kept for the course and movement estimates.
const HEADING_HISTORY = 12;

// Direction of the position arrow, the same filter as the map rotation of the author's earlier datafield
// (written by the author): while moving the arrow follows the direction of travel computed from GPS
// positions, so arm swing does not matter; when standing still it follows the compass. Hysteresis between
// moving/stopped keeps it from flapping at crossings or from GPS drift, and the turn is smoothed.
//
// Angles are radians, 0 = north, clockwise positive (same as Activity.Info.currentHeading).
// Positions are metres-like units with y pointing north; `scale` converts them to real metres.
class HeadingFilter {
    // clearly moving: a normal walk is ~1.3-1.5 m/s
    const MOVE_SPEED_MPS = 1.0f;
    const MOVE_SECONDS = 2;
    // ...or slow but steady progress (steep uphill hiking): this far in the last 10 s at >= 0.5 m/s,
    // and still progressing now (the 10 s window alone would restart right after a stop)
    const SLOW_MOVE_DISPLACEMENT_M = 6f;
    const SLOW_MOVE_SHORT_DISPLACEMENT_M = 1.8f; // in STOP_SHORT_WINDOW_S, ~0.6 m/s
    const SLOW_MOVE_SPEED_MPS = 0.5f;
    // stopped: slower than this for STOP_SECONDS, or hardly any progress in the last few seconds
    const STOP_SPEED_MPS = 0.5f;
    const STOP_SECONDS = 2;
    const STOP_SHORT_WINDOW_S = 3;
    const STOP_SHORT_DISPLACEMENT_M = 1.2f;
    const STOP_DISPLACEMENT_M = 3f; // in the last 10 s
    // the course is the bearing from a point at least this far back (filters GPS jitter and arm swing)
    const COURSE_BASELINE_M = 8f;
    const COURSE_MIN_BASELINE_M = 5f;
    // positions older than this are ignored (GPS gap)
    const MAX_POSITION_AGE_S = 15;
    // smoothing per update (1/s): share of the remaining difference applied, and ignored jitter
    const MOVING_ALPHA = 0.5f;
    const MOVING_DEADBAND_RAD = 0.052f; // 3 degrees
    const COMPASS_ALPHA = 0.3f;
    // right after stopping, swing to the compass faster
    const COMPASS_SWING_ALPHA = 0.6f;
    const COMPASS_SWING_S = 4;
    const COMPASS_DEADBAND_RAD = 0.087f; // 5 degrees
    // fastest the arrow turns (moving <-> stopped switches, sharp turns)
    const MAX_RATE_RAD_S = 1.05f; // 60 degrees per second

    var _xs as Array = new [HEADING_HISTORY];
    var _ys as Array = new [HEADING_HISTORY];
    var _ts as Array = new [HEADING_HISTORY];
    var _count as Number = 0;
    var _newest as Number = -1;

    var moving as Boolean = false;
    var _fastSeconds as Number = 0;
    var _slowSeconds as Number = 0;
    var _stoppedAt as Number = 0;
    var heading = null; // Float or null
    var _lastUpdate as Number = 0;

    function addPosition(x as Float, y as Float, now as Number) as Void {
        if (_newest >= 0 && _ts[_newest] == now) {
            _xs[_newest] = x;
            _ys[_newest] = y;
            return;
        }
        _newest = (_newest + 1) % HEADING_HISTORY;
        _xs[_newest] = x;
        _ys[_newest] = y;
        _ts[_newest] = now;
        if (_count < HEADING_HISTORY) {
            _count++;
        }
    }

    // index of the i-th newest position (0 = newest)
    private function at(i as Number) as Number {
        return (_newest - i + HEADING_HISTORY) % HEADING_HISTORY;
    }

    private function distanceM(a as Number, b as Number, scale as Float) as Float {
        var dx = _xs[a] - _xs[b];
        var dy = _ys[a] - _ys[b];
        return Math.sqrt(dx * dx + dy * dy).toFloat() * scale;
    }

    // distance covered over roughly the last `seconds`, -1 when not enough history
    private function displacement(seconds as Number, now as Number, scale as Float) as Float {
        if (_count == 0 || now - _ts[_newest] > MAX_POSITION_AGE_S) {
            return -1f;
        }
        for (var i = 1; i < _count; ++i) {
            var idx = at(i);
            if (_ts[_newest] - _ts[idx] >= seconds) {
                return distanceM(_newest, idx, scale);
            }
        }
        return -1f;
    }

    // direction of travel, null when there is not enough recent movement
    function course(now as Number, scale as Float) {
        if (_count < 2 || now - _ts[_newest] > MAX_POSITION_AGE_S) {
            return null;
        }
        var fallback = -1;
        for (var i = 1; i < _count; ++i) {
            var idx = at(i);
            if (now - _ts[idx] > MAX_POSITION_AGE_S) {
                break;
            }
            var d = distanceM(_newest, idx, scale);
            if (d >= COURSE_BASELINE_M) {
                fallback = idx;
                break;
            }
            if (d >= COURSE_MIN_BASELINE_M) {
                fallback = idx;
            }
        }
        if (fallback < 0) {
            return null;
        }
        // atan2(dx, dy): 0 = north, clockwise positive
        return Math.atan2(_xs[_newest] - _xs[fallback], _ys[_newest] - _ys[fallback]).toFloat();
    }

    function updateMoving(speed as Float, now as Number, scale as Float) as Void {
        var displacement10s = displacement(10, now, scale);
        var displacementShort = displacement(STOP_SHORT_WINDOW_S, now, scale);
        if (!moving) {
            _fastSeconds = speed >= MOVE_SPEED_MPS ? _fastSeconds + 1 : 0;
            if (_fastSeconds >= MOVE_SECONDS ||
                (displacement10s >= SLOW_MOVE_DISPLACEMENT_M &&
                    displacementShort >= SLOW_MOVE_SHORT_DISPLACEMENT_M &&
                    speed >= SLOW_MOVE_SPEED_MPS)) {
                moving = true;
                _slowSeconds = 0;
            }
        } else {
            _slowSeconds = speed < STOP_SPEED_MPS ? _slowSeconds + 1 : 0;
            if (_slowSeconds >= STOP_SECONDS ||
                (displacementShort >= 0f && displacementShort < STOP_SHORT_DISPLACEMENT_M) ||
                (displacement10s >= 0f && displacement10s < STOP_DISPLACEMENT_M)) {
                moving = false;
                _fastSeconds = 0;
                _stoppedAt = now;
            }
        }
    }

    // Once a second: returns the smoothed heading, or null while there is nothing to go on yet.
    // compass: radians or null, speed: m/s or null, scale: real metres per position unit.
    function update(compass, speed, now as Number, scale as Float) {
        updateMoving(speed == null ? 0f : speed.toFloat(), now, scale);

        var target = compass;
        var alpha = now - _stoppedAt < COMPASS_SWING_S ? COMPASS_SWING_ALPHA : COMPASS_ALPHA;
        var deadband = COMPASS_DEADBAND_RAD;
        if (moving) {
            // until there is enough track for a course, hold the heading rather than follow the wrist
            target = course(now, scale);
            if (target == null && heading != null) {
                target = heading;
            }
            alpha = MOVING_ALPHA;
            deadband = MOVING_DEADBAND_RAD;
        }

        var dt = _lastUpdate == 0 ? 1 : now - _lastUpdate;
        _lastUpdate = now;
        if (target == null) {
            return heading;
        }
        target = target.toFloat();
        if (heading == null) {
            heading = target;
            return heading;
        }

        var diff = wrapAngle(target - heading);
        if (diff.abs() < deadband) {
            return heading;
        }
        var step = diff * alpha;
        var maxStep = MAX_RATE_RAD_S * (dt < 1 ? 1 : dt);
        if (step > maxStep) {
            step = maxStep;
        } else if (step < -maxStep) {
            step = -maxStep;
        }
        heading = wrapAngle(heading + step);
        return heading;
    }
}

// The compass: true-north heading from the activity info, else the sensor's; null when there is none.
function compassHeading() {
    var info = Activity.getActivityInfo();
    if (info != null && info.currentHeading != null) {
        return info.currentHeading;
    }
    var s = Sensor.getInfo();
    return s != null && s has :heading ? s.heading : null;
}

// wrap to -PI..PI
function wrapAngle(a as Float) as Float {
    while (a > Math.PI) {
        a -= 2 * Math.PI;
    }
    while (a < -Math.PI) {
        a += 2 * Math.PI;
    }
    return a.toFloat();
}

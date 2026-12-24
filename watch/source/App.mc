import Toybox.Application;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Position;
import Toybox.Sensor;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.Weather;
import Toybox.WatchUi;

// App modes, chosen when the app starts (the number is kept in Storage: new modes go at the end)
enum {
    ACT_RUN,
    ACT_WALK,
    ACT_MAP, // the map only: no recording, no data page
    ACT_BIKE, // as Run, with speed instead of pace
}

class InstinctMapApp extends Application.AppBase {
    var act as Number = ACT_RUN;
    var showRoute as Boolean = false; // Map mode: route (off by default) and position arrow can be hidden
    var showArrow as Boolean = true;
    var recorder;
    var route;
    var tiles;
    var track;
    var fix; // Fix or null
    // Rotating map (menu "Rotate map", off = classic north up, position in the middle): near a shown route the
    // map is turned by rotation `rot` of `rotN` from the server's plan for the segment the position is on
    // (route up; the plan has each turn already split into steps of its own, Rotation.kt) and the
    // position drawn lower (ROUTE_UP_Y). Without a route or off it: north up, the position in the middle.
    var rotate as Boolean = true;
    var rot as Number = 0;
    var rotN as Number = 1;
    var turned as Boolean = false; // the map is turned (the position drawn lower)
    var rotDownUntil = null; // System.getTimer() until which rotated tiles are not asked for (server down)
    var _turnAt = null; // System.getTimer() since when the map should be turned by another rotation (turnHeld)
    var _seg as Number = -1; // the route segment last matched to the position
    var guess = null; // before the first fix: [x, y] world px of a likely position (guessPosition), or null
    var heading; // HeadingFilter: the position arrow's direction
    var _ox = null; // origin of the positions given to the heading filter (keeps them small enough for a Float)
    var _oy = 0;
    var demo = null; // debug builds: DemoWalker
    var view;
    var delegate;
    var _timer;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state) {
        apInit();
        recorder = new Recorder();
        route = new RouteStore();
        tiles = new TileCache();
        track = new Track();
        heading = new HeadingFilter();
        guess = guessPosition();
        Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, method(:onPosition));
        Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE]);
        _timer = new Timer.Timer();
        _timer.start(method(:onTick), 1000, true);
    }

    function onStop(state) {
        // the app is closed with an activity open (BACK cannot do that, the system can): keep it
        if (recorder != null && recorder.hasSession()) {
            recorder.save();
        }
        if (tiles != null) {
            tiles.pf.save();
        }
        Position.enableLocationEvents(Position.LOCATION_DISABLE, method(:onPosition));
        if (_timer != null) {
            _timer.stop();
        }
    }

    function getInitialView() {
        var last = Application.Storage.getValue("act");
        // the focus is the item's place: Bike (3) and Map (2) are listed in the other order (n ^ n >> 1 swaps them)
        var m = new WatchUi.Menu2({:title => "Mode", :focus => last instanceof Number ? last ^ (last >> 1) : ACT_RUN});
        addMenuItem(m, "Run", null, ACT_RUN);
        addMenuItem(m, "Walk", null, ACT_WALK);
        addMenuItem(m, "Bike", null, ACT_BIKE);
        addMenuItem(m, "Map", null, ACT_MAP);
        startAutoPlay();
        return [m, new MenuDelegate()];
    }

    // from the mode menu at start
    function begin(mode as Number) as Void {
        act = mode;
        Application.Storage.setValue("act", act);
        var r = Application.Storage.getValue("showRoute");
        showRoute = r instanceof Boolean && r;
        r = Application.Storage.getValue("showArrow");
        showArrow = !(r instanceof Boolean) || r;
        r = Application.Storage.getValue("rotate");
        rotate = !(r instanceof Boolean) || r;
        view = new MapView();
        if (act == ACT_MAP) {
            view.mode = MODE_VIEW; // Map mode starts with the bare map
        }
        delegate = new MainDelegate(view);
        WatchUi.switchToView(view, delegate, WatchUi.SLIDE_IMMEDIATE);
    }

    function actName() as String {
        return act == ACT_RUN ? "Run" : (act == ACT_WALK ? "Walk" : (act == ACT_BIKE ? "Bike" : "Map"));
    }

    function toggleRoute() as Void {
        showRoute = !showRoute;
        Application.Storage.setValue("showRoute", showRoute);
    }

    function toggleRotate() as Void {
        rotate = !rotate;
        Application.Storage.setValue("rotate", rotate);
        rotDownUntil = null;
        updateRotation();
    }

    // a rotated tile failed because the server that turns them is down (TileCache): north up for a while
    function rotationDown() as Void {
        if (rotDownUntil == null && view != null) {
            view.toast("North up for now");
        }
        rotDownUntil = System.getTimer() + ROT_RETRY_MS;
        updateRotation();
    }

    // once a second: which way the map is turned. A panned map keeps its turn.
    function updateRotation() as Void {
        if (rotDownUntil != null && System.getTimer() - rotDownUntil >= 0) {
            rotDownUntil = null; // try the rotated tiles again
        }
        if (!rotate || rotDownUntil != null || view == null || route.size() < 2 || (act == ACT_MAP && !showRoute)) {
            turned = false;
            rot = 0;
            _seg = -1;
            return;
        }
        if (!view.follow) {
            return;
        }
        var p = fix != null ? [fix.x, fix.y] : view.centre();
        var seg = nearestSegment(p[0], p[1]);
        var r = seg >= 0 ? route.rotationAt(seg) : 0;
        if (seg >= 0 && turned && rotN == route.rotN && r != rot && turnHeld(p, r)) {
            return; // the map as it is, not a white one, until the turned one is here
        }
        _turnAt = null;
        turned = seg >= 0;
        if (r != rot) {
            tiles.dropOthers(r);
        }
        rot = r;
        rotN = route.rotN;
        // the screen after the next turn drawn in advance
        var k = turned ? route.nextTurn(seg) : -1;
        if (k >= 0 && (tiles._next == null || !tiles.nextReady(view.zoom, r))) { // not while the last one is shown
            var i = route.rotPlan[k];
            var dx = (route.xs[i] - p[0]).toFloat();
            var dy = (route.ys[i] - p[1]).toFloat();
            var near = TURN_NEAR_M / Geo.metresPerPx(p[1]);
            if (dx * dx + dy * dy < near * near) {
                tiles.prepare(view.zoom, route.xs[i], route.ys[i], route.rotPlan[k + 1], rotN, i);
            }
        }
    }

    // the turn of the map to rotation r at world px p has to wait for tiles (at most TURN_HOLD_MS)
    function turnHeld(p as Array, r as Number) as Boolean {
        var now = System.getTimer();
        if (_turnAt == null) {
            _turnAt = now;
        }
        if (now - _turnAt >= TURN_HOLD_MS) {
            return false;
        }
        if (tiles.nextReady(view.zoom, r)) {
            return false; // drawn in advance
        }
        var b = screenBox(p[0], p[1], r, rotN, view.zoom);
        var keys = [];
        for (var ty = b[2]; ty <= b[4]; ty++) {
            for (var tx = b[1]; tx <= b[3]; tx++) {
                keys.add(tiles.key(view.zoom, tx, ty, r));
            }
        }
        return !tiles.turnTo(keys);
    }

    // how far along segment i (0..1) x, y projects
    function segT(i as Number, x as Number, y as Number) as Float {
        var xs = route.xs;
        var ys = route.ys;
        var ax = (x - xs[i]).toFloat();
        var ay = (y - ys[i]).toFloat();
        var dx = (xs[i + 1] - xs[i]).toFloat();
        var dy = (ys[i + 1] - ys[i]).toFloat();
        var l = dx * dx + dy * dy;
        var t = l > 0 ? (ax * dx + ay * dy) / l : 0.0;
        return t < 0 ? 0.0 : (t > 1 ? 1.0 : t);
    }

    // The segment the position is on, -1 when further than ROUTE_UP_MAX_M from the route. An out-and-back
    // route passes the same place twice: segments just after the last match come first, so the way the
    // position has been moving along the route decides.
    function nearestSegment(x as Number, y as Number) as Number {
        var pxPerM = 1.0 / Geo.metresPerPx(y);
        if (_seg >= 0) {
            var b = searchSegments(x, y, _seg - 2, _seg + 30, ROUTE_TIE_M * pxPerM, 0);
            if (b[1] < ROUTE_UP_NEAR_M * pxPerM) {
                _seg = b[0];
                return _seg;
            }
        }
        // the whole route (the match lost): also there the way of travel decides between legs walked both ways
        var b = searchSegments(x, y, 0, route.size() - 2, ROUTE_TIE_M * pxPerM, (ROUTE_UP_MAX_M * pxPerM).toNumber());
        _seg = b[1] <= ROUTE_UP_MAX_M * pxPerM ? b[0] : -1;
        return _seg;
    }

    // [index, distance in world px] of the segment nearest to x, y among segments i0..i1. Of those within tie px
    // of the nearest (a stretch walked there and back), the nearest one that goes the way the position is moving
    // (HeadingFilter's course), else the nearest. far > 0: segments with both ends more than far px beyond one side
    // are skipped unmeasured (the whole route of hundreds of points is searched once a second while off it).
    function searchSegments(x as Number, y as Number, i0 as Number, i1 as Number, tie as Float, far as Number) as Array {
        var xs = route.xs;
        var ys = route.ys;
        i0 = i0 < 0 ? 0 : i0;
        i1 = i1 > xs.size() - 2 ? xs.size() - 2 : i1;
        var best = -1;
        var bestD = 0.0;
        var cand = []; // i, d of the segments within tie of the nearest so far (the second pass looks only at them:
        // two passes over a whole route of 300 points tripped the watchdog)
        for (var i = i0; i <= i1; i++) {
            if (far > 0 && farOff(i, x, y, far)) {
                continue;
            }
            var d = segDist(i, x, y);
            if (best < 0 || d < bestD) {
                best = i;
                bestD = d;
            }
            if (tie > 0 && d <= bestD + tie) {
                cand.add(i);
                cand.add(d);
            }
        }
        if (tie > 0 && best >= 0 && fix != null && fix.heading != null && heading.moving) {
            var hx = Math.sin(fix.heading);
            var hy = -Math.cos(fix.heading);
            var way = -1; // the nearest of them going the way of travel
            var wayD = 0.0;
            for (var j = 0; j < cand.size(); j += 2) {
                var i = cand[j];
                var d = cand[j + 1];
                // ...and not behind the last match before one that is: the heading lags a turn back by a second or two
                var better = way < 0 || ((i >= _seg) == (way >= _seg) ? d < wayD : i >= _seg);
                if (d <= bestD + tie && better &&
                        (xs[i + 1] - xs[i]) * hx + (ys[i + 1] - ys[i]) * hy > 0) {
                    way = i;
                    wayD = d;
                }
            }
            if (way >= 0) {
                return [way, wayD];
            }
        }
        return [best, bestD];
    }

    // both ends of segment i more than far px beyond one side of x, y: cheap, no distance measured
    function farOff(i as Number, x as Number, y as Number, far as Number) as Boolean {
        var xs = route.xs;
        var ys = route.ys;
        var ax = xs[i] - x;
        var bx = xs[i + 1] - x;
        var ay = ys[i] - y;
        var by = ys[i + 1] - y;
        return (ax > far && bx > far) || (ax < -far && bx < -far) || (ay > far && by > far) || (ay < -far && by < -far);
    }

    // distance of x, y from route segment i, world px
    function segDist(i as Number, x as Number, y as Number) as Float {
        var t = segT(i, x, y);
        var xs = route.xs;
        var ys = route.ys;
        var ex = (xs[i] - x).toFloat() + t * (xs[i + 1] - xs[i]).toFloat();
        var ey = (ys[i] - y).toFloat() + t * (ys[i + 1] - ys[i]).toFloat();
        return Math.sqrt(ex * ex + ey * ey).toFloat();
    }

    function toggleArrow() as Void {
        showArrow = !showArrow;
        Application.Storage.setValue("showArrow", showArrow);
    }

    // Where the map starts before the first GPS fix: the watch's last known position when under an hour old,
    // else the phone's (Garmin Connect fetches the weather for the phone's location and reports where), null
    // when neither is there.
    function guessPosition() {
        var info = Position.getInfo();
        var loc = null;
        if (info != null && info.position != null && info.when != null &&
                Time.now().value() - info.when.value() < 3600) {
            loc = info.position;
        }
        if (loc == null || !plausible(loc)) {
            var w = Weather.getCurrentConditions();
            loc = w != null ? w.observationLocationPosition : null;
        }
        if (loc == null || !plausible(loc)) {
            return null;
        }
        var ll = loc.toDegrees();
        return Geo.project(ll[0].toDouble(), ll[1].toDouble());
    }

    // devices report "no position" as 0,0 or 180,180
    function plausible(loc as Position.Location) as Boolean {
        var ll = loc.toDegrees();
        return ll[0].abs() <= 85 && ll[1].abs() < 180 && (ll[0].abs() > 0.01 || ll[1].abs() > 0.01);
    }

    function onPosition(info as Position.Info) as Void {
        if (demo != null || info.position == null || info.accuracy < Position.QUALITY_POOR) {
            return;
        }
        var ll = info.position.toDegrees();
        var p = Geo.project(ll[0].toDouble(), ll[1].toDouble());
        setFix(p[0], p[1], info.speed, info.accuracy);
    }

    // world px, speed m/s; also used by the demo walker
    function setFix(x as Number, y as Number, speed, accuracy) as Void {
        if (fix == null) {
            fix = new Fix();
        }
        fix.x = x;
        fix.y = y;
        fix.time = System.getTimer();
        fix.accuracy = accuracy;
        fix.speed = speed;
        if (recorder.isRecording()) {
            track.add(fix.x, fix.y);
        }
    }

    // once a second: direction of travel while moving, the compass when standing (HeadingFilter)
    function updateHeading() as Void {
        if (fix == null) {
            return;
        }
        var now = Time.now().value();
        if (!fix.lost()) {
            if (_ox == null) {
                _ox = fix.x;
                _oy = fix.y;
            }
            // world y grows southwards, the filter wants north up
            heading.addPosition((fix.x - _ox).toFloat(), (_oy - fix.y).toFloat(), now);
        }
        fix.heading = heading.update(compassHeading(), fix.lost() ? 0.0 : fix.speed, now,
            Geo.metresPerPx(fix.y).toFloat());
    }

    function onTick() as Void {
        route.tick();
        updateHeading();
        updateRotation();
        if (view != null) {
            tiles.pf.tick(_seg, view.zoom, rotN);
        }
        if (fix == null && Time.now().value() % 10 == 0) {
            guess = guessPosition();
        }
        if (view == null) {
            return; // still in the mode menu
        }
        if (demo != null) {
            demo.step();
        }
        WatchUi.requestUpdate();
    }
}

class Fix {
    var x as Number = 0; // world px
    var y as Number = 0;
    var heading = null; // the arrow: radians from north, clockwise (HeadingFilter); null until known
    var speed = null; // m/s
    var accuracy = 0;
    var time as Number = 0; // System.getTimer() of the last update

    // no update for a while: GPS lost (the last position stays on the map)
    function lost() as Boolean {
        return System.getTimer() - time > 5000;
    }
}

// The breadcrumb of the current activity: a point every TRACK_STEP_M metres, halved when full.
class Track {
    var xs as Array = [];
    var ys as Array = [];

    function add(x as Number, y as Number) as Void {
        var n = xs.size();
        if (n > 0) {
            var dx = x - xs[n - 1];
            var dy = y - ys[n - 1];
            var step = TRACK_STEP_M / Geo.metresPerPx(y);
            if (dx * dx + dy * dy < step * step) {
                return;
            }
        }
        if (n >= TRACK_MAX) {
            var nx = [];
            var ny = [];
            for (var i = 0; i < n; i += 2) {
                nx.add(xs[i]);
                ny.add(ys[i]);
            }
            xs = nx;
            ys = ny;
        }
        xs.add(x);
        ys.add(y);
    }

    function clear() as Void {
        xs = [];
        ys = [];
    }
}

function app() as InstinctMapApp {
    return Application.getApp() as InstinctMapApp;
}

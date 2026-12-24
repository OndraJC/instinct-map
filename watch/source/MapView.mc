import Toybox.Activity;
import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.StringUtil;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

enum {
    MODE_OFF,
    MODE_ZOOM,
    MODE_PAN_X,
    MODE_PAN_Y,
    MODE_VIEW, // the map only, no controls
}

// the heart above the heart rate on the data page: x, y, width of each run of pixels (from the screenshot)
const HEART = "igkFkQkFiQoOiQsOiQwOiQ0Oig4Mig8MixAKjBEIjRIGjhMEjxQC"; // base64 (bytes()): an array literal costs ~13 bytes of code an element

// Big values in FONT_NUMBER_MEDIUM, wider ones get FONT_NUMBER_MILD. Left of the disc (data page distance,
// summary time) the text ends at LEFT_RIGHT (the display's edge around the sub-window is at x 100) and starts
// after the top-left corner (x 12); the timer at the bottom fits TIMER_MAX_W between the corners.
const LEFT_RIGHT = 99;
const LEFT_MAX_W = 87;
const TIMER_MAX_W = 96;

// The edge of the main display (semi-octagon, around the sub-window's bezel ring), traced from a simulator
// screenshot: the border drawn while the timer is stopped follows it.
const BORDER = "hrApsBahDpkAhgApDhYWDikAbwBmEGQYZCVmLWo3c0CBSIlKlkqeSLA+sIaimZmi"; // base64, as HEART

// Page 0: the map (north up, centred on the position or the pan point). Page 1 (Run, Walk only): a few
// data fields. The round sub-window is drawn over the map: the pan mode while panning, else timer or clock.
class MapView extends WatchUi.View {
    var zoom as Number;
    var follow as Boolean = true;
    var cx as Number = 0; // pan centre, world px
    var cy as Number = 0;
    var mode as Number = MODE_OFF;
    var page as Number = 0;
    var _msg = null;
    var _msgUntil as Number = 0;
    var _sub = null; // the round sub-window, Graphics.BoundingBox
    var _scaleUntil as Number = 0; // the scale bar shows for a while after the zoom changes
    // the current frame (set by drawMap): world px -> screen is rotation by the route-up angle about the
    // centre (_wx, _wy), scaled by _k, then offset by _ox, _oy (screen px, sub-pixel part included)
    var _ang = 0.0; // radians: the route heading that points up
    var _cos = 1.0;
    var _sin = 0.0;
    var _k = 1.0;
    var _ox = 0.0;
    var _oy = 0.0;
    var _wx as Number = 0;
    var _wy as Number = 0;
    var _ay as Number = CENTER; // screen y of the centre point: ROUTE_UP_Y while following in route up
    var _heart as ByteArray; // HEART and BORDER decoded
    var _border as ByteArray;

    function initialize() {
        View.initialize();
        _heart = bytes(HEART);
        _border = bytes(BORDER);
        var z = Application.Storage.getValue("zoom");
        zoom = (z instanceof Number && z >= ZOOM_MIN && z <= ZOOM_MAX) ? z : ZOOM_DEFAULT;
    }

    function onLayout(dc) {
        if (WatchUi has :getSubscreen) {
            _sub = WatchUi.getSubscreen();
        }
    }

    // ---------------------------------------------------------------- state changes (from the delegates)

    function toast(s as String) as Void {
        _msg = s;
        _msgUntil = System.getTimer() + 2000;
        WatchUi.requestUpdate();
    }

    // world point in the middle of the map
    function centre() as Array<Number> {
        if (!follow) {
            return [cx, cy];
        }
        var a = app();
        if (a.fix != null) {
            return [a.fix.x, a.fix.y];
        }
        if (a.guess != null) {
            return a.guess;
        }
        if (a.route.size() > 0) {
            return [a.route.xs[0], a.route.ys[0]];
        }
        return [144971029, 90936887]; // Prague, Old Town Square
    }

    // the world point in the middle of the screen (the position is lower down in route up)
    function screenCentre() as Array<Number> {
        var c = centre();
        if (_ay != CENTER) {
            var d = ((_ay - CENTER) << (WORLD_Z - zoom)).toFloat();
            c = [c[0] + (d * _sin).toNumber(), c[1] - (d * _cos).toNumber()];
        }
        return c;
    }

    function enterPan() as Void {
        var c = screenCentre();
        cx = c[0];
        cy = c[1];
        follow = false;
        mode = MODE_ZOOM;
        page = 0;
        WatchUi.requestUpdate();
    }

    // back to following the position; Map mode has no "off": it returns to the bare map
    function exitPan() as Void {
        mode = app().act == ACT_MAP ? MODE_VIEW : MODE_OFF;
        follow = true;
        WatchUi.requestUpdate();
    }

    function nextMode() as Void {
        if (follow) {
            var c = screenCentre();
            cx = c[0];
            cy = c[1];
            follow = false;
        }
        mode = mode >= lastMode() ? MODE_ZOOM : mode + 1;
        WatchUi.requestUpdate();
    }

    // the end of the START cycle: Map has "map only" (MODE_VIEW) in it, Run/Walk stop at pan up/down
    function lastMode() as Number {
        return app().act == ACT_MAP ? MODE_VIEW : MODE_PAN_Y;
    }

    // dir -1 = UP button, +1 = DOWN button
    function panAction(dir as Number) as Void {
        if (mode == MODE_VIEW) {
            return;
        }
        if (mode == MODE_ZOOM) {
            setZoom(zoom - dir);
        } else {
            // along the screen's axes, which are turned in route up
            var d = (dir * (PAN_STEP << (WORLD_Z - zoom))).toFloat();
            if (mode == MODE_PAN_X) {
                cx += (d * _cos).toNumber();
                cy += (d * _sin).toNumber();
            } else {
                cx -= (d * _sin).toNumber();
                cy += (d * _cos).toNumber();
            }
        }
        WatchUi.requestUpdate();
    }

    function setZoom(z as Number) as Void {
        z = z < ZOOM_MIN ? ZOOM_MIN : (z > ZOOM_MAX ? ZOOM_MAX : z);
        if (z != zoom) {
            zoom = z;
            Application.Storage.setValue("zoom", zoom);
        }
        _scaleUntil = System.getTimer() + SCALE_MS; // also when already at the limit: shows which zoom it is
        WatchUi.requestUpdate();
    }

    function flipPage(dir as Number) as Void {
        page = (page + 1) % 2;
        WatchUi.requestUpdate();
    }

    // ---------------------------------------------------------------- drawing

    function onUpdate(dc) {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_WHITE);
        dc.clear();
        var missing = 0;
        if (page == 0) {
            missing = drawMap(dc);
            debugMissing(missing);
        } else {
            drawData(dc);
        }
        var a = app();
        if (a.act != ACT_MAP && !a.recorder.isRecording()) {
            drawBorder(dc); // the timer is not running (stopped or paused), as on Garmin's own activities
        }
        if (page == 0) {
            drawStatus(dc, a, missing, 3);
            drawSub(dc);
        }
        if (_msg != null) {
            if (System.getTimer() - _msgUntil > 0) {
                _msg = null;
            } else {
                box(dc, CENTER, 120, _msg, Graphics.FONT_SMALL);
            }
        }
    }

    // returns how many tiles on screen are still missing
    function drawMap(dc) as Number {
        var a = app();
        var c = centre();
        var s = WORLD_Z - zoom;
        // Route up: the map is turned by _ang and its tiles come from that rotation's own grid (the frame,
        // Rotation.kt), so they are still drawn axis-aligned. North up is rotation 0.
        _ang = a.rot == 0 ? 0.0 : 2 * Math.PI * a.rot / a.rotN;
        _cos = Math.cos(_ang).toFloat();
        _sin = Math.sin(_ang).toFloat();
        _k = 1.0 / (1 << s);
        _wx = c[0];
        _wy = c[1];
        // the centre in the frame at this zoom; Double: frame coordinates reach 2^28.5 and may be negative
        var k = 1.0d / (1 << s);
        var fu = (c[0].toDouble() * _cos + c[1].toDouble() * _sin) * k;
        var fv = (c[1].toDouble() * _cos - c[0].toDouble() * _sin) * k;
        _ay = follow && a.turned ? ROUTE_UP_Y : CENTER;
        var left = Math.floor(fu).toNumber() - CENTER;
        var top = Math.floor(fv).toNumber() - _ay;
        _ox = (fu - Math.floor(fu)).toFloat() + CENTER;
        _oy = (fv - Math.floor(fv)).toFloat() + _ay;
        var missing = drawTiles(dc, a.tiles, left, top, a.rot, a.rotN);
        drawTrack(dc, a.track);
        if (a.act != ACT_MAP || a.showRoute) {
            drawRoute(dc, a.route);
        }
        if (a.fix != null && (a.act != ACT_MAP || a.showArrow)) {
            drawFix(dc, scrX(a.fix.x, a.fix.y), scrY(a.fix.x, a.fix.y), (a.fix.heading != null ? a.fix.heading : 0.0) - _ang);
        }
        if (a.rot != 0) {
            drawNorth(dc);
        }
        if (mode != MODE_OFF && mode != MODE_VIEW) {
            drawPanUi(dc);
        }
        if (System.getTimer() - _scaleUntil < 0) {
            drawScale(dc, c[1], s, 160);
        }
        return missing;
    }

    // world px -> screen px in the current frame (drawMap)
    function scrX(x as Number, y as Number) as Number {
        return (((x - _wx) * _cos + (y - _wy) * _sin) * _k + _ox).toNumber();
    }

    function scrY(x as Number, y as Number) as Number {
        return (((y - _wy) * _cos - (x - _wx) * _sin) * _k + _oy).toNumber();
    }

    // draws loaded tiles, asks for the rest; returns how many on screen are missing. r of rn: the rotation
    // (its tile grid reaches negative numbers: floor division)
    function drawTiles(dc, cache, left as Number, top as Number, r as Number, rn as Number) as Number {
        cache.newFrame();
        var under = cache.drawNext(dc, zoom, r, left, top);
        var tx0 = tileFloor(left);
        var ty0 = tileFloor(top);
        var tx1 = tileFloor(left + SCREEN - 1);
        var ty1 = tileFloor(top + SCREEN - 1);
        var want = [];
        var dist = [];
        for (var ty = ty0 - 1; ty <= ty1 + 1; ty++) {
            for (var tx = tx0 - 1; tx <= tx1 + 1; tx++) {
                var onScreen = tx >= tx0 && tx <= tx1 && ty >= ty0 && ty <= ty1;
                var b = onScreen ? cache.get(zoom, tx, ty, r) : null;
                if (b != null) {
                    dc.drawBitmap(tx * TILE - left, ty * TILE - top, b);
                    continue;
                }
                // distance of the tile centre from the position (or pan point); tiles off screen come last
                var dx = tx * TILE + TILE / 2 - left - CENTER;
                var dy = ty * TILE + TILE / 2 - top - _ay;
                want.add([zoom, tx, ty, r, rn]);
                dist.add(dx * dx + dy * dy + (onScreen ? 0 : 1000000));
            }
        }
        // selection sort (at most 16 tiles), nearest first
        var missing = 0;
        var n = want.size();
        for (var i = 0; i < n; i++) {
            var best = i;
            for (var j = i + 1; j < n; j++) {
                if (dist[j] < dist[best]) {
                    best = j;
                }
            }
            var t = want[i];
            want[i] = want[best];
            want[best] = t;
            var d = dist[i];
            dist[i] = dist[best];
            dist[best] = d;
            if (dist[i] < 1000000) {
                missing++;
            }
        }
        // the ring around the screen is prefetched only as far as it fits next to the tiles on screen; none on the
        // route-up map while following: Prefetch brings the tiles ahead along the route (through Storage), and
        // those behind and to the sides would only cost Bluetooth time and memory
        var room = TILE_CACHE - (tx1 - tx0 + 1) * (ty1 - ty0 + 1);
        if (follow && app().turned && pfTiles > 0) {
            room = 0;
        }
        cache.screenMissing = missing;
        cache.want(want.slice(0, missing + (room > 0 ? room : 0)));
        if (missing == 0 && cache.nextReady(zoom, r)) {
            cache.dropNext(); // the turn is done, its tiles are all here
        }
        return under ? 0 : missing;
    }

    function drawTrack(dc, track) as Void {
        var xs = track.xs;
        var ys = track.ys;
        var b = nearBox();
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < xs.size(); i++) {
            var wx = xs[i];
            var wy = ys[i];
            if (wx < b[0] || wx > b[1] || wy < b[2] || wy > b[3]) {
                continue; // far off screen: no transform
            }
            var x = scrX(wx, wy);
            var y = scrY(wx, wy);
            if (x >= -2 && x < SCREEN + 2 && y >= -2 && y < SCREEN + 2) {
                dc.fillRectangle(x - 1, y - 1, 2, 2);
            }
        }
    }

    // [x0, x1, y0, y1] world px: a square around the centre holding the whole screen at any turn (the position
    // drawn lower: the far corner 151 px away). Points outside it are not transformed (the watchdog counts every
    // instruction of a screen update: a long route and a long breadcrumb are hundreds of points each).
    function nearBox() as Array {
        var r = 170 << (WORLD_Z - zoom);
        return [_wx - r, _wx + r, _wy - r, _wy + r];
    }

    // the route: screen px only of the points of segments that may cross the screen (null elsewhere)
    function drawRoute(dc, route) as Void {
        var n = route.size();
        if (n < 2) {
            return;
        }
        var sx = new [n];
        var sy = new [n];
        var xs = route.xs;
        var ys = route.ys;
        var b = nearBox();
        var prev = 0;
        for (var i = 0; i < n; i++) {
            var x = xs[i];
            var y = ys[i];
            // which sides of the box the point is beyond; a segment with both ends beyond one side is skipped
            var code = (x < b[0] ? 1 : (x > b[1] ? 2 : 0)) | (y < b[2] ? 4 : (y > b[3] ? 8 : 0));
            if (i > 0 && (code & prev) == 0) {
                if (sx[i - 1] == null) {
                    sx[i - 1] = scrX(xs[i - 1], ys[i - 1]);
                    sy[i - 1] = scrY(xs[i - 1], ys[i - 1]);
                }
                sx[i] = scrX(x, y);
                sy[i] = scrY(x, y);
            }
            prev = code;
        }
        line(dc, sx, sy, Graphics.COLOR_WHITE, 9);
        line(dc, sx, sy, Graphics.COLOR_BLACK, 5);
        // chevrons about every 16 px, spread evenly over each segment (anchored to its points: they do not crawl
        // while panning, and segments far away need not be measured)
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        for (var i = 0; i < n - 1; i++) {
            if (sx[i] == null || sx[i + 1] == null || !visible(sx[i], sy[i], sx[i + 1], sy[i + 1])) {
                continue;
            }
            var dx = (sx[i + 1] - sx[i]).toFloat();
            var dy = (sy[i + 1] - sy[i]).toFloat();
            var len = Math.sqrt(dx * dx + dy * dy);
            var count = (len / 16).toNumber();
            if (count == 0 && len >= 8) {
                count = 1;
            }
            if (count == 0) {
                continue;
            }
            var ux = dx / len;
            var uy = dy / len;
            for (var j = 0; j < count; j++) {
                var t = (j + 0.5) * len / count;
                var px = sx[i] + ux * t;
                var py = sy[i] + uy * t;
                var tipx = px + ux * 2;
                var tipy = py + uy * 2;
                dc.drawLine(px - ux * 2 - uy * 2, py - uy * 2 + ux * 2, tipx, tipy);
                dc.drawLine(tipx, tipy, px - ux * 2 + uy * 2, py - uy * 2 - ux * 2);
            }
        }
    }

    function visible(x0 as Number, y0 as Number, x1 as Number, y1 as Number) as Boolean {
        return !((x0 < -8 && x1 < -8) || (x0 > SCREEN + 8 && x1 > SCREEN + 8) ||
            (y0 < -8 && y1 < -8) || (y0 > SCREEN + 8 && y1 > SCREEN + 8));
    }

    function line(dc, sx as Array, sy as Array, color, width as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(width);
        var r = width / 2;
        var n = sx.size();
        for (var i = 0; i < n - 1; i++) {
            if (sx[i] != null && sx[i + 1] != null && visible(sx[i], sy[i], sx[i + 1], sy[i + 1])) {
                dc.drawLine(sx[i], sy[i], sx[i + 1], sy[i + 1]);
                dc.fillCircle(sx[i + 1], sy[i + 1], r); // round joins
            }
        }
        dc.setPenWidth(1);
    }

    // position: a hollow arrow, black outline in a white halo, the map shows through the inside. It points
    // the direction of travel while moving and the compass when standing (HeadingFilter); north until known.
    function drawFix(dc, x as Number, y as Number, heading) as Void {
        var p = arrow(x, y, heading, 1.7);
        outline(dc, p, Graphics.COLOR_WHITE, 6);
        outline(dc, p, Graphics.COLOR_BLACK, 2);
    }

    // route up: a small north arrow at the bottom right (filled, unlike the position)
    function drawNorth(dc) as Void {
        var p = arrow(150, 138, -_ang, 0.9);
        outline(dc, p, Graphics.COLOR_WHITE, 5);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(p);
    }

    // arrowhead with a notch at the back: tip, right wing, notch, left wing
    function arrow(x as Number, y as Number, h, k as Float) as Array {
        var pts = [[0.0, 10.0], [2.45, 8.0], [Math.PI, 3.0], [-2.45, 8.0]];
        var p = [];
        for (var i = 0; i < pts.size(); i++) {
            var a = h + pts[i][0];
            var r = pts[i][1] * k;
            p.add([(x + Math.sin(a) * r + 0.5).toNumber(), (y - Math.cos(a) * r + 0.5).toNumber()]);
        }
        return p;
    }

    // closed polygon outline with round corners
    function outline(dc, p as Array, color, width as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(width);
        var n = p.size();
        for (var i = 0; i < n; i++) {
            var q = p[(i + 1) % n];
            dc.drawLine(p[i][0], p[i][1], q[0], q[1]);
            if (width > 2) {
                dc.fillCircle(p[i][0], p[i][1], width / 2);
            }
        }
        dc.setPenWidth(1);
    }

    function drawPanUi(dc) as Void {
        // crosshair
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(CENTER - 9, CENTER - 2, 19, 5);
        dc.fillRectangle(CENTER - 2, CENTER - 9, 5, 19);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(CENTER - 8, CENTER - 1, 17, 3);
        dc.fillRectangle(CENTER - 1, CENTER - 8, 3, 17);
        // what UP (9 o'clock) and DOWN (8 o'clock) do
        var up = mode == MODE_ZOOM ? "+" : (mode == MODE_PAN_X ? "<" : "^");
        var down = mode == MODE_ZOOM ? "-" : (mode == MODE_PAN_X ? ">" : "v");
        key(dc, 14, CENTER, up);
        key(dc, 22, 128, down);
    }

    function key(dc, x as Number, y as Number, s as String) as Void {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x - 10, y - 10, 21, 21, 4);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, Graphics.FONT_SMALL, s, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawScale(dc, y as Number, s as Number, at as Number) as Void {
        var mpp = Geo.metresPerPx(y) * (1 << s);
        // the longest of 10, 20, 50, 100 ... 10000 m that fits in 50 px
        var m = 10;
        var c = 10;
        for (var i = 0; i < 10; i++) {
            if (c / mpp <= 50) {
                m = c;
            }
            c = i % 3 == 1 ? c * 5 / 2 : c * 2;
        }
        var w = (m / mpp).toNumber();
        var label = m >= 1000 ? (m / 1000) + " km" : m + " m";
        var font = Graphics.FONT_XTINY;
        var tw = dc.getTextWidthInPixels(label, font);
        var bw = (tw > w ? tw : w) + 8;
        var th = Graphics.getFontHeight(font);
        var x0 = CENTER - w / 2;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(CENTER - bw / 2, at - th - 1, bw, th + 6, 3);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CENTER, at - th, font, label, Graphics.TEXT_JUSTIFY_CENTER);
        dc.fillRectangle(x0, at + 1, w + 1, 2);
        dc.fillRectangle(x0, at - 1, 2, 4);
        dc.fillRectangle(x0 + w - 1, at - 1, 2, 4);
    }

    // a thick line along the edge of the display; half of the stroke falls outside and is not seen
    function drawBorder(dc) as Void {
        stroke(dc, Graphics.COLOR_WHITE, 14);
        stroke(dc, Graphics.COLOR_BLACK, 8);
    }

    function stroke(dc, color, width as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(width);
        var b = _border;
        var n = b.size(); // x, y pairs
        for (var i = 0; i < n; i += 2) {
            var j = (i + 2) % n;
            dc.drawLine(b[i], b[i + 1], b[j], b[j + 1]);
            dc.fillCircle(b[i], b[i + 1], width / 2);
        }
        dc.setPenWidth(1);
    }

    // top left of the map (the map page has no fields; the data page is one press away): GPS, map loading,
    // route check
    function drawStatus(dc, a, missing as Number, max as Number) as Void {
        var parts = [];
        if (a.fix == null || a.fix.lost()) {
            parts.add("no GPS");
        }
        if (netState != 0) {
            // what to do, not a code: a box while the map has holes, one line over a complete one
            var phone = netState == -104;
            if (missing > 0) {
                box2(dc, 114, phone ? "No phone" : "Map server off",
                    phone ? "check Bluetooth" : (netState == 423 ? "start it in app" : "open phone app"));
            } else {
                parts.add(phone ? "no phone" : "server off");
            }
        } else if (missing > 0) {
            parts.add(a.tiles.loading() > 0 ? "map.." : "no map");
        }
        if (netState == 0 && a.route.status.length() > 0) {
            parts.add(a.route.status);
        }
        var y = 4;
        for (var i = 0; i < parts.size() && i < max; i++) {
            // a long line moves left rather than under the sub-window (Run: the heart rate disc from x 104)
            var x = TOP_X;
            var w = dc.getTextWidthInPixels(parts[i], Graphics.FONT_XTINY);
            if (x + w / 2 > LEFT_RIGHT) {
                x = LEFT_RIGHT - w / 2;
            }
            outlined(dc, x, y, Graphics.FONT_XTINY, parts[i]);
            y += 15;
        }
    }

    // text in black with a white outline, readable on the map
    function outlined(dc, x as Number, y as Number, font, s as String) as Void {
        var j = Graphics.TEXT_JUSTIFY_CENTER;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        for (var dx = -1; dx <= 1; dx++) {
            for (var dy = -1; dy <= 1; dy++) {
                dc.drawText(x + dx, y + dy, font, s, j);
            }
        }
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, s, j);
    }

    // two centred lines in one box, its top at y
    function box2(dc, y as Number, a as String, b as String) as Void {
        var f = Graphics.FONT_XTINY;
        var h = Graphics.getFontHeight(f);
        var w = dc.getTextWidthInPixels(a, f);
        var wb = dc.getTextWidthInPixels(b, f);
        w = (wb > w ? wb : w) + 12;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(CENTER - w / 2, y, w, 2 * h + 4, 4);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CENTER, y + 2, f, a, Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(CENTER, y + 2 + h, f, b, Graphics.TEXT_JUSTIFY_CENTER);
    }

    function box(dc, x as Number, y as Number, s as String, font) as Void {
        var w = dc.getTextWidthInPixels(s, font) + 12;
        var h = Graphics.getFontHeight(font) + 4;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x - w / 2, y - h / 2, w, h, 4);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, s, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // sub-window, drawn over the map: the pan mode while panning, else Run the heart rate, Walk/Map nothing
    function drawSub(dc) as Void {
        if (_sub == null) {
            return;
        }
        var x = _sub.x + _sub.width / 2;
        var y = _sub.y + _sub.height / 2;
        if (mode == MODE_VIEW && page == 0) {
            return; // the map only: nothing over it
        }
        if (mode != MODE_OFF && page == 0) {
            modeIcon(dc, x, y - 5, true);
            modeIcon(dc, x, y - 5, false);
            // where in the cycle: one dot per mode, the current one filled
            var n = lastMode();
            for (var i = 0; i < n; i++) {
                var dx = x - (n - 1) * 4 + i * 8;
                dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(dx, y + 16, 4);
                dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
                if (i == mode - 1) {
                    dc.fillCircle(dx, y + 16, 3);
                } else {
                    dc.drawCircle(dx, y + 16, 2);
                }
            }
            return;
        }
        if (app().act == ACT_RUN || app().act == ACT_BIKE) {
            drawHrMap(dc);
        }
    }

    function heartRate() {
        var info = Activity.getActivityInfo();
        if (info != null && info.currentHeartRate != null) {
            return info.currentHeartRate;
        }
        var s = Sensor.getInfo();
        return s != null ? s.heartRate : null;
    }

    // the current pan mode as a pictogram; halo = the white outline pass under the black one
    function modeIcon(dc, x as Number, y as Number, halo as Boolean) as Void {
        dc.setColor(halo ? Graphics.COLOR_WHITE : Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        var w = halo ? 6 : 2;
        var t = halo ? 3 : 0; // arrowheads grow by this
        dc.setPenWidth(w);
        if (mode == MODE_ZOOM) {
            // magnifier with a plus
            dc.drawCircle(x - 3, y - 3, 8);
            dc.drawLine(x + 3, y + 3, x + 11, y + 11);
            dc.drawLine(x - 7, y - 3, x + 1, y - 3);
            dc.drawLine(x - 3, y - 7, x - 3, y + 1);
        } else if (mode == MODE_VIEW) {
            // eye: just looking
            dc.drawEllipse(x, y, 14, 7);
            dc.fillCircle(x, y, halo ? 6 : 3);
        } else {
            // a double arrow along the axis (ax, ay): pan left/right or up/down
            var ax = mode == MODE_PAN_X ? 1 : 0;
            var ay = 1 - ax;
            dc.drawLine(x - 10 * ax, y - 10 * ay, x + 10 * ax, y + 10 * ay);
            var hw = 6 + t; // half the arrowhead's width
            for (var s = -1; s <= 1; s += 2) {
                var tip = s * (17 + t);
                var base = s * (9 - t / 2);
                dc.fillPolygon([[x + tip * ax, y + tip * ay], [x + base * ax - hw * ay, y + base * ay - hw * ax],
                    [x + base * ax + hw * ay, y + base * ay + hw * ax]]);
            }
        }
        dc.setPenWidth(1);
    }

    // ---------------------------------------------------------------- data page

    // Traced from a screenshot of the Instinct 2's own Walk activity (4 December 2026): the
    // heart rate in a black disc in the sub-window, three fields between two lines. Walk: distance, time of day,
    // timer. Run: distance, pace, timer. Bike: distance, speed (km/h), timer. Fonts and positions measured against
    // the screenshot; its page bar on the
    // left is left out (the app has only two pages), so the lines run to the left edge.
    function drawData(dc) as Void {
        var a = app();
        var info = Activity.getActivityInfo();
        var dist = info != null && info.elapsedDistance != null ? info.elapsedDistance : 0.0;
        var timer = info != null && info.timerTime != null ? info.timerTime / 1000 : 0;
        var mid;
        var midLabel;
        if (a.act == ACT_RUN) {
            var speed = info != null && info.currentSpeed != null ? info.currentSpeed : 0.0;
            midLabel = "PACE";
            mid = speed > 0.3 ? fmtTime((1000.0 / speed).toNumber()) : "--:--";
        } else if (a.act == ACT_BIKE) {
            var speed = info != null && info.currentSpeed != null ? info.currentSpeed : 0.0;
            midLabel = "SPEED";
            mid = (speed * 3.6).format("%.1f");
        } else {
            midLabel = "TIME OF DAY";
            mid = timeOfDay();
        }
        var v = [(dist / 1000.0).format("%.2f"), mid, fmtTime(timer)];
        dataOverride(v); // autoplay: the screenshot's values

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(0, 55, 113, 1);
        dc.fillRectangle(0, 121, SCREEN, 1);
        var c = Graphics.TEXT_JUSTIFY_CENTER;
        dc.drawText(64, 0, Graphics.FONT_XTINY, "DISTANCE", c);
        drawLeftValue(dc, v[0], 0);
        dc.drawText(59, 55, Graphics.FONT_XTINY, midLabel, c);
        dc.drawText(88, 71, Graphics.FONT_NUMBER_THAI_HOT, v[1], c);
        dc.drawText(88, 121, Graphics.FONT_XTINY, "TIMER", c);
        var f = dc.getTextWidthInPixels(v[2], Graphics.FONT_NUMBER_MEDIUM) > TIMER_MAX_W ?
            Graphics.FONT_NUMBER_MILD : Graphics.FONT_NUMBER_MEDIUM;
        dc.drawText(87, f == Graphics.FONT_NUMBER_MEDIUM ? 137 : 141, f, v[2], c);
        drawHrDisc(dc);
    }

    // the heart rate as text (autoplay: the screenshot's value)
    function hrText() as String {
        var hr = heartRate();
        return hrOverride(hr != null ? hr.toString() : "--");
    }

    // Run's map page: the heart and the heart rate where the data page has them, the same size, but in black
    // with a white outline straight over the map (no disc).
    function drawHrMap(dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        heart(dc, 2);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        heart(dc, 0);
        outlined(dc, 144, 20, Graphics.FONT_NUMBER_MILD, hrText());
    }

    // the data page's sub-window: the heart rate in white in a black disc with a white rim, a heart above it
    function drawHrDisc(dc) as Void {
        drawDisc(dc);
        heart(dc, 0);
        dc.drawText(144, 20, Graphics.FONT_NUMBER_MILD, hrText(), Graphics.TEXT_JUSTIFY_CENTER);
    }

    // the heart, each run of pixels grown by g on every side (g = 2: its white outline)
    function heart(dc, g as Number) as Void {
        var h = _heart;
        for (var i = 0; i < h.size(); i += 3) {
            dc.fillRectangle(h[i] - g, h[i + 1] - g, h[i + 2] + 2 * g, 1 + 2 * g);
        }
    }

    function timeOfDay() as String {
        var t = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var h = t.hour;
        if (!System.getDeviceSettings().is24Hour) {
            h = h % 12 == 0 ? 12 : h % 12;
        }
        return h + ":" + t.min.format("%02d");
    }
}

// the sub-window's black disc with a white rim (data page, summary); leaves white as the colour to draw in it
function drawDisc(dc) as Void {
    dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
    dc.fillCircle(144, 30, 40);
    dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
    dc.fillCircle(144, 30, 38);
    dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
}

// a big value in the field left of the disc: centred at 68 as on the original data page, moved left as far as
// needed to stay on the display, a size smaller when even that is not enough
function drawLeftValue(dc, s as String, dy as Number) as Void {
    var f = Graphics.FONT_NUMBER_MEDIUM;
    var w = dc.getTextWidthInPixels(s, f);
    if (w > LEFT_MAX_W) {
        f = Graphics.FONT_NUMBER_MILD;
        w = dc.getTextWidthInPixels(s, f);
    }
    var x = 68 + w / 2 > LEFT_RIGHT ? LEFT_RIGHT - w / 2 : 68;
    dc.drawText(x, (f == Graphics.FONT_NUMBER_MEDIUM ? 16 : 20) + dy, f, s, Graphics.TEXT_JUSTIFY_CENTER);
}

// a byte table kept as base64 text (decoded when the view is made: a const cannot call a function at load)
function bytes(s as String) as ByteArray {
    return StringUtil.convertEncodedString(s, {
        :fromRepresentation => StringUtil.REPRESENTATION_STRING_BASE64,
        :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
    }) as ByteArray;
}

import Toybox.Application;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;

// The next tiles along the route kept in Storage, so they draw from Storage (about 0.3 s a tile) instead of
// waiting for Bluetooth (about 1.3 s a tile, two at a time). The route is walked from the position on, a point
// every PF_STEP screen px and at each route point, and the screen at each such point taken on the rotation the
// plan has there (RouteStore.rotPlan): the first pfTiles of those tiles not in memory are the list, nearest
// first. On a straight stretch these are the next rows ahead; before a turn of the route-up map the whole screen
// of the new rotation's grid comes with them. They are downloaded while nothing on screen is missing and kept
// under "p" + their cache key as the tile response (CUT_N strings).
//
// The list is made again each PF_STEP px; a stored tile of this zoom no longer on it is deleted (passed, or in
// memory by now). Tiles of another zoom stay until the room is needed: a look at another zoom and back keeps
// them. The watch works all of this out itself: no list from the server.

var pfTiles as Number = 30; // tiles ahead kept in Storage (autoplay may change it; 0: off)
const PF_MAX = 48; // tiles kept at most, other zooms' included (Storage holds more of the cells format)
const PF_STEP = 64; // screen px between the points of the route whose screens are covered
const PF_SAMPLES = 40; // points looked at at most per list (bounds the work of one callback: the watchdog)
const PF_RETRY_MS = 10000;

class Prefetch {
    var _cache;
    var _stored as Dictionary = {}; // cache key -> its zoom
    var _pending as Dictionary = {}; // cache key -> true while downloading
    var _failed as Dictionary = {}; // cache key -> System.getTimer() when it may be tried again
    var _want as Array = []; // x, y, r of each tile of the route ahead, nearest first (Numbers only: little memory)
    var _wantZ as Number = 0; // ...at this zoom, rotations of _wantRn
    var _wantRn as Number = 1;
    var _wantFor as String = ""; // the segment, zoom and steps _want was made for
    var _planX = 0; // ...and the position
    var _planY = 0;
    var _ver as String = ""; // route version the stored tiles are for
    var _full as Boolean = false; // Storage full: nothing more until a tile is deleted
    var _pumping as Boolean = false;
    var _last = null; // addScreen: the last screen's [r, tx0, ty0, tx1, ty1]

    function initialize(cache) {
        _cache = cache;
        // tiles left from an earlier run are not known: start empty (pfKeys is written before each tile)
        var keys = Application.Storage.getValue("pfKeys");
        if (keys instanceof Array) {
            for (var i = 0; i < keys.size(); i++) {
                Application.Storage.deleteValue("p" + keys[i]);
            }
        }
        Application.Storage.deleteValue("pfKeys");
    }

    function count() as Number {
        return _stored.size();
    }

    function holds(k as String) as Boolean {
        return _stored[k] != null;
    }

    // a wanted tile still to download (TileCache keeps the ring around the screen for after it)
    function busy() as Boolean {
        return nextWanted() >= 0;
    }

    // once a second, with the route segment of the position (-1: off the route)
    function tick(seg as Number, z as Number, rn as Number) as Void {
        var a = app();
        if (!a.route.ver.equals(_ver)) {
            clear();
            _ver = a.route.ver;
        }
        if (pfTiles <= 0 || seg < 0 || !a.turned || seg + 1 >= a.route.size()) {
            return; // north up or off the route: what is stored stays
        }
        var p = a.view.centre();
        var dx = (p[0] - _planX).toFloat();
        var dy = (p[1] - _planY).toFloat();
        var step = (PF_STEP << (WORLD_Z - z)).toFloat();
        var f = seg + "/" + z + "/" + rn + "/" + pfTiles;
        if (!f.equals(_wantFor) || dx * dx + dy * dy > step * step) {
            _wantFor = f;
            _planX = p[0];
            _planY = p[1];
            plan(seg, p, z, rn);
            var wanted = wantSet();
            var keys = _stored.keys();
            for (var i = 0; i < keys.size(); i++) {
                if (_stored[keys[i]] == z && wanted[keys[i]] == null) {
                    if (!_cache.freeFor(STORAGE_MEMORY)) {
                        break; // the rest at the next list
                    }
                    drop(keys[i]); // passed, or in memory by now
                }
            }
        }
        pump();
    }

    // _want: the screens along the route from position p (on segment seg) on
    function plan(seg as Number, p as Array, z as Number, rn as Number) as Void {
        _want = [];
        _wantZ = z;
        _wantRn = rn;
        _last = null;
        _cache._keep = {}; // addScreen: the tiles ahead already in memory
        var seen = {};
        var route = app().route;
        var n = route.size();
        var xs = route.xs;
        var ys = route.ys;
        var step = (PF_STEP << (WORLD_Z - z)).toFloat();
        var t = app().segT(seg, p[0], p[1]);
        var samples = 0;
        // the rotation of each segment, followed along the plan [point index, rotation, ...] (not looked up for
        // each segment: the watchdog counts every instruction of this tick)
        var rp = route.rotPlan;
        var pk = 0;
        var r = 0;
        var lastR = -1;
        var c = 1.0;
        var s = 0.0;
        for (var i = seg; i + 1 < n && samples < PF_SAMPLES && _want.size() < 3 * pfTiles; i++) {
            var ax = xs[i].toFloat();
            var ay = ys[i].toFloat();
            var dx = xs[i + 1] - ax;
            var dy = ys[i + 1] - ay;
            var len = Math.sqrt(dx * dx + dy * dy);
            while (rp != null && pk + 1 < rp.size() && rp[pk] <= i) {
                r = rp[pk + 1];
                pk += 2;
            }
            if (r != lastR) {
                var ang = 2 * Math.PI * r / rn;
                c = Math.cos(ang).toFloat();
                s = Math.sin(ang).toFloat();
                lastR = r;
            }
            // from the position's place on its segment, from the start of the others (a turn's first screen)
            var d = i == seg ? t * len : 0.0;
            while (d <= len && samples < PF_SAMPLES && _want.size() < 3 * pfTiles) {
                var k = len > 0 ? d / len : 0.0;
                addScreen((ax + dx * k).toNumber(), (ay + dy * k).toNumber(), r, c, s, z, seen);
                samples++;
                d += step;
            }
        }
    }

    // the tiles of the screen at world px x, y on rotation r of rn, the position drawn as route up (as
    // MapView.drawMap), those not in memory
    // (c, s: cos and sin of the rotation's angle)
    function addScreen(x as Number, y as Number, r as Number, c as Float, s as Float, z as Number,
            seen as Dictionary) as Void {
        var b = boxAt(x, y, r, c, s, z);
        var l = _last;
        if (l != null && l[0] == b[0] && l[1] == b[1] && l[2] == b[2] && l[3] == b[3] && l[4] == b[4]) {
            return; // the same tiles as the point before
        }
        _last = b;
        var same = l != null && l[0] == r; // the point before was on this rotation: its tiles are done
        var want = _want;
        var cache = _cache;
        for (var ty = b[2]; ty <= b[4]; ty++) {
            for (var tx = b[1]; tx <= b[3]; tx++) {
                if (same && tx >= l[1] && tx <= l[3] && ty >= l[2] && ty <= l[4]) {
                    continue; // no key string built for it (the watchdog counts every instruction)
                }
                var key = cache.key(z, tx, ty, r);
                if (seen[key] == null && want.size() < 3 * pfTiles) {
                    seen[key] = true;
                    if (cache._bmps[key] != null) {
                        cache._keep[key] = true;
                        continue;
                    }
                    want.add(tx);
                    want.add(ty);
                    want.add(r);
                }
            }
        }
    }

    // the cache key of the i-th tile of the list
    function wantKey(i as Number) as String {
        return _cache.key(_wantZ, _want[3 * i], _want[3 * i + 1], _want[3 * i + 2]);
    }

    // the first tile of the list in Storage and not in memory (TileCache draws it ahead), null if none near
    function nextToDraw() {
        for (var i = 0; i < _want.size() / 3 && i < TILE_CACHE; i++) {
            var k = wantKey(i);
            if (_want[3 * i + 2] != app().rot) {
                return null; // after the next turn of the map: TileCache.prepare
            }
            if (_stored[k] != null && _cache._bmps[k] == null) {
                return k;
            }
        }
        return null;
    }

    // the keys of the list, and of the tiles of the way ahead in memory: those may have to leave it again
    function wantSet() as Dictionary {
        var d = {};
        var ks = _cache._keep.keys();
        for (var i = 0; i < ks.size(); i++) {
            d[ks[i]] = true;
        }
        for (var i = 0; i < _want.size() / 3; i++) {
            d[wantKey(i)] = true;
        }
        return d;
    }

    // the place in the list of the first tile neither stored, downloading, in memory nor failed a moment ago; -1
    function nextWanted() as Number {
        if (pfTiles <= 0 || _full) {
            return -1;
        }
        var now = System.getTimer();
        var c = _cache;
        for (var i = 0; i < _want.size() / 3; i++) {
            var k = wantKey(i);
            if (_stored[k] == null && _pending[k] == null && c._bmps[k] == null && c._pending[k] == null) {
                var retry = _failed[k];
                if (retry == null || now - retry >= 0) {
                    return i;
                }
            }
        }
        return -1;
    }

    // downloads while a slot is free and nothing on screen is missing; makes room in memory for the response by
    // dropping tiles not on screen (those ahead come back from Storage)
    function pump() as Void {
        if (_pumping) {
            return; // done() called from inside the request
        }
        _pumping = true;
        var c = _cache;
        while (!quiet() && c._inFlight < TILE_REQUESTS && c.screenMissing == 0) {
            var i = nextWanted();
            if (i < 0 || !c.freeFor(RESPONSE_MEMORY)) {
                break;
            }
            var k = wantKey(i);
            _pending[k] = true;
            c._inFlight++;
            requestTile(self, k, _wantZ, _want[3 * i], _want[3 * i + 1], _want[3 * i + 2], _wantRn, _wantZ);
        }
        _pumping = false;
    }

    // z: the zoom of the tile (TileRequest's extra)
    function done(k as String, code as Number, data, z) as Void {
        _pending.remove(k);
        _cache._inFlight--;
        reached(code);
        var cut = code == 200 ? cutOf(data) : null;
        if (cut != null) {
            data = null;
            // writing to Storage needs app memory of its own, more for a bigger tile (out of memory cannot be
            // caught): room first, else not kept and asked for again later
            var chars = 0;
            for (var c = 0; c < CUT_N; c++) {
                chars += (cut[c] as String).length();
            }
            if (!_cache.freeFor(STORAGE_MEMORY + 2 * chars)) {
                _failed[k] = System.getTimer() + PF_RETRY_MS;
                _cache.pump();
                pump();
                return;
            }
            _failed.remove(k);
            if (_stored.size() >= PF_MAX) {
                dropUnwanted();
            }
            if (_stored.size() < PF_MAX) {
                try {
                    // the keys first, so the next start deletes this tile even after a crash (onStop not called):
                    // a tile left unknown in Storage would fill it for good. Deleted keys stay on the list until the
                    // next write; deleting them again at the start costs nothing.
                    var ks = _stored.keys();
                    ks.add(k);
                    Application.Storage.setValue("pfKeys", ks);
                    ks = null;
                    Application.Storage.setValue("p" + k, cut);
                    _stored[k] = z;
                    debugStored();
                } catch (e instanceof Lang.StorageFullException) {
                    _full = true;
                    pfFull(k);
                }
            }
        } else {
            _failed[k] = System.getTimer() + PF_RETRY_MS;
        }
        _cache.pump();
        pump();
    }

    // makes room: deletes a stored tile not on the list (another zoom's, say)
    function dropUnwanted() as Void {
        var wanted = wantSet();
        var keys = _stored.keys();
        for (var i = 0; i < keys.size(); i++) {
            if (wanted[keys[i]] == null) {
                drop(keys[i]);
                return;
            }
        }
    }

    function drop(k as String) as Void {
        Application.Storage.deleteValue("p" + k);
        _stored.remove(k);
        _full = false;
    }

    function clear() as Void {
        var keys = _stored.keys();
        for (var i = 0; i < keys.size(); i++) {
            Application.Storage.deleteValue("p" + keys[i]);
        }
        _stored = {};
        _want = [];
        _wantFor = "";
        _failed = {};
        _full = false;
    }

    // the keys, so the next start can delete them (onStop)
    function save() as Void {
        Application.Storage.setValue("pfKeys", _stored.keys());
    }
}

// boxAt for rotation r of rn
function screenBox(x as Number, y as Number, r as Number, rn as Number, z as Number) as Array {
    var ang = 2 * Math.PI * r / rn;
    return boxAt(x, y, r, Math.cos(ang).toFloat(), Math.sin(ang).toFloat(), z);
}

// [r, first and last tile across and down, left, top] of the screen at world px x, y on rotation r (c, s: cos and sin
// of its angle), the position drawn as route up (MapView.drawMap)
function boxAt(x as Number, y as Number, r as Number, c as Float, s as Float, z as Number) as Array {
    var k = 1.0d / (1 << (WORLD_Z - z));
    var left = Math.floor((x.toDouble() * c + y.toDouble() * s) * k).toNumber() - CENTER;
    var top = Math.floor((y.toDouble() * c - x.toDouble() * s) * k).toNumber() - ROUTE_UP_Y;
    return [r, tileFloor(left), tileFloor(top), tileFloor(left + SCREEN - 1), tileFloor(top + SCREEN - 1), left, top];
}

function tileFloor(a as Number) as Number {
    return a >= 0 ? a / TILE : -((TILE - 1 - a) / TILE);
}

(:autoplay)
function pfFull(k as String) as Void {
    System.println("AP PF full at " + k + " stored " + app().tiles.pf.count());
}

(:noautoplay)
function pfFull(k as String) as Void {
}

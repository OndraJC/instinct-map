import Toybox.Application;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// 1-bit map tiles. A tile arrives as JSON {"t": [5 strings]} (f=c: cut on the server): map-font rows
// (tools/mapfont.py), string c holding rows c, c + 5, c + 10, ... joined with "\n". A line break moves 5 px down
// with the map font, so string c drawn at y = c - 1 paints its rows in place: 5 drawText() calls fill a 1-bit
// BufferedBitmap, the font doing the decoding (0.2 s a tile on the watch against 0.48 s for 128 rows cut here,
// docs/instinct-tile-measurements.md).
class TileCache {
    var _font;
    var _bmps as Dictionary = {}; // key -> BufferedBitmap
    var _lru as Array = []; // keys, least recently drawn first
    var _pending as Dictionary = {}; // key -> true while downloading
    var _failed as Dictionary = {}; // key -> System.getTimer() when it may be tried again
    var _queue as Array = []; // [z, x, y, r, rn] wanted, most important first
    var _inFlight as Number = 0;
    var _pumping as Boolean = false; // pump() is running (a request may fail at once, calling done() inside it)
    var _frame as Number = 0; // counts screen updates (newFrame)
    var _seen as Dictionary = {}; // key -> the frame it was last drawn in
    var _loadK = null; // the prefetched tile being made from Storage
    var _loadTimer = new Timer.Timer();
    var pf; // Prefetch: the tiles of the next turns of the map in Storage
    var screenMissing as Number = 0; // tiles on screen not loaded (MapView.drawTiles)

    function initialize() {
        _font = WatchUi.loadResource(Rez.Fonts.MapFont);
        pf = new Prefetch(self);
    }

    // r: route-up rotation (0 = north up), x and y on that rotation's own grid
    function key(z as Number, x as Number, y as Number, r as Number) as String {
        return z + "/" + x + "/" + y + "/" + r;
    }

    function count() as Number {
        return _bmps.size();
    }

    function loading() as Number {
        return _inFlight;
    }

    // the bitmap if loaded; marks it recently used
    function get(z as Number, x as Number, y as Number, r as Number) {
        var k = key(z, x, y, r);
        var b = _bmps[k];
        if (b != null) {
            _lru.remove(k);
            _lru.add(k);
            _seen[k] = _frame;
        }
        return b;
    }

    // a new screen update begins: tiles drawn in it (get) are in use until the next one
    function newFrame() as Void {
        _frame++;
    }

    // tiles wanted now, most important first; starts downloads
    function want(list as Array) as Void {
        _queue = list;
        pump();
    }

    function pump() as Void {
        if (_pumping) {
            return; // done() called from inside makeWebRequest: the loop below goes on (no recursion)
        }
        _pumping = true;
        var now = System.getTimer();
        var rank = {}; // key -> its place in the queue
        for (var j = 0; j < _queue.size(); j++) {
            var t = _queue[j];
            rank[key(t[0], t[1], t[2], t[3])] = j;
        }
        var pfBusy = pf.busy();
        var i = 0;
        // a tile in Storage does not wait for a download slot: the loop goes on for it while both are busy
        while (i < _queue.size() && (_inFlight < TILE_REQUESTS || _loadK == null)) {
            var t = _queue[i];
            i++;
            var k = key(t[0], t[1], t[2], t[3]);
            if (_bmps[k] != null || _pending[k] != null) {
                continue;
            }
            var retry = _failed[k];
            if (retry != null && now - retry < 0) {
                continue;
            }
            if (pf.holds(k)) {
                // from Storage, in a timer callback of its own, one at a time (next to drawing the screen)
                if (_loadK == null) {
                    _loadK = k;
                    _loadTimer.start(method(:loadStored), storeDelayMs, false);
                }
                continue;
            }
            if (_inFlight >= TILE_REQUESTS) {
                continue; // no download slot: only a tile from Storage further on
            }
            // the next turns (Prefetch) before the ring around the screen
            if (i - 1 >= screenMissing && pfBusy) {
                break;
            }
            // a response is parsed in app memory before the callback: make room first, but never by dropping a
            // tile on screen or one wanted before this one (that one would be fetched again at once, and so on)
            if (!makeRoomFor(RESPONSE_MEMORY, rank, i - 1, TILE_CACHE)) {
                break;
            }
            _pending[k] = true;
            _inFlight++;
            debugStart(k);
            requestTile(self, k, t[0], t[1], t[2], t[3], t[4], t[3] != 0);
        }
        _pumping = false;
        pf.pump();
    }

    function loadStored() as Void {
        var k = _loadK;
        _loadK = null;
        if (k == null || _bmps[k] != null || !pf.holds(k) || !queued(k)) {
            // made meanwhile, or no longer wanted (the map turned, Prefetch dropped it): the next one at once
            WatchUi.requestUpdate();
            return;
        }
        makeRoom(12000);
        var t0 = System.getTimer();
        var cut = cutOf(Application.Storage.getValue("p" + k));
        var t1 = System.getTimer();
        if (cut != null) {
            _bmps[k] = cutBitmap(cut, _font);
            _lru.add(k);
            _seen[k] = _frame; // in use until the next screen update has drawn it (or not)
            debugStore(k, t1 - t0, System.getTimer() - t1);
        } else {
            pf.drop(k); // gone from Storage: downloaded instead
        }
        WatchUi.requestUpdate(); // the next update asks for the next one
    }

    // k is wanted now (in the queue of the last screen update)
    function queued(k as String) as Boolean {
        for (var j = 0; j < _queue.size(); j++) {
            var t = _queue[j];
            if (key(t[0], t[1], t[2], t[3]).equals(k)) {
                return true;
            }
        }
        return false;
    }

    function done(k as String, code as Number, data, rotated) as Void {
        _inFlight--;
        _pending.remove(k);
        debugDone(k, code);
        reached(code);
        var cut = code == 200 ? cutOf(data) : null;
        if (cut != null) {
            _failed.remove(k);
            data = null;
            makeRoom(0);
            _bmps[k] = cutBitmap(cut, _font);
            _lru.add(k);
            _seen[k] = _frame; // in use until the next screen update has drawn it (or not)
        } else {
            debugFail(k, code);
            if (rotated && code == 503) {
                // the server that turns tiles is down (the Worker answers 503 without it; 504 / 502 for a slow or
                // failed tile, tried again): north up meanwhile, those tiles the Worker still makes itself
                app().rotationDown();
            }
            _failed[k] = System.getTimer() + (code == 404 ? 600000 : 10000);
        }
        pump();
        WatchUi.requestUpdate();
    }

    // drops least recently drawn tiles that are not in use (drawn in the last frame) and not wanted before
    // queue place `before` (rank: key -> place), until `need` bytes are free and fewer than `cap` tiles are
    // held; false if it cannot
    function makeRoomFor(need as Number, rank as Dictionary, before as Number, cap as Number) as Boolean {
        var j = 0;
        while (j < _lru.size() && (_lru.size() >= cap || System.getSystemStats().freeMemory < need)) {
            var k = _lru[j];
            var q = rank[k];
            if (_seen[k] == _frame || (q != null && q < before)) {
                j++;
                continue;
            }
            dropTile(k);
        }
        return _lru.size() < cap && System.getSystemStats().freeMemory >= need;
    }

    // for Prefetch: makeRoomFor without a limit on the number of tiles
    function freeFor(need as Number) as Boolean {
        return makeRoomFor(need, {}, 0, 1000);
    }

    // drops least recently drawn tiles, in use or not, until one more fits and `free` bytes (at least 6000) are free
    function makeRoom(free as Number) as Void {
        var need = free > 6000 ? free : 6000;
        while (_lru.size() > 0 && (_lru.size() >= TILE_CACHE || System.getSystemStats().freeMemory < need)) {
            dropTile(_lru[0]);
        }
    }

    function dropTile(k as String) as Void {
        _lru.remove(k);
        _bmps.remove(k);
        _seen.remove(k);
    }

    function clear() as Void {
        _bmps = {};
        _lru = [];
        _seen = {};
        _failed = {};
    }
}

// 0 while the phone's server answers, else the code of the last request that did not reach it: a connection
// error (-300 when the app is not running, -104 without the phone) or 423 (the server stopped in the app)
var netState = 0;

function reached(code as Number) as Void {
    var down = code == 423 || code == -300 || code == -104 || (code < 0 && code > -100);
    if (!down && netState != 0) {
        app().tiles._failed = {}; // back: ask for them again at once
    }
    netState = down ? code : 0;
}

// a tile's CUT_N strings from a response {"t": [...]} or from Storage; null if it is not one
function cutOf(data) {
    if (data instanceof Dictionary) {
        data = data["t"];
    }
    return data instanceof Array && data.size() == CUT_N ? data : null;
}

// a tile cut on the server (CUT_N strings, tile-origin/fontcode.py cut_rows) drawn into a 1-bit bitmap. The
// background must stay transparent: an opaque one fills each text line's box over the other strings' rows
function cutBitmap(cut as Array, font) as Graphics.BufferedBitmap {
    // Connect IQ 4+ (Instinct 3) has only createBufferedBitmap(); the Instinct 2 (3.4) only the constructor
    var opts = {:width => TILE, :height => TILE};
    var bmp = (Graphics has :createBufferedBitmap)
        ? Graphics.createBufferedBitmap(opts).get() as Graphics.BufferedBitmap
        : new Graphics.BufferedBitmap(opts);
    var dc = bmp.getDc();
    dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_WHITE);
    dc.clear();
    dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
    for (var c = 0; c < CUT_N; c++) {
        dc.drawText(0, c + ROW_DY, font, cut[c] as String, Graphics.TEXT_JUSTIFY_LEFT);
    }
    return bmp;
}

// a tile request (autoplay builds: delayed as over Bluetooth, AutoPlay.mc)
(:noautoplay)
function tileRequest(q as Dictionary, cb) as Void {
    Communications.makeWebRequest(API_BASE + "/api/watch/i2/tile", q, {
        :method => Communications.HTTP_REQUEST_METHOD_GET,
        :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
        :headers => API_HEADERS,
    }, cb);
}

// tile z/x/y on rotation r of rn (0: north up) for owner (TileCache or Prefetch), whose done(k, code, data, extra)
// gets the response
function requestTile(owner, k as String, z as Number, x as Number, y as Number, r as Number, rn as Number, extra) as Void {
    var q = {"z" => z, "x" => x, "y" => y, "f" => "c"};
    if (r != 0) {
        q["r"] = r;
        q["rn"] = rn;
    }
    tileRequest(q, new TileRequest(owner, k, extra).method(:onResponse));
}

class TileRequest {
    var _owner;
    var _key;
    var _extra;

    function initialize(owner, k as String, extra) {
        _owner = owner;
        _key = k;
        _extra = extra;
    }

    function onResponse(code as Number, data) as Void {
        _owner.done(_key, code, data, _extra);
    }
}

// autoplay builds: how long each tile request takes (AP TILE key code ms in-flight)
(:autoplay)
var apStarted = {};

(:autoplay)
function debugStart(k as String) as Void {
    apStarted[k] = System.getTimer();
}

(:autoplay)
function debugDone(k as String, code as Number) as Void {
    var t = apStarted[k];
    apStarted.remove(k);
    if (t != null) {
        System.println("AP TILE " + k + " " + code + " " + (System.getTimer() - t) + " ms");
    }
}

(:noautoplay)
function debugStart(k as String) as Void {
}

(:noautoplay)
function debugDone(k as String, code as Number) as Void {
}

// autoplay statistics (kept here, not in the classes: in a release build these hooks and their calls are gone)
(:autoplay)
var apErrors = 0; // failed tile requests
(:autoplay)
var apLoadsPf = 0; // tiles made from the prefetch Storage
(:autoplay)
var apStores = 0; // tiles written to the prefetch Storage
(:autoplay)
var apMissing = 0; // tiles on screen not drawn in the last update (the wait at a turn)

(:autoplay)
function debugMissing(n as Number) as Void {
    apMissing = n;
}

(:noautoplay)
function debugMissing(n as Number) as Void {
}

(:autoplay)
function debugStored() as Void {
    apStores++;
}

(:noautoplay)
function debugStored() as Void {
}

(:autoplay)
function debugFail(k as String, code as Number) as Void {
    apErrors++;
    System.println("AP FAIL " + k + " " + code + " free " + System.getSystemStats().freeMemory);
}

(:noautoplay)
function debugFail(k as String, code as Number) as Void {
}

// how long a tile from Storage waits before it is made (autoplay: as slow as on the watch, AutoPlay.mc)
(:noautoplay)
const storeDelayMs = 50;

// AP STORED key read-ms draw-ms free (a tile from the prefetch Storage)
(:autoplay)
function debugStore(k as String, read as Number, make as Number) as Void {
    apLoadsPf++;
    System.println("AP STORED " + k + " " + read + " " + make + " free " + System.getSystemStats().freeMemory);
}

(:noautoplay)
function debugStore(k as String, read as Number, make as Number) as Void {
}

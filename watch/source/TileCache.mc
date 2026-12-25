import Toybox.Application;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// 1-bit map tiles. A tile arrives as JSON {"t": [2 strings]} (f=k: the cells format, CellCode.kt): rows of
// cells of 2 x 3 px in the map font (tools/cellfont.py), string c holding rows c, c + 2, ... joined with "\n". A line
// break moves 6 px down with that font, so 2 drawText() calls fill a 1-bit BufferedBitmap, the font doing the
// decoding (docs/instinct-tile-formats.md).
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
    var _keep as Dictionary = {}; // keys of tiles of the way ahead in memory (Prefetch): dropped last
    // The screen just after the next turn of the map, drawn in advance (prepare): one bitmap instead of 4-9 tiles of
    // 2.3 KB. At the turn it is shown at once, the new rotation's tiles come over it one by one.
    var _next = null; // the bitmap
    var _nextFor = null; // [z, r, the turn's point]
    var _nextX as Number = 0; // its top left, px of the rotation's frame
    var _nextY as Number = 0;
    var _nextTodo as Array = []; // tx, ty of the tiles still to be drawn into it
    var pf; // Prefetch: the tiles of the next turns of the map in Storage
    var screenMissing as Number = 0; // tiles on screen not loaded (MapView.drawTiles)

    function initialize() {
        _font = WatchUi.loadResource(Rez.Fonts.CellFont);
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
        var hush = quiet();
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
            if (hush || _inFlight >= TILE_REQUESTS) {
                continue; // no download slot: only a tile from Storage further on
            }
            // the next turns (Prefetch) before the ring around the screen
            if (i - 1 >= screenMissing && pfBusy) {
                break;
            }
            // a response is parsed in app memory before the callback: make room first, but never by dropping a
            // tile on screen or one wanted before this one (that one would be fetched again at once, and so on)
            if (!makeRoomFor(RESPONSE_MEMORY, rank, i - 1, TILE_CACHE, true) &&
                    !makeRoomFor(RESPONSE_MEMORY, rank, i - 1, TILE_CACHE, false)) {
                break;
            }
            _pending[k] = true;
            _inFlight++;
            debugStart(k);
            requestTile(self, k, t[0], t[1], t[2], t[3], t[4], t[3] != 0);
        }
        _pumping = false;
        pf.pump();
        // nothing missing: the tiles ahead made into bitmaps already, as many as fit next to a download, so a turn of
        // the map (turnTo) or the next row finds them drawn
        if (screenMissing == 0 && _loadK == null && _nextTodo.size() > 0 && nextTile() != null) {
            _loadK = "";
            _loadTimer.start(method(:loadNext), storeDelayMs, false);
        } else if (screenMissing == 0 && _loadK == null) {
            var k = pf.nextToDraw();
            if (k != null && makeRoomFor(RESPONSE_MEMORY + BITMAP_MEMORY, {}, 0, TILE_CACHE, true)) {
                _keep[k] = true;
                _loadK = k;
                _loadTimer.start(method(:loadStored), storeDelayMs, false);
            }
        }
    }

    // The next turn of the map is near: route point i at world px x, y, to rotation r of rn. Its screen (screenBox) is
    // drawn into _next while nothing else is to do, with a margin, most of it ahead: the map turns a second or two after
    // the point (the match of the segment lags), and the position moves on while the tiles come.
    function prepare(z as Number, x as Number, y as Number, r as Number, rn as Number, i as Number) as Void {
        var f = _nextFor;
        if (f != null && f[0] == z && f[1] == r && f[2] == i) {
            return;
        }
        _next = null;
        _nextFor = [z, r, i];
        var b = screenBox(x, y, r, rn, z);
        _nextX = b[5] - (NEXT - SCREEN) / 2;
        _nextY = b[6] - NEXT_AHEAD;
        _nextTodo = [];
        for (var ty = b[2]; ty <= b[4]; ty++) {
            for (var tx = b[1]; tx <= b[3]; tx++) {
                _nextTodo.add([tx, ty]);
            }
        }
    }

    function dropNext() as Void {
        _next = null;
        _nextFor = null;
        _nextTodo = [];
    }

    // the first tile still to be drawn into _next that is on the watch, or null
    function nextTile() {
        for (var i = 0; i < _nextTodo.size(); i++) {
            var t = _nextTodo[i];
            if (pf.holds(key(_nextFor[0], t[0], t[1], _nextFor[1]))) {
                return t;
            }
        }
        return null;
    }

    function loadNext() as Void {
        _loadK = null;
        var t = _nextTodo.size() > 0 ? nextTile() : null;
        if (t == null) {
            return;
        }
        if (_next == null) {
            var need = TEXT_MEMORY + NEXT_MEMORY;
            if (!makeRoomFor(need, {}, 0, 1000, true) && !makeRoomFor(need, {}, 0, 1000, false)) {
                return; // the screen needs the memory now: again at the next update
            }
            _next = whiteBitmap(NEXT, NEXT_H);
        } else if (!freeFor(TEXT_MEMORY)) {
            return;
        }
        var k = key(_nextFor[0], t[0], t[1], _nextFor[1]);
        var cut = cutOf(Application.Storage.getValue("p" + k));
        _nextTodo.remove(t);
        if (cut == null) {
            pf.drop(k);
            _nextTodo.add(t);
        } else {
            drawCut(_next, t[0] * TILE - _nextX, t[1] * TILE - _nextY, cut, _font);
        }
        pump();
    }

    // _next is the whole screen of rotation r at zoom z
    function nextReady(z as Number, r as Number) as Boolean {
        return _next != null && _nextTodo.size() == 0 && _nextFor[0] == z && _nextFor[1] == r;
    }

    // draws _next under the tiles of the screen whose top left is left, top; true when it covers all of it
    function drawNext(dc, z as Number, r as Number, left as Number, top as Number) as Boolean {
        if (!nextReady(z, r)) {
            return false;
        }
        var x = _nextX - left;
        var y = _nextY - top;
        dc.drawBitmap(x, y, _next);
        return x <= 0 && y <= 0 && x + NEXT >= SCREEN && y + NEXT_H >= SCREEN;
    }

    // The screen of the turned map (its tiles' keys): true when it is on the watch, all of it then drawn here, in one
    // go: the display goes on showing the old map meanwhile, whose tiles make room. False: some tiles are still to
    // come (Prefetch has them first on its list by now).
    function turnTo(keys as Array) as Boolean {
        var set = {};
        for (var i = 0; i < keys.size(); i++) {
            var k = keys[i];
            if (_bmps[k] == null && !pf.holds(k)) {
                return false;
            }
            set[k] = true;
        }
        var drawn = 0;
        for (var i = 0; i < keys.size(); i++) {
            var k = keys[i];
            if (_bmps[k] != null) {
                continue;
            }
            for (var j = 0; j < _lru.size() && full(DRAW_MEMORY); ) {
                if (set[_lru[j]] != null) {
                    j++;
                } else {
                    dropTile(_lru[j]);
                }
            }
            if (full(DRAW_MEMORY)) {
                break; // the rest one by one, after the turn
            }
            if (!makeStored(k)) {
                return false;
            }
            drawn++;
        }
        debugTurn(drawn);
        return true;
    }

    // no room for one more tile
    function full(need as Number) as Boolean {
        return _lru.size() >= TILE_CACHE || System.getSystemStats().freeMemory < need;
    }

    // tile k from Storage into a bitmap; false if it is gone from there
    function makeStored(k as String) as Boolean {
        var t0 = System.getTimer();
        var cut = cutOf(Application.Storage.getValue("p" + k));
        if (cut == null) {
            pf.drop(k); // downloaded instead
            return false;
        }
        var t1 = System.getTimer();
        _bmps[k] = cutBitmap(cut, _font);
        _lru.add(k);
        _seen[k] = _frame; // in use until the next screen update has drawn it (or not)
        debugStore(k, t1 - t0, System.getTimer() - t1);
        return true;
    }

    function loadStored() as Void {
        var k = _loadK;
        _loadK = null;
        var ahead = k != null && _keep[k] != null && !queued(k);
        if (k == null || _bmps[k] != null || !pf.holds(k) || !(ahead || queued(k))) {
            // made meanwhile, or no longer wanted (the map turned, Prefetch dropped it): the next one at once
            WatchUi.requestUpdate();
            return;
        }
        if (ahead) {
            if (makeRoomFor(RESPONSE_MEMORY + BITMAP_MEMORY, {}, 0, TILE_CACHE, true)) {
                makeStored(k);
                pump(); // the next one; nothing new to show
            }
            return;
        }
        if (!roomOnScreen(DRAW_MEMORY)) {
            return; // the screen's other tiles need the memory: never one of them for another, back and forth
        }
        makeStored(k);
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
                // the server that turns tiles is down (503; 504 / 502 for a slow or
                // failed tile, tried again): north up meanwhile
                app().rotationDown();
            }
            _failed[k] = System.getTimer() + (code == 404 ? 600000 : 10000);
        }
        pump();
        WatchUi.requestUpdate();
    }

    // drops least recently drawn tiles that are not in use (drawn in the last frame) and not wanted before
    // queue place `before` (rank: key -> place), until `need` bytes are free and fewer than `cap` tiles are
    // held; false if it cannot. keep: not those of the way ahead either (_keep)
    function makeRoomFor(need as Number, rank as Dictionary, before as Number, cap as Number, keep as Boolean) as Boolean {
        var j = 0;
        while (j < _lru.size() && (_lru.size() >= cap || System.getSystemStats().freeMemory < need)) {
            var k = _lru[j];
            var q = rank[k];
            if (_seen[k] == _frame || (q != null && q < before) || (keep && _keep[k] != null)) {
                j++;
                continue;
            }
            dropTile(k);
        }
        return _lru.size() < cap && System.getSystemStats().freeMemory >= need;
    }

    // for Prefetch: makeRoomFor without a limit on the number of tiles
    function freeFor(need as Number) as Boolean {
        return makeRoomFor(need, {}, 0, 1000, true) || makeRoomFor(need, {}, 0, 1000, false);
    }

    // room for one more tile of the screen without dropping another of it: tiles off screen go, those of the way ahead
    // later, then the bitmap of the turn (_next)
    function roomOnScreen(need as Number) as Boolean {
        if (freeFor(need) && _lru.size() < TILE_CACHE) {
            return true;
        }
        dropNext();
        return freeFor(need) && _lru.size() < TILE_CACHE;
    }

    // drops least recently drawn tiles, in use or not, until one more fits and `free` bytes (at least 8000) are free
    function makeRoom(free as Number) as Void {
        var need = free > 8000 ? free : 8000;
        roomOnScreen(need); // what the screen does not need first
        while (_lru.size() > 0 && (_lru.size() >= TILE_CACHE || System.getSystemStats().freeMemory < need)) {
            dropTile(_lru[0]);
        }
    }

    // the map has turned to rotation r: the bitmaps of the others are of no more use
    function dropOthers(r as Number) as Void {
        var end = "/" + r;
        for (var j = _lru.size() - 1; j >= 0; j--) {
            var k = _lru[j] as String;
            var n = k.length();
            if (!end.equals(k.substring(n - end.length(), n))) {
                dropTile(k);
            }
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
        _keep = {};
        dropNext();
        _failed = {};
    }
}

// 0 while the phone's server answers, else the code of the last request that did not reach it: a connection
// error (-300 when the app is not running, -104 without the phone) or 423 (the server stopped in the app)
var netState = 0;

// System.getTimer() until which no request is started (SAVE_QUIET_MS), or null
var quietUntil = null;

function quietFor(ms as Number) as Void {
    quietUntil = System.getTimer() + ms;
}

function quiet() as Boolean {
    if (quietUntil != null && System.getTimer() - quietUntil >= 0) {
        quietUntil = null;
    }
    return quietUntil != null;
}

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

// a tile (CUT_N strings, CellCode.kt) drawn into a 1-bit bitmap. The
// background must stay transparent: an opaque one fills each text line's box over the other strings' rows
function cutBitmap(cut as Array, font) as Graphics.BufferedBitmap {
    var bmp = whiteBitmap(TILE, TILE);
    drawCut(bmp, 0, 0, cut, font);
    return bmp;
}

function whiteBitmap(w as Number, h as Number) as Graphics.BufferedBitmap {
    // Connect IQ 4+ (Instinct 3) has only createBufferedBitmap(); the Instinct 2 (3.4) only the constructor
    var opts = {:width => w, :height => h};
    var bmp = (Graphics has :createBufferedBitmap)
        ? Graphics.createBufferedBitmap(opts).get() as Graphics.BufferedBitmap
        : new Graphics.BufferedBitmap(opts);
    var dc = bmp.getDc();
    dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_WHITE);
    dc.clear();
    return bmp;
}

// a tile's strings drawn into bmp with its top left at x, y
function drawCut(bmp as Graphics.BufferedBitmap, x as Number, y as Number, cut as Array, font) as Void {
    var dc = bmp.getDc();
    dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
    for (var c = 0; c < CUT_N; c++) {
        dc.drawText(x, y + CELL_H * c + ROW_DY, font, cut[c] as String, Graphics.TEXT_JUSTIFY_LEFT);
    }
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
    var q = {"z" => z, "x" => x, "y" => y, "f" => "k"};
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

// AP TURN n: tiles drawn in one go at a turn of the map
(:autoplay)
function debugTurn(n as Number) as Void {
    System.println("AP TURN " + n + " free " + System.getSystemStats().freeMemory + " tiles " + app().tiles.count());
}

(:noautoplay)
function debugTurn(n as Number) as Void {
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

import Toybox.Application;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Simulator test build only (monkey-autoplay.jungle): presses the buttons on a fixed script and prints
// "AP SHOT <name>" when a screenshot should be taken (build.sh -a takes them).

(:noautoplay)
function startAutoPlay() as Void {
}

(:noautoplay)
function apInit() as Void {
}

// test: the ride's parameters (ApParams.mc)
(:autoplay)
function apInit() as Void {
    rotSteps = AP_STEPS;
    pfTiles = AP_PF;
}

// test: tile requests held back AP_BT_MS (in 100 ms ticks of AutoPlay's timer, which run as slow as the rest of
// the simulator), as if over Bluetooth
(:autoplay)
var apQueue = [];
(:autoplay)
var apBtMs = AP_BT_MS; // "bt <ms>" changes it
(:autoplay)
var storeDelayMs = 50; // a tile from Storage waits this long before it is made ("store <ms>"; on the watch reading
// and drawing one takes about 0.3 s, and it waits for the screen updates in between)
(:autoplay)
var apDs = 0; // tenths of a second since the start (AutoPlay's ticks)

(:autoplay)
function tileRequest(q as Dictionary, cb) as Void {
    apQueue.add([apDs + apBtMs / 100, q, cb]);
}

(:autoplay)
function apSendDue() as Void {
    while (apQueue.size() > 0 && apQueue[0][0] <= apDs) {
        var e = apQueue[0];
        apQueue = apQueue.slice(1, null);
        Communications.makeWebRequest(API_BASE + "/api/watch/i2/tile", e[1], {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
            :headers => API_HEADERS,
        }, e[2]);
    }
}

// (a no-op global function costs nothing: the compiler drops it and its calls; one that returns a value stays)
(:noautoplay)
function dataOverride(v as Array) as Void {
}

(:noautoplay)
function hrOverride(s as String) as String {
    return s;
}

(:noautoplay)
function summaryOverride(s) as Void {
}

(:autoplay)
var apLong = false;

// the presentation script (build.sh -a show): plausible values mid-run
(:autoplay)
var apShow = false;

// "trace": the rotation every second (AP TR demo-segment demo-px seg rotation turned tiles in-flight free errors)
(:autoplay)
var apTrace = false;

// after "long": a long activity on the summary (the simulator records no distance)
(:autoplay)
function summaryOverride(s) as Void {
    if (apShow) {
        s.seconds = 1985;
        s.metres = app().act == ACT_BIKE ? 11650.0 : 7024.0;
        s.avgHr = 148;
    } else if (apLong) {
        s.seconds = 5025;
        s.metres = 12345.0;
        s.avgHr = 188;
    }
}

// the values of the reference screenshot of the data page; after "long": the widest likely values
(:autoplay)
function dataOverride(v as Array) as Void {
    var run = app().act == ACT_RUN;
    var bike = app().act == ACT_BIKE;
    var w = ["0.00", run ? "5:23" : (bike ? "24.6" : "15:17"), "0:14"];
    if (apShow) {
        w = [bike ? "5.71" : "3.18", bike ? "21.6" : "4:41", "16:07"];
    } else if (apLong) {
        w = ["123.45", run ? "10:00" : (bike ? "88.8" : "23:59"), "1:23:45"];
    }
    for (var i = 0; i < 3; i++) {
        v[i] = w[i];
    }
}

// the heart rate in the sub-window (map and data page alike)
(:autoplay)
function hrOverride(s as String) as String {
    return apShow ? "146" : (apLong ? "188" : "51");
}

(:autoplay)
var autoPlay = null;

(:autoplay)
function startAutoPlay() as Void {
    autoPlay = new AutoPlay();
}

// [second, action]
(:autoplay :aprun)
function script() as Array {
    return [
        [1, "shot modes"],
        [2, "pick-run"],
        [3, "zoom15"],
        [3, "guess"],
        [3, "shot nofix"], // before the first fix: centred on guessPosition()
        [4, "demo"],
        [10, "shot follow"],
        [11, "select"], // start the run
        [20, "shot running"],
        [21, "menu-pan"],
        [22, "shot pan-zoom"],
        [23, "up"], // zoom in
        [27, "shot zoom-in"],
        [28, "select"], // pan <>
        [29, "down"],
        [31, "shot pan-x"],
        [32, "select"], // pan ^v
        [33, "up"],
        [35, "shot pan-y"],
        [36, "select"], // Run/Walk: three modes, back to zoom
        [37, "shot cycled"],
        [38, "back"], // leave pan mode
        [39, "back"], // recording: does nothing
        [40, "shot back-recording"],
        [41, "stand"], // stop walking: the arrow turns to the compass, stays an arrow
        [41, "zoom17"],
        [47, "shot standing"],
        [48, "zoom15"],
        [49, "down"], // data page
        [50, "shot data"],
        [51, "long"],
        [52, "shot data-long"],
        [53, "up"],
        [54, "select"], // stop -> pause menu
        [55, "pop"],
        [55, "shot paused"],
        [56, "select"], // the pause menu again
        [56, "pause-save"],
        [57, "shot summary"],
        [58, "pop"],
        [59, "shot saved"],
        [60, "mem"],
        [61, "done"],
    ];
}

(:autoplay :apwalk)
function script() as Array {
    return [
        [2, "pick-walk"],
        [3, "zoom15"],
        [4, "demo"],
        [8, "shot walk-stopped"],
        [9, "select"],
        [14, "shot walk"],
        [15, "down"],
        [16, "shot walk-data"],
        [17, "long"],
        [18, "shot walk-data-long"],
        [19, "select"], // stop: the pause menu
        [20, "pop"],
        [21, "shot walk-data-stopped"], // the border around the data page
        [22, "up"],
        [23, "select"],
        [24, "pause-discard"],
        [25, "discard-yes"],
        [26, "done"],
    ];
}

// build.sh -a bike: the Bike mode's map, data page and summary
(:autoplay :apbike)
function script() as Array {
    return [
        [1, "shot bike-modes"],
        [2, "pick-bike"],
        [3, "zoom15"],
        [4, "demo"],
        [8, "shot bike-stopped"],
        [9, "select"],
        [14, "shot bike"],
        [15, "down"],
        [16, "shot bike-data"],
        [17, "long"],
        [18, "shot bike-data-long"],
        [19, "select"], // stop: the pause menu
        [20, "pop"],
        [21, "up"],
        [22, "select"],
        [22, "pause-save"],
        [23, "shot bike-summary"],
        [24, "pop"],
        [25, "done"],
    ];
}

// route up: start, before and after the planned turns (demo route prachov.gpx turns at points 11
// and 49), switched off, panning a turned map
(:autoplay :aprot)
function script() as Array {
    return [
        [2, "pick-run"],
        [3, "zoom15"],
        [4, "demo"],
        [9, "rot"],
        [9, "shot rot-start"],
        [10, "seg 9"],
        [16, "rot"],
        [16, "shot rot-before-turn"],
        [17, "seg 12"],
        [23, "rot"],
        [23, "shot rot-after-turn"],
        [24, "seg 50"],
        [30, "rot"],
        [30, "shot rot-3"],
        [31, "routeup-toggle"],
        [36, "rot"],
        [36, "shot rot-off"],
        [37, "routeup-toggle"],
        [38, "menu-pan"],
        [39, "select"], // pan <>
        [40, "down"], // right on the screen
        [43, "shot rot-pan-x"],
        [44, "back"],
        [45, "rotdown"], // a rotated tile failed with the server down: north up, the position in the middle
        [46, "rot"],
        [46, "shot rot-down"],
        [47, "mem"],
        [48, "done"],
    ];
}

// A presentation of the rotating map for a screen recording (build.sh -a show, the frames recorded from
// outside, docs/demo.gif): the dev server (android/build.sh -d) with bled-demo.gpx active (a loop
// around Lake Bled, plan of 16 steps with its ramps). One run at 4 m/s along 550 m of it, from point 133: a
// 135-degree bend (6 steps, points 137-144), then the turn back at a viewpoint (8 steps, points 148-156)
(:autoplay :apshow)
function script() as Array {
    return [
        [3, "pick-run"],
        [3, "zoom16"],
        [3, "showvalues"],
        [3, "trace"],
        [4, "demo"],
        [4, "speed 4"],
        [4, "seg 133"],
        [6, "select"], // start the run
        [145, "done"],
    ];
}

// The tour for the screen recording in ../docs/demo.gif (build.sh -a tour): the dev server (android/build.sh -d)
// with a route of your own active (written for trip-demo.gpx, a 62 km loop Bled - Bohinj - Bled, 8 rotation steps:
// one 45-degree bend at point 48, rotation 5 to 6, between two straights), the app's Storage empty (the mode menu on
// Run). The buttons are pressed in the simulator ("key", the recording script does it; the menu, a hold of UP, is
// not): Run, the map before the start, the start, 25 s at 6 m/s with the bend after 12 s (prefetch has the tiles
// past it in Storage by then), tiles as slow as on the watch (1.3 s a download, two at a time; 0.4 s a tile from
// Storage), the data page, Pan / Zoom from the menu and one level out, pause, save and the summary.
(:autoplay :aptour)
function script() as Array {
    return [
        [1, "bt 1300"],
        [1, "store 400"],
        [1, "trace"],
        [1, "zoom16"],
        [3, "key enter"], // Run
        [3, "wait-map"],
        [3, "showvalues"],
        [3, "demo"],
        [3, "speed 1.5"],
        [3, "seg 47 566"], // 80 m before the bend
        [3, "fix"],
        [6, "key enter"], // start
        [7, "speed 6"],
        [31, "key down"], // data page
        [33, "key up"],
        [34, "menu"],
        [36, "key enter"], // Pan / Zoom
        [37, "key down"], // zoom out
        [39, "key back"], // the map follows the position again
        [46, "key enter"], // stop: the pause menu
        [48, "key down"], // Save
        [49, "key enter"],
        [53, "done"],
    ];
}

// A ride for a screen recording (build.sh -a ride): the dev server (android/build.sh -d) with trip-demo.gpx
// active (Bled - Bohinj - Bled). 1.25 km at 7 m/s along the south shore of Lake Bohinj from point 124: the
// route turns back at its west end (180 degrees in 8 steps, points 126-134) and the ride goes on 550 m back.
(:autoplay :apride)
function script() as Array {
    return [
        [3, "pick-run"],
        [3, "zoom16"],
        [3, "showvalues"],
        [3, "trace"],
        [4, "demo"],
        [4, "speed 7"],
        [4, "seg 124"],
        [6, "select"], // start the run
        [185, "done"],
    ];
}

// A long trip for the memory (build.sh -a trip): the dev server (android/build.sh -d) with trip-demo.gpx
// active (63.8 km by bike, Bled - Bohinj - Bled; 232 points + 58 ramp points). The whole loop at 50 m/s, memory
// logged every second (trace) and every 5 minutes (mem), a look at the data page, then Save.
(:autoplay :aptrip)
function script() as Array {
    return [
        [3, "pick-run"],
        [3, "zoom16"],
        [3, "trace"],
        [4, "demo"],
        [4, "speed 50"],
        [6, "select"], // start
        [300, "mem"],
        [600, "mem"],
        [610, "down"], // data page
        [620, "up"],
        [900, "mem"],
        [1200, "mem"],
        [1285, "mem"],
        [1286, "select"], // stop: the pause menu
        [1289, "pause-save"],
        [1292, "mem"],
        [1294, "done"],
    ];
}

// test (build.sh -a hairpin): the hairpins above Bohinj at 10 m/s (2.8 km, 16 turn steps of the 16-step plan),
// tiles over a simulated Bluetooth delay, the route ahead in Storage or not (ApParams.mc)
(:autoplay :aphairpin)
function script() as Array {
    return [
        [3, "pick-run"],
        [3, "zoom16"],
        [3, "showvalues"],
        [3, "trace"],
        [4, "demo"],
        [4, "speed 10"],
        [4, "near"],
        [5, "mem"],
        [6, "select"],
        [200, "mem"],
        [300, "mem"],
        [300, "stats"],
        [301, "done"],
    ];
}

// Old against new at the turns (build.sh -a turns): trip-demo.gpx active, 1.8 km with 3 turns 300-1100 m apart at 15 m/s,
// requests and tiles from Storage as slow as on the watch (ApParams.mc: AP_BT_MS a request, two at a time;
// AP_STORE_MS to read and draw a tile)
(:autoplay :apturns)
function script() as Array {
    return [
        [1, "store-watch"],
        [3, "pick-run"],
        [3, "zoom16"],
        [3, "trace"],
        [4, "demo"],
        [4, "speed 15"],
        [4, "seg 56"],
        [6, "select"],
        [30, "shot turns-a"],
        [60, "shot turns-b"],
        [120, "mem"],
        [120, "stats"],
        [121, "done"],
    ];
}

(:autoplay :apmap)
function script() as Array {
    return [
        [2, "pick-map"],
        [3, "zoom15"],
        [4, "demo"],
        [9, "shot map"],
        [9, "fonts"],
        [10, "up"], // zoom in, no pan mode needed
        [13, "shot map-zoom-in"],
        [14, "down"],
        [15, "down"], // zoom out twice
        [18, "rot"], // the route is hidden in Map mode: north up, the position in the middle
        [18, "shot map-zoom-out"],
        [19, "route-toggle"],
        [20, "shot map-route"],
        [21, "arrow-toggle"],
        [22, "select"], // START: map only -> zoom
        [23, "shot map-pan"],
        [24, "menu"],
        [25, "shot map-menu"],
        [26, "pop"],
        [27, "back"], // re-centre, map only
        [28, "shot map-back"],
        [29, "arrow-toggle"],
        [30, "route-toggle"],
        [31, "mem"],
        [32, "done"],
    ];
}

(:autoplay)
class AutoPlay {
    var SCRIPT;
    var _t = 0;
    var _i = 0;
    var _timer;

    function initialize() {
        SCRIPT = script();
        _timer = new Timer.Timer();
        _timer.start(method(:fast), 100, true);
    }

    var _lastRot = -1;
    var _turnAt = -1; // apDs of the last turn of the map, until the screen is complete
    var _turnFrame = 0;
    var _minFree = 1000000;
    var _turns = [];
    var _ticks = 0;
    var _holes = 0; // ...of them with tiles missing on screen

    // every 100 ms: the delayed requests, how long the screen waits after a turn, lowest free memory
    function fast() as Void {
        apDs++;
        apSendDue();
        var a = app();
        var free = System.getSystemStats().freeMemory;
        if (free < _minFree) {
            _minFree = free;
        }
        if (a.view != null && a.turned && a._seg >= 0) {
            _ticks++;
            if (apMissing > 0) {
                _holes++;
            }
            var plan = a.route.rotationAt(a._seg); // where the map should be turned to by now
            if (plan != _lastRot) {
                if (_turnAt >= 0) {
                    System.println("AP TURNLAT " + (apDs - _turnAt) + " cut");
                    _turns.add(apDs - _turnAt);
                }
                if (_lastRot >= 0) {
                    _turnAt = apDs;
                    _turnFrame = a.tiles._frame;
                }
                _lastRot = plan;
            } else if (_turnAt >= 0 && a.rot == plan && a.tiles._frame > _turnFrame + 1 && apMissing == 0) {
                System.println("AP TURNLAT " + (apDs - _turnAt));
                _turns.add(apDs - _turnAt);
                _turnAt = -1;
            }
        }
        if (apDs % 10 == 0) {
            tick();
        } else if (_waitMap) {
            run();
        }
    }

    function tick() as Void {
        _t++;
        var a = app();
        var d = a.delegate;
        if (apTrace && a.demo != null) {
            System.println("AP TR " + a.demo._i + " " + a.demo._t + " " + a._seg + " " + a.rot + " " + a.turned +
                " " + a.tiles.count() + " " + a.tiles.loading() + " " + System.getSystemStats().freeMemory + " e" + apErrors +
                " m" + apMissing + " pf" + a.tiles.pf.count() + " w" + apStores + " l" + apLoadsPf);
        }
        run();
    }

    var _waitMap = false;

    // the script's commands that are due; "wait-map" holds the rest until the map is shown (after a "key enter"
    // in the mode menu: build.sh's recording presses "key <button>" in the simulator itself)
    function run() as Void {
        var a = app();
        var d = a.delegate;
        while (_i < SCRIPT.size() && SCRIPT[_i][0] <= _t) {
            var s = SCRIPT[_i][1];
            _waitMap = s.equals("wait-map") && a.view == null;
            if (_waitMap) {
                return;
            }
            _i++;
            System.println("AP " + _t + " " + s);
            if (s.find("shot ") == 0) {
                WatchUi.requestUpdate();
                System.println("AP SHOT " + s.substring(5, s.length()));
            } else if (s.equals("pick-run")) {
                a.begin(ACT_RUN);
            } else if (s.equals("pick-walk")) {
                a.begin(ACT_WALK);
            } else if (s.equals("pick-bike")) {
                a.begin(ACT_BIKE);
            } else if (s.equals("pick-map")) {
                a.begin(ACT_MAP);
            } else if (s.equals("fonts")) {
                var names = ["XTINY", "TINY", "SMALL", "MEDIUM", "LARGE", "NUM_MILD", "NUM_MEDIUM", "NUM_HOT", "NUM_THAI_HOT"];
                var fonts = [Graphics.FONT_XTINY, Graphics.FONT_TINY, Graphics.FONT_SMALL, Graphics.FONT_MEDIUM,
                    Graphics.FONT_LARGE, Graphics.FONT_NUMBER_MILD, Graphics.FONT_NUMBER_MEDIUM, Graphics.FONT_NUMBER_HOT,
                    Graphics.FONT_NUMBER_THAI_HOT];
                var sub = WatchUi.getSubscreen();
                System.println("AP SUB " + sub.x + "," + sub.y + " " + sub.width + "x" + sub.height);
                for (var f = 0; f < fonts.size(); f++) {
                    var o = {:width => 4, :height => 4}; // createBufferedBitmap: Connect IQ 4+ (Instinct 3)
                    var b = (Graphics has :createBufferedBitmap)
                        ? Graphics.createBufferedBitmap(o).get() as Graphics.BufferedBitmap : new Graphics.BufferedBitmap(o);
                    var bdc = b.getDc();
                    System.println("AP FONT " + names[f] + " h " + Graphics.getFontHeight(fonts[f]) + " w188 " +
                        bdc.getTextWidthInPixels("188", fonts[f]) + " w1:23:45 " + bdc.getTextWidthInPixels("1:23:45", fonts[f]) +
                        " desc " + Graphics.getFontDescent(fonts[f]) + " asc " + Graphics.getFontAscent(fonts[f]));
                }
            } else if (s.equals("pop")) {
                WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            } else if (s.equals("menu")) {
                d.onMenu();
            } else if (s.equals("route-toggle")) {
                a.toggleRoute();
            } else if (s.equals("arrow-toggle")) {
                a.toggleArrow();
            } else if (s.equals("zoom15")) {
                a.view.setZoom(15);
            } else if (s.equals("zoom17")) {
                a.view.setZoom(17);
            } else if (s.equals("guess")) {
                var g = a.guessPosition();
                System.println("AP GUESS " + (g == null ? "none" : g[0] + "," + g[1]));
            } else if (s.equals("rot")) {
                System.println("AP ROT " + a.rot + " of " + a.rotN +
                    " turned " + a.turned + " seg " + a._seg +
                    (a.demo != null ? " demo " + a.demo._i : "") + " plan " + a.route.rotPlan);
            } else if (s.find("seg ") == 0) { // "seg <point>" or "seg <point> <metres along its segment>"
                if (a.demo != null) {
                    var arg = s.substring(4, s.length());
                    var sp = arg.find(" ");
                    var i = (sp == null ? arg : arg.substring(0, sp)).toNumber();
                    a.demo._i = i;
                    a.demo._t = sp == null ? 0.0 : arg.substring(sp + 1, arg.length()).toFloat() / Geo.metresPerPx(a.route.ys[i]);
                    a.heading = new HeadingFilter(); // no course across the jump
                    a._ox = null;
                }
            } else if (s.find("bt ") == 0) {
                apBtMs = s.substring(3, s.length()).toNumber();
            } else if (s.equals("store-watch")) {
                storeDelayMs = AP_STORE_MS;
            } else if (s.find("store ") == 0) {
                storeDelayMs = s.substring(6, s.length()).toNumber();
            } else if (s.find("speed ") == 0) {
                if (a.demo != null) {
                    a.demo.speed = s.substring(6, s.length()).toFloat();
                }
            } else if (s.equals("trace")) {
                apTrace = true;
            } else if (s.equals("showvalues")) {
                apShow = true;
            } else if (s.equals("zoom16")) {
                if (a.view == null) {
                    Application.Storage.setValue("zoom", 16); // before the map: its zoom at start
                } else {
                    a.view.setZoom(16);
                }
            } else if (s.equals("fix")) {
                a.demo.step(); // the demo's position now, not at its next step
            } else if (s.equals("rotdown")) {
                a.rotationDown();
            } else if (s.equals("routeup-toggle")) {
                a.toggleRotate();
            } else if (s.equals("long")) {
                apLong = true;
            } else if (s.equals("stand")) {
                if (a.demo != null) {
                    a.demo.standing = true;
                }
            } else if (s.equals("demo")) {
                toggleDemo();
            } else if (s.equals("select")) {
                d.onSelect();
            } else if (s.equals("back")) {
                d.onBack();
            } else if (s.equals("up")) {
                d.onPreviousPage();
            } else if (s.equals("down")) {
                d.onNextPage();
            } else if (s.find("pause-") == 0) {
                var id = s.equals("pause-save") ? :save : (s.equals("pause-discard") ? :discard : :resume);
                new MenuDelegate().onSelect(new WatchUi.MenuItem("x", null, id, null));
            } else if (s.equals("discard-yes")) {
                new MenuDelegate().onSelect(new WatchUi.MenuItem("x", null, :yes, null));
            } else if (s.equals("menu-pan")) {
                a.view.enterPan();
            } else if (s.equals("mem")) {
                var st = System.getSystemStats();
                System.println("AP MEM used " + st.usedMemory + " free " + st.freeMemory + " total " + st.totalMemory +
                    " tiles " + a.tiles.count() + " errors " + apErrors + " route " + a.route.size());
            } else if (s.equals("near")) {
                // the demo from the route point nearest the hairpins above Bohinj (point 66 of the 16-step route)
                var best = 0;
                var bd = -1.0;
                for (var j = 0; j < a.route.size(); j++) {
                    var dx = (a.route.xs[j] - 144630551).toFloat();
                    var dy = (a.route.ys[j] - 95194440).toFloat();
                    if (bd < 0 || dx * dx + dy * dy < bd) {
                        bd = dx * dx + dy * dy;
                        best = j;
                    }
                }
                System.println("AP NEAR point " + best + " of " + a.route.size() + " (" + a.route.rotN + " steps)");
                if (a.demo != null) {
                    a.demo._i = best;
                    a.demo._t = 0.0;
                    a.heading = new HeadingFilter();
                    a._ox = null;
                }
            } else if (s.equals("stats")) {
                var sum = 0;
                var mx = 0;
                for (var j = 0; j < _turns.size(); j++) {
                    sum += _turns[j];
                    mx = _turns[j] > mx ? _turns[j] : mx;
                }
                System.println("AP STATS turns " + _turns.size() + " avg " + (_turns.size() > 0 ? sum * 10 / _turns.size() / 100.0 : 0) +
                    " s max " + mx / 10.0 + " s; free min " + _minFree + "; steps " + AP_STEPS + " pf " + AP_PF +
                    " bt " + AP_BT_MS + "; stored " + a.tiles.pf.count() + " written " + apStores +
                    " loaded " + apLoadsPf + " errors " + apErrors + " holes " + (_ticks > 0 ? _holes * 1000 / _ticks / 10.0 : 0) + "%");
            } else if (s.equals("done")) {
                _timer.stop();
                System.println("AP DONE");
            }
        }
    }
}

import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;

// The active route from the backend, kept in Storage. Polled: the response says when to ask again.
class RouteStore {
    var ver as String = "";
    var name as String = "";
    var xs = null; // Array<Number>, world px
    var ys = null;
    // route up: rotation steps and the plan [point index, rotation, ...] (Rotation.kt)
    var rotN as Number = 1;
    var rotPlan = null;
    var status as String = "";
    var _busy as Boolean = false;
    var _due as Number = 0; // System.getTimer() of the next check

    function initialize() {
        var v = Application.Storage.getValue("routeV");
        if (v instanceof String) {
            ver = v;
            var n = Application.Storage.getValue("routeN");
            name = n instanceof String ? n : "";
            xs = Application.Storage.getValue("routeX");
            ys = Application.Storage.getValue("routeY");
            var rn = Application.Storage.getValue("routeRN");
            rotPlan = Application.Storage.getValue("routeRR");
            rotN = rn instanceof Number && rn > 0 ? rn : 1;
            // a route stored before the rotation plan existed is fetched again (have = ""), and one planned in
            // other steps (rotSteps)
            if (!(xs instanceof Array) || !(ys instanceof Array) || xs.size() != ys.size() ||
                    !(rotPlan instanceof Array) || rotPlan.size() < 2 || rotN != rotSteps) {
                ver = "";
                xs = null;
                ys = null;
                rotPlan = null;
            }
        }
    }

    function size() as Number {
        return xs == null ? 0 : xs.size();
    }

    // called every second
    function tick() as Void {
        if (!_busy && System.getTimer() - _due >= 0 && !quiet()) {
            check();
        }
    }

    function check() as Void {
        if (_busy) {
            return;
        }
        _busy = true;
        status = "route..";
        Communications.makeWebRequest(API_BASE + "/api/watch/i2/route", {"have" => ver, "rn" => rotSteps, "ramp" => 0}, {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
            :headers => API_HEADERS,
        }, method(:onResponse));
    }

    function onResponse(code as Number, data) as Void {
        _busy = false;
        reached(code);
        var next = netState == 0 ? 60 : 10;
        if (code == 200 && data instanceof Dictionary) {
            var c = data["c"];
            if (c instanceof Number) {
                next = c < 15 ? 15 : (c > 3600 ? 3600 : c);
            }
            var v = data["v"];
            var p = data["p"];
            if (v instanceof String && v.length() == 0) {
                clear();
            } else if (v instanceof String && p instanceof Array) {
                decode(v, data["n"], p, data["rn"], data["rr"]);
            }
            status = "";
        } else {
            status = "route " + code; // short: it shares the line with the sub-window
        }
        _due = System.getTimer() + next * 1000;
    }

    // p: x0, y0, then deltas; rn, rr: the route-up plan (a server without it: north up)
    function decode(v as String, n, p as Array, rn, rr) as Void {
        var count = p.size() / 2;
        var x = new [count];
        var y = new [count];
        var cx = 0;
        var cy = 0;
        for (var i = 0; i < count; i++) {
            cx += p[2 * i];
            cy += p[2 * i + 1];
            x[i] = cx;
            y[i] = cy;
        }
        xs = x;
        ys = y;
        ver = v;
        name = n instanceof String ? n : "";
        rotN = rn instanceof Number && rn > 0 ? rn : 1;
        rotPlan = rr instanceof Array && rr.size() >= 2 ? rr : [0, 0];
        Application.Storage.setValue("routeRN", rotN);
        Application.Storage.setValue("routeRR", rotPlan);
        Application.Storage.setValue("routeX", xs);
        Application.Storage.setValue("routeY", ys);
        Application.Storage.setValue("routeN", name);
        Application.Storage.setValue("routeV", ver);
    }

    // rotation of segment i (from point i to i + 1)
    // the plan's rotation from point i on (route up; the server has already split each turn into steps)
    function rotationAt(i as Number) as Number {
        var r = 0;
        if (rotPlan != null) {
            for (var k = 0; k + 1 < rotPlan.size() && rotPlan[k] <= i; k += 2) {
                r = rotPlan[k + 1];
            }
        }
        return r;
    }

    // the place in the plan of the first turn after segment i, -1: none
    function nextTurn(i as Number) as Number {
        for (var k = 0; rotPlan != null && k + 1 < rotPlan.size(); k += 2) {
            if (rotPlan[k] > i) {
                return k;
            }
        }
        return -1;
    }

    function clear() as Void {
        xs = null;
        ys = null;
        rotPlan = null;
        rotN = 1;
        ver = "";
        name = "";
        Application.Storage.deleteValue("routeV");
        Application.Storage.deleteValue("routeX");
        Application.Storage.deleteValue("routeY");
        Application.Storage.deleteValue("routeRR");
        Application.Storage.deleteValue("routeRN");
    }
}

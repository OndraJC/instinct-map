import Toybox.Lang;
import Toybox.Math;
import Toybox.WatchUi;

// Debug builds only: a "Demo walk" menu item that moves the position along the route at running pace
// (the simulator has no GPS track of its own).

(:debug)
function addDebugItems(m) as Void {
    m.addItem(new WatchUi.MenuItem("Demo walk", app().demo != null ? "on" : "off", :demo, null));
}

(:debug)
function onDebugItem(id, item) as Void {
    if (id == :demo) {
        toggleDemo();
        item.setSubLabel(app().demo != null ? "on" : "off");
    }
}

(:debug)
function toggleDemo() as Void {
    var a = app();
    a.demo = a.demo == null && a.route.size() > 1 ? new DemoWalker() : null;
}

(:release)
function addDebugItems(m) as Void {
}

(:release)
function onDebugItem(id, item) as Void {
}

(:debug)
class DemoWalker {
    var speed = 3.0; // m/s (autoplay may change it)
    var _i = 0; // segment
    var _t = 0.0; // px along it

    var standing = false; // autoplay: stands still (fixes at the same place, speed 0)

    function step() as Void {
        var a = app();
        if (standing) {
            if (a.fix != null) {
                a.setFix(a.fix.x, a.fix.y, 0.0, 4);
            }
            return;
        }
        var r = a.route;
        if (r.size() < 2) {
            a.demo = null;
            return;
        }
        var left = speed / Geo.metresPerPx(r.ys[_i]);
        var dx = 0.0;
        var dy = 0.0;
        var len = 0.0;
        while (true) {
            if (_i >= r.size() - 1) {
                _i = 0;
                _t = 0.0;
            }
            dx = (r.xs[_i + 1] - r.xs[_i]).toFloat();
            dy = (r.ys[_i + 1] - r.ys[_i]).toFloat();
            len = Math.sqrt(dx * dx + dy * dy);
            if (_t + left <= len) {
                _t += left;
                break;
            }
            left -= len - _t;
            _t = 0.0;
            _i++;
        }
        var f = len > 0 ? _t / len : 0.0;
        a.setFix((r.xs[_i] + dx * f).toNumber(), (r.ys[_i] + dy * f).toNumber(), speed, 4);
    }
}

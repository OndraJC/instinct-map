import Toybox.Lang;
import Toybox.WatchUi;

// Buttons, as on Garmin's own activities:
//   START   Run/Walk: start the activity / stop it (pause menu)
//           in pan mode: next mode (Run/Walk: zoom, pan <>, pan ^v; Map adds "map only")
//   BACK    nothing while recording (leaving the app would end the activity), the pause menu while
//           paused, else exit to the watch face; in pan mode: leave it
//   UP/DOWN Run/Walk: map / data page
//           in pan mode: zoom in/out, pan left/right, pan up/down, nothing (map only)
//   MENU    (hold UP) menu: Pan / Zoom (Run/Walk), route and arrow on/off (Map), rotate map on/off, check route
// Map mode is always in pan mode, starting at "map only" (following the position): there UP/DOWN zoom,
// BACK first re-centres a panned map, then leaves the app.
class MainDelegate extends WatchUi.BehaviorDelegate {
    var view;

    function initialize(v) {
        BehaviorDelegate.initialize();
        view = v;
    }

    function onSelect() {
        if (view.mode != MODE_OFF) {
            view.nextMode();
            return true;
        }
        var a = app();
        var rec = a.recorder;
        if (rec.isRecording()) {
            rec.stop();
            pushPauseMenu();
        } else if (rec.hasSession()) {
            pushPauseMenu();
        } else {
            a.track.clear();
            rec.start();
            view.toast(a.actName() + " started");
        }
        return true;
    }

    function onBack() {
        if (app().act == ACT_MAP) {
            if (view.mode == MODE_VIEW && view.follow) {
                return false; // leaves the app
            }
            view.exitPan();
            return true;
        }
        if (view.mode != MODE_OFF) {
            view.exitPan();
            return true;
        }
        var rec = app().recorder;
        if (rec.isRecording()) {
            return true; // no lap; the app (and so the activity) stays
        }
        if (rec.hasSession()) {
            pushPauseMenu();
            return true;
        }
        return false; // leaves the app
    }

    function onPreviousPage() {
        return upDown(-1);
    }

    function onNextPage() {
        return upDown(1);
    }

    function upDown(dir as Number) as Boolean {
        if (app().act == ACT_MAP && view.mode == MODE_VIEW) {
            view.setZoom(view.zoom - dir);
        } else if (view.mode != MODE_OFF) {
            view.panAction(dir);
        } else {
            view.flipPage(dir);
        }
        return true;
    }

    function onMenu() {
        var a = app();
        var m = new WatchUi.Menu2({:title => "Map"});
        if (a.act != ACT_MAP) {
            addMenuItem(m, "Pan / Zoom", null, :pan); // Map mode is always in it
        } else {
            addMenuItem(m, "Route", a.showRoute ? "shown" : "hidden", :showRoute);
            addMenuItem(m, "Position arrow", a.showArrow ? "shown" : "hidden", :showArrow);
        }
        addMenuItem(m, "Rotate map", a.rotate ? "on" : "off (north up)", :rotate);
        addMenuItem(m, "Check route", a.route.size() > 0 ? a.route.name : "no route", :route);
        addDebugItems(m);
        WatchUi.pushView(m, new MenuDelegate(), WatchUi.SLIDE_UP);
        return true;
    }

    function pushPauseMenu() as Void {
        quietFor(PAUSE_QUIET_MS);
        var m = new WatchUi.Menu2({:title => "Paused"});
        addMenuItem(m, "Resume", null, :resume);
        addMenuItem(m, "Save", null, :save);
        addMenuItem(m, "Discard", null, :discard);
        WatchUi.pushView(m, new MenuDelegate(), WatchUi.SLIDE_UP);
    }
}

// All the app's menus: the mode at start (Run, Walk, Bike or Map; BACK leaves the app), the map menu, the pause
// menu and Discard?. One delegate for them all (each class costs memory); the items' ids tell them apart.
class MenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item) {
        var id = item.getId();
        var a = app();
        var view = a.view;
        var rec = a.recorder;
        if (id instanceof Number) {
            a.begin(id); // the mode menu: ACT_*
        } else if (id == :pan) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            view.enterPan();
        } else if (id == :showRoute) {
            a.toggleRoute();
            item.setSubLabel(a.showRoute ? "shown" : "hidden");
            WatchUi.requestUpdate();
        } else if (id == :showArrow) {
            a.toggleArrow();
            item.setSubLabel(a.showArrow ? "shown" : "hidden");
            WatchUi.requestUpdate();
        } else if (id == :rotate) {
            a.toggleRotate();
            item.setSubLabel(a.rotate ? "on" : "off (north up)");
            WatchUi.requestUpdate();
        } else if (id == :route) {
            a.route.check();
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            view.toast("Checking route");
        } else if (id == :resume) {
            rec.start();
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            view.toast("Resumed");
        } else if (id == :save) {
            var summary = new SummaryView(); // read before the session is gone
            var ok = rec.save();
            a.track.clear();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            if (ok) {
                WatchUi.pushView(summary, new SummaryDelegate(), WatchUi.SLIDE_UP);
            } else {
                view.toast("Not saved");
            }
        } else if (id == :discard) {
            var m = new WatchUi.Menu2({:title => "Discard?"});
            addMenuItem(m, "No", null, :no);
            addMenuItem(m, "Discard", null, :yes);
            WatchUi.pushView(m, new MenuDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :yes) {
            rec.discard();
            a.track.clear();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE); // this menu
            WatchUi.popView(WatchUi.SLIDE_DOWN); // the pause menu
            view.toast("Discarded");
        } else if (id == :no) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        } else {
            onDebugItem(id, item);
        }
    }
}

function addMenuItem(m, label as String, sub, id) as Void {
    m.addItem(new WatchUi.MenuItem(label, sub, id, null));
}

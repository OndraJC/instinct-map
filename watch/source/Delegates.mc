import Toybox.Lang;
import Toybox.WatchUi;

// The mode menu at start: Run, Walk or Map. BACK leaves the app.
class ModeMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item) {
        app().begin(item.getId());
    }
}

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
            m.addItem(new WatchUi.MenuItem("Pan / Zoom", null, :pan, null)); // Map mode is always in it
        } else {
            m.addItem(new WatchUi.MenuItem("Route", a.showRoute ? "shown" : "hidden", :showRoute, null));
            m.addItem(new WatchUi.MenuItem("Position arrow", a.showArrow ? "shown" : "hidden", :showArrow, null));
        }
        m.addItem(new WatchUi.MenuItem("Rotate map", a.rotate ? "on" : "off (north up)", :rotate, null));
        m.addItem(new WatchUi.MenuItem("Check route", a.route.size() > 0 ? a.route.name : "no route", :route, null));
        addDebugItems(m);
        WatchUi.pushView(m, new MainMenuDelegate(view), WatchUi.SLIDE_UP);
        return true;
    }

    function pushPauseMenu() as Void {
        var m = new WatchUi.Menu2({:title => "Paused"});
        m.addItem(new WatchUi.MenuItem("Resume", null, :resume, null));
        m.addItem(new WatchUi.MenuItem("Save", null, :save, null));
        m.addItem(new WatchUi.MenuItem("Discard", null, :discard, null));
        WatchUi.pushView(m, new PauseMenuDelegate(view), WatchUi.SLIDE_UP);
    }
}

class MainMenuDelegate extends WatchUi.Menu2InputDelegate {
    var view;

    function initialize(v) {
        Menu2InputDelegate.initialize();
        view = v;
    }

    function onSelect(item) {
        var id = item.getId();
        if (id == :pan) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            view.enterPan();
        } else if (id == :showRoute) {
            app().toggleRoute();
            item.setSubLabel(app().showRoute ? "shown" : "hidden");
            WatchUi.requestUpdate();
        } else if (id == :showArrow) {
            app().toggleArrow();
            item.setSubLabel(app().showArrow ? "shown" : "hidden");
            WatchUi.requestUpdate();
        } else if (id == :rotate) {
            app().toggleRotate();
            item.setSubLabel(app().rotate ? "on" : "off (north up)");
            WatchUi.requestUpdate();
        } else if (id == :route) {
            app().route.check();
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            view.toast("Checking route");
        } else {
            onDebugItem(id, item);
        }
    }
}

class PauseMenuDelegate extends WatchUi.Menu2InputDelegate {
    var view;

    function initialize(v) {
        Menu2InputDelegate.initialize();
        view = v;
    }

    function onSelect(item) {
        var id = item.getId();
        var rec = app().recorder;
        if (id == :resume) {
            rec.start();
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            view.toast("Resumed");
        } else if (id == :save) {
            var summary = new Summary(); // read before the session is gone
            var ok = rec.save();
            app().track.clear();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            if (ok) {
                WatchUi.pushView(new SummaryView(summary), new SummaryDelegate(), WatchUi.SLIDE_UP);
            } else {
                view.toast("Not saved");
            }
        } else if (id == :discard) {
            var m = new WatchUi.Menu2({:title => "Discard?"});
            m.addItem(new WatchUi.MenuItem("No", null, :no, null));
            m.addItem(new WatchUi.MenuItem("Discard", null, :yes, null));
            WatchUi.pushView(m, new DiscardMenuDelegate(view), WatchUi.SLIDE_LEFT);
        }
    }
}

class DiscardMenuDelegate extends WatchUi.Menu2InputDelegate {
    var view;

    function initialize(v) {
        Menu2InputDelegate.initialize();
        view = v;
    }

    function onSelect(item) {
        if (item.getId() == :yes) {
            app().recorder.discard();
            app().track.clear();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE); // this menu
            WatchUi.popView(WatchUi.SLIDE_DOWN); // the pause menu
            view.toast("Discarded");
        } else {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        }
    }
}

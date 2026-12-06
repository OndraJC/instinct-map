import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// What is shown after Save, read from the activity before the session is saved.
class Summary {
    var name as String;
    var seconds as Number = 0;
    var metres as Float = 0.0;
    var avgHr = null;
    var bike as Boolean = false; // average speed instead of pace

    function initialize() {
        name = app().actName();
        bike = app().act == ACT_BIKE;
        var info = Activity.getActivityInfo();
        if (info != null) {
            seconds = info.timerTime != null ? info.timerTime / 1000 : 0;
            metres = info.elapsedDistance != null ? info.elapsedDistance.toFloat() : 0.0;
            avgHr = info.averageHeartRate;
        }
    }
}

class SummaryView extends WatchUi.View {
    const DY = 6; // px all texts sit lower than on the data page
    var _s;

    function initialize(s) {
        View.initialize();
        _s = s;
    }

    // Laid out like the data page and inside the display's shape: the check mark in the black disc of the
    // sub-window, the activity and its total time top left, then a grid without lines below the sub-window's
    // cutout (the display reaches down to y 74 under it) and clear of the bottom corners. The texts sit DY lower
    // than on the data page, clear of the display's top edge.
    function onUpdate(dc) {
        var s = summaryOverride(_s); // autoplay: sample values
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_WHITE);
        dc.clear();
        var c = Graphics.TEXT_JUSTIFY_CENTER;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(64, DY, Graphics.FONT_XTINY, s.name.toUpper() + " TIME", c);
        drawLeftValue(dc, fmtTime(s.seconds), DY);
        stat(dc, 46, 70 + DY, "DISTANCE", (s.metres / 1000.0).format("%.2f"));
        if (s.bike) {
            // km/h over the timer time, as the watch's own cycling summary
            stat(dc, 130, 70 + DY, "AVG SPD", s.seconds > 0 ? (s.metres * 3.6 / s.seconds).format("%.1f") : "--");
        } else {
            var pace = s.metres > 10 ? fmtTime((s.seconds * 1000.0 / s.metres).toNumber()) : "--:--";
            stat(dc, 130, 70 + DY, "AVG PACE", pace);
        }
        stat(dc, 88, 116 + DY, "AVG HR", s.avgHr != null ? s.avgHr.toString() : "--");
        check(dc);
    }

    // label (caps from y + 6) over its value (digits from y + 23)
    function stat(dc, x as Number, y as Number, label as String, value as String) as Void {
        dc.drawText(x, y, Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(x, y + 15, Graphics.FONT_NUMBER_MILD, value, Graphics.TEXT_JUSTIFY_CENTER);
    }

    // the sub-window: a white check mark in the data page's black disc
    function check(dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(144, 30, 40);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(144, 30, 38);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var x = 144;
        var y = 31;
        dc.setPenWidth(6);
        dc.drawLine(x - 14, y + 1, x - 4, y + 11);
        dc.drawLine(x - 4, y + 11, x + 14, y - 10);
        dc.setPenWidth(1);
    }
}

// any button: back to the map
class SummaryDelegate extends WatchUi.BehaviorDelegate {
    function initialize() {
        BehaviorDelegate.initialize();
    }

    function onSelect() {
        return close();
    }

    function onBack() {
        return close();
    }

    function close() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }
}

function fmtTime(sec as Number) as String {
    var h = sec / 3600;
    var m = (sec / 60) % 60;
    var s = sec % 60;
    return h > 0 ? h + ":" + m.format("%02d") + ":" + s.format("%02d") : m + ":" + s.format("%02d");
}

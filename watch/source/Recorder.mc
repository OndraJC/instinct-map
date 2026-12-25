import Toybox.ActivityRecording;
import Toybox.Attention;
import Toybox.Lang;

// The activity: one FIT session, run, walk or bike ride (the app mode chosen at start).
class Recorder {
    var _session = null;

    function hasSession() as Boolean {
        return _session != null;
    }

    function isRecording() as Boolean {
        return _session != null && _session.isRecording();
    }

    function start() as Void {
        if (_session == null) {
            var a = app();
            _session = ActivityRecording.createSession({
                :name => a.actName(),
                :sport => a.act == ACT_WALK ? ActivityRecording.SPORT_WALKING :
                    (a.act == ACT_BIKE ? ActivityRecording.SPORT_CYCLING : ActivityRecording.SPORT_RUNNING),
            });
        }
        _session.start();
        quietUntil = null;
        buzz(2);
    }

    function stop() as Void {
        if (isRecording()) {
            _session.stop();
            buzz(1);
        }
    }

    function save() as Boolean {
        if (_session == null) {
            return false;
        }
        quietFor(SAVE_QUIET_MS);
        _session.stop();
        var ok = _session.save();
        _session = null;
        return ok;
    }

    function discard() as Void {
        if (_session != null) {
            _session.stop();
            _session.discard();
            _session = null;
        }
    }

    function buzz(n as Number) as Void {
        if (Attention has :vibrate) {
            var v = [];
            for (var i = 0; i < n; i++) {
                v.add(new Attention.VibeProfile(80, 150));
                v.add(new Attention.VibeProfile(0, 100));
            }
            Attention.vibrate(v);
        }
    }
}

import Toybox.Lang;
import Toybox.Math;

// Web Mercator in pixels at zoom WORLD_Z.
module Geo {
    const WORLD = 268435456.0d; // 256 << WORLD_Z
    const EARTH = 40075016.686d; // equator, metres

    // [x, y] Numbers for latitude / longitude in degrees
    function project(lat as Double, lon as Double) as Array<Number> {
        var x = (lon + 180.0d) / 360.0d * WORLD;
        var s = Math.sin(lat * Math.PI / 180.0d);
        var y = (0.5d - Math.ln((1.0d + s) / (1.0d - s)) / (4.0d * Math.PI)) * WORLD;
        return [x.toNumber(), y.toNumber()];
    }

    // latitude in radians of a world y
    function latitude(y as Number) as Double {
        var n = Math.PI - 2.0d * Math.PI * y / WORLD;
        return Math.atan(0.5d * (Math.pow(Math.E, n) - Math.pow(Math.E, -n)));
    }

    // real metres per world pixel at a world y
    function metresPerPx(y as Number) as Double {
        return EARTH * Math.cos(latitude(y)) / WORLD;
    }
}

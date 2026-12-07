import Toybox.Lang;

// Backend: API_BASE and API_HEADERS come from source-local/Backend.mc (tile-origin/run.sh on this PC, or the
// Android companion android/ on the watch: build.sh -m), or with
// build.sh -c from a file generated in a temp dir (INSTINCT_API_BASE and the Access service token).

// Map tiles: TILE x TILE px on the Web Mercator pixel grid of each zoom (must match TILE in tile-origin/server.py).
const TILE = 128;
const TILE_CACHE = 12; // tiles kept in memory, ~2.1 KB each (1 bit per pixel)
const TILE_REQUESTS = 2; // tile downloads in flight at once
const RESPONSE_MEMORY = 14000; // free app memory needed to start a tile download (-403 below that)
const STORAGE_MEMORY = 10000; // free app memory made before Prefetch deletes a tile in Storage, and before it
// writes one plus 4 B per character of the tile (the simulator ran out of memory there at 6.8 KB free, and
// writing a tile at over 10 KB)
// drawText() puts this font's glyph row 1 px below y (measured in the simulator)
const ROW_DY = -1;
// tiles cut on the server into this many strings (f=c): a line break of the map font moves 5 px down
const CUT_N = 5;

const ZOOM_MIN = 11;
const ZOOM_MAX = 17;
const ZOOM_DEFAULT = 15;

// Positions are Web Mercator pixels at zoom WORLD_Z (2^28 wide, fits a Number); at zoom z: x >> (WORLD_Z - z).
const WORLD_Z = 20;

// Screen (Instinct 2: 176 x 176, the round sub-window at the top right)
const SCREEN = 176;
const CENTER = 88;
const TOP_X = 68; // centre of the text left of the sub-window
const PAN_STEP = 44; // px per press in pan mode
const SCALE_MS = 3000; // the scale bar shows this long after a zoom change

// Route up: the position counts as on the route within ROUTE_UP_MAX_M; the segment after the
// last match is kept while it is within ROUTE_UP_NEAR_M
const ROUTE_UP_MAX_M = 1000;
const ROUTE_UP_NEAR_M = 60;
// segments this close to the nearest count as equal (there and back on one path): the way of travel decides
const ROUTE_TIE_M = 10;
// ...and the position is drawn 70% down the screen, more of the route ahead in view (the datafield's
// centerUserOffsetY 0.7)
const ROUTE_UP_Y = 123;
// a rotated tile failed with the server down: north up, the rotated tiles tried again after this long
const ROT_RETRY_MS = 300000;

const TRACK_MAX = 300; // breadcrumb points kept; halved when full
const TRACK_STEP_M = 8; // a new breadcrumb point after this many metres

// route-up steps asked of the server: 8 of 45 degrees (fewer turns of the map) or 16 of 22.5 (autoplay may change it)
var rotSteps as Number = 8;

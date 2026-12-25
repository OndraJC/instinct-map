import Toybox.Lang;

// Backend: API_BASE and API_HEADERS come from source-local/Backend.mc (android/build.sh -d on this PC, or the phone
// companion android/ on the watch: build.sh -m).

// Map tiles: TILE x TILE px on the Web Mercator pixel grid of each zoom (must match TILE in Tiles.kt).
const TILE = 128;
const TILE_CACHE = 12; // tiles kept in memory, ~2.1 KB each (1 bit per pixel)
const TILE_REQUESTS = 2; // tile downloads in flight at once
const RESPONSE_MEMORY = 10500; // free app memory needed to start a tile download (-403 when too little)
const STORAGE_MEMORY = 6000; // free app memory made before Prefetch deletes a tile in Storage, and before it
// writes one plus 2 B per character of the tile (1 B of text each, mostly)
const BITMAP_MEMORY = 2500; // a tile's bitmap with its keys
const DRAW_MEMORY = 9000; // free app memory made before a tile is read from Storage and drawn into its bitmap
// drawText() puts this font's glyph row 1 px below y (measured in the simulator)
const ROW_DY = -1;
// a tile is this many strings (f=k, CellCode.kt) of rows of cells CELL_H px high: a line break of the map
// font moves 6 px down, so string c drawn from row c on paints every CUT_N-th row of cells
const CUT_N = 2;
const CELL_H = 3;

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
// at a turn the map stays as it is until every tile of the turned screen is on the watch, at most this long
const TURN_HOLD_MS = 6000;
// ...the screen of a turn less than this far ahead is drawn in advance into one bitmap of NEXT x NEXT_H px
// (TileCache.prepare), NEXT_AHEAD px of them above the screen
const TURN_NEAR_M = 150;
const NEXT = 192;
const NEXT_H = 200;
const NEXT_AHEAD = 20;
const NEXT_MEMORY = 5000; // that bitmap
const TEXT_MEMORY = 6500; // free app memory to read a tile from Storage and draw it into a bitmap there already

// The watch sends a saved activity to the phone at once, over the Bluetooth link the map uses; with requests in the way
// it may report "Failed" (the activity itself is saved). So none are started this long after Save...
const SAVE_QUIET_MS = 60000;
// ...and after the pause menu opens, for those under way to end before Save
const PAUSE_QUIET_MS = 10000;

const TRACK_MAX = 300; // breadcrumb points kept; halved when full
const TRACK_STEP_M = 8; // a new breadcrumb point after this many metres

// route-up steps asked of the server: 8 of 45 degrees (fewer turns of the map) or 16 of 22.5 (autoplay may change it)
var rotSteps as Number = 8;

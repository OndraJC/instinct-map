# Instinct Map (Instinct 2 watch app)

**Needs a server**: either the Android companion on your phone ([../android](../android/README.md), `build.sh -m`;
alpha) or a deployed cloud backend ([../docs/infrastructure.md](../docs/infrastructure.md),
`build.sh -c`). The watch has nothing to show without one of them. Early stage, for testing only.

A standalone Connect IQ **watch app** for the Instinct 2: records a run, walk or bike ride, shows a 1-bit map with the
active route from the backend (north up, or near the route turned so the route ahead points up), and
pans/zooms like Garmin's own non-touch watches. It talks to the Worker (`../worker`, a `build.sh -c` build); the
route-up map tiles come from the tile origin (`../tile-origin`), see [../docs/infrastructure.md](../docs/infrastructure.md).
In the simulator it can also use `../tile-origin/run.sh` on the same PC as its whole backend.

Status: **early stage**, a prototype tested on one Instinct 2 with the cloud backend (walks and rides, December
2026); the Android companion works with it too (a first test). The Android variant (`-m`) also has test builds for the Instinct 2X Solar, the Instinct 3 Solar 45/50 mm and the Instinct E 45 mm
(`DEVICES=all`), run only in the simulator.

```bash
../tile-origin/run.sh                 # local backend on http://127.0.0.1:8770/ (web manager: upload GPX, pick the active route)
./build.sh -s                         # build (debug) and run in the simulator
./build.sh -a                         # autoplay: a Run mode button script, screenshots land in bin/shots/
./build.sh -a map                     # the same for Map mode (-a walk: Walk, -a bike: Bike, -a rot: the rotating map)
python3 tools/record_tour.py         # the tour in ../docs/demo.gif (build.sh -a tour; see "Recording the demo GIF")
./build.sh -r                         # release build (no demo walk)
INSTINCT_API_BASE=https://map.example.com ./build.sh -c -s   # against your deployed Worker in the simulator
INSTINCT_API_BASE=https://map.example.com \
CF_ACCESS_CLIENT_ID=... CF_ACCESS_CLIENT_SECRET=... ./build.sh -c -r   # the build for the watch
./build.sh -m -r                      # the build for the Android companion: bin/InstinctMap-phone-instinct2.prg
DEVICES=all ./build.sh -m -r          # ... plus the Instinct 2X Solar, 3 Solar and E 45 mm test builds
```

Copy `bin/InstinctMap.prg` (or the `-m` build's `bin/InstinctMap-phone-<device>.prg`) to `GARMIN/Apps` on the
watch (USB). `-c` combines with the others. With
`CF_ACCESS_CLIENT_ID` / `CF_ACCESS_CLIENT_SECRET` set (a Cloudflare Access service token) it compiles them into
the PRG, so such a PRG must not be shared. Without `-c`, `source-local/Backend.mc` points at
`http://127.0.0.1:8770` (plain HTTP works in the simulator and, on the watch, to the Android companion through Garmin
Connect).

Requirements: the Connect IQ SDK (the script reads `~/.Garmin/ConnectIQ/current-sdk.cfg`) and a developer key
(`KEY=path/to/key.der`; without it one is generated in `.keys/`).
The autoplay screenshots (`-a`) find the simulator window with `hyprctl` and grab it with `grim`, so they work
on Hyprland (Wayland) only; elsewhere replace those two lines of `build.sh`. The builds themselves don't need them.

## Modes and buttons

At start the app asks for the mode: **Run**, **Walk**, **Bike** (all three record an activity; Bike is Run with
speed in km/h instead of pace) or **Map** (just the map: no recording, no data page).

| Button | Run / Walk / Bike | Map | Pan / Zoom mode |
|---|---|---|---|
| START (GPS, top right) | start the activity; stop it → pause menu (Resume, Save, Discard) | next mode (Map is always in the cycle) | next mode: zoom → pan ◀▶ → pan ▲▼, in Map also → map only |
| BACK (bottom right) | nothing while recording (no lap; leaving the app would end the activity); pause menu while paused; watch face when idle | re-centre a panned map, then the watch face | leave Pan / Zoom, the map follows the position again |
| UP / DOWN | map ↔ data page | zoom in / out while in "map only" | zoom, pan left/right, pan up/down (hints at the buttons); nothing in "map only" |
| MENU (hold UP) | Pan / Zoom, Rotate map, Check route | Route, Position arrow, Rotate map, Check route | |

Map mode starts in "map only": the bare map following the position, nothing in the sub-window; only there do
UP / DOWN zoom without entering Pan / Zoom. Run / Walk / Bike have no "map only" in the cycle (three modes, three dots). Its route
is off and the position arrow on by default; both are remembered. Demo walk (debug builds) is in the menu.

The map page has no fields (the data page is one press away): **Run** and **Bike** keep just the heart rate in the
sub-window, the heart and number exactly where and as big as on the data page, but black in a white outline over the
map instead of in the disc (`drawHrMap`); **Walk** and **Map** show the bare map. While the timer is not running (before the start, paused)
a thick line runs along the edge of the display, as on Garmin's own activities (`BORDER` in `MapView.mc`,
traced from a simulator screenshot). Top left, only when there is something to say: "no GPS", map loading, route check ("route..", or "route 404"
on an error; long lines move left, clear of the disc). Before the first GPS fix the map is centred on the
watch's last known position if it is under an hour old, else on the phone's (the location Garmin Connect
reports with the weather, `guessPosition` in `App.mc`), else the route start, else Prague. After Save a
summary shows the total time, distance, average pace (Bike: average speed, "AVG SPD") and average heart rate (laid out like the data page: a
check mark in the disc, a grid without lines below the sub-window, clear of the corners); any button returns to
the map. Everything is drawn over the map with a white outline; in
Pan / Zoom the sub-window shows the current mode as a pictogram (magnifier, ↔, ↕) with four dots for the
cycle (three in Run / Walk / Bike), and nothing in "map only". The scale bar shows for 3 s after a zoom change; "no GPS" stays on
while there is no position or none came for 5 s. The data page follows the Instinct 2's own Walk activity screen
(`drawData` in `MapView.mc`, traced from a watch screenshot), without its page bar: heart
rate in a black disc in the sub-window (`FONT_NUMBER_MILD`), then DISTANCE, TIME OF DAY in Walk / PACE in Run / SPEED in Bike
(`FONT_NUMBER_THAI_HOT`) and TIMER. Labels in `FONT_XTINY`, distance and timer in `FONT_NUMBER_MEDIUM`; a
distance too wide for the space left of the disc moves left, then drops to `FONT_NUMBER_MILD` (123.45 still fits;
so does 1:23:45). Apart from the page bar the page matches the screenshot to the pixel. Autoplay builds show the screenshot's values (0.00, 15:17, 0:14, 51), then
the widest likely ones (123.45, 23:59 / 10:00, 1:23:45, 188) to check they fit.

## How the map gets to the watch: tiles as text

Why not images: the simulator sends `makeImageRequest` through Garmin's image service, so it never reaches
a server on this PC (a request to `127.0.0.1` returns 200/404 with no data and never arrives), and on the
watch a downloaded image costs **2 bits per pixel** although the screen has one. On the real watch Garmin's
image service never fetches from our hosts either (`../docs/measurements.md`).

Instead `makeWebRequest` (JSON, reaches localhost fine) brings a tile as `{"t": rows, "n": [row lengths]}`:
its pixel rows as strings, concatenated, written in a custom **map font** (`tools/mapfont.py`, `resources/fonts/`) and drawn with `drawText()` into a 1-bit
`BufferedBitmap`. The font is the decoder:

| Code point | Glyph |
|---|---|
| U+0100 + b | 8 px literal (bit 7 = leftmost), b = 1..254 |
| U+0200 + i | a white run of the i-th run length (advance only); U+0200 (8 px) is also a blank row |
| U+0300 + i | a black run of the i-th run length |

Run lengths 8..16, then 24, 32, … 128 (i = 0..22, `run_glyph` in `../tile-origin/fontcode.py`); a longer run is sent
as the longest of them that fits, and what is left under 8 px starts the next literal. Mostly-white map rows
compress well (runs), and the native text renderer does all the work.

The app asks for the **cut format** (`f=c`): `{"t": [5 strings]}`, string c holding rows c, c + 5, c + 10, …
joined with `"\n"`. A line break of the map font moves 5 px down, so string c drawn at y = c − 1 puts its rows in
place: 5 `drawText()` calls a tile instead of 128 with `substring()`, about 0.2 s on the watch instead of 0.48 s
(`TileCache.mc` `cutBitmap`; measurements in `../docs/measurements.md`). The Dc that draws must keep
a transparent background, or each text line's box covers the other strings' rows.

Measured in the simulator (instinct2, Connect IQ 3.4.2):

- Pixel-exact: a 176×176 test screen drawn this way matched the source 26,942 / 26,942 pixels.
- 176×176 screen: 5.6 KB JSON, 4,480 B in memory, drawn in 3 ms. A 128 px tile: ~1.8 KB JSON (OpenTopoMap,
  `lines`), ~2.1 KB in memory.
- The font: 300 glyphs, 2,472 B of app memory once loaded: ~7.6 B a glyph and ~13 B for each stretch of
  consecutive code points (hence runs numbered, not U+0200 + length). Until 13 December 2026 it had every run
  1..128 (512 glyphs, 4,112 B); the fewer runs make tiles ~4% longer (2,813 cached tiles). Checked pixel-exact on
  80 rows with every glyph (all runs in both colours and the busiest rows of the busiest cached tile).
- Font compiler quirks: glyphs must be white on transparent (black ink is ignored); a glyph without ink
  must be 0×0; `lineHeight` must be ≥ 2; a `\n` in `drawText` advances `lineHeight + 3` px, so rows are drawn
  one `drawText` each; the glyph row lands 1 px below `y` (`ROW_DY = -1`); an empty string is not drawn, so a
  blank row is sent as one white pixel.
- Text with a transparent background does not draw into a `[black, white]` *palette* bitmap; a bitmap
  without palette is 1 bpp on this device anyway and works.

Memory with the whole app running, 12 tiles cached, route of 48 points: **79 KB used of 94 KB** (debug +
autoplay build, Run mode, 4 December 2026). A tile response is parsed in app memory before the callback: with one JSON string per row
it failed with -403 (out of memory) below ~18 KB free, so the rows now come as one string plus their
lengths, and a download only starts with `RESPONSE_MEMORY` (14 KB) free, dropping least recently drawn
tiles first.

## Map and route

- Fixed zoom levels 11–17 (`Config.mc`), the backend's tile grid is 128 px on each Web Mercator zoom.
- Tiles on screen first (nearest the centre first), then the ring around the screen as far as the cache
  (12 tiles) allows; least recently drawn tiles are dropped first. Two downloads at a time. A download never
  drops a tile drawn in the last screen update or one wanted before it (`TileCache.makeRoomFor`): it waits
  instead. Without that rule the ring and the screen took each other's memory in turn, and the simulator
  fetched the same 58 tiles 9,899 times in a minute. With a 3 × 3 tile screen (9 tiles) one tile, the one
  farthest from the position, may not fit next to a download: "no map" until the map moves.
- The route: `GET /api/watch/i2/route?have=<version>`, Web Mercator pixels at zoom 20 as deltas, kept in
  Storage; the reply says when to ask again (60 s while the web manager was used in the last 15 minutes, else 20 min).
  Drawn as a 5 px black line in a white halo with white chevrons every 16 px.
- The position arrow is always an arrow: the direction of travel while moving, the compass when standing,
  with hysteresis between the two (`Heading.mc`, written by the author, not taken from BreadcrumbDataField).
  North until there is a heading.
- The breadcrumb of the current activity: a point every 8 m, at most 300 (halved when full).

## Rotating map

Menu **Rotate map**: on (default), near a route that is shown, the map turns so the route ahead points roughly
up and the position is drawn 70% down the screen (`ROUTE_UP_Y`, as the datafield) so more of what is ahead is
in view. Without a route, off it (> 1 km), with the route hidden (Map) or with the menu off: the classic map,
north up, the position in the middle. The turn never comes from the compass (too slow on the Instinct) nor
from the movement: only from the route, so all of it is worked out on the server in advance.

- **Plan** (server, once per route: `../tile-origin/rotation.py`, `../worker/src/instinct/rotation.ts`, identical):
  16 rotations of 22.5° (`ROT_N`), or 8 of 45° when the watch asks for `rn=8` (the app does since 6 December
  2026, `rotSteps` in `Config.mc`: half the turns of the map). Dynamic programming over the route segments picks one rotation per segment,
  minimising `metres × (misalignment / 45°)²` plus `SWITCH_M` (800 m) per turn: a corner turns the map once,
  at the corner; wiggles and short detours (a 300 m leg at 90°) do not. Test routes: 0–2 turns on 2.6–6.5 km,
  6 on the 7 km Bled loop.
- **Ramps** (server, `with_ramps` / `withRamps`): a turn is not one jump but the steps between, centred on the
  turn's point, 20 m per step and at most 120 m (`RAMP_*`), at most half the way to the turns before and after:
  a 90° corner turns one step 30 m and 10 m before it and 10 m and 30 m after. Each step gets a route point of
  its own (added on the segment, collinear), so the plan says just "from point i on, rotation r". The Bled
  loop: 186 points + 29 added, 33 plan entries. The route reply carries `"rn": 16` and `"rr": [point index,
  rotation, ...]`; the watch sends the `rn` it holds, and a plan of other steps makes the server send the
  route again.
- **Size**: at most 300 points including the added ones (`instinctRoute` / `watch_points`): a route whose ramp
  points do not fit is simplified more, down to 150 points; with very many turns even then (e.g. 80 sharp
  turns in 160 km) it is sent without ramps and the map turns at once at each turn. The 64 km test loop:
  232 + 58 = 290 points.
- **Watch** (`App.updateRotation`, once a second): finds the route segment of the position and takes its
  rotation from the plan; nothing else to compute. The segment search starts after the last match, so an
  out-and-back route follows the way it has been walked; segments within 10 m of the nearest count as equal and
  the nearest of them going the way of travel wins (`ROUTE_TIE_M`), also in the search over the whole route when the match
  is lost (the start, back from > 1 km off the route, a GPS jump > 60 m). `MapView` draws the map, route, breadcrumb and both
  arrows through one transform (`scrX`/`scrY`; the position arrow is the heading minus the map's angle, the
  small filled north arrow at the bottom right shows the angle); entering pan mode keeps the map where it is;
  pan buttons move along the screen's axes; a panned map keeps its turn.
- **Tiles**: each rotation has its own tile grid (frame `u = x cos θ + y sin θ`, `v = −x sin θ + y cos θ`), so
  the watch still draws tiles axis-aligned. `GET /api/watch/i2/tile?...&r=&rn=`; the tile origin turns the
  colour source (bicubic) before the 1-bit conversion; the Worker forwards and caches (`-rotN.r` keys) but does
  not turn tiles itself. `warm.py` warms each stretch on its rotation's grid, both rotations around each step
  (the Bled loop: ~1,000 tiles at zoom 12–17).
- **Fallback**: a rotated tile answered 503 (the Worker without the tile origin; a slow tile is 504, retried)
  switches to the classic north-up map for 5 minutes (`ROT_RETRY_MS`, toast "North up for now"); north-up
  tiles the Worker still makes itself.
- Labels are turned with the map (OpenTopoMap is a picture): upside down when heading south.
- Every step is a new tile grid: 4–6 new tiles on screen, loaded nearest the position first; the rest of the
  screen is white until they arrive. In the simulator (a tile in ~10 ms) every step was in place within a
  second at 4 m/s (one run over a 135° bend and a turnaround); on
  the watch about 1.3 s a tile over Bluetooth, two at a time (`../docs/measurements.md`).
- **Prefetch** (`Prefetch.mc`): the next 30 tiles along the route (`pfTiles`) are kept in Storage, so they
  draw from Storage (about 0.3 s a tile) instead of waiting for Bluetooth. The watch walks the route from the
  position on, a point every 64 screen px (`PF_STEP`) and at each route point, takes the screen there on the
  rotation the plan has for that point, and lists the tiles not in memory, nearest first: the next rows ahead on
  a straight stretch, the whole screen of the new rotation's grid before a turn. They are downloaded while
  nothing on screen is missing, before the ring around the screen, and kept as the tile response under
  `"p" + key`. The list is made again every 64 px; a stored tile of this zoom no longer on it is deleted. Tiles
  of another zoom stay until the room is needed (at most 40 in all, `PF_MAX`), so a look at another zoom and
  back keeps them. No list from the server: the route and its plan are all it takes. Only on the route-up map.
- **Watchdog**: Connect IQ stops an app whose one screen update or tick executes too many instructions
  ("Code Executed Too Long"). Drawing every route and breadcrumb point (290 + up to 300) tripped it, so only
  points within a box around the screen are transformed (`MapView.nearBox`, a few compares per point), the
  route's chevrons are spread per segment, and the whole-route search skips far segments unmeasured
  (`App.farOff`).
- Simulator: `build.sh -a show`, `-a rot` (turns, rotation off, panning, the server-down fallback), `-a map`
  (north up, route hidden), `-a ride`, `-a trip`. The ride/trip/show scripts were written for test routes that are
  not in the repository (`AutoPlay.mc` names them and the route points they expect): load a route of your own and
  adjust the point numbers. `AP_MAX_S=1500 build.sh -a trip` on a 64 km bike route at 50 m/s: free memory stayed
  10.9–15 KB with 7–8 tiles the whole way. `AP_MAX_S` is the longest an autoplay run may take (default 120 s).
- History: the first version jumped 45° at each turn (8 steps). A 16-step version with the ramp and step-by-step
  turning on the watch added 3.8 KB of code; this one is 0.9 KB more than the 8-step one.

## Recording the demo GIF

`../docs/demo.gif` is `build.sh -a tour` (`AutoPlay.mc`) run and recorded by `tools/record_tour.py`, with the
local backend (`tile-origin/run.sh`) and a route of your own active (the GIF: a 62 km loop Bled - Bohinj - Bled;
another route with a gentle bend needs the tour's `seg` line changed). The tour's buttons are pressed in the simulator itself, so the menus move as
on the watch: the script prints `key <button>`, and `record_tour.py` sends that key to the simulator window
(`hyprctl`). The menu (a hold of UP) is opened by the script. The watch region of the simulator window is grabbed
with `grim` about every 80 ms, and the frames are joined with their real timing (ffmpeg), each pressed button
marked. The tour makes the simulator as slow as the watch:
- each tile request waits 1.3 s, two at a time (`bt 1300`, as measured over Bluetooth);
- each tile from Storage waits 0.4 s (`store 400`).

In the GIF the screen is complete 2.5 s after the map turns at the bend: prefetch had the tiles past it in
Storage. Before recording, the tiles of that stretch were fetched once through the local backend, so that a
slow OpenTopoMap (a source tile timed out after 20 s in one test run) does not hold up the recording.

The autoplay test code takes 12.7 KB of app memory (free at start: release 40.3 KB, debug 36.0 KB, autoplay
27.6 KB). The simulator would therefore be short of memory where the watch is not. For the recording, the
simulator's Instinct 2 had 13,000 B more for watch apps (`memoryLimit` of `watchApp` in
`~/.Garmin/ConnectIQ/Devices/instinct2/compiler.json`, 98304 → 111304, restored afterwards).

## Code size

The app's code and data are loaded into the same 94 KB as everything else: a byte less in the release PRG is a
byte more free memory (removing Map mode: PRG −1,232 B, used memory in Run −1,240 B, simulator, 13 December
2026). The compiler already optimizes at its highest level by default (`-O 2`; `-O 3`, `z`, `p` change nothing).
What things cost in a release build for the Instinct 2 (measured in a test project):

| | bytes |
|---|---|
| a number or constant in an expression | 5 (a local variable: 2; a member or global: ~8) |
| an array literal, also a `const [...]b` | ~13 per element, as code that builds it at start |
| `dc.setColor(c, Graphics.COLOR_TRANSPARENT)` | 22 (a helper function saves only ~3 a call) |
| a function | ~3 code + ~9 data; a class ~50 |
| a call to a global function with an empty body | 0: the compiler drops it and its calls (not one that returns a value) |
| `new WatchUi.MenuItem(...)` + `addItem` | ~30 (`addMenuItem` in `Delegates.mc` saves ~20 a call) |

So byte tables are base64 strings decoded once (`bytes()` in `MapView.mc`, called in `MapView.initialize`: the
app crashed at start in the simulator while a `const` called it), repeated drawing goes through one loop or helper, all menus share one delegate, and the
autoplay hooks the release build does not need are empty global functions. These rules took the release PRG from
48,268 to 44,620 bytes, and the smaller map font (above) the loaded font from 4,112 to 2,472: with no tiles
loaded, the Run autoplay script stood at 70,512 B used where it had 75,456 B (13 December 2026).

## Not done yet / open

- Battery use not measured.
- Route alerts (off-route, turns); distance to go.
- The Instinct 2 has no rotation API: the rotating map uses server-rendered tiles.
- Prefetch with 8 rotation steps and 30 tiles worked well on a walk. The follow-ups are in this version but not
  yet tested on the watch: prefetch freeing memory itself, no ring of tiles around the screen on the route-up map,
  tiles from Storage not waiting for a download slot, and the out-of-memory and watchdog fixes found in the
  simulator. See `../docs/measurements.md`.

## Licence

CC BY-NC-SA 4.0, like the whole repository (`../LICENSE`). Inspired by Paul Johnston's BreadcrumbDataField; this
app contains no code from it.

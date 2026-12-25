# How it works, and why it is built this way

The Garmin Instinct 2 has a 176 × 176 px, 1-bit display, 94 KB of memory for a Connect IQ app, 128 KB of
Storage, and Connect IQ 3.4. It has no built-in maps. This project gives it a map that follows a GPX route, and
near the route the map turns so that the route ahead points up, like a bike computer. Everything here is shaped
by those limits. The numbers behind each decision are in [measurements.md](measurements.md).

## The parts

Everything the watch needs (the active route, its rotation plan, the converted tiles) comes from the app on your
phone, on 127.0.0.1, which the watch reaches through Garmin Connect like any web address. There is no other server.

```
Instinct 2 ──Bluetooth── Garmin Connect ──HTTP 127.0.0.1── Instinct Map app ──HTTPS── OpenTopoMap (source tiles)
                                                                              └────── brouter.de (path data)
```

- **`watch/`**: the Connect IQ app. It records Run, Walk or Bike activities, or shows only the map. It draws the
  map, the route, the breadcrumb and a data page.
- **`android/`**: the phone app. It keeps and plans the routes, turns OpenTopoMap tiles into 1-bit tiles in the
  watch's text format, north up or turned, keeps them on the phone, and pre-loads the map along the active route so
  it works without a signal.

## Tiles as text in a custom font

The map on the watch is text. The phone cuts each 1-bit tile into cells of 2 x 3 px and writes them as characters of
a font made for it (`CellCode.kt`); the watch only draws that text. These are all 150 glyphs of the font
(the runs drawn at a smaller scale):

![The 150 glyphs of the map font: 64 cell patterns, 32 frequent pairs, 27 runs of black cells and 27 runs of blank cells](font-glyphs.png)

A real tile at Lake Bled, taken apart into its characters. The two-digit labels are the codes of characters that can't be
printed; a blank rest of a row needs no character at all:

![A map tile as the watch shows it, the same tile with its characters coloured by kind, and a piece of one row enlarged with its characters](tile-as-text.png)

*Map data © OpenStreetMap contributors, SRTM; map style © OpenTopoMap (CC-BY-SA). Both pictures are made by
`watch/tools/font_pictures.py`.*

This **cells format** and its numbers are in [tile-formats.md](tile-formats.md). The rest of this section and the next one
describe the row format it grew from, and why a font is the decoder.

A map tile has to reach the watch over `makeWebRequest` (JSON) and end up as a bitmap. Connect IQ 3.4 makes that
hard:

- **No API makes a bitmap from bytes.** Setting pixels one by one (`drawPoint`) trips the watchdog ("Code
  Executed Too Long") after 1–3 thousand pixels, and a 128 px tile has 16,384.
- **Images (`makeImageRequest`) don't work for this.** We tried: a ready image draws in 10–17 ms, but takes 2 bits per
  pixel, about twice the memory of a drawn tile. And the request goes through Garmin's cloud image service, which
  can't reach the phone's 127.0.0.1. It didn't fetch from the test servers we had at the time either, only from some
  public sites ([measurements](measurements.md#images-imgprobe-dropped)).
- **The text renderer is fast native code.** `drawText()` with a custom bitmap font draws thousands of glyphs
  in one call.

So the **font is the decoder**. `watch/tools/mapfont.py` generates a map font of 300 glyphs, each 1 px tall:

| Code point | Glyph |
|---|---|
| U+0100 + b | 8 pixels, the bits of b (bit 7 = leftmost), b = 1..254 |
| U+0200 + i | a white run of the i-th run length (the glyph has no ink, only an advance) |
| U+0300 + i | a black run of the i-th run length |

The run lengths are 8..16 px, then 24, 32, … 128 (i = 0..22). A longer run is sent as the longest of them that
fits, and what is left under 8 px starts the next literal. The font sits in the watch app's memory: each glyph
costs ~7.6 B and each stretch of consecutive code points ~13 B, so the runs are numbered without gaps. With these
23 run lengths it takes 2,472 B; an earlier version with every run 1..128 (512 glyphs) took 4,112 B, for tiles
only ~4% shorter.

The server writes each pixel row of a tile as a string of these characters (`FontCode.kt`).
Maps are mostly white, so runs make rows short: a 128 px tile is about 1.8 KB of JSON. The watch draws the
strings with `drawText()` into a 1-bit `BufferedBitmap` and then draws that bitmap like any other. It matches the
source pixel for pixel.

Font compiler quirks found along the way:
- Glyphs must be white on transparent; black ink is ignored.
- A glyph without ink must be 0 × 0.
- `lineHeight` must be at least 2.
- The glyph row lands 1 px below `y` (`ROW_DY = -1`).
- An empty string is not drawn, so a blank row is sent as one white run (U+0200, 8 px).
- The `Dc` that draws must use `setColor(BLACK, TRANSPARENT)`. With an opaque background each text line's box is
  filled, painting over neighbouring rows.

## The cut format: 5 draws per tile

The first format sent all rows as one string plus their lengths, and the watch cut out 128 substrings. That
took about 0.48 s per tile on the watch, half of it in `substring()`.

A line break in the map font moves 5 px down (`lineHeight` 2, plus 3 px the renderer adds). So the server joins
rows c, c + 5, c + 10, … with `"\n"` into string c, for c = 0…4. The watch draws string c at y = c − 1, and the
five strings interleave into the full tile. This is **5 `drawText()` calls per tile** instead of 128: about 0.2 s
on the watch, 20 % less memory, and the same download size. A request with `f=c` gets `{"t": [5 strings]}`
(`TileCache.cutBitmap`).

## The route-up map: turned on the phone, planned in advance

The Instinct 2 has no API to rotate a bitmap, and rotating 16k pixels in Monkey C trips the watchdog. Turning
tiles in 90° steps on the watch was tested and costs about 3 times as much as drawing one tile, too slow and
too crooked. So the **phone turns the map**: each rotation r of n has its own tile grid in a turned frame
(`u = x cos θ + y sin θ`, `v = −x sin θ + y cos θ`). The phone turns the colour source tiles (bicubic)
before the 1-bit conversion, so the watch still draws axis-aligned tiles.

The map's rotation never comes from the compass (too slow on the Instinct) or from the movement. It comes only
from the **route**, so it is worked out once per route on the phone (`Rotation.kt`):

- **Plan**: dynamic programming over the route's segments picks one of n rotations per segment. It minimises
  `metres × (misalignment / 45°)²` plus 800 m per turn of the map. A corner turns the map once, at the corner;
  wiggles and short detours do not turn it.
- **Steps**: the watch asks for 8 rotations of 45° (`rn=8`); without `rn` the phone plans 16 of 22.5°. 8 halves
  the number of map turns (each costs a screen of new tiles) for about 1° more average misalignment.
- **Ramps** (not used by the current app, which jumps once per turn): a turn of several steps is spread over the route, centred on the turn's point, 20 m per step and at
  most 120 m. Each step gets a route point of its own, so the plan is just "from point i on, rotation r"
  (`"rr": [i, r, …]`).
- **The watch** finds the route segment of the position once a second and takes its rotation from the plan.
  Nothing else to compute.

## Getting tiles in time: memory and prefetch

Bluetooth through the phone is the slow part: about 1.3 s per tile, two requests at a time. Every turn of the map
needs a new screen of tiles on the new rotation's grid (4–9 tiles).

**Memory** is the other limit. The app has about 13 KB free while running, with up to 12 tiles in memory, and a
response is parsed in app memory before the callback (`RESPONSE_MEMORY`, 14 KB). The cache drops least recently
drawn tiles to make room, but never a tile on screen or one wanted earlier. Without that rule the screen and the
tiles around it took each other's memory in turn: the simulator once fetched the same 58 tiles 9,899 times in a
minute.

**Prefetch** (`Prefetch.mc`) keeps the next **30 tiles along the route** in Storage (at most 40, counting other
zooms). A tile from Storage is on screen in about 0.3 s instead of 1.3 s or more over Bluetooth:

- The watch walks the route ahead of the position, a point every 64 screen px and at each route point, and takes
  the screen there **on the rotation the plan has for that point**. The tiles not in memory, nearest first, are
  the list. On a straight stretch that is the next rows ahead; before a turn it is the whole screen of the next
  rotation's grid.
- The list is remade every 64 px. Stored tiles of this zoom no longer on it are deleted. Tiles of another zoom
  stay until the room is needed, so a look at another zoom and back keeps them.
- Downloads happen only while nothing on screen is missing. To make room for a response, prefetch drops tiles
  not on screen (the ones ahead come back from Storage).
- A tile on screen that is in Storage is made at once, without waiting for one of the two download slots.
- Writing or deleting a tile in Storage takes app memory of its own, and running out of memory can't be caught.
  Prefetch makes room first (`STORAGE_MEMORY`), or tries later.
- On the route-up map the app does not fetch the ring of tiles around the screen: the tiles ahead come from
  prefetch, and those behind or to the sides would only cost Bluetooth time and memory.
- The phone sends no list: the route and its plan are all the watch needs.

## What the watch gets

- `GET /api/watch/i2/route?have=<version>&rn=8` → `{"v", "c"}` if unchanged (c = seconds to the next check: 30 s
  while the app's page is in use, else 10 min), or the route
  `{"v", "n", "p": [x0, y0, dx1, dy1, …], "rn", "rr", "c"}`. The points are Web Mercator pixels at zoom 20, then
  deltas: at most 300 points, ramp points included.
- `GET /api/watch/i2/tile?z=&x=&y=[&r=&rn=]&f=c` → `{"t": [5 strings]}`, one 128 px tile on the grid of
  rotation r (0 = north up). Zoom 11–17.

## Why not …

- **The Garmin's own maps**: the Instinct 2 has none.
- **Pre-rendered tiles on the watch**: 128 KB of Storage holds about 54 tiles, a few kilometres of one zoom.
- **Other tile sources**: possible in the converter. OpenTopoMap is free, needs no API key, and its
  contour-rich style converts well to 1 bit (`Convert.kt`, the `lines` method). Respect its
  [tile usage policy](https://wiki.openstreetmap.org/wiki/OpenTopoMap): the app's cache and its paced
  pre-load keep the load small.

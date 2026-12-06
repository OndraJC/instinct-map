# Measurements and test results

What we measured about getting map tiles onto the Instinct 2 and drawing them, on the real watch and in the
simulator, 4–6 December 2026. It explains the tile format the app uses since then,
the "cut format", and what was tried and dropped. The raw watch logs are in [`probe-logs/`](probe-logs/) (the probe apps themselves are not in this repository).

The goal: make the route-up map usable while riding, with tiles ready soon after the map turns.

## Summary

- **Drawing was the bottleneck, not only Bluetooth.** Today's format took about 0.5 s of watch CPU per tile on top
  of about 1.3–1.8 s over Bluetooth. A map turn needs 4–9 new tiles.
- **The cut format** draws a tile in about 0.2 s instead of about 0.48 s (2.4 times faster) and holds about 20% less
  memory. More tiles fit in Storage (54 instead of 45) and the download takes the same time. The app uses it since
  6 December 2026 (`f=c`, below).
- **Images (`makeImageRequest`) can't be used.** They would draw in about 10–17 ms, but Garmin's image service never
  fetches them from our hosts: every request failed, in the simulator and on the watch.
- **Turning tiles on the watch (90° steps) is not worth it.** Turning costs more than drawing, and two turned tiles
  in one callback trip the watchdog.
- **Prefetch** (since 6 December 2026): the watch keeps the next 30 tiles along the route in Storage, worked
  out from the route and its rotation plan, so the tiles of a coming turn of the map draw from Storage
  (`watch/README.md`, "Prefetch"). See "Field tests" below.
- **Rotation steps:** the app asks for 8 of 45° (the Worker plans in the steps the watch asks for; 16 of 22.5°
  without `rn`).

## The watch

Instinct 2, firmware 17.22, Connect IQ 3.4.4:
- 94 KB of app memory. InstinctMap has about 13 KB free while running; a probe app has 69–77 KB.
- 128 KB of Storage.
- 1 bit per pixel, 176 × 176.

Connect IQ 3.4 has no API that makes a bitmap from bytes, and setting pixels one by one trips the watchdog after
1–3k pixels (a tile has 16k). So a tile is text in a font made for it (`watch/tools/mapfont.py`): glyphs 1 px
tall for 8-pixel patterns and for runs of white or black. `drawText()` does the decoding natively.

## Download over Bluetooth (TileProbe)

`TPROBE.TXT`: 8 tiles at zoom 16 around Lake Bled from the Worker, phone nearby, the format of that day (`{"t", "n"}`).

| Test | Per request | Per tile overall |
|---|---|---|
| One at a time, new to the server's cache | 1753 ms (1306–2263) | 1774 ms |
| One at a time, from the server's cache | 1543 ms (1166–2287) | 1565 ms |
| 2 at once (the app) | 2344 ms | 1251 ms |
| 3 at once | 2790 ms | 986 ms |
| 2 at once, again | 2281 ms | 1219 ms |
| Turned by the server, small tiles (257 characters) | 784 ms | 806 ms |

- The server's cache saves only about 0.2 s: the time is mostly Bluetooth and the phone.
- Size matters: tiles a quarter the size took half the time. About 0.5 s is fixed per request.
- A third request at once gives about 20% more throughput, but each tile arrives later.

On the watch, in today's format:
- drawing a tile: 531 ms;
- Storage write 63 ms (about 200 ms once Storage fills up), read 74–78 ms, read and draw 610 ms;
- 62 tiles fit in Storage as `[text, row lengths]` (a 673-glyph tile), 54 as 2.3 KB byte arrays.

## Ways of drawing (DrawProbe)

`DPROBE.TXT`: 4 real tiles built into the app, from a lake tile (151 glyphs) to a dense town tile (1,774 glyphs),
ms per tile.

| Way | Average | Tiles 0 / 1 / 2 / 3 |
|---|---|---|
| `font`: today, 128 rows cut out with `substring()` and drawn | 475 | 209 / 399 / 531 / 761 |
| `substr`: only the cutting | 226 | 86 / 195 / 250 / 373 |
| `rows`: 128 ready row strings drawn | 273 | 142 / 234 / 300 / 419 |
| `font2`: glyphs 2 rows tall, 64 draws | 275 | 104 / 217 / 288 / 493 |
| `rects`: a rectangle per black run | 331 | 13 / 208 / 312 / 793 |
| `bitmap`: a 1-bit image loaded and copied in | 17 | 17 / 19 / 17 / 16 |
| `bmpdraw`: a ready image copied in | 10 | 11 / 10 / 10 / 9 |

- About half of today's drawing time went into cutting the text into rows; the rest grows with the glyph count.
- Each extra font costs about 4.2 KB of app memory (the map font 4,264 B).
- The `nl1` / `nl2` rows of the log (87–119 ms) are **not valid**. Those ways drew only about 40% of the rows
  (wrong line spacing), with black bars from the getDc() pitfall below. CutProbe measured the way that works.

## The cut format (CutProbe)

`CPROBE.TXT`, the same 4 tiles, no network.

**Facts it depends on:**
- A line break in the map font moves 5 px down, on the watch as in the simulator (lineHeight 2; the compiler
  refuses lineHeight 1).
- So the server joins rows c, c + 5, c + 10, … with `"\n"` into string c, giving 5 strings. The watch draws string
  c at y = c − 1: **5 `drawText()` calls per tile, no `substring()`**.

| | Today | Cut in 5 | Image |
|---|---|---|---|
| Drawing per tile | 481 ms (209 409 534 772) | **198 ms** (67 159 224 345) | about 7 ms |
| Memory while one tile is held | 2,976 B | 2,392 B | 4,176 B |
| Tiles that fit in Storage | 45 | **54** | 20 |
| Storage write / read | 230 / 77 ms | 255 / 75 ms | 784 / 109 ms |
| From Storage to drawn | about 610 ms | **about 300 ms** | about 115 ms |

ImgProbe measured the cut format at 220 ms per tile on other tiles, and 127 ms for 2 strings. Two strings are
faster but draw at the wrong spacing, so they only matter if a font with a 2 px line break becomes possible.

**getDc() pitfall:** each `BufferedBitmap.getDc()` call returns a Dc with the default colours. With an opaque
background, `drawText()` fills each text line's whole box, painting black bars over the other strings' rows. The
Dc that draws must have `setColor(COLOR_BLACK, COLOR_TRANSPARENT)`.

**In the app since 6 December 2026:**
- `GET /api/watch/i2/tile?…&f=c` answers `{"t": [5 strings]}`. Requests without `f` still get the old format
  `{"t": text, "n": row lengths}`, so older app versions keep working.
- The Worker caches and fetches the old format and cuts it per request (`worker/src/instinct/fontcode.ts`
  `cutRows`, well under a millisecond). The tile origin cuts it itself (`tile-origin/fontcode.py` `cut_rows`).
- The watch: `cutBitmap()` in `watch/source/TileCache.mc`, `CUT_N` in `Config.mc`. Prefetched tiles are stored
  as the 5 strings.

## Images (ImgProbe): dropped

The idea: the phone decodes a PNG and the watch receives a ready bitmap, which draws in 10–17 ms.

**Limits of Connect IQ 3.4:**
- `makeImageRequest` can't send headers, so it can't pass Cloudflare Access. The test used signed URLs, an HMAC
  of an expiry time.
- PNG transfer needs API 4.2. The phone converts the image to Garmin's own format.
- A downloaded image holds about 4.2 KB, twice a drawn tile.
- The request goes through Garmin's cloud image service (`api.gcs.garmin.com/image-service/v2/ciq/image?url=…`),
  not straight from the phone.

`IPROBE.TXT`, on the watch:

| Source | Result |
|---|---|
| Public PNGs on cdnjs (Cloudflare) and GitHub, 72 px | 200 in 1.0–1.2 s |
| A public OpenTopoMap tile | -300 |
| Ours: our zone, `workers.dev`, an unsigned echo, PNGs in 1-bit, 8-bit, palette and RGB | all **-2**, after about 30 s each |

In the simulator, the zone answered 404, while `workers.dev` and the echo answered 500 and never reached the
Worker. Garmin's service answers 400 to direct calls. Why it won't fetch from our hosts can't be seen from our
side.

Images would also be poor in Storage: 20 fit (15 of 128 px in the simulator), and writing one takes about 0.8 s.

The text download over the same path: cut format 1462 ms per tile when new, 1324 ms again; today's format
1328 ms. **The cut format costs no extra download time.**

All the image code (a test Worker, signed URLs, the origin's image route) was removed on 6 December 2026.

## Turning tiles on the watch (Rot90): not worth it

Tested in the simulator (a `Rot90.mc` and a bench autoplay, removed on 6 December 2026): north-up tiles as raw bits (18-byte rows, base64 font), turned in 90° steps on the watch
with an 8 × 8 bit transpose.

- Simulator ms per tile: drawing today's format 2.2–2.6; raw bits unturned 4.0–4.4, turned 7.6–8.0 (the turn
  alone 4.0–4.4).
- Watchdog, tiles per callback before it trips: today's format 20 (24 trips), raw unturned 24 (32 trips), raw
  turned 1 (2 trips).
- A turned tile therefore costs about 3 times as much as drawing one, and it has to be made in a timer callback of
  its own.
- 90° steps also leave the map more crooked (below).

The server turning tiles (16 steps today) stays.

## Rotation steps and prefetch (model)

A Python model of a ride on the 64 km test trip: 2 downloads at once, 12 tiles in memory, Bluetooth at 3 s per
tile. Prefetch is B tiles of the route ahead kept in Storage, loaded while nothing on screen is missing. It works
if the prefetched corridor has the shape of the screen (88 px each side, 123 px ahead, 53 px behind, both
rotations at a step), and if tiles around the screen are also loaded from Storage.

Wait for the screen's tiles after a map turn:

| Setting | Average | p90 | Longest |
|---|---|---|---|
| 16 steps, gradual turn, no prefetch | 4.3 s | 9.4 s | 24.8 s |
| 16 steps, gradual turn, B = 40 | 2.6 s | 2.8 s | 17.7 s |
| 8 steps, gradual turn, no prefetch | 6.2 s | 10.8 s | 18.6 s |
| 8 steps, gradual turn, B = 40 | 2.2 s | 2.8 s | 8.9 s |
| 8 steps, direct jump, B = 40 | 2.0 s | 2.4 s | 7.0 s |

- The gain levels off at about **40 stored tiles**. 54 fit in the cut format.
- The model assumed 0.3–0.6 s to load a tile from Storage, which is what remains of the wait. Measured with the cut
  format: about 0.3 s.
- The model ignored drawing time. Before the cut format, that added about 0.5 s per tile.
- Prefetch adds 15–25% downloads.
- Map turns on the trip: 60 with 16 steps, 32 with 8 steps, 15 with direct jumps.

Average angle between the map's up and the direction of travel: 16 steps 22.6°, 8 steps 23.7°, 4 steps 26.3°. On
the curvy Prachov route: 24.7° with 16 steps, 37.5° with 4.

Tiles per km of route (128 px tiles, 152 px margin): zoom 15: 7, zoom 16: 14.7, zoom 17: 30.7.

**Rotation steps:** 8 halves the map turns for 1° more misalignment; the app uses 8 since 6 December 2026
(below).

## Field tests (6 December 2026)

On one Instinct 2, through the phone's Garmin Connect, tiles from the Worker and the tile origin.

| Build | Outside | Notes |
|---|---|---|
| Prefetch 12 tiles, 16 steps | "works, but slow" | |
| Prefetch 30 tiles, 8 steps | **worked well** | the build this repository started from, minus the change below |
| + prefetch frees memory itself, no ring around the screen on the route-up map | not tested outside yet | this repository |

No crash was logged on the watch (`GARMIN/LOGS/CIQ_LOG.YML`) during these tests.

The simulator, on a 1.25 km ride along a lake with a 180° turn of the route (8 steps), Bluetooth emulated at 3 s a
tile (`AP_BT_MS`):
- With prefetch asking for 17 KB free before a download (and freeing nothing), the app sat at 12–15 KB free with
  the tile cache full: prefetch **stored no tile**, and the screen waited 10.1 s for its tiles after the turn.
- With prefetch dropping tiles off screen until a response fits, and no ring around the screen: tiles came from
  Storage 444 times, and the wait after the turn was **2.0 s**. It also showed tiles from Storage being dropped
  again before they were drawn (347 loads for 26 tiles written): a tile just made now counts as in use until the
  next screen update. A rerun with that fix stalled at the start in the simulator (a known simulator hang) and
  is still to be repeated.

So the 8-step, 30-tile build worked well outside while its prefetch was probably held back by memory much of the
time; the version here should prefetch more reliably. That is the next thing to test.

## Simulator notes

- The simulator runs about 10 times slower while the display is off (DPMS).
- A simulator launch hangs while a previous app is still on its screen: restart the simulator.
- `pkill -f` with a plain pattern can match the shell running it. Use `[m]onkeybrains`, or kill from a script.
- The autoplay test code costs 12.7 KB of app memory (free at start: release 40.3 KB, debug 36.0 KB, autoplay
  27.6 KB), so autoplay runs are short of memory where the watch is not. Raising the simulated device's
  `watchApp` `memoryLimit` by 13,000 B gives them the release build's free memory (`watch/README.md`,
  "Recording the demo GIF").
- With that, the tour (a 135° bend in 3 steps at 6 m/s, 1.3 s per download, 0.4 s per tile from Storage) at
  first measured 2.4 s for the screen's tiles after the first step and 9.1 s after the last. The 9.1 s was
  mostly the tour itself: it shows the data page and the menu right after the bend, where no map is drawn. No
  tile was loaded twice. The real delay was that a tile from Storage waited while both download slots were
  busy, and that a tile no longer wanted after a turn was still loaded. With those fixed, the screen after each
  of the three steps was complete in 2.1 s, 2.5 s and 2.9 s, before the data page. In some runs the last tile of
  the last step comes over Bluetooth (prefetch had not stored it yet) just as the data page opens, and is drawn
  when the map returns.
- Running all the autoplay scripts after that found three crashes the tour did not hit:
  - out of memory writing or deleting a tile in Storage at 6.8 KB free, and writing a tile at over 10 KB free.
    Prefetch now makes room first (`STORAGE_MEMORY`, 10 KB, plus 4 B per character of the tile) or tries later;
  - the watchdog in prefetch's planning (it looked up the rotation and computed cos/sin for every route point)
    and in the search of the whole route for the position (two passes over 300 points). Both now do less per
    point.
- Tiles in Storage are deleted at the next start from a list of their keys. The list used to be written only in
  `onStop`, so after a crash or a killed simulator the tiles stayed in Storage, unknown, and filled it ("PF full"
  with 1 tile stored). The list is now written before each tile.
- Until the Rot90 code was removed, the autoplay builds compiled in its benches and started with only about
  15 KB free: too little for the 14 KB `RESPONSE_MEMORY` margin, so they loaded few or no tiles.

# Instinct 2: faster turns of the map (December 2026)

What was tried to make the route-up map redraw faster after a turn, and what the app does since. The watch's own
measurements behind it are in [measurements.md](measurements.md). Everything here comes from
real OpenTopoMap tiles, a ride model timed from the watch's logs, and the Instinct 2 simulator with requests and
Storage slowed to the watch's speed. **Not yet confirmed on the watch** (the probe and the model scripts are not in this repository).

## What the app does now

1. **Cells format** (`f=k`, `CellCode.kt`, `watch/tools/cellcode.py`): glyphs of 2 x 3 px cells instead of 8 x 1 px rows,
   runs, 32 frequent neighbour pairs, and the most frequent glyphs on code points that take 1 byte. Lossless.
2. **One jump per turn** (`ramp=0`): no intermediate rotations 20 m apart. Each was a whole new screen of tiles.
3. **The next turn drawn in advance** (`TileCache.prepare`): within 150 m of a turn its screen is drawn into one
   192 x 200 px bitmap (4.8 KB). At the turn it shows at once; the tiles come over it one by one.
4. **The old map stays** until the turned one is on the watch (`App.turnHeld`, at most 6 s), if 3. was not ready.
5. The next rows ahead are drawn into bitmaps early, as memory allows.

## Formats

Averages per 128 px tile; "other" tiles are from routes the tables were not learned on.

| | today's cut format | cells |
|---|---|---|
| bytes, learned routes / other routes / zooms 13, 14, 17 | 2484 / 2358 / 2061 | **1022 / 869 / 829** |
| glyphs (drawing time) | 1162 / 1098 / 950 | 962 / 808 / 769 |
| zlib on the raw pixels, for scale | | 982 / 818 / 777 |
| font in app memory | 2,664 B | **1,344 B** |

Tried on 120 px crops (`formats.py`, `formats2.py`):

| Format | Bytes | Glyphs | Font glyphs | |
|---|---|---|---|---|
| 8x1, 2-byte codes (before) | 2248 | 1047 | 286 | |
| 8x1, frequent glyphs 1 byte | 1245 | 1047 | 286 | only new code points |
| 6x1 | 1381 | 1228 | 96 | |
| 3x2 cells | 1093 | 1010 | 106 | |
| 4x2 cells | 1008 | 870 | 292 | bigger font |
| 2x4 cells | 879 | 773 | 306 | bigger font |
| 2x3 cells | 994 | 936 | 116 | |
| **2x3 cells + 32 pairs** | 891 | 833 | 146 | chosen |
| 2x3 cells + 192 pairs | 877 | 703 | 306 | hardly smaller |
| 4x4 codebook of 250 | 657 | 499 | 286 | lossy: 15% of the black pixels wrong |
| small specks removed first | 956-1133 | | | lossy: 8% wrong |

Images stay out: Connect IQ 3.4 has no way to make a bitmap from bytes, and Garmin's image service cannot reach the phone.

## Ride model

`ride.py`, `ride2.py`: 9 rides on 3 routes at 3 and 6 m/s; seconds from the turn to a complete screen, for the
two Bluetooth fits. The model assumed 9 tiles in memory.

| | mean | p90 |
|---|---|---|
| before | 6.7 | 11.5-11.8 |
| cells format alone | 5.3-5.6 | 9.9-10.1 |
| + 64 tiles stored ahead | 4.1-4.4 | 6.9-8.3 |
| + old map held, new one drawn in one go | 2.9-3.3 | 5.4-6.0 |
| + one jump per turn | 1.9-2.0 | 3.0-3.5 |
| + tiles of the turn drawn ahead | 0.7 | 1.3-1.4 |

No gain: 2 or 4 tiles in one request, 64 or 96 px tiles (more holes), more than 30 stored tiles once turns are drawn ahead.
The simulator then showed why drawing the turn's tiles ahead does not work as such: 7 tiles are 16 KB, and there is
not that much memory. One bitmap of the screen is 4.7 KB, hence `prepare`.

## Simulator

A release build with a small test driver, so memory is close to the watch's. trip-demo.gpx, zoom 16. Requests take 2.3 s
(cut) / 1.4 s (cells, estimated from the size), a tile from Storage 0.35 s / 0.3 s.

Lake Bled loop, 0.9 km at 8 m/s, tiles from the Android app in the emulator. Seconds from the planned turn to a complete
screen (the old app turns in 45 degree steps, each a redraw):

| turn | before | now |
|---|---|---|
| 1, 7 s after a cold start | 3.0 + 7.8 | 5.0 (the old map stays meanwhile) |
| 2, 135 degrees | 2.2 + 2.0 + 3.4 | **0.4** |
| 3, 135 degrees | 1.5 + 2.2 + ... | **0.4** |
| time with tiles missing on screen | 26.7% | 8.6% |
| lowest free memory | 9.7 KB | 8.2 KB |

0.4 s is as fine as the driver measures. trip-demo.gpx, the whole 62 km at 100 m/s: 18 turns, 0.5 s on
average, 3.0 s at most, no failed request, no crash; free memory 11.7-14.1 KB on average in every minute of the 11, never
below 6.8 KB, and that low was reached in the second minute.

The driver's code takes about 3.8 KB that the watch's release build has free on top.

Found on the way: with 9 tiles on screen, `_next` still held and memory short, two tiles on screen dropped each other in
turn for 25 s. A tile of the screen never makes room by dropping another one now (`TileCache.roomOnScreen`).

## To confirm on the watch

- Does Garmin Connect pass the characters U+0001..U+001F unchanged? If not: code points from U+0020 on, a few % bigger.
- Drawing time of 3 px glyphs (assumed as 1 px ones, 0.17 ms each).
- That 7 tiles in one callback do not trip the watchdog (only when a turn was not drawn in advance).

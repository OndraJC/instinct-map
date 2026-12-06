# Instinct Map

A route-following map for the **Garmin Instinct 2**, a watch with a 1-bit screen and no maps of its own. You
upload a GPX route in a small web manager. The watch records your run, walk or ride, and shows a black-and-white
OpenTopoMap map with the route. Near the route the map turns so the route ahead points up.

> **Status: incomplete.** A working prototype, built and tested on one Instinct 2 in December 2026 (walks and
> rides). Expect rough edges: no turn alerts, no off-route alerts, battery use not measured, one device only.

![A run around Lake Bled in the simulator: the map turns step by step through a bend and a turnaround](docs/demo-run.gif)
![A ride along Lake Bohinj in the simulator: the map turns 180 degrees in 8 steps](docs/demo-ride.gif)

## What is in here

| Directory | What |
|---|---|
| [`watch/`](watch/) | The Connect IQ watch app (Monkey C): Run / Walk / Bike recording or map only, the 1-bit map, the route, the route-up map, prefetch of the tiles ahead into Storage, a data page. |
| [`worker/`](worker/) | A Cloudflare Worker (TypeScript, Hono, D1): the web manager (upload GPX, preview on OpenTopoMap, pick the active route) and the watch's endpoints for the route and the tiles. |
| [`tile-origin/`](tile-origin/) | A Python tile server: converts OpenTopoMap tiles to 1 bit, north up or turned for the route-up map, in the watch's text format. Deployed on a small Linux server behind a Cloudflare Tunnel. On a PC it is the complete local backend for the simulator. |
| [`docs/`](docs/) | [How it works and why](docs/how-it-works.md) (tiles as text in a custom font, the cut format, the server-planned rotation, prefetch), [infrastructure setup](docs/infrastructure.md) (Cloudflare or elsewhere), [measurements and test results](docs/measurements.md). |

## Quick start (simulator, no cloud)

Needs the [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/) (with the Instinct 2 device) and
[uv](https://docs.astral.sh/uv/).

```sh
tile-origin/run.sh       # backend on http://127.0.0.1:8770/: upload a GPX there and make it active
watch/build.sh -s        # build the app and run it in the simulator; the demo walk is in the menu (hold UP)
```

For the real watch, the backend has to be reachable over HTTPS: see [docs/infrastructure.md](docs/infrastructure.md).

## The key ideas

- **A map tile is text.** Connect IQ 3.4 can't make a bitmap from bytes, and the image API doesn't fetch from our
  servers. So the server writes each pixel row as characters of a custom font (8-pixel patterns and runs of
  white or black). The watch draws them with `drawText()` into a bitmap: the font is the decoder.
- **5 draws per tile.** The font's line break is 5 px, so the server interleaves the rows into 5 strings, and a
  128 px tile is drawn with 5 `drawText()` calls in about 0.2 s.
- **The server turns the map.** The watch can't rotate bitmaps. The server plans the map's rotation along the
  route (8 steps of 45°, spread over the route around each turn), and serves tiles on each rotation's own grid.
- **Prefetch along the route.** Bluetooth through the phone takes about 1.3 s per tile. The watch keeps the next
  30 tiles along the route, on the rotation the plan has there, in Storage, so a turn of the map draws from
  Storage.

## Credits and inspiration

This project was inspired by [Paul Johnston](https://github.com/pauljohnston2025)'s
[BreadcrumbDataField](https://github.com/pauljohnston2025/breadcrumb-garmin) and its companion app
[breadcrumb-mobile](https://github.com/pauljohnston2025/breadcrumb-mobile): a breadcrumb trail and map for Garmin
watches that don't have navigation built in. The GPX processing in `worker/src/route/` (parsing, turn detection,
simplification, projection) is a port of breadcrumb-mobile's. The watch app itself is written from scratch for the
Instinct 2 and contains no BreadcrumbDataField code. If you have a watch with a colour screen, use Paul's apps.

Map data © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors, SRTM. Map style ©
[OpenTopoMap](https://opentopomap.org) (CC-BY-SA). Please respect the
[OpenTopoMap tile usage rules](https://wiki.openstreetmap.org/wiki/OpenTopoMap): the tile origin caches what
it fetches.

## Licence

[CC BY-NC-SA 4.0](LICENSE) (Attribution-NonCommercial-ShareAlike 4.0 International), the same licence as Paul
Johnston's BreadcrumbDataField and breadcrumb-mobile.

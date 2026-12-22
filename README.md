# Instinct Map

A route-following map for the **Garmin Instinct 2**, a watch with a 1-bit screen and no maps of its own, with
**experimental support for the Instinct 3 Solar** (45 and 50 mm), as well as the Instinct 2X Solar and
Instinct E 45 mm (Android variant only, tested in the simulator so far). You upload a GPX route, the watch records your run, walk or ride and shows a black-and-white OpenTopoMap map with
the route. Near the route the map turns so the route ahead points up.

> [!WARNING]
> **Early stage, for testing only.** A prototype: the cloud variant was built and tested on one Instinct 2 in
> December 2026 (walks and rides); the Android variant is **alpha**: it works on a real Android phone with an
> Instinct 2, but has had only a first test there. Expect rough edges: no turn
> alerts, no off-route alerts, battery use not measured.

![The app in the simulator, each pressed button marked: Run, the map before the start, a run through one 45° bend of the route-up map with tiles as slow as on the watch, the data page, zooming out from the menu, pause, save and the summary](docs/demo.gif)

The web manager: upload GPX routes, preview them on OpenTopoMap with the simplified route and its turns, and
pick the one the watch follows. On the left in a browser (cloud variant), on the right the same page in the
Android companion; both can switch the map to "1-bit (watch)", what the watch receives.

<p>
  <img src="docs/web-manager.png" width="74%" alt="The web manager: routes on the left, the active Lake Bled loop on an OpenTopoMap map with its turns">
  <img src="docs/android-companion.png" width="23%" alt="The Android companion: the routes and the active Lake Bled loop on the colour map, its map pre-loaded on the phone">
</p>

## Two variants

The watch gets its route and every map tile from a server. You choose where that server runs; the watch app is
the same code, built for one or the other.

| | **Android companion** ([`android/`](android/)) | **Cloud backend** ([`worker/`](worker/) + [`tile-origin/`](tile-origin/)) |
|---|---|---|
| Server | an app on your Android phone (127.0.0.1, through Garmin Connect) | your own Cloudflare Worker and a small Linux server |
| Setup | install the APK, copy the PRG to the watch | deploy both, then build the watch app with your address and token ([docs/infrastructure.md](docs/infrastructure.md)) |
| Routes | the app's screen; share a GPX to it | a web manager in the browser |
| Offline | the map along the active route is pre-loaded on the phone | needs a signal (tiles come from the cloud) |
| Phones | Android only, sideloaded | any phone with Garmin Connect |
| Status | alpha, works with a real phone and an Instinct 2 (first test) | tested on one Instinct 2 |
| Watch build | `watch/build.sh -m -r` (or a [release](https://github.com/OndraJC/instinct-map/releases)) | `watch/build.sh -c -r` |

> [!IMPORTANT]
> **Nothing is hosted for you.** With the Android companion the phone is the server. With the cloud variant you
> need to **deploy your own backend** first:
> - the **Worker** (`worker/`): the web manager, your routes, and the watch's endpoints. Tested on Cloudflare's
>   free plan, behind Cloudflare Access;
> - the **tile origin** (`tile-origin/`): converts OpenTopoMap tiles to the watch's format and turns them for the
>   route-up map. Any small Linux server.
>
> Then you build the watch app yourself, with your server's address and access token compiled in. There is no
> Connect IQ Store listing. Step-by-step setup: [docs/infrastructure.md](docs/infrastructure.md). Without either,
> the app runs only in the simulator against a local server ([Quick start](#quick-start-simulator-no-cloud)).

Watches: the **Instinct 2** is the target. The Android variant also has test builds for the **Instinct 2X
Solar**, the **Instinct 3 Solar** (45 and 50 mm) and the **Instinct E 45 mm**, all 176 x 176 px: same code, run only in the simulator.

## What is in here

| Directory | What |
|---|---|
| [`android/`](android/) | The Android companion (Kotlin): the phone serves the route and the tiles to the watch, pre-loads the map along the route, and shows the web manager; GPX shared to it becomes the active route. Alpha. |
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

For the real watch you need one of the two variants: the Android companion ([android/README.md](android/README.md)),
or the deployed backend from [docs/infrastructure.md](docs/infrastructure.md), reachable over HTTPS. The simulator
setup above is not enough.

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

This project was inspired by [Paul Johnston](https://github.com/pauljohnston2025)'s Breadcrumb apps: a
breadcrumb trail and map for Garmin watches without built-in navigation.

- [BreadcrumbDataField](https://github.com/pauljohnston2025/breadcrumb-garmin), the original Connect IQ
  datafield: [github.com/pauljohnston2025/breadcrumb-garmin](https://github.com/pauljohnston2025/breadcrumb-garmin)
- [breadcrumb-mobile](https://github.com/pauljohnston2025/breadcrumb-mobile), its companion phone app: loads
  GPX files and sends routes to the watch

What this project takes from Paul's work:

- **GPX processing**, ported from breadcrumb-mobile (Kotlin) to TypeScript in `worker/src/route/`:
  - GPX parsing (`gpx.ts`, from `GpxFileLoader.kt`);
  - turn detection (`turns.ts`, from `processDirectionInfo` / `calculateDominantBearing` in `Route.kt`);
  - the geometry helpers and the EPSG:3857 projection (`geo.ts`, from `Route.kt` and the datafield's `latLon2xy`).
- **The stored route format** (`watchFormat.ts`): the payload of breadcrumb-mobile's `Route2.payload()`, as the
  datafield's `BreadcrumbTrack.handleRouteV2` reads it. The Worker keeps routes in that form and derives the
  Instinct's route from it.
- **The idea and the behaviour**: a map that turns so the way ahead points up, the position drawn below the
  centre so more of the way ahead is in view, and a breadcrumb trail of the activity. (Here the turn is planned
  from the route on the server rather than taken from the heading.)

Written for this project, with no BreadcrumbDataField code: the whole watch app (`watch/`: the 1-bit map, tiles
as text in a custom font, the server-planned rotation, prefetch, the activity recording), the tile origin, the
tile and rotation code of the Worker, and the web manager. If your watch has a colour screen, use Paul's apps.

Map data © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors, SRTM. Map style ©
[OpenTopoMap](https://opentopomap.org) (CC-BY-SA). Please respect the
[OpenTopoMap tile usage rules](https://wiki.openstreetmap.org/wiki/OpenTopoMap): the tile origin caches what
it fetches.

## Support

If this project is useful to you, you can [buy me a coffee](https://buymeacoffee.com/OndraJC). Paul Johnston, whose
Breadcrumb apps inspired it, accepts donations too: [paypal.me/pauljohnston2025](https://www.paypal.com/paypalme/pauljohnston2025).

## Licence

[CC BY-NC-SA 4.0](LICENSE) (Attribution-NonCommercial-ShareAlike 4.0 International), the same licence as Paul
Johnston's BreadcrumbDataField and breadcrumb-mobile. The code in `worker/src/route/` is adapted from
breadcrumb-mobile (© Paul Johnston, CC BY-NC-SA 4.0): ported from Kotlin to TypeScript, running in the browser,
with the route reduction reworked (`simplify.ts`).

Not covered by this licence:
- **Map images**: the map in `docs/demo.gif`, `docs/web-manager.png` and `docs/android-companion.png` is OpenTopoMap (map data ©
  OpenStreetMap contributors, ODbL; map style © OpenTopoMap, CC-BY-SA). The same applies to the 1-bit tiles the
  tile origin makes.
- **The watch** in `docs/demo.gif` is the Instinct 2 device image of Garmin's Connect IQ simulator. Garmin and
  Instinct are trademarks of Garmin Ltd. or its subsidiaries. This project is not affiliated with or endorsed by
  Garmin.

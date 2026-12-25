# Instinct Map

A route-following map for the **Garmin Instinct 2**, a watch with a 1-bit screen and no maps of its own, with
**experimental support for the Instinct 3 Solar** (45 and 50 mm), as well as the Instinct 2X Solar and
Instinct E 45 mm (tested in the simulator so far). You add or plan a route in the app on your Android phone, the
watch records your run, walk or ride and shows a black-and-white OpenTopoMap map with the route. Near the route the
map turns so the route ahead points up. No account and no server: the phone does everything.

> [!WARNING]
> **Early stage, for testing only.** A prototype, tested on one real Android phone and one Instinct 2 (December
> 2026); the other watches only in the simulator. Expect rough edges: no turn alerts, no off-route alerts, battery use not measured.

<p>
  <img src="docs/demo.gif" width="56%" alt="The app in the simulator, each pressed button marked: Run, the map before the start, a run through one 45° bend of the route-up map with tiles as slow as on the watch, the data page, zooming out from the menu, pause, save and the summary">
  <img src="docs/planning.gif" width="41.3%" alt="The Android app: planning a route around Lake Bled by tapping points, each leg following paths, with a height profile; closing the loop and saving it for the watch">
</p>

On the left the watch (Connect IQ simulator), on the right route planning in the Android app (emulator).

## Get it

1. On the phone: install the app (APK on the [releases page](https://github.com/OndraJC/instinct-map/releases), or
   build it, see [android/README.md](android/README.md)). Android only: Garmin Connect on iOS cannot reach the
   phone itself.
2. On the watch: copy the PRG for your watch to `GARMIN/Apps` over USB.
3. In the app: add or plan a route, make it active, wait for its map to pre-load, start Instinct Map on the watch.

**Update the phone app and the watch app together.** The code here is newer than the latest release.

## What is in here

| Directory | What |
|---|---|
| [`android/`](android/) | The phone app (Kotlin): routes and route planning (BRouter, on the phone), the rotation plan, OpenTopoMap tiles converted for the watch, all served to the watch through Garmin Connect. |
| [`watch/`](watch/) | The Connect IQ watch app (Monkey C): Run / Walk / Bike recording or map only, the 1-bit map, the route, the route-up map, prefetch of the tiles ahead into Storage, a data page. |
| [`docs/`](docs/) | [How it works and why](docs/how-it-works.md), [faster map turns](docs/tile-formats.md), [measurements](docs/measurements.md), [privacy policy](docs/privacy.md). |

## Quick start (simulator)

Needs the [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/) (with the Instinct 2 device) and the
Android build tools (`android/tools/setup-sdk.sh`).

```sh
android/build.sh -d      # the app's server on this PC, http://127.0.0.1:8770/: add a GPX there and make it active
watch/build.sh -s        # build the watch app and run it in the simulator; the demo walk is in the menu (hold UP)
```

## The key ideas

- **A map tile is text.** Connect IQ 3.4 can't make a bitmap from bytes. We tried ready-made images too: they draw
  fastest (10–17 ms a tile), but take about twice the memory, and the watch gets them only through Garmin's cloud
  image service, which can't reach an app on your phone ([measurements](docs/measurements.md)). So the phone writes
  each tile as characters of a custom font, one glyph for a small cell pattern, a frequent pair or a run of blank or
  black cells. The watch draws them with `drawText()` into a bitmap: the font is the decoder.

  <img src="docs/tile-as-text.png" width="720" alt="A 128 px map tile at Lake Bled as the watch shows it; the same tile with each character of its text coloured by kind; and a piece of one row enlarged with its characters">

  *A real tile at Lake Bled, 929 characters. [All 150 glyphs of the font](docs/how-it-works.md#tiles-as-text-in-a-custom-font).
  Map data © OpenStreetMap contributors, SRTM; map style © OpenTopoMap (CC-BY-SA).*

- **The phone turns the map.** The watch can't rotate bitmaps. The phone plans the map's rotation along the route
  (steps of 45°, one jump per turn) and serves tiles on each rotation's own grid.
- **Prefetch along the route.** Bluetooth through the phone takes about 1.3 s per tile. The watch keeps the next
  30 tiles along the route in Storage, and draws the screen of the next turn in advance.

## Credits and inspiration

This project was inspired by [Paul Johnston](https://github.com/pauljohnston2025)'s Breadcrumb apps: a
breadcrumb trail and map for Garmin watches without built-in navigation
([BreadcrumbDataField](https://github.com/pauljohnston2025/breadcrumb-garmin),
[breadcrumb-mobile](https://github.com/pauljohnston2025/breadcrumb-mobile)). Like Paul's companion app, this one
serves the watch over 127.0.0.1; it shares no code with them. If your watch has a colour screen, use Paul's apps.

Built with [BRouter](https://github.com/abrensch/brouter) (MIT), [Leaflet](https://leafletjs.com) (BSD-2-Clause),
[Kotlin](https://kotlinlang.org) (Apache 2.0) and [Open-Meteo](https://open-meteo.com) (CC BY 4.0). Map data ©
[OpenStreetMap](https://www.openstreetmap.org/copyright) contributors, SRTM. Map style ©
[OpenTopoMap](https://opentopomap.org) (CC-BY-SA); please respect its
[tile usage rules](https://wiki.openstreetmap.org/wiki/OpenTopoMap). **The full list, with licences, is in
[CREDITS.md](CREDITS.md)** and in the app under About & credits.

## Support

If this project is useful to you, you can [buy me a coffee](https://buymeacoffee.com/OndraJC). Paul Johnston, whose
Breadcrumb apps inspired it, accepts donations too: [paypal.me/pauljohnston2025](https://www.paypal.com/paypalme/pauljohnston2025).

## Licence

[CC BY-NC-SA 4.0](LICENSE) (Attribution-NonCommercial-ShareAlike 4.0 International), the same licence as Paul
Johnston's BreadcrumbDataField and breadcrumb-mobile. BRouter (`android/brouter/`) keeps its MIT licence.

Not covered by this licence:
- **Map images**: the map in `docs/demo.gif`, `docs/planning.gif` and `docs/android-companion.png` is OpenTopoMap (map data ©
  OpenStreetMap contributors, ODbL; map style © OpenTopoMap, CC-BY-SA). The same applies to the 1-bit tiles the
  app makes.
- **The watch** in `docs/demo.gif` is the Instinct 2 device image of Garmin's Connect IQ simulator. Garmin and
  Instinct are trademarks of Garmin Ltd. or its subsidiaries. This project is not affiliated with or endorsed by
  Garmin.

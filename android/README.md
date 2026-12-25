# Instinct Map companion (Android)

> [!WARNING]
> **Beta, early stage, for testing only.** Don't rely on it on the trail.

The app behind the Instinct watch app (`../watch`): it keeps and plans GPX routes, plans the route-up rotation,
converts OpenTopoMap tiles to the watch's 1-bit map font and serves all of it to the watch on the phone itself.
No server, no account, no token. Android only (Garmin Connect on iOS cannot reach the phone itself).

```
Instinct 2 ──BLE── Garmin Connect ──HTTP── 127.0.0.1:8770  (this app, the same phone)
  (build.sh -m)    (makeWebRequest)          │  /api/watch/i2/route   active route + route-up plan
                                             │  /api/watch/i2/tile    1-bit tiles (disk cache)
                                             │        └─ miss ──HTTPS──► tile.opentopomap.org
                                             └─ /                      the app's own screen
```

The watch app is built against `http://127.0.0.1:8770` (`watch/build.sh -m`, from
`watch/source-local/Backend.mc`). Paul Johnston's Breadcrumb companion serves its tiles the same way (an HTTP
server on the phone's 127.0.0.1, fetched with `makeWebRequest`).

<img src="../docs/android-companion.png" width="300" alt="The app: a route around Lake Bled planned in it, active on the watch, its map pre-loaded on the phone">

## Build and install

```bash
android/tools/setup-sdk.sh            # once: JDK 21, Android SDK, Gradle in ~/Android (no root; rm -rf ~/Android removes it)
android/build.sh                      # -> android/bin/InstinctMapCompanion.apk: copy it to the phone and open it
android/build.sh -i                   # or install it over USB debugging (adb)
watch/build.sh -m -r               # the watch app for it -> watch/bin/InstinctMap-phone-instinct2.prg, copy to GARMIN/Apps
DEVICES=all watch/build.sh -m -r   # + InstinctMap-phone-instinct2x.prg, -instinct3solar45mm.prg (3 Solar 45 and 50 mm), -instincte45mm.prg
```

Watches: the Instinct 2 is the target. The same code also builds for the Instinct 2X Solar, the Instinct 3
Solar (45 and 50 mm: one device file) and the Instinct E 45 mm, all 176 x 176 px; these are test builds, run only in the simulator (the
Map script against the app in the emulator, no errors). The Instinct 3 and E (Connect IQ 6) needed one change in the
shared code: `Graphics.createBufferedBitmap()` where the watch has it (TileCache.mc `cutBitmap`); the Instinct 2
still takes the constructor. The manifest of these builds is generated (`manifest.xml` stays Instinct 2 only).

The APK is signed with the debug key of the machine that built it (`~/.android/debug.keystore`); an update installs
over the old app only with the same key. `android/build.sh -p` builds a Play bundle signed with your own upload key
(`UPLOAD_KEYSTORE`, `UPLOAD_KEYSTORE_PASSWORD`).

On the first start the app asks to show notifications: allow it, so the server keeps running in the background.
Garmin Connect must be installed and connected to the watch (it carries the watch's requests).

## What the app does

- **Map server** (a foreground service): the watch's API, on 127.0.0.1 only. The switch in the header, and the
  notification's Stop, turn it off; it then stays off, also after a phone restart, until you turn it on or
  open the app afresh. The watch says so.
- **Screen** (`app/src/main/assets/index.html`): the routes and the active one on a map with a choice of map types,
  "1-bit (watch)" as the watch gets it, and **About & credits**.
- **Planning**: long-press the map or "Plan a route", then tap points; each leg follows paths or is direct, with a
  height profile. Edit works the same way on saved and imported routes.
- **Share / Open with**: a GPX file shared to the app or opened with it is added and made active.
- **Pre-load**: the map along the active route (zooms 14-16) is downloaded and converted, so it works without a
  signal; a button does the same for 20 km around you (about 20 MB). OpenTopoMap is a free community service:
  keep the load on it small.
- **Storage**: app data. Tiles older than a month are deleted.

Without a signal and with no tile on the phone, the watch gets 504 and keeps retrying. Any app on the phone can
reach 127.0.0.1:8770 too (read the routes, change the active one); there is no token.

## Path planning

"Follow paths" runs BRouter in the app (`brouter/`, profile hiking-mountain). Of its data only the 1 degree
squares a leg needs are downloaded from brouter.de (a few MB each), kept in `files/paths`; planning there then
works without a signal.

## Code

| Part | What |
|---|---|
| `core/` | Plain Kotlin/JVM, no Android classes: `Gpx`, `Rotation` (the plan), `Convert` (OpenTopoMap "lines", the bicubic turn), `CellCode` / `FontCode` (tiles as text), `Tiles`, `Routes`, `Router`, `Warm` (pre-load), `Server` (the API and a minimal HTTP server). |
| `brouter/` | BRouter's routing engine (MIT), see [brouter/README.md](brouter/README.md). |
| `app/` | The Android shell: `ServerService`, `MainActivity` (WebView, file picker, shared files), `BootReceiver`, `Core` (the PNG decoder: BitmapFactory). |

`android/build.sh -t` runs the unit tests. Without a phone and watch: `android/build.sh -d` (the server on this PC),
then `watch/build.sh -s` (or `-a ...`); or `android/build.sh -e` (the whole app in the emulator, this PC's
127.0.0.1:8770 forwarded to it).

Used components and their licences: [../CREDITS.md](../CREDITS.md).

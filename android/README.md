# Instinct Map companion (Android)

> [!WARNING]
> **Alpha, early stage, for testing only.** It works with a real Android phone and an Instinct 2 (December 2026),
> but has had only a first test there. Expect bugs; don't rely on it on the trail.

The second way to run Instinct Map, next to the cloud backend (`../worker` + `../tile-origin`): a small
Android app that does on the phone what the backend does. It keeps the GPX routes and the active one, plans
the route-up rotation, converts OpenTopoMap tiles to the watch's 1-bit map font and serves all of it to the
watch. Nothing to deploy: no Cloudflare, no server, no token. Sideloaded (no Play Store); Android only
(Garmin Connect on iOS cannot reach the phone itself).

```
Instinct ──BLE── Garmin Connect ──HTTP── 127.0.0.1:8770  (this app, the same phone)
 (build.sh -m)   (makeWebRequest)          │  /api/watch/i2/route   active route + route-up plan
                                           │  /api/watch/i2/tile    1-bit tiles (disk cache)
                                           │        └─ miss ──HTTPS──► tile.opentopomap.org
                                           └─ /                      web manager (the app's screen)
```

The watch app is the same code as for the cloud backend, built against `http://127.0.0.1:8770` with no token
(`watch/build.sh -m`, from `watch/source-local/Backend.mc`), which is also the address of the local
tile-origin in the simulator. Paul Johnston's [Breadcrumb companion](https://github.com/pauljohnston2025/breadcrumb-mobile)
serves its tiles the same way (an HTTP server on the phone's 127.0.0.1, fetched with `makeWebRequest`); this app
was inspired by it, but shares no code with it.

<img src="../docs/android-companion.png" width="300" alt="The app: the routes, the active Lake Bled loop on the colour map, its map pre-loaded on the phone (805 tiles)">

## Install (from a release)

1. Install `InstinctMapCompanion.apk` on the phone (allow installing from unknown sources), open it, allow
   notifications and "always run in background" when asked: the server must keep running with the phone asleep.
2. Copy the PRG for your watch to `GARMIN/Apps` on the watch (USB):

   | Watch | Release file |
   |---|---|
   | Instinct 2 / 2 Solar (the target), Instinct 2X Solar (test build) | `InstinctMap-phone-instinct2.prg` |
   | Instinct 3 Solar 45 mm / 50 mm, Instinct E 45 mm (test builds) | `InstinctMap-phone-instinct3.prg` |

   The builds for the 2 and 2X are byte-identical (same Connect IQ version and memory), and so are those for the
   3 Solar and E 45 mm, so a release has one file per pair. `watch/build.sh -m` still builds one file per device.

3. Garmin Connect must be installed and paired with the watch: it carries the watch's requests to the app.
4. In the app: upload a GPX (or share one to the app from another app), or plan a route on the map, make it active, wait for the map
   along it to pre-load, then start Instinct Map on the watch.

## Build

```bash
android/tools/setup-sdk.sh            # once: JDK 21, Android SDK, Gradle in ~/Android (no root; rm -rf ~/Android removes it)
android/build.sh                      # -> android/bin/InstinctMapCompanion.apk
android/build.sh -i                   # ... and install it over USB debugging (adb)
watch/build.sh -m -r                  # the watch app for it -> watch/bin/InstinctMap-phone-instinct2.prg
DEVICES=all watch/build.sh -m -r      # + InstinctMap-phone-instinct2x.prg, -instinct3solar45mm.prg, -instincte45mm.prg
```

The release APK is signed with the Android debug key of the machine that built it (`~/.android/debug.keystore`):
an update installs over the old app only with the same key; otherwise uninstall first.

Watches: the Instinct 2 is the target. The same code also builds for the Instinct 2X Solar, the Instinct 3
Solar (45 and 50 mm: one device file) and the Instinct E 45 mm, all 176 x 176 px; these are test builds, run only in the simulator (the
Map script against the app in the emulator, no errors). The Instinct 3 and E (Connect IQ 6) need
`Graphics.createBufferedBitmap()`, used where the watch has it (`TileCache.mc` `cutBitmap`); the Instinct 2
still takes the constructor. The manifest of these builds is generated (`manifest.xml` stays Instinct 2 only).

The phone build and the cloud build (`-c -r`) are the same watch app (same id): copying one over the other
switches the watch between the phone and your deployed backend.

## What the app does

- **Map server** (a foreground service): the watch's API as in `tile-origin/server.py`, on 127.0.0.1 only. The
  button under the title, and the notification's **Stop**, turn it off; it then stays off, also after a phone
  restart, until you start it again. The watch says so ("Map server off"), and planning still works in the app.
- **Screen** (`app/src/main/assets/index.html`): the routes, the map with a choice of map types, "1-bit (watch)"
  as the watch gets it, and the active route.
- **Planning**: long-press the map (or "Plan a route") and tap points. Each leg follows paths
  ([BRouter](https://brouter.de)) or is direct; a height profile ([Open-Meteo](https://open-meteo.com)) shows
  the climb. **Edit** opens a saved or imported route the same way: the original line is kept between the edit
  points, so only the parts you change are routed again.
- **Share / Open with**: a GPX file shared to the app or opened with it is added and made active.
- **Pre-load**: the map along the active route (zooms 14-16) is downloaded and converted, so it works without a
  signal; a button does the same for 20 km around you (about 20 MB). Please keep
  [OpenTopoMap's](https://opentopomap.org) load in mind: it is a free community service.
- **Storage**: app data. Tiles older than a month are deleted.

Without a signal and with no tile on the phone, the watch gets 504 and keeps retrying.

Any app on the phone can reach 127.0.0.1:8770 too (read the routes, change the active one); there is no token.

## Code

| Part | What |
|---|---|
| `core/` | Plain Kotlin/JVM, no Android classes: `Gpx`, `Rotation` (the plan with its ramps), `Convert` (OpenTopoMap "lines", the bicubic turn), `FontCode`, `Tiles`, `Routes`, `Warm` (pre-load), `Server` (the API and a minimal HTTP server). Ports of `tile-origin/{gpx,rotation,convert,fontcode,server,warm}.py`: a change there needs the same change here. |
| `app/` | The Android shell: `ServerService`, `MainActivity` (WebView, file picker, shared files), `BootReceiver`, `Core` (the PNG decoder: BitmapFactory). |
| `tools/parity.sh` | Runs the core's server on the PC and `tile-origin/server.py` side by side on GPX files: the route and plan (8 and 16 steps) and tiles along it (north up and turned) must be the same, character for character. |

Testing without a phone and watch:

```bash
android/build.sh -d                   # the core's server on this PC (127.0.0.1:8770) in place of tile-origin, then
watch/build.sh -s                     # the simulator talks to it as the watch to the phone
android/tools/setup-sdk.sh -e         # once: the Android emulator and an Android 15 image (AVD "companion")
android/build.sh -e                   # the whole app in the emulator (headless), this PC's 127.0.0.1:8770 forwarded to it:
watch/build.sh -m -a map              # the Garmin simulator then talks to the app in the emulator (DEVICES=... for the others)
```

Checked so far (December 2026): unit tests; parity with `tile-origin/server.py` on five routes (identical); the
app in an Android 15 emulator (page, notification, a GPX opened with the app, the pre-load); and the Connect IQ
simulator against the app in the emulator: the Map script on the Instinct 2, 2X, 3 Solar and E 45 mm and a run around
Lake Bled on the Instinct 2, every request answered (only Garmin Connect's own part is left out). Not checked: a real phone and watch.

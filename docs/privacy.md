# Privacy policy: Instinct Map (watch app and Android companion)

Effective 24 December 2026. This policy covers the watch app "Instinct Map" (Garmin Connect IQ) and the Android app "Instinct Map",
distributed on Google Play and as an APK on this repository's releases page. They are
developed by OndraJC (github.com/OndraJC) as a free, open-source hobby project.

## Summary

- The app has **no account, no analytics, no advertising, no crash reporting and no tracking**.
- Your routes stay on your phone. The developer receives no data from the app.
- To show maps, the app downloads map tiles from **OpenTopoMap**. Those requests reveal which map area is being
  loaded, and your IP address, to OpenTopoMap.

## The watch app

- It uses the watch's **GPS** to show where you are on the map, and the **sensors** (heart rate) on the data page.
- With Run, Walk or Bike it **records an activity** (position, time, heart rate and so on). The activity is saved on
  the watch and syncs to your Garmin Connect account as any Garmin activity does, under Garmin's privacy policy.
- It keeps the route and pieces of the map in the watch's storage.
- It asks only the Android app on your phone (`127.0.0.1`, through Garmin Connect) for the route and the map. The
  requests say which map tiles are wanted, so they reveal roughly where you are to that app, and through it to
  OpenTopoMap when a tile has to be downloaded.
- The developer receives nothing from the watch.

The rest of this policy is about the Android app.

## What the app does

The app runs a small web server on your phone, reachable only at the address `127.0.0.1` (the phone itself, not
the network). Your Garmin watch app ("Instinct Map") fetches its route and map tiles from it, through the Garmin
Connect app on the same phone. The app's own screen is a page served by the same local server.

## Data stored on your phone

- **Routes**: the GPX files you add (shared to the app, opened with it, or uploaded on its page), and which one
  is active.
- **Map tiles**: map images downloaded from OpenTopoMap and the black-and-white tiles made from them for the
  watch, kept so the map works later without a signal. Tiles older than a month are deleted and downloaded again
  when needed.
- **Path data**: the downloaded squares for route planning.
- **Settings**: for example whether you were already asked about battery optimisation.

All of it is stored in the app's private storage, is not backed up (Android backup is turned off for this app)
and is deleted when you uninstall the app. You can delete routes in the app at any time.

The local server has no password. Another app installed on the same phone could connect to `127.0.0.1` and read
your routes or tiles from it while the app is running. Devices on your Wi-Fi or mobile network cannot reach it.

## Data sent off your phone

- **OpenTopoMap** (tile.opentopomap.org): the app downloads map tiles over HTTPS, both to pre-load the map
  along your active route, or 20 km around a place when you ask for it, and when your watch shows an area that is not stored yet. Each request contains the
  tile's position (which reveals the map area, and so roughly where your route or your watch is), your IP
  address and the app's name and version. OpenTopoMap is an independent service; see opentopomap.org for its
  terms.
- **Other map types** (optional, Google Play version 0.1.0-beta.3 and later): if you choose the Street or
  Cycling map, or switch on Hiking trails, the app's page loads tiles from tile.openstreetmap.org, CyclOSM
  (hosted by OpenStreetMap France) or waymarkedtrails.org. Those requests contain the tile's position, your IP
  address and the app's name. These are independent services with their own terms.
- **brouter.de** (route planning, "follow paths"): paths are found on your phone. The app only downloads path data
  files from brouter.de, for the 1 degree squares (about 100 km) your route crosses. Those requests show roughly which
  region you are planning in, and your IP address. The points you tap are not sent. (Versions up to 0.1.0-beta.12 sent
  them to brouter.de.)
- **api.open-meteo.com** (route planning): 100 positions along the planned route are sent to Open-Meteo to draw
  its height profile, with your IP address.
- **unpkg.com**: the app's page loads the Leaflet map library from this public content delivery network. The
  request contains your IP address and no route or location data.
- **Garmin**: your watch talks to this app through Garmin's Connect app and Bluetooth. Garmin's own privacy
  policy covers what Garmin Connect does. This app sends nothing to Garmin.

The developer runs no server for this app and receives none of this data.

## Permissions

- **Internet**: to download map tiles, path data and height profiles.
- **Foreground service** and **notifications**: to keep the local server running, with a notification, while
  the phone's screen is off, so the watch can get its map. The notification has a Stop button.
- **Run at startup**: to start the local server again after the phone restarts.

- **Location** (optional, Google Play version 0.1.0-beta.2 and later): used only while the app is open and no
  route is active, to show the map around you. Your position stays on the phone; it is not stored or sent to the
  developer. The map tiles of that area are downloaded from OpenTopoMap, as described above. You can refuse the
  permission; everything else works without it.

The app does not request contacts, camera, microphone or storage permissions.

## Children

The app is not directed at children under 13.

## Changes

Changes to this policy are published in this file; its history is on GitHub.

## Contact

Questions: open an issue at https://github.com/OndraJC/instinct-map/issues, or use the developer contact email
shown on the app's Google Play listing.

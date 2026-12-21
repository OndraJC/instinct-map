# Privacy policy: Instinct Map companion (Android)

Effective 21 December 2026. This policy covers the Android app "Instinct Map" (package
`app.instinctmap.companion`), distributed on Google Play and as an APK on this repository's releases page. The
app is developed by OndraJC (github.com/OndraJC) as a free, open-source hobby project.

## Summary

- The app has **no account, no analytics, no advertising, no crash reporting and no tracking**.
- Your routes stay on your phone. The developer receives no data from the app.
- To show maps, the app downloads map tiles from **OpenTopoMap**. Those requests reveal which map area is being
  loaded, and your IP address, to OpenTopoMap.

## What the app does

The app runs a small web server on your phone, reachable only at the address `127.0.0.1` (the phone itself, not
the network). Your Garmin watch app ("Instinct Map") fetches its route and map tiles from it, through the Garmin
Connect app on the same phone. The app's own screen is a page served by the same local server.

## Data stored on your phone

- **Routes**: the GPX files you add (shared to the app, opened with it, or uploaded on its page), and which one
  is active.
- **Map tiles**: map images downloaded from OpenTopoMap and the black-and-white tiles made from them for the
  watch, kept so the map works later without a signal.
- **Settings**: for example whether you were already asked about battery optimisation.

All of it is stored in the app's private storage, is not backed up (Android backup is turned off for this app)
and is deleted when you uninstall the app. You can delete routes in the app at any time.

The local server has no password. Another app installed on the same phone could connect to `127.0.0.1` and read
your routes or tiles from it while the app is running. Devices on your Wi-Fi or mobile network cannot reach it.

## Data sent off your phone

- **OpenTopoMap** (tile.opentopomap.org): the app downloads map tiles over HTTPS, both to pre-load the map
  along your active route and when your watch shows an area that is not stored yet. Each request contains the
  tile's position (which reveals the map area, and so roughly where your route or your watch is), your IP
  address and the app's name and version. OpenTopoMap is an independent service; see opentopomap.org for its
  terms.
- **unpkg.com**: the app's page loads the Leaflet map library from this public content delivery network. The
  request contains your IP address and no route or location data.
- **Garmin**: your watch talks to this app through Garmin's Connect app and Bluetooth. Garmin's own privacy
  policy covers what Garmin Connect does. This app sends nothing to Garmin.

The developer runs no server for this app and receives none of this data.

## Permissions

- **Internet**: to download map tiles.
- **Foreground service** and **notifications**: to keep the local server running, with a notification, while
  the phone's screen is off, so the watch can get its map. The notification has a Stop button.
- **Run at startup**: to start the local server again after the phone restarts.

The app does not request your location, contacts, camera, microphone or storage permissions.

## Children

The app is not directed at children under 13.

## Changes

Changes to this policy are published in this file; its history is on GitHub.

## Contact

Questions: open an issue at https://github.com/OndraJC/instinct-map/issues, or use the developer contact email
shown on the app's Google Play listing.

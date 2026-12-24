# BRouter's routing engine

Java sources of [BRouter](https://github.com/abrensch/brouter) v1.7.11 (commit ddceb13), MIT
(`src/main/resources/brouter/LICENSE`, shipped in the app): the `src/main/java` of brouter-util, -codec,
-expressions, -mapaccess and -core, with `misc/profiles2/{hiking-mountain.brf,lookups.dat}`.

One change, in `btools/mapaccess/OsmFile.java` (marked "Instinct Map"): a 1 degree square that was not
downloaded (all zeros in the sparse file) counts as empty.

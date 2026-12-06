-- routes uploaded through the web manager
CREATE TABLE routes (
  id          TEXT PRIMARY KEY,
  name        TEXT NOT NULL,
  created_at  INTEGER NOT NULL,      -- epoch ms
  distance_m  REAL NOT NULL,
  ascent_m    REAL NOT NULL,
  point_count INTEGER NOT NULL,      -- points of the stored (simplified) route
  turn_count  INTEGER NOT NULL,
  options     TEXT NOT NULL,         -- JSON ProcessOptions used (reversed, waypointsAsTurns)
  gpx         BLOB NOT NULL,         -- original GPX, gzip compressed by the browser
  payload     TEXT NOT NULL          -- JSON {c, d} (src/route/watchFormat.ts), the Instinct route is derived from it
);

-- sync state, key -> value: active_route_id, active_version, last_ui_at, watch_seen_at, watch_version
CREATE TABLE state (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

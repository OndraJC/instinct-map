# InstinctMap Worker

Cloudflare Worker (TypeScript, [Hono](https://hono.dev), D1) for the InstinctMap Garmin Instinct 2 app
(`../watch`). It serves:

- a **web manager** (Leaflet, OpenTopoMap preview): upload GPX files, preview them, rename / reverse, delete,
  download the original, and pick the route that is on the watch;
- two **watch endpoints**: the active route and 1-bit map tiles.

The full setup (Cloudflare Access, service token, tile origin, tunnel) is described in
[../docs/infrastructure.md](../docs/infrastructure.md).

## How it works

GPX processing (parsing, turn detection, Douglas-Peucker reduction to 400 points / 100 turns, EPSG:3857
projection; `src/route/`) runs **in the browser**, bundled into `public/app.js`, so the Worker stays within the
free plan's CPU limit. The browser uploads the processed route (`{c: [x, y, alt, ...], d: [packed turns]}`, the
"payload") together with the original GPX, gzip-compressed; the Worker validates and stores both in D1. The
Instinct route is derived from the stored payload on each request (`src/instinct/route.ts` `instinctRoute`).

The preview map loads OpenTopoMap tiles directly in the browser
(`https://{s}.tile.opentopomap.org/{z}/{x}/{y}.png`, max zoom 17).

### Watch API

`GET /api/watch/i2/route?have=<version>&rn=<8|16>`

- No active route: `{"v": "", "c": <s>}`.
- The watch already has the active route (`have` equals the version and `rn` matches): `{"v", "c"}`.
- Otherwise the route: `{"v", "n", "p", "rn", "rr", "c"}`
  - `v` route version (string), `n` name (max 40 characters);
  - `p` points as Web Mercator pixels at zoom 20: `[x0, y0, dx1, dy1, ...]` (the first point absolute, then
    deltas), at most 300 points including the route-up ramp points;
  - `rn` rotation steps of the route-up plan: 16 (default, also when `rn` is missing) or 8 when the watch asks
    for `rn=8`; a watch holding a plan with other steps gets the route again;
  - `rr` the route-up plan `[i0, r0, i1, r1, ...]`: from point `i` on, rotation `r` of `rn`
    (`src/instinct/rotation.ts`);
  - `c` seconds until the next check: 60 while the web manager was used in the last 15 minutes, otherwise
    1200 (`last_ui_at` in the `state` table).

A request with `rn` (the watch app always sends it) records the watch's check-in (`watch_seen_at`,
`watch_version`, written at most every 5 minutes unless the version changed), which the web manager shows.

`GET /api/watch/i2/tile?z=&x=&y=[&r=&rn=][&f=c]`

A 128 px 1-bit map tile at zoom 1-17: tile `(x, y)` is a quarter of the 256 px OpenTopoMap tile
`(x >> 1, y >> 1)`. The pixels are encoded as map-font strings (`src/instinct/fontcode.ts`: `U+0100 + b` an 8 px
literal, `U+0200 + n` n white pixels, `U+0300 + n` n black pixels).

- Default format: `{"t": "<all rows>", "n": [row lengths]}`.
- `f=c` (cut format, used by the watch app): `{"t": [5 strings]}`; string `c` holds rows `c, c+5, ...`
  joined with `\n`, so the watch draws a tile with 5 `drawText()` calls.
- `r`, `rn`: a route-up tile, rotation `r` of `rn` steps, on that rotation's own tile grid (reduced, e.g. 2 of
  16 = 1 of 8). Only the tile origin makes these.

Tiles are kept in the Cache API (30 days). On a miss:

1. The **tile origin** (`TILE_ORIGIN`, `../tile-origin`) is asked with the header `X-Tile-Key: TILE_ORIGIN_KEY`
   (2.5 s timeout, 10 s for a rotated tile). Response header `X-Tile-Source: origin`.
2. North up, when there is no origin or it fails: the Worker downloads the OpenTopoMap tile, decodes the PNG and
   converts the requested quarter itself (`src/instinct/png.ts`, `convert.ts`). `X-Tile-Source: worker`. This
   fallback has visible seams at tile edges (the origin converts with a margin) and can exceed the free plan's
   10 ms CPU per request on a cold isolate.
3. Rotated, without a working origin: `503` when the origin is down (the watch goes north up), `504` when it
   was too slow, `502` when it answered with an error.

Other errors: `400` bad tile or rotation, `404` the source has no tile, `502` the source failed.

### Web manager API

| Method and path | What |
|---|---|
| `GET /api/routes` | `{activeId, routes: [{id, name, createdAt, distanceM, ascentM, pointCount, turnCount, options}]}` |
| `POST /api/routes` | multipart: `meta` (JSON `{name, distanceM, ascentM, options, payload}`), `gpx` (gzip) → `{id}` |
| `GET /api/routes/:id` | one route with its `payload` |
| `PUT /api/routes/:id` | rename / replace the processed data (JSON as `meta`) |
| `DELETE /api/routes/:id` | delete (clears the active route if it was this one) |
| `GET /api/routes/:id/gpx` | the original GPX, gzip compressed |
| `PUT /api/active` | `{id}` or `{id: null}`: the route on the watch |
| `GET /api/status` | `{activeId, version, watch: {seenAt, version}}` (`version` `""` = no route) |

Every change to the active route bumps its version, so the watch downloads it at the next check.

### Auth

Cloudflare Access protects the Worker's whole hostname; the Worker checks the `Cf-Access-Jwt-Assertion` JWT
again (team domain `ACCESS_TEAM_DOMAIN`, audience `ACCESS_AUD`). With either of them empty every request is
refused with 401.

- A person logging in through Access (a JWT with an email) may use everything.
- A **service token** (non-human identity: the watch, and the tile origin's warmer) may only use `/api/watch/*`;
  anything else is 403. The watch sends `CF-Access-Client-Id` / `CF-Access-Client-Secret`.
- `DEV_NO_AUTH=1` skips the check (local development only, never in `wrangler.toml`).

## Configuration

`wrangler.toml`:

| Setting | |
|---|---|
| `routes` | commented out: a custom domain on your zone (`map.example.com`); Access cannot protect `*.workers.dev` |
| `[[d1_databases]]` | binding `DB`, `database_name = "instinct-map-db"`, `database_id` from `npx wrangler d1 create instinct-map-db` |
| `ACCESS_TEAM_DOMAIN` | your Zero Trust team name (`<team>.cloudflareaccess.com`) |
| `ACCESS_AUD` | the Application Audience (AUD) tag of the Access application |
| `TILE_ORIGIN` | e.g. `https://tiles-origin.example.com`; empty = no origin (north-up tiles converted by the Worker, no route-up tiles) |

Secret: `TILE_ORIGIN_KEY`, the shared key the origin expects in `X-Tile-Key`
(`printf '%s' "$KEY" | npx wrangler secret put TILE_ORIGIN_KEY`, or `scripts/deploy.sh`).

D1 schema: `migrations/0001_init.sql` (`routes`, and `state` for the active route, its version, the last use of
the web manager and the watch's check-in).

## Layout

| Path | What |
|---|---|
| `src/index.ts` | Worker: Access JWT check, routes API, watch endpoints |
| `src/route/` | GPX → stored route (shared by the browser bundle and the tests) |
| `src/instinct/` | Instinct route format and route-up plan, PNG decoder, 1-bit conversion, map-font encoding, tiles |
| `src/ui/main.ts` | Web manager (Leaflet), bundled with esbuild into `public/app.js` |
| `public/` | Static assets (`index.html`, `style.css`, generated `app.js`) |
| `migrations/` | D1 schema |
| `scripts/deploy.sh` | Deploy from environment variables |
| `test/` | vitest: route processing, Instinct route / tiles / tile origin, Worker API |

## Local development

```sh
npm install
printf 'DEV_NO_AUTH=1\n' > .dev.vars       # no Access locally (.dev.vars is git-ignored)
npm run migrate:local                      # local D1
npm run dev                                # builds the UI, wrangler dev on http://localhost:8787
```

To try the tile origin locally add `TILE_ORIGIN=...` and `TILE_ORIGIN_KEY=...` to `.dev.vars`.

## Tests

```sh
npm test            # vitest
npm run typecheck   # tsc
npm run build:ui    # esbuild bundle of the web manager
```

## Deploy

1. `npx wrangler d1 create instinct-map-db` and put its id into `wrangler.toml` (`database_id`).
2. Set up Cloudflare Access for your hostname and fill `ACCESS_TEAM_DOMAIN` / `ACCESS_AUD`; uncomment `routes`
   with your hostname (see [../docs/infrastructure.md](../docs/infrastructure.md)).
3. Optionally set `TILE_ORIGIN` to your tile origin.
4. Run:

```sh
export CLOUDFLARE_API_TOKEN=...        # Workers Scripts + D1 edit (+ Workers Routes for a custom domain)
export TILE_ORIGIN_KEY=...             # optional: pushed as the Worker secret
scripts/deploy.sh                      # D1 migrations (remote), UI bundle, wrangler deploy, secret
```

`CLOUDFLARE_ACCOUNT_ID` is needed when the token can see more than one account.

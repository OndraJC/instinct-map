# Infrastructure: how to set it up

This is the **cloud variant**. The other variant, the **Android companion** ([../android](../android/README.md),
alpha, first tested with a real phone and watch in December 2026), needs none of this: the phone is the server. Both are early stage, for testing.

Written so that a person or an agent can build the whole thing from scratch: on Cloudflare (what it was built
and tested on), or somewhere else. Nothing here names a real account: replace every `example.com` value with
your own.

## What has to exist

| Piece | Needed for | Reference implementation |
|---|---|---|
| An HTTPS endpoint the watch can reach, with a valid certificate | everything | Cloudflare Worker on your own domain |
| Auth: people for the web manager, a static header pair for the watch | keeping your routes and tile server private | Cloudflare Access (login + service token) |
| A small database (routes, active route) | the route | Cloudflare D1 (SQLite) |
| A tile cache | speed, and sparing OpenTopoMap | Cloudflare Cache API, plus the origin's disk cache |
| A tile origin that converts and turns tiles (Python, numpy, scipy, pillow) | the route-up map | `tile-origin/server.py` on any small Linux server, behind a Cloudflare Tunnel |

The watch reaches the internet only through the phone's Garmin Connect app, with HTTPS and JSON. A real watch
refuses plain HTTP (the simulator accepts `http://127.0.0.1`). The watch can send fixed headers, which is how it
authenticates.

## Option A: Cloudflare (the tested setup)

```
watch ── phone ── https://map.example.com  (Access: login or service token)
                       Worker "instinct-map" ─ D1 "instinct-map-db"
                       │  /api/watch/i2/tile miss ── https://tiles-origin.example.com + X-Tile-Key
                       │                                (Cloudflare Tunnel, no open port)
                       │                                server: cloudflared ─► 127.0.0.1:8770 server.py
                       ▼                                                          └─► tile.opentopomap.org
                 web manager (static assets of the Worker)
```

Everything except the server fits the Cloudflare free plan. With the origin up, the Worker only forwards and
caches (under 1 ms of CPU per request). Without the origin it converts north-up tiles itself, about 6 ms of CPU
on average with some over the free plan's 10 ms limit, and it has no route-up tiles.

### 1. Domain

A zone on Cloudflare (`example.com`). Access can protect only a hostname on your own zone, not `*.workers.dev`.

### 2. D1 and the Worker

```sh
cd worker
npm install
npx wrangler login                          # or export CLOUDFLARE_API_TOKEN (Workers, D1 and Routes edit)
npx wrangler d1 create instinct-map-db      # put the printed database_id into wrangler.toml
npx wrangler d1 migrations apply instinct-map-db --remote
```

In `wrangler.toml`:
- uncomment `routes = [{ pattern = "map.example.com", custom_domain = true }]` with your hostname;
- set `database_id`;
- set `ACCESS_TEAM_DOMAIN` and `ACCESS_AUD` (step 3);
- set `TILE_ORIGIN` (step 4), or leave it empty for north-up only.

Then `npm run build:ui` and `npx wrangler deploy`, or `scripts/deploy.sh`.

### 3. Cloudflare Access (Zero Trust)

1. Zero Trust → Settings: note your **team name**, the `<team>` in `<team>.cloudflareaccess.com`. That is
   `ACCESS_TEAM_DOMAIN`.
2. Access → Service credentials → **Service token** for the watch, e.g. `instinct-watch`. Save the Client ID and
   Client Secret (shown once).
3. Access → Applications → **Self-hosted** application for `map.example.com`, with two policies:
   - **Allow**: your login (e.g. emails equal to your address) for the web manager.
   - **Service Auth** (decision "non_identity"): include the service token, so the watch gets in without a login
     page.
4. Copy the application's **AUD tag** into `ACCESS_AUD`.

The Worker verifies the `Cf-Access-Jwt-Assertion` header against the team's keys. A token with an email is a
person (everything allowed); a service token may only use `/api/watch/…`. With `ACCESS_*` empty it refuses
everything, except with `DEV_NO_AUTH=1` (local development only).

### 4. The tile origin (any small server)

Requirements: Debian or Ubuntu, Python 3.10+, about 100 MB of memory, root over SSH. It needs outbound HTTPS
only.

1. Zero Trust → Networks → Tunnels → **Create a tunnel** (cloudflared). Copy its **token**. Don't install
   anything from the dashboard: `deploy.sh` does that.
2. Pick a shared key: `openssl rand -base64 32`.
3. Deploy:
   ```sh
   VPS_HOST=root@203.0.113.10 TILE_KEY=<key> TUNNEL_TOKEN=<token> tile-origin/deploy.sh
   ```
   It installs `python3-numpy python3-scipy python3-pil cloudflared`, a system user, and two hardened systemd
   services:
   - `instinct-tiles`: `server.py`, `TILES_ONLY=1`, on 127.0.0.1:8770, capped at 300 MB and 80 % CPU;
   - `instinct-tunnel`: cloudflared, outbound only.

   It touches nothing else on the server.
4. Route a hostname to the tunnel. Either do it in the dashboard (the tunnel's Public Hostname
   `tiles-origin.example.com` → `http://localhost:8770`), or run:
   ```sh
   CLOUDFLARE_API_TOKEN=<token with Zone DNS edit + Tunnel edit> \
     tile-origin/tunnel-dns.sh <account id> <tunnel id> tiles-origin.example.com example.com
   ```
5. In the Worker: set `TILE_ORIGIN = "https://tiles-origin.example.com"` in `wrangler.toml`, then
   `printf %s '<key>' | npx wrangler secret put TILE_ORIGIN_KEY`, and deploy.

Don't put Access in front of the tile origin hostname. The key guards it: it answers 403 without the key.

Optional warm-up: with `WARM_BASE=https://map.example.com` and a service token
(`CF_ACCESS_CLIENT_ID` / `CF_ACCESS_CLIENT_SECRET`) passed to `deploy.sh`, the origin checks the active route
every 10 minutes. For a new route it requests every tile near it at zoom 12–17, through the Worker, 4 a second.

### 5. Build the watch app

```sh
INSTINCT_API_BASE=https://map.example.com \
CF_ACCESS_CLIENT_ID=<id> CF_ACCESS_CLIENT_SECRET=<secret> watch/build.sh -c -r
```

Copy `watch/bin/InstinctMap.prg` to `GARMIN/Apps/` on the watch over USB. The PRG contains the service token: don't
share it. To revoke a watch, rotate or delete the service token.

### 6. Check it

```sh
H=(-H "CF-Access-Client-Id: <id>" -H "CF-Access-Client-Secret: <secret>")
curl -s "${H[@]}" "https://map.example.com/api/watch/i2/route?have=&rn=8" | head -c 300
curl -s "${H[@]}" "https://map.example.com/api/watch/i2/tile?z=14&x=17676&y=11103&f=c" | head -c 200
curl -s "${H[@]}" "https://map.example.com/api/watch/i2/tile?z=14&x=100&y=200&r=3&rn=8&f=c" -o /dev/null -w "%{http_code}\n"
```

The first returns a route once you have uploaded one and made it active in the web manager. The tiles answer
200 with `{"t": [5 strings]}`; a turned tile answers 503 without a tile origin. The tile response carries an
`X-Tile-Source: origin|worker` header.

## Option B: without Cloudflare

`tile-origin/server.py` alone already implements the whole backend: the web manager (`/`, GPX upload, the active
route), `/api/watch/i2/route` and `/api/watch/i2/tile` with rotation and the cut format. It is what the simulator
uses. It has **no authentication** and plain HTTP, so on a public server:

1. Run it as a service (as in `tile-origin/deploy.sh`, but without `TILES_ONLY=1` and without the tunnel),
   listening on 127.0.0.1.
2. Put a reverse proxy in front of it (Caddy, nginx) with a real certificate. The proxy must:
   - require a secret header on `/api/watch/` (e.g. `X-Watch-Key`), and
   - protect the web manager with a login (basic auth, or your SSO).
3. Build the watch with that header. `build.sh -c` sends `CF-Access-Client-Id` / `CF-Access-Client-Secret`,
   so either check those two header names in the proxy, or change `API_HEADERS` in the generated `Backend.mc`
   (`build.sh`).

What you lose compared with option A:
- the web manager of `server.py` is simpler (no rename or reverse);
- its route data lives in `tile-origin/data/` on disk;
- there is no edge cache: each tile comes from the server's disk cache, which is fine for one watch.

The JSON formats are in [how-it-works.md](how-it-works.md#what-the-watch-gets). Any other implementation
(another language, another host) has to produce exactly those, and the tile encoding of `fontcode.py`.

## Local development (simulator)

```sh
tile-origin/run.sh          # http://127.0.0.1:8770/: upload a GPX, make it active
watch/build.sh -s           # build and run in the Connect IQ simulator
```

Worker locally: `cd worker && npm run build:ui && DEV_NO_AUTH=1 npx wrangler dev` (see `worker/README.md`).

## Operating the tile origin

```sh
systemctl status instinct-tiles instinct-tunnel
journalctl -u instinct-tiles -f          # warm-up progress, errors
curl -s http://127.0.0.1:8770/health     # {"ok":true,"source":"otm","method":"lines"}
rm -rf /var/cache/instinct-tiles/out     # re-convert everything (after a converter change)
```

The disk cache grows with use (a 6.5 km route about 10 MB) and is safe to delete.

To remove it: `systemctl disable --now instinct-tiles instinct-tunnel`, then delete:
- the two units in `/etc/systemd/system/` and `/etc/instinct-tiles.env`, `/etc/instinct-tunnel.env`;
- `/opt/instinct-tiles` and `/var/cache/instinct-tiles`;
- the user `instinct-tiles` and `/etc/apt/sources.list.d/cloudflared.list`.

Then delete the tunnel and its DNS record, and empty `TILE_ORIGIN` in the Worker.

## Secrets

| Secret | Where it lives |
|---|---|
| Access service token (id + secret) | compiled into the watch PRG; optionally the origin's warm-up env file |
| `TILE_ORIGIN_KEY` / `TILE_KEY` (the same value) | Worker secret; `/etc/instinct-tiles.env` on the server (root, 0600) |
| Tunnel token | `/etc/instinct-tunnel.env` on the server (root, 0600) |
| Cloudflare API token | only where you run `wrangler` / `tunnel-dns.sh` |

None of them belongs in the repository. The scripts read them from environment variables.

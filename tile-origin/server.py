"""Local development backend for the Instinct 2 app: the active route and 1-bit map tiles.

    tile-origin/run.sh        (map source: OpenTopoMap)

Watch API (JSON, plain HTTP is fine for the simulator):
    GET /api/watch/i2/route?have=<v> {"v", "n", "p": [x0, y0, dx1, dy1, ...], "c"} or {"v", "c"} if unchanged
                                    p: Web Mercator pixels at zoom 20, then deltas; c: seconds to next check
    GET /api/watch/i2/tile?z=&x=&y= {"t", "n"}: one TILE x TILE tile, its rows as map-font strings (fontcode.py)
                                    concatenated in t, n = the length of each row in characters
        ...&r=&rn=                  the tile of a route-up map turned by rotation r of rn (rotation.py): x, y
                                    on that rotation's own tile grid; the route reply carries "rn" and the
                                    plan "rr" = [point index, rotation, ...]
Web manager:
    GET /                           routes, upload, active route, the 1-bit map as the watch sees it

Tile origin mode (a server, deploy.sh, behind a Cloudflare Tunnel; the Worker forwards its tile misses here):
    TILES_ONLY=1    only /api/watch/i2/tile and /health
    TILE_KEY=...    requests must carry X-Tile-Key: <the same value> (the Worker's TILE_ORIGIN_KEY)
    WARM_BASE=https://map.example.com + CF_ACCESS_CLIENT_ID / CF_ACCESS_CLIENT_SECRET: warm the tiles
                    along the active route through the Worker (warm.py)
Converted tiles are kept in cache/out/ as well, so a restart does not convert them again.
    GET /tile/<z>/<x>/<y>.png       the same 1-bit tile as a PNG (TILE px grid, Leaflet tileSize = TILE)
    GET /src/<z>/<x>/<y>            the colour source tile (256 px) from the disk cache: the page's default view
"""
import hashlib
import hmac
import io
import json
import math
import os
import re
import sys
import threading
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import convert  # noqa: E402
import fontcode  # noqa: E402
import gpx  # noqa: E402
import rotation  # noqa: E402
import warm  # noqa: E402

HERE = Path(__file__).resolve().parent
DATA = HERE / "data"
ROUTES = DATA / "routes"
CACHE = Path(os.environ.get("TILE_CACHE") or HERE / "cache")  # the VPS service: /var/cache/instinct-tiles
TILE = 128  # watch tile size in pixels; must match TILE in watch/source/Config.mc
PAD = 16  # context around a tile for the conversion, so neighbouring tiles join without seams
UA = "instinct-map-dev/0.1"

SOURCES = {
    "otm": dict(url="https://tile.opentopomap.org/{z}/{x}/{y}.png", method="lines", zmax=17),
}


def pick_source():
    name = os.environ.get("MAP_SOURCE") or "otm"
    return name, SOURCES[name]


SRC_NAME, SRC = pick_source()
TILES_ONLY = os.environ.get("TILES_ONLY") == "1"
TILE_KEY = os.environ.get("TILE_KEY", "")
METHOD = os.environ.get("MAP_METHOD", SRC["method"])
_locks = {}
_locks_guard = threading.Lock()
_last_web = 0.0  # last time the web manager was used: the watch checks more often meanwhile


# ---------------------------------------------------------------- source tiles

def source_bytes(z, x, y):
    """the source tile as the source sent it (PNG or JPEG), cached on disk; b"" where it has none"""
    n = 1 << z
    if not (0 <= y < n):
        return b""
    x %= n
    path = CACHE / SRC_NAME / str(z) / str(x) / f"{y}.img"
    with _locks_guard:
        lock = _locks.setdefault(path, threading.Lock())
    with lock:
        if not path.exists():
            url = SRC["url"].format(z=z, x=x, y=y, key=os.environ.get(SRC.get("key", ""), ""))
            try:
                with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": UA}), timeout=20) as r:
                    data = r.read()
            except urllib.error.HTTPError as e:
                if e.code != 404:
                    raise
                data = b""
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        return path.read_bytes()


def source_tile(z, x, y):
    """256 px colour tile (RGB); white where the source has none."""
    data = source_bytes(z, x, y)
    if not data:
        return Image.new("RGB", (256, 256), "white")
    img = Image.open(io.BytesIO(data)).convert("RGB")
    return img if img.size == (256, 256) else img.resize((256, 256), Image.LANCZOS)


# source tiles of one watch tile are fetched at the same time (each may take OpenTopoMap a second or more to
# render): a few connections, as a browser would open
_fetch = ThreadPoolExecutor(4)


def paste_sources(z, sx0, sy0, sx1, sy1):
    """the source tiles sx0..sx1 x sy0..sy1 side by side on one canvas"""
    cells = [(sx, sy) for sx in range(sx0, sx1 + 1) for sy in range(sy0, sy1 + 1)]
    imgs = _fetch.map(lambda c: source_tile(z, c[0], c[1]), cells)
    canvas = Image.new("RGB", ((sx1 - sx0 + 1) * 256, (sy1 - sy0 + 1) * 256), "white")
    for (sx, sy), img in zip(cells, imgs):
        canvas.paste(img, ((sx - sx0) * 256, (sy - sy0) * 256))
    return canvas


@lru_cache(maxsize=1024)
def bw_tile(z, x, y):
    """The watch tile (x, y) on the TILE px grid at zoom z as a bool array, True = black."""
    left, top = x * TILE - PAD, y * TILE - PAD
    size = TILE + 2 * PAD
    sx0, sy0 = left // 256, top // 256
    sx1, sy1 = (left + size - 1) // 256, (top + size - 1) // 256
    canvas = paste_sources(z, sx0, sy0, sx1, sy1)
    ox, oy = left - sx0 * 256, top - sy0 * 256
    region = canvas.crop((ox, oy, ox + size, oy + size))
    black = convert.METHODS[METHOD](region, (left, top))
    return black[PAD:PAD + TILE, PAD:PAD + TILE]


@lru_cache(maxsize=256)
def bw_tile_rot(z, i, j, r, n):
    """Tile (i, j) of the route-up map turned by rotation r of n (rotation.py): the colour source is turned
    first (bicubic), then converted, so the 1-bit result is as sharp as north up."""
    size = TILE + 2 * PAD
    u0, v0 = i * TILE - PAD, j * TILE - PAD
    corners = [rotation.from_frame(u0 + du, v0 + dv, r, n) for du in (0, size) for dv in (0, size)]
    xs, ys = [c[0] for c in corners], [c[1] for c in corners]
    # the source tiles under the turned square, and 3 px around it for the bicubic filter (1-4 tiles)
    sx0, sy0 = math.floor((min(xs) - 3) / 256), math.floor((min(ys) - 3) / 256)
    sx1, sy1 = math.floor((max(xs) + 3) / 256), math.floor((max(ys) + 3) / 256)
    canvas = paste_sources(z, sx0, sy0, sx1, sy1)
    a = rotation.angle(r, n)
    c, s = np.cos(a), np.sin(a)
    # output pixel (X, Y) = frame (u0 + X, v0 + Y) -> world -> canvas
    coeffs = (c, -s, u0 * c - v0 * s - sx0 * 256, s, c, u0 * s + v0 * c - sy0 * 256)
    region = canvas.transform((size, size), Image.AFFINE, coeffs, resample=Image.BICUBIC, fillcolor="white")
    black = convert.METHODS[METHOD](region, (u0, v0))
    return black[PAD:PAD + TILE, PAD:PAD + TILE]


def tile_json(z, x, y, r=0, n=1):
    """{"t": all rows in one string, "n": the length of each row in characters}: one string and an array
    of numbers parse in far less watch memory than one string per row. Kept on disk once converted.
    r of n: a route-up tile (rotation.py)."""
    r, n = rotation.reduce(r, n) if r else (0, 1)
    rot = f"-rot{n}.{r}" if r else ""
    path = CACHE / "out" / f"{SRC_NAME}-{METHOD}-{TILE}-f{fontcode.VERSION}{rot}" / str(z) / str(x) / f"{y}.json"
    if path.exists():
        return path.read_bytes()
    black = bw_tile_rot(z, x, y, r, n) if r else bw_tile(z, x, y)
    rows = [fontcode.encode_row(row) for row in black.tolist()]
    body = json.dumps({"t": "".join(rows), "n": [len(r) for r in rows]},
                      ensure_ascii=False, separators=(",", ":")).encode()
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(f".{threading.get_ident()}.tmp")
    tmp.write_bytes(body)
    tmp.replace(path)
    return body


def tile_png(z, x, y):
    img = Image.fromarray(~bw_tile(z, x, y)).convert("1")
    b = io.BytesIO()
    img.save(b, "PNG")
    return b.getvalue()


def tile_cut(z, x, y, r=0, n=1):
    """{"t": [CUT_N strings]}: the rows of tile_json cut on the server (fontcode.cut_rows), so the watch draws a
    tile with CUT_N drawText() calls and cuts nothing itself"""
    d = json.loads(tile_json(z, x, y, r, n))
    return json.dumps({"t": fontcode.cut_rows(d["t"], d["n"])}, ensure_ascii=False, separators=(",", ":")).encode()


# ---------------------------------------------------------------- routes

def state():
    try:
        return json.loads((DATA / "state.json").read_text())
    except (FileNotFoundError, ValueError):
        return {}


def save_state(s):
    DATA.mkdir(parents=True, exist_ok=True)
    (DATA / "state.json").write_text(json.dumps(s, indent=2))


def safe_name(name):
    name = os.path.basename(name or "")
    if not re.fullmatch(r"[\w .()+-]{1,80}\.gpx", name, re.UNICODE):
        raise ValueError("bad file name")
    return name


def watch_points(latlons, n=rotation.ROT_N):
    """The route the watch gets: points and the route-up plan with its ramps (a point added at each step), at
    most gpx.MAX_POINTS points in all: a long route is simplified more, down to MIN_POINTS; if the ramps still
    do not fit (very many turns), no ramps: the map turns at once at each turn. Must match instinctRoute in
    worker/src/instinct/route.ts."""
    limit = gpx.MAX_POINTS
    while True:
        pts = gpx.simplify(latlons, limit)
        p, rr = rotation.with_ramps(pts, rotation.plan(pts, n), n)
        if len(p) <= gpx.MAX_POINTS:
            return p, rr
        if limit <= MIN_POINTS:
            break
        limit = max(MIN_POINTS, len(pts) - (len(p) - gpx.MAX_POINTS))
    pts = gpx.simplify(latlons)
    return pts, rotation.plan(pts, n)


MIN_POINTS = 150  # watch_points: simplified at most down to this many points to make room for the ramps


@lru_cache(maxsize=64)
def load_route(name, mtime):
    data = (ROUTES / name).read_bytes()
    title, latlons = gpx.parse(data)
    pts, rr = watch_points(latlons)
    return {
        "name": name,
        "title": title or name[:-4],
        "ver": hashlib.sha1(name.encode() + data).hexdigest()[:10],
        "points": pts,
        "rr": rr,
        "km": round(gpx.length_m(latlons) / 1000, 2),
        "latlons": latlons[:: max(1, len(latlons) // 2000)],
    }


def route(name):
    p = ROUTES / name
    return load_route(name, p.stat().st_mtime)


def list_routes():
    active = state().get("active")
    out = []
    for p in sorted(ROUTES.glob("*.gpx")):
        try:
            r = route(p.name)
            out.append({"name": p.name, "title": r["title"], "km": r["km"], "points": len(r["points"]),
                        "active": p.name == active})
        except Exception as e:  # a broken file is listed, not fatal
            out.append({"name": p.name, "error": str(e), "active": p.name == active})
    return out


@lru_cache(maxsize=16)
def route_n(name, mtime, n):
    """test: the route with a plan of n steps (rn=8: fewer turns of the map)"""
    _, latlons = gpx.parse((ROUTES / name).read_bytes())
    return watch_points(latlons, n)


def watch_route(have, rn=None):
    check = 30 if time.time() - _last_web < 600 else 600
    active = state().get("active")
    if not active or not (ROUTES / active).exists():
        return {"v": "", "c": check}
    r = route(active)
    if have == r["ver"] and rn in (None, str(rotation.ROT_N), "8"):  # a plan of other steps: send it again
        return {"v": r["ver"], "c": check}
    n, points, rr = rotation.ROT_N, r["points"], r["rr"]
    if rn == "8":
        n = 8
        points, rr = route_n(active, (ROUTES / active).stat().st_mtime, n)
    flat, px, py = [], 0, 0
    for i, (x, y) in enumerate(points):
        flat += [x, y] if i == 0 else [x - px, y - py]
        px, py = x, y
    return {"v": r["ver"], "n": r["title"][:40], "p": flat, "rn": n, "rr": rr, "c": check}


# ---------------------------------------------------------------- HTTP

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        if os.environ.get("QUIET") != "1":
            sys.stderr.write("%s %s\n" % (time.strftime("%H:%M:%S"), fmt % args))

    def send(self, code, body, ctype="application/json; charset=utf-8"):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        global _last_web
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        try:
            if u.path == "/health":
                return self.send(200, {"ok": True, "source": SRC_NAME, "method": METHOD})
            if u.path == "/api/watch/i2/tile" and TILE_KEY and not hmac.compare_digest(
                    self.headers.get("X-Tile-Key", "").encode(), TILE_KEY.encode()):
                return self.send(403, {"error": "forbidden"})
            if TILES_ONLY and u.path != "/api/watch/i2/tile":
                return self.send(404, {"error": "not found"})
            if u.path == "/api/watch/i2/route":
                return self.send(200, watch_route(q.get("have", ""), q.get("rn")))
            if u.path == "/api/watch/i2/tile":
                z, x, y = int(q["z"]), int(q["x"]), int(q["y"])
                r, n = int(q.get("r", 0)), int(q.get("rn", 1))
                if not (3 <= z <= SRC["zmax"]):
                    return self.send(404, {"error": "zoom"})
                if not (1 <= n <= 64 and 0 <= r < n) or max(abs(x), abs(y)) > 4 << z:
                    return self.send(400, {"error": "bad tile"})
                if q.get("f") == "c":  # cut on the server (the watch app); without f the old format
                    return self.send(200, tile_cut(z, x, y, r, n))
                return self.send(200, tile_json(z, x, y, r, n))
            _last_web = time.time()
            if u.path == "/":
                return self.send(200, (HERE / "static" / "index.html").read_bytes(), "text/html; charset=utf-8")
            m = re.fullmatch(r"/tile/(\d+)/(\d+)/(\d+)\.png", u.path)
            if m:
                return self.send(200, tile_png(*map(int, m.groups())), "image/png")
            m = re.fullmatch(r"/src/(\d+)/(\d+)/(\d+)", u.path)  # the colour source, for the web manager
            if m:
                data = source_bytes(*map(int, m.groups()))
                if not data:
                    return self.send(404, {"error": "no tile"})
                return self.send(200, data, "image/jpeg" if data[:2] == b"\xff\xd8" else "image/png")
            if u.path == "/api/routes":
                return self.send(200, {"routes": list_routes(), "source": SRC_NAME, "method": METHOD,
                                       "tile": TILE, "zmax": SRC["zmax"]})
            if u.path == "/api/route":
                r = route(safe_name(q.get("name")))
                return self.send(200, {"name": r["name"], "latlons": r["latlons"],
                                       "watch": [[x, y] for x, y in r["points"]]})
            return self.send(404, {"error": "not found"})
        except (ValueError, KeyError, FileNotFoundError) as e:
            return self.send(400, {"error": str(e)})

    def do_POST(self):
        global _last_web
        if TILES_ONLY:
            return self.send(404, {"error": "not found"})
        _last_web = time.time()
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        try:
            if u.path == "/api/routes":
                name = safe_name(q.get("name"))
                gpx.parse(body)  # refuse what does not parse
                ROUTES.mkdir(parents=True, exist_ok=True)
                (ROUTES / name).write_bytes(body)
                return self.send(200, {"ok": True})
            if u.path == "/api/active":
                s = state()
                s["active"] = safe_name(q["name"]) if q.get("name") else None
                save_state(s)
                return self.send(200, {"ok": True})
            if u.path == "/api/delete":
                name = safe_name(q.get("name"))
                (ROUTES / name).unlink(missing_ok=True)
                s = state()
                if s.get("active") == name:
                    s["active"] = None
                    save_state(s)
                return self.send(200, {"ok": True})
            return self.send(404, {"error": "not found"})
        except Exception as e:
            return self.send(400, {"error": str(e)})


def main():
    host = os.environ.get("HOST", "127.0.0.1")
    port = int(os.environ.get("PORT", "8770"))
    print(f"map source {SRC_NAME} ({METHOD}), tile {TILE} px, http://{host}:{port}/"
          + (" (tiles only)" if TILES_ONLY else "") + (" (key required)" if TILE_KEY else ""), flush=True)
    base = os.environ.get("WARM_BASE", "").rstrip("/")
    if base and os.environ.get("CF_ACCESS_CLIENT_ID"):
        headers = {"CF-Access-Client-Id": os.environ.get("CF_ACCESS_CLIENT_ID", ""),
                   "CF-Access-Client-Secret": os.environ.get("CF_ACCESS_CLIENT_SECRET", "")}
        threading.Thread(target=warm.run, args=(base, headers, lambda m: print(m, flush=True)),
                         daemon=True).start()
    ThreadingHTTPServer((host, port), Handler).serve_forever()


if __name__ == "__main__":
    main()

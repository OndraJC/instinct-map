"""Warm the tile caches along the active route (tile origin mode, see server.py).

Polls the active route from the instinct-map Worker and requests every tile within MARGIN px of it, through
the Worker: a miss there comes back here, is converted once (and kept on disk), and lands in Cloudflare's
cache, so the watch mostly gets cache hits on the run.

    WARM_BASE=https://map.example.com CF_ACCESS_CLIENT_ID=... CF_ACCESS_CLIENT_SECRET=...
"""
import json
import math
import sys
import time
import urllib.error
import urllib.request

import rotation

TILE = 128
WORLD_Z = 20
ZOOMS = (15, 16, 14, 17, 13, 12)  # the app's default zoom first
MARGIN = 96  # px around the route at each zoom
STEP = 32  # px between samples along the route
PAUSE = 0.25  # s between tile requests: easy on the Worker, this box and OpenTopoMap
POLL = 600  # s between route checks


def corridor(flat, zooms=ZOOMS, margin=MARGIN, rr=None, rn=1):
    """flat: x0, y0, dx1, dy1, ... (zoom 20 px) -> [(z, x, y, r)] of the tiles near the route, per zoom.
    rr, rn: the route-up plan (rotation.py); each stretch's tiles on its rotation's grid (r = 0: north up)."""
    pts, x, y = [], 0, 0
    for i in range(0, len(flat) - 1, 2):
        x, y = x + flat[i], y + flat[i + 1]
        pts.append((x, y))
    rots = [rotation.rotation_at(rr, i) if rr else 0 for i in range(len(pts))]
    out = []
    for z in zooms:
        s = WORLD_Z - z
        seen = set()
        zp = [(px / (1 << s), py / (1 << s)) for px, py in pts]
        samples = [(zp[0][0], zp[0][1], rots[0])]
        for i, ((ax, ay), (bx, by)) in enumerate(zip(zp, zp[1:])):
            n = max(1, int(max(abs(bx - ax), abs(by - ay)) / STEP))
            samples += [(ax + (bx - ax) * k / n, ay + (by - ay) * k / n, rots[i]) for k in range(1, n + 1)]
            if rots[i + 1] != rots[i]:  # around a step the next rotation is needed too
                samples.append((bx, by, rots[i + 1]))
        for sx, sy, r in samples:
            if r:
                sx, sy = rotation.to_frame(sx, sy, r, rn)
            for tx in range(math.floor((sx - margin) / TILE), math.floor((sx + margin) / TILE) + 1):
                for ty in range(math.floor((sy - margin) / TILE), math.floor((sy + margin) / TILE) + 1):
                    if (tx, ty, r) not in seen:
                        seen.add((tx, ty, r))
                        out.append((z, tx, ty, r))
    return out


def get(url, headers, timeout=30):
    req = urllib.request.Request(url, headers={"User-Agent": "instinct-map-tile-warm/0.1", **headers})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def run(base, headers, log=print):
    have = ""
    while True:
        try:
            route = json.loads(get(f"{base}/api/watch/i2/route?have={have}", headers))
            ver = route.get("v", "")
            if ver and ver != have and route.get("p"):
                rn = route.get("rn", 1)
                tiles = corridor(route["p"], rr=route.get("rr"), rn=rn)
                log(f"warm: route {route.get('n', '')!r} ({ver}): {len(tiles)} tiles")
                t0, bad = time.time(), 0
                for z, x, y, r in tiles:
                    try:
                        rot = f"&r={r}&rn={rn}" if r else ""
                        get(f"{base}/api/watch/i2/tile?z={z}&x={x}&y={y}{rot}", headers)
                    except (urllib.error.URLError, OSError):
                        bad += 1
                    time.sleep(PAUSE)
                log(f"warm: done in {time.time() - t0:.0f} s, {bad} failed")
            have = ver
        except Exception as e:  # keep warming later; never take the server down
            log(f"warm: {e}")
        time.sleep(POLL)


if __name__ == "__main__":
    route = json.load(sys.stdin)
    print(len(corridor(route["p"], rr=route.get("rr"), rn=route.get("rn", 1))), "tiles")

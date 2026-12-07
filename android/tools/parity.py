"""Compare the companion (Kotlin, android/core) with tile-origin/server.py: the watch's route and plan, and tiles.

    android/tools/parity.sh [gpx ...]     (starts the companion's dev server itself)

For each GPX: the route reply for rn 16 and 8 must be the same (points and plan), and tiles along the route
(north up and rotated, warm.py's corridor) the same strings. Source tiles are shared (one disk cache), so
both convert the same pixels.
"""
import json
import os
import sys
import urllib.parse
import urllib.request

sys.path.insert(0, os.environ["MAPSERVER"])
import gpx  # noqa: E402
import server  # noqa: E402
import warm  # noqa: E402

BASE = os.environ.get("COMPANION", "http://127.0.0.1:8772")
TILES = int(os.environ.get("TILES", "12"))  # per zoom and route


def get(path, data=None):
    req = urllib.request.Request(BASE + path, data=data, method="POST" if data is not None else "GET")
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()


def flat(points):
    out, px, py = [], 0, 0
    for i, (x, y) in enumerate(points):
        out += [x, y] if i == 0 else [x - px, y - py]
        px, py = x, y
    return out


bad = 0
for path in sys.argv[1:]:
    name = os.path.basename(path)
    data = open(path, "rb").read()
    get("/api/routes?name=" + urllib.parse.quote(name), data)
    get("/api/active?name=" + urllib.parse.quote(name), b"")
    title, latlons = gpx.parse(data)
    for n in (16, 8):
        pts, rr = server.watch_points(latlons, n)
        k = json.loads(get(f"/api/watch/i2/route?rn={n}"))
        same = k["p"] == flat(pts) and k["rr"] == rr and k["rn"] == n
        bad += not same
        print(f"{name} rn={n}: {len(pts)} points, plan {len(rr) // 2} stretches: {'same' if same else 'DIFFERENT'}")
        if not same:
            print("  py rr", rr[:20], "\n  kt rr", k["rr"][:20])
    k = json.loads(get("/api/watch/i2/route?rn=8"))
    for z in (16, 14):
        tiles = [t for t in warm.corridor(k["p"], zooms=(z,), rr=k["rr"], rn=8)]
        # some north-up and some rotated ones
        pick = [t for t in tiles if t[3] == 0][:TILES // 2] + [t for t in tiles if t[3] != 0][:TILES // 2]
        diff = 0
        for z_, x, y, r in pick:
            q = f"z={z_}&x={x}&y={y}&f=c" + (f"&r={r}&rn=8" if r else "")
            kt = json.loads(get("/api/watch/i2/tile?" + q))["t"]
            py = json.loads(server.tile_cut(z_, x, y, r, 8))["t"]
            if kt != py:
                diff += 1
                rows_k = [row for s in kt for row in s.split("\n")]
                rows_p = [row for s in py for row in s.split("\n")]
                nrow = sum(a != b for a, b in zip(rows_k, rows_p))
                print(f"  tile z{z_} {x},{y} r{r}: {nrow} of 128 rows differ")
        bad += diff
        print(f"{name} z{z}: {len(pick)} tiles ({sum(1 for t in pick if t[3])} rotated), {diff} different")
print("PARITY OK" if bad == 0 else f"PARITY: {bad} differences")
sys.exit(1 if bad else 0)

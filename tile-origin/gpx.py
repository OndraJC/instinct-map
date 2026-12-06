"""GPX -> the route the watch draws: Web Mercator pixels at zoom 20 (WORLD_Z), simplified."""
import math
import xml.etree.ElementTree as ET

WORLD_Z = 20
WORLD = 256 << WORLD_Z  # world size in pixels at WORLD_Z (2^28, fits a 32-bit Number on the watch)
MAX_POINTS = 300  # as the Worker (worker/src/instinct/route.ts), before the ramp points


def project(lat, lon):
    x = (lon + 180.0) / 360.0 * WORLD
    s = math.sin(math.radians(lat))
    y = (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * WORLD
    return x, y


def parse(data):
    """Returns (name, [(lat, lon), ...]) from track points, else route points."""
    root = ET.fromstring(data)
    ns = {"g": root.tag[1:root.tag.index("}")]} if root.tag.startswith("{") else {}
    q = (lambda t: "g:" + t) if ns else (lambda t: t)
    pts = [(float(p.get("lat")), float(p.get("lon"))) for p in root.iterfind(f".//{q('trkpt')}", ns)]
    if not pts:
        pts = [(float(p.get("lat")), float(p.get("lon"))) for p in root.iterfind(f".//{q('rtept')}", ns)]
    name_el = root.find(f".//{q('trk')}/{q('name')}", ns)
    if name_el is None:
        name_el = root.find(f".//{q('name')}", ns)
    name = name_el.text.strip() if name_el is not None and name_el.text else ""
    return name, pts


def _dp(pts, tol):
    """Douglas-Peucker, iterative. pts: [(x, y)]; returns the indices kept."""
    keep = [False] * len(pts)
    keep[0] = keep[-1] = True
    stack = [(0, len(pts) - 1)]
    t2 = tol * tol
    while stack:
        a, b = stack.pop()
        ax, ay = pts[a]
        bx, by = pts[b]
        dx, dy = bx - ax, by - ay
        L = dx * dx + dy * dy
        best, bi = -1.0, -1
        for i in range(a + 1, b):
            px, py = pts[i]
            if L == 0:
                d = (px - ax) ** 2 + (py - ay) ** 2
            else:
                t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / L))
                d = (ax + t * dx - px) ** 2 + (ay + t * dy - py) ** 2
            if d > best:
                best, bi = d, i
        if bi >= 0 and best > t2:
            keep[bi] = True
            stack += [(a, bi), (bi, b)]
    return [i for i, k in enumerate(keep) if k]


def simplify(latlons, max_points=MAX_POINTS):
    """Project and simplify; the tolerance starts at ~1 px at zoom 16 and grows until it fits."""
    pts = [project(lat, lon) for lat, lon in latlons]
    if len(pts) < 3:
        return [(round(x), round(y)) for x, y in pts]
    tol = 16.0
    while True:
        idx = _dp(pts, tol)
        if len(idx) <= max_points:
            return [(round(pts[i][0]), round(pts[i][1])) for i in idx]
        tol *= 1.5


def length_m(latlons):
    r = 6371000.0
    total = 0.0
    for (a, b), (c, d) in zip(latlons, latlons[1:]):
        p1, p2 = math.radians(a), math.radians(c)
        h = math.sin((p2 - p1) / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(math.radians(d - b) / 2) ** 2
        total += 2 * r * math.asin(math.sqrt(h))
    return total

"""Route-up map for the Instinct 2: the map turned so the route ahead points roughly up.

The turn comes only from the route (never the compass or the movement), in ROT_N steps, so it is known in
advance: `plan()` splits the route into stretches with one rotation each, and the server renders tiles for
those rotations only. Must match worker/src/instinct/rotation.ts.

Rotation r of n: the route heading theta = 360 * r / n degrees (clockwise from north) points up. A rotated
map has its own tile grid, the *frame*: frame coordinates of a world pixel (x east, y south) are
    u = x cos(theta) + y sin(theta),   v = -x sin(theta) + y cos(theta)
and tile (z, i, j) of rotation r covers frame pixels [i * TILE, (i + 1) * TILE) x [j * TILE, (j + 1) * TILE)
at zoom z (frame of the world pixels at z). The watch draws these tiles axis-aligned, as north-up ones.
"""
import bisect
import math

ROT_N = 16  # rotation steps of 22.5 degrees
# The plan minimises, along the route, sum(metres * (misalignment / 45 degrees)^2) + SWITCH_M per turn:
# a turn is worth it when it saves the equivalent of SWITCH_M metres a whole 45 degrees off. A corner turns
# once, at the corner; wiggles and short detours do not turn the map.
SWITCH_M = 800
# A turn of the plan is not one jump: with_ramps() spreads it over the steps between, on a ramp centred on the
# turn's point, RAMP_STEP_M per step and at most RAMP_MAX_M long (a 90-degree turn of 16 steps: 4 steps,
# switching 30 and 10 m before the point and 10 and 30 m after), each step at a route point of its own.
RAMP_STEP_M = 20
RAMP_MAX_M = 120
EARTH = 40075016.686
WORLD_Z = 20
WORLD = 256 << WORLD_Z


def angle(r, n):
    """radians of rotation r of n"""
    return 2 * math.pi * r / n


def reduce(r, n):
    """the same rotation with the smallest n (2 of 16 = 1 of 8): one cache entry per angle"""
    g = math.gcd(r, n)
    return r // g, n // g


def to_frame(x, y, r, n):
    a = angle(r, n)
    c, s = math.cos(a), math.sin(a)
    return x * c + y * s, -x * s + y * c


def from_frame(u, v, r, n):
    a = angle(r, n)
    c, s = math.cos(a), math.sin(a)
    return u * c - v * s, u * s + v * c


def _mpp(y):
    """real metres per world pixel at a world y (zoom WORLD_Z)"""
    lat = math.atan(math.sinh(math.pi - 2 * math.pi * y / WORLD))
    return EARTH * math.cos(lat) / WORLD


def plan(points, n=ROT_N):
    """points: [(x, y)] world px at zoom 20 -> [i0, r0, i1, r1, ...]: from point i_k on (the segment from
    it to the next point), rotation r_k. Dynamic programming over the segments and the n rotations."""
    if len(points) < 2:
        return [0, 0]
    step = 360.0 / n
    best = None  # best[r]: lowest cost of the route so far ending in rotation r
    back = []  # back[i][r]: rotation of segment i - 1 on that best path
    for i in range(len(points) - 1):
        (ax, ay), (bx, by) = points[i], points[i + 1]
        m = math.hypot(bx - ax, by - ay) * _mpp((ay + by) / 2)
        heading = math.degrees(math.atan2(bx - ax, -(by - ay))) % 360  # clockwise from north (y south)
        cost = []
        for r in range(n):
            off = abs((heading - r * step + 180) % 360 - 180)
            cost.append(m * (off / 45) ** 2)
        if best is None:
            best, back = cost, [[0] * n]
            continue
        nxt, frm = [], []
        for r in range(n):
            k = r  # staying is free; ties keep the rotation, then the lowest r
            v = best[r]
            for q in range(n):
                if best[q] + SWITCH_M < v:
                    k, v = q, best[q] + SWITCH_M
            nxt.append(v + cost[r])
            frm.append(k)
        best, back = nxt, back + [frm]
    r = min(range(n), key=lambda q: (best[q], q))
    rots = [0] * len(back)
    for i in range(len(back) - 1, -1, -1):
        rots[i] = r
        r = back[i][r]
    out = []
    for i, r in enumerate(rots):
        if not out or out[-1] != r:
            out += [i, r]
    return out


def with_ramps(points, rr, n=ROT_N):
    """points, plan (plan()) -> points with a point added at each step of each turn's ramp, and the plan with
    those steps: the watch only looks up the rotation of the segment it is on. A ramp is at most half the way
    to the turns before and after it. Must match worker/src/instinct/rotation.ts."""
    if len(points) < 2 or len(rr) < 4:
        return list(points), list(rr)
    s = [0.0]
    for (ax, ay), (bx, by) in zip(points, points[1:]):
        s.append(s[-1] + math.hypot(bx - ax, by - ay) * _mpp((ay + by) / 2))
    turns = []
    for k in range(2, len(rr) - 1, 2):
        a, b = rr[k - 1], rr[k + 1]
        turns.append((s[rr[k]], a, (b - a + n // 2) % n - n // 2))
    switches = []  # (metres along the route, rotation from there on)
    for t, (sk, a, d) in enumerate(turns):
        h = min(abs(d) * RAMP_STEP_M, RAMP_MAX_M) / 2
        if t > 0:
            h = min(h, (sk - turns[t - 1][0]) / 2)
        if t + 1 < len(turns):
            h = min(h, (turns[t + 1][0] - sk) / 2)
        for j in range(1, abs(d) + 1):
            m = sk + (j - 0.5) * 2 * h / abs(d) - h
            switches.append((min(max(m, 0.0), s[-1]), (a + (j if d > 0 else -j)) % n))
    # the point of each switch: an existing one within half a metre, else a new one on its segment
    extra = {}  # segment -> [(metres, switch number)]
    at = [0] * len(switches)
    for w, (m, _) in enumerate(switches):
        i = max(0, min(len(points) - 2, bisect.bisect_right(s, m) - 1))
        if m - s[i] < 0.5:
            at[w] = ("p", i)
        elif s[i + 1] - m < 0.5:
            at[w] = ("p", i + 1)
        else:
            extra.setdefault(i, []).append((m, w))
            at[w] = ("x", None)
    out, index = [], {}
    for i, (x, y) in enumerate(points):
        index[i] = len(out)
        out.append((x, y))
        for m, w in sorted(extra.get(i, [])):
            (ax, ay), (bx, by) = points[i], points[i + 1]
            f = (m - s[i]) / (s[i + 1] - s[i])
            at[w] = ("n", len(out))
            out.append((math.floor(ax + (bx - ax) * f + 0.5), math.floor(ay + (by - ay) * f + 0.5)))
    plan = [0, rr[1]]
    for w, (_, r) in enumerate(switches):
        i = index[at[w][1]] if at[w][0] == "p" else at[w][1]
        if plan[-2] == i:
            plan[-1] = r
        elif plan[-1] != r:
            plan += [i, r]
    return out, plan


def rotation_at(rr, i):
    """the rotation of point i from a plan"""
    r = rr[1]
    for k in range(0, len(rr), 2):
        if rr[k] <= i:
            r = rr[k + 1]
    return r

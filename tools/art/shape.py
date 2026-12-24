"""Plain geometry for the board models: outlines, lofts, lathed parts and swept tubes. Lengths are millimeters.

Every function returns (vertices, faces) with vertices as an N x 3 array. Nothing here needs Blender.
"""
import math
import numpy as np


def spline(points, samples):
    """A smooth closed curve through 2D points, resampled to even spacing."""
    p = np.asarray(points, float)
    n = len(p)
    out = []
    for i in range(n):
        a, b, c, d = p[i - 1], p[i], p[(i + 1) % n], p[(i + 2) % n]
        # Centripetal Catmull-Rom: no loops or overshoot where points are close together.
        t = np.cumsum([0] + [max(np.linalg.norm(v - u), 1e-6) ** .5 for u, v in ((a, b), (b, c), (c, d))])
        for x in np.linspace(t[1], t[2], 40, endpoint=False):
            def mix(u, v, lo, hi):
                return ((hi - x) * u + (x - lo) * v) / (hi - lo)
            ab, bc, cd = mix(a, b, t[0], t[1]), mix(b, c, t[1], t[2]), mix(c, d, t[2], t[3])
            out.append(mix(mix(ab, bc, t[0], t[2]), mix(bc, cd, t[1], t[3]), t[1], t[2]))
    out = np.array(out)
    loop = np.vstack([out, out[:1]])
    length = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(loop, axis=0), axis=1))])
    at = np.linspace(0, length[-1], samples, endpoint=False)
    return np.stack([np.interp(at, length, loop[:, k]) for k in (0, 1)], 1)


def mirrored(half, samples=480):
    """A closed outline from its left half, listed tail to nose with y >= 0."""
    back = [(x, -y) for x, y in reversed(half) if y > 0]
    return spline(list(half) + back, samples)


def deck_outline(length, widths, ends, power=2.5, samples=480):
    """A deck seen from above. `widths` lists (x, half width) along the board; `ends` is how long each rounded end is."""
    xs = length / 2 * -np.cos(np.linspace(0, math.pi, 41))
    at, half = zip(*widths)
    y = np.array([_smooth(at, half, x) for x in xs])
    for sign, reach in zip((-1, 1), ends):
        t = np.clip((sign * xs - (length / 2 - reach)) / reach, 0, 1)
        y = y * np.clip(1 - t ** power, 0, 1) ** (1 / power)
    y[0] = y[-1] = 0
    return mirrored(list(zip(xs, y)), samples)


def _smooth(at, value, x):
    """A smooth curve through a few values: cubic between points, flat beyond the ends."""
    if x <= at[0] or x >= at[-1]:
        return value[0] if x <= at[0] else value[-1]
    step = np.diff(value) / np.diff(at)
    slope = np.zeros(len(at))
    for k in range(1, len(at) - 1):  # No overshoot: the slope is flat at a peak and never steeper than its neighbors allow.
        a, b = step[k - 1], step[k]
        slope[k] = 2 * a * b / (a + b) if a * b > 0 else 0
    i = int(np.searchsorted(at, x)) - 1
    h = at[i + 1] - at[i]
    t = (x - at[i]) / h
    return ((2 * t ** 3 - 3 * t * t + 1) * value[i] + (t ** 3 - 2 * t * t + t) * h * slope[i]
            + (3 * t * t - 2 * t ** 3) * value[i + 1] + (t ** 3 - t * t) * h * slope[i + 1])


def case_outline(x0, x1, y0, y1, corner, samples=280):
    """A box seen from above, y0 half wide at x0 and y1 at x1. The round corners run smoothly into the sides."""
    slope = (y1 - y0) / (x1 - x0)
    lean = math.degrees(math.atan(slope))
    drop = corner / math.cos(math.radians(lean))
    left, right = (x0 + corner, y0 + slope * corner - drop), (x1 - corner, y1 - slope * corner - drop)

    def arc(center, a, b):
        return [(center[0] + corner * math.cos(math.radians(t)), center[1] + corner * math.sin(math.radians(t)))
                for t in np.linspace(a, b, 9)]
    first, last = arc(left, 180, 90 + lean), arc(right, 90 + lean, 0)
    side = [tuple(np.array(first[-1]) * (1 - t) + np.array(last[0]) * t) for t in np.linspace(0, 1, 11)[1:-1]]
    pts = [(x0, left[1] * k) for k in (0, .35, .7)] + first + side + last + [(x1, right[1] * k) for k in (.7, .35, 0)]
    return mirrored(pts, samples)


def inset(outline, spine, distance):
    """The outline moved inward by a distance (or by a fraction when it is negative), toward a line down the middle."""
    s = np.stack([np.clip(outline[:, 0], *spine), np.zeros(len(outline))], 1)
    v = outline - s
    reach = np.linalg.norm(v, axis=1, keepdims=True)
    left = 1 + distance if distance < 0 else 1 - distance / reach
    return s + v * left


def loft(rings, cap=False):
    """Joins closed rings of equal length into one surface."""
    n = len(rings[0])
    verts = np.vstack(rings)
    faces = [(r * n + i, r * n + (i + 1) % n, (r + 1) * n + (i + 1) % n, (r + 1) * n + i)
             for r in range(len(rings) - 1) for i in range(n)]
    if cap:
        faces += [tuple(reversed(range(n))), tuple(range((len(rings) - 1) * n, len(rings) * n))]
    return verts, faces


def shrink(outline, distance):
    """The outline moved inward by the same distance all the way around. Keep it below the smallest corner radius."""
    along = np.roll(outline, -1, 0) - np.roll(outline, 1, 0)
    along /= np.linalg.norm(along, axis=1, keepdims=True)
    inward = np.stack([along[:, 1], -along[:, 0]], 1)  # Outlines run clockwise: tail, +y side, nose, -y side.
    return outline + inward * distance


def lathe(profile, segments=96, closed=False):
    """Spins (radius, y) points around the Y axis. A closed profile makes a ring with a hole."""
    p = list(profile) + ([profile[0]] if closed else [])
    turn = np.linspace(0, 2 * math.pi, segments, endpoint=False)
    rings = [np.stack([max(r, 1e-3) * np.cos(turn), np.full(segments, float(y)), max(r, 1e-3) * np.sin(turn)], 1)
             for r, y in p]
    return loft(rings, cap=not closed)


def rounded(profile, radius, steps=5):
    """Replaces each inner corner of an open (r, y) profile with a small arc. A radius may be given per corner."""
    p = [np.array(q, float) for q in profile]
    radii = radius if isinstance(radius, (list, tuple)) else [radius] * len(p)
    out = [p[0]]
    for i in range(1, len(p) - 1):
        a, b = p[i - 1] - p[i], p[i + 1] - p[i]
        la, lb = np.linalg.norm(a), np.linalg.norm(b)
        r = min(radii[i], la * .49, lb * .49)
        if r <= 0:
            out.append(p[i])
            continue
        start, end = p[i] + a / la * r, p[i] + b / lb * r
        for t in np.linspace(0, 1, steps + 1):
            out.append((1 - t) ** 2 * start + 2 * t * (1 - t) * p[i] + t * t * end)
    return out + [p[-1]]


def box(size, center=(0, 0, 0)):
    x, y, z = (s / 2 for s in size)
    v = np.array([(a, b, c) for c in (-z, z) for a, b in ((-x, -y), (x, -y), (x, y), (-x, y))]) + np.array(center)
    return v, [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]


def slab(length, width, corner, height, soft=1.0, center=(0, 0, 0), samples=64):
    """A plate with round corners and a soft top edge, lying in XY and growing along +Z."""
    c = min(corner, length / 2 - .01, width / 2 - .01)

    def ring(shrink, z):
        pts = []
        for k, (sx, sy) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))):
            for t in np.linspace(0, math.pi / 2, samples // 4):
                a = t + k * math.pi / 2
                r = max(c - shrink, .01)
                pts.append((sx * (length / 2 - c) + r * math.cos(a) - (sx * max(shrink - c, 0)),
                            sy * (width / 2 - c) + r * math.sin(a) - (sy * max(shrink - c, 0)), z))
        return np.array(pts) + np.array(center)
    rings = [ring(0, 0), ring(0, height - soft)]
    rings += [ring(soft * (1 - math.cos(t)), height - soft + soft * math.sin(t)) for t in np.linspace(.3, math.pi / 2, 4)]
    return loft(rings, cap=True)


def wrap(circles, grow=0.0, samples=120):
    """The outline of a band stretched around circles (x, z, radius) in the XZ plane."""
    out = []
    for t in np.linspace(0, 2 * math.pi, samples, endpoint=False):
        n = np.array([math.cos(t), math.sin(t)])
        c = max(circles, key=lambda c: c[0] * n[0] + c[1] * n[1] + c[2])
        out.append(np.array(c[:2]) + n * (c[2] + grow))
    return np.array(out)


def plate(circles, y0, y1, soft=.8):
    """A flat plate wrapped around circles, standing across the Y axis."""
    def ring(grow, y):
        p = wrap(circles, grow)
        return np.stack([p[:, 0], np.full(len(p), y), p[:, 1]], 1)
    return loft([ring(-soft, y0), ring(0, y0 + soft), ring(0, y1 - soft), ring(-soft, y1)], cap=True)


def belt(circles, y0, y1, thick=2.4):
    def ring(grow, y):
        p = wrap(circles, grow, 240)
        return np.stack([p[:, 0], np.full(len(p), y), p[:, 1]], 1)
    return loft([ring(0, y0), ring(thick, y0), ring(thick, y1), ring(0, y1), ring(0, y0)])


def tube(points, radius, sides=20, steps=14):
    """A round tube along a smooth path through 3D points."""
    p = np.asarray(points, float)
    p = np.vstack([2 * p[0] - p[1], p, 2 * p[-1] - p[-2]])
    path = []
    for i in range(1, len(p) - 2):
        a, b, c, d = p[i - 1:i + 3]
        for t in np.linspace(0, 1, steps, endpoint=i == len(p) - 3):
            path.append(.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t ** 2 + (3 * b - a - 3 * c + d) * t ** 3))
    path = np.array(path)
    ahead = np.gradient(path, axis=0)
    ahead /= np.linalg.norm(ahead, axis=1, keepdims=True)
    side = np.cross(ahead[0], (0, 0, 1) if abs(ahead[0][2]) < .9 else (1, 0, 0))
    rings, turn = [], np.linspace(0, 2 * math.pi, sides, endpoint=False)
    for q, f in zip(path, ahead):
        side = side - f * side.dot(f)
        side /= np.linalg.norm(side)
        up = np.cross(f, side)
        rings.append(q + radius * (np.outer(np.cos(turn), side) + np.outer(np.sin(turn), up)))
    return loft(rings, cap=True)


def frame(origin, y_axis, hint=(1, 0, 0)):
    """Moves a part so its Y axis points along y_axis and its origin sits at origin."""
    y = np.asarray(y_axis, float)
    y = y / np.linalg.norm(y)
    x = np.asarray(hint, float) - y * np.dot(hint, y)
    x /= np.linalg.norm(x)
    m = np.stack([x, y, np.cross(x, y)], 1)
    return lambda part: (part[0] @ m.T + np.asarray(origin, float), part[1])


def moved(part, by):
    return part[0] + np.asarray(by, float), part[1]


def ease(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)

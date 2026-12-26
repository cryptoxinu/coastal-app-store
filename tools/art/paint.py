"""Pictures painted onto the decks, made from random noise and simple math. Rows run across the board, columns along it."""
import numpy as np

SCALE = 3  # Pixels per millimeter.


def rgb(value):
    """A #RRGGBB color as linear light."""
    c = np.array([int(value[i:i + 2], 16) / 255 for i in (1, 3, 5)])
    return np.where(c <= .04045, c / 12.92, ((c + .055) / 1.055) ** 2.4)


def noise(shape, along, across, seed):
    """Smooth random noise with features about this many millimeters long and wide, spread evenly from 0 to 1."""
    h, w = shape
    white = np.random.default_rng(seed).standard_normal(shape)
    fx = np.fft.rfftfreq(w) * along * SCALE
    fy = np.fft.fftfreq(h)[:, None] * across * SCALE
    out = np.fft.irfft2(np.fft.rfft2(white) * np.exp(-2 * (np.pi * .35) ** 2 * (fx ** 2 + fy ** 2)), s=shape)
    rank = np.empty(out.size)
    rank[np.argsort(out, axis=None)] = np.linspace(0, 1, out.size)
    return rank.reshape(shape)


def grid(length, width):
    h, w = int(width * SCALE), int(length * SCALE)
    y, x = np.mgrid[0:h, 0:w] / SCALE
    return x - length / 2, y - width / 2


def edge(distance, soft=.35):
    """1 where distance is negative, with an edge about a pixel wide."""
    return np.clip(.5 - distance / soft, 0, 1)


def lines(across, stripes):
    """A mask for lines at the given (center, width) places."""
    mask = np.zeros_like(across)
    for center, width in stripes:
        mask = np.maximum(mask, edge(np.abs(across - center) - width / 2))
    return mask


def along(x, y, loop, width):
    """A mask for a line this wide that follows a closed curve."""
    near = np.full(x.shape, 1e3)
    for a, b in zip(loop, np.roll(loop, -1, 0)):
        (left, low), (right, high) = np.minimum(a, b) - width - 1, np.maximum(a, b) + width + 1
        part = (slice(*np.searchsorted(y[:, 0], (low, high))), slice(*np.searchsorted(x[0], (left, right))))
        px, py = x[part] - a[0], y[part] - a[1]
        run = b - a
        t = np.clip((px * run[0] + py * run[1]) / max(run @ run, 1e-9), 0, 1)
        near[part] = np.minimum(near[part], np.hypot(px - t * run[0], py - t * run[1]))
    return edge(near - width / 2)


def mix(a, b, t):
    return a + (b - a) * t[..., None]


def bamboo(length, width, light, dark, seed=3, strip=17.0):
    """Edge-glued strips, each with its own tone, fine fibers and a few darker nodes."""
    x, y = grid(length, width)
    rng = np.random.default_rng(seed)
    row = np.floor((y + width) / strip).astype(int)
    tone = rng.uniform(.1, .75, row.max() + 1)[row]
    fiber = noise(x.shape, 160, .9, seed + 1)
    broad = noise(x.shape, 300, 9, seed + 2)
    t = .45 * tone + .33 * fiber + .22 * broad
    for i in range(row.max() + 1):
        for at in np.arange(rng.uniform(0, 260), length, 262) - length / 2:
            near = np.exp(-((x - at) / 1.7) ** 2) + .35 * np.exp(-((x - at - 5) / 5) ** 2)
            t = np.where(row == i, t + .34 * near * (.6 + .4 * fiber), t)
    joint = np.abs((y + width) / strip % 1 - .5) * strip
    t = t + .28 * edge(strip / 2 - .35 - joint, .5)
    return mix(rgb(light), rgb(dark), np.clip(t, 0, 1))


def veneer(length, width, light, dark, seed=8):
    """A plain sawn face: long wandering grain with fine pores."""
    x, y = grid(length, width)
    wander = (noise(x.shape, 420, 60, seed) - .5) * 60
    rings = .5 + .5 * np.sin((y + wander) * .42 + 5 * noise(x.shape, 500, 18, seed + 1))
    fiber = noise(x.shape, 110, .8, seed + 2)
    t = .34 * rings ** 2 + .46 * fiber + .2 * noise(x.shape, 260, 30, seed + 3)
    return mix(rgb(light), rgb(dark), np.clip(t, 0, 1))


def camouflage(length, width, seed=21):
    """Orange, white and black shapes over gray. Each layer is a warped noise field cut at a level."""
    x, y = grid(length, width)
    h, w = x.shape
    out = np.broadcast_to(rgb('#8C9094'), (h, w, 3)).copy()
    jx = ((noise((h, w), 16, 13, seed + 50) - .5) * 30 * SCALE).astype(int)
    jy = ((noise((h, w), 16, 13, seed + 51) - .5) * 22 * SCALE).astype(int)
    row, col = np.mgrid[0:h, 0:w]
    row, col = (row + jy) % h, (col + jx) % w
    for i, (color, share) in enumerate((('#F1F1EE', .30), ('#FF6A0A', .40), ('#131416', .22), ('#FF6A0A', .07))):
        field = noise((h, w), 38, 23, seed + i)[row, col] * .82 + noise((h, w), 14, 10, seed + 9 + i)[row, col] * .18
        level = np.quantile(field, 1 - share)
        slope = np.hypot(*np.gradient(field)) + 1e-6
        out = mix(out, rgb(color), np.clip(.5 + (field - level) / slope / 1.6, 0, 1))
    return out

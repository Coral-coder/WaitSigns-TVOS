#!/usr/bin/env python3
"""Draws the still pictures behind Park Pulse's Christmas Day look on the TV apps.

Everything here is made from maths and noise: no photos, no outside artwork.
  hearth.jpg   the inside of a brick fireplace, lit by the fire
  logs.png     the logs and grate, drawn in front of the back flames
  night.jpg    the snowy night behind the sign
  garland.png  the evergreen garland along the top, with its bulbs unlit
The moving parts (flames, sparks, snowfall, garland lights) are drawn by the apps.

Usage: python3 christmas_art.py OUTDIR   [hearth|logs|night|garland ...]  (needs numpy and Pillow)
"""
import os
import sys
import numpy as np
from PIL import Image, ImageDraw

W, H = 1920, 1080
YY, XX = np.mgrid[0:H, 0:W].astype(np.float32)


def noise(x, y, seed=0):
    """Smooth value noise, about 0...1."""
    xi, yi = np.floor(x).astype(np.int64), np.floor(y).astype(np.int64)
    fx, fy = x - xi, y - yi
    fx, fy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)

    def h(a, b):
        n = (a * 374761393 + b * 668265263 + seed * 974711) & 0xFFFFFFFF
        n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
        return ((n ^ (n >> 16)) & 0xFFFFFF) / float(1 << 24)

    a = h(xi, yi) * (1 - fx) + h(xi + 1, yi) * fx
    b = h(xi, yi + 1) * (1 - fx) + h(xi + 1, yi + 1) * fx
    return a * (1 - fy) + b * fy


def fbm(x, y, octaves=5, seed=0):
    out, amp, total = 0, 0.5, 0
    for k in range(octaves):
        out = out + amp * noise(x * 2 ** k, y * 2 ** k, seed + k * 17)
        total += amp
        amp *= 0.5
    return out / total


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def rgb(r, g, b):
    return np.array([r, g, b], np.float32)


def save(arr, path, **kw):
    # A little grain keeps the dark gradients from showing bands.
    rng = np.random.default_rng(3)
    grain = rng.uniform(-0.5, 0.5, arr.shape[:2])[..., None]
    out = arr * 255
    out[..., :3] += grain * 1.6
    Image.fromarray(np.clip(out + 0.5, 0, 255).astype(np.uint8)).save(path, **kw)


# The fireplace ---------------------------------------------------------------------------------

def hearth():
    warp = 5 * (fbm(XX / 60, YY / 60, 3, 5) - 0.5)
    bw, bh, gap = 176.0, 74.0, 9.0
    y = YY + warp
    row = np.floor(y / bh)
    x = XX + warp * 1.4 + (row % 2) * bw / 2
    col = np.floor(x / bw)
    dx = np.minimum(x - col * bw, (col + 1) * bw - x)
    dy = np.minimum(y - row * bh, (row + 1) * bh - y)
    edge = np.minimum(dx, dy) + 5 * (fbm(XX / 14, YY / 14, 3, 8) - 0.5)
    brick = smooth(gap * 0.4, gap * 1.1, edge)
    tone = noise(col * 3.7 + 0.5, row * 5.3 + 0.5, 21)
    grain = fbm(XX / 26, YY / 20, 5, 30)
    base = rgb(0.46, 0.20, 0.12) * (0.62 + 0.55 * tone[..., None]) * (0.62 + 0.75 * grain[..., None])
    mortar = rgb(0.25, 0.19, 0.15) * (0.6 + 0.6 * grain[..., None])
    col3 = mortar * (1 - brick[..., None]) + base * brick[..., None]
    # The rounded lip of each brick catches the light from below.
    lip = smooth(26, 6, (row + 1) * bh - y) * brick - 0.6 * smooth(20, 4, y - row * bh) * brick
    col3 *= (1 + 0.35 * lip)[..., None]
    soot = smooth(0.35, 0.8, fbm(XX / 260, YY / 200, 4, 40) + 0.35 * np.exp(-((XX - 960) / 330) ** 2) * smooth(900, 100, YY))
    col3 *= (1 - 0.62 * soot)[..., None]

    # The floor of the firebox, with ash.
    floor_y = 868 + 6 * (fbm(XX / 90, YY * 0, 3, 61) - 0.5)
    on_floor = smooth(-3, 5, YY - floor_y)
    depth = np.clip((YY - 868) / 212, 0, 1)
    ash = fbm(XX / (30 + 60 * depth), YY / (9 + 16 * depth), 5, 70)
    floor = rgb(0.30, 0.235, 0.20) * (0.45 + 0.9 * ash[..., None])
    col3 = col3 * (1 - on_floor[..., None]) + floor * on_floor[..., None]
    col3 *= (1 - 0.55 * np.exp(-((YY - floor_y) / 16) ** 2))[..., None]

    # Firelight: strong low in the middle, black by the edges.
    d = np.sqrt(((XX - 960) / 760) ** 2 + ((YY - 700) / 560) ** 2)
    light = np.clip(1.25 * np.exp(-(d * 1.30) ** 2), 0, None) + 0.02
    warm = rgb(1.0, 0.66, 0.40)
    out = col3 * light[..., None] * warm * 1.75

    # The bed of embers under the logs.
    bed = np.exp(-((XX - 960) / 400) ** 4) * np.exp(-((YY - 902) / 30) ** 2)
    coals = fbm(XX / 24, YY / 13, 4, 90)
    hot = bed * smooth(0.40, 0.72, coals)
    out += hot[..., None] * rgb(1.0, 0.30, 0.05) * 1.1 + (hot ** 3)[..., None] * rgb(0.6, 0.45, 0.15)
    return np.clip(out, 0, 1) ** 0.95


def log(canvas, alpha, x0, y0, x1, y1, r0, r1, seed, heat=1.0):
    """One log from (x0, y0) to (x1, y1), its left end cut toward us."""
    ax, ay = x1 - x0, y1 - y0
    length = np.hypot(ax, ay)
    ux, uy = ax / length, ay / length
    s = (XX - x0) * ux + (YY - y0) * uy
    q = -(XX - x0) * uy + (YY - y0) * ux          # below the axis is positive
    along = np.clip(s / length, 0, 1)
    radius = (r0 + (r1 - r0) * along) * (1 + 0.07 * (fbm(s / 120, s * 0 + seed, 3, seed) - 0.5) * 2)
    cap = 0.34                                      # how round the cut ends look
    left = np.sqrt(np.clip(1 - (q / radius) ** 2, 0, 1)) * radius * cap
    body = (np.abs(q) < radius) & (s > -left) & (s < length + left * 0.8)
    v = np.clip(q / radius, -1, 1)
    around = np.arcsin(v)
    # Bark: long ridges that run with the log, broken up by cracks across it.
    ridge = fbm(s / 95 + 3 * fbm(s / 60, around * 2, 3, seed + 3), around * 7.5, 5, seed + 5)
    plates = np.abs(ridge - 0.5) * 2
    cracks = smooth(0.11, 0.015, plates)
    cross = smooth(0.055, 0.01, np.abs(fbm(s / 34, around * 2.2, 4, seed + 9) - 0.5) * 2)
    char = np.clip(cracks + 0.7 * cross, 0, 1)
    fine = fbm(s / 16, around * 16, 4, seed + 12)
    bark = rgb(0.30, 0.185, 0.12) * (0.42 + 0.95 * fine[..., None]) * (0.55 + 0.9 * plates[..., None])
    nz = np.sqrt(np.clip(1 - v * v, 0, 1))
    # Lit from the flames above and the embers below, dark at the waist.
    lit = 0.16 + 0.75 * np.clip(-v, 0, 1) ** 1.3 + 0.60 * np.clip(v, 0, 1) ** 2.2 + 0.10 * nz
    col = bark * (lit * 1.75)[..., None] * rgb(1.0, 0.68, 0.44)
    middle = np.exp(-((XX - 960) / 380) ** 4)
    glow = char * middle * heat * (0.35 + 0.9 * fbm(XX / 70, YY / 60, 3, seed + 20))
    col = col * (1 - 0.75 * char)[..., None]
    col += glow[..., None] * rgb(1.0, 0.27, 0.04) * 0.95 + (glow ** 3)[..., None] * rgb(0.5, 0.42, 0.10)
    # The cut face at the left end.
    fx, fy = (s + 0) / (radius * cap), q / radius
    face_r = np.sqrt(fx ** 2 + fy ** 2)
    face = (face_r < 0.97) & (np.abs(q) < radius)
    ring_r = face_r + 0.05 * (fbm(fx * 2 + 9, fy * 2, 3, seed + 31) - 0.5)
    rings = 0.5 + 0.5 * np.sin(ring_r * 46)
    wood = rgb(0.62, 0.40, 0.23) * (0.60 + 0.30 * rings + 0.25 * fbm(fx * 5, fy * 5, 3, seed + 33))[..., None]
    wood *= (0.95 - 0.55 * smooth(0.75, 0.97, face_r))[..., None]
    wood *= (0.34 + 0.30 * np.clip((XX - 330) / 500, 0, 1))[..., None] * rgb(1.0, 0.72, 0.50)
    col = np.where(face[..., None], wood, col)
    a = smooth(1.0, 0.965, np.abs(v)) * body
    a = np.maximum(a, smooth(1.0, 0.95, face_r) * (np.abs(q) < radius))
    # Ends of the pile fall off into the dark.
    dark = 0.22 + 0.78 * np.exp(-((XX - 960) / 560) ** 4)
    col = np.clip(col * dark[..., None], 0, 1)
    a3 = a[..., None]
    canvas[:] = canvas * (1 - a3) + col * a3
    alpha[:] = alpha * (1 - a) + a


def bar(canvas, alpha, pts, width):
    """A round iron bar through the points."""
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        ax, ay = x1 - x0, y1 - y0
        t = np.clip(((XX - x0) * ax + (YY - y0) * ay) / (ax * ax + ay * ay), 0, 1)
        d = np.hypot(XX - (x0 + ax * t), YY - (y0 + ay * t))
        a = smooth(width, width - 2, d)
        shine = np.clip(1 - d / width, 0, 1) ** 2
        near = np.exp(-((XX - 960) / 480) ** 2)
        col = (0.030 + 0.16 * shine * near)[..., None] * rgb(1.0, 0.55, 0.32)
        canvas[:] = canvas * (1 - a[..., None]) + col * a[..., None]
        alpha[:] = alpha * (1 - a) + a


def logs():
    c = np.zeros((H, W, 3), np.float32)
    a = np.zeros((H, W), np.float32)
    log(c, a, 560, 700, 1330, 742, 60, 52, 110, 0.9)       # the one at the back, up top
    log(c, a, 640, 800, 1490, 700, 50, 42, 310, 0.9)       # leaning across it
    log(c, a, 452, 842, 1440, 828, 72, 64, 200, 0.95)      # the big one in front
    for x in (560, 760, 960, 1160, 1360):
        bar(c, a, [(x, 930), (x + (960 - x) * 0.03, 900)], 9)
    bar(c, a, [(470, 912), (1450, 912)], 10)
    bar(c, a, [(498, 1000), (510, 912), (470, 800), (452, 742)], 11)
    bar(c, a, [(1422, 1000), (1410, 912), (1450, 800), (1468, 742)], 11)
    return np.dstack([c, a])


# The night behind the sign ---------------------------------------------------------------------

def pine(img, cx, base, height, tone, snow, seed):
    """One snowy pine: stacked skirts of branches."""
    top = base - height
    half = height * 0.29
    x0, x1 = int(max(0, cx - half - 8)), int(min(W, cx + half + 8))
    y0, y1 = int(max(0, top - 4)), int(min(H, base + 2))
    if x0 >= x1 or y0 >= y1:
        return
    x, y = XX[y0:y1, x0:x1], YY[y0:y1, x0:x1]
    t = np.clip((y - top) / height, 0, 1)
    off = np.abs(x - cx) / half
    tiers = 7 if height < 300 else 9
    # Branches droop, so each skirt hangs lower at its ends.
    ph = np.clip(t * tiers - 1.1 * off + 0.35 * (noise(x / 8, y * 0 + 3, seed) - 0.5), 0, tiers)
    k = np.floor(ph)
    f = ph - k
    reach = half * t ** 0.92 * (0.60 + 0.44 * f ** 0.9)
    rag = 0.88 + 0.24 * noise(x / 6.0, k * 9.1 + y / 9.0, seed)
    d = np.abs(x - cx) / np.maximum(reach * rag, 0.6)
    a = smooth(1.08, 0.92, d) * (t > 0) * smooth(1.0, 0.985, t)
    side = 0.92 - 0.30 * np.clip((x - cx) / half, -1, 1)
    shade = (0.40 + 0.85 * f) * side * (0.70 + 0.6 * fbm(x / 7, y / 7, 3, seed + 4))
    col = tone * shade[..., None]
    cap = smooth(0.62, 0.10, f + 0.5 * (fbm(x / 11, y / 7, 3, seed + 8) - 0.5)) * smooth(0.05, 0.55, d)
    col = col * (1 - (cap * snow)[..., None]) + rgb(0.42, 0.54, 0.58) * (cap * snow)[..., None] * side[..., None]
    img[y0:y1, x0:x1] = img[y0:y1, x0:x1] * (1 - a[..., None]) + col * a[..., None]


def night():
    t = (YY / H)[..., None]
    a, b, c = rgb(0.010, 0.040, 0.060), rgb(0.020, 0.095, 0.105), rgb(0.075, 0.190, 0.185)
    img = np.where(t < 0.5, a + (b - a) * (t / 0.5), b + (c - b) * ((t - 0.5) / 0.5))
    rng = np.random.default_rng(12)
    for _ in range(330):
        x, y = rng.uniform(0, W), rng.uniform(0, H * 0.72)
        r, g = rng.uniform(0.5, 1.5), rng.uniform(0.2, 0.85)
        x0, y0 = int(x), int(y)
        if 3 < x0 < W - 4 and 3 < y0 < H - 4:
            p = (slice(y0 - 3, y0 + 4), slice(x0 - 3, x0 + 4))
            dot = np.exp(-(((XX[p] - x) ** 2 + (YY[p] - y) ** 2) / (r * r)))
            img[p] += (dot * g)[..., None] * rgb(0.95, 0.97, 1.0)

    def hill(level, swell, seed, tone):
        line = level + swell * (fbm(XX / 520, XX * 0 + seed, 4, seed) - 0.5) * 2
        m = smooth(-1.5, 1.5, YY - line)
        sheen = np.exp(-(YY - line) / 55) * (YY > line)
        soft = fbm(XX / 170, YY / 46, 4, seed + 3)
        col = tone * (0.80 + 0.35 * soft + 0.45 * sheen)[..., None]
        img[:] = img * (1 - m[..., None]) + col * m[..., None]
        return line[0]

    far = hill(800, 46, 5, rgb(0.085, 0.175, 0.195))
    for i, x in enumerate(np.sort(rng.uniform(-30, W + 30, 46))):
        g = far[int(np.clip(x, 0, W - 1))]
        pine(img, x, g + rng.uniform(4, 22), rng.uniform(70, 125), rgb(0.030, 0.105, 0.100), 0.45, 400 + i)
    mid = hill(890, 40, 9, rgb(0.105, 0.205, 0.225))
    for i, x in enumerate(np.sort(np.concatenate([rng.uniform(-40, 620, 11), rng.uniform(1300, W + 40, 11), rng.uniform(620, 1300, 5)]))):
        g = mid[int(np.clip(x, 0, W - 1))]
        pine(img, x, g + rng.uniform(6, 40), rng.uniform(150, 255), rgb(0.022, 0.092, 0.078), 0.62, 500 + i)
    near = hill(1000, 34, 14, rgb(0.130, 0.235, 0.255))
    for i, (x, h) in enumerate([(-20, 470), (120, 330), (245, 220), (1690, 250), (1815, 390), (1945, 520)]):
        g = near[int(np.clip(x, 0, W - 1))]
        pine(img, x, g + 50, h, rgb(0.016, 0.075, 0.062), 0.72, 600 + i)
        # Coloured lights on the trees nearest to us.
        for n in range(int(h / 9)):
            v = 0.12 + 0.82 * np.sqrt(rng.uniform())
            px, py = x + rng.uniform(-1, 1) * h * 0.25 * v ** 0.92, g + 50 - h * (1 - v)
            if not (14 < px < W - 15 and 14 < py < H - 15) or (px < 370 and 870 < py < 990):
                continue                            # none behind the small "Updated" line
            p = (slice(int(py) - 13, int(py) + 14), slice(int(px) - 13, int(px) + 14))
            r2 = (XX[p] - px) ** 2 + (YY[p] - py) ** 2
            hue = [rgb(1.0, 0.75, 0.35), rgb(1.0, 0.28, 0.22), rgb(0.35, 0.9, 0.5), rgb(1.0, 0.82, 0.5)][n % 4]
            img[p] += (0.75 * np.exp(-r2 / 5) + 0.16 * np.exp(-r2 / 45))[..., None] * hue
    # Calmer behind the small "Updated" line at the lower left, so it stays easy to read.
    calm = smooth(560, 160, XX) * smooth(800, 930, YY) * smooth(1075, 960, YY)
    img *= (1 - 0.45 * calm)[..., None]
    return np.clip(img, 0, 1)


# The garland along the top ---------------------------------------------------------------------

SWAGS, SAG, TOP, BULBS = 4, 50, 6, 7   # the apps place the bulbs' light with the same numbers
HUES = [rgb(1.0, 0.25, 0.20), rgb(1.0, 0.76, 0.30), rgb(0.30, 0.88, 0.46), rgb(0.40, 0.68, 1.0)]


def swag(i, q):
    w = W / SWAGS
    return (i + q) * w, TOP + 4 * SAG * q * (1 - q)


def garland():
    gh, k = 150, 2                                  # drawn at twice the size, then reduced
    im = Image.new("RGBA", (W * k, gh * k), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    rng = np.random.default_rng(8)
    for layer in range(3):
        tones = [(8, 44, 30), (16, 74, 46), (38, 112, 66)][layer]
        for i in range(SWAGS):
            for q in np.linspace(0, 1, 900):
                x, y = swag(i, q)
                ang = rng.uniform(0, 2 * np.pi)
                ln = rng.uniform(10, 21 - 3 * layer)
                g = rng.uniform(0.75, 1.25)
                ex, ey = x + np.cos(ang) * ln, y + 4 + np.sin(ang) * ln * 0.85
                x += rng.uniform(-3, 3)
                y += 4 + rng.uniform(-3, 3)
                d.line([(x * k, y * k), (ex * k, ey * k)], fill=tuple(int(c * g) for c in tones) + (255,), width=3 if layer < 2 else 2)
    for i in range(SWAGS):
        for n in range(1, BULBS):
            x, y = swag(i, n / BULBS)
            y += 24
            hue = HUES[(n + i) % 4] * 0.62
            c = tuple(int(v * 255) for v in hue)
            d.rectangle([(x - 3.5) * k, (y - 11) * k, (x + 3.5) * k, (y - 5) * k], fill=(120, 96, 50, 255))
            d.ellipse([(x - 7) * k, (y - 7) * k, (x + 7) * k, (y + 10) * k], fill=c + (255,))
            d.ellipse([(x - 4) * k, (y - 4) * k, (x - 1) * k, (y) * k], fill=(255, 240, 225, 170))
    for i in range(1, SWAGS):                       # a red bow where two swags meet
        x, y = i * W / SWAGS, TOP + 14
        red, dark, light = (196, 28, 36, 255), (128, 14, 24, 255), (232, 74, 72, 255)
        for s in (-1, 1):
            d.polygon([(x * k, (y + 4) * k), ((x + s * 20) * k, (y + 52) * k), ((x + s * 27) * k, (y + 44) * k), ((x + s * 33) * k, (y + 48) * k), ((x + s * 8) * k, y * k)], fill=dark)
            d.polygon([(x * k, y * k), ((x + s * 20) * k, (y - 17) * k), ((x + s * 42) * k, (y - 15) * k), ((x + s * 46) * k, (y + 2) * k), ((x + s * 40) * k, (y + 17) * k), ((x + s * 18) * k, (y + 13) * k)], fill=red)
            d.polygon([((x + s * 10) * k, (y - 1) * k), ((x + s * 34) * k, (y - 9) * k), ((x + s * 37) * k, (y + 1) * k), ((x + s * 33) * k, (y + 9) * k)], fill=dark)
            d.line([((x + s * 6) * k, (y - 4) * k), ((x + s * 22) * k, (y - 14) * k), ((x + s * 40) * k, (y - 12) * k)], fill=light, width=3)
        d.rounded_rectangle([(x - 9) * k, (y - 9) * k, (x + 9) * k, (y + 10) * k], 5 * k, fill=red)
        d.line([((x - 5) * k, (y - 5) * k), ((x + 4) * k, (y - 6) * k)], fill=light, width=4)
    return im.resize((W, gh), Image.LANCZOS)


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "."
    os.makedirs(out, exist_ok=True)
    only = sys.argv[2:] or ["hearth", "logs", "night", "garland"]
    if "hearth" in only:
        save(hearth(), os.path.join(out, "hearth.jpg"), quality=88)
    if "logs" in only:
        save(logs(), os.path.join(out, "logs.png"), optimize=True)
    if "night" in only:
        save(night(), os.path.join(out, "night.jpg"), quality=90)
    if "garland" in only:
        garland().save(os.path.join(out, "garland.png"), optimize=True)

#!/usr/bin/env python3
"""Paints the fireplace's brick wall, 2.4 m by 1.2 m and endless both ways, from maths and noise; no photos.
  python3 Art/Fire/brick.py OUT WIDTH QUALITY     brick.jpg: its colour, as sqrt(2c); brickrelief.jpg: how far it stands out, stains, pits
Every brick is laid by hand: its own size, tilt, colour, bent faces, worn corners, chips and cracks. The joints are sand and
lime, struck unevenly and smeared here and there over the edges."""
import sys
import numpy as np
from scipy import ndimage as nd
from PIL import Image
OUT, W, Q = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]); H = W // 2
R = np.random.default_rng(11); MM = W / 2400.0          # points to a millimetre
def fine(sigma, seed, sx=None):
    """Noise of about `sigma` mm, endless, mean 0, spread 1."""
    n = np.random.default_rng(seed).standard_normal((H, W)).astype(np.float32)
    n = nd.gaussian_filter(n, (sigma * MM, (sx or sigma) * MM), mode="wrap"); return (n - n.mean()) / n.std()
def many(s0, s1, seed, rough=0.6, sx=1.0):
    """Many sizes at once, from s0 mm down to s1 mm."""
    o = 0; a = 1.0; t = 0; k = 0
    while s0 >= s1: o = o + a * fine(s0, seed + k, s0 * sx); t += a * a; a *= rough; s0 /= 2.0; k += 1
    return o / np.sqrt(t)
step = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
yy, xx = np.meshgrid((np.arange(H) + 0.5) / MM, (np.arange(W) + 0.5) / MM, indexing="ij")

rows, cols, bw, bh = 18, 12, 200.0, 1200 / 18
# Courses waver, and nothing is quite straight.
wx = xx + 1.3 * many(60, 8, 100) + 0.45 * many(6, 1.0, 120); wy = yy + 1.1 * many(90, 8, 140, sx=2.0) + 0.45 * many(6, 1.0, 160)
edge = np.full((H, W), -99.0, np.float32); who = np.zeros((H, W), np.int32); bu = np.zeros((H, W), np.float32); bv = np.zeros((H, W), np.float32)
for r in range(rows):
    for c in range(cols):
        cx = (c + 0.5 * (r % 2) + 0.5) * bw + R.normal(0, 1.6); cy = (r + 0.5) * bh + R.normal(0, 0.8)
        hw = 95.0 + R.normal(0, 1.3); hh = 28.4 + R.normal(0, 0.7); a = np.radians(R.normal(0, 0.45)); round_ = R.uniform(3.0, 8.0)
        x0, x1 = int((cx - 106) * MM), int((cx + 106) * MM); y0, y1 = int((cy - 38) * MM), int((cy + 38) * MM)
        I, J = np.meshgrid(np.arange(y0, y1) % H, np.arange(x0, x1) % W, indexing="ij")
        dx = (wx[I, J] - cx + 1200) % 2400 - 1200; dy = (wy[I, J] - cy + 600) % 1200 - 600
        u = dx * np.cos(a) + dy * np.sin(a); v = -dx * np.sin(a) + dy * np.cos(a)
        # Each corner worn its own way.
        rr = np.where(u < 0, np.where(v < 0, R.uniform(2, 11), R.uniform(2, 11)), np.where(v < 0, R.uniform(2, 11), R.uniform(2, 11)))
        qx = np.abs(u) - hw + rr; qy = np.abs(v) - hh + rr
        d = rr - np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) - np.minimum(np.maximum(qx, qy), 0)
        m = d > edge[I, J]; i, j = I[m], J[m]
        edge[i, j] = d[m]; who[i, j] = r * cols + c; bu[i, j] = u[m]; bv[i, j] = v[m]
n = rows * cols; per = lambda f: f(n)[who].astype(np.float32)
grit = many(1.6, 0.4, 200, 0.8); mid = many(14, 1.2, 220, 0.72); big = many(120, 12, 240, 0.62)
# Chips off the edges: where noise bites in from the rim; a few bricks have lost a lot.
bite = np.maximum(many(16, 2, 260, 0.6) - per(lambda n: R.uniform(1.0, 2.6, n)), 0) * 9.0
rim = edge - bite * step(16, 2, edge)
body = step(-1.1 - 0.5 * mid, 1.9, rim + 0.35 * grit)                                  # 1 on brick, 0 in the joint
worn = 1 - step(0.0, 7.0, rim)                               # rounded arrises
# The face: bent a little, dragged by the mould, pitted, with stones and cracks.
drag = many(3.0, 0.7, 280, 0.7, sx=9.0) * per(lambda n: R.uniform(0.1, 1.0, n))
pits = step(1.4, 3.0, many(2.6, 0.6, 300, 0.8)) + 0.7 * step(2.0, 3.0, many(6.0, 0.8, 320, 0.6)) * per(lambda n: R.uniform(0, 1.6, n))
def cracks(seed, size, thin):
    a = many(size, 3, seed, 0.5); g = np.hypot(np.roll(a, -1, 0) - np.roll(a, 1, 0), np.roll(a, -1, 1) - np.roll(a, 1, 1)) * MM / 2 + 1e-4
    return np.exp(-(a / g / thin) ** 2)
crack = cracks(340, 42, 0.42) * step(0.45, 1.3, many(70, 20, 360)) * per(lambda n: (R.random(n) < 0.42) * R.uniform(0.4, 1.0, n))
face = 6.2 + per(lambda n: R.normal(0, 0.75, n)) + bu / 95 * per(lambda n: R.normal(0, 0.45, n)) + bv / 28 * per(lambda n: R.normal(0, 0.45, n)) + 0.42 * mid + 0.28 * drag + 0.26 * grit - 2.4 * pits - 2.2 * crack
face -= 3.0 * worn ** 2 + 1.6 * step(2.0, 0.0, rim)
joint = 1.7 + 0.75 * many(26, 3, 400, 0.6, sx=2.2) + 0.42 * many(1.8, 0.4, 420, 0.85) - 1.3 * step(1.5, 2.4, fine(2.6, 440)) - 0.5 * step(2.5, 0.0, np.abs(rim + 1.0))
smear = step(0.9, 1.9, many(30, 3, 460, 0.65) + 0.5 * worn) * step(26, 3, edge)
h = joint * (1 - body) + face * body; h = np.where(body > 0.5, h + 0.5 * smear, h)
# Colour, as light given back (linear). Fired clay: orange-red to plum, burnt darker at one end, with iron spots and lime.
heat = per(lambda n: np.clip(R.normal(0.45, 0.24, n), 0, 1)); pale = per(lambda n: R.random(n))
A, B, C = np.array([0.335, 0.118, 0.062]), np.array([0.225, 0.066, 0.038]), np.array([0.105, 0.043, 0.034])
t = np.clip(heat + 0.10 * big + 0.10 * mid + 0.16 * bu / 95 * per(lambda n: R.normal(0, 1, n)), 0, 1)[..., None]
clay = np.where(t < 0.5, A + (B - A) * (t * 2), B + (C - B) * (t * 2 - 1))
clay = clay * (1 + 0.16 * mid + 0.13 * grit + 0.07 * drag)[..., None]
clay = clay + (np.array([0.36, 0.20, 0.125]) - clay) * (np.clip(0.10 * (pale > 0.80) + 0.55 * step(0.9, 2.2, many(26, 2, 500, 0.7)) * 0.55 + 0.30 * worn * step(-0.6, 1.0, mid), 0, 1))[..., None]
clay = clay + (np.array([0.040, 0.026, 0.024]) - clay) * (np.clip(0.42 * step(1.7, 3.0, many(2.0, 0.5, 520, 0.85)) + 0.38 * np.clip(pits, 0, 1) + 0.8 * crack, 0, 1))[..., None]
clay = clay + (np.array([0.50, 0.44, 0.37]) - clay) * (0.8 * step(2.75, 3.3, many(1.7, 0.8, 540, 0.8)))[..., None]
lime = np.array([0.255, 0.215, 0.170]) * (1 + 0.14 * many(40, 4, 600) + 0.20 * many(1.4, 0.4, 620, 0.9))[..., None]
lime = lime * (0.86 + 0.14 * step(0.0, 3.0, -rim))[..., None]
c = lime * (1 - body[..., None]) + clay * body[..., None]
c = c + (lime * 1.05 - c) * (0.62 * smear * body * step(-0.8, 0.9, grit + 0.6 * mid))[..., None]
# Lime that has bloomed out of the wall, and years of dirt lying in every hollow.
c = c + (np.array([0.42, 0.37, 0.31]) - c) * (0.16 * step(0.8, 3.0, many(60, 0.8, 640, 0.85)))[..., None]
hollow = nd.gaussian_filter(h, 5 * MM, mode="wrap") - h
c = c * (1 - 0.34 * step(0.2, 3.6, hollow))[..., None]
c = np.clip(c, 0.004, 0.49)
put = lambda name, a: Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype("u1")[::-1]).save(f"{OUT}/{name}.jpg", quality=Q, subsampling=0, optimize=True)
c = np.clip(c * np.array([1.10, 0.86, 0.80]), 0.003, 0.49)          # as the wall is seen by this fire: a warm, deep red
put("brick", np.sqrt(2 * c)); put("brickrelief", np.stack([h / 8.5, 0.5 + 0.17 * big, 0.5 + 0.15 * (0.75 * mid + 0.65 * grit)], -1))
print("relief", h.min(), h.max(), "joint", (body < 0.5).mean())

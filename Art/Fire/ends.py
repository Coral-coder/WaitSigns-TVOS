#!/usr/bin/env python3
"""The sawn end of a log, face on, 24 cm across: colour, then its grain and its splits.  python ends.py OUT SIZE"""
import sys, numpy as np
from PIL import Image
OUT, N = sys.argv[1], int(sys.argv[2]); r = np.random.default_rng(12)
y, x = np.mgrid[0:N, 0:N].astype("f4") / N - 0.5; x *= 0.24; y *= 0.24
def noise(scale, seed, sx=1.0, sy=1.0, octaves=5, gain=0.5):
    q = np.random.default_rng(seed); out = 0; a = 1; tot = 0
    for o in range(octaves):
        kx, ky = max(2, int(0.24 * scale * sx * 2 ** o) + 2), max(2, int(0.24 * scale * sy * 2 ** o) + 2)
        if max(kx, ky) > N: break
        g = q.random((ky, kx)).astype("f4"); out = out + a * np.asarray(Image.fromarray(g).resize((N, N), Image.BICUBIC)); tot += a; a *= gain
    return out / tot
ss = lambda a, b, t: (lambda q: q * q * (3 - 2 * q))(np.clip((t - a) / (b - a), 0, 1))
px, py = 0.009, -0.006                                             # the heart is never quite in the middle
dx, dy = x - px + 0.010 * (noise(22, 1) - 0.5), y - py + 0.010 * (noise(22, 2) - 0.5)
ang = np.arctan2(dy, dx); d = np.hypot(dx, dy)
d = d * (1 + 0.06 * np.sin(ang + 0.7) + 0.035 * np.sin(2 * ang + 2.1) + 0.02 * np.sin(3 * ang + 4)) + 0.0014 * (noise(90, 3) - 0.5)
# Years: good ones wide, poor ones narrow. Each starts pale and ends in a thin dark line.
w = np.exp(r.normal(0, 0.34, 80)) * 0.0021; edges = np.concatenate([[0], np.cumsum(w)]); k = np.clip(np.searchsorted(edges, d) - 1, 0, 79)
f = np.clip((d - edges[k]) / w[k], 0, 1); late = ss(0.45, 0.97, f) * (1 - ss(0.985, 1.0, f)); year = r.random(80).astype("f4")[k]
rays = noise(260, 4, 1, 1, 3); saw = noise(16, 5, 1, 26, 4); saw2 = np.sin((y * np.cos(0.28) + x * np.sin(0.28)) * 2 * np.pi / 0.0032 + 6 * noise(20, 6))
heart = 1 - ss(0.052, 0.066, d + 0.006 * (noise(40, 7) - 0.5))
pale = np.stack([0.47 + 0 * d, 0.315 + 0 * d, 0.175 + 0 * d], -1); red = np.stack([0.33 + 0 * d, 0.185 + 0 * d, 0.092 + 0 * d], -1)
c = pale * (1 - heart[..., None]) + red * heart[..., None]
c *= (1 - (0.30 + 0.28 * year[..., None]) * late[..., None]) * (0.80 + 0.40 * noise(18, 8)[..., None]) * (0.86 + 0.28 * rays[..., None]) * (0.86 + 0.28 * saw[..., None]) * (0.965 + 0.035 * saw2[..., None])
c *= 1 - 0.45 * ss(0.58, 0.80, noise(14, 9))[..., None]             # damp and dirt
# It splits as it dries: a few deep checks from the heart, wide at the heart or at the rim, and hairlines.
split = np.zeros_like(d)
for i in range(17):
    a0 = r.uniform(-np.pi, np.pi) if i > 4 else [0.4, 2.0, -2.5, -1.2, 3.0][i]; big = i < 5
    s0, s1 = (r.uniform(0.0, 0.012), r.uniform(0.045, 0.10)) if big else (r.uniform(0.02, 0.06), r.uniform(0.06, 0.10))
    bend = a0 + r.uniform(-5, 5) * (d - 0.03) + 0.35 * (noise(60, 40 + i) - 0.5); off = np.abs(np.arctan2(np.sin(ang - bend), np.cos(ang - bend))) * d
    q = np.clip((d - s0) / (s1 - s0), 0, 1); wide = (0.00115 if big else 0.00035) * np.maximum(np.sin(np.pi * q ** (0.6 if i % 2 else 1.5)), 0) ** 0.7 * (d > s0) * (d < s1) * r.uniform(0.6, 1.2)
    split = np.maximum(split, ss(1.25, 0.65, off / np.maximum(wide, 1e-6)) * (wide > 5e-5))
split = np.maximum(split, ss(0.0022, 0.0010, d))
c = c * (1 - 0.965 * split[..., None])
# Bark round the outside.
rim = np.hypot(x, y) + 0.003 * (noise(70, 10) - 0.5); bark = ss(0.0815, 0.0835, rim)[..., None]
c = c * (1 - bark) + bark * (np.array([0.085, 0.052, 0.034], "f4") * (0.4 + 1.2 * noise(150, 11)[..., None]))
grain = np.clip(0.80 - 0.42 * late * (1 - 0.3 * year) + 0.25 * (saw - 0.5) + 0.20 * (rays - 0.5) + 0.05 * saw2, 0, 1)
np.save(f"{OUT}/end.npy", c.astype("f4")); np.save(f"{OUT}/endrelief.npy", np.stack([grain, 1 - split, noise(30, 12)], -1).astype("f4"))

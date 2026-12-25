#!/usr/bin/env python3
"""Paints the Apple TV yule log's wood from maths and noise: rough, furrowed bark (its colour, and how deep it is) and the
blocks that burnt wood splits into. 0.96 m of log across, 0.60 m round it, and it joins up at every edge.
  python3 Art/Fire/bark.py [folder]   writes bark.jpg and relief.jpg; the patches in relief.jpg's blue are kept as they were."""
import os, sys
import numpy as np
from PIL import Image
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "TV/Fire/Art")
W, H = 2048, 1280; LX, LY = 0.96, 0.60
rng = np.random.default_rng(1225)
fx = np.fft.rfftfreq(W, LX / W)[None, :]; fy = np.fft.fftfreq(H, LY / H)[:, None]
X, Y = np.meshgrid((np.arange(W) + 0.5) * LX / W, (np.arange(H) + 0.5) * LY / H)

def noise(long, wide, slope=1.8):
    """Smooth noise with its biggest lumps `long` metres along the log and `wide` round it, and finer ones on top. About -1...1."""
    f = np.sqrt((fx * long) ** 2 + (fy * wide) ** 2); a = np.fft.rfft2(rng.normal(size=(H, W))) * (1 / (1 + f ** 2) ** (slope / 2)) * (f > 0)
    n = np.fft.irfft2(a, s=(H, W)); return n / (2.2 * n.std())
def soft(a, b, x): t = np.clip((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t)
def blur(x, r): return np.fft.irfft2(np.fft.rfft2(x) * np.exp(-2 * (np.pi * r) ** 2 * (fx ** 2 + fy ** 2)), s=(H, W))

def cells(x, y, nx, ny, jitter, square=2.0, brick=0.5):
    """How far each place is from the line between its cell and the next (metres), and the cell's own number."""
    cx, cy = LX / nx, LY / ny; ix, iy = np.floor(x / cx).astype(int), np.floor(y / cy).astype(int)
    jx, jy, own = rng.random((ny, nx)), rng.random((ny, nx)), rng.random((ny, nx))
    best = np.full(x.shape, 9.0); second = best.copy(); who = np.zeros(x.shape)
    for dy in (-1, 0, 1, 2) if False else (-1, 0, 1):
        for dx in (-2, -1, 0, 1, 2):
            gx, gy = ix + dx, iy + dy; kx, ky = gx % nx, gy % ny
            px = (gx + 0.5 + brick * (ky % 2) + jitter * (jx[ky, kx] - 0.5)) * cx; py = (gy + 0.5 + jitter * (jy[ky, kx] - 0.5)) * cy
            d = ((np.abs(x - px) / cx) ** square + (np.abs(y - py) / cy) ** square) ** (1 / square)
            near = d < best; second = np.where(near, best, np.minimum(second, d)); who = np.where(near, own[ky, kx], who); best = np.where(near, d, best)
    return (second - best) * min(cx, cy) * 0.5, who

# Bark. Long ridges that split and join again, with deep furrows between them, each ridge cracked across into plates.
wx, wy = 0.034 * noise(0.12, 0.07), 0.016 * noise(0.20, 0.10) + 0.0042 * noise(0.040, 0.030)
ridge, own = cells(X + wx, Y + wy, 6, 22, 0.95, 1.6)
ridge2, own2 = cells(X + wx * 1.2 + 0.004 * noise(0.02, 0.02), Y + wy + 0.0012 * noise(0.014, 0.010), 17, 46, 0.95, 1.7)
fine = noise(0.016, 0.0035, 1.5); rough = noise(0.004, 0.0018, 1.2); lumps = noise(0.06, 0.022)
gapes = 0.5 + 0.5 * np.clip(noise(0.16, 0.08), -1, 1)
top = soft(0.0, 1.0, (ridge + 0.00045 * fine) / (0.0042 + 0.0030 * gapes))           # the big furrows: wide, with sloping sides
less = soft(0.0, 1.0, (ridge2 + 0.0003 * fine) / (0.0014 + 0.0010 * gapes))         # smaller ones on the ridges
less = 1 - (1 - less) * (0.30 + 0.45 * soft(-0.4, 0.8, noise(0.09, 0.05)))
plates, plate = cells(X + 0.5 * wx + 0.0035 * noise(0.014, 0.012), Y + wy, 24, 30, 1.0, 2.0)
cross = (1 - soft(0.0001, 0.0013, plates + 0.0002 * fine)) * soft(-0.10, 0.55, noise(0.05, 0.05)) * top
# The plates come off in flakes, leaving low steps along the grain.
k = 3.0 * (0.5 + 0.5 * np.clip(0.75 * noise(0.060, 0.012) + 0.35 * noise(0.014, 0.004), -1, 1)); flakes = (np.floor(k) + soft(0.0, 0.16, k - np.floor(k))) / 3.0
bark = top * (0.36 + 0.34 * less + 0.14 * (own - 0.5) + 0.07 * (own2 - 0.5) + 0.17 * flakes + 0.05 * lumps) - 0.20 * cross + 0.040 * fine * (0.35 + 0.65 * top) + 0.022 * rough + 0.13 * (1 - top) * (0.5 + 0.5 * noise(0.05, 0.003))
bark = np.clip(bark * 1.02 + 0.05, 0, 1)

hollow = np.clip((blur(bark, 0.006) - bark) * 2.6, 0, 1); edge = np.clip((bark - blur(bark, 0.0025)) * 3.0, -1, 1)
def mix(a, b, t): return a + (b - a) * t[..., None]
c = lambda *v: np.array(v, float)
old = soft(0.45, 0.85, bark + 0.08 * noise(0.07, 0.03))
col = mix(c(0.105, 0.062, 0.040), c(0.250, 0.170, 0.115), soft(0.10, 0.42, bark))
col = mix(col, c(0.360, 0.300, 0.240), old * (0.70 + 0.35 * noise(0.10, 0.04)).clip(0, 1))
col = mix(col, c(0.270, 0.155, 0.095), soft(0.25, 0.95, noise(0.040, 0.010) + 0.6 * (own2 - 0.5)) * 0.70 * top)   # redder wood where a flake has just gone
col = mix(col, c(0.440, 0.420, 0.370), soft(0.70, 1.1, noise(0.012, 0.010) + 0.50 * noise(0.14, 0.10)) * 0.50 * old)     # a little lichen
col *= (1 + 0.20 * fine + 0.18 * rough + 0.22 * edge + 0.12 * lumps + 0.16 * (own - 0.5) + 0.12 * (own2 - 0.5))[..., None] * (1 - 0.55 * hollow)[..., None]
srgb = np.sqrt(np.clip(col, 0, 1)) * 0.98      # the shader squares it again
Image.fromarray((np.clip(srgb, 0, 1) * 255 + 0.5).astype("u1")).save(f"{OUT}/bark.jpg", quality=90, subsampling=0)

# Burnt wood. It shrinks and splits into blocks, across the grain and along it: a few cracks gape, most are hairlines, and
# each block is domed, with the grain still showing on it.
warp = (0.0085 * noise(0.050, 0.040) + 0.0016 * noise(0.010, 0.008), 0.0070 * noise(0.070, 0.040) + 0.0013 * noise(0.010, 0.008))
big, block = cells(X + warp[0], Y + warp[1], 26, 24, 0.95, 2.6); small, bit = cells(X + 1.2 * warp[0], Y + 1.2 * warp[1], 74, 66, 1.0, 2.3)
size = soft(-0.45, 0.75, noise(0.055, 0.045))          # which cracks gape
deep = (1 - soft(0.0, 1.0, (big + 0.00012 * fine) / (0.0005 + 0.0026 * size ** 1.6))) * (0.30 + 0.70 * size)
thin = (1 - soft(0.0, 1.0, small / 0.00055)) * soft(-0.05, 0.75, noise(0.035, 0.035))
dome = 1 - (1 - np.clip(big / 0.010, 0, 1)) ** 2
char = 0.60 + 0.28 * dome + 0.10 * (block - 0.5) + 0.05 * noise(0.030, 0.0022, 1.4) + 0.02 * rough - 0.70 * deep - 0.14 * thin
patches = np.asarray(Image.open(f"{OUT}/relief.jpg").convert("RGB"))[..., 2]
rel = np.dstack([(bark * 255 + 0.5).astype("u1"), (np.clip(char, 0, 1) * 255 + 0.5).astype("u1"), patches])
Image.fromarray(rel).save(f"{OUT}/relief.jpg", quality=92, subsampling=0)
print("bark", bark.mean().round(3), bark.std().round(3), "char", char.mean().round(3), char.std().round(3))

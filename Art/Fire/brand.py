#!/usr/bin/env python3
"""The mark a hot iron leaves on the end of each log: a row of three triangles over a row of three circles.
Two straight rows, every shape the same size and well clear of the next.  python brand.py OUT.npy SIZE"""
import sys, math
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
OUT, N = sys.argv[1], int(sys.argv[2])
S = 1536; M = S / 0.24                       # pixels to a metre; the picture is 24 cm across, as textures.py's end is
im = Image.new("L", (S, S), 0); d = ImageDraw.Draw(im)
STEP, UP, R = 0.0450, 0.0235, 0.0148         # centre to centre, rows from the middle, size
for i in (-1, 0, 1):
    x, y = S / 2 + i * STEP * M, S / 2 - UP * M
    d.polygon([(x + 1.22 * R * M * math.cos(a), y + 0.25 * R * M + 1.22 * R * M * math.sin(a)) for a in (-math.pi / 2, math.pi / 6, 5 * math.pi / 6)], fill=255)
    x, y = S / 2 + i * STEP * M, S / 2 + UP * M
    d.ellipse((x - R * M, y - R * M, x + R * M, y + R * M), fill=255)
a = np.asarray(im, np.float32) / 255
# An iron never presses quite evenly, and the edges char a little ragged; the shapes stay where they are.
r = np.random.default_rng(4)
soft = lambda f: np.asarray(Image.fromarray(r.random((f, f)).astype(np.float32)).resize((S, S), Image.BICUBIC))
dx, dy = (soft(60) - 0.5) * 11, (soft(60) - 0.5) * 11
yy, xx = np.mgrid[0:S, 0:S]; a = a[np.clip((yy + dy).astype(int), 0, S - 1), np.clip((xx + dx).astype(int), 0, S - 1)]
a = np.asarray(Image.fromarray((a * 255).astype("u1")).filter(ImageFilter.GaussianBlur(4)), np.float32) / 255
a *= np.clip(0.62 + 0.60 * soft(7), 0, 1)
np.save(OUT, np.asarray(Image.fromarray((np.clip(a, 0, 1) * 255).astype("u1")).resize((N, N), Image.LANCZOS), np.float32) / 255)

#!/usr/bin/env python3
"""Packs the picture a new fire opens on, so that the yule log is up at once and sharp: one for each of Pile.openings.
  python3 opening.py RAW OUT      RAW-N-K.raw: what room.frag drew, all its looks together, for opening N: 1920 x 1080,
four bytes to a point, bottom row first; K is which of its four pictures. Draw them again whenever room.frag, pile.glsl,
how a fire begins or the bark, brick or coal pictures change."""
import sys
import numpy as np
from PIL import Image
RAW, OUT = sys.argv[1:3]; W, H = 1920, 1080
for n in range(3):
    a = [np.fromfile(f"{RAW}-{n}-{k}.raw", np.uint8).reshape(H, W, 4) for k in range(4)]
    put = lambda k, x: Image.fromarray(x).save(f"{OUT}/opening-{n}-{k}.jpg", quality=90, subsampling=0, optimize=True)
    for k in range(4): put(k, a[k][..., :3])
    put(4, np.stack([a[k][..., 3] for k in range(3)], -1)); put(5, np.repeat(a[3][..., 3:], 3, -1))

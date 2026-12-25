#!/usr/bin/env python3
"""Packs textures.py's surfaces into the pictures the apps carry.  python pack.py IN OUT WIDTH QUALITY"""
import sys, os
import numpy as np
from PIL import Image
IN, OUT, W, Q = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]); os.makedirs(OUT, exist_ok=True)
def put(name, a, w, h):
    im = Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype("u1"))
    if im.size != (w, h): im = im.resize((w, h), Image.LANCZOS)
    im.save(f"{OUT}/{name}.jpg", quality=Q, subsampling=0)
g = lambda n: np.load(f"{IN}/{n}.npy").astype("f4")
put("bark", np.sqrt(np.clip(g("bark") * 2, 0, 1)), W, W * 5 // 8); put("relief", g("relief"), W, W * 5 // 8)
er = g("endrelief")
er[..., 2] = np.asarray(Image.fromarray((np.load(f"{IN}/brand.npy") * 255).astype("u1")).resize(er.shape[1::-1], Image.LANCZOS), np.float32) / 255
e = np.concatenate([np.sqrt(np.clip(g("end"), 0, 1)), er], 1); put("end", e, W * 2 // 3, W // 3)
put("brick", np.sqrt(np.clip(g("brick") * 2, 0, 1)), W, W // 2); put("brickrelief", g("brickrelief"), W, W // 2)
put("coal", g("coal"), W // 2, W // 2)

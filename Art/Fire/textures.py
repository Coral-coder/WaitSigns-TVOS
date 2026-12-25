#!/usr/bin/env python3
"""Paints the yule log's surfaces from maths and noise: bark, burnt wood, sawn ends, firebrick, coals.
  python textures.py OUT WIDTH       (pictures come out as float .npy, packed by pack.py)
No photos and nothing downloaded: every texture is worked out here."""
import bpy, sys, math, os
import numpy as np
OUT, W = sys.argv[1], int(sys.argv[2]); os.makedirs(OUT, exist_ok=True)
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "scene.py")).read()
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene; sc.render.engine = "CYCLES"; sc.cycles.device = "CPU"; sc.cycles.samples = 4
exec(src[src.index("# ---------------------------------------------------------------- node helpers"):src.index("# ---------------------------------------------------------------- materials")])

def sheet(name, mesh, graph, w, h):
    """Bakes graph(g) -> colour onto mesh's UVs."""
    g = G(name); col = graph(g)
    e = g.n("ShaderNodeEmission", {0: col}); g.n("ShaderNodeOutputMaterial", {0: e.outputs[0]})
    im = bpy.data.images.new(name, w, h, float_buffer=True, alpha=False); im.colorspace_settings.name = "Non-Color"
    t = g.n("ShaderNodeTexImage"); t.image = im; g.t.nodes.active = t
    mesh.data.materials.clear(); mesh.data.materials.append(g.m)
    bpy.ops.object.select_all(action="DESELECT"); mesh.select_set(True); bpy.context.view_layer.objects.active = mesh
    bpy.ops.object.bake(type="EMIT", margin=0)
    a = np.empty(w * h * 4, dtype=np.float32); im.pixels.foreach_get(a)
    np.save(f"{OUT}/{name}.npy", a.reshape(h, w, 4)[::-1, :, :3].astype(np.float16)); print("made", name, w, h, flush=True)

def grid_mesh(name, f, nu, nv):
    u = np.linspace(0, 1, nu + 1); v = np.linspace(0, 1, nv + 1); U, V = np.meshgrid(u, v, indexing="ij")
    P = np.stack(f(U, V), -1).reshape(-1, 3); ids = np.arange((nu + 1) * (nv + 1)).reshape(nu + 1, nv + 1)
    F = np.stack([ids[:-1, :-1], ids[1:, :-1], ids[1:, 1:], ids[:-1, 1:]], -1).reshape(-1, 4)
    me = bpy.data.meshes.new(name); me.from_pydata(P.tolist(), [], F.tolist())
    lay = me.uv_layers.new(name="UVMap"); idx = np.empty(len(me.loops), dtype=np.int32); me.loops.foreach_get("vertex_index", idx)
    uv = np.stack([U, V], -1).reshape(-1, 2).astype(np.float32); lay.data.foreach_set("uv", uv[idx].ravel()); me.update()
    ob = bpy.data.objects.new(name, me); sc.collection.objects.link(ob); return ob

def grey(g, r, gg, b): return g.n("ShaderNodeCombineColor", {0: r, 1: gg, 2: b}).outputs[0]

# The log's skin, unrolled: 0.9 m along by once around a 0.09 m radius.
R = 0.09
skin = grid_mesh("skin", lambda u, v: ((u - 0.5) * 0.9, R * np.cos(v * 2 * np.pi), R * np.sin(v * 2 * np.pi)), 8, 256)
def skin_graph(g):
    v = g.coords(); vw = g.warp(v, 9.0, 0.035)
    m = lambda s: g.n("ShaderNodeMapping", {0: vw, 3: s}).outputs[0]
    vw = g.warp(vw, 40.0, 0.006)
    plates = g.edge(m((0.13, 1, 1)), 50.0)
    plates = g.math("ADD", plates, g.math("MULTIPLY", g.math("SUBTRACT", g.noise(m((0.22, 1, 1)), 75.0, 8.0, 0.66), 0.5), 0.26))
    furrow = g.math("POWER", g.ramp(plates, 0.0, 0.24, smooth=False), 0.75)
    split = g.ramp(g.math("ADD", g.edge(m((1.0, 0.36, 0.36)), 52.0), g.math("MULTIPLY", g.math("SUBTRACT", g.noise(v, 90.0, 5.0), 0.5), 0.10)), -0.01, 0.05)
    fl = g.noise(m((0.32, 1, 1)), 46.0, 7.0, 0.60)
    flake = g.math("ADD", g.ramp(fl, 0.40, 0.425), g.math("ADD", g.ramp(fl, 0.48, 0.505), g.ramp(fl, 0.56, 0.585)))
    fib = g.noise(m((0.10, 1, 1)), 170.0, 9.0, 0.66)
    grit = g.noise(v, 420.0, 5.0, 0.65); lumps = g.noise(v, 7.0, 3.0)
    h = g.math("ADD", g.math("MULTIPLY", furrow, 0.46), g.math("ADD", g.math("MULTIPLY", split, 0.05), g.math("ADD", g.math("ADD", g.math("MULTIPLY", fib, 0.26), g.math("MULTIPLY", flake, 0.055)), g.math("MULTIPLY", grit, 0.13))))
    vc = g.warp(g.warp(v, 5.0, 0.03), 16.0, 0.012)
    mc = lambda s: g.n("ShaderNodeMapping", {0: vc, 3: s}).outputs[0]
    chk = g.ramp(g.edge(mc((0.66, 1, 1)), 40.0, 0.78), 0.0, 0.11)
    fine = g.ramp(g.edge(mc((0.8, 1, 1)), 118.0, 0.85), 0.0, 0.12)
    hc = g.math("ADD", g.math("MULTIPLY", chk, 0.60), g.math("ADD", g.math("MULTIPLY", fine, 0.18), g.math("MULTIPLY", g.noise(vc, 150.0, 7.0, 0.62), 0.22)))
    wild = g.noise(v, 12.0, 8.0, 0.62)
    return v, vw, h, hc, wild, lumps, fib
def bark_color(g):
    v, vw, h, hc, wild, lumps, fib = skin_graph(g)
    col = g.mix(g.ramp(h, 0.30, 0.86), (0.012, 0.008, 0.006), (0.260, 0.185, 0.132))
    col = g.mix(g.math("MULTIPLY", g.ramp(lumps, 0.42, 0.72), 0.40), col, (0.27, 0.225, 0.180))
    col = g.mix(g.math("MULTIPLY", g.ramp(g.noise(v, 5.0, 6.0), 0.52, 0.70), 0.50), col, (0.105, 0.105, 0.062))
    col = g.mix(g.math("MULTIPLY", g.ramp(g.noise(v, 28.0, 6.0, 0.7), 0.60, 0.70), 0.35), col, (0.33, 0.33, 0.27))
    return col
if W: 
    w, h = W, W * 5 // 8
    sheet("bark", skin, bark_color, w, h)
    sheet("relief", skin, lambda g: (lambda s: grey(g, s[2], s[3], s[4]))(skin_graph(g)), w, h)

# Sawn end of a log, face on: colour, then depth of its rings and splits.
bpy.data.objects.remove(skin)
face = grid_mesh("face", lambda u, v: (0 * u, (u - 0.5) * 0.24, (v - 0.5) * 0.24), 4, 4)
def end_graph(g):
    v = g.coords(); vw = g.warp(v, 14.0, 0.012)
    s3 = g.n("ShaderNodeSeparateXYZ", {0: vw}).outputs
    r = g.math("SQRT", g.math("ADD", g.math("MULTIPLY", s3[1], s3[1]), g.math("MULTIPLY", s3[2], s3[2])))
    ring = g.math("PINGPONG", g.math("MULTIPLY", g.math("ADD", r, g.math("MULTIPLY", g.noise(v, 30.0, 3.0), 0.004)), 260.0), 0.5)
    ang = g.math("ARCTAN2", s3[1], s3[2])
    checks = g.ramp(g.edge(g.n("ShaderNodeCombineXYZ", {0: g.math("MULTIPLY", ang, 1.3), 1: g.math("MULTIPLY", r, 5.0), 2: 0.7}).outputs[0], 1.9), 0.0, 0.016)
    saw = g.noise(g.n("ShaderNodeMapping", {0: v, 3: (1, 1, 0.08)}).outputs[0], 260.0, 5.0)
    return v, r, ring, checks, g.math("ADD", g.math("MULTIPLY", checks, 0.45), g.math("ADD", g.math("MULTIPLY", ring, 0.45), g.math("MULTIPLY", saw, 0.22)))
def end_color(g):
    v, r, ring, checks, h = end_graph(g)
    col = g.mix(g.ramp(ring, 0.05, 0.42), (0.20, 0.105, 0.050), (0.50, 0.315, 0.165))
    col = g.mix(g.ramp(g.math("ADD", r, g.math("MULTIPLY", g.noise(v, 22.0, 4.0), 0.03)), 0.060, 0.096), col, (0.13, 0.075, 0.042))
    return g.mix(g.math("SUBTRACT", 1.0, checks), col, (0.010, 0.006, 0.005))
sheet("end", face, end_color, W // 3, W // 3)
sheet("endrelief", face, lambda g: (lambda s: grey(g, s[4], s[3], 0.0))(end_graph(g)), W // 3, W // 3)

# Firebrick: 2.4 m by 1.2 m of wall, enough for the back and both sides.
bpy.data.objects.remove(face)
wall = grid_mesh("wall", lambda u, v: (u * 2.4, 0 * u, v * 1.2), 4, 4)
def brick_graph(g):
    v = g.coords(); s = g.n("ShaderNodeSeparateXYZ", {0: v}).outputs
    uv = g.n("ShaderNodeCombineXYZ", {0: s[0], 1: s[2], 2: 0.0}).outputs[0]
    wuv = g.warp(g.warp(uv, 3.0, 0.014), 24.0, 0.008)
    b = g.n("ShaderNodeTexBrick", {"Vector": wuv, "Scale": 1.0, "Mortar Size": 0.0066, "Mortar Smooth": 0.55, "Bias": 0.0, "Brick Width": 0.2, "Row Height": 0.0667,
                                   "Color1": (0, 0, 0, 1), "Color2": (1, 1, 1, 1), "Mortar": (0.5, 0.5, 0.5, 1)}); b.offset = 0.5
    pit = g.noise(v, 70.0, 9.0, 0.70); big = g.noise(v, 6.0, 6.0); chips = g.ramp(g.noise(v, 26.0, 7.0, 0.72), 0.58, 0.70)
    h = g.math("ADD", g.math("MULTIPLY", g.math("SUBTRACT", 1.0, b.outputs[1]), 0.62), g.math("ADD", g.math("MULTIPLY", pit, 0.32), g.math("MULTIPLY", chips, -0.24)))
    return v, b, pit, big, h
def brick_color(g):
    v, b, pit, big, h = brick_graph(g)
    col = g.mix(b.outputs[0], (0.150, 0.072, 0.046), (0.35, 0.205, 0.132))
    col = g.mix(g.math("MULTIPLY", g.ramp(pit, 0.40, 0.68), 0.55), col, (0.150, 0.086, 0.062))
    col = g.mix(g.math("MULTIPLY", g.ramp(big, 0.44, 0.66), 0.50), col, (0.33, 0.255, 0.20))
    return g.mix(b.outputs[1], col, (0.135, 0.120, 0.105))
sheet("brick", wall, brick_color, W, W // 2)
sheet("brickrelief", wall, lambda g: (lambda s: grey(g, s[4], s[3], s[2]))(brick_graph(g)), W, W // 2)

# The bed: lumps of coal under and among ash, 0.5 m square, repeating.
def lumps(n, count, seed, lo, hi):
    r = np.random.default_rng(seed); H = np.zeros((n, n), np.float32); I = np.zeros((n, n), np.float32); yy, xx = np.mgrid[0:n, 0:n]
    for _ in range(count):
        s = r.uniform(lo, hi) * n; cx, cy = r.uniform(0, n, 2); a = r.uniform(0, 6.28); k = int(s * 1.5) + 2
        ix = (np.arange(int(cx) - k, int(cx) + k)); iy = (np.arange(int(cy) - k, int(cy) + k)); X, Y = np.meshgrid(ix - cx, iy - cy)
        px, py = X * np.cos(a) + Y * np.sin(a), -X * np.sin(a) + Y * np.cos(a)
        dirs = np.sort(r.uniform(0, 6.28, 7)); d = np.full(X.shape, -9.0)
        for q in dirs: d = np.maximum(d, px * np.cos(q) + py * np.sin(q) * 1.3 - s * r.uniform(0.6, 1.0))
        top = np.clip(-d / (s * 0.42), 0, 1); top = np.sqrt(top) * r.uniform(0.45, 1.0) + (px * r.normal() + py * r.normal()) / s * 0.10 * (top > 0)
        J, K = np.meshgrid(ix % n, iy % n); cur = H[K, J]; m = top > cur; cur[m] = top[m]; H[K, J] = cur; c2 = I[K, J]; c2[m] = r.uniform(); I[K, J] = c2
    return np.clip(H, 0, 1), I
def tnoise(n, f, seed, oct=6, rough=0.55):
    r = np.random.default_rng(seed); out = np.zeros((n, n), np.float32); a = 1.0; tot = 0
    for _ in range(oct):
        if f > n // 2: break
        g0 = r.random((f, f)).astype(np.float32); x = np.arange(n) * f / n; i = x.astype(int); t = x - i; t = t * t * (3 - 2 * t)
        A = g0[np.ix_(i % f, i % f)]; B = g0[np.ix_(i % f, (i + 1) % f)]; C = g0[np.ix_((i + 1) % f, i % f)]; D = g0[np.ix_((i + 1) % f, (i + 1) % f)]
        out += a * ((A * (1 - t) + B * t) * (1 - t[:, None]) + (C * (1 - t) + D * t) * t[:, None]); tot += a; a *= rough; f *= 2
    return out / tot
n = W // 2
H, I = lumps(n, 620, 5, 0.018, 0.052)
H = np.clip(H * 0.86 + (tnoise(n, 24, 1) - 0.5) * 0.35 * (H > 0) + tnoise(n, 8, 2) * 0.12, 0, 1)
ash = np.clip((tnoise(n, 10, 3, 7, 0.62) - 0.40) * 3.2, 0, 1)
np.save(f"{OUT}/coal.npy", np.stack([H, I, ash], -1).astype(np.float16)); print("made coal")

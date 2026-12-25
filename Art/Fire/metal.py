#!/usr/bin/env python3
"""Turns the yule log's shaders (Art/Fire/sh) into Metal for the Apple TV app. The Android TV app has its
own, in AndroidTV/app/src/main/assets/fire. Needs glslangValidator and spirv-cross.  python3 Art/Fire/metal.py"""
import json, os, re, subprocess, tempfile
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC, OUT = f"{ROOT}/Art/Fire/sh", f"{ROOT}/TV/Fire/Art/fire-shaders.json"
PASSES = "push swell press settle burn glow blur light scene spark room wood copy keep ember field".split()
read = lambda n: open(f"{SRC}/{n}").read()
places, made = {}, {}

def vulkan(name):
    s = read(name)
    for part in ("common", "pile", "pops"): s = s.replace(f"//#{part}", read(f"{part}.glsl"))
    s = s.replace("#version 300 es", "#version 450").replace("gl_VertexID", "gl_VertexIndex")
    for block, at in (("Frame", 0), ("Pile", 1), ("Pops", 2)): s = s.replace(f"layout(std140) uniform {block}", f"layout(std140, set = 0, binding = {at}) uniform {block}")
    n = [0, 0, 3]; slots = {}
    def tex(m):
        slots[m.group(1)] = n[2]; n[2] += 1; return f"layout(set = 0, binding = {slots[m.group(1)]}) uniform sampler2D {m.group(1)};"
    s = re.sub(r"^uniform sampler2D (\w+);", tex, s, flags=re.M)
    def io(m):
        k = m.group(1) == "out"; n[k] += 1; return f"layout(location = {n[k] - 1}) {m.group(0)}"
    s = re.sub(r"^(in|out) \w+ \w+;", io, s, flags=re.M)
    if name.endswith(".frag"): places[name[:-5]] = slots
    return s

def metal(name, entry, flip=False):
    stage = name.split(".")[1]
    with tempfile.TemporaryDirectory() as d:
        open(f"{d}/a.{stage}", "w").write(vulkan(name))
        subprocess.run(["glslangValidator", "-V", "-o", f"{d}/a.spv", f"{d}/a.{stage}"], check=True, stdout=subprocess.PIPE)
        cmd = ["spirv-cross", f"{d}/a.spv", "--msl", "--msl-version", "20300", "--msl-decoration-binding", "--rename-entry-point", "main", entry, stage]
        if flip: cmd.append("--flip-vert-y")
        out = subprocess.run(cmd, check=True, stdout=subprocess.PIPE, text=True).stdout
    made[entry] = out

if __name__ == "__main__":
    # Metal counts a picture's rows from the top. Turning everything drawn off screen over keeps the sums the same as on Android.
    metal("full.vert", "fire_full", True); metal("full.vert", "fire_screen"); metal("spark.vert", "fire_sparks")
    for p in PASSES: metal(f"{p}.frag", f"fire_{p}")
    with open(f"{ROOT}/TV/Fire/FirePlaces.swift", "w") as f:
        f.write("// Made by Art/Fire/metal.py: where each pass looks for its pictures.\nenum FirePlaces {\n    static let of: [String: [String: Int]] = [\n")
        for p in PASSES: f.write(f'        "{p}": [' + (", ".join(f'"{k}": {v}' for k, v in places[p].items()) or ":") + "],\n")
        f.write("    ]\n}\n")
    # fire.metallib is these same words already compiled, so the Apple TV doesn't have to. The Macs that build the app have no
    # Metal compiler (xcodebuild -downloadComponent MetalToolchain gets one), so it is made whenever these change and kept here:
    #   for each: xcrun -sdk appletvos metal -std=ios-metal2.3 -target air64-apple-tvos17.0 -c NAME.metal
    #   then: xcrun -sdk appletvos metallib *.air -o TV/Fire/Art/fire.metallib
    # Should it not load, the app compiles the words itself, which takes seconds. Art/Fire/fire.metallib.of says which words it was made from.
    json.dump(made, open(OUT, "w"), indent=0)
    print(len(made), "shaders")

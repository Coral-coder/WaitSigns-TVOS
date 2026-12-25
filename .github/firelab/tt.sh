# What the older Apple TV's own graphics compiler makes of the shaders, and how long it takes.
o=$out/tt.txt; : > $o; say() { echo "$(date -u +%T) $*" >> $o; }
for t in metal metal-tt metal-arch metal-lipo metal-objdump metal-source metal-config metal-package-builder metal-readobj; do say "$t: $(xcrun -f $t 2>&1 | tail -1)"; done
T=$(dirname "$(xcrun -sdk appletvos metal --print-prog-name=metal 2>/dev/null || xcrun -f metal)"); ls "$T" >> $o 2>&1
xcrun metal-tt --help >> $o 2>&1; xcrun metal-arch --help >> $o 2>&1; xcrun metal-arch >> $o 2>&1
find / -path /System/Volumes -prune -o \( -name "*AGXMetalA1*" -o -name "*applegpu*" -o -name "*AGXCompiler*" \) -print 2>/dev/null | head -60 >> $o
lib tv appletvos air64-apple-tvos17.0 ios-metal2.3
python3 - <<'P'
import json
four=[{"pixel_format":"RGBA8Unorm","blending_enabled":True,"source_rgb_blend_factor":"BlendAlpha","source_alpha_blend_factor":"BlendAlpha","destination_rgb_blend_factor":"OneMinusBlendAlpha","destination_alpha_blend_factor":"OneMinusBlendAlpha"}]*4
jobs=[(n,"full",[{"pixel_format":"RG16Float"}]) for n in "push swell press settle burn copy".split()]+[(n,"full",[{"pixel_format":"RGBA16Float"}]) for n in "glow blur light ember field".split()]+[("wood","full",[{"pixel_format":"RGBA8Unorm"}]),("keep","full",four),("room","full",four),("scene","screen",[{"pixel_format":"BGRA8Unorm"}]),("spark","sparks",[{"pixel_format":"BGRA8Unorm","blending_enabled":True,"source_rgb_blend_factor":"One","source_alpha_blend_factor":"One","destination_rgb_blend_factor":"OneMinusSourceColor","destination_alpha_blend_factor":"OneMinusSourceColor"}])]
def doc(js): return {"libraries":{"paths":[{"label":"fire","path":"/tmp/lab/fire-tv.metallib"}]},"pipelines":{"render_pipelines":[{"vertex_function":f"alias:fire#fire_{v}","fragment_function":f"alias:fire#fire_{n}","color_attachments":f} for n,v,f in js]}}
json.dump(doc(jobs),open("/tmp/all.mtlp-json","w"),indent=1)
for j in jobs: json.dump(doc([j]),open(f"/tmp/{j[0]}.mtlp-json","w"),indent=1)
P
s=$(date +%s); lim 400 xcrun -sdk appletvos metal-tt $out/fire-tv.metallib /tmp/all.mtlp-json -o $out/fire-gpu.metallib >> $o 2>&1; say "all: $? in $(($(date +%s)-s)) s, $(stat -f %z $out/fire-gpu.metallib 2>/dev/null)"
xcrun metal-lipo -archs $out/fire-gpu.metallib >> $o 2>&1; xcrun metal-readobj --help 2>&1 | head -5 >> $o
for n in room scene wood burn; do s=$(date +%s); lim 200 xcrun -sdk appletvos metal-tt $out/fire-tv.metallib /tmp/$n.mtlp-json -o /tmp/$n.gpu >> $o 2>&1; say "$n: $? in $(($(date +%s)-s)) s"; done
save

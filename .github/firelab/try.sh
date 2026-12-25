lib tv appletvos air64-apple-tvos17.0 ios-metal2.3
python3 $L/variants.py $F/Art/fire-shaders.json /tmp/var.json >> $o
rm -rf /tmp/v; mkdir -p /tmp/v; python3 -c "import json;[open('/tmp/v/%s.metal'%k,'w').write(v) for k,v in json.load(open('/tmp/var.json')).items()]"
for m in /tmp/v/*.metal; do xcrun -sdk appletvos metal -std=ios-metal2.3 -target air64-apple-tvos17.0 -c $m -o ${m%.metal}.air >> $o 2>&1; done; xcrun -sdk appletvos metallib /tmp/v/*.air /tmp/m-tv/*.air -o /tmp/v/all.metallib >> $o 2>&1
python3 - <<'P'
import json
B={"blending_enabled":True,"source_rgb_blend_factor":"BlendAlpha","source_alpha_blend_factor":"BlendAlpha","destination_rgb_blend_factor":"OneMinusBlendAlpha","destination_alpha_blend_factor":"OneMinusBlendAlpha"}
four=[dict(B,pixel_format="RGBA8Unorm")]*4
jobs=[(n,"full",[{"pixel_format":"RG16Float"}]) for n in "push swell press settle burn copy push_asis push_none burn_asis burn_none push_dyn burn_dyn push_flat burn_flat".split()]+[(n,"full",[{"pixel_format":"RGBA16Float"}]) for n in "glow blur light ember field".split()]+[("wood","full",[{"pixel_format":"RGBA8Unorm"}]),("keep","full",four),("room","full",four),("scene","screen",[{"pixel_format":"BGRA8Unorm"}])]
for n,v,f in jobs: json.dump({"libraries":{"paths":[{"label":"fire","path":"/tmp/v/all.metallib"}]},"pipelines":{"render_pipelines":[{"vertex_function":f"alias:fire#fire_{v}","fragment_function":f"alias:fire#fire_{n}","color_attachments":f}]}},open(f"/tmp/v/{n}.mtlp-json","w"))
P
for n in swell push burn push_none burn_none push_dyn burn_dyn push_flat burn_flat glow light ember field wood scene room keep; do s=$(perl -MTime::HiRes=time -e 'print time'); lim 100 xcrun -sdk appletvos metal-tt /tmp/v/all.metallib /tmp/v/$n.mtlp-json -o /tmp/v/$n.gpu >> $o 2>&1; r=$?; say "$n: $r in $(perl -MTime::HiRes=time -e "printf '%.1f', time-$s") s $(xcrun metal-lipo -archs /tmp/v/$n.gpu 2>&1 | head -3)"; done

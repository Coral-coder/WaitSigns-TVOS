export TVOS_DEPLOYMENT_TARGET=17.0

python3 $L/variants.py $F/Art/fire-shaders.json /tmp/var.json >> $o
rm -rf /tmp/v; mkdir -p /tmp/v; python3 -c "import json;[open('/tmp/v/%s.metal'%k,'w').write(v) for k,v in list(json.load(open('/tmp/var.json')).items())+list(json.load(open('$F/Art/fire-shaders.json')).items())]"
ls /tmp/v/*.metal | xargs -P 4 -I{} sh -c 'xcrun -sdk appletvos metal -std=ios-metal2.3 -target air64-apple-tvos17.0 -c {} -o {}.air 2>&1 | grep -A3 error:' >> $o; xcrun -sdk appletvos metallib /tmp/v/*.air -o /tmp/v/all.metallib >> $o 2>&1; say "metallib $(stat -f %z /tmp/v/all.metallib)"; save
python3 - <<'P'
import json
B={"blending_enabled":True,"source_rgb_blend_factor":"BlendAlpha","source_alpha_blend_factor":"BlendAlpha","destination_rgb_blend_factor":"OneMinusBlendAlpha","destination_alpha_blend_factor":"OneMinusBlendAlpha"}
four=[dict(B,pixel_format="RGBA8Unorm")]*4
jobs=[(n,"full",[{"pixel_format":"RG16Float"}]) for n in "push swell press settle burn copy push_asis push_none burn_asis burn_none push_dyn burn_dyn push_flat burn_flat".split()]+[(n,"full",[{"pixel_format":"RGBA16Float"}]) for n in "glow blur light ember field".split()]+[("wood","full",[{"pixel_format":"RGBA8Unorm"}]),("keep","full",four),("room","full",four),("scene","screen",[{"pixel_format":"BGRA8Unorm"}])]
for n,v,f in jobs: json.dump({"libraries":{"paths":[{"label":"fire","path":"/tmp/v/all.metallib"}]},"pipelines":{"render_pipelines":[{"vertex_function":f"alias:fire#fire_{v}","fragment_function":f"alias:fire#fire_{n}","color_attachments":f}]}},open(f"/tmp/v/{n}.mtlp-json","w"))
P
one() { local s=$(perl -MTime::HiRes=time -e 'print time') a=$2; lim ${3:-100} xcrun -sdk appletvos metal-tt ${a:+-arch $a} /tmp/v/all.metallib /tmp/v/$1.mtlp-json -o /tmp/v/$1.$a.gpu > /tmp/v/$1.$a.log 2>&1; local r=$?; say "$1 ${a:-all}: $r in $(perl -MTime::HiRes=time -e "printf '%.1f', time-$s") s $(xcrun metal-lipo -archs /tmp/v/$1.$a.gpu 2>&1 | head -3) $(head -4 /tmp/v/$1.$a.log | tr '\n' ' ')"; }
for a in applegpu_g9g applegpu_g9p applegpu_g11p; do one swell $a; done; say "with -target:"; lim 60 xcrun -sdk appletvos metal-tt -target air64-apple-tvos17.0 -arch applegpu_g9g /tmp/v/all.metallib /tmp/v/swell.mtlp-json -o /tmp/v/x.gpu >> $o 2>&1; say "$?"; lim 60 xcrun -sdk appletvos metal-tt -platform_version tvos 17.0 26.0 -arch applegpu_g9g /tmp/v/all.metallib /tmp/v/swell.mtlp-json -o /tmp/v/x.gpu >> $o 2>&1; say "$?"; save
for n in "push push_none" "burn burn_none" "push_dyn push_flat" "burn_dyn burn_flat" "wood scene" "room glow"; do for j in $n; do one $j applegpu_g9g 90 & done; wait; save; done

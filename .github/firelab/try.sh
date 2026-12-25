X=$(dirname "$(xcrun -f metal-tt)"); LL=$X/../metal/32023/lib; ls $LL >> $o; for d in $LL/libapplegpu*.dylib; do say "$(basename $d): $(strings - $d | grep -oE 'applegpu_g[0-9]+[a-z]*' | sort -u | tr '\n' ' ')"; done
strings - $X/../metal/32023/bin/applegpu-nt | grep -E '^-[a-zA-Z_-]+$|arch' | head -60 >> $o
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
one swell ""; one swell applegpu_g10p; one swell applegpu_g10g; save
for n in push burn push_none burn_none push_dyn burn_dyn push_flat burn_flat wood scene; do one $n applegpu_g10p 60 & one $n applegpu_g10g 60 & wait; save; done

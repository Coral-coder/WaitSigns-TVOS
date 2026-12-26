best=$(ls -d /Applications/Xcode*.app | grep -iv beta | sort -V | tail -1)
say() { echo "$*" | tee -a $out/tt.txt; }; : > $out/tt.txt
(export TVOS_DEPLOYMENT_TARGET=17.0
lib() { rm -rf /tmp/m-$1; mkdir -p /tmp/m-$1; python3 -c "import json;[open('/tmp/m-$1/%s.metal'%k,'w').write(v) for k,v in json.load(open('$F/Art/fire-shaders.json')).items()]"
  for m in /tmp/m-$1/*.metal; do xcrun -sdk $2 metal -std=$4 -target $3 -c "$m" -o "${m%.metal}.air" 2>&1 | grep -A3 error; done; xcrun -sdk $2 metallib /tmp/m-$1/*.air -o $out/fire-$1.metallib 2>&1 | tail -3; note "compiled for $1: $(stat -f %z $out/fire-$1.metallib)"; }
lib tv appletvos air64-apple-tvos17.0 ios-metal2.3 & a=$!; lib sim appletvsimulator air64-apple-tvos17.0-simulator ios-metal2.3 & c=$!; wait $a $c; shasum -a 256 $F/Art/fire-shaders.json > $out/fire-tv.of; save
rm -rf /tmp/v; mkdir -p /tmp/v; python3 - <<'P'
import json
B={"blending_enabled":True,"source_rgb_blend_factor":"BlendAlpha","source_alpha_blend_factor":"BlendAlpha","destination_rgb_blend_factor":"OneMinusBlendAlpha","destination_alpha_blend_factor":"OneMinusBlendAlpha"}
four=[dict(B,pixel_format="RGBA8Unorm")]*4
jobs=[(n,"full",[{"pixel_format":"RG16Float"}]) for n in "push swell press settle burn copy".split()]+[(n,"full",[{"pixel_format":"RGBA16Float"}]) for n in "glow blur light ember field".split()]+[("wood","full",[{"pixel_format":"RGBA8Unorm"}]),("keep","full",four),("room","full",four),("scene","screen",[{"pixel_format":"BGRA8Unorm"}]),("spark","sparks",[{"pixel_format":"BGRA8Unorm","blending_enabled":True,"source_rgb_blend_factor":"One","source_alpha_blend_factor":"One","destination_rgb_blend_factor":"OneMinusSourceColor","destination_alpha_blend_factor":"OneMinusSourceColor"}])]
doc=lambda js:{"libraries":{"paths":[{"label":"fire","path":"/tmp/lab/fire-tv.metallib"}]},"pipelines":{"render_pipelines":[{"vertex_function":f"alias:fire#fire_{v}","fragment_function":f"alias:fire#fire_{n}","color_attachments":f} for n,v,f in js]}}
json.dump(doc(jobs),open("/tmp/v/all.mtlp-json","w"))
for j in jobs: json.dump(doc([j]),open(f"/tmp/v/{j[0]}.mtlp-json","w"))
P
one() { local s=$(perl -MTime::HiRes=time -e 'print time') a=$2; lim ${3:-100} xcrun -sdk appletvos metal-tt -arch $a $out/fire-tv.metallib /tmp/v/$1.mtlp-json -o /tmp/v/$1.$a.gpu > /tmp/v/$1.$a.log 2>&1; local r=$?; say "$1 $a: $r in $(perl -MTime::HiRes=time -e "printf '%.1f', time-$s") s $(head -4 /tmp/v/$1.$a.log | tr '\n' ' ')"; }
for n in push swell press settle burn copy glow blur light ember field wood keep room scene spark; do one $n applegpu_g9g 90; done; for g in g9g g4p g11p g14p; do one all applegpu_$g 90; done; note "timed"; save
)
git checkout -q -- TV; python3 $L/patch3.py $F/FireScreen.swift; note "34 patched $?"; rm -f /tmp/yule-lab.txt; . $L/app-run.sh
[ -n "$STOP" ] || { start SIMCTL_CHILD_DEAD=20 SIMCTL_CHILD_TOSS=30; for k in 1 2 3 4 5; do sleep 9; look dead-$k; cp /tmp/yule-lab.txt $out/lab-dead.txt; done; save; }
[ -n "$STOP" ] || { rm -f /tmp/yule-lab.txt; start SIMCTL_CHILD_DEAD=15 SIMCTL_CHILD_KEEPS=1; for k in 1 2 3 4; do sleep 9; look keeps-$k; cp /tmp/yule-lab.txt $out/lab-keeps.txt; done; save; rm -f /tmp/yule-lab.txt; }
[ -n "$STOP" ] || { start SIMCTL_CHILD_AGE=3700 A=1; for k in $(seq 10 27); do sleep 5; look low-$k; done; cp /tmp/yule-lab.txt $out/lab-low.txt; save; rm -f /tmp/yule-lab.txt; }
[ -n "$STOP" ] || { start SIMCTL_CHILD_TOSS=400 A=1; b=$(date +%s); k=0; while [ $(($(date +%s) - b)) -lt 3600 ]; do sleep 50; k=$((k+1)); look long-$(printf %02d $k)-$((($(date +%s) - b) / 60))m; cp /tmp/yule-lab.txt $out/lab-long.txt; save; done; logs 65 long; save; }

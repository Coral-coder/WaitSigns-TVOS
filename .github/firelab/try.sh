best=$(ls -d /Applications/Xcode*.app | grep -iv beta | sort -V | tail -1)
udid=$(xcrun simctl list devices available | grep -E "Apple TV" | grep 4K | tail -1 | grep -oE '[0-9A-F-]{36}')
(lim 300 xcrun simctl boot "$udid"; lim 400 xcrun simctl bootstatus "$udid" -b > /dev/null 2>&1; note booted) & boot=$!
(command -v xcodegen >/dev/null || for i in 1 2 3; do brew install --quiet xcodegen > /dev/null 2>&1 && break; sleep 5; done; note "xcodegen $(command -v xcodegen)") & gen=$!
lib() { rm -rf /tmp/m-$1; mkdir -p /tmp/m-$1; python3 -c "import json;[open('/tmp/m-$1/%s.metal'%k,'w').write(v) for k,v in json.load(open('$F/Art/fire-shaders.json')).items()]"
  for m in /tmp/m-$1/*.metal; do xcrun -sdk $2 metal -std=$4 -target $3 -c "$m" -o "${m%.metal}.air" 2>&1 | grep -A3 error; done; xcrun -sdk $2 metallib /tmp/m-$1/*.air -o $out/fire-$1.metallib 2>&1 | tail -3; note "compiled for $1: $(stat -f %z $out/fire-$1.metallib)"; }
lim 280 xcrun -sdk appletvos swiftc -typecheck -swift-version 5 -target arm64-apple-tvos17.0 $(find TV Shared -name "*.swift") > $out/types.txt 2>&1 & ty=$!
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
for n in push swell press settle burn copy glow blur light ember field wood keep room scene spark; do one $n applegpu_g9g 90; done; for g in g9g g4p g11p g14p; do one all applegpu_$g 90; done; note "timed"; wait $ty; note "types $(grep -c ': error: ' $out/types.txt)"; save
(cp $F/Art/fire-shaders.json /tmp/new.json; mkdir -p /tmp/o/TV/Fire/Art; cp $L/was.json /tmp/o/TV/Fire/Art/fire-shaders.json; cd /tmp/o; lib was macosx air64-apple-macos14.0 macos-metal2.3); lib mac macosx air64-apple-macos14.0 macos-metal2.3
mkdir -p /tmp/sfilm/r; cp $L/cmp.swift /tmp/sfilm/main.swift; sed -e 's/private //' $F/FireRenderer.swift > /tmp/sfilm/r/FireRenderer.swift
lim 280 xcrun swiftc -O -swift-version 5 -target arm64-apple-macos15.0 -o /tmp/cmp $F/Pile.swift $F/FireShow.swift $F/FireMixer.swift $F/FirePlaces.swift $F/FireTrace.swift /tmp/sfilm/r/FireRenderer.swift /tmp/sfilm/main.swift > $out/build-cmp.txt 2>&1; note "cmp built $?"
: > $out/cmp.txt; for r in 1 2; do for v in was mac; do lim 100 /tmp/cmp $ART $out/fire-$v.metallib - 4 >> $out/cmp.txt 2>&1 < /dev/null; done; done; note "compared"; save
cp $out/fire-sim.metallib $F/Art/fire.metallib; wait $gen
xcodegen generate > $out/gen.txt 2>&1; lim 900 xcodebuild build-for-testing -project ParkWait.xcodeproj -scheme YuleTests -configuration Release -destination "id=$udid" -derivedDataPath /tmp/dd ARCHS=arm64 CODE_SIGNING_ALLOWED=NO ENABLE_PREVIEWS=NO > /tmp/dd.log 2>&1; note "app built $?"; grep -E 'error: ' /tmp/dd.log | sort -u | head -20 > $out/app-errors.txt; tail -5 /tmp/dd.log >> $out/app-errors.txt; save; wait $boot
app=$(find /tmp/dd/Build/Products -maxdepth 2 -name "ParkWait.app" -path "*appletvsimulator*" | head -1)
json='{"screens":["welcome","waits","hours"],"seenScreens":["welcome","waits","greetings","map","hours","countdown","photos"],"parkIds":["75ea578a-adc8-4116-a54d-dccb60765ef9"],"secondsPerScreen":6,"autoConnectTransmitter":false,"pin":"1234"}'; hex=$(printf '%s' "$json" | xxd -p | tr -d '\n')
shot() { lim 40 xcrun simctl io "$udid" screenshot --type=jpeg "$out/$1.jpg" > /dev/null 2>&1 < /dev/null; note "shot $1 $?"; }
lim 120 xcrun simctl install "$udid" "$app" < /dev/null; note "installed $?"
lim 60 xcrun simctl launch "$udid" com.lightwave.wait -settings.v1 "<$hex>" < /dev/null > /dev/null; note "launched $?"; sleep 2
note "yulelog: $(lim 10 curl -s -m 8 --retry 8 --retry-delay 1 --retry-connrefused -X POST -H 'X-Pin: 1234' "http://127.0.0.1:8080/api/screen?name=yulelog" | head -c 60)"
for k in 01 02 03 04 05 06 07 08 09 10 11 12 13 14; do sleep 2.5; shot at-$k; done; save

#!/bin/bash
# CHECK BRANCH ONLY, never merged: times the yule log's start in three builds, makes its compiled shaders, checks its sums and runs the app.
set -uo pipefail
best=$(ls -d /Applications/Xcode*.app | grep -iv beta | sort -V | tail -1); sudo xcode-select -s "$best/Contents/Developer"
out=/tmp/lab; rm -rf $out; mkdir -p $out; F=TV/Fire; L=.github/firelab
lim() { local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
note() { echo "$(date -u +%T) $*" | tee -a "$out/when.txt"; }
save() { export GIT_INDEX_FILE=/tmp/lab-index; rm -f $GIT_INDEX_FILE; git --work-tree="$out" add -A -f . && t=$(git write-tree) && c=$(git -c user.name=ci -c user.email=ci@users.noreply.github.com commit-tree -m "Fire check" "$t") && lim 90 git push -q -f origin "$c:refs/heads/ci-shots"; unset GIT_INDEX_FILE; }
note "$(xcodebuild -version | tr '\n' ' ') $(sw_vers -productVersion) $(sysctl -n machdep.cpu.brand_string)"
xcrun simctl list devices available > $out/devices.txt 2>&1; udid=$(grep -E "Apple TV" $out/devices.txt | grep 4K | tail -1 | grep -oE '[0-9A-F-]{36}')
(command -v xcodegen >/dev/null || for i in 1 2 3; do brew install --quiet xcodegen > /dev/null 2>&1 && break; sleep 5; done; note "xcodegen $(command -v xcodegen)") & gen=$!
(xcrun -sdk macosx metal --version || { note "no Metal compiler, fetching it"; lim 420 xcodebuild -downloadComponent MetalToolchain; }) > $out/toolchain.txt 2>&1 < /dev/null; note "Metal compiler: $(xcrun -sdk macosx metal --version 2>&1 | head -1)"
lib() { # name, sdk, target, standard
  rm -rf /tmp/m-$1; mkdir -p /tmp/m-$1; python3 -c "import json;[open('/tmp/m-$1/%s.metal'%k,'w').write(v) for k,v in json.load(open('$F/Art/fire-shaders.json')).items()]"
  for m in /tmp/m-$1/*.metal; do xcrun -sdk $2 metal -std=$4 -target $3 -c "$m" -o "${m%.metal}.air" 2>&1 | grep -A3 error; done; xcrun -sdk $2 metallib /tmp/m-$1/*.air -o $out/fire-$1.metallib 2>&1 | tail -3; note "compiled for $1: $(stat -f %z $out/fire-$1.metallib)"; }
lib mac macosx air64-apple-macos14.0 macos-metal2.3 & a=$!; lib tv appletvos air64-apple-tvos17.0 ios-metal2.3 & b=$!; lib sim appletvsimulator air64-apple-tvos17.0-simulator ios-metal2.3 & c=$!; wait $a $b $c
cp $out/fire-mac.metallib $F/Art/; shasum -a 256 $F/Art/fire-shaders.json > $out/fire-tv.of; save
lim 200 xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -o /tmp/stage $L/stage.swift > $out/build.txt 2>&1 & 
for n in; do mkdir -p /tmp/s$n; cp $L/time.swift /tmp/s$n/main.swift; B=/tmp/b$n/TV/Fire; lim 280 xcrun swiftc -O -swift-version 5 $([ $n = 24 ] && echo -DFORTY) -target arm64-apple-macos14.0 -o /tmp/time-$n $B/Pile.swift $B/FireShow.swift $B/FireMixer.swift $B/FirePlaces.swift $B/FireRenderer.swift $B/TossReader.swift /tmp/s$n/main.swift > $out/build-$n.txt 2>&1 & done
for v in timenew main; do mkdir -p /tmp/s$v /tmp/s$v/r; cp $L/$v.swift /tmp/s$v/main.swift; cp $F/FireRenderer.swift /tmp/s$v/r/; [ $v = timenew ] && sed -i '' 's/private var shown:/var shown:/' /tmp/s$v/r/FireRenderer.swift; lim 280 xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -o /tmp/lab-$v $F/Pile.swift $F/FireShow.swift $F/FireMixer.swift $F/FirePlaces.swift /tmp/s$v/r/FireRenderer.swift $F/TossReader.swift /tmp/s$v/main.swift > $out/build-$v.txt 2>&1 & done
lim 280 xcrun -sdk appletvos swiftc -typecheck -swift-version 5 -target arm64-apple-tvos17.0 $(find TV Shared -name "*.swift") > $out/types.txt 2>&1; note "types $? $(grep -c ': error: ' $out/types.txt)"; sleep 1; while pgrep -x swift-frontend > /dev/null; do sleep 1; done; note "built $(ls /tmp/stage /tmp/time-* /tmp/lab-* | wc -l) of 6"; save
ART=$GITHUB_WORKSPACE/$F/Art
{ for n in; do echo "== shaders alone, build $n, never seen"; lim 100 /tmp/stage /tmp/b$n/TV/Fire/Art/fire-shaders.json $([ $n = 24 ] && echo one || echo many); done; echo "== shaders alone, new, already compiled, never seen"; lim 100 /tmp/stage $ART/fire-mac.metallib many
for n in; do echo "== build $n, shaders seen before"; lim 100 /tmp/time-$n /tmp/b$n/TV/Fire/Art; done; echo "== new"; lim 160 /tmp/lab-timenew $ART; } > $out/time.txt 2>&1 < /dev/null; note timed; save
(cd $out && lim 420 /tmp/lab-main $ART > lab.txt 2>&1 < /dev/null); note "lab ran $?"; save
rm $F/Art/fire-mac.metallib; cp $out/fire-tv.metallib $F/Art/fire.metallib
wait $gen; lim 300 xcrun simctl boot "$udid"; lim 400 xcrun simctl bootstatus "$udid" -b > /dev/null 2>&1; note "booted"
xcodegen generate > /dev/null; lim 700 xcodebuild -project ParkWait.xcodeproj -scheme ParkWait-tvOS -configuration Release -destination "generic/platform=tvOS Simulator" -derivedDataPath /tmp/dd ARCHS=arm64 CODE_SIGNING_ALLOWED=NO ENABLE_PREVIEWS=NO build > /tmp/dd.log 2>&1; note "app built $?"; grep -E ': error: ' /tmp/dd.log | sort -u | head -20 > $out/app-errors.txt
app=$(find /tmp/dd/Build/Products -maxdepth 2 -name "ParkWait.app" -path "*appletvsimulator*" | head -1); ls "$app" > $out/app.txt; save
json='{"screens":["welcome","waits","hours"],"seenScreens":["welcome","waits","greetings","map","hours","countdown","photos"],"parkIds":["75ea578a-adc8-4116-a54d-dccb60765ef9"],"secondsPerScreen":6,"autoConnectTransmitter":false,"pin":"1234"}'; hex=$(printf '%s' "$json" | xxd -p | tr -d '\n')
shot() { lim 40 xcrun simctl io "$udid" screenshot --type=jpeg "$out/$1.jpg" > /dev/null 2>> $out/shot.txt < /dev/null; note "shot $1 $?"; }
ask() { note "$1: $(lim 10 curl -s -m 8 -X "$2" -H 'X-Pin: 1234' "http://127.0.0.1:8080$3" | head -c 200)"; }
hear() { local p=$(pgrep -f 'ParkWait.app/ParkWait' | head -1); note "$1: alive $p, memory $(ps -o rss= -p $p | awk '{print int($1/1024)}') MB"; lim 45 sample "$p" 1 -mayDie > /tmp/s.txt 2>/dev/null < /dev/null; note "$1: fires burning $(grep -c 'yule-log' /tmp/s.txt), sound threads $(grep -ci 'Thread_.*audio.IOThread' /tmp/s.txt)"; }
cp $out/fire-sim.metallib "$app/fire.metallib"; codesign -f -s - "$app" 2>/dev/null
lim 120 xcrun simctl install "$udid" "$app" < /dev/null; note "installed $?"
logs() { lim 60 xcrun simctl spawn "$udid" log show --last 4m --predicate 'process == "ParkWait" AND (eventMessage CONTAINS "Yule log" OR messageType == fault)' --style compact 2>&1 < /dev/null | cut -c1-400 | tail -40 > $out/log-$1.txt; }
lim 60 xcrun simctl launch --stdout=$out/out.txt --stderr=$out/err.txt "$udid" com.lightwave.wait -settings.v1 "<$hex>" < /dev/null; note "launched $?"; sleep 9; ask yulelog POST "/api/screen?name=yulelog"
shot open-0; shot open-1; sleep 3; shot open-2; hear "log up"; ask menu POST "/api/screen?name=menu"; sleep 2; hear menu; ask again POST "/api/screen?name=yulelog"; shot again-0; shot again-1; ask sign POST "/api/screen?name=sign"; sleep 2; hear sign; ask yulelog POST "/api/screen?name=yulelog"; shot from-sign-0; sleep 4; shot from-sign-1; hear "log again"; logs a; save
# With the Apple TV's own compiled shaders, which the simulator can't use: it has to fall back on the words.
xcrun simctl terminate "$udid" com.lightwave.wait; cp $out/fire-tv.metallib "$app/fire.metallib"; codesign -f -s - "$app" 2>/dev/null; lim 120 xcrun simctl install "$udid" "$app" < /dev/null
lim 60 xcrun simctl launch "$udid" com.lightwave.wait -settings.v1 "<$hex>" < /dev/null; sleep 9; ask yulelog POST "/api/screen?name=yulelog"; shot fall-0; sleep 5; shot fall-1; logs b
ls ~/Library/Logs/DiagnosticReports/ > $out/crashes.txt 2>/dev/null; for f in ~/Library/Logs/DiagnosticReports/ParkWait*; do [ -f "$f" ] && cp "$f" $out/; done; note done; save

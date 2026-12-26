#!/bin/bash
# CHECK BRANCH ONLY, never merged: films the fire's opening moments, checks its sums and runs the app with its loading held up.
set -uo pipefail
# It may have waited long for a Mac: whatever is newest by now is what gets checked.
if [ -z "${NEWEST:-}" ]; then git fetch -q --depth 1 origin claude/fire-check-6 && git reset -q --hard FETCH_HEAD; NEWEST=1 exec bash .github/firelab/run.sh; fi
HEAD0=$(git rev-parse HEAD); export SECONDS0=${SECONDS0:-$(date +%s)}
# This Mac has been at it too long already for another whole check.
[ $(($(date +%s) - SECONDS0)) -gt 1700 ] && exit 0
best=$(ls -d /Applications/Xcode*.app | grep -iv beta | sort -V | tail -1); sudo xcode-select -s "$best/Contents/Developer"
out=/tmp/lab; rm -rf $out; mkdir -p $out; F=TV/Fire; L=.github/firelab; ART=$GITHUB_WORKSPACE/$F/Art
lim() { local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
note() { echo "$(date -u +%T) $*" | tee -a "$out/when.txt"; }
save() { export GIT_INDEX_FILE=/tmp/lab-index; rm -f $GIT_INDEX_FILE; git --work-tree="$out" add -A -f . && t=$(git write-tree) && c=$(git -c user.name=ci -c user.email=ci@users.noreply.github.com commit-tree -m "Fire check" "$t") && lim 90 git push -q -f origin "$c:refs/heads/ci-shots-6"; unset GIT_INDEX_FILE; }
note "$(git log -1 --format=%h\ %s) $(xcodebuild -version | tr '\n' ' ') $(sw_vers -productVersion) $(sysctl -n machdep.cpu.brand_string)"
if [ -f $L/only.sh ]; then . $L/only.sh; note "all done"; save
for i in $(seq 1 170); do sleep 8; git fetch -q --depth 1 origin claude/fire-check-6; [ "$(git rev-parse FETCH_HEAD)" = "$HEAD0" ] && continue; git reset -q --hard FETCH_HEAD; HEAD0=$(git rev-parse HEAD); [ -f $L/only.sh ] || exec bash .github/firelab/run.sh; : > $o; note "$(git log -1 --format=%h\ %s)"; . $L/try.sh; note "all done"; save; done; exit 0; fi
udid=$(xcrun simctl list devices available | grep -E "Apple TV" | grep 4K | tail -1 | grep -oE '[0-9A-F-]{36}')
(lim 300 xcrun simctl boot "$udid"; lim 400 xcrun simctl bootstatus "$udid" -b > /dev/null 2>&1; note booted) & boot=$!
(command -v xcodegen >/dev/null || for i in 1 2 3; do brew install --quiet xcodegen > /dev/null 2>&1 && break; sleep 5; done; note "xcodegen $(command -v xcodegen)") & gen=$!
(xcrun -sdk macosx metal --version || { note "no Metal compiler, fetching it"; lim 420 xcodebuild -downloadComponent MetalToolchain; }) > $out/toolchain.txt 2>&1 < /dev/null; note "Metal compiler: $(xcrun -sdk macosx metal --version 2>&1 | head -1)"
lib() { rm -rf /tmp/m-$1; mkdir -p /tmp/m-$1; python3 -c "import json;[open('/tmp/m-$1/%s.metal'%k,'w').write(v) for k,v in json.load(open('$F/Art/fire-shaders.json')).items()]"
  for m in /tmp/m-$1/*.metal; do xcrun -sdk $2 metal -std=$4 -target $3 -c "$m" -o "${m%.metal}.air" 2>&1 | grep -A3 error; done; xcrun -sdk $2 metallib /tmp/m-$1/*.air -o $out/fire-$1.metallib 2>&1 | tail -3; note "compiled for $1: $(stat -f %z $out/fire-$1.metallib)"; }
lib mac macosx air64-apple-macos14.0 macos-metal2.3 & a=$!; lib sim appletvsimulator air64-apple-tvos17.0-simulator ios-metal2.3 & c=$!; lib tv appletvos air64-apple-tvos17.0 ios-metal2.3 & d=$!; wait $a $c $d; shasum -a 256 $F/Art/fire-shaders.json > $out/fire-tv.of
(cp $F/Art/fire-shaders.json /tmp/new.json; mkdir -p /tmp/o/TV/Fire/Art; cp $L/old.json /tmp/o/TV/Fire/Art/fire-shaders.json; cd /tmp/o; lib old macosx air64-apple-macos14.0 macos-metal2.3)
xcrun swiftc -O -o /tmp/pipes $L/pipes.swift > $out/build-pipes.txt 2>&1; lim 200 /tmp/pipes $out/fire-old.metallib $out/fire-mac.metallib > $out/pipes.txt 2>&1; note "$(tr '\n' ' ' < $out/pipes.txt)"
cp $out/fire-mac.metallib $F/Art/
lim 280 xcrun -sdk appletvos swiftc -typecheck -swift-version 5 -target arm64-apple-tvos17.0 $(find TV Shared -name "*.swift") > $out/types.txt 2>&1; note "types $(grep -c ': error: ' $out/types.txt)"
mkdir -p /tmp/sfilm/r; cp $L/film.swift /tmp/sfilm/main.swift; cp $F/FireRenderer.swift /tmp/sfilm/r/; sed -i '' -e 's/private //' -e 's/coals = Float(/coals = emberShare * Float(/' -e 's/^    var coals: Float = 1/    var emberShare: Float = 1; var coals: Float = 1/' /tmp/sfilm/r/FireRenderer.swift
lim 280 xcrun swiftc -O -swift-version 5 -target arm64-apple-macos15.0 -o /tmp/lab-film $F/Pile.swift $F/FireShow.swift $F/FireMixer.swift $F/FirePlaces.swift $F/FireTrace.swift /tmp/sfilm/r/FireRenderer.swift /tmp/sfilm/main.swift > $out/build-film.txt 2>&1; note "film built $?"; save
[ "$(grep -c ': error: ' $out/types.txt)" = 0 ] || { note "types are wrong, stopping"; save; exit 0; }
[ -f $L/film ] && (lim 900 /tmp/lab-film $ART $out > $out/film.txt 2>&1 < /dev/null; note "filmed $?"; save) 
[ -f $L/film ] && cp $out/falls-*.mp4 $out/hearth-*.jpg $F/Art/; rm $F/Art/fire-mac.metallib; cp $out/fire-sim.metallib $F/Art/fire.metallib; wait $gen
# Only here: loading held up by SLOW seconds.
sed -i '' -e 's/^        let level = min(FireDetail.all.count - 1, max(0, UserDefaults/        if let n = ProcessInfo.processInfo.environment["SLOW"].flatMap(UInt32.init) { sleep(n) }; if ProcessInfo.processInfo.environment["NOGPU"] != nil { throw FireRenderer.Unfit.graphics("lab") }\
&/' $F/FireScreen.swift; note "held up: $(grep -c 'environment\["' $F/FireScreen.swift)"
python3 .github/firelab/hear.py $F/FireSound.swift; note "sound told: $(grep -c "Yule log sound" $F/FireSound.swift)"
xcodegen generate > $out/gen.txt 2>&1; wait $boot; lim 900 xcodebuild build-for-testing -project ParkWait.xcodeproj -scheme YuleTests -configuration Release -destination "id=$udid" -derivedDataPath /tmp/dd ARCHS=arm64 CODE_SIGNING_ALLOWED=NO ENABLE_PREVIEWS=NO > /tmp/dd.log 2>&1; note "app and presses built $?"; grep -E 'error: ' /tmp/dd.log | sort -u | head -20 > $out/app-errors.txt; tail -5 /tmp/dd.log >> $out/app-errors.txt
app=$(find /tmp/dd/Build/Products -maxdepth 2 -name "ParkWait.app" -path "*appletvsimulator*" | head -1); ls "$app" > $out/app.txt; save; wait $boot
json='{"screens":["welcome","waits","hours"],"seenScreens":["welcome","waits","greetings","map","hours","countdown","photos"],"parkIds":["75ea578a-adc8-4116-a54d-dccb60765ef9"],"secondsPerScreen":6,"autoConnectTransmitter":false,"pin":"1234"}'; hex=$(printf '%s' "$json" | xxd -p | tr -d '\n')
shot() { lim 40 xcrun simctl io "$udid" screenshot --type=jpeg "$out/$1.jpg" > /dev/null 2>> $out/shot.txt < /dev/null; note "shot $1 $?"; }
ask() { note "$1: $(lim 10 curl -s -m 8 --retry 8 --retry-delay 1 --retry-connrefused -X POST -H 'X-Pin: 1234' "http://127.0.0.1:8080/api/screen?name=$1" | head -c 60)"; }
hear() { local p=$(pgrep -f 'ParkWait.app/ParkWait' | head -1); note "$1: alive $p, memory $(ps -o rss= -p $p | awk '{print int($1/1024)}') MB"; lim 45 sample "$p" 3 -mayDie > /tmp/s.txt 2>/dev/null < /dev/null; note "$1: fires burning $(grep -c 'yule-log$' /tmp/s.txt), engines $(grep -c "FireMixer\|FireSound" /tmp/s.txt), sound threads $(grep -ci 'Thread_.*audio.IOThread' /tmp/s.txt)"; }
run() { lim 20 xcrun simctl terminate "$udid" com.lightwave.wait > /dev/null 2>&1; sleep 4; lim 60 env "$@" xcrun simctl launch "$udid" com.lightwave.wait -settings.v1 "<$hex>" < /dev/null > /dev/null; note "launched with $1 $2: $?"; }
lim 120 xcrun simctl install "$udid" "$app" < /dev/null; note "installed $?"; save
rec() { xcrun simctl io "$udid" recordVideo --codec h264 --force /tmp/$1.mov > /dev/null 2>&1 & echo $! > /tmp/rec; sleep 1.5; }
cut_() { kill -INT $(cat /tmp/rec); sleep 3; kill -TERM $(cat /tmp/rec) 2>/dev/null; lim 120 avconvert -s /tmp/$1.mov -o $out/$1.mp4 -p Preset960x540 --replace > $out/convert.txt 2>&1 < /dev/null; note "recorded $1 $(stat -f %z /tmp/$1.mov) $(stat -f %z $out/$1.mp4)"; }
printf '<%s>' "$hex" > /tmp/settings.txt; rm -f /tmp/yule-sound.txt
lim 560 xcodebuild test-without-building -project ParkWait.xcodeproj -scheme YuleTests -configuration Release -destination "id=$udid" -derivedDataPath /tmp/dd CODE_SIGNING_ALLOWED=NO > /tmp/test.log 2>&1 < /dev/null; note "presses $?"; tail -40 /tmp/test.log > $out/test.txt; cp /tmp/yule-sound.txt $out/moves.txt; save; note "all done"; save; exit 0
run SIMCTL_CHILD_NOGPU=1 A=1; sleep 5; ask yulelog; sleep 14; shot dead; save
run SIMCTL_CHILD_SLOW=26 A=1; sleep 1; ask yulelog; sleep 16; shot lag-0; sleep 3; shot lag-1; sleep 22; shot lag-2; save
run A=1 B=1; sleep 9; ask yulelog; sleep 30; note "fresh, 30 s"; ask menu; sleep 6; note "in the menu 6 s"; ask yulelog; sleep 8; note "again, 8 s"; xcrun simctl launch "$udid" com.apple.TVSettings > /dev/null 2>&1; sleep 8; note "elsewhere 8 s"; xcrun simctl launch "$udid" com.lightwave.wait > /dev/null; sleep 15; note "back 15 s"; shot back; ask menu; sleep 5; note "menu 5 s"
lim 60 xcrun simctl spawn "$udid" log show --last 6m --predicate 'process == "ParkWait" AND (eventMessage CONTAINS "Yule log" OR messageType == fault)' --style compact 2>&1 < /dev/null | cut -c1-400 | tail -160 > $out/log-a.txt
cp /tmp/yule-sound.txt $out/sound.txt; ls ~/Library/Logs/DiagnosticReports/ | grep -i parkwait > $out/crashes.txt 2>/dev/null; for f in ~/Library/Logs/DiagnosticReports/ParkWait*; do [ -f "$f" ] && cp "$f" $out/; done; save
note done; save
[ -f $L/tt ] && . .github/firelab/tt.sh
note "all done"; save
for i in $(seq 1 24); do sleep 15; git fetch -q --depth 1 origin claude/fire-check-6; [ "$(git rev-parse FETCH_HEAD)" = "$HEAD0" ] || { git reset -q --hard FETCH_HEAD; exec bash .github/firelab/run.sh; }; [ $SECONDS0 -lt $(($(date +%s) - 1500)) ] && break; done

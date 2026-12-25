#!/bin/bash
# CHECK BRANCH ONLY, never merged: runs the real Apple TV app in the simulator and saves what its screen shows.
set -uo pipefail
[ -f .github/firelab/send ] && exec bash .github/firelab/send.sh
best=$(ls -d /Applications/Xcode*.app | grep -iv beta | sort -V | tail -1); sudo xcode-select -s "$best/Contents/Developer"
out=/tmp/lab; rm -rf $out; mkdir -p $out
lim() { local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
note() { echo "$(date -u +%T) $*" | tee -a "$out/when.txt"; }
save() { export GIT_INDEX_FILE=/tmp/lab-index; rm -f $GIT_INDEX_FILE; git --work-tree="$out" add -A -f . && t=$(git write-tree) && c=$(git -c user.name=ci -c user.email=ci@users.noreply.github.com commit-tree -m "Fire check" "$t") && lim 90 git push -q -f origin "$c:refs/heads/ci-shots"; unset GIT_INDEX_FILE; }
note "$(xcodebuild -version | tr '\n' ' ') $(sw_vers -productVersion) $(sysctl -n machdep.cpu.brand_string)"
xcrun simctl list devices available > $out/devices.txt 2>&1; xcrun simctl list runtimes >> $out/devices.txt 2>&1
udid=$(grep -E "Apple TV" $out/devices.txt | grep 4K | tail -1 | grep -oE '[0-9A-F-]{36}'); note "$(grep "$udid" $out/devices.txt)"
[ -f .github/firelab/quick ] || (lim 400 xcrun simctl boot "$udid"; lim 400 xcrun simctl bootstatus "$udid" -b; echo "$(date -u +%T) booted $?" >> $out/when.txt) > $out/boot.txt 2>&1 < /dev/null &
bootjob=$!
types() { # name, sdk, target, folders
  local n=$1 k=$2 t=$3; shift 3; lim 280 xcrun -sdk $k swiftc -typecheck -swift-version 5 -target $t $(find "$@" -name "*.swift") > $out/types-$n.txt 2>&1; note "types $n $? $(grep -c ': error: ' $out/types-$n.txt)"; }
T=.github/firelab/trees
types 26-tv appletvos arm64-apple-tvos17.0 $T/26 & types 27-tv appletvos arm64-apple-tvos17.0 $T/27 & types 28-tv appletvos arm64-apple-tvos17.0 TV Shared &
types 28-ios iphoneos arm64-apple-ios17.0 Apple Shared iOS & types 28-mac macosx arm64-apple-macos14.0 Apple Shared Mac & typejobs=$(jobs -p | tail -5)
F=TV/Fire; L=.github/firelab
for v in time main; do lim 300 xcrun swiftc -O -swift-version 5 $([ $v = time ] && echo "-DWARM") -target arm64-apple-macos14.0 -o /tmp/lab-$v $F/Pile.swift $F/FireShow.swift $F/FireMixer.swift $F/FirePlaces.swift $F/FireRenderer.swift $F/TossReader.swift TV/Services/YuleStamp.swift $([ $v = time ] && cp $L/time.swift /tmp/main.swift && echo /tmp/main.swift || echo $L/main.swift Apple/Services/Silhouette.swift Shared/Model/YuleSeason.swift) > $out/build-$v.txt 2>&1; note "lab $v built $?"; done
mkdir -p /tmp/cold /tmp/old; cp $L/time.swift /tmp/cold/main.swift; cp $L/time.swift /tmp/old/main.swift; cp $F/Art/*.jpg $L/old/Art/
[ -f .github/firelab/quick ] || lim 300 xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -o /tmp/lab-cold $F/Pile.swift $F/FireShow.swift $F/FireMixer.swift $F/FirePlaces.swift $F/FireRenderer.swift $F/TossReader.swift TV/Services/YuleStamp.swift /tmp/cold/main.swift >> $out/build-time.txt 2>&1
[ -f .github/firelab/quick ] || lim 300 xcrun swiftc -O -swift-version 5 -DOLD -target arm64-apple-macos14.0 -o /tmp/lab-old $L/old/*.swift /tmp/old/main.swift > $out/build-old.txt 2>&1; note "old built $?"
wait $bootjob
for v in time time; do echo "== $v"; (lim 120 /tmp/lab-$v "$([ $v = old ] && echo $GITHUB_WORKSPACE/$L/old/Art || echo $GITHUB_WORKSPACE/$F/Art)"); done > $out/time.txt 2>&1 < /dev/null; note "timed"
(cd $out && lim 420 /tmp/lab-main "$GITHUB_WORKSPACE/$F/Art" > lab.txt 2>&1 < /dev/null); note "lab ran $?"; save
wait $typejobs; [ -f .github/firelab/quick ] && { note done; save; exit 0; }
command -v xcodegen >/dev/null || brew install --quiet xcodegen > /dev/null 2>&1
xcodegen generate > /dev/null
app_for() { # folder, derived data
  (cd "$1" && lim 700 xcodebuild -project ParkWait.xcodeproj -scheme ParkWait-tvOS -configuration Release -destination "generic/platform=tvOS Simulator" \
    -derivedDataPath "$2" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO ENABLE_PREVIEWS=NO build > "$2.log" 2>&1); note "built $1 $?"
  grep -E ': error: ' "$2.log" | sort -u | head -20 >> $out/build.txt
}
app_for . /tmp/dd; save
app=$(find /tmp/dd/Build/Products -maxdepth 2 -name "ParkWait.app" -path "*appletvsimulator*" | head -1); note "app $app"; ls "$app" > $out/app.txt
json='{"screens":["welcome","waits","hours"],"seenScreens":["welcome","waits","greetings","map","hours","countdown","photos"],"parkIds":["75ea578a-adc8-4116-a54d-dccb60765ef9"],"secondsPerScreen":6,"autoConnectTransmitter":false,"pin":"1234"}'
hex=$(printf '%s' "$json" | xxd -p | tr -d '\n')
shot() { lim 40 xcrun simctl io "$udid" screenshot --type=jpeg "$out/$1.jpg" > /dev/null 2>> $out/shot.txt < /dev/null; note "shot $1 $? cpu $(ps -Ao %cpu,command | grep 'ParkWait.app/ParkWait' | grep -v grep | awk '{print $1}')"; }
lim 120 xcrun simctl install "$udid" "$app" < /dev/null; note "installed $?"
go() { lim 30 xcrun simctl terminate "$udid" com.lightwave.wait 2>/dev/null; lim 60 xcrun simctl launch --stdout=$out/$1-out.txt --stderr=$out/$1-err.txt "$udid" com.lightwave.wait -settings.v1 "<$hex>" < /dev/null; note "launched $1 $?"; }
ask() { note "$1: $(lim 10 curl -s -m 8 -X "$2" -H 'X-Pin: 1234' "http://127.0.0.1:8080$3" | head -c 300)"; }
# Which of the fire's threads are alive, and whether the app is putting out sound.
hear() { local p=$(pgrep -f 'ParkWait.app/ParkWait' | head -1); lim 45 sample "$p" 1 -mayDie > /tmp/s.txt 2>/dev/null < /dev/null; note "$1: fires burning $(grep -c 'Thread_.*yule-log$\|Thread_.*: yule-log' /tmp/s.txt), sound threads $(grep -ci 'Thread_.*audio.IOThread\|Thread_.*AURemoteIO\|Thread_.*AUHAL\|Thread_.*com.apple.audio.*IO' /tmp/s.txt)"; grep -A14 'Thread_.*audio.IOThread' /tmp/s.txt | cut -c1-170 > $out/threads-$2.txt; note "$1: sound being made $(grep -c 'FireSound\|FireMixer' /tmp/s.txt)"; }
mkdir -p /tmp/send; cp $L/send.swift /tmp/send/main.swift; lim 200 xcrun swiftc -swift-version 5 -target arm64-apple-macos14.0 -o /tmp/lab-send Apple/Services/HTTPFetch.swift Apple/Services/StampSender.swift Apple/Services/Silhouette.swift Shared/Model/YuleSeason.swift /tmp/send/main.swift > $out/build-send.txt 2>&1; note "send built $?"
go menu; sleep 6; stamp() { note "$1: $(lim 10 curl -s -m 8 -H 'X-Park-Pulse: stamp' "http://127.0.0.1:8080/api/stamp" | head -c 200)"; }; stamp "no stamp"; note "without the header: $(lim 10 curl -s -m 8 "http://127.0.0.1:8080/api/stamp" | head -c 200)"
pic=$out/$(cd $out; ls shape-photo-*-from.jpg shape-clear.png 2>/dev/null | head -1); (lim 60 /tmp/lab-send "$pic") > $out/send.txt 2>&1 < /dev/null; note "sent $?"; stamp "after sending"; ask yulelog POST "/api/screen?name=yulelog"; sleep 7; shot stamp-on-log; go again; sleep 5; stamp "after a restart"
(lim 60 /tmp/lab-send "$pic" remove) > $out/unsend.txt 2>&1 < /dev/null; stamp "after taking it off"
lim 60 curl -s -m 20 -X POST -H 'X-Park-Pulse: stamp' --data-binary @"$out/shape-clear.png" "http://127.0.0.1:8080/api/stamp" > $out/curl.txt 2>&1; stamp "sent straight"; save
go menu; sleep 5; hear warm w; sleep 2; shot menu-0; hear "menu before" 0; ask state GET /api/state; ask yulelog POST "/api/screen?name=yulelog"
for k in 1 2 3 4; do sleep 1; shot menu-$k; done; sleep 6; shot menu-5; hear "yule log open" 1
ask menu POST "/api/screen?name=menu"; sleep 2; hear "back in the menu" 2; ask again POST "/api/screen?name=yulelog"; sleep 5; hear "yule log again" 3
ask sign POST "/api/screen?name=sign"; sleep 1; shot to-sign; hear "straight to the sign" 4; save
go sign; for k in 1 2 3 4 5 6 7 8 9; do sleep 3; shot sign-$k; hear "sign $k" s$k; [ $k = 5 ] && ask waits POST "/api/screen?name=waits"; done
lim 60 xcrun simctl spawn "$udid" log show --last 6m --predicate 'process == "ParkWait" AND (messageType == error OR messageType == fault OR subsystem CONTAINS "etal")' --style compact 2>&1 < /dev/null | tail -300 > $out/log.txt
ls ~/Library/Logs/DiagnosticReports/ 2>/dev/null > $out/crashes.txt; for f in ~/Library/Logs/DiagnosticReports/ParkWait*; do [ -f "$f" ] && cp "$f" $out/; done
save
note done; save

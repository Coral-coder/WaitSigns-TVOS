#!/bin/bash
# CHECK BRANCH ONLY, never merged: runs the real Apple TV app in the simulator and saves what its screen shows.
set -uo pipefail
best=$(ls -d /Applications/Xcode*.app | grep -iv beta | sort -V | tail -1); sudo xcode-select -s "$best/Contents/Developer"
out=/tmp/lab; rm -rf $out; mkdir -p $out
lim() { local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
note() { echo "$(date -u +%T) $*" | tee -a "$out/when.txt"; }
save() { export GIT_INDEX_FILE=/tmp/lab-index; rm -f $GIT_INDEX_FILE; git --work-tree="$out" add -A -f . && t=$(git write-tree) && c=$(git -c user.name=ci -c user.email=ci@users.noreply.github.com commit-tree -m "Fire check" "$t") && lim 90 git push -q -f origin "$c:refs/heads/ci-shots"; unset GIT_INDEX_FILE; }
note "$(xcodebuild -version | tr '\n' ' ') $(sw_vers -productVersion) $(sysctl -n machdep.cpu.brand_string)"
xcrun simctl list devices available > $out/devices.txt 2>&1; xcrun simctl list runtimes >> $out/devices.txt 2>&1
udid=$(grep -E "Apple TV" $out/devices.txt | grep 4K | tail -1 | grep -oE '[0-9A-F-]{36}'); note "$(grep "$udid" $out/devices.txt)"
(lim 400 xcrun simctl boot "$udid"; lim 400 xcrun simctl bootstatus "$udid" -b; echo "$(date -u +%T) booted $?" >> $out/when.txt) > $out/boot.txt 2>&1 < /dev/null &
bootjob=$!
(lim 60 xcrun swiftc -O .github/firelab/probe.swift -o /tmp/probe && lim 60 /tmp/probe) > $out/probe.txt 2>&1 < /dev/null &
command -v xcodegen >/dev/null || brew install --quiet xcodegen > /dev/null 2>&1
xcodegen generate > /dev/null
app_for() { # folder, derived data
  (cd "$1" && lim 700 xcodebuild -project ParkWait.xcodeproj -scheme ParkWait-tvOS -configuration Release -destination "generic/platform=tvOS Simulator" \
    -derivedDataPath "$2" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO ENABLE_PREVIEWS=NO build > "$2.log" 2>&1); note "built $1 $?"
  grep -E ': error: ' "$2.log" | sort -u | head -20 >> $out/build.txt
}
app_for . /tmp/dd; save
wait $bootjob
app=$(find /tmp/dd/Build/Products -maxdepth 2 -name "ParkWait.app" -path "*appletvsimulator*" | head -1); note "app $app"; ls "$app" > $out/app.txt
json='{"screens":["welcome","waits","hours"],"seenScreens":["welcome","waits","greetings","map","hours","countdown","photos"],"parkIds":["75ea578a-adc8-4116-a54d-dccb60765ef9"],"secondsPerScreen":6,"autoConnectTransmitter":false,"pin":"1234"}'
hex=$(printf '%s' "$json" | xxd -p | tr -d '\n')
shot() { lim 40 xcrun simctl io "$udid" screenshot --type=jpeg "$out/$1.jpg" > /dev/null 2>> $out/shot.txt < /dev/null; note "shot $1 $? cpu $(ps -Ao %cpu,command | grep 'ParkWait.app/ParkWait' | grep -v grep | awk '{print $1}')"; }
lim 120 xcrun simctl install "$udid" "$app" < /dev/null; note "installed $?"
go() { lim 30 xcrun simctl terminate "$udid" com.lightwave.wait 2>/dev/null; lim 60 xcrun simctl launch --stdout=$out/$1-out.txt --stderr=$out/$1-err.txt "$udid" com.lightwave.wait -settings.v1 "<$hex>" < /dev/null; note "launched $1 $?"; }
ask() { note "$1: $(lim 10 curl -s -m 8 -X "$2" -H 'X-Pin: 1234' "http://127.0.0.1:8080$3" | head -c 300)"; }
go menu; sleep 8; shot menu-0; save
ask state GET /api/state; ask yulelog POST "/api/screen?name=yulelog"
for k in 1 2 3 4 5 6; do sleep 3; shot menu-$k; done; save
go sign; for k in 1 2 3 4 5 6 7 8; do sleep 5; shot sign-$k; done
lim 60 xcrun simctl spawn "$udid" log show --last 6m --predicate 'process == "ParkWait" AND (messageType == error OR messageType == fault OR subsystem CONTAINS "etal")' --style compact 2>&1 < /dev/null | tail -300 > $out/log.txt
ls ~/Library/Logs/DiagnosticReports/ 2>/dev/null > $out/crashes.txt; for f in ~/Library/Logs/DiagnosticReports/ParkWait*; do [ -f "$f" ] && cp "$f" $out/; done
save
# What the Apple TV's own graphics are told to do for the sums in doubt.
(lim 400 xcodebuild -downloadComponent MetalToolchain; for s in appletvos macosx; do for n in 2.3; do echo "== $s"; lim 60 xcrun --sdk $s metal -std=$([ $s = macosx ] && echo macos-metal$n || echo ios-metal$n) -S -o - .github/firelab/probe.metal | grep -E "call|fmul|define" ; done; done) > $out/ir.txt 2>&1 < /dev/null; note "toolchain $?"
save; note done; save

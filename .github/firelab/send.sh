#!/bin/bash
# CHECK BRANCH ONLY: the iPhone app in one simulator sends a silhouette to the Apple TV app in another.
set -uo pipefail
best=$(ls -d /Applications/Xcode*.app | grep -iv beta | sort -V | tail -1); sudo xcode-select -s "$best/Contents/Developer"
out=/tmp/lab; rm -rf $out; mkdir -p $out
lim() { local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
note() { echo "$(date -u +%T) $*" | tee -a "$out/when.txt"; }
save() { export GIT_INDEX_FILE=/tmp/lab-index; rm -f $GIT_INDEX_FILE; git --work-tree="$out" add -A -f . && t=$(git write-tree) && c=$(git -c user.name=ci -c user.email=ci@users.noreply.github.com commit-tree -m "Stamp check" "$t") && lim 90 git push -q -f origin "$c:refs/heads/ci-shots"; unset GIT_INDEX_FILE; }
L=.github/firelab; note start
xcrun simctl list devices available > $out/devices.txt 2>&1
tv=$(grep "Apple TV" $out/devices.txt | grep 4K | tail -1 | grep -oE '[0-9A-F-]{36}'); phone=$(grep -E "iPhone [0-9]+" $out/devices.txt | grep -v "Pro\|Plus\|Max\|e (" | tail -1 | grep -oE '[0-9A-F-]{36}'); note "$(grep "$phone" $out/devices.txt)"
(lim 400 xcrun simctl boot "$tv"; lim 400 xcrun simctl boot "$phone"; lim 400 xcrun simctl bootstatus "$tv" -b; lim 400 xcrun simctl bootstatus "$phone" -b) > $out/boot.txt 2>&1 < /dev/null & boot=$!
for k in 1 2 3; do command -v xcodegen > /dev/null && break; HOMEBREW_NO_AUTO_UPDATE=$((k<3)) lim 170 brew install --quiet xcodegen >> $out/brew.txt 2>&1; note "xcodegen try $k $?"; done; command -v xcodegen > /dev/null || { save; exit 0; }; xcodegen generate > $out/gen.txt 2>&1; note "project $?"
(lim 200 xcrun swiftc -swift-version 5 -target arm64-apple-macos14.0 -o /tmp/lab-send Apple/Services/HTTPFetch.swift Apple/Services/StampSender.swift Apple/Services/Silhouette.swift Shared/Model/YuleSeason.swift $(mkdir -p /tmp/send; cp $L/send.swift /tmp/send/main.swift; echo /tmp/send/main.swift) > $out/build-send.txt 2>&1; note "send built $?") & s=$!
lim 700 xcodebuild -project ParkWait.xcodeproj -scheme ParkWait-tvOS -configuration Release -destination "generic/platform=tvOS Simulator" -derivedDataPath /tmp/dd ARCHS=arm64 CODE_SIGNING_ALLOWED=NO ENABLE_PREVIEWS=NO build > /tmp/tv.log 2>&1; note "tv built $?"; grep -E ': error: ' /tmp/tv.log | sort -u | head > $out/build.txt
lim 900 xcodebuild -project ParkWait.xcodeproj -scheme Stamp -configuration Debug -destination "id=$phone" -derivedDataPath /tmp/di ARCHS=arm64 CODE_SIGNING_ALLOWED=NO ENABLE_PREVIEWS=NO build-for-testing > /tmp/ios.log 2>&1; note "phone built $?"; grep -E 'error: ' /tmp/ios.log | sort -u | head -20 >> $out/build.txt
wait $boot $s; note "booted"
app=$(find /tmp/dd/Build/Products -maxdepth 2 -name "ParkWait.app" -path "*appletvsimulator*" | head -1); lim 120 xcrun simctl install "$tv" "$app" < /dev/null; note "tv installed $?"
lim 60 xcrun simctl launch "$tv" com.lightwave.wait -settings.v1 "<$(printf '%s' '{"screens":["welcome","waits"],"seenScreens":["welcome","waits","greetings","map","hours","countdown","photos"],"parkIds":["75ea578a-adc8-4116-a54d-dccb60765ef9"],"pin":"1234","autoConnectTransmitter":false,"secondsPerScreen":10}' | xxd -p | tr -d '\n')>" < /dev/null; sleep 6
stamp() { note "$1: $(lim 10 curl -s -m 8 -H 'X-Park-Pulse: stamp' "http://127.0.0.1:8080/api/stamp" | head -c 200)"; }; shot() { lim 40 xcrun simctl io "$1" screenshot --type=jpeg "$out/$2.jpg" > /dev/null 2>&1 < /dev/null; }
stamp "to begin with"; cp $L/shape.png $out/; save
# The phone's own code, from this Mac.
(lim 60 /tmp/lab-send $L/shape.png) > $out/send.txt 2>&1 < /dev/null; note "sent $?"; stamp "after the phone's code sent one"; (lim 60 /tmp/lab-send $L/shape.png remove) > $out/unsend.txt 2>&1 < /dev/null; stamp "after it was taken off"
# The phone app itself, by its buttons.
lim 60 xcrun simctl addmedia "$phone" $L/shape.png < /dev/null; note "picture on the phone $?"; lim 30 xcrun simctl privacy "$phone" grant location-always com.lightwave.wait < /dev/null
(for i in $(seq 10 75); do shot "$phone" phone-$i; sleep 2; done) & pics=$!
TEST_RUNNER_BUILD=$(grep -m1 CURRENT_PROJECT_VERSION project.yml | tr -dc 0-9) TEST_RUNNER_DAY="$(date '+%B %-d')" TEST_RUNNER_OFF=0 lim 420 xcodebuild -project ParkWait.xcodeproj -scheme Stamp -configuration Debug -destination "id=$phone" -derivedDataPath /tmp/di CODE_SIGNING_ALLOWED=NO test-without-building > /tmp/ui.log 2>&1 < /dev/null; note "buttons $?"; kill $pics 2>/dev/null; grep -E "PICKER|TEXTS|error|XCTAssert|passed|failed" /tmp/ui.log | cut -c1-1500 > $out/ui.txt
stamp "after the phone app sent one"; lim 10 curl -s -m 8 -X POST -H 'X-Pin: 1234' "http://127.0.0.1:8080/api/screen?name=yulelog" > /dev/null; sleep 9; shot "$tv" tv-log; sleep 20; shot "$tv" tv-log-2
note done; save

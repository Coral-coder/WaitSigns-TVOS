#!/bin/bash
# CHECK BRANCH ONLY, never merged: builds the TV app for the Apple TV simulator and takes pictures of
# the Christmas look with live park data, plus one with the TV's zone still on December 24.
set -uo pipefail
out="$PWD/${MAPCHECK_OUT:-shots}"; mkdir -p "$out" Apple/Maps
cp .github/park-maps/last-good.json Apple/Maps/ParkMaps.json 2>/dev/null || true
date > "$out/when.txt"
command -v xcodegen >/dev/null || brew install --quiet xcodegen
xcodegen generate > /dev/null
ok=1
build() { # scheme, destination, configuration
  xcodebuild -project ParkWait.xcodeproj -scheme "$1" -configuration "$3" -destination "$2" -derivedDataPath "ddtv" \
    CODE_SIGNING_ALLOWED=NO ENABLE_PREVIEWS=NO build > "$1.log" 2>&1 && echo "$1 $3 built" >> "$out/build.txt" || { ok=0; echo "$1 $3 FAILED" >> "$out/build.txt"; }
  grep -E ': (error|warning): ' "$1.log" | sort -u | head -60 >> "$out/build.txt"
}
build ParkWait-tvOS "generic/platform=tvOS Simulator" Release
app=$(find ddtv/Build/Products -maxdepth 2 -name "ParkWait.app" -path "*appletvsimulator*" | head -1)
if [ -n "$app" ]; then
  udid=$(xcrun simctl list devices available | grep -E "Apple TV" | grep -v 4K | head -1 | grep -oE '[0-9A-F-]{36}')
  [ -z "$udid" ] && udid=$(xcrun simctl list devices available | grep -E "Apple TV" | head -1 | grep -oE '[0-9A-F-]{36}')
  xcrun simctl list devices available | grep "$udid" >> "$out/when.txt"
  xcrun simctl boot "$udid" || true; xcrun simctl bootstatus "$udid" -b > /dev/null
  xcrun simctl install "$udid" "$app"
  json='{"screens":["welcome","waits","hours"],"seenScreens":["welcome","waits","greetings","map","hours","countdown","photos"],"parkIds":["75ea578a-adc8-4116-a54d-dccb60765ef9"],"secondsPerScreen":6,"autoConnectTransmitter":false,"pin":"1234"}'
  hex=$(printf '%s' "$json" | xxd -p | tr -d '\n')
  run() { # name, zone, shots
    xcrun simctl terminate "$udid" com.lightwave.wait 2>/dev/null || true
    SIMCTL_CHILD_TZ="$2" xcrun simctl launch "$udid" com.lightwave.wait -settings.v1 "<$hex>" >> "$out/when.txt" 2>&1
    sleep 8
    for k in $(seq -w 1 "$3"); do xcrun simctl io "$udid" screenshot --type=jpeg "$out/tv-$1-$k.jpg" >/dev/null 2>&1; sleep 3; done
  }
  run christmas Etc/UTC 14
  run eve America/New_York 3
  # Crossing midnight live, when a whole-hour zone reaches it soon.
  left=$(( 60 - 10#$(date -u +%M) )); h=$(( 10#$(date -u +%H) + 1 ))
  if [ "$left" -le 9 ] && [ "$h" -le 12 ]; then
    xcrun simctl terminate "$udid" com.lightwave.wait || true
    SIMCTL_CHILD_TZ="Etc/GMT+$h" xcrun simctl launch "$udid" com.lightwave.wait -settings.v1 "<$hex>" >> "$out/when.txt" 2>&1
    sleep $(( left * 60 - 10#$(date -u +%S) - 9 > 5 ? left * 60 - 10#$(date -u +%S) - 9 : 5 ))
    for k in 1 2 3 4 5 6; do date -u >> "$out/when.txt"; xcrun simctl io "$udid" screenshot --type=jpeg "$out/tv-midnight-$k.jpg" >/dev/null 2>&1; sleep 3; done
  fi
  xcrun simctl spawn "$udid" launchctl list 2>/dev/null | grep -i lightwave >> "$out/when.txt" || true
  ps aux | grep "ParkWait.app/ParkWait" | grep -v grep >> "$out/when.txt" || true
  xcrun simctl shutdown "$udid" || true
fi
ls ~/Library/Logs/DiagnosticReports/ 2>/dev/null | grep -i parkwait > "$out/tvcrashes.txt" || true
# If the shared code doesn't compile, put main's back so the iPhone part of this check still finishes.
if [ "$ok" = 0 ]; then
  git fetch -q --depth 1 origin main && git checkout -q FETCH_HEAD -- Shared && xcodegen generate > /dev/null
fi
exit 0

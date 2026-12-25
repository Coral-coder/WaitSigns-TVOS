#!/bin/bash
# CHECK BRANCH ONLY, never merged: builds the TV app for the Apple TV simulator and takes pictures of
# the Christmas look with live park data.
set -uo pipefail
out="$PWD/${MAPCHECK_OUT:-shots}"; mkdir -p "$out" Apple/Maps
# The simulator's own services keep whatever output they were started with, and the caller waits on this
# script's output: everything goes to a file instead.
exec > "$out/hook.txt" 2>&1 < /dev/null
cp .github/park-maps/last-good.json Apple/Maps/ParkMaps.json || true
lim() { local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
note() { echo "$(date -u +%T) $*" >> "$out/when.txt"; }
note start
command -v xcodegen >/dev/null || brew install --quiet xcodegen
xcodegen generate > /dev/null
if lim 900 xcodebuild -project ParkWait.xcodeproj -scheme ParkWait-tvOS -configuration Release -destination "generic/platform=tvOS Simulator" \
    -derivedDataPath ddtv CODE_SIGNING_ALLOWED=NO ENABLE_PREVIEWS=NO build > tv.log 2>&1; then note "tvOS Release built"; else note "tvOS Release FAILED"; fi
grep -E ': (error|warning): ' tv.log | sort -u | head -60 > "$out/build.txt"
app=$(find ddtv/Build/Products -maxdepth 2 -name "ParkWait.app" -path "*appletvsimulator*" | head -1)
if [ -n "$app" ]; then
  udid=$(xcrun simctl list devices available | grep -E "Apple TV" | grep -v 4K | head -1 | grep -oE '[0-9A-F-]{36}')
  [ -z "$udid" ] && udid=$(xcrun simctl list devices available | grep -E "Apple TV" | head -1 | grep -oE '[0-9A-F-]{36}')
  note "$(xcrun simctl list devices available | grep "$udid")"
  lim 300 xcrun simctl boot "$udid"; lim 300 xcrun simctl bootstatus "$udid" -b > /dev/null; note booted
  lim 120 xcrun simctl install "$udid" "$app"; note installed
  json='{"screens":["welcome","waits","hours"],"seenScreens":["welcome","waits","greetings","map","hours","countdown","photos"],"parkIds":["75ea578a-adc8-4116-a54d-dccb60765ef9"],"secondsPerScreen":6,"autoConnectTransmitter":false,"pin":"1234"}'
  hex=$(printf '%s' "$json" | xxd -p | tr -d '\n')
  run() { # name, zone, shots
    lim 30 xcrun simctl terminate "$udid" com.lightwave.wait
    SIMCTL_CHILD_TZ="$2" lim 60 xcrun simctl launch "$udid" com.lightwave.wait -settings.v1 "<$hex>"; note "launched $1 $2"
    sleep 8
    for k in $(seq -w 1 "$3"); do
      lim 40 xcrun simctl io "$udid" screenshot --type=jpeg "$out/tv-$1-$k.jpg"
      note "shot $1 $k cpu $(ps -Ao %cpu,command | grep 'ParkWait.app/ParkWait' | grep -v grep | awk '{print $1}')"
      sleep 2
    done
  }
  run now America/New_York 14
  run day Pacific/Kiritimati 5
  ps -Ao command | grep -q "[P]arkWait.app/ParkWait" && note "still running at the end" || note "NOT running at the end"
  lim 60 xcrun simctl shutdown "$udid"
fi
ls ~/Library/Logs/DiagnosticReports/ 2>/dev/null | grep -i parkwait > "$out/tvcrashes.txt" || true
note "$(sysctl -n hw.ncpu) cores"
# Pictures first, ahead of the iPhone half of this check.
export GIT_INDEX_FILE=/tmp/shots-index
git --work-tree="$out" add -A -f . && t=$(git write-tree) && c=$(git -c user.name=ci -c user.email=ci@users.noreply.github.com commit-tree -m "Apple TV screens" "$t") && lim 60 git push -f origin "$c:refs/heads/ci-shots"
exit 0

STOP=
# builds the app and gets it on the simulator; then helpers
best=$(ls -d /Applications/Xcode*.app | grep -iv beta | sort -V | tail -1)
udid=$(xcrun simctl list devices available | grep -E "Apple TV" | grep 4K | tail -1 | grep -oE '[0-9A-F-]{36}')
(lim 300 xcrun simctl boot "$udid"; lim 400 xcrun simctl bootstatus "$udid" -b > /dev/null 2>&1; note booted) & boot=$!
(command -v xcodegen >/dev/null || for i in 1 2 3; do brew install --quiet xcodegen > /dev/null 2>&1 && break; sleep 5; done; note "xcodegen $(command -v xcodegen)") & gen=$!
xcrun swiftc -O -o /tmp/pdiff $L/diff.swift > $out/build-diff.txt 2>&1 & dif=$!
lib() { rm -rf /tmp/m-$1; mkdir -p /tmp/m-$1; python3 -c "import json;[open('/tmp/m-$1/%s.metal'%k,'w').write(v) for k,v in json.load(open('$F/Art/fire-shaders.json')).items()]"
  for m in /tmp/m-$1/*.metal; do xcrun -sdk $2 metal -std=$4 -target $3 -c "$m" -o "${m%.metal}.air" 2>&1 | grep -A3 error; done; xcrun -sdk $2 metallib /tmp/m-$1/*.air -o $out/fire-$1.metallib 2>&1 | tail -3; note "compiled for $1: $(stat -f %z $out/fire-$1.metallib)"; }
lib sim appletvsimulator air64-apple-tvos17.0-simulator ios-metal2.3; cp $out/fire-sim.metallib $F/Art/fire.metallib; wait $gen
xcodegen generate > $out/gen.txt 2>&1; lim 900 xcodebuild build-for-testing -project ParkWait.xcodeproj -scheme YuleTests -configuration Release -destination "id=$udid" -derivedDataPath /tmp/dd ARCHS=arm64 CODE_SIGNING_ALLOWED=NO ENABLE_PREVIEWS=NO > /tmp/dd.log 2>&1; note "app built $?"; grep -E 'error: ' /tmp/dd.log | sort -u | cut -c1-300 | head -20 > $out/app-errors.txt; save; [ -s $out/app-errors.txt ] && { note stopping; save; STOP=1; return; }; wait $boot
app=$(find /tmp/dd/Build/Products -maxdepth 2 -name "ParkWait.app" -path "*appletvsimulator*" | head -1)
json='{"screens":["welcome","waits","hours"],"seenScreens":["welcome","waits","greetings","map","hours","countdown","photos"],"parkIds":["75ea578a-adc8-4116-a54d-dccb60765ef9"],"secondsPerScreen":6,"autoConnectTransmitter":false,"pin":"1234"}'; hex=$(printf '%s' "$json" | xxd -p | tr -d '\n')
shot() { lim 40 xcrun simctl io "$udid" screenshot --type=jpeg "$1" > /dev/null 2>&1 < /dev/null; }
start() { lim 20 xcrun simctl terminate "$udid" com.lightwave.wait > /dev/null 2>&1; sleep 3; lim 60 env "$@" xcrun simctl launch "$udid" com.lightwave.wait -settings.v1 "<$hex>" < /dev/null > /dev/null; note "launched $* $?"; sleep 2
  note "yulelog: $(lim 10 curl -s -m 8 --retry 8 --retry-delay 1 --retry-connrefused -X POST -H 'X-Pin: 1234' "http://127.0.0.1:8080/api/screen?name=yulelog" | head -c 40)"; }
# a look: two pictures a moment apart, how much they differ, and the app's memory
look() { shot /tmp/a.jpg; sleep 0.7; shot /tmp/b.jpg; local p=$(pgrep -f 'ParkWait.app/ParkWait' | head -1); note "$1: moved $(/tmp/pdiff /tmp/a.jpg /tmp/b.jpg 2>&1 | tail -1), memory $(ps -o rss= -p $p | awk '{print int($1/1024)}') MB"; sips -Z 640 /tmp/b.jpg --out $out/$1.jpg > /dev/null 2>&1; }
logs() { lim 100 xcrun simctl spawn "$udid" log show --last ${1:-10}m --predicate 'process == "ParkWait" AND (eventMessage CONTAINS "Yule log" OR subsystem CONTAINS[c] "metal" OR eventMessage CONTAINS[c] "command buffer" OR messageType == fault)' --style compact 2>&1 < /dev/null | cut -c1-400 | tail -200 > $out/log-$2.txt; }
lim 120 xcrun simctl install "$udid" "$app" < /dev/null; note "installed $?"; wait $dif

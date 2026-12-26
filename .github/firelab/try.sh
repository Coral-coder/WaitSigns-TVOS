git checkout -q -- TV; python3 $L/patch.py $F/FireScreen.swift; note "patched $?"; rm -f /tmp/yule-lab.txt
. $L/app-run.sh
lib mac macosx air64-apple-macos14.0 macos-metal2.3; mkdir -p /tmp/sfilm/r; cp $L/long.swift /tmp/sfilm/main.swift; sed -e 's/private //' $F/FireRenderer.swift > /tmp/sfilm/r/FireRenderer.swift
lim 280 xcrun swiftc -O -swift-version 5 -target arm64-apple-macos15.0 -o /tmp/long $F/Pile.swift $F/FireShow.swift $F/FireMixer.swift $F/FirePlaces.swift $F/FireTrace.swift /tmp/sfilm/r/FireRenderer.swift /tmp/sfilm/main.swift > $out/build-long.txt 2>&1; note "long built $?"; save
lim 420 /tmp/long $ART $out/fire-mac.metallib 4 1790 2090 22 > $out/long-4.txt 2>&1 < /dev/null; note "long 4 $?"; save
heaps() { lim 60 heap $(pgrep -f "ParkWait.app/ParkWait" | head -1) > $out/heap-$1.txt 2>&1 < /dev/null; note "heap $1 $(grep -m1 "nodes malloced" $out/heap-$1.txt)"; }
[ -n "$STOP" ] || { start SIMCTL_CHILD_SKIPTO=1770 SIMCTL_CHILD_TOSS=40; sleep 25; heaps a; for k in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do sleep 9; look toss-$k; cp /tmp/yule-lab.txt $out/lab.txt; [ $((10#$k % 3)) = 0 ] && save; done; heaps b; logs 9 toss; save; }

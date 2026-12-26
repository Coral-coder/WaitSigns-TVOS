git checkout -q -- TV; python3 $L/patch.py $F/FireScreen.swift; note "patched $?"; rm -f /tmp/yule-lab.txt
. $L/app-run.sh
start SIMCTL_CHILD_SKIPTO=1770 SIMCTL_CHILD_TOSS=40; heaps() { lim 60 heap $(pgrep -f "ParkWait.app/ParkWait" | head -1) > $out/heap-$1.txt 2>&1 < /dev/null; note "heap $1 $(grep -m1 "nodes malloced" $out/heap-$1.txt)"; }
sleep 25; heaps a; for k in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do sleep 9; look toss-$k; cp /tmp/yule-lab.txt $out/lab.txt; [ $((10#$k % 3)) = 0 ] && save; done; heaps b; logs 9 toss; save

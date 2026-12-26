git checkout -q -- TV; python3 $L/patch.py $F/FireScreen.swift; note "patched $?"; rm -f /tmp/yule-lab.txt
. $L/app-run.sh
start SIMCTL_CHILD_SKIPTO=1770 SIMCTL_CHILD_TOSS=40; for k in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do sleep 9; look toss-$k; cp /tmp/yule-lab.txt $out/lab.txt; [ $((10#$k % 3)) = 0 ] && save; done; logs 9 toss; save

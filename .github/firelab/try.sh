python3 $L/patch.py $F/FireScreen.swift; note "patched $?"; rm -f /tmp/yule-lab.txt
. $L/app-run.sh
start SIMCTL_CHILD_SKIPTO=1770 A=1; for k in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24; do sleep 11; look skip-$k; cp /tmp/yule-lab.txt $out/lab.txt; [ $((10#$k % 4)) = 0 ] && save; done; logs 7 skip; save
rm -f /tmp/yule-lab.txt; start SIMCTL_CHILD_DROP=40 A=1; for k in 01 02 03 04 05 06 07 08 09 10 11 12; do sleep 12; look drop-$k; done; cp /tmp/yule-lab.txt $out/lab-drop.txt; logs 5 drop; save

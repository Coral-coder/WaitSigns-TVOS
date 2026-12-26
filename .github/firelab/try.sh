git checkout -q -- TV; cp $L/was/*.swift $F/; python3 $L/patch3.py $F/FireScreen.swift; note "33 patched $?"; rm -f /tmp/yule-lab.txt
. $L/app-run.sh
[ -n "$STOP" ] || { start SIMCTL_CHILD_DEAD=30 SIMCTL_CHILD_TOSS=45; for k in 01 02 03 04 05 06 07 08 09 10; do sleep 8; look was-$k; cp /tmp/yule-lab.txt $out/lab-was.txt; done; save; }
git checkout -q -- TV; python3 $L/patch3.py $F/FireScreen.swift; note "34 patched $?"; rm -f /tmp/yule-lab.txt; . $L/app-run.sh
[ -n "$STOP" ] || { start SIMCTL_CHILD_DEAD=30 SIMCTL_CHILD_TOSS=45; for k in 01 02 03 04 05 06 07 08 09 10; do sleep 8; look new-$k; cp /tmp/yule-lab.txt $out/lab-new.txt; done; save; }
[ -n "$STOP" ] || { rm -f /tmp/yule-lab.txt; start SIMCTL_CHILD_DEAD=30 SIMCTL_CHILD_KEEPS=1; for k in 1 2 3 4; do sleep 9; look keeps-$k; cp /tmp/yule-lab.txt $out/lab-keeps.txt; done; save; }

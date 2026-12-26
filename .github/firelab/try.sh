git checkout -q -- TV; python3 $L/patch3.py $F/FireScreen.swift; note "34 patched $?"; rm -f /tmp/yule-lab.txt; . $L/app-run.sh
[ -n "$STOP" ] || { start SIMCTL_CHILD_AGE=3700 A=1; for k in $(seq 10 21); do sleep 3; look low-$k; done; cp /tmp/yule-lab.txt $out/lab-low.txt; save; rm -f /tmp/yule-lab.txt; }
[ -n "$STOP" ] || { start SIMCTL_CHILD_DEAD=20 SIMCTL_CHILD_TOSS=30; for k in 1 2 3 4 5; do sleep 9; look dead-$k; cp /tmp/yule-lab.txt $out/lab-dead.txt; done; save; }
[ -n "$STOP" ] || { rm -f /tmp/yule-lab.txt; start SIMCTL_CHILD_DEAD=15 SIMCTL_CHILD_KEEPS=1; for k in 1 2 3 4; do sleep 9; look keeps-$k; cp /tmp/yule-lab.txt $out/lab-keeps.txt; done; save; }

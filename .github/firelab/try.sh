git checkout -q -- TV; python3 $L/patch3.py $F/FireScreen.swift; note "34 patched $?"; rm -f /tmp/yule-lab.txt; . $L/app-run.sh
[ -n "$STOP" ] || { start SIMCTL_CHILD_DEAD=20 SIMCTL_CHILD_TOSS=30; for k in 1 2 3 4 5; do sleep 9; look dead-$k; cp /tmp/yule-lab.txt $out/lab-dead.txt; done; save; }
[ -n "$STOP" ] || { rm -f /tmp/yule-lab.txt; start SIMCTL_CHILD_DEAD=15 SIMCTL_CHILD_KEEPS=1; for k in 1 2 3 4; do sleep 9; look keeps-$k; cp /tmp/yule-lab.txt $out/lab-keeps.txt; done; save; rm -f /tmp/yule-lab.txt; }
[ -n "$STOP" ] || { start SIMCTL_CHILD_AGE=3700 A=1; for k in $(seq 10 27); do sleep 5; look low-$k; done; cp /tmp/yule-lab.txt $out/lab-low.txt; save; rm -f /tmp/yule-lab.txt; }
[ -n "$STOP" ] || { start SIMCTL_CHILD_TOSS=400 A=1; b=$(date +%s); k=0; while [ $(($(date +%s) - b)) -lt 3600 ]; do sleep 50; k=$((k+1)); look long-$(printf %02d $k)-$((($(date +%s) - b) / 60))m; cp /tmp/yule-lab.txt $out/lab-long.txt; save; done; logs 65 long; save; }

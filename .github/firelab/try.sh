xcrun swiftc -O -o /tmp/hang $L/hang.swift > $out/build-hang.txt 2>&1; note "fault built $?"; lim 60 /tmp/hang > $out/fault.txt 2>&1 < /dev/null; note "fault $?"; save
git checkout -q -- TV; python3 $L/patch2.py $F/FireScreen.swift; note "patched $?"; rm -f /tmp/yule-lab.txt
. $L/app-run.sh
[ -n "$STOP" ] || { start SIMCTL_CHILD_FAULT=25 A=1; for k in 01 02 03 04 05 06 07 08 09 10; do sleep 7; look fault-$k; cp /tmp/yule-lab.txt $out/lab.txt; done; logs 3 fault; save; }

xcrun swiftc -O -o /tmp/hang $L/hang.swift > $out/build-hang.txt 2>&1; note "hang built $?"; lim 150 /tmp/hang > $out/hang.txt 2>&1 < /dev/null; note "hang $?"; save

# What the Apple TV's own graphics compilers make of the fire's shaders, and how long each takes.
o=$out/tt.txt; : > $o; say() { echo "$(date -u +%T) $*" >> $o; }
(xcrun -sdk macosx metal --version || lim 420 xcodebuild -downloadComponent MetalToolchain) > $out/toolchain.txt 2>&1 < /dev/null; note "Metal compiler: $(xcrun -sdk macosx metal --version 2>&1 | head -1)"; save
T=$(dirname "$(xcrun -f metal-tt)"); say "tools $T"; ls "$T" >> $o; R=$(cd "$T/../../.." && pwd); say "root $R"; find "$R" -maxdepth 6 2>/dev/null | head -150 >> $o
for t in "metal-tt --help" "metal-tt --help-hidden" "metal-arch --help" "metal-arch" "metal -print-supported-archs" "metal --help"; do say "== $t"; lim 30 xcrun -sdk appletvos $t 2>&1 | head -120 >> $o; done
save
. .github/firelab/try.sh

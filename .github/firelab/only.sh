o=$out/tt.txt; : > $o; say() { echo "$(date -u +%T) $*" >> $o; }; export TVOS_DEPLOYMENT_TARGET=17.0
(xcrun -sdk macosx metal --version || lim 420 xcodebuild -downloadComponent MetalToolchain) > $out/toolchain.txt 2>&1 < /dev/null; note "Metal compiler: $(xcrun -sdk macosx metal --version 2>&1 | head -1)"; save
. .github/firelab/try.sh

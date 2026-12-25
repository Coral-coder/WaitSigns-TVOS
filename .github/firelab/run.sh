#!/bin/bash
set -uo pipefail
best=$(ls -d /Applications/Xcode*.app | grep -iv beta | sort -V | tail -1); sudo xcode-select -s "$best/Contents/Developer"
out=/tmp/lab; rm -rf $out; mkdir -p $out
lim() { local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
note() { echo "$(date -u +%T) $*" | tee -a "$out/when.txt"; }
save() { export GIT_INDEX_FILE=/tmp/lab-index; rm -f $GIT_INDEX_FILE; git --work-tree="$out" add -A -f . && t=$(git write-tree) && c=$(git -c user.name=ci -c user.email=ci@users.noreply.github.com commit-tree -m "Fire check" "$t") && lim 90 git push -q -f origin "$c:refs/heads/ci-shots"; unset GIT_INDEX_FILE; }
note "$(xcodebuild -version | tr '\n' ' ')"; note "metal: $(xcrun metal --version 2>&1 | head -2 | tr '\n' ' ')"
sdk=$(xcrun --sdk appletvos --show-sdk-path)
note typecheck
lim 400 xcrun swiftc -typecheck -swift-version 5 -sdk "$sdk" -target arm64-apple-tvos17.0 $(find Shared TV -name '*.swift') > $out/typecheck.txt 2>&1; note "typecheck $?"
grep -E "error:" $out/typecheck.txt | sort -u | head -60 > $out/errors.txt; cat $out/errors.txt
mkdir -p /tmp/air /tmp/air-tv
for f in TV/Fire/Shaders/*.metal; do
  xcrun -sdk macosx metal -c "$f" -o /tmp/air/$(basename $f .metal).air >> $out/metal.txt 2>&1 || note "metal FAILED $f"
  xcrun -sdk appletvos metal -std=metal3.0 -c "$f" -o /tmp/air-tv/$(basename $f .metal).air >> $out/metal-tv.txt 2>&1 || note "metal tv FAILED $f"
done
xcrun -sdk macosx metallib /tmp/air/*.air -o /tmp/fire.metallib >> $out/metal.txt 2>&1; note "metallib $?"
save
F=TV/Fire
lim 300 xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -o /tmp/firelab $F/Pile.swift $F/FireShow.swift $F/FireMixer.swift $F/FirePlaces.swift $F/FireRenderer.swift $F/TossReader.swift .github/firelab/main.swift > $out/lab-build.txt 2>&1; note "lab built $?"
grep -E "error:" $out/lab-build.txt | head -20
(cd $out && lim 700 /tmp/firelab "$GITHUB_WORKSPACE/TV/Fire/Art" /tmp/fire.metallib > lab.txt 2>&1); note "lab ran $?"
tail -60 $out/lab.txt
save
note done

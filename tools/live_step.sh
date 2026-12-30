#!/bin/bash
# What a build machine that is kept awake does with each push (tools/live.sh): every compile error at once, then the
# simulator checks of its part, published as they come (pictures as small JPEGs).
set -uo pipefail
if [ "${MACHINE%%-*}" = xcode ]; then MIN=27.0; FLAGS="-D IOS27"; export ENFORCEMENT_SIM=newest; else MIN=16.0; FLAGS=""; fi
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "== types ($MACHINE, iOS $MIN)"
# shellcheck disable=SC2046,SC2086
xcrun --sdk iphoneos swiftc -typecheck -target arm64-apple-ios$MIN -sdk "$SDK" -swift-version 5 -parse-as-library \
    -module-name Enforcement $FLAGS -I App/Native/include $(find App -name '*.swift' | sort) > out/types.txt 2>&1
CODE=$?
grep -E "error:" out/types.txt | sort -u | head -150
echo "types: exit $CODE, $(grep -c 'error:' out/types.txt) errors, $(grep -c 'warning:' out/types.txt) warnings"
publish types || true
[ "$CODE" = 0 ] || exit 1

# The logic tests' own output, sooner than from the Tests run.
if [ "$MACHINE" = intel-b ]; then
    bash tests/run.sh > out/tests.txt 2>&1
    echo "logic tests: exit $?"
    grep -vE "^ *ok" out/tests.txt | tail -40
    publish tests || true
fi

# Which machines also build the installable files, before the slow simulator checks.
case "$MACHINE" in *-ipa | macos-15-intel | xcode-27*) IPA=1 ;; *) IPA=0 ;; esac
# Not again when nothing that goes into the file has changed since the last one.
BUILT="${RUNNER_TEMP:-/tmp}/built-commit"
[ "$MACHINE" = arm-ipa ] && [ ! -f "$BUILT" ] && echo 7986b2ee2abb7d767b715f6b3c7fc681c60baac7 > "$BUILT"
if [ -f "$BUILT" ] && git diff --quiet "$(cat "$BUILT")" HEAD -- App build.sh tools/libs.sh; then
    IPA=0
    echo "installable files: those of $(cat "$BUILT") are still right"
fi
if [ "$IPA" = 1 ]; then
    echo "== installable files"
    ls -d /Applications/Xcode*.app
    if [ "${MACHINE%%-*}" = xcode ]; then
        ENFORCEMENT_FLAVOR=stock bash build.sh > out/build-stock.txt 2>&1
        echo "stock: exit $?"
        cp build/Enforcement-stock.ipa out/ 2>/dev/null
    else
        bash build.sh > out/build.txt 2>&1
        echo "trollstore: exit $?"
        cp build/Enforcement.ipa out/ 2>/dev/null
    fi
    ls out/*.ipa > /dev/null 2>&1 && git rev-parse HEAD > "$BUILT"
    shasum -a 256 out/*.ipa
    publish ipa || true
fi
[ "$PARTS" = ipa ] && PARTS=screens,themes
# The last version whose "Open" did nothing on the iPhone 18: does the test see that?
[ "$PARTS" = picker ] && export ENFORCEMENT_BEFORE=5980025

small() { # new pictures, small, into out/shots
    mkdir -p out/shots
    local f o
    for f in build-sim/shots/*.png; do
        [ -f "$f" ] || continue
        o="out/shots/$(basename "$f" .png).jpg"
        [ -f "$o" ] && [ "$o" -nt "$f" ] && continue
        sips -Z 1300 -s format jpeg -s formatOptions 72 "$f" --out "$o" > /dev/null 2>&1 || true
    done
    cp build-sim/en-diag.log build-sim/mock.log build-sim/ui-*.log out/ 2>/dev/null || true
    cp -R build-sim/crashes out/ 2>/dev/null || true
}
echo "== simulator: ${PARTS:-screens,themes}"
ENFORCEMENT_PART="${PARTS:-screens,themes}" bash tools/sim_test.sh > out/sim.txt 2>&1 &
SIM=$!
N=0
while kill -0 $SIM 2>/dev/null; do
    sleep 5
    N=$((N + 1))
    [ $((N % 5)) = 0 ] && { small; publish "running" || true; }
done
wait $SIM
echo "simulator: exit $?"
small
tail -60 out/sim.txt

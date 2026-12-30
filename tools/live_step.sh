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

small() { # new pictures, small, into out/shots
    mkdir -p out/shots
    local f o
    for f in build-sim/shots/*.png; do
        [ -f "$f" ] || continue
        o="out/shots/$(basename "$f" .png).jpg"
        [ -f "$o" ] && [ "$o" -nt "$f" ] && continue
        sips -Z 1300 -s format jpeg -s formatOptions 72 "$f" --out "$o" > /dev/null 2>&1 || true
    done
    cp build-sim/en-diag.log build-sim/mock.log out/ 2>/dev/null || true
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

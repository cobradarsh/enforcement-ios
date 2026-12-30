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
if [ "$IPA" = 1 ] || [[ ",${PARTS:-}," == *",ipa,"* ]]; then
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
        publish ipa || true
        # The iPhone 18 copy with the newest Xcode here, in case no machine with Xcode 27 turns up.
        NEWEST=$(ls -d /Applications/Xcode_2[6-9]*.app 2>/dev/null | grep -vi beta | sort -V | tail -1)
        if [ -n "$NEWEST" ]; then
            DEVELOPER_DIR="$NEWEST/Contents/Developer" ENFORCEMENT_MIN="$(DEVELOPER_DIR="$NEWEST/Contents/Developer" xcrun --sdk iphoneos --show-sdk-version | cut -d. -f1).0" ENFORCEMENT_FLAVOR=stock bash build.sh > out/build-stock.txt 2>&1
            echo "stock with $NEWEST: exit $?"
            cp build/Enforcement-stock.ipa out/ 2>/dev/null
        fi
    fi
    shasum -a 256 out/*.ipa
    publish ipa || true
    [ "$PARTS" = ipa ] && exit 0
fi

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

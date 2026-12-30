#!/bin/bash
# What a build machine that is kept awake does with each push (tools/live.sh): every compile error at once.
set -uo pipefail
if [ "$MACHINE" = xcode-27 ]; then MIN=27.0; FLAGS="-D IOS27"; else MIN=16.0; FLAGS=""; fi
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "== types ($MACHINE, iOS $MIN)"
# shellcheck disable=SC2046,SC2086
xcrun --sdk iphoneos swiftc -typecheck -target arm64-apple-ios$MIN -sdk "$SDK" -swift-version 5 -parse-as-library \
    -module-name Enforcement $FLAGS -I App/Native/include $(find App -name '*.swift' | sort) > out/types.txt 2>&1
CODE=$?
grep -E "error:" out/types.txt | sort -u | head -150
echo "types: exit $CODE, $(grep -c 'error:' out/types.txt) errors, $(grep -c 'warning:' out/types.txt) warnings"

#!/bin/bash
# Logic tests on the build machine (macOS): the Foundation-only core of the app (reading, prompts, answers, scores,
# recall, costs, themes), and the API client against a stand-in on this machine (tests/mock_api.py). No key, no
# network, nothing real.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build-tests
xcrun swiftc -Onone -swift-version 5 -parse-as-library -module-name EnforcementCore App/Core/*.swift App/Core/Books/*.swift tests/CoreTests.swift -o build-tests/coretests
PORT=18766
python3 tests/mock_api.py "$PORT" > build-tests/mock.log 2>&1 &
MOCK=$!
trap 'kill $MOCK 2>/dev/null || true' EXIT
for _ in $(seq 1 50); do
    curl -s -o /dev/null "http://127.0.0.1:$PORT/health" && break
    sleep 0.1
done
# Indian time, as on the phone.
TZ=Asia/Kolkata build-tests/coretests "http://127.0.0.1:$PORT" || { grep -E "mock: 4[0-9][0-9]|malformed" build-tests/mock.log | sort | uniq -c | head -20; exit 1; }

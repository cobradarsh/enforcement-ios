#!/bin/bash
# The DjVu, CHM and archive readers against made-up books (tests/fixtures_native.sh), on a Mac.
set -euo pipefail
FIXTURES="$(cd "${1:?folder with the fixtures}" && pwd)"
cd "$(dirname "$0")/.."
ARCH="$(uname -m)"
bash tools/libs.sh macosx "$ARCH" 13.0
mkdir -p build-tests
if grep -rqs "enum HTMLText" App/Core; then
    CORE="App/Core/Util.swift $(ls App/Core/Books/*.swift)"
else
    CORE="App/Core/Books/BookTypes.swift tests/native_standin.swift"
fi
# shellcheck disable=SC2086
xcrun swiftc -O -swift-version 5 -parse-as-library -target "$ARCH-apple-macosx13.0" -module-name NativeTest \
    -I App/Native/include -L "build-libs/macosx-$ARCH" -lbooknative -lc++ \
    $CORE App/Books/Djvu.swift App/Books/Chm.swift App/Books/Archive.swift tests/native_main.swift -o build-tests/native
build-tests/native "$FIXTURES"

#!/bin/bash
# Checks of the book readers on a Mac: fixtures built in code, and (with a folder as argument) files made by calibre.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build-tests
xcrun swiftc -O -swift-version 5 -parse-as-library -module-name BookTests \
    App/Core/Util.swift App/Core/Books/*.swift tests/BookTests.swift tests/books_main.swift -o build-tests/booktests
build-tests/booktests "$@"

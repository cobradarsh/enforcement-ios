#!/bin/bash
# Builds the two C/C++ libraries behind DjVu and CHM books into one static library:
#
#   bash tools/libs.sh iphoneos arm64 16.0            -> build-libs/iphoneos-arm64/libbooknative.a
#   bash tools/libs.sh iphonesimulator x86_64 16.0    -> build-libs/iphonesimulator-x86_64/libbooknative.a
#   bash tools/libs.sh macosx x86_64 13.0             -> build-libs/macosx-x86_64/libbooknative.a
#
# The sources are fetched once (pinned, checked by SHA-256) into build-libs/src. Nothing is done again while the
# library is there and neither this script nor App/Native has changed. Licences: docs/THIRD-PARTY.md.
set -euo pipefail
cd "$(dirname "$0")/.."

SDK_NAME="${1:?iphoneos, iphonesimulator or macosx}"
ARCH="${2:?arm64 or x86_64}"
MIN="${3:?lowest system version}"

DJVU=djvulibre-3.5.30
DJVU_URL="https://downloads.sourceforge.net/project/djvu/DjVuLibre/3.5.30/$DJVU.tar.gz"
DJVU_SHA=ee5e457d4cfebe566f94b99e5e3d3cc7f5c79ddb741c2ac2ba2e456f00329644
CHM_COMMIT=2bef8d063ec7d88a8de6fd9f0513ea42ac0fa21f
CHM_URL="https://raw.githubusercontent.com/jedwing/CHMLib/$CHM_COMMIT"

OUT="build-libs/$SDK_NAME-$ARCH"
LIB="$OUT/libbooknative.a"
SRC=build-libs/src
STAMP="$(cat "$0" App/Native/booknative.cpp App/Native/include/booknative.h | shasum -a 256 | cut -d' ' -f1) $MIN"
if [ -f "$LIB" ] && [ "$(cat "$OUT/stamp" 2>/dev/null)" = "$STAMP" ]; then
    echo "native libraries: $LIB is up to date"
    exit 0
fi

fetch() { # url file sha256
    if [ ! -f "$2" ] || ! echo "$3  $2" | shasum -a 256 -c - >/dev/null 2>&1; then
        mkdir -p "$(dirname "$2")"
        curl -fsSL --retry 6 --retry-all-errors --retry-delay 3 --connect-timeout 20 -o "$2.part" "$1"
        mv "$2.part" "$2"
    fi
    echo "$3  $2" | shasum -a 256 -c - >/dev/null || { echo "wrong checksum: $2"; rm -f "$2"; exit 1; }
}

fetch "$DJVU_URL" "$SRC/$DJVU.tar.gz" "$DJVU_SHA"
fetch "$CHM_URL/src/chm_lib.c" "$SRC/chmlib-original/chm_lib.c" 093047b359d393237b85925dbcec4df657bcf6b08e113e801f80b850a5ea1b66
fetch "$CHM_URL/src/chm_lib.h" "$SRC/chmlib-original/chm_lib.h" bb02266854f83eb599528ea93728c183dd46b2f74cfde15fa6cc798f8907cbd2
fetch "$CHM_URL/src/lzx.c" "$SRC/chmlib-original/lzx.c" 90a1d8d7f51f17bf832d0aa923a3ec40cfefdd8bff00f89dc3ab419f2aa39b72
fetch "$CHM_URL/src/lzx.h" "$SRC/chmlib-original/lzx.h" 27117a1918fd2b8298d64f43155f75a47e2829490573bb6514eed2e5154dd487
fetch "$CHM_URL/COPYING" "$SRC/chmlib-original/COPYING" ca0061fc1381a3ab242310e4b3f56389f28e3d460eb2fd822ed7a21c6f030532

if [ ! -d "$SRC/$DJVU/libdjvu" ]; then
    tar -xzf "$SRC/$DJVU.tar.gz" -C "$SRC" "$DJVU/libdjvu" "$DJVU/COPYING" "$DJVU/COPYRIGHT" 2>/dev/null ||
        tar -xzf "$SRC/$DJVU.tar.gz" -C "$SRC"
fi

# CHMLib trusts the sizes a file states. These lines make a damaged file fail instead of writing outside its memory
# or running in circles: the block sizes are bounded where they are read, the compressed length is checked, the
# directory buffers get spare room for a name that runs past their end, and a directory whose pages point back at
# each other ends after a fixed number of turns.
rm -rf "$SRC/chmlib"
cp -R "$SRC/chmlib-original" "$SRC/chmlib"
perl -0pi -e '
    my $n = 0;
    $n += s/(_unmarshal_uint32\s*\(pData, pDataLen, &dest->block_len\);)/$1\n    if (dest->block_len < 64 || dest->block_len > 0x100000) return 0;/;
    $n += s/(_unmarshal_uint64\s*\(pData, pDataLen, &dest->block_len\);)/$1\n    if (dest->block_len < 64 || dest->block_len > 0x200000) return 0;/;
    $n += s/(if \(! _chm_get_cmpblock_bounds\(h, block, &cmpStart, &cmpLen\)\s*\|\|)/$1\n        cmpLen < 0 || cmpLen > (Int64)h->reset_table.block_len + 6144 ||/;
    $n += (s/malloc\((?:\(unsigned int\))?h->block_len\)/calloc(1, (size_t)h->block_len + 2048)/g) == 3 ? 1 : 0;
    my $loops = 0;
    s/\n    while \(curPage != -1\)\n    \{/"\n    int turns = 0;\n    while (curPage != -1)\n    {\n        if (++turns > " . ($loops++ ? 65536 : 64) . ") break;"/ge;
    $n += $loops == 3 ? 1 : 0;
    die "CHMLib is not the version these lines were written for ($n)\n" unless $n == 5;
' "$SRC/chmlib/chm_lib.c"

CONFIG="$SRC/config"
mkdir -p "$CONFIG"
cat > "$CONFIG/config.h" <<'EOF'
#ifndef CONFIG_H
#define CONFIG_H
#define AUTOCONF 1
#define UNIX 1
#define DJVULIBRE_VERSION "3.5.30"
#define PACKAGE_VERSION "3.5.30"
#define HAVE_BOOL 1
#define HAVE_DIRENT_H 1
#define HAVE_EXCEPTIONS 1
#define HAVE_GCCTLS 1
#define HAVE_GETPAGESIZE 1
#define HAVE_INTEL_ATOMIC_BUILTINS 1
#define HAVE_INTTYPES_H 1
#define HAVE_ISWSPACE 1
#define HAVE_LONG_LONG_INT 1
#define HAVE_MBSTATE_T 1
#define HAVE_MEMBER_TEMPLATES 1
#define HAVE_MKSTEMP 1
#define HAVE_MMAP 1
#define HAVE_NAMESPACES 1
#define HAVE_PTHREAD 1
#define HAVE_PUTC_UNLOCKED 1
#define HAVE_SCHED_H 1
#define HAVE_SCHED_YIELD 1
#define HAVE_SETENV 1
#define HAVE_SIGACTION 1
#define HAVE_SNPRINTF 1
#define HAVE_STDINCLUDES 1
#define HAVE_STDINT_H 1
#define HAVE_STDIO_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRERROR 1
#define HAVE_STRFTIME 1
#define HAVE_STRINGS_H 1
#define HAVE_STRING_H 1
#define HAVE_SYS_MMAN_H 1
#define HAVE_SYS_PARAM_H 1
#define HAVE_SYS_STAT_H 1
#define HAVE_SYS_TIME_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_SYS_WAIT_H 1
#define HAVE_TYPENAME 1
#define HAVE_UNISTD_H 1
#define HAVE_VSNPRINTF 1
#define HAVE_WCHAR_H 1
#define HAVE_WCHAR_T 1
#define HAVE_WCRTOMB 1
#define HAVE_WCTYPE_H 1
#define STDC_HEADERS 1
#define HAS_WCHAR 1
#define HAS_WCTYPE 1
#define HAS_MBSTATE 1
#define HAS_ICONV 0
#define HAS_MEMMAP 1
#define HAS_CTRL_C_IN_ERR_MSG 1
#endif
EOF

case "$SDK_NAME" in
    iphoneos) TARGET="$ARCH-apple-ios$MIN" ;;
    iphonesimulator) TARGET="$ARCH-apple-ios$MIN-simulator" ;;
    macosx) TARGET="$ARCH-apple-macosx$MIN" ;;
    *) echo "unknown SDK $SDK_NAME"; exit 1 ;;
esac
SDK="$(xcrun --sdk "$SDK_NAME" --show-sdk-path)"
CC="$(xcrun --sdk "$SDK_NAME" --find clang)"
COMMON=(-target "$TARGET" -isysroot "$SDK" -O2 -w -fvisibility=hidden -ffunction-sections -fdata-sections -D_DARWIN_C_SOURCE)

echo "native libraries for $TARGET"
rm -rf "$OUT"
mkdir -p "$OUT/o"
# One compiler per core; the first failure stops the script.
{
    echo 'set -e'
    printf '%q ' "$CC" "${COMMON[@]}" -x c++ -std=gnu++14 -fvisibility-inlines-hidden -DHAVE_CONFIG_H '-DDIR_DATADIR="/"' \
        -I"$CONFIG" -I"$SRC/$DJVU" -I"$SRC/$DJVU/libdjvu"
    printf '%s\n' '-c "$1" -o "$(dirname "$0")/o/djvu-$(basename "$1" .cpp).o"'
} > "$OUT/compile.sh"
printf '%s\n' "$SRC/$DJVU"/libdjvu/*.cpp | xargs -n 1 -P "$(sysctl -n hw.ncpu)" bash "$OUT/compile.sh"
for f in chm_lib lzx; do
    "$CC" "${COMMON[@]}" -DCHM_MT -DCHM_USE_PREAD -I"$SRC/chmlib" -c "$SRC/chmlib/$f.c" -o "$OUT/o/chm-$f.o"
done
"$CC" "${COMMON[@]}" -x c++ -std=gnu++14 -IApp/Native/include -I"$SRC/$DJVU/libdjvu" -I"$SRC/chmlib" \
    -c App/Native/booknative.cpp -o "$OUT/o/booknative.o"
xcrun libtool -static -no_warning_for_no_symbols -o "$LIB" "$OUT"/o/*.o
rm -rf "$OUT/o" "$OUT/compile.sh"
echo "$STAMP" > "$OUT/stamp"
ls -la "$LIB"

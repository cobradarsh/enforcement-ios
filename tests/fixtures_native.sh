#!/bin/bash
# Test books for DjVu, CHM and archives, made on a Linux machine with the usual free tools. Everything in them is
# written here; nothing comes from a real book.
set -euo pipefail
export LC_ALL=C.UTF-8
OUT="${1:?folder}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
cd "$WORK"

page() { # file text...
    local file="$1"; shift
    local args=() y=300
    for line in "$@"; do args+=(-annotate "+120+$y" "$line"); y=$((y + 90)); done
    convert -size 1240x1754 xc:white -font DejaVu-Serif -pointsize 44 -fill black "${args[@]}" "$file"
}

# DjVu: a black-and-white page, a colour page, and the two bundled with text and contents.
page one.pbm "Strike while the iron is hot." "Never answer an insult in the" "first hour after it was given."
page two.ppm "Second page: patience wins." "Count your supplies before dawn."
convert two.ppm -fill '#C03030' -draw 'rectangle 100,1100 700,1500' two.ppm
cjb2 -dpi 150 one.pbm one.djvu
c44 -dpi 150 two.ppm two.djvu
djvm -c book.djvu one.djvu two.djvu
cat > text1 <<'T'
(page 0 0 1240 1754
 (para 120 1200 900 1500
  (line 120 1450 900 1500 "Strike while the iron is hot.")
  (line 120 1360 900 1410 (word 120 1360 300 1410 "Never") (word 310 1360 900 1410 "answer")))
 (para 120 1000 900 1100
  (line 120 1000 900 1100 "A second paragraph with \303\251.")))
T
printf '(bookmarks\n ("Of Timing" "#1")\n ("Of Patience" "#2" ("Supplies" "#2")))\n' > outline
djvused book.djvu -e "select 1; set-txt text1; set-outline outline; save"
djvused book.djvu -e 'n; print-outline; select 1; print-txt'
cp one.djvu "$OUT/bitonal.djvu"
cp two.djvu "$OUT/colour.djvu"
cp book.djvu "$OUT/book.djvu"
head -c $(($(stat -c %s book.djvu) * 6 / 10)) book.djvu > "$OUT/cut.djvu"
python3 - "$OUT" <<'P'
import random, sys
out = sys.argv[1]
data = bytearray(open("book.djvu", "rb").read())
random.seed(7)
for n in range(12):
    d = bytearray(data)
    for _ in range(30):
        d[random.randrange(16, len(d))] = random.randrange(256)
    open(f"{out}/noise{n}.djvu", "wb").write(d)
P

# CHM: three pages, the contents list in another order than the names, one page nobody lists.
mkdir chm && cd chm
cat > b_first.htm <<'T'
<html><head><title>First page</title></head><body><h1>Knowing the ground</h1><p>Walk the field before you fight on it.</p></body></html>
T
cat > a_second.htm <<'T'
<html><head><title>Second page</title></head><body><h1>Choosing the hour</h1><p>Move at first light, when the other side still sleeps &amp; dreams.</p></body></html>
T
printf '<html><head><title>Loose</title></head><body><p>' > loose.htm
for _ in $(seq 1 30); do printf 'A page that the contents list forgot to mention. ' >> loose.htm; done
printf '</p></body></html>' >> loose.htm
cat > toc.hhc <<'T'
<!DOCTYPE HTML PUBLIC "-//IETF//DTD HTML//EN">
<HTML><BODY><UL>
<LI><OBJECT type="text/sitemap"><param name="Name" value="1. Knowing the ground"><param name="Local" value="b_first.htm"></OBJECT>
<UL><LI><OBJECT type="text/sitemap"><param name="Name" value="Deeper &amp; deeper"><param name="Local" value="b_first.htm#x"></OBJECT></UL>
<LI><OBJECT type="text/sitemap"><param name="Name" value="2. Choosing the hour"><param name="Local" value="a_second.htm"></OBJECT>
</UL></BODY></HTML>
T
cat > book.hhp <<'T'
[OPTIONS]
Compatibility=1.1 or later
Compiled file=book.chm
Contents file=toc.hhc
Default topic=b_first.htm
Language=0x409 English (United States)
Title=The Small Book of Ground

[FILES]
b_first.htm
a_second.htm
loose.htm
T
CHMCMD="$(ls /usr/bin/chmcmd* 2>/dev/null | head -1 || true)"
if [ -n "$CHMCMD" ]; then
    "$CHMCMD" book.hhp || true
    if [ -f book.chm ]; then
        cp book.chm "$OUT/book.chm"
        head -c $(($(stat -c %s book.chm) / 2)) book.chm > "$OUT/cut.chm"
        python3 - "$OUT" <<'P'
import random, sys
out = sys.argv[1]
data = bytearray(open("book.chm", "rb").read())
random.seed(11)
for n in range(12):
    d = bytearray(data)
    for _ in range(25):
        d[random.randrange(4, len(d))] = random.randrange(256)
    open(f"{out}/noise{n}.chm", "wb").write(d)
# A directory page that names itself as the next one.
at = data.index(b"PMGL")
data[at + 16:at + 20] = bytes(4)
open(f"{out}/circle.chm", "wb").write(data)
P
    fi
fi
cd ..

# Archives: numbered pages, so that the natural order shows, in every kind of packing.
mkdir -p comic/chapter
for n in 1 2 10; do
    convert -size 200x300 "xc:gray$((n * 5))" -font DejaVu-Serif -pointsize 40 -fill white -annotate +60+150 "p$n" "comic/chapter/page$n.png"
done
echo "read me" > comic/info.txt
echo "a name in three alphabets" > "comic/Übung Глава 第1話.txt"
(cd comic && tar -cf "$OUT/comic.cbt" . && 7z a -bd "$OUT/comic.7z" . > /dev/null && zip -qr "$OUT/comic.cbz" .)
if command -v rar > /dev/null; then
    (cd comic && rar a -r -idq -ma5 "$OUT/comic5.rar" . && { rar a -r -idq -ma4 "$OUT/comic4.rar" . || rm -f "$OUT/comic4.rar"; })
    (cd comic && rar a -r -idq -ma5 -s -m5 "$OUT/solid5.rar" . && rar a -r -idq -pgeheim "$OUT/locked.rar" . && rar a -r -idq -hpgeheim "$OUT/hidden.rar" .)
fi
# RAR 7 no longer writes the older RAR4, which most CBR files still are; version 6 from the maker's site does.
if [ ! -f "$OUT/comic4.rar" ] && curl -fsSL --retry 3 -o rar6.tar.gz https://www.rarlab.com/rar/rarlinux-x64-624.tar.gz && tar -xzf rar6.tar.gz; then
    RAR6="$PWD/rar/rar"
    (cd comic && "$RAR6" a -r -idq -ma4 -m5 "$OUT/comic4.rar" . && "$RAR6" a -r -idq -ma4 -s -m5 "$OUT/solid4.rar" . && "$RAR6" a -r -idq -ma4 -pgeheim "$OUT/locked4.rar" .) || true
fi
head -c 900 "$OUT/comic.7z" > "$OUT/cut.7z"
mkdir evil && echo "out" > evil/x.txt
(cd evil && tar -cf "$OUT/evil.tar" --transform 's,^,../../,' x.txt)
ls -la "$OUT"

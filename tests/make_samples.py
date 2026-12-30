"""Writes small made-up books of several kinds into a folder, for the simulator check:

python3 tests/make_samples.py <folder>
"""
import base64
import os
import struct
import sys
import zipfile
import zlib

OUT = sys.argv[1]
os.makedirs(OUT, exist_ok=True)

LINES = [
    "The harbour master counted the boats before he counted the storm.",
    "A question asked in the morning costs less than an answer given at night.",
    "Whoever keeps the rope dry keeps the choice.",
    "She wrote down what the wind had done, not what she wished it had done.",
    "Three lamps were enough, because everybody knew which one to watch.",
    "Patience is only useful to the one who knows what he is waiting for.",
]
CHAPTERS = ["The Harbour", "The Rope", "The Lamp", "The Long Night"]


def chapter(i):
    return [" ".join(LINES[(i + k + j) % len(LINES)] for j in range(5)) for k in range(18)]


html = "<html><head><meta charset='utf-8'><title>The Harbour Master</title></head><body>"
for i, t in enumerate(CHAPTERS):
    html += "<h1>%d. %s</h1>" % (i + 1, t) + "".join("<p>%s</p>" % p for p in chapter(i))
html += "</body></html>"
open(os.path.join(OUT, "book.html"), "w", encoding="utf-8").write(html)

plain = "\n\n\n".join("CHAPTER %d\n\n%s" % (i + 1, "\n\n".join(chapter(i))) for i in range(4))
open(os.path.join(OUT, "plain.txt"), "w", encoding="utf-8").write(plain)
open(os.path.join(OUT, "marked.md"), "w", encoding="utf-8").write("\n\n".join("# %s\n\n%s" % (t, "\n\n".join(chapter(i))) for i, t in enumerate(CHAPTERS)))


def png(w, h, rgb):
    row = b"\0" + bytes(rgb) * w
    data = zlib.compress(row * h, 6)

    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", data) + chunk(b"IEND", b"")


cover = png(300, 450, (42, 82, 110))
with zipfile.ZipFile(os.path.join(OUT, "harbour.epub"), "w") as z:
    z.writestr("mimetype", "application/epub+zip", zipfile.ZIP_STORED)
    z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>'
               '<rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>', zipfile.ZIP_DEFLATED)
    items = "".join('<item id="c%d" href="c%d.xhtml" media-type="application/xhtml+xml"/>' % (i, i) for i in range(4))
    spine = "".join('<itemref idref="c%d"/>' % i for i in range(4))
    z.writestr("OEBPS/content.opf", '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="i"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
               '<dc:identifier id="i">x</dc:identifier><dc:title>The Harbour Master</dc:title><dc:creator>Ida Lund</dc:creator><dc:language>en</dc:language><meta name="cover" content="cov"/></metadata>'
               '<manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="cov" href="cover.png" media-type="image/png" properties="cover-image"/>' + items +
               "</manifest><spine>" + spine + "</spine></package>", zipfile.ZIP_DEFLATED)
    z.writestr("OEBPS/nav.xhtml", '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol>' +
               "".join('<li><a href="c%d.xhtml">%s</a></li>' % (i, t) for i, t in enumerate(CHAPTERS)) + "</ol></nav></body></html>", zipfile.ZIP_DEFLATED)
    z.writestr("OEBPS/cover.png", cover)
    for i, t in enumerate(CHAPTERS):
        z.writestr("OEBPS/c%d.xhtml" % i, '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>%s</title></head><body><h1>%s</h1>%s</body></html>'
                   % (t, t, "".join("<p>%s</p>" % p for p in chapter(i))), zipfile.ZIP_DEFLATED)

fb2 = ('<?xml version="1.0" encoding="utf-8"?><FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink"><description><title-info>'
       '<author><first-name>Ida</first-name><last-name>Lund</last-name></author><book-title>The Harbour Master</book-title><coverpage><image l:href="#c.png"/></coverpage></title-info></description><body>' +
       "".join("<section><title><p>%s</p></title>%s</section>" % (t, "".join("<p>%s</p>" % p for p in chapter(i))) for i, t in enumerate(CHAPTERS)) +
       '</body><binary id="c.png" content-type="image/png">%s</binary></FictionBook>' % base64.b64encode(cover).decode())
open(os.path.join(OUT, "harbour.fb2"), "w", encoding="utf-8").write(fb2)

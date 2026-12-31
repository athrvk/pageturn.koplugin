"""Writes the test book, and next to it a comic (.cbz, one page wide and one tall) and a PDF: python3 book.py out.epub [chapters]. With 160 short ones, KOReader lays out only the current chapter after a change."""
import random, struct, sys, zipfile, zlib
random.seed(5)
WORDS = "the page lifts and rolls under a finger while rain taps on glass quietly nobody noticed extraordinary circumstances whenever morning arrives of in to it was she he window lantern river seventeen".split()
def para(n): return " ".join(random.choice(WORDS) for _ in range(n)).capitalize() + "."
def png(w, h, n=0):
    rows = b"".join(b"\0" + bytes((x * 255 // w + y // 3 + 50 * n) % 256 for x in range(w)) for y in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")
def xhtml(t, b): return f'<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>{t}</title></head><body>{b}</body></html>'
ch, last = {}, int(sys.argv[2]) if len(sys.argv) > 2 else 6
for c in range(1, last + 1):
    b = f"<h1>Chapter {c}</h1>" + "".join(f"<p>{para(random.randint(15, 160))}</p>" for _ in range(32 if last == 6 else 8))
    if c == 2: b = f'<h1>Chapter 2</h1><p><a href="c5.xhtml">Follow this link to chapter five, it is a long link on purpose</a></p>' + b[18:]
    if c == 3: b += '<p><img src="i.png" alt="i"/></p>'
    ch[f"c{c}"] = xhtml(f"Chapter {c}", b)
ch["aside"] = xhtml("Aside", "<h1>Aside</h1>" + "".join(f"<p>{para(120)}</p>" for _ in range(8)))
order = ["c1", "c2", "c3", "aside"] + [f"c{c}" for c in range(4, last + 1)]
opf = ('<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="i"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Turning</dc:title><dc:language>en</dc:language><dc:identifier id="i">turning</dc:identifier></metadata><manifest><item id="ncx" href="t.ncx" media-type="application/x-dtbncx+xml"/><item id="img" href="i.png" media-type="image/png"/>'
    + "".join(f'<item id="{k}" href="{k}.xhtml" media-type="application/xhtml+xml"/>' for k in ch) + '</manifest><spine toc="ncx">'
    + "".join(f'<itemref idref="{k}"{" linear=" + chr(34) + "no" + chr(34) if k == "aside" else ""}/>' for k in order) + "</spine></package>")
ncx = '<?xml version="1.0"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>' + "".join(
    f'<navPoint id="n{c}" playOrder="{c}"><navLabel><text>Chapter {c}</text></navLabel><content src="c{c}.xhtml"/></navPoint>' for c in range(1, last + 1)) + "</navMap></ncx>"
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("mimetype", "application/epub+zip", zipfile.ZIP_STORED)
    z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="b.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
    z.writestr("b.opf", opf); z.writestr("t.ncx", ncx); z.writestr("i.png", png(900, 1100))
    for k, v in ch.items(): z.writestr(k + ".xhtml", v)
with zipfile.ZipFile(sys.argv[1].replace(".epub", ".cbz"), "w") as z:
    for n in range(12): z.writestr(f"{n:02}.png", png(*{5: (1200, 600), 8: (400, 900)}.get(n, (600, 800)), n))
objs = ["<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Count 60/Kids[" + " ".join(f"{4 + 2 * n} 0 R" for n in range(60)) + "]>>", "<</Type/Font/Subtype/Type1/BaseFont/Times-Roman>>"]
for n in range(60):  # A4: at full width it is taller than a screen
    text = "BT /F 13 Tf 15 TL 60 780 Td " + " ".join(f"({para(13)}) '" for _ in range(46)) + f" ET 0.6 g 60 {60 + 5 * (n % 12)} 200 20 re f"
    objs += ["<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Resources<</Font<</F 3 0 R>>>>/Contents %d 0 R>>" % (5 + 2 * n), f"<</Length {len(text)}>>stream\n{text}\nendstream"]
pdf, places = "%PDF-1.4\n", []
for n, o in enumerate(objs): places.append(len(pdf)); pdf += f"{n + 1} 0 obj{o}endobj\n"
end = len(pdf)
pdf += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n" + "".join(f"{p:010} 00000 n \n" for p in places) + f"trailer<</Size {len(objs) + 1}/Root 1 0 R>>\nstartxref\n{end}\n%%EOF"
open(sys.argv[1].replace(".epub", ".pdf"), "w", newline="").write(pdf)

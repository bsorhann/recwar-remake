"""Turns the icon (icon.svg) into icon.png and writes it into the icon resources of the Godot
export template. Usage: build_icon.py <windows_release_x86_64.exe> <output.exe>"""
import io, os, struct, sys
import cairosvg, pefile
from PIL import Image
here = os.path.dirname(os.path.abspath(__file__))
big = Image.open(io.BytesIO(cairosvg.svg2png(url=os.path.join(here, "icon.svg"), output_width=2048, output_height=2048))).convert("RGBA")
size = lambda n: big.resize((n, n), Image.LANCZOS)
size(256).save(os.path.join(here, "..", "icon.png"))
if len(sys.argv) < 3: sys.exit()

def dib(im):
    n = im.width
    px = im.transpose(Image.FLIP_TOP_BOTTOM)
    r, g, b, a = px.split()
    row = (n + 31) // 32 * 4
    mask = bytearray(row * n)
    al = a.load()
    for y in range(n):
        for x in range(n):
            if al[x, y] < 128: mask[y * row + x // 8] |= 128 >> (x % 8)
    return struct.pack("<IiiHHIIiiII", 40, n, n * 2, 1, 32, 0, n * n * 4 + len(mask), 0, 0, 0, 0) + Image.merge("RGBA", (b, g, r, a)).tobytes() + bytes(mask)

data = bytearray(open(sys.argv[1], "rb").read())
pe = pefile.PE(data=bytes(data), fast_load=True)
pe.parse_data_directories([pefile.DIRECTORY_ENTRY["IMAGE_DIRECTORY_ENTRY_RESOURCE"]])
new, slots = {}, {}
for t in pe.DIRECTORY_ENTRY_RESOURCE.entries:
    if t.id == 3:
        for n in t.directory.entries: slots[n.id] = n.directory.entries[0].data
    if t.id == 14: group = t.directory.entries[0].directory.entries[0].data
go = pe.get_offset_from_rva(group.struct.OffsetToData)
for i in range(struct.unpack_from("<H", data, go + 4)[0]):
    e = go + 6 + i * 14
    n, rid = data[e] or 256, struct.unpack_from("<H", data, e + 12)[0]
    if n == 256:
        f = io.BytesIO(); size(256).save(f, "PNG", optimize=True); b = f.getvalue()
    else: b = dib(size(n))
    s = slots[rid].struct
    assert len(b) <= s.Size, (n, len(b), s.Size)
    o = pe.get_offset_from_rva(s.OffsetToData)
    data[o:o + s.Size] = b + bytes(s.Size - len(b))
    struct.pack_into("<I", data, e + 8, len(b))
    struct.pack_into("<I", data, s.get_field_absolute_offset("Size"), len(b))
open(sys.argv[2], "wb").write(data)

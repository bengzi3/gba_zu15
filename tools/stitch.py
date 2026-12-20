"""Stitch tile_<x0>_<y0>.bin captures (240x160, 0x00RRGGBB words, step 2) into a half-resolution PNG
(640x360 for 1280x720, 640x400 for 1280x800)."""
import glob, os, re, struct, sys
from PIL import Image
d, out = sys.argv[1], sys.argv[2]
tiles = glob.glob(os.path.join(d, "tile_*_*.bin"))
h = max(int(re.findall(r"tile_(\d+)_(\d+)", f)[0][1]) for f in tiles) // 2 + 160
im = Image.new("RGB", (640, h))
for f in tiles:
    x0, y0 = map(int, re.findall(r"tile_(\d+)_(\d+)", f)[0])
    data = open(f, "rb").read()
    for i in range(38400):
        b, g, r, _ = data[4 * i:4 * i + 4]
        im.putpixel((x0 // 2 + i % 240, y0 // 2 + i // 240), (r, g, b))
im.save(out)
print(out)

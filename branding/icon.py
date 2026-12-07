"""Builds the app icon from a square still of the mark: uv run --with pillow python icon.py [still.png]  ->  icon_1024.png"""
import sys
from PIL import Image, ImageDraw
still = Image.open(sys.argv[1] if len(sys.argv) > 1 else "tessera-floor-mark.png").convert("RGB")
S, box, r = 1024, 824, 186                       # macOS icon: a rounded square inset in the canvas
tile = Image.new("RGB", (box, box), (4, 5, 10))
art = still.resize((760, 760), Image.LANCZOS)
tile.paste(art, ((box - 760) // 2, (box - 760) // 2))
mask = Image.new("L", (box * 4, box * 4), 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, box * 4 - 1, box * 4 - 1), r * 4, fill=255)
mask = mask.resize((box, box), Image.LANCZOS)
icon = Image.new("RGBA", (S, S), (0, 0, 0, 0))
icon.paste(tile, ((S - box) // 2, (S - box) // 2), mask)
icon.save("icon_1024.png")

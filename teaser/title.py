# Draws the end title as a transparent 1920x1080 picture (ffmpeg here has no text support).
from PIL import Image, ImageDraw, ImageFont
W, H = 1920, 1080
F = "/System/Library/Fonts/SFNSRounded.ttf"
def font(size, weight):
    f = ImageFont.truetype(F, size)
    try: f.set_variation_by_axes([weight])
    except Exception: pass
    return f
im = Image.new("RGBA", (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(im)
big, small = font(84, 600), font(30, 500)
word, track = "TESSERA", 34
widths = [d.textlength(ch, font=big) for ch in word]
x = (W - (sum(widths) + track * (len(word) - 1))) / 2
for ch, wd in zip(word, widths):
    d.text((x, H * 0.79), ch, font=big, fill=(244, 246, 255, 255)); x += wd + track
t = "See what Claude is doing. At a glance."; w = d.textlength(t, font=small); d.text(((W - w) / 2, H * 0.905), t, font=small, fill=(120, 190, 255, 255))
im.save("title.png")

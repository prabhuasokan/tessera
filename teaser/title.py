# Draws the end title as a transparent 1080x1920 picture (ffmpeg here has no text support):
# a soft black fade over the lower part of the frame, the wordmark, and the line under it.
from PIL import Image, ImageDraw, ImageFont
W, H = 1080, 1920
F = "/System/Library/Fonts/SFNSRounded.ttf"
def font(size, weight):
    f = ImageFont.truetype(F, size)
    try: f.set_variation_by_axes([weight])
    except Exception: pass
    return f
im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
d = ImageDraw.Draw(im)
big, small = font(92, 600), font(34, 500)
word, track = "TESSERA", 38
widths = [d.textlength(ch, font=big) for ch in word]
x = (W - (sum(widths) + track * (len(word) - 1))) / 2
for ch, wd in zip(word, widths):
    d.text((x, H * 0.775), ch, font=big, fill=(250, 244, 236, 255)); x += wd + track
t = "See what Claude is doing. At a glance."; w = d.textlength(t, font=small)
d.text(((W - w) / 2, H * 0.845), t, font=small, fill=(255, 205, 120, 255))
im.save("title.png")

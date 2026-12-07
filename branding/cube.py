"""Tessera mark as a cube of lights: a solid cube, every face a lit dance floor, turning slowly.

    uv run --with numpy --with pillow python cube.py

Red, green and warm amber tiles alternate with squares of black glass; the colours step from tile to tile.
One loop is a quarter turn, and the cube looks the same after a quarter turn, so it spins for ever without a seam.

Writes cube-frames/, tessera-cube-4x.gif, tessera-cube.png (still + wordmark), tessera-cube-mark.png,
and "Tessera cube.minitoo" for Tessera's library.
"""
import os, io, struct, math
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
TAU = 2 * math.pi
N, MS = 48, 80
FLOOR = np.array([(1.0, 0.09, 0.05), (0.06, 0.95, 0.30), (1.0, 0.80, 0.44)])     # dance-floor red, green, warm amber
T = 5                                                                              # tiles along each edge
ELEVATION = math.radians(27)


def smooth(e0, e1, x):
    t = min(1.0, max(0.0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)


def frame(w, h, t, scale=1.0, cy=0.0):
    phi = math.radians(45) + (TAU / 4) * t                       # a quarter turn per loop
    cp, sp, ce, se = math.cos(phi), math.sin(phi), math.cos(ELEVATION), math.sin(ELEVATION)

    def view(p):                                                 # spin about the vertical, then tip toward the camera
        x, y, z = p[..., 0], p[..., 1], p[..., 2]
        x, z = x * cp + z * sp, -x * sp + z * cp
        y, z = y * ce - z * se, y * se + z * ce
        return np.stack([x, y, z], -1)

    def flat(p):
        k = 8.5 / (8.5 - p[..., 2:3])
        s = min(w, h) * 0.262 * scale
        return np.concatenate([w / 2 + p[..., 0:1] * k * s, h / 2 + h * cy / 2 + h * 0.02 - p[..., 1:2] * k * s], -1)

    faces = []                                                   # (normal, u, v, is_top)
    for k in range(4):
        a = k * TAU / 4
        faces.append((np.array([math.sin(a), 0, math.cos(a)]), np.array([math.cos(a), 0, -math.sin(a)]), np.array([0, 1.0, 0]), False))
    faces.append((np.array([0, 1.0, 0]), np.array([1.0, 0, 0]), np.array([0, 0, -1.0]), True))

    step = t * 6; k0 = int(math.floor(step)); f = smooth(0.66, 1.0, step - k0)
    img = Image.new("RGB", (w, h), (0, 0, 0)); d = ImageDraw.Draw(img)
    lw = max(1, round(min(w, h) / 300))
    for n, u, v, top in faces:
        facing = view(n)[2]
        if facing <= 0.02:
            continue
        shade = 1.0 if top else 0.50 + 0.50 * facing

        def quad(a0, a1, b0, b1):
            pts = np.array([n + u * a + v * b for a, b in ((a0, b0), (a1, b0), (a1, b1), (a0, b1))])
            return [tuple(p) for p in flat(view(pts))]
        d.polygon(quad(-1, 1, -1, 1), fill=(7, 7, 10))                                  # the body: black glass
        for a in range(T):
            for b in range(T):
                a0, a1 = -1 + 2 * (a + 0.085) / T, -1 + 2 * (a + 0.915) / T
                b0, b1 = -1 + 2 * (b + 0.085) / T, -1 + 2 * (b + 0.915) / T
                if (a + b) % 2:
                    g = int(18 * shade)
                    d.polygon(quad(a0, a1, b0, b1), fill=(g, g, g + 3))                 # a black square, just catching light
                    continue
                idx = (max(abs(a - T // 2), abs(b - T // 2)) if top else a + 2 * b) + k0
                col = FLOOR[idx % 3] * (1 - f) + FLOOR[(idx + 1) % 3] * f
                pulse = 0.86 + 0.14 * math.sin(TAU * (2 * t) + a * 1.1 + b * 1.9 + (2.0 if top else 0))
                c = col * shade * pulse
                d.polygon(quad(a0, a1, b0, b1), fill=tuple(int(255 * min(1, x)) for x in c))
                m = 0.24                                                                # a hotter heart in each light
                ai0, ai1 = a0 + (a1 - a0) * m, a1 - (a1 - a0) * m
                bi0, bi1 = b0 + (b1 - b0) * m, b1 - (b1 - b0) * m
                hot = c * 0.78 + 0.22 * shade
                d.polygon(quad(ai0, ai1, bi0, bi1), fill=tuple(int(255 * min(1, x)) for x in hot))
        edge = tuple(int(255 * x * (0.30 + 0.25 * shade)) for x in (1.0, 0.84, 0.60))   # a thin line of light on each edge
        d.line(quad(-1, 1, -1, 1) + [quad(-1, 1, -1, 1)[0]], fill=edge, width=lw)
    return img


def glow(img):
    a = np.asarray(img).astype(float) / 255
    out = a.copy(); w = img.width
    for radius, amount in ((w / 150, 0.45), (w / 42, 0.40), (w / 13, 0.30)):
        out += np.asarray(img.filter(ImageFilter.GaussianBlur(radius))).astype(float) / 255 * amount
    out = 1 - np.exp(-out * 1.3)
    return Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8))


def main():
    os.makedirs(os.path.join(HERE, "cube-frames"), exist_ok=True)
    SS = 8
    small = []
    for f in range(N):
        im = glow(frame(160 * SS, 128 * SS, f / N)).resize((160, 128), Image.LANCZOS)
        im.save(os.path.join(HERE, "cube-frames", f"cube_{f:02d}.png")); small.append(im)
    big = [s.resize((640, 512), Image.NEAREST) for s in small]
    big[0].save(os.path.join(HERE, "tessera-cube-4x.gif"), save_all=True, append_images=big[1:], duration=MS, loop=0)
    blob = bytearray([0x23, N, (MS >> 8) & 0xFF, MS & 0xFF, 0x08, 0x0A])
    for im in small:
        b = io.BytesIO(); im.save(b, "JPEG", quality=84, subsampling=0)
        blob += b"\x01" + struct.pack(">I", b.tell()) + b.getvalue()
    open(os.path.join(HERE, "Tessera cube.minitoo"), "wb").write(blob)
    S = 2048
    glow(frame(S, S, 0.0, scale=0.80)).resize((1024, 1024), Image.LANCZOS).save(os.path.join(HERE, "tessera-cube-mark.png"))
    hero = glow(frame(S, S, 0.0, scale=0.60, cy=-0.20))
    d = ImageDraw.Draw(hero)
    font = ImageFont.truetype("/System/Library/Fonts/SFNSRounded.ttf", 150)
    try: font.set_variation_by_axes([600])
    except Exception: pass
    word, track = "TESSERA", 62
    widths = [d.textlength(ch, font=font) for ch in word]
    x = (S - (sum(widths) + track * (len(word) - 1))) / 2
    for ch, wd in zip(word, widths):
        d.text((x, S * 0.795), ch, font=font, fill=(250, 244, 236)); x += wd + track
    hero.resize((1024, 1024), Image.LANCZOS).save(os.path.join(HERE, "tessera-cube.png"))
    sheet = Image.new("RGB", (640 * 4, 512))
    for n, f in enumerate((0, 12, 24, 36)):
        sheet.paste(big[f], (n * 640, 0))
    sheet.resize((1280, 256), Image.LANCZOS).save(os.path.join(HERE, "cube-sheet.png"))
    print("blob", len(blob) // 1024, "KB")


main()

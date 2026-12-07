"""Tessera mark, second take: a ribbon of light folding through space, drawn as a mosaic of small square tiles.

    uv run --with numpy --with pillow python flow.py

Blue running to white where the sheet folds over itself, dissolving into loose tiles at the edges, a few amber sparks.
Writes flow-frames/, tessera-flow-4x.gif, tessera-flow.png (brand still), tessera-flow-wordmark.png,
and "Tessera flow.minitoo" for Tessera's library.
"""
import os, io, struct, math
import numpy as np
from PIL import Image, ImageFilter, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
TAU = 2 * math.pi
N, MS = 60, 80
RNG = np.random.default_rng(7)
SAMPLES = 2_600_000
S_ = RNG.random(SAMPLES); W_ = RNG.random(SAMPLES) * 2 - 1; J_ = RNG.normal(0, 1, SAMPLES)
J2_ = RNG.normal(0, 1, SAMPLES); K_ = RNG.random(SAMPLES)

#          twist  phase  width  shear  weight  turns per loop
RIBBONS = [(1.35, 0.00, 1.00, 1.10, 1.00, -2),
           (0.85, 0.37, 0.78, -1.60, 0.70, -1),
           (2.10, 0.71, 0.46, 0.60, 0.45, -3)]


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


# The creature's forms, one per colour. Between them it morphs continuously, and it turns a full circle per loop.
#   angle: which way it heads   curl: how many turns its spine winds   tight: <1 winds tighter at the tail (a spiral)
#   wave: S-bend   length / width: size   twist, lobes, shear: how the sheet folds over itself
FORMS = [dict(angle=38, curl=0.0, tight=1.0, wave=0.35, length=2.75, width=0.92, twist=1.0, lobes=1.1, shear=1.0),    # blue: a broad ribbon
         dict(angle=150, curl=1.60, tight=0.55, wave=0.0, length=4.6, width=0.58, twist=0.8, lobes=0.6, shear=1.3),   # green: a spiral shell
         dict(angle=270, curl=1.0, tight=1.0, wave=0.0, length=3.5, width=0.70, twist=2.2, lobes=2.0, shear=0.7),     # pink: a ring, an eye
         dict(angle=385, curl=0.0, tight=1.0, wave=1.35, length=3.4, width=0.72, twist=1.8, lobes=1.6, shear=1.2)]    # orange: a serpent


def form(t):
    p = (t % 1.0) * 4
    i = int(p) % 4; f = p - int(p)
    f = f * f * (3 - 2 * f)
    a, b = FORMS[i], dict(FORMS[(i + 1) % 4])
    if i == 3:
        b["angle"] += 360                                   # carry on round rather than spinning back
    return {k: a[k] * (1 - f) + b[k] * f for k in a}


def density(cols, rows, t, xspan, yspan):
    """How much of the folded sheet lands in each tile."""
    F = form(t)
    st = np.linspace(0, 1, 700)
    head = math.radians(F["angle"]) + TAU * F["curl"] * (st ** F["tight"] - 0.5) + F["wave"] * np.sin(TAU * st)
    sx = np.cumsum(np.cos(head)) / len(st) * F["length"]; sy = np.cumsum(np.sin(head)) / len(st) * F["length"]
    wgt = 0.3 + st                                           # centre it on its heavier end
    sx -= (sx * wgt).sum() / wgt.sum(); sy -= (sy * wgt).sum() / wgt.sum()
    fit = min(1.0, 0.82 * xspan / (np.abs(sx).max() + 1e-6), 0.80 * yspan / (np.abs(sy).max() + 1e-6))
    sx *= fit; sy *= fit
    s, w = S_, W_
    px, py = np.interp(s, st, sx), np.interp(s, st, sy)
    nx, ny = np.interp(s, st, -np.sin(head)), np.interp(s, st, np.cos(head))
    grid = np.zeros((rows, cols))
    for twist, phase, wscale, shear, weight, turns in RIBBONS:
        width = F["width"] * wscale * (0.10 + 0.90 * smooth(0.0, 0.26, s)) * (0.58 + 0.42 * np.sin(TAU * (F["lobes"] * s + phase)) ** 2) * np.sqrt(np.clip((1.03 - s) / 0.10, 0, 1))
        theta = TAU * (twist * F["twist"] * s + phase + turns * t)
        off = width * w * np.cos(theta + shear * F["shear"] * w)
        stray = np.where(K_ < 0.03, 0.10, 0.004)                       # a few samples drift off as loose tiles
        x = px + nx * off + J_ * stray
        y = py + ny * off + J2_ * stray
        glow = weight * (0.22 + 0.78 * s ** 1.4)                       # brightest at the head
        gx = ((x + xspan) / (2 * xspan) * cols).astype(int)
        gy = ((yspan - y) / (2 * yspan) * rows).astype(int)
        ok = (gx >= 0) & (gx < cols) & (gy >= 0) & (gy < rows)
        np.add.at(grid, (gy[ok], gx[ok]), glow[ok])
    return grid * (cols * rows) / SAMPLES


# Mixed around the colour wheel, never through grey: each colour holds, then turns quickly into the next.
HUES = [0.61, 0.33, -0.09, 0.065, -0.39]          # blue, neon green, pink, orange, and round to blue
SATS = [0.98, 0.90, 0.88, 0.98, 0.98]


def band(p):
    p = np.mod(p, 1.0) * 4
    i = np.floor(p).astype(int); f = p - i
    f = np.clip((f - 0.35) / 0.65, 0, 1); f = f * f * (3 - 2 * f)          # hold, then mutate
    hues, sats = np.array(HUES), np.array(SATS)
    h = np.mod(hues[i] * (1 - f) + hues[i + 1] * f, 1.0)
    sat = sats[i] * (1 - f) + sats[i + 1] * f
    k = np.mod(h[..., None] * 6 + np.array([5.0, 3.0, 1.0]), 6)
    return 1 - sat[..., None] * np.clip(np.minimum(k, 4 - k), 0, 1)


def tiles(cols, rows, t, xspan, yspan, noise, sparks):
    g = density(cols, rows, t, xspan, yspan)
    ref = np.percentile(g[g > 0], 99.3) if (g > 0).any() else 1
    b = np.clip(g / ref, 0, 1) ** 0.62                                  # flat sheet stays deep, folds burn
    # thin regions break up into loose tiles instead of fading smoothly
    lit = b > (0.05 + 0.30 * noise ** 1.5)
    b = np.where(lit, np.maximum(b, 0.16) * (0.88 + 0.12 * noise), 0)
    # the whole form is one colour at a time, and that colour mutates as it flows: blue first, then the others
    hue = band(np.full((rows, cols), t))
    shade = np.interp(b, [0, 0.16, 0.55, 0.80, 1.0], [0, 0.20, 0.85, 1.0, 1.0])[..., None]
    white = np.interp(b, [0, 0.62, 0.86, 1.0], [0, 0.0, 0.55, 0.95])[..., None]
    rgb = hue * shade * (1 - white) + white * (b > 0)[..., None]
    for (r, c, ph) in sparks:                                            # white sparks, twinkling
        if 0.14 < b[r, c] < 0.70:
            k = 0.35 + 0.65 * max(0.0, math.sin(TAU * (t * 2 + ph)))
            rgb[r, c] = rgb[r, c] * (1 - k) + k
    return rgb


def paint(rgb, cell, gap):
    """Each tile as a square with a dark gap around it."""
    rows, cols, _ = rgb.shape
    img = np.zeros((rows * cell, cols * cell, 3))
    t = cell - gap
    for dy in range(t):
        for dx in range(t):
            img[gap // 2 + dy::cell, gap // 2 + dx::cell] = rgb
    return img


def bloom(img, amount=1.0):
    h, w, _ = img.shape
    out = img.copy()
    for radius, k in ((w / 220, 0.35), (w / 60, 0.30), (w / 18, 0.22)):
        blur = np.asarray(Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(radius))) / 255
        out += blur * k * amount
    return Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8))


def main():
    os.makedirs(os.path.join(HERE, "flow-frames"), exist_ok=True)
    # --- on the MiniToo: 80 x 64 tiles, each 2 x 2 of its pixels
    cols, rows = 80, 64
    noise = RNG.random((rows, cols))
    sparks = [(int(RNG.integers(6, rows - 6)), int(RNG.integers(8, cols - 8)), float(RNG.random())) for _ in range(46)]
    frames = []
    for f in range(N):
        rgb = tiles(cols, rows, f / N, 1.25, 1.0, noise, sparks)
        im = Image.fromarray((np.clip(paint(rgb, 2, 0), 0, 1) * 255).astype(np.uint8))
        im.save(os.path.join(HERE, "flow-frames", f"flow_{f:02d}.png"))
        frames.append(im)
    big = [bloom(paint(tiles(cols, rows, f / N, 1.25, 1.0, noise, sparks), 8, 2), 0.8) for f in range(N)]
    big[0].save(os.path.join(HERE, "tessera-flow-4x.gif"), save_all=True, append_images=big[1:], duration=MS, loop=0)
    big[0].save(os.path.join(HERE, "tessera-flow-on-screen.png"))
    blob = bytearray([0x23, N, (MS >> 8) & 0xFF, MS & 0xFF, 0x08, 0x0A])
    for im in frames:
        b = io.BytesIO(); im.save(b, "JPEG", quality=76, subsampling=0)
        blob += b"\x01" + struct.pack(">I", b.tell()) + b.getvalue()
    open(os.path.join(HERE, "Tessera flow.minitoo"), "wb").write(blob)

    # --- brand still: 112 x 112 tiles with gaps, as in a mosaic
    g = 112
    noise2 = RNG.random((g, g))
    sparks2 = [(int(RNG.integers(8, g - 8)), int(RNG.integers(8, g - 8)), float(RNG.random())) for _ in range(70)]
    still = bloom(paint(tiles(g, g, 0.0, 1.12, 1.12, noise2, sparks2), 18, 4), 1.0).resize((1008, 1008), Image.LANCZOS)
    canvas = Image.new("RGB", (1024, 1024)); canvas.paste(still, (8, 8)); canvas.save(os.path.join(HERE, "tessera-flow.png"))
    word = Image.new("RGB", (1024, 1024)); word.paste(still.resize((820, 820), Image.LANCZOS), (102, 20))
    d = ImageDraw.Draw(word)
    font = ImageFont.truetype("/System/Library/Fonts/SFNSRounded.ttf", 74)
    try: font.set_variation_by_axes([600])
    except Exception: pass
    text, track = "TESSERA", 31
    widths = [d.textlength(ch, font=font) for ch in text]
    x = (1024 - (sum(widths) + track * (len(text) - 1))) / 2
    for ch, wd in zip(text, widths):
        d.text((x, 880), ch, font=font, fill=(240, 246, 255)); x += wd + track
    word.save(os.path.join(HERE, "tessera-flow-wordmark.png"))
    print("blob", len(blob) // 1024, "KB")


main()

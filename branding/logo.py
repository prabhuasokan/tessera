"""The Tessera mark: a reactor built from mosaic tiles, iridescent, on black.

    uv run --with numpy --with pillow python logo.py

Writes: frames/logo_NN.png (160x128, the MiniToo's screen), tessera-logo.gif (preview, 4x),
        tessera-logo.png (1024 brand still with the wordmark), tessera-mark.png (1024, mark only),
        Tessera logo.minitoo (the animation in the MiniToo's own format, for Tessera's library).
"""
import os, io, struct, math
import numpy as np
from PIL import Image, ImageFilter, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
TAU = 2 * math.pi
N = 24                      # frames in the loop
MS = 70                     # per frame on the MiniToo


def palette(h):
    """Thin-film colours: cyan -> electric blue -> violet -> hot magenta -> a flash of amber, and round again."""
    h = h[..., None]
    a = np.array([0.56, 0.42, 0.78]); b = np.array([0.46, 0.44, 0.30]); d = np.array([0.02, 0.36, 0.62])
    return np.clip(a + b * np.cos(TAU * (h + d)), 0, 1)


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


FLOOR = np.array([(1.0, 0.09, 0.05), (0.06, 0.95, 0.30), (1.0, 0.80, 0.44)])     # dance-floor red, green, warm amber


def mark(w, h, t, scale=1.0, cy=0.0, style="iris"):
    """One frame as float RGB (before glow). t runs 0..1 around the loop."""
    ys, xs = np.mgrid[0:h, 0:w]
    u = (xs + 0.5 - w / 2) / (min(w, h) / 2) / scale
    v = -((ys + 0.5 - h / 2) / (min(w, h) / 2) - cy) / scale
    px = 1.0 / (min(w, h) / 2) / scale                 # one pixel, for clean edges
    r = np.hypot(u, v); th = np.arctan2(v, u)
    img = np.zeros((h, w, 3))

    # faint haze so the black has depth
    haze = np.broadcast_to(np.array([1.0, 0.25, 0.12]), r.shape + (3,)) if style == "floor" else palette(0.62 + 0 * r)
    img += haze * (0.05 * np.exp(-(r / 0.75) ** 2))[..., None]

    # --- the tiles: a 5x5 mosaic turned 45 degrees, corners removed, so it reads as a round core
    pitch, half, rad = 0.238, 0.098, 0.026
    c, s = math.cos(math.pi / 4), math.sin(math.pi / 4)
    gx, gy = (u * c + v * s) / pitch, (-u * s + v * c) / pitch
    i, j = np.round(gx), np.round(gy)
    lx, ly = (gx - i) * pitch, (gy - j) * pitch
    k = np.maximum(np.abs(i), np.abs(j))
    keep = (k <= 2) & ~((np.abs(i) == 2) & (np.abs(j) == 2))
    if style == "floor":
        keep = k <= 2                                    # the whole 5 x 5 square of tiles, no rounding off
    qx, qy = np.abs(lx) - (half - rad), np.abs(ly) - (half - rad)
    sd = np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - rad
    inside = smooth(px, -px, sd) * keep
    # where each tile sits around the core (its centre, back in screen space)
    tcx, tcy = (i * c - j * s) * pitch, (i * s + j * c) * pitch
    tth = np.arctan2(tcy, tcx); tr = np.hypot(tcx, tcy)
    # brightness: the core burns, the inner ring breathes, a pulse of energy runs round the outer ring
    chase = np.maximum(0, np.cos(tth - TAU * t)) ** 3
    chase2 = np.maximum(0, np.cos(tth - TAU * t + math.pi)) ** 6
    level = np.where(k == 0, 1.9 + 0.35 * math.sin(2 * TAU * t),
            np.where(k == 1, 0.95 + 0.22 * np.sin(TAU * (2 * t) + 2 * tth),
                     0.20 + 1.05 * chase + 0.55 * chase2))
    # glassy tile: a soft sheen across each one and a bright edge, like light catching a mosaic piece
    sheen = 0.62 + 0.38 * smooth(-half, half, (lx - ly) * 0.72 + 0.03 * np.sin(TAU * t))
    edge = smooth(-0.020, -0.004, sd) * 0.9
    hue = tth / TAU + 0.55 * tr - t + 0.20 * (lx + ly) / half
    if style == "floor":
        # a lit dance floor: every other tile is black; the lit ones are red, green or amber, and the colours
        # step from tile to tile the way the floor changes
        step = t * 6; k0 = int(math.floor(step)); f = float(smooth(0.72, 1.0, step - k0))
        base = (np.floor((i - j) / 2) + 2 * np.floor((i + j) / 2))
        ia = np.mod(base + k0, 3).astype(int); ib = np.mod(base + k0 + 1, 3).astype(int)
        col = FLOOR[ia] * (1 - f) + FLOOR[ib] * f
        lit = np.mod(i + j, 2) == 0
        level = np.where(lit, 1.0 + 0.16 * np.sin(TAU * (2 * t) + 1.7 * tth + 2.0 * tr), 0.035)
        col = np.where(lit[..., None], col, np.array([0.55, 0.55, 0.60]))        # unlit tiles: black glass, just visible
    else:
        col = palette(hue)
        white = np.clip(1.15 - 0.55 * k, 0, 1)[..., None]      # hotter towards the centre
        col = col * (1 - 0.72 * white) + 0.72 * white
    img += col * (inside * level * (sheen + edge))[..., None]

    if style == "floor":
        return img                                       # no ring: the tiles alone are the mark
    # --- the housing: four arcs turning one way, a ring of fine ticks turning the other
    a1 = np.mod(np.degrees(th) + 90 * t + 10, 90)
    arc = smooth(0.030, 0.030 - 2 * px, np.abs(r - 0.815)) * smooth(0, 2, a1) * smooth(68, 66, a1)
    quad = np.mod(np.floor((np.degrees(th) + 90 * t + 10) / 90), 3).astype(int)
    arc_col = FLOOR[quad] if style == "floor" else palette(th / TAU + 0.30 - t)
    img += arc_col * (arc * (0.75 + 0.35 * np.cos(th * 2 + TAU * t)))[..., None]
    a2 = np.mod(np.degrees(th) - 15 * t, 15)
    tick = smooth(0.011, 0.011 - 2 * px, np.abs(r - 0.925)) * smooth(0, 1, a2) * smooth(6.5, 5.5, a2)
    img += (FLOOR[2] if style == "floor" else palette(th / TAU + 0.05 + t)) * (tick * 0.55)[..., None]
    thin = smooth(1.5 * px, 0.5 * px, np.abs(r - 0.715))
    img += (FLOOR[0] if style == "floor" else palette(th / TAU + 0.5 - t)) * (thin * 0.30)[..., None]
    return img


def finish(img, glow=1.0):
    """Bloom and a gentle roll-off so the hot parts stay coloured instead of clipping."""
    h, w, _ = img.shape
    base = Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8))
    out = img.copy()
    for radius, amount in ((w / 110, 0.55), (w / 32, 0.50), (w / 11, 0.38)):
        blur = np.asarray(Image.fromarray((np.clip(img / 2, 0, 1) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(radius))) / 255 * 2
        out += blur * amount * glow
    out = 1 - np.exp(-out * 1.25)
    return Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8))


def main():
    os.makedirs(os.path.join(HERE, "frames"), exist_ok=True)
    SS = 6
    small = []
    for f in range(N):
        big = finish(mark(160 * SS, 128 * SS, f / N, scale=0.97))
        im = big.resize((160, 128), Image.LANCZOS)
        im.save(os.path.join(HERE, "frames", f"logo_{f:02d}.png"))
        small.append(im)
    small[0].resize((640, 512), Image.NEAREST).save(os.path.join(HERE, "tessera-logo-on-screen.png"))
    small[0].save(os.path.join(HERE, "tessera-logo.gif"), save_all=True, append_images=small[1:], duration=MS, loop=0)
    big_gif = [s.resize((640, 512), Image.NEAREST) for s in small]
    big_gif[0].save(os.path.join(HERE, "tessera-logo-4x.gif"), save_all=True, append_images=big_gif[1:], duration=MS, loop=0)

    # the MiniToo's animation format: 23 <frames> <ms, big-endian> 08 0a, then per frame 01 <length, 4 bytes BE> <JPEG>
    blob = bytearray([0x23, N, (MS >> 8) & 0xFF, MS & 0xFF, 0x08, 0x0A])
    for im in small:
        b = io.BytesIO(); im.save(b, "JPEG", quality=88, subsampling=0)
        blob += b"\x01" + struct.pack(">I", b.tell()) + b.getvalue()
    open(os.path.join(HERE, "Tessera logo.minitoo"), "wb").write(blob)

    # brand stills
    S = 2048
    finish(mark(S, S, 0.0, scale=0.86)).resize((1024, 1024), Image.LANCZOS).save(os.path.join(HERE, "tessera-mark.png"))
    hero = finish(mark(S, S, 0.0, scale=0.62, cy=-0.20)).convert("RGB")
    d = ImageDraw.Draw(hero)
    font = ImageFont.truetype("/System/Library/Fonts/SFNSRounded.ttf", 150)
    try:
        font.set_variation_by_axes([600])
    except Exception:
        pass
    word, track = "TESSERA", 62
    widths = [d.textlength(ch, font=font) for ch in word]
    x = (S - (sum(widths) + track * (len(word) - 1))) / 2
    for ch, wd in zip(word, widths):
        d.text((x, S * 0.795), ch, font=font, fill=(244, 244, 250))
        x += wd + track
    hero.resize((1024, 1024), Image.LANCZOS).save(os.path.join(HERE, "tessera-logo.png"))
    print("blob", len(blob) // 1024, "KB")

    # ---- the official mark: the same reactor in dance-floor colours
    os.makedirs(os.path.join(HERE, "floor-frames"), exist_ok=True)
    small = []
    for f in range(N):
        im = finish(mark(160 * SS, 128 * SS, f / N, scale=1.22, style="floor")).resize((160, 128), Image.LANCZOS)
        im.save(os.path.join(HERE, "floor-frames", f"floor_{f:02d}.png")); small.append(im)
    big_gif = [s.resize((640, 512), Image.NEAREST) for s in small]
    big_gif[0].save(os.path.join(HERE, "tessera-floor-4x.gif"), save_all=True, append_images=big_gif[1:], duration=MS, loop=0)
    blob = bytearray([0x23, N, (MS >> 8) & 0xFF, MS & 0xFF, 0x08, 0x0A])
    for im in small:
        b = io.BytesIO(); im.save(b, "JPEG", quality=88, subsampling=0)
        blob += b"\x01" + struct.pack(">I", b.tell()) + b.getvalue()
    open(os.path.join(HERE, "Tessera floor.minitoo"), "wb").write(blob)
    finish(mark(S, S, 0.0, scale=1.12, style="floor")).resize((1024, 1024), Image.LANCZOS).save(os.path.join(HERE, "tessera-floor-mark.png"))
    hero = finish(mark(S, S, 0.0, scale=0.80, cy=-0.20, style="floor")).convert("RGB")
    d = ImageDraw.Draw(hero)
    x = (S - (sum(widths) + track * (len(word) - 1))) / 2
    for ch, wd in zip(word, widths):
        d.text((x, S * 0.795), ch, font=font, fill=(250, 244, 236))
        x += wd + track
    hero.resize((1024, 1024), Image.LANCZOS).save(os.path.join(HERE, "tessera-floor.png"))


main()

"""The cube for the teaser's ending: it speeds up as the camera pushes in.

    uv run --with numpy --with pillow python ending.py

Writes ./ending/lo_NNNN.png (160x128, what the MiniToo's own screen shows) and ./ending/hi_NNNN.png (a sharp copy
that takes over when the device falls away), one pair per film frame from START to the end.
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "logo"))
import cube
from PIL import Image

FPS, LAST = 24, 720
START = 25.6                      # seconds: when the cube appears on the screen
LOOP = 4.2                        # seconds per loop at normal speed


def smooth(e0, e1, x):
    t = min(1.0, max(0.0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)


def main():
    out = os.path.join(HERE, "ending"); os.makedirs(out, exist_ok=True)
    phase = 0.0
    for f in range(int(START * FPS) + 1, LAST + 1):
        t = (f - 1) / FPS
        speed = 1.0 + 4.6 * smooth(26.2, 28.8, t)              # up to about five and a half times as fast
        phase += speed / (LOOP * FPS)
        p = phase % 1.0
        cube.glow(cube.frame(1280, 1024, p)).resize((160, 128), Image.LANCZOS).save(os.path.join(out, f"lo_{f:04d}.png"))
        cube.glow(cube.frame(3200, 2560, p)).resize((1600, 1280), Image.LANCZOS).save(os.path.join(out, f"hi_{f:04d}.png"))
    print("ending frames", int(START * FPS) + 1, "to", LAST)


main()

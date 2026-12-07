"""The 30-second Tessera teaser, vertical (9:16): the MiniToo suspended in black.

It wakes on the shape-shifting mark, flips through status animations, turns to show the subwoofer working, comes
back for the rest, and ends by pushing in on the screen as the official mark lights up.

    blender -b -P teaser.py -- <engine: cycles|eevee> <first frame> <last frame> [step]

Frames land in ./out/f_0001.png … ; `encode.sh` adds the glow and title and makes the film.
"""
import bpy, math, os, sys, shutil, subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import minitoo
from minitoo import D, link, aim

FPS, SECONDS = 24, 32
WIDTH, HEIGHT = 1080, 1920
LAST = FPS * SECONDS
HOLD = 3                                   # film frames per animation frame (the real ones run at ~130 ms)

# what the screen shows, and when (seconds). Each change comes with a flick of the joystick.
# The shape-shifting mark plays one whole loop (4.8 s). Then every status gets the same 1.75 s.
SHOW = [(1.0, "logo"), (5.8, "thinking"), (7.55, "reading"), (9.3, "searching"), (11.05, "writing"),
        (18.6, "working"), (20.35, "remembering"), (22.1, "waiting"), (23.85, "done"), (25.6, "reactor")]
LOGO = os.path.join(HERE, "..", "logo", "flow-frames")          # the shape-shifting mark (60 frames at 80 ms)
ENDING = os.path.join(HERE, "ending")                            # the cube of lights, speeding up (from ending.py)
HANDOFF = 27.3                             # when the sharp cube takes over from the one on the screen
DARK = (27.2, 28.5)                        # the lights go down over this stretch, so the computer melts into the black
WOOFER = (13.9, 18.2)                       # the subwoofer works hard while the camera is behind it
BEAT = 0.5                                  # the subwoofer pulses twice a second


def screen_sequence():
    """Writes one small picture per film frame for the MiniToo's screen."""
    folder = os.path.join(HERE, "screen")
    shutil.rmtree(folder, ignore_errors=True); os.makedirs(folder)
    black = os.path.join(HERE, "frames", "_black.png")
    if not os.path.exists(black):
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-i", "color=black:s=160x128", "-frames:v", "1", black], check=True)
    for f in range(1, LAST + 1):
        t = (f - 1) / FPS
        state, since = None, 0
        for at, name in SHOW:
            if t >= at:
                state, since = name, at
        n = int((t - since) * FPS / HOLD)
        n = min(n, 9) if state == "done" else n % 10          # the tick draws itself once and stays
        src = black if state is None else os.path.join(HERE, "frames", f"{state}_{n:02d}.png")
        if state == "logo":
            src = os.path.join(LOGO, f"flow_{int((t - since) / 0.08) % 60:02d}.png")
        if state == "reactor":
            src = os.path.join(ENDING, f"lo_{f:04d}.png")
        shutil.copyfile(src, os.path.join(folder, f"scr_{f:04d}.png"))
    return os.path.join(folder, "scr_0001.png")


def spline(keys, t):
    """Smooth path through (time, value…) keys (Catmull-Rom), so the camera never jerks."""
    if t <= keys[0][0]:
        return keys[0][1:]
    if t >= keys[-1][0]:
        return keys[-1][1:]
    i = max(j for j in range(len(keys) - 1) if keys[j][0] <= t)
    p0, p1, p2, p3 = keys[max(i - 1, 0)], keys[i], keys[i + 1], keys[min(i + 2, len(keys) - 1)]
    u = (t - p1[0]) / (p2[0] - p1[0])
    out = []
    for k in range(1, len(p1)):
        m1 = (p2[k] - p0[k]) / (p2[0] - p0[0]) * (p2[0] - p1[0]) if p2[0] != p0[0] else 0
        m2 = (p3[k] - p1[k]) / (p3[0] - p1[0]) * (p2[0] - p1[0]) if p3[0] != p1[0] else 0
        h00, h10, h01, h11 = 2 * u**3 - 3 * u**2 + 1, u**3 - 2 * u**2 + u, -2 * u**3 + 3 * u**2, u**3 - u**2
        out.append(h00 * p1[k] + h10 * m1 + h01 * p2[k] + h11 * m2)
    return out


#        time  angle  dist  height  look-at x, y, z      (angle: 0 = straight on, 90 = its right side, 180 = behind)
CAMERA = [(0.0, 26, 5.6, 1.50, 0.0, 0.05, 0.50),      # drifts in from the dark while the mark shape-shifts
          (3.2, 24, 4.25, 1.36, 0.0, 0.05, 0.50),
          (5.8, 20, 3.75, 1.28, 0.0, 0.05, 0.50),     # settled as the first status appears
          (9.3, 2, 3.35, 1.10, 0.0, 0.00, 0.52),      # slow move across the front
          (12.5, -16, 3.3, 1.05, 0.0, -0.02, 0.52),
          (14.0, 62, 3.9, 1.10, 0.0, 0.10, 0.50),     # swings past its right side…
          (15.4, 140, 3.45, 1.15, 0.0, 0.26, 0.52),   # …to three-quarters behind: the subwoofer, lettering in view
          (17.4, 153, 3.15, 1.08, 0.0, 0.30, 0.52),   # holds there, creeping closer
          (18.3, 88, 4.15, 1.15, 0.0, 0.14, 0.50),
          (19.2, 22, 3.9, 1.22, 0.0, 0.04, 0.50),     # and back round to the front
          (23.85, -8, 3.4, 1.12, 0.0, 0.00, 0.52),
          (25.6, 0, 3.25, 0.98, 0.0, 0.02, 0.58),
          (27.4, 1, 2.00, 0.80, 0.0, 0.04, 0.63),     # pushes in on the screen…
          (28.6, 0, 1.36, 0.74, 0.0, 0.04, 0.66),     # …and simply keeps going
          (30.0, 0, 1.04, 0.72, 0.0, 0.04, 0.665),
          (32.0, 0, 0.95, 0.72, 0.0, 0.04, 0.665)]     # holds on the cube, barely drifting, before the fade


def ramp(t, a, b):
    return max(0.0, min(1.0, (t - a) / (b - a)))


def animate(root):
    sc = bpy.context.scene
    sc.render.fps = FPS; sc.frame_start = 1; sc.frame_end = LAST
    cam = link(bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera")))
    cam.data.lens = 45; cam.data.sensor_width = 36
    sc.camera = cam
    stick, rad = bpy.data.objects["Stick"], bpy.data.objects["Radiator"]
    rest_y = rad.location.y
    flicks = [at for at, name in SHOW if name not in ("logo", "done", "reactor")]
    lamps = [(l, l.energy) for l in bpy.data.lights]
    glass = bpy.data.materials["ScreenLit"].node_tree.nodes["Principled BSDF"].inputs["Emission Strength"]
    glass_full = glass.default_value
    for f in range(1, LAST + 1):
        t = (f - 1) / FPS
        # the device drifts very slightly, as if weightless
        calm = 1 - ramp(t, 24.6, 26.6)                       # it comes to rest for the final push-in
        root.location = (0, 0, 0.028 * calm * math.sin(2 * math.pi * t / 5.0))
        root.rotation_euler = (D(1.2) * calm * math.sin(2 * math.pi * t / 6.3), 0, D(2.2) * calm * math.sin(2 * math.pi * t / 7.7))
        root.keyframe_insert("location", frame=f); root.keyframe_insert("rotation_euler", frame=f)
        # camera
        a, r, h, tx, ty, tz = spline(CAMERA, t)
        cam.location = (tx + r * math.sin(D(a)), ty - r * math.cos(D(a)), h)
        aim(cam, (tx, ty, tz))
        cam.keyframe_insert("location", frame=f); cam.keyframe_insert("rotation_euler", frame=f)
        # The ending: nothing falls or cuts. The camera simply keeps going in, the lights go down, and the computer
        # is lost in the dark, until all that is left to look at is the cube.
        k = 1 - ramp(t, DARK[0], DARK[1]); k = k * k * (3 - 2 * k)
        for lamp, full in lamps:
            lamp.energy = full * k
            lamp.keyframe_insert("energy", frame=f)
        glass.default_value = glass_full * (1 - ramp(t, HANDOFF, HANDOFF + 0.4))     # the sharp copy has taken over by then
        glass.keyframe_insert("default_value", frame=f)
        # joystick: a quick flick to the right with each change of picture, then it springs back
        lean = 0.0
        for at in flicks:
            d = t - at + 0.10                      # the flick leads the change by a few frames
            if 0 <= d < 0.5:
                lean = max(lean, math.sin(min(d / 0.10, 1) * math.pi / 2) * math.exp(-max(d - 0.10, 0) * 9) * math.cos(max(d - 0.10, 0) * 16))
        stick.rotation_euler = (0, D(24) * lean, 0)
        stick.keyframe_insert("rotation_euler", frame=f)
        # subwoofer: a kick on every beat, hardest while the camera is behind
        beat = (t % BEAT)
        strength = 0.006 + 0.046 * ramp(t, WOOFER[0], WOOFER[0] + 0.7) * (1 - ramp(t, WOOFER[1] - 0.7, WOOFER[1]))
        if t < 1.0:
            strength = 0
        rad.location.y = rest_y + strength * math.exp(-beat * 5.5) * math.cos(beat * 2 * math.pi * 5)
        rad.keyframe_insert("location", frame=f)


def cube_card():
    """A sharp copy of the cube, exactly where the MiniToo's screen is. It takes over at the hand-off, so the cube
    stays crisp as the camera closes in and the computer around it fades into the dark."""
    from mathutils import Matrix
    scr = bpy.data.objects["Screen"]
    bpy.context.view_layer.update()
    me = scr.data.copy()
    card = link(bpy.data.objects.new("CubeCard", me))
    card.matrix_world = scr.matrix_world @ Matrix.Translation((0, -0.004, 0))
    m = bpy.data.materials.new("CubeCardLit")
    if not m.node_tree or "Principled BSDF" not in m.node_tree.nodes:
        m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (0, 0, 0, 1); b.inputs["Roughness"].default_value = 1.0
    try:
        b.inputs["Specular IOR Level"].default_value = 0.0
    except Exception:
        pass
    tex = m.node_tree.nodes.new("ShaderNodeTexImage")
    first = int(HANDOFF * FPS) + 1
    tex.image = bpy.data.images.load(os.path.join(ENDING, f"hi_{first:04d}.png"))
    tex.image.source = "SEQUENCE"
    tex.image_user.frame_start = first; tex.image_user.frame_offset = first - 1
    tex.image_user.frame_duration = LAST - first + 1; tex.image_user.use_auto_refresh = True
    m.node_tree.links.new(tex.outputs["Color"], b.inputs["Emission Color"])
    b.inputs["Emission Strength"].default_value = 2.2
    me.materials.clear(); me.materials.append(m)
    for flag in ("visible_diffuse", "visible_glossy", "visible_transmission"):     # it shows, but lights nothing around it
        try:
            setattr(card, flag, False)
        except Exception:
            pass
    card.hide_render = True; card.keyframe_insert("hide_render", frame=first - 1)
    card.hide_render = False; card.keyframe_insert("hide_render", frame=first)


def shine():
    """Glossier plastic with a clear coat, so the lights draw bright lines along its edges."""
    for name, rough, coat in (("Shell", 0.30, 0.7), ("ShellShade", 0.38, 0.4), ("Key", 0.30, 0.7), ("Orange", 0.24, 0.9),
                              ("Pale", 0.3, 0.5), ("Slate", 0.3, 0.5)):
        b = bpy.data.materials[name].node_tree.nodes["Principled BSDF"]
        b.inputs["Roughness"].default_value = rough
        try:
            b.inputs["Coat Weight"].default_value = coat
            b.inputs["Coat Roughness"].default_value = 0.08
        except Exception:
            pass
    bpy.data.materials["Shell"].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.60, 0.55, 0.47, 1)
    bpy.data.materials["ScreenLit"].node_tree.nodes["Principled BSDF"].inputs["Emission Strength"].default_value = 2.2
    # the SUBWOOFER lettering is moulded in the same plastic on the real thing; a darker shade here so it reads on film
    emboss = minitoo.material("Emboss", (0.20, 0.18, 0.155), 0.45)
    ob = bpy.data.objects["WooferText"]
    ob.data.materials.clear(); ob.data.materials.append(emboss)
    ob.data.extrude = 0.004


def void():
    """Nothing but black around it; light comes from a few big soft panels out of frame."""
    sc = bpy.context.scene
    w = bpy.data.worlds.new("Void"); sc.world = w
    try:
        w.use_nodes = True
    except Exception:
        pass
    bg = w.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0, 0, 0, 1); bg.inputs[1].default_value = 0.0

    def panel(name, loc, size, watts, color, target=(0, 0.1, 0.45)):
        l = bpy.data.lights.new(name, "AREA"); l.shape = "RECTANGLE"; l.size = size[0]; l.size_y = size[1]
        l.energy = watts; l.color = color
        ob = link(bpy.data.objects.new(name, l)); ob.location = loc
        aim(ob, target)
    panel("Key", (-2.4, -3.2, 3.4), (3.0, 2.0), 110, (1.0, 0.96, 0.90))
    panel("FrontLow", (1.2, -3.6, -0.8), (3.0, 1.0), 22, (0.75, 0.85, 1.0))
    panel("RimMint", (3.4, 1.6, 1.6), (0.7, 3.4), 300, (0.50, 1.0, 0.82))          # tall strips: long clean highlights
    panel("RimViolet", (-3.4, 1.9, 1.9), (0.7, 3.4), 320, (0.68, 0.50, 1.0))
    panel("BackKey", (-0.8, 3.8, 2.4), (2.6, 1.6), 46, (1.0, 0.93, 0.86), (0, 0.4, 0.5))
    panel("Top", (0, 0.2, 4.2), (3.5, 3.5), 26, (0.9, 0.93, 1.0))


def setup(engine):
    sc = bpy.context.scene
    minitoo.render_setup(WIDTH, HEIGHT, 48)
    if engine == "eevee":
        for name in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT"):
            try:
                sc.render.engine = name; break
            except Exception:
                continue
        try:
            sc.eevee.use_raytracing = True
            sc.eevee.taa_render_samples = 48
        except Exception as e:
            print("eevee options:", e)
    sc.render.film_transparent = False
    sc.render.image_settings.file_format = "PNG"
    sc.render.filepath = os.path.join(HERE, "out", "f_")


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    engine = args[0] if args else "cycles"
    first = int(args[1]) if len(args) > 1 else 1
    last = int(args[2]) if len(args) > 2 else LAST
    step = int(args[3]) if len(args) > 3 else 1
    bpy.ops.wm.read_factory_settings(use_empty=True)
    seq = screen_sequence()
    root = minitoo.build(seq)
    img = bpy.data.materials["ScreenLit"].node_tree.nodes["ScreenImage"]
    img.image.source = "SEQUENCE"
    img.image_user.frame_start = 1; img.image_user.frame_offset = 0; img.image_user.frame_duration = LAST
    img.image_user.use_auto_refresh = True
    cube_card(); shine(); void(); setup(engine); animate(root)
    sc = bpy.context.scene
    sc.frame_start, sc.frame_end, sc.frame_step = first, last, step
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "teaser.blend"))
    bpy.ops.render.render(animation=True)

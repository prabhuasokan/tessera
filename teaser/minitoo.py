"""Builds a 3D model of the Divoom MiniToo in Blender and renders preview stills.

    blender -b -P minitoo.py -- <output folder> [view ...]      views: hero front back side keys

The model is in rough "device widths": the MiniToo is 1.0 wide. +Z is up, the front faces -Y.
Everything is built from code so the animation step can import `build()` and keyframe the named parts:
"Monitor" (tilt), "Screen" (its image), "Radiator" (the subwoofer pad), "Stick" (the joystick).
"""
import bpy, bmesh, math, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
FONT_DIR = "/System/Library/Fonts/Supplemental/"
D = math.radians


# ---------------------------------------------------------------- helpers

def material(name, color, rough=0.5, metallic=0.0, emit=None, strength=0.0):
    m = bpy.data.materials.new(name)
    if not m.node_tree or "Principled BSDF" not in m.node_tree.nodes:
        m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metallic
    if emit:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = strength
    return m


def link(ob, parent=None):
    bpy.context.scene.collection.objects.link(ob)
    if parent:
        ob.parent = parent
    return ob


def finish(ob, bevel=0.01, segments=3):
    """Rounded edges and clean shading."""
    for p in ob.data.polygons:
        p.use_smooth = True
    if bevel > 0:
        m = ob.modifiers.new("Bevel", "BEVEL")
        m.width = bevel
        m.segments = segments
        m.limit_method = "ANGLE"
        m.angle_limit = D(35)
    try:
        w = ob.modifiers.new("Normals", "WEIGHTED_NORMAL")
        w.keep_sharp = True
    except Exception:
        pass
    return ob


def mesh_object(name, verts, faces, mat, parent=None, loc=(0, 0, 0), rot=(0, 0, 0)):
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    bm = bmesh.new(); bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me)
    ob.location = loc; ob.rotation_euler = rot
    if mat:
        me.materials.append(mat)
    return link(ob, parent)


def box(name, size, loc, mat, bevel=0.008, parent=None, rot=(0, 0, 0)):
    sx, sy, sz = (s / 2 for s in size)
    v = [(x, y, z) for x in (-sx, sx) for y in (-sy, sy) for z in (-sz, sz)]
    f = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    return finish(mesh_object(name, v, f, mat, parent, loc, rot), bevel)


def prism_yz(name, profile, half_width, mat, bevel=0.02, parent=None, loc=(0, 0, 0)):
    """A side-view outline (y, z) pushed out to both sides along X."""
    n = len(profile)
    v = [(-half_width, y, z) for y, z in profile] + [(half_width, y, z) for y, z in profile]
    f = [tuple(range(n)), tuple(range(2 * n - 1, n - 1, -1))]
    f += [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    return finish(mesh_object(name, v, f, mat, parent, loc), bevel)


def stadium(name, w, h, depth, mat, bevel=0.006, parent=None, loc=(0, 0, 0), steps=24):
    """A pill outline in the XZ plane, `depth` thick along Y."""
    r = h / 2; cx = w / 2 - r
    ring = []
    for i in range(steps + 1):
        a = -math.pi / 2 + math.pi * i / steps
        ring.append((cx + r * math.cos(a), r * math.sin(a)))
    for i in range(steps + 1):
        a = math.pi / 2 + math.pi * i / steps
        ring.append((-cx + r * math.cos(a), r * math.sin(a)))
    n = len(ring)
    v = [(x, -depth / 2, z) for x, z in ring] + [(x, depth / 2, z) for x, z in ring]
    f = [tuple(range(n)), tuple(range(2 * n - 1, n - 1, -1))]
    f += [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    return finish(mesh_object(name, v, f, mat, parent, loc), bevel)


def cylinder(name, r, h, loc, mat, bevel=0.006, parent=None, rot=(0, 0, 0), steps=64):
    v = [(r * math.cos(2 * math.pi * i / steps), r * math.sin(2 * math.pi * i / steps), z) for z in (-h / 2, h / 2) for i in range(steps)]
    f = [tuple(range(steps)), tuple(range(2 * steps - 1, steps - 1, -1))]
    f += [(i, (i + 1) % steps, steps + (i + 1) % steps, steps + i) for i in range(steps)]
    return finish(mesh_object(name, v, f, mat, parent, loc, rot), bevel)


def ring(name, r, thick, loc, mat, parent=None, rot=(0, 0, 0)):
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_circle(bm, segments=48, radius=r)
    bm.to_mesh(me); bm.free()
    cu = bpy.data.objects.new(name, me)
    # simpler and robust: a thin tube made from two cylinders is overkill; use a torus primitive
    bpy.data.objects.remove(cu); bpy.data.meshes.remove(me)
    bpy.ops.mesh.primitive_torus_add(major_radius=r, minor_radius=thick, major_segments=64, minor_segments=12, location=(0, 0, 0))
    ob = bpy.context.active_object
    ob.name = name
    for c in list(ob.users_collection):
        c.objects.unlink(ob)
    ob.location = loc; ob.rotation_euler = rot
    ob.data.materials.append(mat)
    for p in ob.data.polygons:
        p.use_smooth = True
    return link(ob, parent)


_fonts = {}


def font(file):
    if file not in _fonts:
        try:
            _fonts[file] = bpy.data.fonts.load(FONT_DIR + file)
        except Exception:
            _fonts[file] = None
    return _fonts[file]


def text(name, body, size, loc, rot, mat, parent=None, file="DIN Condensed Bold.ttf", extrude=0.0015, spacing=1.0, squash=1.0):
    cu = bpy.data.curves.new(name, "FONT")
    cu.body = body; cu.size = size; cu.extrude = extrude
    cu.align_x = "CENTER"; cu.align_y = "CENTER"
    cu.space_character = spacing
    f = font(file)
    if f:
        cu.font = f
    cu.materials.append(mat)
    ob = bpy.data.objects.new(name, cu)
    ob.location = loc; ob.rotation_euler = rot
    ob.scale = (squash, 1, 1)
    return link(ob, parent)


def cut(target, cutter):
    m = target.modifiers.new("Cut", "BOOLEAN")
    m.operation = "DIFFERENCE"; m.object = cutter
    try:
        m.solver = "EXACT"
    except Exception:
        pass
    # the cut has to come before the rounding
    names = [x.name for x in target.modifiers]
    with bpy.context.temp_override(object=target):
        bpy.ops.object.modifier_move_to_index(modifier=m.name, index=0)
    cutter.hide_render = True
    cutter.display_type = "WIRE"
    cutter.hide_viewport = False
    return m


def empty(name, loc=(0, 0, 0), rot=(0, 0, 0), parent=None):
    ob = bpy.data.objects.new(name, None)
    ob.location = loc; ob.rotation_euler = rot
    ob.empty_display_size = 0.1
    return link(ob, parent)


# ---------------------------------------------------------------- the MiniToo

def build(screen_image=None):
    M = {
        "shell": material("Shell", (0.74, 0.70, 0.63), 0.52),
        "shell2": material("ShellShade", (0.62, 0.585, 0.53), 0.6),
        "key": material("Key", (0.70, 0.675, 0.62), 0.5),
        "orange": material("Orange", (0.93, 0.21, 0.10), 0.42),
        "slate": material("Slate", (0.20, 0.21, 0.24), 0.5),
        "ink": material("Ink", (0.16, 0.16, 0.18), 0.6),
        "pale": material("Pale", (0.86, 0.84, 0.79), 0.5),
        "dark": material("Dark", (0.012, 0.012, 0.014), 0.7),
        "glass": material("Glass", (0.004, 0.004, 0.006), 0.07),
    }
    root = empty("MiniToo")
    FLAT, FRONT, BACK, TOP, LOW = -0.05, -0.50, 0.70, 0.23, 0.16     # where the base's slope starts / ends

    # ---- base: a slab whose front third slopes down under the keys
    prism_yz("Base", [(BACK, 0), (BACK, TOP), (FLAT, TOP), (FRONT, LOW), (FRONT, 0)], 0.5, M["shell"], 0.022, root)
    box("Neck", (0.74, 0.60, 0.09), (0, 0.31, TOP + 0.035), M["shell2"], 0.012, root)
    text("FrontText", "• RETRO PC-STYLE BLUETOOTH SPEAKER •", 0.042, (0, FRONT - 0.001, 0.075), (D(90), 0, 0), M["ink"], root,
         spacing=1.08)
    # right side: "1976 PIXEL ART" with its hazard stripe
    text("Side1976", "1976", 0.085, (0.5008, 0.275, 0.115), (D(90), 0, D(90)), M["orange"], root)
    box("SideLabel", (0.004, 0.235, 0.070), (0.5005, 0.455, 0.116), M["orange"], 0.0, root)
    text("SidePixel", "PIXEL ART", 0.058, (0.5032, 0.455, 0.113), (D(90), 0, D(90)), M["shell"], root, spacing=1.05)
    for i in range(22):
        box(f"Hatch{i}", (0.003, 0.009, 0.026), (0.5008, 0.225 + i * 0.0165, 0.052), M["orange"], 0.0, root, rot=(D(-32), 0, 0))
    box("SideRule", (0.003, 0.012, 0.085), (0.5008, 0.60, 0.108), M["orange"], 0.0, root)
    box("SideRule2", (0.003, 0.012, 0.085), (0.5008, 0.622, 0.108), M["orange"], 0.0, root)
    # back: the USB-C socket
    stadium("USB", 0.105, 0.036, 0.01, M["dark"], 0.0, root, (-0.20, BACK + 0.001, 0.105))

    # ---- keys and joystick, laid out flat and then tipped onto the slope
    slope = math.atan2(TOP - LOW, FLAT - FRONT)
    deck = empty("Deck", (0, (FLAT + FRONT) / 2, (TOP + LOW) / 2), (slope, 0, 0), root)
    box("KeyWell", (0.60, 0.33, 0.006), (-0.155, 0, 0.001), M["shell2"], 0.002, deck)
    cols, rows = (-0.345, -0.155, 0.035), (0.078, -0.078)
    for r, y in enumerate(rows):
        for c, x in enumerate(cols):
            power = (r == 0 and c == 0)
            box(f"Key{r}{c}", (0.172, 0.132, 0.036), (x, y, 0.02), M["orange"] if power else M["key"], 0.011, deck)
    z = 0.0388
    ring("PowerRing", 0.021, 0.0035, (cols[0], rows[0], z), M["pale"], deck)
    box("PowerBar", (0.006, 0.022, 0.004), (cols[0], rows[0], z), M["pale"], 0.0, deck)
    text("LMode", "MODE", 0.062, (cols[1], rows[0], z), (0, 0, 0), M["orange"], deck)
    text("LBack", "↩", 0.062, (cols[2], rows[0] + 0.004, z), (0, 0, 0), M["orange"], deck, file="Arial Unicode.ttf")
    box("LMinus", (0.05, 0.009, 0.004), (cols[0], rows[1], z), M["orange"], 0.0, deck)
    text("LPlay", "▶", 0.04, (cols[1] - 0.016, rows[1] + 0.002, z), (0, 0, 0), M["orange"], deck, file="Arial Unicode.ttf")
    box("LPause1", (0.007, 0.034, 0.004), (cols[1] + 0.012, rows[1], z), M["orange"], 0.0, deck)
    box("LPause2", (0.007, 0.034, 0.004), (cols[1] + 0.026, rows[1], z), M["orange"], 0.0, deck)
    box("LPlus1", (0.046, 0.009, 0.004), (cols[2], rows[1], z), M["orange"], 0.0, deck)
    box("LPlus2", (0.009, 0.046, 0.004), (cols[2], rows[1], z), M["orange"], 0.0, deck)
    # joystick
    jx = 0.305
    cylinder("StickWell", 0.142, 0.010, (jx, 0, 0.003), M["shell2"], 0.003, deck)
    cylinder("StickFloor", 0.112, 0.012, (jx, 0, 0.005), M["pale"], 0.003, deck)
    stick = empty("Stick", (jx, 0, 0.008), parent=deck)
    cylinder("StickCollar", 0.058, 0.02, (0, 0, 0.012), M["orange"], 0.006, stick)
    cylinder("StickPost", 0.04, 0.085, (0, 0, 0.05), M["orange"], 0.004, stick)
    cylinder("StickCap", 0.08, 0.042, (0, 0, 0.105), M["orange"], 0.014, stick)
    ring("StickRing1", 0.052, 0.003, (0, 0, 0.1265), M["orange"], stick)
    ring("StickRing2", 0.028, 0.003, (0, 0, 0.1265), M["orange"], stick)
    # orange corner marks around the controls
    for sx in (-1, 1):
        for sy in (-1, 1):
            cx, cy = sx * 0.462, sy * 0.178
            box(f"MarkA{sx}{sy}", (0.055, 0.006, 0.003), (cx - sx * 0.0245, cy, 0.0015), M["orange"], 0.0, deck)
            box(f"MarkB{sx}{sy}", (0.006, 0.055, 0.003), (cx, cy - sy * 0.0245, 0.0015), M["orange"], 0.0, deck)

    # ---- monitor: built with its front-bottom edge at the origin, then leaned back a little
    mon = empty("Monitor", (0, FLAT + 0.02, TOP + 0.06), (D(-5), 0, 0), root)
    H, DEPTH, HW = 0.76, 0.70, 0.46
    shell = prism_yz("MonitorShell", [(0, 0), (0, H), (0.30, H), (DEPTH, 0.57), (DEPTH, 0.06), (DEPTH - 0.10, 0)], HW, M["shell"], 0.022, mon)
    panel = box("CutPanel", (0.80, 0.14, 0.535), (0, -0.05, 0.445), None, 0.0, mon)     # the recessed face
    cut(shell, panel)
    glassCut = box("CutGlass", (0.70, 0.14, 0.49), (0, -0.03, 0.445), None, 0.0, mon)    # the deeper screen opening
    cut(shell, glassCut)
    box("Glass", (0.70, 0.01, 0.49), (0, 0.036, 0.445), M["glass"], 0.002, mon)
    # the lit picture (160 x 128 pixels)
    sw, sh = 0.575, 0.46
    scr_mat = bpy.data.materials.new("ScreenLit")
    if not scr_mat.node_tree or "Principled BSDF" not in scr_mat.node_tree.nodes:
        scr_mat.use_nodes = True
    nt = scr_mat.node_tree
    b = nt.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (0, 0, 0, 1); b.inputs["Roughness"].default_value = 0.12
    tex = nt.nodes.new("ShaderNodeTexImage"); tex.name = "ScreenImage"; tex.interpolation = "Closest"
    if screen_image:
        tex.image = bpy.data.images.load(screen_image)
    nt.links.new(tex.outputs["Color"], b.inputs["Emission Color"])
    b.inputs["Emission Strength"].default_value = 1.6
    v = [(-sw / 2, 0, -sh / 2), (sw / 2, 0, -sh / 2), (sw / 2, 0, sh / 2), (-sw / 2, 0, sh / 2)]
    scr = mesh_object("Screen", v, [(0, 1, 2, 3)], scr_mat, mon, (0, 0.0305, 0.445))
    uv = scr.data.uv_layers.new(name="UV")
    for loop, co in zip(scr.data.loops, [(0, 0), (1, 0), (1, 1), (0, 1)]):
        uv.data[loop.index].uv = co
    for p in scr.data.polygons:                         # make sure it faces the viewer
        if p.normal.y > 0:
            p.flip()
    # the strip under the screen
    box("Badge", (0.275, 0.006, 0.066), (-0.235, -0.002, 0.092), M["slate"], 0.002, mon)
    text("BadgeText", "MINITOO", 0.05, (-0.235, -0.0055, 0.091), (D(90), 0, 0), M["pale"], mon, file="DIN Alternate Bold.ttf", spacing=1.25, squash=1.25)
    box("Divoom", (0.25, 0.05, 0.115), (0.265, -0.012, 0.118), M["orange"], 0.008, mon)
    text("DivoomText", "Divoom", 0.092, (0.265, -0.0375, 0.116), (D(90), 0, 0), M["orange"], mon, extrude=0.004, squash=0.92)
    # vents on the sloping back of the top
    vent = math.atan2(0.57 - H, DEPTH - 0.30)
    for i in range(17):
        box(f"Vent{i}", (0.021, 0.36, 0.012), (-0.40 + i * 0.05, (0.30 + DEPTH) / 2 + 0.005, (H + 0.57) / 2 - 0.002), M["dark"], 0.0, mon, rot=(vent, 0, 0))
    # the subwoofer: a passive radiator in an oval opening on the back
    opening = stadium("CutWoofer", 0.56, 0.27, 0.12, None, 0.0, mon, (0, DEPTH, 0.315))
    cut(shell, opening)
    stadium("WooferCavity", 0.60, 0.31, 0.01, M["dark"], 0.0, mon, (0, DEPTH - 0.055, 0.315))
    rad = empty("Radiator", (0, DEPTH - 0.02, 0.315), parent=mon)
    stadium("RadiatorPad", 0.485, 0.20, 0.03, M["shell"], 0.012, rad)
    stadium("RadiatorInset", 0.44, 0.158, 0.004, M["shell2"], 0.0, rad, (0, 0.0145, 0))
    stadium("RadiatorFace", 0.425, 0.143, 0.004, M["shell"], 0.0, rad, (0, 0.0155, 0))
    text("WooferText", "SUBWOOFER", 0.062, (0, 0.0182, 0), (D(90), 0, D(180)), M["shell2"], rad, file="DIN Alternate Bold.ttf", extrude=0.003, spacing=1.15, squash=1.15)
    return root


# ---------------------------------------------------------------- stage, lights, camera

def stage():
    sc = bpy.context.scene
    floor_m = material("Floor", (0.016, 0.014, 0.022), 0.32)
    box("Floor", (60, 60, 0.02), (0, 0, -0.012), floor_m, 0.0)
    w = bpy.data.worlds.new("World"); sc.world = w
    try:
        w.use_nodes = True
    except Exception:
        pass
    bg = w.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0.010, 0.008, 0.016, 1); bg.inputs[1].default_value = 1.0

    def area(name, loc, size, watts, color, target=(0, 0.1, 0.45)):
        l = bpy.data.lights.new(name, "AREA"); l.size = size; l.energy = watts; l.color = color
        ob = link(bpy.data.objects.new(name, l)); ob.location = loc
        aim(ob, target)
        return ob
    area("Key", (-2.2, -3.0, 3.6), 3.2, 230, (1.0, 0.95, 0.88))
    area("FillMint", (3.2, -1.8, 1.3), 2.5, 60, (0.55, 1.0, 0.84))
    area("RimViolet", (2.0, 3.2, 2.6), 2.5, 230, (0.66, 0.50, 1.0))
    area("RimWarm", (-3.0, 2.4, 1.6), 2.0, 110, (1.0, 0.62, 0.42))
    area("Top", (0, 0.2, 4.5), 4.0, 60, (0.9, 0.92, 1.0))


def aim(ob, target):
    from mathutils import Vector
    d = Vector(target) - Vector(ob.location)
    ob.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()


VIEWS = {
    "hero": ((1.9, -3.1, 1.45), (0, 0.02, 0.47), 62),
    "front": ((0.0, -4.2, 0.85), (0, 0.0, 0.50), 62),
    "back": ((-2.0, 3.4, 1.35), (0, 0.15, 0.47), 62),
    "side": ((4.3, 0.12, 0.62), (0, 0.10, 0.47), 62),
    "keys": ((0.75, -1.55, 1.25), (0.08, -0.22, 0.26), 62),
}


def camera(view):
    loc, target, lens = VIEWS[view]
    cam = bpy.data.objects.get("Camera")
    if not cam:
        cam = link(bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera")))
        bpy.context.scene.camera = cam
    cam.data.lens = lens
    cam.location = loc
    aim(cam, target)
    return cam


def render_setup(w=1600, h=1200, samples=96):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
        prefs.compute_device_type = "METAL"
        prefs.get_devices()
        for d in prefs.devices:
            d.use = True
        sc.cycles.device = "GPU"
    except Exception as e:
        print("GPU not set:", e)
    sc.cycles.samples = samples
    sc.cycles.use_denoising = True
    sc.render.resolution_x = w; sc.render.resolution_y = h
    sc.render.image_settings.file_format = "PNG"
    try:
        sc.view_settings.view_transform = "AgX"
        sc.view_settings.look = "AgX - Medium High Contrast"
    except Exception:
        pass


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = args[0] if args else os.path.join(HERE, "renders")
    views = args[1:] or list(VIEWS)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    build(os.path.join(HERE, "frames", "working_06.png"))
    stage()
    render_setup()
    os.makedirs(out, exist_ok=True)
    for v in views:
        camera(v)
        bpy.context.scene.render.filepath = os.path.join(out, f"model_{v}.png")
        bpy.ops.render.render(write_still=True)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "minitoo.blend"))

"""Models a board and renders it with Cycles. Needs the pinned `bpy` in requirements.txt; see README.md.

  python render.py <board> <top|under> --out DIR [--width 1536] [--samples 256] [--layer all]
"""
import argparse, json, math, pathlib, sys
import numpy as np
import bpy, bmesh
from mathutils import Matrix, Vector

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import paint, shape
from boards import BOARDS
from shape import (belt, box, ease, frame, inset, lathe, loft, moved, plate, rounded, slab, tube)

UNIT = .01   # Blender units per millimeter.
DROP = 57    # From the underside of the deck to the axle.
MOUNT = 32   # From the axle to the middle of the truck's bolts, toward the end of the board.
WHEEL = 50           # Width.
MOTOR = 59, 27, (12, 76)  # Distance from the axle, radius, and span across the board.
VIEWS = {'top': (30, 41), 'under': (25, 54)}  # How far the camera is turned and raised, in degrees.
DISTANCE = 52
PULLEY_AT = 93  # Middle of the big pulley from the board's center line.


# ---------- Materials ----------

class Nodes:
    """Short names for building a shader."""

    def __init__(self, name):
        self.material = bpy.data.materials.new(name)
        self.tree = self.material.node_tree
        self.tree.nodes.clear()

    def add(self, kind, inputs=None, **props):
        node = self.tree.nodes.new(kind)
        for key, value in props.items():
            setattr(node, key, value)
        for key, value in (inputs or {}).items():
            self.set(node.inputs[key], value)
        return node

    def set(self, socket, value):
        if hasattr(value, 'is_output'):
            self.tree.links.new(value, socket)
        elif socket.type == 'RGBA' and len(value) == 3:
            socket.default_value = (*value, 1)
        else:
            socket.default_value = value

    def math(self, op, a, b=0.0):
        return self.add('ShaderNodeMath', {0: a, 1: b}, operation=op).outputs[0]

    def noise(self, scale, detail=2.0, vector=None):
        node = self.add('ShaderNodeTexNoise', {'Scale': scale, 'Detail': detail})
        self.set(node.inputs['Vector'], vector or self.place('Object'))
        return node.outputs[0]

    def place(self, output='Object'):
        return self.add('ShaderNodeTexCoord').outputs[output]

    def bump(self, height, strength, distance, normal=None):
        node = self.add('ShaderNodeBump', {'Height': height, 'Strength': strength, 'Distance': distance * UNIT})
        if normal:
            self.set(node.inputs['Normal'], normal)
        return node.outputs[0]

    def round_edges(self, radius):
        return self.add('ShaderNodeBevel', {'Radius': radius * UNIT}, samples=6).outputs[0]

    def finish(self, **inputs):
        shader = self.add('ShaderNodeBsdfPrincipled', {k.replace('_', ' ').title().replace('Ior', 'IOR'): v for k, v in inputs.items()})
        out = self.add('ShaderNodeOutputMaterial')
        self.tree.links.new(shader.outputs[0], out.inputs['Surface'])
        return self.material


def solid(name, color, roughness, metallic=0.0, grain=0.0, bevel=.7, coat=0.0, scale=60):
    n = Nodes(name)
    normal = n.round_edges(bevel) if bevel else None
    if grain:
        normal = n.bump(n.noise(scale), grain, .12, normal)
    rough = n.math('ADD', n.math('MULTIPLY', n.noise(4, 4), .12), roughness - .06)
    more = {'normal': normal} if normal else {}
    return n.finish(base_color=paint.rgb(color), roughness=rough, metallic=metallic, coat_weight=coat, coat_roughness=.12, **more)


def turned_metal(name, color, roughness=.26):
    """Machined metal: fine rings that stretch the highlights."""
    n = Nodes(name)
    return n.finish(base_color=paint.rgb(color), metallic=1.0, roughness=roughness, anisotropic=.5,
                    normal=n.bump(n.noise(90, 3), .12, .1, n.round_edges(.5)))


def urethane(name, color, gloss=True):
    n = Nodes(name)
    c = paint.rgb(color)
    cloud = n.add('ShaderNodeMix', {0: n.math('MULTIPLY', n.noise(1.4, 3), .22), 6: tuple(c), 7: tuple(c * .6)}, data_type='RGBA')
    return n.finish(base_color=cloud.outputs[2], roughness=n.math('ADD', n.math('MULTIPLY', n.noise(9, 4), .16), .3),
                    specular_ior_level=.5 if gloss else 0.0,
                    subsurface_weight=.35, subsurface_scale=.05, subsurface_radius=(1.0, .8, .6), ior=1.5,
                    normal=n.bump(n.noise(45, 2), .05, .1))


def picture(name, pixels, linear=True):
    """An image from an H x W x 3 array."""
    h, w = pixels.shape[:2]
    image = bpy.data.images.new(name, w, h, float_buffer=True, is_data=True)
    image.pixels.foreach_set(np.dstack([pixels, np.ones((h, w))]).astype(np.float32).ravel())
    image.pack()
    return image


def stripe_mask(spec, stripes):
    x, y = paint.grid(spec['length'], spec['width'])
    mask = np.zeros_like(x)
    for way, center, width in stripes:
        mask = np.maximum(mask, paint.lines(y if way == 'along' else x, [(center, width)]))
    groove = spec.get('groove')
    if groove and stripes is spec['cut']:
        loop = shape.deck_outline(groove['length'], groove['widths'], groove['ends']) + (groove['shift'], 0)
        mask = np.maximum(mask, paint.along(x, y, loop, 4.2))
    return mask


def beyond(spec, start, lean, side=1):
    """1 past a line that crosses the board, on the nose side or, with -1, on the tail side."""
    x, y = paint.grid(spec['length'], spec['width'])
    return paint.edge(-side * (x - start - lean * y))


def deck_paint(spec):
    size = spec['length'], spec['width']
    kind = spec['under']
    if kind == 'camo':
        return paint.camouflage(*size), .3
    if kind == 'bamboo':
        base = paint.bamboo(*size, '#DBA764', '#87552A')
    elif kind == 'maple':
        base = paint.veneer(*size, '#E0CBA6', '#A78557')
    elif kind == 'graphite':
        base = paint.veneer(*size, '#5A5C60', '#323336')
    elif kind == 'slate':
        base = paint.veneer(*size, '#647888', '#3B4A58')
    else:
        base = paint.veneer(*size, '#38393C', '#1D1E20')
    if 'block' in spec:
        start, lean, side, look = spec['block']
        other = paint.veneer(*size, '#E0CBA6', '#A78557') if look == 'maple' else paint.mix(np.broadcast_to(paint.rgb(look), base.shape), base, np.full(base.shape[:2], .12))
        base = paint.mix(base, other, beyond(spec, start, lean, side))
    return paint.mix(base, paint.rgb(spec['stripe']), stripe_mask(spec, spec['stripes']) * .94), .33


def deck_materials(spec):
    base, roughness = deck_paint(spec)
    under = Nodes('under')
    art = under.add('ShaderNodeTexImage', {'Vector': under.place('UV')}, image=picture('under', base), interpolation='Cubic')
    wood = 0 if spec['under'] == 'camo' else .06
    painted = under.finish(base_color=art.outputs[0], roughness=under.math('ADD', under.math('MULTIPLY', under.noise(3, 4), .1), roughness),
                           coat_weight=.35, coat_roughness=.2, normal=under.bump(art.outputs[0], wood, .1))

    ply = Nodes('ply')
    height = ply.add('ShaderNodeAttribute', attribute_name='height').outputs['Fac']
    ramp = ply.add('ShaderNodeValToRGB', {'Fac': height})
    ramp.color_ramp.interpolation = 'CONSTANT'
    a, b, c = (tuple(paint.rgb(v)) + (1,) for v in spec['ply'])
    core = tuple(paint.rgb(spec.get('ply_core', spec['ply'][1]))) + (1,)
    stops = [(0, a), (.22, b), (.33, a), (.48, core), (.6, c), (.76, b), (.84, c)]
    elements = ramp.color_ramp.elements
    elements[0].color, elements[1].position, elements[1].color = stops[0][1], stops[1][0], stops[1][1]
    for at, color in stops[2:]:
        elements.new(at).color = color
    stretch = ply.add('ShaderNodeMapping', {'Vector': ply.place('Object'), 'Scale': (3, 3, 60)}).outputs[0]
    layers = ply.add('ShaderNodeMix', {0: ply.math('MULTIPLY', ply.noise(6, 4, stretch), .3), 6: ramp.outputs[0], 7: tuple(b[:3])}, data_type='RGBA')
    side = ply.finish(base_color=layers.outputs[2], roughness=.36, coat_weight=.5, coat_roughness=.15)

    # Grit: coarse grains that catch the light one at a time, over a finer texture.
    bare = stripe_mask(spec, spec['cut'])
    start, lean, lift = spec.get('panel', (1e4, 0, 1))
    panel = beyond(spec, start, lean)
    grip = Nodes('grip')
    at = grip.place('Object')
    cells = grip.add('ShaderNodeTexVoronoi', {'Vector': at, 'Scale': 105.0})
    tone = grip.add('ShaderNodeSeparateColor', {0: cells.outputs['Color']})
    cut = grip.add('ShaderNodeTexImage', {'Vector': grip.place('UV')}, interpolation='Cubic',
                   image=picture('cut', np.dstack([bare, panel, bare])))
    marks = grip.add('ShaderNodeSeparateColor', {0: cut.outputs[0]})
    open_wood = marks.outputs[0]
    dark, light = (tuple(paint.rgb(spec['grip']) * k) for k in (.55, 1.45))
    grains = grip.add('ShaderNodeMix', {0: tone.outputs[0], 6: dark, 7: light}, data_type='RGBA')
    pale = grip.add('ShaderNodeMix', {0: tone.outputs[0], 6: tuple(np.multiply(dark, lift)), 7: tuple(np.multiply(light, lift))}, data_type='RGBA')
    grains = grip.add('ShaderNodeMix', {0: marks.outputs[1], 6: grains.outputs[2], 7: pale.outputs[2]}, data_type='RGBA')
    colored = grip.add('ShaderNodeMix', {0: open_wood, 6: grains.outputs[2], 7: tuple(paint.rgb(spec['cut_color']))}, data_type='RGBA')
    shine = grip.math('MULTIPLY', grip.math('GREATER_THAN', tone.outputs[1], .965), grip.math('SUBTRACT', 1.0, open_wood))
    rough = grip.math('SUBTRACT', .78, grip.math('MULTIPLY', grip.math('MAXIMUM', shine, open_wood), .46))
    level = grip.math('MULTIPLY', grip.math('ADD', grip.math('MULTIPLY', tone.outputs[2], .8), 1.4), grip.math('SUBTRACT', 1.0, open_wood))
    grit = grip.finish(base_color=colored.outputs[2], roughness=rough, normal=grip.bump(level, .55, .5),
                       specular_ior_level=.5, sheen_weight=.12, sheen_roughness=.5)
    return [painted, side, grit]


# ---------- Building ----------

class Model:
    def __init__(self, spec):
        self.spec = spec
        self.root = bpy.data.objects.new('board', None)
        bpy.context.scene.collection.objects.link(self.root)
        self.materials = {}
        self.layers = {}

    def material(self, name):
        if name not in self.materials:
            s = self.spec
            make = {
                'plastic': lambda: solid(name, '#37383B', .44, grain=.35, coat=.05, scale=95),
                'plastic-smooth': lambda: solid(name, '#26272A', .3, coat=.3),
                'rubber': lambda: solid(name, '#1D1E20', .62, grain=.2),
                'cast': lambda: solid(name, '#3B3C40', .4, grain=.18, bevel=0, coat=.25, scale=40),
                'can': lambda: solid(name, '#2B2C30', .4, metallic=.6, coat=.2) if s.get('stock') else turned_metal(name, '#6A6D73', .36),
                'plate': lambda: turned_metal(name, '#C3C6CA', .3) if s['metal'] else solid(name, '#3A3B3F', .36, coat=.3),
                'steel': lambda: turned_metal(name, '#B9BCC1', .24),
                'dark-steel': lambda: turned_metal(name, '#7E8187', .3),
                'belt': lambda: solid(name, '#18191A', .55, grain=.15, bevel=.3),
                'bushing': lambda: solid(name, s['bushing'], .4),
                'tire': lambda: urethane(name, s['tire']),
                'hub': lambda: solid(name, s['hub'], .38, coat=.25, bevel=.5),
                'sprocket': lambda: turned_metal(name, '#4A4C51' if s.get('stock') else '#C9CCD0', .32),
                'bolt': lambda: solid(name, '#17181A', .35, coat=.3) if s.get('stock') else self.material('dark-steel'),
                'button': lambda: solid(name, s['button'], .4, coat=.3) if 'button' in s else self.material('plastic-smooth'),
                'accent': lambda: solid(name, s['accent'], .4, bevel=0),
                'light': lambda: self.glow(name),
            }[name]
            self.materials[name] = make()
        return self.materials[name]

    def glow(self, name):
        n = Nodes(name)
        color = tuple(paint.rgb(self.spec['button'])) if 'button' in self.spec else (.75, 1.0, .97)
        return n.finish(base_color=(.8, .9, .9), emission_color=color, emission_strength=1.6, roughness=.3)

    def put(self, part, material, layer, angle=38, name='part'):
        verts, faces = part
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata((np.asarray(verts) * UNIT).tolist(), [], [tuple(int(i) for i in f) for f in faces], shade_flat=False)
        mesh.validate()
        self.outward(mesh)
        mesh.set_sharp_from_angle(angle=math.radians(angle))
        for m in material if isinstance(material, list) else [self.material(material)]:
            mesh.materials.append(m)
        item = bpy.data.objects.new(name, mesh)
        item.parent = self.root
        bpy.context.scene.collection.objects.link(item)
        self.layers.setdefault(layer, []).append(item)
        return item

    @staticmethod
    def outward(mesh):
        b = bmesh.new()
        b.from_mesh(mesh)
        bmesh.ops.recalc_face_normals(b, faces=b.faces)
        b.to_mesh(mesh)
        b.free()

    def bake(self, item, angle=38):
        """Applies an object's modifiers."""
        view = bpy.context.evaluated_depsgraph_get()
        mesh = bpy.data.meshes.new_from_object(item.evaluated_get(view))
        item.modifiers.clear()
        item.data = mesh
        mesh.polygons.foreach_set('use_smooth', [True] * len(mesh.polygons))
        mesh.set_sharp_from_angle(angle=math.radians(angle))
        return item

    def cast(self, parts, material, layer, size=.9, smooth=7, name='casting'):
        """Melts overlapping parts into one piece with soft joins, the way a casting looks."""
        verts, faces = [], []
        for v, f in parts:
            start = sum(len(q) for q in verts)
            verts.append(v)
            faces += [tuple(i + start for i in g) for g in f]
        item = self.put((np.vstack(verts), faces), material, layer, name=name)
        melt = item.modifiers.new('melt', 'REMESH')
        melt.mode, melt.voxel_size = 'VOXEL', size * UNIT
        soft = item.modifiers.new('soft', 'SMOOTH')
        soft.factor, soft.iterations = .5, smooth
        return self.bake(item, 180)

    def carve(self, item, cutters):
        """Cuts shapes out of a part. The solvers sometimes lose the whole part, so check and try the other one."""
        tools = [self.put(part, 'plastic', 'tools', name='tool') for part in cutters]
        whole, faces = item.data, len(item.data.polygons)
        for solver in ('EXACT', 'MANIFOLD'):
            for tool in tools:
                cut = item.modifiers.new('cut', 'BOOLEAN')
                cut.object, cut.operation, cut.solver = tool, 'DIFFERENCE', solver
            self.bake(item, 34)
            if len(item.data.polygons) > faces * .8:
                break
            print(f'{solver} left {len(item.data.polygons)} of {faces} faces of the {item.name}')
            item.data = whole
        else:
            raise SystemExit(f'Could not cut the {item.name}')
        for tool in self.layers.pop('tools', []):
            bpy.data.objects.remove(tool)
        return item


def hull(groups):
    """The tight skin around some points."""
    b = bmesh.new()
    for p in np.vstack(groups):
        b.verts.new(p)
    bmesh.ops.convex_hull(b, input=b.verts)
    for v in [v for v in b.verts if not v.link_faces]:
        b.verts.remove(v)
    b.verts.index_update()
    part = np.array([v.co for v in b.verts]), [tuple(v.index for v in f.verts) for f in b.faces]
    b.free()
    return part


def deck_height(spec, x, y):
    """How far the middle of the deck sits above the plane the trucks hang from."""
    x, y = np.asarray(x, float), np.asarray(y, float)
    z = spec['concave'] * (y / (spec['width'] / 2)) ** 2
    span = spec['axles'][1] + 20
    z = z + spec['camber'] * np.clip(1 - (x / span) ** 2, 0, 1) ** 1.4
    a, b, rise = spec['kick']
    z = z + rise * ease(-x, -a, -b) ** 1.15
    a, b, rise = spec['nose']
    return z + rise * ease(x, a, b) ** 1.2


def add_deck(m):
    s = m.spec
    outline = shape.deck_outline(s['length'], s['widths'], s['ends'])
    half = s['thick'] / 2
    rings, heights = [], []

    def ring(distance, h, lift=0.0):
        p = inset(outline, s['spine'], distance)
        z = deck_height(s, p[:, 0], p[:, 1]) + s['thick'] * (h - 1) + lift
        rings.append(np.column_stack([p, z]))
        heights.append(np.full(len(p), h))
    for f in np.linspace(-.999, -.1, 13):
        ring(f, 0)
    ring(5.2, 0)
    for t in np.linspace(-1, 1, 19):  # The rounded edge, from bottom to top.
        ring(4.6 * (1 - (1 - abs(t) ** 3) ** (1 / 2.2)) + .02, (t + 1) / 2)
    first_grip = len(rings)
    ring(5.4, 1)
    ring(5.7, 1, .7)
    ring(6.3, 1, .9)
    for f in np.linspace(-.1, -.999, 13):
        ring(f, 1, .9)
    where, faces = loft(rings)
    n = len(outline)
    # Close the seam down the middle: each point meets its mirror image.
    seams = [[(k + i, k + i + 1, k + n - i - 1, k + n - i) for i in range(1, n // 2 - 1)] for k in (0, (len(rings) - 1) * n)]
    item = m.put((where, faces + seams[0] + seams[1]), deck_materials(s), 'deck', angle=60, name='deck')
    mesh = item.data
    mesh.attributes.new('height', 'FLOAT', 'POINT').data.foreach_set('value', np.concatenate(heights))
    slots = np.repeat([0 if r < 14 else 1 if r < first_grip else 2 for r in range(len(rings) - 1)], n)
    slots = np.concatenate([slots, [0] * len(seams[0]), [2] * len(seams[1])])
    uv = mesh.uv_layers.new(name='flat')
    corner = np.empty(len(mesh.loops), int)
    mesh.loops.foreach_get('vertex_index', corner)
    flat = np.stack([where[:, 0] / s['length'] + .5, where[:, 1] / s['width'] + .5], 1)
    uv.data.foreach_set('uv', flat[corner].ravel())
    mesh.polygons.foreach_set('material_index', slots)
    mesh.update()


def bolt_head(radius, high=1.6):
    """A flat socket head, facing +Y."""
    r = radius
    return lathe(rounded([(0, high - 1.5), (r * .45, high - 1.5), (r * .52, high), (r * .86, high), (r, 0)], .35), 40)


def add_bolts(m, x):
    s = m.spec
    for dx in (-27, 27):
        for dy in (-20.5, 20.5):
            z = float(deck_height(s, x + dx, dy))
            m.put(frame((x + dx, dy, z + .7), (0, 0, 1))(bolt_head(4.6)), 'bolt', 'deck')


def socket(origin, axis, radius, tall):
    """A cap screw."""
    r = radius
    part = lathe(rounded([(0, tall - 2.2), (r * .5, tall - 2.2), (r * .55, tall), (r, tall), (r, 0), (0, 0)], .5), 36)
    return frame(origin, axis)(part)


def hexagon(origin, axis, across, tall):
    r = across / math.sqrt(3)
    part = lathe([(0, 0), (r, 0), (r, tall - .6), (r - .8, tall), (0, tall)], 6)
    return frame(origin, axis)(part)


def add_truck(m, axle_x, drive):
    """One truck. It hangs below the deck: its kingpin leans toward the end of the board and its axle sits inboard."""
    s = m.spec
    end = 1 if axle_x > 0 else -1
    x0 = axle_x + end * MOUNT
    top = float(deck_height(s, x0, 0)) - s['thick']

    def at(x, y, z):
        return np.array([x0 + end * x, y, top - z])

    def disc(center, axis, r, n=28):
        return frame(center, axis)(lathe([(r, -.01), (r, .01)], n))[0]

    def sphere(center, r):
        t = np.linspace(-1, 1, 7)
        return frame(center, (0, 1, 0))(lathe([(r * math.sqrt(max(1 - q * q, 0)), r * q) for q in t], 18))[0]

    down = np.array([0, 0, -1.0])
    lean = np.array([end * math.sin(math.radians(40)), 0, -math.cos(math.radians(40))])
    seat = at(-20, 0, 13)                      # Where the kingpin leaves the base.
    ring = seat + lean * 24                    # The middle of the hanger's ring.
    axle = np.array([axle_x, 0, top - DROP])
    pivot = at(-44, 0, 19)

    pad = slab(88, 60, 8, 4, .8)
    m.put((np.array([x0, 0, top + 1.5]) + pad[0] * (1, 1, -1), pad[1]), 'rubber', 'trucks')
    base = slab(84, 56, 7, 8, 2)
    base = np.array([x0, 0, top - 2.5]) + base[0] * (1, 1, -1), base[1]
    boss = hull([disc(seat - lean * 9, lean, 19), disc(seat + lean * 1.5, lean, 16)])
    cup = hull([disc(at(-36, 0, 7), down, 13), sphere(pivot + down * 1, 10)])
    m.cast([base, boss, cup, hull([disc(at(-20, 0, 6), down, 15), sphere(pivot, 7)])], 'cast', 'trucks', .8, 5, 'base')

    span = 84
    tube_part = lathe(rounded([(0, -span), (8.2, -span), (8.6, -60), (11, -30), (13, 0), (11, 30), (8.6, 60), (8.2, span), (0, span)], 3), 48)
    arm = hull([disc(ring - lean * 4, lean, 17), disc(ring + lean * 4, lean, 17)])
    web = hull([disc(ring, lean, 11), sphere(axle + (0, 20, 0), 9), sphere(axle - (0, 20, 0), 9)])
    nose = hull([sphere(axle, 11), sphere(pivot - down * -7, 5.5)])
    gusset = [hull([sphere(axle + (0, w * 48, 0), 6), sphere(ring + (0, w * 12, 0), 5)]) for w in (-1, 1)]
    m.cast([moved(tube_part, axle), arm, web, nose, *gusset], 'cast', 'trucks', .8, 7, 'hanger')

    for start, profile, material in (
            (1, [(0, 0), (15.5, 0), (15.5, 1.8), (0, 1.8)], 'dark-steel'),
            (3, [(0, 0), (14, 0), (15, 3), (15, 13), (14, 16), (0, 16)], 'bushing'),
            (29, [(0, 0), (15, 0), (15, 3), (12, 15), (0, 15)], 'bushing'),
            (44, [(0, 0), (13.5, 0), (13.5, 1.8), (0, 1.8)], 'dark-steel')):
        m.put(frame(seat + lean * start, lean)(lathe(rounded(profile, .8), 56)), material, 'trucks')
    m.put(hexagon(seat + lean * 45.8, lean, 14, 7), 'steel', 'trucks')
    m.put(frame(seat + lean * 52, lean)(lathe(rounded([(0, 0), (4.4, 0), (4.4, 5), (3.6, 6), (0, 6)], .3), 32)), 'steel', 'trucks')
    for dx in (-27, 27):
        for dy in (-20.5, 20.5):
            m.put(hexagon((x0 + dx, dy, top - 10.2), down, 8, 4), 'steel', 'trucks')
            m.put(frame((x0 + dx, dy, top - 14), down)(lathe([(0, 0), (2.3, 0), (2.3, 3), (0, 3)], 20)), 'steel', 'trucks')

    reach = s['track'] + 3
    inside = s['track'] - 18  # The rest of the rod belongs to the wheel, which covers it.
    m.put(moved(lathe([(0, -inside), (4, -inside), (4, inside), (0, inside)], 32), axle), 'steel', 'trucks')
    for side in (-1, 1):
        rod = lathe([(0, inside), (4, inside), (4, reach), (0, reach)], 32)
        m.put((rod[0] * (1, side, 1) + axle, rod[1]), 'steel', 'wheels')
    if drive:
        add_drive(m, axle, -end, top)
    for side in (-1, 1):
        add_wheel(m, axle, side, drive)
        if not drive:
            spacer = lathe(rounded([(0, 84), (8, 84), (8, s['track'] - 14), (0, s['track'] - 14)], .8), 40)
            m.put((spacer[0] * (1, side, 1) + axle, spacer[1]), 'steel', 'trucks')


def add_drive(m, axle, inboard, top):
    """Two motors that hang inboard of the axle, each turning its wheel through a belt."""
    away, radius, (y0, y1) = MOTOR
    motor = axle + np.array([inboard * away, 0, 1.5])
    here, there = (axle[0], axle[2]), (motor[0], motor[2])
    for side in (-1, 1):
        def flip(part):
            return part[0] * (1, side, 1), part[1]
        r = radius
        can = [(0, y0), (r - 8, y0), (r - 1.5, y0 + 5), (r, y0 + 8), (r, y0 + 14), (r - 1.3, y0 + 14.6), (r - 1.3, y0 + 17), (r, y0 + 17.6)]
        for k in range(5):  # Cooling rings.
            a = y0 + 22 + k * 5.2
            can += [(r, a), (r - 1.8, a + .4), (r - 1.8, a + 2), (r, a + 2.4)]
        can += [(r, y1 - 6), (r - 1.5, y1 - 5.4), (r - 1.5, y1), (0, y1)]
        m.put(flip(moved(lathe(rounded(can, .4, 3), 96), (motor[0], 0, motor[2]))), 'can', 'trucks', name='motor')
        m.put(flip(plate([(*here, 17), (*there, r + 1.5)], y1 - .5, y1 + 8)), 'plate', 'trucks', name='mount')
        clamp = lathe(rounded([(0, y1 - 16), (15.5, y1 - 16), (15.5, y1 + 2), (0, y1 + 2)], 1), 64)
        m.put(flip(moved(clamp, axle)), 'plate', 'trucks')
        m.put(socket(axle + (inboard * -2, side * (y1 - 8), -13.5), (0, 0, -1), 3.4, 4), 'steel', 'trucks')
        for k in range(4):
            a = math.radians(45 + 90 * k)
            spot = np.array([motor[0] + 15 * math.cos(a), side * (y1 + 8), motor[2] + 15 * math.sin(a)])
            m.put(socket(spot, (0, side, 0), 2.9, 2.6), 'steel', 'trucks')
        small = lathe(rounded([(0, y1 + 8), (12.5, y1 + 8), (12.5, y1 + 9.4), (9.5, y1 + 9.4), (9.5, y1 + 24.6), (12.5, y1 + 24.6), (12.5, y1 + 26), (7.5, y1 + 26), (7, y1 + 24.4), (0, y1 + 24.4)], .3), 48)
        m.put(flip(moved(small, (motor[0], 0, motor[2]))), 'steel', 'trucks')
        m.put(socket((motor[0], side * (y1 + 24.4), motor[2]), (0, side, 0), 4.6, 2.6), 'dark-steel', 'trucks')
        m.put(flip(belt([(*here, 31.2), (*there, 10)], y1 + 10, y1 + 24)), 'belt', 'trucks', name='belt')
        m.put(flip(moved(sprocket(y1 + 9, y1 + 25.4), axle)), 'sprocket', 'pulleys', name='sprocket')
        # Wires run flat along the deck to the controller.
        case = m.spec['cases'][0]['x'][0]
        for k in (0, 1, 2):
            y = side * (15 + k * 7.2)
            start = np.array([motor[0] + inboard * (radius - 10), y, motor[2] + 14])
            deck = float(deck_height(m.spec, case, y)) - m.spec['thick']
            stop = np.array([case + inboard * 14, y * 1.05, deck - 9])
            bend = (start + stop) / 2 + (0, 0, -4)
            m.put(tube([start, start + (inboard * 9, 0, 3), bend, stop], 2.9), 'rubber', 'trucks', name='wire')


def sprocket(y0, y1, teeth=68, radius=32.4):
    """The pulley on the wheel: a toothed drum between two thin flanges."""
    turn = np.linspace(0, 2 * math.pi, teeth * 8, endpoint=False)
    wave = np.clip(np.cos(turn * teeth) * 2.2, -1, 1) * .7

    def ring(r, y, toothed=False):
        rr = r + (wave if toothed else 0)
        return np.stack([rr * np.cos(turn), np.full(len(turn), y), rr * np.sin(turn)], 1)
    f = radius + 2.4
    rings = [ring(9, y0 + 3), ring(24, y0 + 3), ring(25.5, y0), ring(f, y0), ring(f, y0 + 1.2), ring(radius - 1, y0 + 1.21, True),
             ring(radius - 1, y1 - 1.21, True), ring(f, y1 - 1.2), ring(f, y1), ring(9, y1)]
    return loft(rings, cap=True)


def add_wheel(m, axle, side, drive):
    s = m.spec
    middle = s['track']
    big, w = s['wheel'] / 2, s.get('wide', WHEEL) / 2
    core = min(24.0, big * .56)

    def put(profile, material, segments=128, soft=0.0, ring=False):
        part = lathe(rounded(profile, soft) if soft else profile, segments, ring)
        m.put((part[0] * (1, side, 1) + axle + (0, side * middle, 0), part[1]), material, 'wheels', angle=50, name='wheel')

    def bearing():
        put([(0, w - 13), (6, w - 13), (6.2, w - 9.6), (9, w - 9.6), (9.2, w - 8.7), (11, w - 8.7), (11, w - 13), (0, w - 13.2)], 'steel', 72, .25)
        put([(0, w - 12), (6.1, w - 12), (6.1, w - 9.9), (9.1, w - 9.9), (9.1, w - 13), (0, w - 13)], 'rubber', 72)
        put([(0, w - 12), (5.6, w - 12), (5.6, w - 8.2), (0, w - 8.2)], 'steel', 48, .3)
        nut = np.array([0, side * (middle + w - 8.2), 0]) + axle
        m.put(hexagon(nut, (0, side, 0), 12.6, 6.4), 'bolt' if s.get('stock') else 'steel', 'wheels')
        m.put(frame(nut + (0, side * 6, 0), (0, side, 0))(lathe([(0, 0), (3.6, 0), (3.4, 2), (0, 2)], 28)), 'dark-steel', 'wheels')
    lip = 6.5
    face = [(core - 1, -w + 6), (core, -w + 6), (core + 2, -w + 5), (big - 13, -w + 2.2), (big - 12.2, -w + 2.8), (big - 11.4, -w + 2.1), (big - 6, -w)]
    tread = [(big - .5, -w + lip), (big, -w * .3), (big, w * .3), (big - .5, w - lip)]
    out = [(r, -y) for r, y in reversed(face)]
    corner = lambda y, d: [(big - lip * 1.0 + lip * math.sin(t) - .3, y * (w - lip * .9 + lip * .9 * math.cos(t))) for t in np.linspace(.2, 1.4, 8)][::d]
    put(face + corner(-1, 1) + tread + corner(1, -1) + out + [(core - 1, w - 6)], 'tire', 160, ring=True)
    if s.get('stock'):  # A printed ring near the edge, and a solid core.
        put([(big - 10.6, w - 2.4), (big - 10.6, w - 1.6), (big - 9.4, w - 1.15), (big - 9.4, w - 2.3)], 'accent', 128, ring=True)
        put([(core + .2, -w + 6.4), (core + .2, w - 6.4), (core - 1.6, w - 5.8), (13, w - 6.6), (11, w - 8), (11, w - 14), (0, w - 14), (0, -w + 12),
             (11, -w + 12), (13.4, -w + 8), (13.6, -w + 12), (core - 3.2, -w + 12), (core - 2.6, -w + 6)], 'hub', 96, .5, ring=True)
        bearing()
        return
    put([(big - 17, w - 3.0), (big - 17, w - 2.55), (big - 15.6, w - 2.25), (big - 15.6, w - 2.9)], 'accent', 128, ring=True)
    # The core: a rim, a dished web with six ribs, and a bearing seat.
    put([(core + .2, -w + 6.4), (core + .2, w - 6.4), (core - 2.6, w - 6.0), (core - 3.4, w - 12), (13.5, w - 13), (13.2, w - 8), (11, w - 8), (11, w - 14),
         (0, w - 14), (0, -w + 12), (11, -w + 12), (13.4, -w + 8), (13.6, -w + 12), (core - 3.2, -w + 12), (core - 2.6, -w + 6)], 'hub', 96, .5, ring=True)
    for k in range(6):
        a = math.radians(60 * k + 20)
        v, f = box((core - 14.4, 5, 3.2), ((core + 9.6) / 2, w - 10.6, 0))
        turn = np.array([[math.cos(a), 0, -math.sin(a)], [0, 1, 0], [math.sin(a), 0, math.cos(a)]])
        m.put(((v @ turn.T) * (1, side, 1) + axle + (0, side * middle, 0), f), 'hub', 'wheels')
    bearing()


def add_case(m, case):
    """A cover on the underside, shaped to the deck's curve."""
    s = m.spec
    x0, x1 = case['x']
    y0, y1 = case['y']
    high = case['high'] + s.get('case_extra', 0)
    outline = shape.case_outline(x0, x1, y0, y1, 40)
    spine = x0 + 46, x1 - 46

    def settle(v):
        """Lays a part whose z is its height above the deck onto the board."""
        v = np.asarray(v, float)
        z = deck_height(s, v[:, 0], np.clip(v[:, 1], -s['width'] / 2, s['width'] / 2)) - s['thick'] - v[:, 2]
        return np.column_stack([v[:, 0], v[:, 1], z])

    walls = [(0, -1.5), (0, 2.6), (.4, 3.4), (1.2, 3.8), (11, 4), (12.2, 4.4), (13, 5.6), (15.5, high * .55), (15.9, high * .55 + .3), (17, high * .55 + .5),
             (17, high * .55 + 1.7), (16.2, high * .55 + 1.9), (16.2, high * .55 + 2.2)]
    walls += [(16.6 + 11 * (1 - math.cos(t)), high - 9 + 9 * math.sin(t)) for t in np.linspace(.12, math.pi / 2, 9)]
    rings = []
    for d, h in walls:
        p = shape.shrink(outline, d)
        rings.append(np.column_stack([p, np.full(len(p), float(h))]))
    crown = shape.shrink(outline, walls[-1][0])
    for k in np.linspace(.12, .96, 8):
        rings.append(np.column_stack([inset(crown, spine, -k), np.full(len(crown), high + 1.6 * (1 - (1 - k) ** 2))]))
    verts, faces = loft(rings, cap=True)
    item = m.put((settle(verts), faces), 'plastic', 'deck', angle=34, name='case')

    cutters = []
    control, battery = case.get('control'), case.get('battery')
    if control:
        middle, run = (control[0] + control[1]) / 2, (control[1] - control[0]) * .52
        for k in range(-4, 5):  # Cooling slots, along the airflow.
            v, f = slab(run - abs(k) * 2.4, 4.2, 2.1, 14, .2, (middle, k * 8.4, high - 4.5), 40)
            cutters.append((settle(v), f))
    if battery:
        middle, run = battery[0] * .56 + battery[1] * .44, (battery[1] - battery[0]) * .46
        for k in (-1, 0, 1):  # Three shallow lines down the lid.
            v, f = slab(run, 2.2, 1.1, 14, .2, (middle, k * 9, high - .3), 40)
            cutters.append((settle(v), f))
    if control and battery:  # The gap between the two lids.
        v, f = box((1.5, 2 * max(y0, y1), 80), (control[1], 0, 5.4 + 40))
        cutters.append((settle(v), f))
    m.carve(item, cutters)

    screws = shape.shrink(outline, 6.2)
    count = 12 if x1 - x0 > 300 else 10 if x1 - x0 > 200 else 6
    for i in ((np.arange(count) + .5) * len(screws) / count).astype(int):
        z = settle([(*screws[i], 3.8)])[0]
        m.put(socket(z, (0, 0, -1), 3.4, 2.2), 'dark-steel', 'deck')

    def lay(part, material):
        m.put((settle(part[0]), part[1]), material, 'deck')
    if battery:
        lid, bx = high + 1.2, battery[1] - 58
        upright = frame((bx, 0, lid - 1), (0, 0, 1))
        lay(upright(lathe(rounded([(0, 0), (12, 0), (12, 2), (10.6, 2.4), (10.2, 1.2), (0, 1.2)], .3), 72)), 'steel')
        lay(upright(lathe(rounded([(0, 0), (9.6, 0), (9.6, 2.6), (8.4, 3.2), (0, 2.8)], .4), 72)), 'button')
        for k in range(4):
            lay(slab(2, 5.4, 1, 1.4, .3, (bx - 25, (k - 1.5) * 9, lid - .4), 24), 'light')


def build(name):
    spec = BOARDS[name]
    m = Model(spec)
    add_deck(m)
    for x in spec['axles']:
        add_bolts(m, x + (MOUNT if x > 0 else -MOUNT))
        add_truck(m, x, drive=x < 0)
    for case in spec['cases']:
        add_case(m, case)
    if spec['tail_bumper']:
        add_bumper(m)
    return m


def add_bumper(m):
    """A replaceable skid under the kicktail."""
    s = m.spec
    v, f = slab(26, 112, 11, 7, 2.4, (0, 0, 0))
    bend = (v[:, 1] / 59) ** 2 * 7
    x = v[:, 0] - 349 + bend
    z = deck_height(s, x, v[:, 1]) - s['thick'] - v[:, 2] + .8
    m.put((np.column_stack([x, v[:, 1], z]), f), 'rubber', 'deck', name='skid')
    for y in (-40, 40):
        x = -349 + (y / 59) ** 2 * 7
        m.put(socket((x, y, float(deck_height(s, x, y)) - s['thick'] - 5.4), (0, 0, -1), 3.6, 1.8), 'steel', 'deck')


# ---------- Scene ----------

def light(name, at, aim, size, power, color=(1, 1, 1)):
    data = bpy.data.lights.new(name, 'AREA')
    data.shape, data.size, data.size_y = 'RECTANGLE', *size
    data.energy, data.color = power, color
    item = bpy.data.objects.new(name, data)
    item.location = at
    item.rotation_euler = (Vector(aim) - Vector(at)).to_track_quat('-Z', 'Y').to_euler()
    item.visible_camera = False
    bpy.context.scene.collection.objects.link(item)


def studio(view):
    """A broad softbox overhead and behind, long strips for the edges, and a low fill."""
    world = bpy.data.worlds.new('studio')
    bpy.context.scene.world = world
    background = world.node_tree.nodes.get('Background') or world.node_tree.nodes.new('ShaderNodeBackground')
    background.inputs[0].default_value = (.93, .96, 1, 1)
    background.inputs[1].default_value = .3
    top = view == 'top'
    light('key', (-5, 9, 11), (0, 0, 0), (13, 5), 1500 if top else 1250, (1, .985, .96))
    light('over', (4, -2, 13), (0, 0, 0), (9, 7), 620 if top else 760)
    light('rim', (3, 15, 2.2), (0, 0, 0), (17, 2), 950, (.95, .98, 1))
    light('front', (-4, -14, 4.0), (0, 0, -.3), (12, 2.4), 1000 if top else 950, (1, .97, .93))
    light('tail', (-15, -3, 3), (0, 0, 0), (2, 8), 380, (.92, .96, 1))


def extent(objects):
    view = bpy.context.evaluated_depsgraph_get()
    points = []
    for item in objects:
        e = item.evaluated_get(view)
        v = np.empty(len(e.data.vertices) * 3)
        e.data.vertices.foreach_get('co', v)
        points.append(v.reshape(-1, 3) @ np.array(e.matrix_world)[:3, :3].T + np.array(e.matrix_world)[:3, 3])
    return np.vstack(points)


class Camera:
    """A long lens, framed so the whole board just fits a 3:2 picture."""

    def __init__(self, view, points, margin=.022):
        turn, rise = (math.radians(a) for a in VIEWS[view])
        back = Vector((-math.sin(turn) * math.cos(rise), -math.cos(turn) * math.cos(rise), math.sin(rise)))
        center = (points.max(0) + points.min(0)) / 2
        data = bpy.data.cameras.new('camera')
        self.item = bpy.data.objects.new('camera', data)
        self.item.location = Vector(center) + back * DISTANCE
        self.item.rotation_euler = back.to_track_quat('Z', 'Y').to_euler()
        bpy.context.scene.collection.objects.link(self.item)
        bpy.context.scene.camera = self.item
        bpy.context.view_layer.update()
        self.inverse = np.array(self.item.matrix_world.inverted())
        u, v = self.tangents(points)
        self.span = max(np.ptp(u), np.ptp(v) * 1.5) / (1 - 2 * margin)
        self.middle = (u.max() + u.min()) / 2, (v.max() + v.min()) / 2
        data.sensor_width, data.lens = 36, 36 / self.span
        data.shift_x, data.shift_y = (c / self.span for c in self.middle)
        data.clip_start, data.clip_end = 1, 200

    def tangents(self, points):
        p = np.asarray(points) @ self.inverse[:3, :3].T + self.inverse[:3, 3]
        return p[:, 0] / -p[:, 2], p[:, 1] / -p[:, 2]

    def project(self, points):
        """Where 3D points land in the apps' 700 by 466.67 unit picture."""
        u, v = self.tangents(np.atleast_2d(points))
        return np.stack([350 + (u - self.middle[0]) / self.span * 700, 350 / 1.5 - (v - self.middle[1]) / self.span * 700], 1)


def configure(width, samples):
    scene = bpy.context.scene
    r = scene.render
    r.engine = 'CYCLES'
    r.resolution_x, r.resolution_y, r.resolution_percentage = width, round(width / 1.5), 100
    r.film_transparent = True
    r.use_persistent_data = True
    r.image_settings.file_format, r.image_settings.color_mode, r.image_settings.color_depth = 'PNG', 'RGBA', '8'
    c = scene.cycles
    c.device, c.samples = 'CPU', samples
    c.use_adaptive_sampling, c.adaptive_threshold = True, .012
    c.use_denoising, c.denoiser = True, 'OPENIMAGEDENOISE'
    c.max_bounces, c.diffuse_bounces, c.glossy_bounces, c.transmission_bounces = 7, 4, 4, 2
    c.caustics_reflective = c.caustics_refractive = False
    c.sample_clamp_indirect = 6
    c.filter_width = 1.3
    scene.view_settings.view_transform = 'Khronos PBR Neutral'
    scene.view_settings.exposure = 0


def shoot(path):
    bpy.context.scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)


def show(model, *layers, hold=()):
    """Only these parts appear. The rest still cast shadows and reflections; parts in `hold` also hide what is behind them."""
    for layer, objects in model.layers.items():
        for item in objects:
            item.visible_camera = item in layers or layer in layers or item in hold
            item.is_holdout = item in hold


def shoot_parts(model, camera, view, out):
    """The camo board in pieces, so the apps can put any size and color of wheel between the deck and the trucks.

    The deck and the trucks are full pictures. A wheel is two small pictures: its shape in white, which the app multiplies
    by the wheel color, and the core and highlights that go on top. `mounts-<view>.json` says where they go.
    """
    spec = model.spec
    scene, lens = bpy.context.scene, camera.item.data
    show(model, 'deck')
    shoot(out / f'camo-{view}.png')
    show(model, 'trucks', *(['pulleys'] if view == 'top' else []))
    shoot(out / f'camo-{view}-trucks.png')

    turn = np.array(model.root.matrix_world)[:3, :3]
    drop = {x: float(deck_height(spec, x + math.copysign(MOUNT, x), 0)) - spec['thick'] - DROP for x in spec['axles']}

    def place(x, y):
        return turn @ np.array([x, y, drop[x]]) * UNIT

    def away(point):
        return -(camera.inverse @ np.append(point, 1))[2]
    rear = spec['axles'][0]
    near = -1 if view == 'top' else 1  # The board is turned over for the underside.
    mounts = []
    for x in reversed(spec['axles']):
        for side in (-near, near):
            at = place(x, side * spec['track'])
            mount = {'near': side == near, 'drive': x == rear, 'scale': round(away(place(rear, side * spec['track'])) / away(at), 3)}
            mount['x'], mount['y'] = (round(float(v), 1) for v in camera.project(at)[0])
            if x == rear:
                mount['pulley'] = [round(float(v), 1) for v in camera.project(place(x, side * PULLEY_AT))[0]]
            mounts.append(mount)
    sides = {'wheel': 176, 'pulley': 92}  # The small pictures' sizes in the apps' units.
    (out / f'mounts-{view}.json').write_text(json.dumps({'sides': sides, 'mounts': mounts}, indent=1))
    for mount in mounts:
        print(view, mount)

    scale = scene.render.resolution_x / 700
    white, shine = urethane('tire-white', '#F4F4F4', gloss=False), urethane('tire-shine', '#000000')

    def close_up(at, units):
        """Aims the same camera at a small square, so the piece keeps the exact angle it has on the board."""
        u, v = (float(t[0]) for t in camera.tangents(np.atleast_2d(at)))
        span = camera.span * units / 700
        lens.lens, lens.shift_x, lens.shift_y = 36 / span, u / span, v / span
        scene.render.resolution_x = scene.render.resolution_y = round(units * scale)

    def objects(layer, side, of=None):
        for item in model.layers[layer]:
            if of is None or (item.data.materials[0].name.startswith('tire')) == of:
                x, y = np.mean([v.co[:2] for v in item.data.vertices], axis=0) / UNIT
                if abs(x - rear) < 60 and y * side > 0:
                    yield item
    for where, side in (('near', near), ('far', -near)):
        tire, core = list(objects('wheels', side, True)), list(objects('wheels', side, False))
        close_up(place(rear, side * spec['track']), sides['wheel'])
        for name, material, seen, hold in (('body', white, tire, []), ('shine', shine, tire, core), ('core', shine, core, tire)):
            for item in tire:
                item.data.materials[0] = material
            show(model, *seen, hold=hold)
            shoot(out / f'wheel-{view}-{where}-{name}.png')
    if view == 'under':
        # Bright and a little matte, so a tint still reads as that color.
        bare = solid('bare', '#F4F5F6', .5, metallic=.55, bevel=.4)
        for item in objects('pulleys', near):
            item.data.materials[0] = bare
            show(model, item)
        close_up(place(rear, near * PULLEY_AT), sides['pulley'])
        shoot(out / 'pulley.png')


def main():
    parse = argparse.ArgumentParser()
    parse.add_argument('board', choices=BOARDS)
    parse.add_argument('view', choices=VIEWS)
    parse.add_argument('--out', default='out')
    parse.add_argument('--width', type=int, default=1536)
    parse.add_argument('--samples', type=int, default=256)
    args = parse.parse_args()
    out = pathlib.Path(args.out).resolve()
    out.mkdir(parents=True, exist_ok=True)

    bpy.ops.wm.read_factory_settings(use_empty=True)
    configure(args.width, args.samples)
    model = build(args.board)
    if args.view == 'under':
        model.root.matrix_world = Matrix.Rotation(math.pi, 4, 'X')
    bpy.context.view_layer.update()
    everything = [o for group in model.layers.values() for o in group]
    camera = Camera(args.view, extent(everything))
    studio(args.view)
    if args.board == 'camo':
        shoot_parts(model, camera, args.view, out)
    else:
        shoot(out / f'{args.board}-{args.view}.png')


if __name__ == '__main__':
    main()

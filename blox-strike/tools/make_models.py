#!/usr/bin/env python3
"""
Blox Strike (Godot) — procedural weapon model generator.

Builds a low-poly AK-47 and a default knife as .glb (glTF 2.0 binary) with
embedded PNG textures. No external assets: geometry is assembled from boxes,
cylinders and extruded side profiles, textures are painted procedurally.

Run:
    python3 tools/make_models.py

Outputs:
    models/ak47.glb, models/knife.glb   — import these in Godot
    textures/*.png                       — the same textures, for editing
    previews/*.png                       — quick flat-shaded renders

Conventions: metres, +Y up, muzzle toward -Z (Godot forward).
Nodes named "Magazine" and "Bolt" are separate so the reload animation
can move them (see scripts/weapon_animator.gd).
"""

import json
import math
import os
import random
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODELS_DIR = os.path.join(ROOT, "models")
TEXTURES_DIR = os.path.join(ROOT, "textures")
PREVIEWS_DIR = os.path.join(ROOT, "previews")


# --------------------------------------------------------------------------
# PNG writing (stdlib only)
# --------------------------------------------------------------------------

def png_bytes(w, h, rgb):
    """rgb: bytes of length w*h*3. Returns a complete PNG file as bytes."""
    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = bytearray()
    stride = w * 3
    for y in range(h):
        raw.append(0)  # filter: none
        raw += rgb[y * stride:(y + 1) * stride]
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    return png


def _clamp(v):
    return max(0, min(255, int(round(v))))


# --------------------------------------------------------------------------
# Procedural textures (256x256 RGB)
# --------------------------------------------------------------------------

def wood_texture(w=256, h=256, seed=7):
    """Warm wood grain with horizontal streaks."""
    rnd = random.Random(seed)
    dark = (104, 60, 22)
    light = (186, 128, 66)
    rows = [(rnd.uniform(0, 6.28), rnd.uniform(0.5, 1.0), rnd.uniform(0, 6.28))
            for _ in range(h)]
    px = bytearray(w * h * 3)
    for y in range(h):
        ph1, amp, ph2 = rows[y]
        for x in range(w):
            u = x / w
            g = math.sin(u * 9.0 + ph1) * 0.55 + math.sin(u * 31.0 + ph2) * 0.25
            ring = math.sin(u * 55.0 + ph1 * 3.0) * 0.08
            n = rnd.uniform(-5, 5)
            t = 0.5 + 0.5 * (g * amp + ring)
            i = (y * w + x) * 3
            px[i] = _clamp(dark[0] + (light[0] - dark[0]) * t + n)
            px[i + 1] = _clamp(dark[1] + (light[1] - dark[1]) * t + n * 0.8)
            px[i + 2] = _clamp(dark[2] + (light[2] - dark[2]) * t + n * 0.6)
    return bytes(px)


def metal_texture(w=256, h=256, seed=11, base=58, var=10):
    """Dark gunmetal with noise and faint scratches."""
    rnd = random.Random(seed)
    scratches = [(rnd.randrange(w), rnd.randrange(h), rnd.uniform(0, 6.28),
                  rnd.uniform(10, 60), rnd.uniform(8, 20)) for _ in range(24)]
    px = bytearray(w * h * 3)
    for y in range(h):
        for x in range(w):
            v = base + rnd.uniform(-var, var) + math.sin(x * 0.9) * 2.0
            for sx, sy, ang, ln, br in scratches:
                d = abs((x - sx) * math.sin(ang) - (y - sy) * math.cos(ang))
                along = (x - sx) * math.cos(ang) + (y - sy) * math.sin(ang)
                if d < 1.5 and 0 < along < ln:
                    v += br * (1 - along / ln)
            i = (y * w + x) * 3
            px[i] = _clamp(v)
            px[i + 1] = _clamp(v + 2)
            px[i + 2] = _clamp(v + 5)
    return bytes(px)


def steel_texture(w=256, h=256, seed=5):
    """Light brushed steel for the knife blade."""
    rnd = random.Random(seed)
    px = bytearray(w * h * 3)
    for y in range(h):
        for x in range(w):
            v = 168 + math.sin(x * 0.35) * 4 + rnd.uniform(-6, 6)
            i = (y * w + x) * 3
            px[i] = _clamp(v)
            px[i + 1] = _clamp(v + 2)
            px[i + 2] = _clamp(v + 6)
    return bytes(px)


def polymer_texture(w=256, h=256, seed=3):
    """Near-black polymer with a crosshatch grip pattern."""
    rnd = random.Random(seed)
    px = bytearray(w * h * 3)
    for y in range(h):
        for x in range(w):
            v = 26 + rnd.uniform(-4, 4)
            if (x + y) % 8 < 2 or (x - y) % 8 < 2:
                v += 6
            i = (y * w + x) * 3
            px[i] = _clamp(v)
            px[i + 1] = _clamp(v)
            px[i + 2] = _clamp(v + 2)
    return bytes(px)


# --------------------------------------------------------------------------
# Geometry helpers. A geometry is a dict:
#   pos: [(x,y,z)...], nrm: [(x,y,z)...], uv: [(u,v)...], idx: [i...]
# --------------------------------------------------------------------------

def make_box(size, center=(0, 0, 0)):
    sx, sy, sz = size
    cx, cy, cz = center
    hx, hy, hz = sx / 2, sy / 2, sz / 2
    faces = [
        ((1, 0, 0), [(hx, -hy, -hz), (hx, hy, -hz), (hx, hy, hz), (hx, -hy, hz)]),
        ((-1, 0, 0), [(-hx, -hy, hz), (-hx, hy, hz), (-hx, hy, -hz), (-hx, -hy, -hz)]),
        ((0, 1, 0), [(-hx, hy, -hz), (-hx, hy, hz), (hx, hy, hz), (hx, hy, -hz)]),
        ((0, -1, 0), [(-hx, -hy, hz), (-hx, -hy, -hz), (hx, -hy, -hz), (hx, -hy, hz)]),
        ((0, 0, 1), [(-hx, -hy, hz), (hx, -hy, hz), (hx, hy, hz), (-hx, hy, hz)]),
        ((0, 0, -1), [(hx, -hy, -hz), (-hx, -hy, -hz), (-hx, hy, -hz), (hx, hy, -hz)]),
    ]
    pos, nrm, uv, idx = [], [], [], []
    uvs = [(0, 0), (1, 0), (1, 1), (0, 1)]
    for n, corners in faces:
        base = len(pos)
        for (x, y, z), (u, v) in zip(corners, uvs):
            pos.append((x + cx, y + cy, z + cz))
            nrm.append(n)
            uv.append((u, v))
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    return {"pos": pos, "nrm": nrm, "uv": uv, "idx": idx}


def make_cylinder(r, length, center=(0, 0, 0), seg=16, r2=None):
    """Cylinder with axis along Z. r = bottom radius, r2 = top radius."""
    if r2 is None:
        r2 = r
    cx, cy, cz = center
    pos, nrm, uv, idx = [], [], [], []
    # side
    for i in range(seg):
        a0 = 2.0 * math.pi * i / seg
        a1 = 2.0 * math.pi * (i + 1) / seg
        base = len(pos)
        for ang, rr, zz, v, u in ((a0, r, -length / 2, 0.0, i / seg),
                                  (a1, r, -length / 2, 0.0, (i + 1) / seg),
                                  (a1, r2, length / 2, 1.0, (i + 1) / seg),
                                  (a0, r2, length / 2, 1.0, i / seg)):
            pos.append((cx + rr * math.cos(ang), cy + rr * math.sin(ang), cz + zz))
            nrm.append((math.cos(ang), math.sin(ang), 0.0))
            uv.append((u, v))
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    # top cap (+Z)
    base = len(pos)
    pos.append((cx, cy, cz + length / 2))
    nrm.append((0, 0, 1))
    uv.append((0.5, 0.5))
    for i in range(seg):
        a = 2.0 * math.pi * i / seg
        pos.append((cx + r2 * math.cos(a), cy + r2 * math.sin(a), cz + length / 2))
        nrm.append((0, 0, 1))
        uv.append((0.5 + 0.5 * math.cos(a), 0.5 + 0.5 * math.sin(a)))
    for i in range(seg):
        j = (i + 1) % seg
        idx += [base, base + 1 + i, base + 1 + j]
    # bottom cap (-Z)
    base = len(pos)
    pos.append((cx, cy, cz - length / 2))
    nrm.append((0, 0, -1))
    uv.append((0.5, 0.5))
    for i in range(seg):
        a = 2.0 * math.pi * i / seg
        pos.append((cx + r * math.cos(a), cy + r * math.sin(a), cz - length / 2))
        nrm.append((0, 0, -1))
        uv.append((0.5 + 0.5 * math.cos(a), 0.5 + 0.5 * math.sin(a)))
    for i in range(seg):
        j = (i + 1) % seg
        idx += [base, base + 1 + j, base + 1 + i]
    return {"pos": pos, "nrm": nrm, "uv": uv, "idx": idx}


def make_extrude(profile, thickness, center_x=0.0):
    """Extrude a 2D profile (list of (z, y)) along X by `thickness`.

    Used for the stock, grip, magazine and knife blade — gives a much
    better silhouette than boxes. Profile is auto-oriented clockwise.
    """
    pts = list(profile)
    area = 0.0
    for i in range(len(pts)):
        z0, y0 = pts[i]
        z1, y1 = pts[(i + 1) % len(pts)]
        area += z0 * y1 - z1 * y0
    if area > 0:
        pts.reverse()  # make clockwise in (z, y)
    t = thickness / 2.0
    pos, nrm, uv, idx = [], [], [], []
    n = len(pts)
    zs = [p[0] for p in pts]
    ys = [p[1] for p in pts]
    zmin, zmax = min(zs), max(zs)
    ymin, ymax = min(ys), max(ys)

    def uv_of(z, y):
        return ((z - zmin) / max(1e-6, zmax - zmin),
                (y - ymin) / max(1e-6, ymax - ymin))

    # front face (+X): fan (0, i, i+1)
    for (z, y) in pts:
        pos.append((center_x + t, y, z))
        nrm.append((1, 0, 0))
        uv.append(uv_of(z, y))
    for i in range(1, n - 1):
        idx += [0, i, i + 1]
    # back face (-X): fan (0, i+1, i)
    back_base = len(pos)
    for (z, y) in pts:
        pos.append((center_x - t, y, z))
        nrm.append((-1, 0, 0))
        uv.append(uv_of(z, y))
    for i in range(1, n - 1):
        idx += [back_base, back_base + i + 1, back_base + i]
    # sides
    for i in range(n):
        j = (i + 1) % n
        z0, y0 = pts[i]
        z1, y1 = pts[j]
        dz, dy = z1 - z0, y1 - y0
        ln = math.hypot(dz, dy) or 1e-6
        side_n = (0.0, dz / ln, -dy / ln)
        base = len(pos)
        pos.append((center_x + t, y0, z0))
        nrm.append(side_n)
        uv.append((i / n, 0.0))
        pos.append((center_x - t, y0, z0))
        nrm.append(side_n)
        uv.append((i / n, 1.0))
        pos.append((center_x - t, y1, z1))
        nrm.append(side_n)
        uv.append(((i + 1) / n, 1.0))
        pos.append((center_x + t, y1, z1))
        nrm.append(side_n)
        uv.append(((i + 1) / n, 0.0))
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    return {"pos": pos, "nrm": nrm, "uv": uv, "idx": idx}


def transform_geom(g, rot=(0, 0, 0), trans=(0, 0, 0)):
    """Rotate (Euler XYZ, radians) + translate positions and normals."""
    def rot_pt(p):
        x, y, z = p
        cx, sx = math.cos(rot[0]), math.sin(rot[0])
        y, z = y * cx - z * sx, y * sx + z * cx
        cy, sy = math.cos(rot[1]), math.sin(rot[1])
        x, z = x * cy + z * sy, -x * sy + z * cy
        cz, sz = math.cos(rot[2]), math.sin(rot[2])
        x, y = x * cz - y * sz, x * sz + y * cz
        return (x, y, z)

    pos = []
    for p in g["pos"]:
        q = rot_pt(p)
        pos.append((q[0] + trans[0], q[1] + trans[1], q[2] + trans[2]))
    nrm = []
    for nn in g["nrm"]:
        q = rot_pt(nn)
        l = math.sqrt(q[0] ** 2 + q[1] ** 2 + q[2] ** 2) or 1.0
        nrm.append((q[0] / l, q[1] / l, q[2] / l))
    return {"pos": pos, "nrm": nrm, "uv": g["uv"], "idx": g["idx"]}


# --------------------------------------------------------------------------
# Minimal glTF 2.0 / GLB writer
# --------------------------------------------------------------------------

class GLBBuilder:
    def __init__(self):
        self.blob = bytearray()
        self.buffer_views = []
        self.accessors = []
        self.images = []
        self.textures = []
        self.samplers = []
        self.materials = []
        self.meshes = []
        self.nodes = []

    def _add_buffer(self, data):
        pad = (-len(self.blob)) % 4
        self.blob += b"\x00" * pad
        offset = len(self.blob)
        self.blob += data
        return offset, len(data)

    def add_texture(self, png):
        offset, length = self._add_buffer(png)
        self.buffer_views.append({"buffer": 0, "byteOffset": offset,
                                  "byteLength": length})
        self.images.append({"bufferView": len(self.buffer_views) - 1,
                            "mimeType": "image/png"})
        if not self.samplers:
            self.samplers.append({"magFilter": 9729, "minFilter": 9729,
                                  "wrapS": 10497, "wrapT": 10497})
        self.textures.append({"source": len(self.images) - 1, "sampler": 0})
        return len(self.textures) - 1

    def add_material(self, name, tex_idx, metallic=0.0, roughness=0.8):
        self.materials.append({
            "name": name,
            "pbrMetallicRoughness": {
                "baseColorTexture": {"index": tex_idx},
                "metallicFactor": metallic,
                "roughnessFactor": roughness,
            },
        })
        return len(self.materials) - 1

    def add_mesh(self, geom, material_idx):
        prim = {"material": material_idx, "attributes": {}}
        streams = (
            ("POSITION", struct.pack("<%df" % (len(geom["pos"]) * 3),
                                    *[c for p in geom["pos"] for c in p]),
             "VEC3", len(geom["pos"]), True),
            ("NORMAL", struct.pack("<%df" % (len(geom["nrm"]) * 3),
                                  *[c for p in geom["nrm"] for c in p]),
             "VEC3", len(geom["nrm"]), False),
            ("TEXCOORD_0", struct.pack("<%df" % (len(geom["uv"]) * 2),
                                      *[c for p in geom["uv"] for c in p]),
             "VEC2", len(geom["uv"]), False),
        )
        for key, data, atype, count, need_minmax in streams:
            offset, length = self._add_buffer(data)
            self.buffer_views.append({"buffer": 0, "byteOffset": offset,
                                      "byteLength": length})
            acc = {"bufferView": len(self.buffer_views) - 1,
                   "componentType": 5126, "count": count, "type": atype}
            if need_minmax:
                xs = [p[0] for p in geom["pos"]]
                ys = [p[1] for p in geom["pos"]]
                zs = [p[2] for p in geom["pos"]]
                acc["min"] = [min(xs), min(ys), min(zs)]
                acc["max"] = [max(xs), max(ys), max(zs)]
            self.accessors.append(acc)
            prim["attributes"][key] = len(self.accessors) - 1
        idx_data = struct.pack("<%dH" % len(geom["idx"]), *geom["idx"])
        offset, length = self._add_buffer(idx_data)
        self.buffer_views.append({"buffer": 0, "byteOffset": offset,
                                  "byteLength": length})
        self.accessors.append({"bufferView": len(self.buffer_views) - 1,
                               "componentType": 5123,
                               "count": len(geom["idx"]), "type": "SCALAR"})
        prim["indices"] = len(self.accessors) - 1
        self.meshes.append({"primitives": [prim]})
        return len(self.meshes) - 1

    def add_node(self, name, mesh_idx=None, children=()):
        node = {"name": name}
        if mesh_idx is not None:
            node["mesh"] = mesh_idx
        if children:
            node["children"] = list(children)
        self.nodes.append(node)
        return len(self.nodes) - 1

    def build(self, root_idx):
        gltf = {
            "asset": {"version": "2.0",
                      "generator": "blox-strike make_models.py"},
            "scene": 0,
            "scenes": [{"name": "Scene", "nodes": [root_idx]}],
            "nodes": self.nodes,
            "meshes": self.meshes,
            "materials": self.materials,
            "textures": self.textures,
            "images": self.images,
            "samplers": self.samplers,
            "bufferViews": self.buffer_views,
            "accessors": self.accessors,
            "buffers": [{"byteLength": len(self.blob)}],
        }
        return gltf, bytes(self.blob)


def write_glb(path, gltf, blob):
    json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    json_bytes += b" " * ((-len(json_bytes)) % 4)
    blob = blob + b"\x00" * ((-len(blob)) % 4)
    total = 12 + 8 + len(json_bytes) + 8 + len(blob)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total))
        f.write(struct.pack("<II", len(json_bytes), 0x4E4F534A))
        f.write(json_bytes)
        f.write(struct.pack("<II", len(blob), 0x004E4942))
        f.write(blob)


# --------------------------------------------------------------------------
# Models
# --------------------------------------------------------------------------

# Preview colours (approx. material albedo)
COL_WOOD = (150, 95, 45)
COL_METAL = (62, 62, 68)
COL_STEEL = (172, 178, 184)
COL_POLYMER = (32, 32, 36)


def build_ak47(wood_png, metal_png, steel_png):
    b = GLBBuilder()
    wood = b.add_material("Wood", b.add_texture(wood_png),
                          metallic=0.0, roughness=0.75)
    metal = b.add_material("MetalDark", b.add_texture(metal_png),
                           metallic=0.65, roughness=0.5)
    steel = b.add_material("Steel", b.add_texture(steel_png),
                           metallic=0.85, roughness=0.35)

    preview = []  # (geom, colour) for the preview renderer

    def part(name, geom, mat, colour, parent_children=None):
        mesh = b.add_mesh(geom, mat)
        node = b.add_node(name, mesh, parent_children or ())
        preview.append((geom, colour))
        return node

    children = []
    children.append(part("Receiver",
                         make_box((0.045, 0.065, 0.34), (0, 0, 0.02)),
                         metal, COL_METAL))
    children.append(part("DustCover",
                         make_box((0.04, 0.016, 0.30), (0, 0.038, 0.02)),
                         metal, COL_METAL))
    children.append(part("Barrel",
                         make_cylinder(0.011, 0.40, (0, 0.005, -0.35)),
                         metal, COL_METAL))
    children.append(part("GasTube",
                         make_cylinder(0.009, 0.30, (0, 0.035, -0.30)),
                         metal, COL_METAL))
    children.append(part("GasBlock",
                         make_box((0.02, 0.03, 0.03), (0, 0.02, -0.16)),
                         metal, COL_METAL))
    children.append(part("CleaningRod",
                         make_cylinder(0.004, 0.35, (0, -0.012, -0.32)),
                         metal, COL_METAL))
    children.append(part("Handguard",
                         make_box((0.05, 0.055, 0.24), (0, 0.0, -0.27)),
                         wood, COL_WOOD))
    # Stock: extruded side profile
    stock_profile = [(0.17, 0.025), (0.42, 0.005), (0.45, -0.085),
                     (0.19, -0.055)]
    children.append(part("Stock", make_extrude(stock_profile, 0.034),
                         wood, COL_WOOD))
    children.append(part("Buttplate",
                         make_box((0.036, 0.095, 0.012), (0, -0.04, 0.452)),
                         metal, COL_METAL))
    # Grip: extruded profile, tucked under the receiver
    grip_profile = [(-0.02, 0.0), (0.025, 0.0), (0.045, -0.085), (0.0, -0.09)]
    grip = transform_geom(make_extrude(grip_profile, 0.03),
                          trans=(0, -0.03, 0.13))
    children.append(part("Grip", grip, wood, COL_WOOD))
    # Magazine: curved extruded profile (animated in reload)
    mag_profile = [(0.01, -0.03), (-0.015, -0.09), (-0.04, -0.14),
                   (-0.055, -0.175), (-0.025, -0.185), (0.0, -0.14),
                   (0.025, -0.09), (0.045, -0.03)]
    children.append(part("Magazine", make_extrude(mag_profile, 0.028),
                         metal, COL_METAL))
    # Sights
    children.append(part("FrontSightBase",
                         make_box((0.02, 0.02, 0.025), (0, 0.02, -0.52)),
                         metal, COL_METAL))
    children.append(part("FrontSightPost",
                         make_box((0.006, 0.035, 0.006), (0, 0.045, -0.52)),
                         metal, COL_METAL))
    children.append(part("FrontSightEarL",
                         make_box((0.004, 0.03, 0.02), (-0.014, 0.04, -0.52)),
                         metal, COL_METAL))
    children.append(part("FrontSightEarR",
                         make_box((0.004, 0.03, 0.02), (0.014, 0.04, -0.52)),
                         metal, COL_METAL))
    children.append(part("RearSight",
                         make_box((0.032, 0.014, 0.05), (0, 0.052, -0.08)),
                         metal, COL_METAL))
    children.append(part("Muzzle",
                         make_cylinder(0.0135, 0.035, (0, 0.005, -0.565)),
                         metal, COL_METAL))
    # Trigger + guard
    children.append(part("TriggerGuardBottom",
                         make_box((0.012, 0.006, 0.05), (0, -0.058, 0.08)),
                         metal, COL_METAL))
    children.append(part("TriggerGuardFront",
                         make_box((0.012, 0.028, 0.006), (0, -0.044, 0.055)),
                         metal, COL_METAL))
    children.append(part("TriggerGuardBack",
                         make_box((0.012, 0.028, 0.006), (0, -0.044, 0.105)),
                         metal, COL_METAL))
    children.append(part("Trigger",
                         make_box((0.006, 0.022, 0.008), (0, -0.044, 0.08)),
                         metal, COL_METAL))
    # Selector lever on the right side
    children.append(part("Selector",
                         make_box((0.006, 0.012, 0.13), (0.026, 0.005, -0.01)),
                         metal, COL_METAL))
    # Bolt + charging handle (animated in reload)
    handle = transform_geom(make_cylinder(0.007, 0.035, (0, 0, 0),
                                          seg=10),
                            rot=(0, math.pi / 2, 0), trans=(0.028, 0.045, 0.10))
    handle_node = part("ChargingHandle", handle, steel, COL_STEEL)
    children.append(part("Bolt",
                         make_box((0.022, 0.018, 0.11), (0, 0.05, 0.06)),
                         steel, COL_STEEL, parent_children=[handle_node]))

    root = b.add_node("AK47", None, children)
    gltf, blob = b.build(root)
    return gltf, blob, preview


def build_knife(steel_png, polymer_png, metal_png):
    b = GLBBuilder()
    steel = b.add_material("BladeSteel", b.add_texture(steel_png),
                           metallic=0.9, roughness=0.3)
    polymer = b.add_material("Polymer", b.add_texture(polymer_png),
                             metallic=0.0, roughness=0.85)
    metal = b.add_material("MetalDark", b.add_texture(metal_png),
                           metallic=0.6, roughness=0.5)

    preview = []

    def part(name, geom, mat, colour):
        mesh = b.add_mesh(geom, mat)
        node = b.add_node(name, mesh)
        preview.append((geom, colour))
        return node

    children = []
    # Clip-point blade: extruded side profile
    blade_profile = [(0.0, 0.012), (-0.19, 0.012), (-0.27, -0.008),
                     (-0.20, -0.03), (0.0, -0.03)]
    children.append(part("Blade", make_extrude(blade_profile, 0.005),
                         steel, COL_STEEL))
    children.append(part("Guard",
                         make_box((0.014, 0.06, 0.012), (0, -0.008, 0.006)),
                         metal, COL_METAL))
    children.append(part("Handle",
                         make_box((0.03, 0.042, 0.115), (0, -0.008, 0.068)),
                         polymer, COL_POLYMER))
    children.append(part("Pommel",
                         make_cylinder(0.015, 0.02, (0, -0.008, 0.132)),
                         metal, COL_METAL))

    root = b.add_node("Knife", None, children)
    gltf, blob = b.build(root)
    return gltf, blob, preview


# --------------------------------------------------------------------------
# Extra weapons: USP-S, Desert Eagle, M4A1, AWP, M9 Bayonet.
# Each gun is a list of parts: (name, kind, args, material, colour).
#   kind "box":  args = (size, center)
#   kind "cyl":  args = (radius, length, center[, rot])   axis Z, optional rot (x,y,z)
#   kind "ext":  args = (profile, thickness, center_x)   side profile in Y/Z
# Barrel/muzzle point along -Z, grip hangs along -Y, like the AK model.
# --------------------------------------------------------------------------

def _build_firearm(name, spec, wood_png, metal_png, steel_png, polymer_png=None):
    b = GLBBuilder()
    mats = {
        "wood": b.add_material("Wood", b.add_texture(wood_png), metallic=0.0, roughness=0.75),
        "metal": b.add_material("MetalDark", b.add_texture(metal_png), metallic=0.65, roughness=0.5),
        "steel": b.add_material("Steel", b.add_texture(steel_png), metallic=0.85, roughness=0.35),
    }
    if polymer_png is not None:
        mats["polymer"] = b.add_material("Polymer", b.add_texture(polymer_png),
                                         metallic=0.0, roughness=0.85)
    preview = []
    children = []
    for part_name, kind, args, mat_key, colour in spec:
        if kind == "box":
            geom = make_box(args[0], args[1])
        elif kind == "cyl":
            geom = make_cylinder(args[0], args[1], args[2], seg=14)
            if len(args) > 3:
                geom = transform_geom(geom, rot=args[3])
        elif kind == "ext":
            geom = make_extrude(args[0], args[1], args[2] if len(args) > 2 else 0.0)
        else:
            raise ValueError(kind)
        mesh = b.add_mesh(geom, mats[mat_key])
        children.append(b.add_node(part_name, mesh))
        preview.append((geom, colour))
    root = b.add_node(name, None, children)
    gltf, blob = b.build(root)
    return gltf, blob, preview


def build_usp(wood_png, metal_png, steel_png, polymer_png):
    spec = [
        ("Slide", "box", ((0.03, 0.036, 0.20), (0, 0.035, -0.05)), "metal", COL_METAL),
        ("Frame", "box", ((0.028, 0.035, 0.17), (0, 0.0, -0.03)), "polymer", COL_POLYMER),
        ("Grip", "box", ((0.03, 0.10, 0.04), (0, -0.065, 0.045)), "polymer", COL_POLYMER),
        ("Suppressor", "cyl", (0.0115, 0.10, (0, 0.035, -0.205)), "metal", COL_METAL),
        ("FrontSight", "box", ((0.006, 0.01, 0.008), (0, 0.06, -0.14)), "metal", COL_METAL),
        ("RearSight", "box", ((0.012, 0.008, 0.02), (0, 0.06, 0.0)), "metal", COL_METAL),
        ("TriggerGuard", "box", ((0.008, 0.02, 0.05), (0, -0.02, 0.03)), "metal", COL_METAL),
        ("Trigger", "box", ((0.006, 0.02, 0.008), (0, -0.02, 0.0)), "metal", COL_METAL),
    ]
    return _build_firearm("USP", spec, wood_png, metal_png, steel_png, polymer_png)


def build_deagle(wood_png, metal_png, steel_png, polymer_png):
    spec = [
        ("Slide", "box", ((0.036, 0.05, 0.23), (0, 0.04, -0.05)), "steel", COL_STEEL),
        ("Frame", "box", ((0.034, 0.04, 0.19), (0, 0.0, -0.04)), "metal", COL_METAL),
        ("Grip", "box", ((0.04, 0.12, 0.05), (0, -0.075, 0.05)), "polymer", COL_POLYMER),
        ("Barrel", "cyl", (0.0125, 0.10, (0, 0.04, -0.215)), "steel", COL_STEEL),
        ("Ejector", "box", ((0.01, 0.012, 0.03), (0.02, 0.05, 0.0)), "metal", COL_METAL),
        ("FrontSight", "box", ((0.008, 0.014, 0.01), (0, 0.072, -0.2)), "metal", COL_METAL),
        ("RearSight", "box", ((0.02, 0.01, 0.024), (0, 0.072, 0.0)), "metal", COL_METAL),
        ("TriggerGuard", "box", ((0.01, 0.024, 0.06), (0, -0.025, 0.04)), "metal", COL_METAL),
    ]
    return _build_firearm("DesertEagle", spec, wood_png, metal_png, steel_png, polymer_png)


def build_m4(wood_png, metal_png, steel_png, polymer_png):
    spec = [
        ("Receiver", "box", ((0.045, 0.06, 0.30), (0, 0.0, 0.0)), "metal", COL_METAL),
        ("CarryHandle", "box", ((0.02, 0.025, 0.16), (0, 0.05, -0.01)), "metal", COL_METAL),
        ("Barrel", "cyl", (0.0085, 0.33, (0, 0.005, -0.15 - 0.165)), "metal", COL_METAL),
        ("Handguard", "box", ((0.04, 0.045, 0.20), (0, 0.0, -0.22)), "polymer", COL_POLYMER),
        ("FlashHider", "cyl", (0.0115, 0.03, (0, 0.005, -0.50 - 0.015)), "metal", COL_METAL),
        ("Stock", "box", ((0.03, 0.07, 0.19), (0, -0.005, 0.25)), "polymer", COL_POLYMER),
        ("Grip", "box", ((0.03, 0.10, 0.04), (0, -0.075, 0.08)), "polymer", COL_POLYMER),
        ("Magazine", "box", ((0.03, 0.12, 0.04), (0, -0.10, -0.01)), "metal", COL_METAL),
        ("TriggerGuard", "box", ((0.01, 0.022, 0.06), (0, -0.04, 0.06)), "metal", COL_METAL),
        ("Selector", "box", ((0.006, 0.012, 0.05), (0.026, 0.0, 0.07)), "metal", COL_METAL),
        ("Bolt", "box", ((0.022, 0.018, 0.10), (0, 0.04, 0.06)), "steel", COL_STEEL),
    ]
    return _build_firearm("M4A1", spec, wood_png, metal_png, steel_png, polymer_png)


def build_awp(wood_png, metal_png, steel_png, polymer_png):
    spec = [
        ("Receiver", "box", ((0.05, 0.07, 0.36), (0, 0.0, 0.0)), "metal", COL_METAL),
        ("Scope", "cyl", (0.025, 0.26, (0, 0.10, -0.02)), "metal", COL_METAL),
        ("ScopeMountL", "box", ((0.012, 0.04, 0.04), (-0.02, 0.07, -0.02)), "metal", COL_METAL),
        ("ScopeMountR", "box", ((0.012, 0.04, 0.04), (0.02, 0.07, -0.02)), "metal", COL_METAL),
        ("Barrel", "cyl", (0.012, 0.60, (0, 0.01, -0.18 - 0.30)), "metal", COL_METAL),
        ("Muzzle", "cyl", (0.016, 0.05, (0, 0.01, -0.80 - 0.025)), "metal", COL_METAL),
        ("Stock", "ext", ([(0.18, 0.04), (0.44, 0.03), (0.47, -0.10), (0.20, -0.07)], 0.05), "wood",
         COL_WOOD),
        ("Grip", "box", ((0.035, 0.10, 0.045), (0, -0.075, 0.12)), "polymer", COL_POLYMER),
        ("Magazine", "box", ((0.04, 0.07, 0.05), (0, -0.075, -0.03)), "metal", COL_METAL),
        ("TriggerGuard", "box", ((0.012, 0.024, 0.07), (0, -0.045, 0.09)), "metal", COL_METAL),
        ("Bolt", "cyl", (0.009, 0.10, (0.0, 0.04, 0.0)), "steel", COL_STEEL),
        ("BoltKnob", "cyl", (0.012, 0.012, (0.04, 0.04, 0.04), (0, math.pi / 2, 0)), "steel", COL_STEEL),
    ]
    return _build_firearm("AWP", spec, wood_png, metal_png, steel_png, polymer_png)


def build_m9(steel_png, polymer_png, metal_png):
    b = GLBBuilder()
    steel = b.add_material("BladeSteel", b.add_texture(steel_png), metallic=0.9, roughness=0.3)
    polymer = b.add_material("Polymer", b.add_texture(polymer_png), metallic=0.0, roughness=0.85)
    metal = b.add_material("MetalDark", b.add_texture(metal_png), metallic=0.6, roughness=0.5)
    preview = []

    def part(name, geom, mat, colour):
        mesh = b.add_mesh(geom, mat)
        node = b.add_node(name, mesh)
        preview.append((geom, colour))
        return node

    children = []
    # Longer clip-point blade with a sawback on the spine (M9 Bayonet)
    blade_profile = [(0.0, 0.012), (-0.24, 0.012), (-0.33, -0.012),
                     (-0.25, -0.03), (-0.10, -0.030), (0.0, -0.03)]
    children.append(part("Blade", make_extrude(blade_profile, 0.005), steel, COL_STEEL))
    children.append(part("Sawback", make_box((0.004, 0.004, 0.12), (0, 0.016, 0.0)),
                         steel, COL_STEEL))
    children.append(part("Guard", make_box((0.014, 0.06, 0.014), (0, -0.008, 0.006)),
                         metal, COL_METAL))
    children.append(part("Handle", make_box((0.03, 0.042, 0.115), (0, -0.008, 0.068)),
                         polymer, COL_POLYMER))
    children.append(part("Pommel", make_cylinder(0.015, 0.02, (0, -0.008, 0.132)),
                         metal, COL_METAL))
    root = b.add_node("M9", None, children)
    gltf, blob = b.build(root)
    return gltf, blob, preview


# --------------------------------------------------------------------------
# Preview renderer (flat-shaded, painter's algorithm; needs Pillow)
# --------------------------------------------------------------------------

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def _norm(a):
    l = math.sqrt(_dot(a, a)) or 1.0
    return (a[0] / l, a[1] / l, a[2] / l)


def render_preview(parts, out_path, size=(880, 620), az=2.25, el=0.42):
    try:
        from PIL import Image, ImageDraw
    except ImportError:
        print("  (Pillow not installed — preview skipped)")
        return

    all_pos = [p for geom, _ in parts for p in geom["pos"]]
    n = len(all_pos)
    target = tuple(sum(p[i] for p in all_pos) / n for i in range(3))
    ext = max(max(p[i] for p in all_pos) - min(p[i] for p in all_pos)
              for i in range(3))
    dist = ext * 2.2
    cam = (target[0] + dist * math.sin(az) * math.cos(el),
           target[1] + dist * math.sin(el),
           target[2] + dist * math.cos(az) * math.cos(el))
    fwd = _norm(_sub(target, cam))
    right = _norm(_cross(fwd, (0, 1, 0)))
    up = _cross(right, fwd)
    light = _norm((0.45, 0.75, 0.5))

    def project(p):
        d = _sub(p, cam)
        return (_dot(d, right), _dot(d, up), _dot(d, fwd))

    items = []  # (depth, verts, colour, projected)
    for geom, colour in parts:
        pos, idx = geom["pos"], geom["idx"]
        for i in range(0, len(idx), 3):
            a, b2, c = pos[idx[i]], pos[idx[i + 1]], pos[idx[i + 2]]
            fn = _norm(_cross(_sub(b2, a), _sub(c, a)))
            if _dot(fn, _sub(cam, a)) < 0:
                continue  # back face
            shade = 0.30 + 0.70 * max(0.0, _dot(fn, light))
            col = tuple(int(ch * shade) for ch in colour)
            centre = ((a[0] + b2[0] + c[0]) / 3,
                      (a[1] + b2[1] + c[1]) / 3,
                      (a[2] + b2[2] + c[2]) / 3)
            depth = _dot(_sub(centre, cam), fwd)
            items.append((depth, (a, b2, c), col,
                          [project(v) for v in (a, b2, c)]))

    # Fit to image: find bbox of projected points, then scale.
    focal = size[0] * 1.2
    xs = [x / z * focal for _, _, _, tri in items for (x, y, z) in tri]
    ys = [y / z * focal for _, _, _, tri in items for (x, y, z) in tri]
    minx, maxx = min(xs), max(xs)
    miny, maxy = min(ys), max(ys)
    scale = min((size[0] * 0.86) / max(1e-6, maxx - minx),
                (size[1] * 0.86) / max(1e-6, maxy - miny))
    ox = size[0] / 2 - (minx + maxx) / 2 * scale
    oy = size[1] / 2 - (miny + maxy) / 2 * scale

    img = Image.new("RGB", size, (16, 18, 24))
    draw = ImageDraw.Draw(img)
    # subtle vertical gradient
    for y in range(size[1]):
        t = y / size[1]
        draw.line([(0, y), (size[0], y)],
                  fill=(int(16 + 14 * t), int(18 + 16 * t), int(24 + 22 * t)))
    items.sort(key=lambda t: -t[0])  # far first
    for _, _, col, proj in items:
        pts = [(ox + (x / z * focal) * scale, oy - (y / z * focal) * scale)
               for (x, y, z) in proj]
        draw.polygon(pts, fill=col, outline=(10, 10, 12))
    img.save(out_path)
    print("  preview:", out_path)


# --------------------------------------------------------------------------
# Main
# --------------------------------------------------------------------------

def main():
    for d in (MODELS_DIR, TEXTURES_DIR, PREVIEWS_DIR):
        os.makedirs(d, exist_ok=True)

    print("Painting textures...")
    wood_png = png_bytes(256, 256, wood_texture())
    metal_png = png_bytes(256, 256, metal_texture())
    steel_png = png_bytes(256, 256, steel_texture())
    polymer_png = png_bytes(256, 256, polymer_texture())
    for name, data in (("wood", wood_png), ("metal", metal_png),
                       ("steel", steel_png), ("polymer", polymer_png)):
        with open(os.path.join(TEXTURES_DIR, name + ".png"), "wb") as f:
            f.write(data)
        print("  textures/%s.png (%d KB)" % (name, len(data) // 1024))

    print("Building AK-47...")
    gltf, blob, preview = build_ak47(wood_png, metal_png, steel_png)
    ak_path = os.path.join(MODELS_DIR, "ak47.glb")
    write_glb(ak_path, gltf, blob)
    tris = sum(len(g["idx"]) // 3 for g, _ in preview)
    print("  models/ak47.glb (%d KB, %d triangles, %d nodes)"
          % (os.path.getsize(ak_path) // 1024, tris, len(gltf["nodes"])))
    render_preview(preview, os.path.join(PREVIEWS_DIR, "ak47.png"))

    print("Building default knife...")
    gltf, blob, preview = build_knife(steel_png, polymer_png, metal_png)
    knife_path = os.path.join(MODELS_DIR, "knife.glb")
    write_glb(knife_path, gltf, blob)
    tris = sum(len(g["idx"]) // 3 for g, _ in preview)
    print("  models/knife.glb (%d KB, %d triangles, %d nodes)"
          % (os.path.getsize(knife_path) // 1024, tris, len(gltf["nodes"])))
    render_preview(preview, os.path.join(PREVIEWS_DIR, "knife.png"),
                   az=1.5708, el=0.2)

    polymer_png_bytes = png_bytes(256, 256, polymer_texture())
    guns = [
        ("usp", build_usp, (0.0, 0.0), 0.8),
        ("deagle", build_deagle, (0.0, 0.0), 0.8),
        ("m4", build_m4, (0.0, 0.0), 0.8),
        ("awp", build_awp, (0.0, 0.0), 0.8),
    ]
    for file_id, fn, _, _ in guns:
        print("Building %s..." % file_id)
        gltf, blob, preview = fn(wood_png, metal_png, steel_png, polymer_png_bytes)
        out = os.path.join(MODELS_DIR, file_id + ".glb")
        write_glb(out, gltf, blob)
        tris = sum(len(g["idx"]) // 3 for g, _ in preview)
        print("  models/%s.glb (%d KB, %d triangles)" % (file_id, os.path.getsize(out) // 1024, tris))
        render_preview(preview, os.path.join(PREVIEWS_DIR, file_id + ".png"))

    print("Building M9 Bayonet...")
    gltf, blob, preview = build_m9(steel_png, polymer_png_bytes, metal_png)
    m9_path = os.path.join(MODELS_DIR, "m9.glb")
    write_glb(m9_path, gltf, blob)
    print("  models/m9.glb (%d KB)" % (os.path.getsize(m9_path) // 1024))
    render_preview(preview, os.path.join(PREVIEWS_DIR, "m9.png"), az=1.5708, el=0.2)

    print("Done.")


if __name__ == "__main__":
    main()

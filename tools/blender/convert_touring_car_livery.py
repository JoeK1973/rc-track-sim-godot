# Converts the Tripo touring car for the game with a paintable texture layout.
#
# Tripo's own UVs are hundreds of scattered fragments, which nobody could paint.
# This gives the body a new layout like a real RC body template: the left side,
# right side, top, front and back laid out flat as seen from outside
# (orthographic views, never mirrored). The underside and the insides of the
# arches get a plain dark grey material ("Underside") instead. Tripo's paint, roughness
# and normal maps are baked across into the new layout, so the stock liveries
# keep working and custom liveries paint straight onto the views.
#
#   blender -b --factory-startup --python tools/blender/convert_touring_car_livery.py -- source.glb out_dir [--white]
#
# With --white the layout is a true unwrap instead, in panels like a full-size
# racing sim's skin (each side, bonnet, roof, boot, bumpers, wing): see
# tools/unwrap_shell.py, which needs a Python with numpy and scipy (--python=<exe>).
#
# --white converts the plain white shell (White TC.glb, the current car): its
# shape is kept as Tripo made it; the windows become glass, the periscope on the
# bonnet goes, and the stock liveries are the white paint in five colours.
#
# Writes to out_dir:
#   touring_car.glb         game model (120k faces, 2048 maps)  -> assets/models/
#   touring_car_hi.glb      Livery Viewer model (500k faces, 4096 maps) -> assets/models/
#   livery/touring_<id>.jpg hue-shifted stock liveries (2048)     -> assets/textures/livery/
#   template/stock_blaze.png, template/ao.png, template/layout.json
#       (tools/make_livery_template.py turns these into the template pack)
# The source GLB (~165 MB) is not in the repo.
import bpy, bmesh, sys, math, os, json, struct
import numpy as np
from mathutils import Matrix, Vector

args = sys.argv[sys.argv.index("--") + 1:]
# --white: the plain white shell (White TC.glb). Its arches, cabin and glass are
# kept just as Tripo made them; only the windows become glass (cut along their
# outlines) and the periscope on the bonnet goes.
WHITE = "--white" in args
# --lo: the game model (white shell only): fewer faces, the same window
# outlines, arches and layout as the detailed one, read from its shape.json.
LO = "--lo" in args
SHAPE = next((a[8:] for a in args if a.startswith("--shape=")), None)
# --cache=<file.blend>: the imported, welded, decimated mesh is kept there (the
# import takes minutes), and read back on the next run.
CACHE = next((a[8:] for a in args if a.startswith("--cache=")), None)
CACHED = bool(CACHE) and os.path.exists(CACHE)
# --python=<exe>: a Python with numpy and scipy, for tools/unwrap_shell.py (the
# white shell's livery sheet is a true unwrap, solved there).
PYEXE = next((a[9:] for a in args if a.startswith("--python=")), os.environ.get("UNWRAP_PYTHON", "python"))
args = [a for a in args if not a.startswith("--")]
src, out = args[0], args[1]
HI_FACES, LO_FACES = 1200000, 120000
if WHITE:
    HI_FACES, LO_FACES = 400000, 34000
WHITE_ARCH_R = 0.0865 # Tripo units: the arches, cut round the axle (the tyre is ~0.076)
TEX_HI, TEX_LO = 4096, 2048
CAR_A, CAR_B = 0.13, 0.127
# Tripo's tyres come out as cylinders this much bigger than the tyre (more
# would cut into the wings and bonnet).
ARCH_CUT = 1.02
# The arches are pulled in to this much clear of the tyre (m), the warp fading
# out by ARCH_FAR from the axle.
ARCH_GAP = 0.003
ARCH_FAR = 0.080
# Then the lip is smoothed: its edge, and the bodywork this far round it (m).
ARCH_LIP_BAND = 0.009
ARCH_LIP_SMOOTH = 30
# The glasshouse (windscreen, windows, roof) in the game frame (m): smoothed,
# and baked without Tripo's bumpy normal map, so the glass reflects cleanly.
CABIN_X = (-0.115, 0.108)
CABIN_Z = 0.0745
CABIN_SMOOTH = 30
# The windscreen and rear window (game frame: x from-to, half width, m). Tripo
# builds them as steps; each is replaced by one smooth surface fitted to it.
WIN_INSET = 0.002 # m: the screens' glass stops this far in from their boxes
SIDE_WINDOW_SMOOTH = 0.0012 # m: blur on the traced side window outline
GLASS_BLEND = 0.004 # m: the fitted screens fade into their frames over this
GLASS_EDGE_SMOOTH = 8 # px on the 4096 sheet (about 1.1 mm)
GLASS_MIN_AREA = 3000 # px: smaller dark bits aren't windows
GLASS = {"windscreen": (0.048, 0.127, 0.066), "rear window": (-0.102, -0.048, 0.062)}
# White shell: Tripo frame (front -Y, up +Z) rough wheel centres (y), the
# periscope (x, y, radius; bonnet above z), the dark window paint, and how close
# to the glass's own surface a face must be to be glass (m).
WHITE_WHEELS = [("FR", -1, -0.244), ("FL", 1, -0.244), ("RR", -1, 0.347), ("RL", 1, 0.347)]
WHITE_LIP_GAP = {"F": 0.003, "R": 0.007} # Tripo units: the arch's edge, this far outside its tyre
WHITE_CUT_R = 0.079 # Tripo units: the tyre is ~0.076, its arch from ~0.084
PERISCOPE = (-0.144, -0.2567, 0.0125); PERISCOPE_Z = 0.158
WIN_DARK = 0.2
WIN_TOL = 0.0015
WIN_EDGE = 0.003 # m: inside the outline this close to it, all glass
os.makedirs(out + "/livery", exist_ok=True)
os.makedirs(out + "/template", exist_ok=True)
SHAPE = SHAPE or out + "/template/shape.json"

bpy.ops.wm.read_factory_settings(use_empty=True)
if CACHED:
    bpy.ops.wm.open_mainfile(filepath=CACHE)
else:
    bpy.ops.import_scene.gltf(filepath=src)
obj = [o for o in bpy.context.scene.objects if o.type == "MESH"][0]
for o in list(bpy.context.scene.objects):
    if o != obj:
        bpy.data.objects.remove(o)
bpy.context.view_layer.objects.active = obj
obj.select_set(True)
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)


# --- the source maps, found from the material ------------------------------------
def upstream_image(socket):
    seen = set()
    todo = [l.from_node for l in socket.links]
    while todo:
        n = todo.pop()
        if n in seen:
            continue
        seen.add(n)
        if n.type == "TEX_IMAGE":
            return n.image
        for i in n.inputs:
            todo += [l.from_node for l in i.links]
    return None

src_mat = obj.active_material
bsdf = [n for n in src_mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"][0]
img_base = upstream_image(bsdf.inputs["Base Color"])
img_rm = upstream_image(bsdf.inputs["Roughness"])
img_normal = upstream_image(bsdf.inputs["Normal"])
print("MAPS", img_base.name, img_rm.name, img_normal.name)

# --- weld: Tripo splits every UV seam, which hides the tyres from the fit ------
if not CACHED:
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.remove_doubles(threshold=0.00005)
    bpy.ops.object.mode_set(mode="OBJECT")

# --- find the wheels on the full mesh (Blender frame: front -Y, up +Z) ----------
co = np.empty(len(obj.data.vertices) * 3)
obj.data.vertices.foreach_get("co", co)
co = co.reshape(-1, 3)
wheels = {}
for name, sx, yg in ([] if WHITE else [("FR", -1, -0.236), ("FL", 1, -0.236), ("RR", -1, 0.333), ("RL", 1, 0.333)]):
    m = (sx * co[:, 0] > 0.15) & (np.abs(co[:, 1] - yg) < 0.12)
    p = co[m]
    zmin_w = p[:, 2].min()
    rs = []
    for h in (0.004, 0.008, 0.012, 0.016):
        band = p[p[:, 2] < zmin_w + h]
        c = (band[:, 1].max() - band[:, 1].min()) / 2
        rs.append((c * c + h * h) / (2 * h))
        if h == 0.008:
            yc = (band[:, 1].max() + band[:, 1].min()) / 2
    r = float(np.median(rs))
    zc = zmin_w + r
    p = p[np.hypot(p[:, 1] - yc, p[:, 2] - zc) < r * 1.03]
    outer = (sx * p[:, 0]).max()
    wheels[name] = dict(sx=sx, yc=yc, zc=zc, r=r, outer=outer)
    print("WHEEL", name, "y=%.4f z=%.4f r=%.4f" % (yc, zc, r))
for name, sx, yg in (WHITE_WHEELS if WHITE and not CACHED else []):
    # The wheel's face (the outermost bit round its middle) gives the axle.
    yc, zc = yg, 0.077
    for _ in range(3):
        q = co[(np.hypot(co[:, 1] - yc, co[:, 2] - zc) < 0.015) & (sx * co[:, 0] > 0.17)]
        hx = (sx * q[:, 0]).max()
        face = q[sx * q[:, 0] > hx - 0.003]
        yc, zc = face[:, 1].mean(), face[:, 2].mean()
    r = zc # (the tyre stands on the ground)
    p = co[(sx * co[:, 0] > 0.15) & (np.abs(np.hypot(co[:, 1] - yc, co[:, 2] - zc) - r * 0.93) < r * 0.07)]
    outer = (sx * p[:, 0]).max()
    wheels[name] = dict(sx=sx, yc=yc, zc=zc, r=r, outer=outer)
    print("WHEEL", name, "y=%.4f z=%.4f r=%.4f outer=%.4f" % (yc, zc, r, outer))
del co

# --- decimate to the viewer's detail ------------------------------------------------
def decimate(o, faces):
    f0 = len(o.data.polygons)
    if f0 <= faces:
        return
    mod = o.modifiers.new("dec", "DECIMATE")
    mod.ratio = faces / f0
    mod.use_collapse_triangulate = True
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.modifier_apply(modifier=mod.name)
    print("FACES", f0, "->", len(o.data.polygons))

if CACHED:
    wheels = json.load(open(CACHE + ".json"))
    for name, w in wheels.items():
        print("WHEEL", name, w)
else:
    decimate(obj, HI_FACES)
    if CACHE:
        json.dump(wheels, open(CACHE + ".json", "w"))
        bpy.ops.wm.save_as_mainfile(filepath=CACHE, copy=True)

# --- the white shell: the periscope off the bonnet, the bonnet filled smooth ------
if WHITE:
    px_, py_, pr_ = PERISCOPE
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    uvl = bm.loops.layers.uv.active
    rad = lambda v: math.hypot(v.co.x - px_, v.co.y - py_)
    bm.normal_update()
    ring = [v for v in bm.verts if pr_ + 0.002 < rad(v) < pr_ + 0.0095 and v.co.z > PERISCOPE_Z
            and v.normal.z > 0.5 and v.co.y < -0.238]
    A = np.array([[1, v.co.x, v.co.y, v.co.x ** 2, v.co.x * v.co.y, v.co.y ** 2] for v in ring])
    coef = np.linalg.lstsq(A, np.array([v.co.z for v in ring]), rcond=None)[0]
    bonnet = lambda x, y: float(coef @ np.array([1, x, y, x * x, x * y, y * y]))
    res_ = np.array([v.co.z - bonnet(v.co.x, v.co.y) for v in ring])
    uv_ok = ring[0].link_loops[0][uvl].uv.copy() # (white paint next to it)
    junk = [f for f in bm.faces if any(rad(v) < pr_ and v.co.z > PERISCOPE_Z for v in f.verts)]
    bmesh.ops.delete(bm, geom=junk, context="FACES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    bnd = [e for e in bm.edges if e.is_boundary and all(rad(v) < pr_ + 0.015 and v.co.z > PERISCOPE_Z - 0.01 for v in e.verts)]
    key_ = lambda v: (round(v.co.x, 6), round(v.co.y, 6), round(v.co.z, 6))
    old_ = {key_(v) for v in bm.verts if rad(v) < pr_ + 0.03}
    new = bmesh.ops.holes_fill(bm, edges=bnd, sides=0)["faces"]
    print("PERISCOPE hole edges", len(bnd), "filled", len(new))
    tri = bmesh.ops.triangulate(bm, faces=new)["faces"]
    bmesh.ops.subdivide_edges(bm, edges=list({e for f in tri for e in f.edges}), cuts=3, use_grid_fill=True)
    patch_v = [v for v in bm.verts if rad(v) < pr_ + 0.02 and v.co.z > PERISCOPE_Z - 0.02 and key_(v) not in old_]
    for _ in range(10):
        bmesh.ops.smooth_laplacian_vert(bm, verts=patch_v, lambda_factor=0.5, lambda_border=0.0,
            use_x=True, use_y=True, use_z=False, preserve_volume=False)
        for v in patch_v:
            v.co.z = bonnet(v.co.x, v.co.y)
    pset = set(patch_v)
    pf = [f for f in bm.faces if any(v in pset for v in f.verts)]
    bm.normal_update()
    bmesh.ops.reverse_faces(bm, faces=[f for f in pf if f.normal.z < 0]) # (the fill can face down)
    for f in pf:
        for l in f.loops:
            l[uvl].uv = uv_ok
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.update()
    print("PERISCOPE removed", len(junk), "faces; bonnet fit rms %.2f (Tripo mm)" % (np.sqrt((res_ ** 2).mean()) * 1000),
          "patch verts", len(patch_v))

if WHITE and LO:
    decimate(obj, LO_FACES)


def cut_polyline(bm, cand, pts, plane_of, to2d, ok):
    """Cuts the closed line pts (2D, as to2d sees the mesh) into the faces
    cand, so the line becomes edges of the mesh. Faces made by the cuts are
    cut too."""
    cell = 0.004
    def bbox(f):
        q = [to2d(v.co) for v in f.verts]
        us = [a for a, _ in q]; vs = [b for _, b in q]
        return min(us), max(us), min(vs), max(vs)
    grid = {}
    def add(f):
        b = bbox(f)
        for i in range(int(b[0] // cell), int(b[1] // cell) + 1):
            for j in range(int(b[2] // cell), int(b[3] // cell) + 1):
                grid.setdefault((i, j), set()).add(f)
    for f in cand:
        add(f)
    n = len(pts); ncut = 0
    for k in range(n):
        p, q = pts[k], pts[(k + 1) % n]
        u0, u1 = min(p[0], q[0]) - 1e-4, max(p[0], q[0]) + 1e-4
        v0, v1 = min(p[1], q[1]) - 1e-4, max(p[1], q[1]) + 1e-4
        near = set()
        for i in range(int(u0 // cell), int(u1 // cell) + 1):
            for j in range(int(v0 // cell), int(v1 // cell) + 1):
                near |= grid.get((i, j), set())
        faces = []
        for f in near:
            if not f.is_valid or not ok(f):
                continue
            b = bbox(f)
            if b[0] <= u1 and b[1] >= u0 and b[2] <= v1 and b[3] >= v0:
                faces.append(f)
        if not faces:
            continue
        co_, no_ = plane_of(p, q)
        if no_.length < 1e-9:
            continue
        no_ = no_.normalized()
        geom = list({e for f in faces for e in f.edges}) + faces + list({v for f in faces for v in f.verts})
        res = bmesh.ops.bisect_plane(bm, geom=geom, plane_co=co_, plane_no=no_, dist=0.000005)
        for e in res["geom_cut"]:
            if isinstance(e, bmesh.types.BMEdge):
                for f in e.link_faces:
                    add(f)
        ncut += len(faces)
    return ncut


def arch_cut(bm, liner, name, sx, yc, zc, outer):
    """A wheel arch as on a real shell: a circle round the axle, cut clean
    through the body's side. Behind it, a plain dark well."""
    N = 240; Rc = WHITE_ARCH_R
    ang = np.arange(N) * 2 * np.pi / N
    pts = np.stack([yc + Rc * np.cos(ang), zc + Rc * np.sin(ang)], 1)
    inx = lambda c: outer - 0.09 < sx * c.x < outer + 0.012
    m = 0.03 if LO else 0.008
    cand = set()
    for f in bm.faces:
        c = f.calc_center_median()
        if inx(c) and abs(math.hypot(c.y - yc, c.z - zc) - Rc) < m:
            cand.add(f)
    ncut = cut_polyline(bm, cand, pts,
        lambda p, q: (Vector((0, p[0], p[1])), Vector((0, -(q[1] - p[1]), q[0] - p[0]))),
        lambda co: (co.y, co.z), lambda f: inx(f.calc_center_median()))
    def inside(c):
        a = math.atan2(c.z - zc, c.y - yc) % (2 * math.pi)
        k = int(a / (2 * math.pi / N)) % N
        p, q = pts[k], pts[(k + 1) % N]
        return (q[0] - p[0]) * (c.z - p[1]) - (q[1] - p[1]) * (c.y - p[0]) > 0
    junk = []
    for f in bm.faces:
        c = f.calc_center_median()
        if inx(c) and inside(c):
            junk.append(f)
    bmesh.ops.delete(bm, geom=junk, context="FACES")
    rin = Rc * math.cos(math.pi / N)
    rad = lambda v: math.hypot(v.co.y - yc, v.co.z - zc)
    bnd = [e for e in bm.edges if e.is_boundary and all(inx(v.co) and rad(v) < Rc + 0.01 for v in e.verts)]
    rr_ = np.array([rad(v) for e in bnd for v in e.verts]) if bnd else np.zeros(1)
    print("ARCH", name, "open edges near", len(bnd), "radius min %.5f max %.5f, on the circle %d" % (
        rr_.min(), rr_.max(), int(((rr_ > rin - 3e-5) & (rr_ < Rc + 3e-5)).sum() // 2)))
    edges = [e for e in bm.edges if e.is_boundary
             and all(rin - 3e-5 < rad(v) < Rc + 3e-5 and outer - 0.085 < sx * v.co.x < outer + 0.012 for v in e.verts)]
    for e in edges:
        e.smooth = False
    res = bmesh.ops.extrude_edge_only(bm, edges=edges)
    nv = [g for g in res["geom"] if isinstance(g, bmesh.types.BMVert)]
    ne = [g for g in res["geom"] if isinstance(g, bmesh.types.BMEdge) and all(v in set(nv) for v in g.verts)]
    xe = sx * (outer - 0.09)
    for v in nv:
        v.co.x = xe
    tube = {f for v in nv for f in v.link_faces}
    cv = bm.verts.new((xe, yc, zc))
    cap = [bm.faces.new((e.verts[0], e.verts[1], cv)) for e in ne]
    bm.normal_update()
    for f in tube:
        f[liner] = 1; f.smooth = True
        c = f.calc_center_median()
        if f.normal.y * (c.y - yc) + f.normal.z * (c.z - zc) > 0:
            f.normal_flip()
    for f in cap:
        f[liner] = 1
        if sx * f.normal.x < 0:
            f.normal_flip()
    print("ARCH", name, "circle r %.4f cut through %d faces, %d removed, edge %d, well %d + %d" % (
        Rc, ncut, len(junk), len(edges), len(tube), len(cap)))


# --- take the wheels out: the game fits its own at these pivots --------------------
bpy.ops.object.mode_set(mode="EDIT")
bm = bmesh.from_edit_mesh(obj.data)
LINER = bm.faces.layers.int.new("liner") if WHITE else None
ZC_ALL = sum(w["zc"] for w in wheels.values()) / max(len(wheels), 1)
for name, w in wheels.items():
    sx, yc, zc, r, outer = w["sx"], w["yc"], w["zc"], w["r"], w["outer"]
    if WHITE:
        arch_cut(bm, LINER, name, sx, yc, ZC_ALL, outer)
        continue
    def cyl(v):
        x, y, z = v.co
        if WHITE:
            return math.hypot(y - yc, z - zc) < WHITE_CUT_R and outer - 0.09 < sx * x <= outer + 0.01
        return math.hypot(y - yc, z - zc) < r * ARCH_CUT and outer - (0.075 if name[0] == "F" else 0.15) < sx * x <= outer + 0.001
    def liner(f):
        # (white shell) the arch's own liner, facing the tyre: kept,
        if not WHITE:
            return False
        c = f.calc_center_median()
        dy, dz = c.y - yc, c.z - zc
        d = math.hypot(dy, dz)
        # (and anything outside the tyre's own radius)
        return d > r + 0.0005 or (d > r * 0.97 and (f.normal.y * dy + f.normal.z * dz) / max(d, 1e-9) < -0.3)
    junk = [f for f in bm.faces if any(cyl(v) for v in f.verts) and not liner(f)]
    bmesh.ops.delete(bm, geom=junk, context="FACES")
    if WHITE:
        # Where Tripo's tyre ran into the arch lip the edge is ragged (the
        # tyre hid it): trimmed to a clean circle just outside the tyre.
        rc = r + WHITE_LIP_GAP[name[0]]
        rad = lambda v: math.hypot(v.co.y - yc, v.co.z - zc)
        outside = lambda v: sx * v.co.x > outer - 0.09
        trim = [f for f in bm.faces if any(outside(v) and rad(v) < rc for v in f.verts)]
        bmesh.ops.delete(bm, geom=trim, context="FACES")
        snapped = 0
        for v in bm.verts:
            if v.link_faces and v.is_boundary and outside(v) and rad(v) < rc + 0.002:
                d = rad(v)
                v.co.y = yc + (v.co.y - yc) * rc / d
                v.co.z = zc + (v.co.z - zc) * rc / d
                snapped += 1
        print("ARCH", name, "lip trimmed", len(trim), "faces, snapped", snapped)
bmesh.update_edit_mesh(obj.data)
bpy.ops.mesh.select_all(action="DESELECT")
bpy.ops.mesh.select_loose()
bpy.ops.mesh.delete(type="VERT")
bpy.ops.object.mode_set(mode="OBJECT")
obj.name = "Body"

# --- scale, turn, place: +X forward, +Y left, +Z up (glTF +x fwd, +y up, +z right)
wb = ((wheels["RL"]["yc"] + wheels["RR"]["yc"]) - (wheels["FL"]["yc"] + wheels["FR"]["yc"])) / 2
s = (CAR_A + CAR_B) / wb
yf = (wheels["FL"]["yc"] + wheels["FR"]["yc"]) / 2
M = Matrix.Rotation(math.radians(90), 4, "Z") @ Matrix.Translation((0, -yf * s, 0)) @ Matrix.Scale(s, 4)
M = Matrix.Translation((CAR_A, 0, 0)) @ M
obj.matrix_world = M @ obj.matrix_world
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
# The axles go at the real tyres' radius (64 mm tyres: 32 mm); Tripo's moulded
# tyres were bigger, so the body comes down to centre its arches on them.
WHEEL_R = 0.032
pivots = {}
for name, w in wheels.items():
    pivots[name] = M @ Vector((w["sx"] * (w["outer"] - 0.03), w["yc"], w["zc"]))
drop = sum(c.z for c in pivots.values()) / len(pivots) - WHEEL_R
obj.location.z -= drop
bpy.ops.object.transform_apply(location=True)
for name, c in pivots.items():
    e = bpy.data.objects.new("Wheel" + name, None)
    bpy.context.scene.collection.objects.link(e)
    e.location = (c.x, c.y, WHEEL_R)
    print("PIVOT", name, "gltf x=%.4f y=%.4f z=%.4f (Tripo axle %.4f)" % (c.x, WHEEL_R, -c.y, c.z - drop))
print("SIZE", tuple(round(v, 4) for v in obj.dimensions))

def hull(pts):
    pts = sorted(set(map(tuple, pts)))
    def half(ps):
        h = []
        for p_ in ps:
            while len(h) >= 2 and (h[-1][0] - h[-2][0]) * (p_[1] - h[-2][1]) - (h[-1][1] - h[-2][1]) * (p_[0] - h[-2][0]) <= 0:
                h.pop()
            h.append(p_)
        return h
    lo_, hi_ = half(pts), half(pts[::-1])
    return np.array(lo_[:-1] + hi_[:-1], dtype=np.float64)


def chaikin(poly, n):
    for _ in range(n):
        a_, b_ = poly, np.roll(poly, -1, 0)
        poly = np.empty((len(a_) * 2, 2))
        poly[0::2] = 0.75 * a_ + 0.25 * b_
        poly[1::2] = 0.25 * a_ + 0.75 * b_
    return poly


screen_fit = {}

if not WHITE:
    # --- the arches: Tripo's own, squeezed round the real tyres ----------------------
    # Tripo's arches are smooth and round but sized for its bigger tyres. Each is
    # pulled in about its axle (a smooth radial warp in the side view) until its lip
    # is ARCH_GAP clear of the real tyre, fading out by ARCH_FAR from the axle and
    # towards the middle of the car. Nothing is cut or added, so it stays smooth.
    from mathutils.bvhtree import BVHTree
    vco_ = np.empty(len(obj.data.vertices) * 3); obj.data.vertices.foreach_get("co", vco_); vco_ = vco_.reshape(-1, 3)
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bvh = BVHTree.FromBMesh(bm)
    R_NEW = WHEEL_R + ARCH_GAP
    for name, c in pivots.items():
        side = 1.0 if c.y > 0 else -1.0
        cx, cz = c.x, WHEEL_R
        # The lip: where a look from the side first meets the body, round the top.
        lips = []
        for th in range(20, 161, 5):
            t = math.radians(th)
            for r in np.arange(0.030, 0.07, 0.0005):
                loc, nrm, idx, dist = bvh.ray_cast(Vector((cx + r * math.cos(t), side * 0.4, cz + r * math.sin(t))), Vector((0, -side, 0)))
                if loc is not None and side * loc.y > side * c.y - 0.02:
                    lips.append(r)
                    break
        r_old = float(np.median(lips))
        dx, dz = vco_[:, 0] - cx, vco_[:, 2] - cz
        r = np.hypot(dx, dz)
        r2 = np.where(r < r_old, r * R_NEW / r_old,
                      np.where(r < ARCH_FAR, R_NEW + (r - r_old) * (ARCH_FAR - R_NEW) / (ARCH_FAR - r_old), r))
        # Full on the outer side of the car, none from 50 mm in.
        depth = side * vco_[:, 1] - (side * c.y - 0.05)
        w = np.clip(depth / 0.025, 0, 1)
        # Below the axle only fore and aft (so the sills stay on the floor).
        sn = dz / np.maximum(r, 1e-9)
        wz = w * np.clip((sn + 0.3) / 0.6, 0, 1)
        k = np.where(r > 1e-9, (r2 - r) / np.maximum(r, 1e-9), 0.0)
        vco_[:, 0] = cx + dx * (1 + k * w)
        vco_[:, 2] = cz + dz * (1 + k * wz)
        print("ARCH", name, "lip %.1f mm -> %.1f mm (tyre %.1f)" % (r_old * 1000, R_NEW * 1000, WHEEL_R * 1000))
    bm.free()
    obj.data.vertices.foreach_set("co", vco_.ravel())
    obj.data.update()

    # A clean edge: anything left inside the new circle (bits of Tripo's tyre)
    # goes, and the edge is snapped onto the circle.
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    for name, c in pivots.items():
        side = 1.0 if c.y > 0 else -1.0
        cx, cz = c.x, WHEEL_R
        near = lambda v: side * v.co.y > side * c.y - 0.05
        rad = lambda v: math.hypot(v.co.x - cx, v.co.z - cz)
        inside = [f for f in bm.faces if any(near(v) and rad(v) < R_NEW + 0.0008 for v in f.verts)]
        bmesh.ops.delete(bm, geom=inside, context="FACES")
        loose = [v for v in bm.verts if not v.link_faces]
        bmesh.ops.delete(bm, geom=loose, context="VERTS")
        snapped = 0
        for v in bm.verts:
            if near(v) and v.is_boundary and rad(v) < R_NEW + 0.0025:
                d = rad(v)
                v.co.x = cx + (v.co.x - cx) * R_NEW / d
                v.co.z = cz + (v.co.z - cz) * R_NEW / d
                snapped += 1
        print("ARCH", name, "trimmed", len(inside), "faces, edge verts snapped", snapped)
        # Smooth the lip: the edge as a line (in and out), then a band of the
        # bodywork round it, the edge held on the circle.
        edge = [v for v in bm.verts if near(v) and v.is_boundary and rad(v) < R_NEW + 0.0004]
        eset = set(edge)
        for _ in range(ARCH_LIP_SMOOTH):
            ys = {}
            for v in edge:
                nb = [e.other_vert(v) for e in v.link_edges if e.is_boundary and e.other_vert(v) in eset]
                if nb:
                    ys[v] = 0.5 * v.co.y + 0.5 * sum(n.co.y for n in nb) / len(nb)
            for v, y in ys.items():
                v.co.y = y
        band = [v for v in bm.verts if near(v) and not v.is_boundary and rad(v) < R_NEW + ARCH_LIP_BAND]
        for _ in range(ARCH_LIP_SMOOTH):
            bmesh.ops.smooth_laplacian_vert(bm, verts=band, lambda_factor=0.5, lambda_border=0.0,
                use_x=True, use_y=True, use_z=True, preserve_volume=False)
        for v in band: # (nothing may creep inside the circle)
            d = rad(v)
            if d < R_NEW:
                v.co.x = cx + (v.co.x - cx) * R_NEW / d
                v.co.z = cz + (v.co.z - cz) * R_NEW / d
        print("ARCH", name, "lip smoothed: edge", len(edge), "band", len(band))
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.update()

    # --- the glass: one smooth surface each ---------------------------------------
    vco_ = np.empty(len(obj.data.vertices) * 3); obj.data.vertices.foreach_get("co", vco_); vco_ = vco_.reshape(-1, 3)
    vn_ = np.empty(len(obj.data.vertices) * 3); obj.data.vertices.foreach_get("normal", vn_); vn_ = vn_.reshape(-1, 3)


    GLASS_BULGE = 0.0015 # outward, at the middle (a real screen is convex)


    def edge_curve(sel, ys, zs, hw):
        """z(y) along one edge of the glass: the highest point in 4 mm bins, fitted
        as z = p + q y^2 with q <= 0 (crowned)."""
        bins = np.arange(-hw, hw + 1e-9, 0.004)
        yc, zc = [], []
        for b0 in bins:
            m = sel & (ys >= b0) & (ys < b0 + 0.004)
            if m.any():
                yc.append(b0 + 0.002); zc.append(zs[m].max())
        yc, zc = np.array(yc), np.array(zc)
        A = np.stack([np.ones_like(yc), yc * yc], 1)
        (p, q), *_ = np.linalg.lstsq(A, zc, rcond=None)
        if q > 0:
            p, q = zc.mean(), 0.0
        return p, q

    under_glass = np.zeros(len(vco_), dtype=bool)
    screen_fit = {}
    for name, (x0, x1, hw) in GLASS.items():
        xs, ys, zs = vco_[:, 0], vco_[:, 1], vco_[:, 2]
        # (the fit reaches GLASS_BLEND past the glass, fading into the frame)
        box = (xs > x0 - GLASS_BLEND) & (xs < x1 + GLASS_BLEND) & (np.abs(ys) < hw + GLASS_BLEND) & (zs > 0.055)
        # Its frame: the edge rows 4 to 9 mm in from each end.
        ea, eb = x0 + 0.0065, x1 - 0.0065
        pa, qa = edge_curve(box & (np.abs(xs - ea) < 0.0025) & (np.abs(ys) < hw - 0.004), ys, zs, hw)
        pb, qb = edge_curve(box & (np.abs(xs - eb) < 0.0025) & (np.abs(ys) < hw - 0.004), ys, zs, hw)
        X, Y = xs[box], ys[box]
        t = np.clip((X - ea) / (eb - ea), -0.15, 1.15)
        za = pa + qa * Y * Y
        zb = pb + qb * Y * Y
        fit = za * (1 - t) + zb * t + GLASS_BULGE * 4 * t * (1 - t) * np.clip(1 - (Y / hw) ** 2, 0, 1)
        screen_fit[name] = (x0, x1, hw, ea, eb, pa, qa, pb, qb)
        edge = np.minimum.reduce([X - x0, x1 - X, hw - np.abs(Y)])
        w = np.clip((edge + GLASS_BLEND) / GLASS_BLEND, 0, 1)
        # Tripo's steps under the glass go (it's see-through now).
        inner = np.minimum.reduce([X - x0, x1 - X, hw - np.abs(Y)]) > 0.004
        ub = np.where(box)[0][inner & (zs[box] < fit - 0.0025)]
        under_glass[ub] = True
        near = np.abs(zs[box] - fit) < 0.004
        if name == "windscreen":
            # Tripo's gutter along its foot: lifted up into the glass, which then
            # meets the bonnet.
            near |= (X > x1 - 0.012) & (zs[box] > fit - 0.010) & (zs[box] < fit + 0.004)
        w *= near
        vco_[box, 2] = zs[box] * (1 - w) + fit * w
        print("GLASS", name, "edges z %.1f / %.1f mm, crown %.2f / %.2f mm" % (pa * 1000, pb * 1000,
              -qa * hw * hw * 1000, -qb * hw * hw * 1000), "moved", int((w > 0).sum()))
    obj.data.vertices.foreach_set("co", vco_.ravel())
    obj.data.update()
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.verts.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[bm.verts[i] for i in np.where(under_glass)[0]], context="VERTS")
    bm.to_mesh(obj.data)
    bm.free()
    print("GLASS removed under it", int(under_glass.sum()), "verts")

    # --- smooth the glasshouse ------------------------------------------------------
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    cab = [v for v in bm.verts if CABIN_X[0] < v.co.x < CABIN_X[1] and v.co.z > CABIN_Z]
    for _ in range(CABIN_SMOOTH):
        bmesh.ops.smooth_laplacian_vert(bm, verts=cab, lambda_factor=0.6, lambda_border=0.0,
            use_x=True, use_y=True, use_z=True, preserve_volume=True)
    bm.to_mesh(obj.data)
    bm.free()

def face_arrays(m):
    n = len(m.polygons)
    c = np.empty(n * 3); m.polygons.foreach_get("center", c)
    nn = np.empty(n * 3); m.polygons.foreach_get("normal", nn)
    return c.reshape(-1, 3), nn.reshape(-1, 3)

def in_poly(px, pz, poly):
    inside = np.zeros(len(px), dtype=bool)
    a_, b_ = poly, np.roll(poly, -1, 0)
    for (ax_, az_), (bx_, bz_) in zip(a_, b_):
        if az_ == bz_:
            continue
        cond = (az_ > pz) != (bz_ > pz)
        xi = ax_ + (pz - az_) * (bx_ - ax_) / (bz_ - az_)
        inside ^= cond & (px < xi)
    return inside


if not WHITE:
    # --- the windows: outlines cut into the mesh -----------------------------------
    # A window's edge is a cut through the mesh, so it's sharp whatever the
    # livery: straight cuts round the windscreen and rear window, and for the side
    # windows a smooth outline traced from Tripo's dark glass paint (the same for
    # both sides). Every face inside is glass.
    me = obj.data
    iw, ih = img_base.size
    bpx = np.empty(iw * ih * 4, dtype=np.float32); img_base.pixels.foreach_get(bpx); bpx = bpx.reshape(ih, iw, 4)


    cent0, norm0 = face_arrays(me)
    ls0 = np.empty(len(me.polygons), dtype=np.int64); me.polygons.foreach_get("loop_start", ls0)
    lt0 = np.empty(len(me.polygons), dtype=np.int64); me.polygons.foreach_get("loop_total", lt0)
    tuv0 = np.empty(len(me.loops) * 2); me.uv_layers[0].data.foreach_get("uv", tuv0); tuv0 = tuv0.reshape(-1, 2)
    fuv0 = np.add.reduceat(tuv0, ls0) / lt0[:, None]
    fc0 = bpx[np.clip((fuv0[:, 1] % 1 * ih).astype(int), 0, ih - 1), np.clip((fuv0[:, 0] % 1 * iw).astype(int), 0, iw - 1), :3]
    dark0 = fc0.max(1) < 0.18
    side_c = ((cent0[:, 0] > CABIN_X[0]) & (cent0[:, 0] < CABIN_X[1]) & (cent0[:, 2] > CABIN_Z - 0.004)
              & (np.abs(norm0[:, 1]) > 0.45) & (np.abs(cent0[:, 1]) > 0.03))
    pts = cent0[side_c & dark0][:, [0, 2]]
    # On a 0.25 mm grid in the side view (x, z), smoothed, its main area's hull.
    G_ = 0.00025
    gx0, gz0 = pts.min(0) - 0.004
    gw = int((pts[:, 0].max() + 0.004 - gx0) / G_) + 1; gh = int((pts[:, 1].max() + 0.004 - gz0) / G_) + 1
    grid = np.zeros((gh, gw), dtype=np.float32)
    np.add.at(grid, (((pts[:, 1] - gz0) / G_).astype(int), ((pts[:, 0] - gx0) / G_).astype(int)), 1.0)
    pad = max(gh, gw); pad = 1 << int(np.ceil(np.log2(pad + 64)))
    big = np.zeros((pad, pad), dtype=np.float32); big[:gh, :gw] = grid
    fq = np.fft.fftfreq(pad); gk = np.exp(-2 * (np.pi * (SIDE_WINDOW_SMOOTH / G_) * fq) ** 2)
    blurred = np.fft.irfft2(np.fft.rfft2(big) * gk[:, None] * gk[None, :pad // 2 + 1], s=big.shape)[:gh, :gw]
    on = blurred > blurred.max() * 0.25
    zs_, xs_ = np.nonzero(on)
    hp = hull(np.stack([gx0 + (xs_ + 0.5) * G_, gz0 + (zs_ + 0.5) * G_], 1)) # (x, z)
    # Even points along it, every 2.5 mm, then the corners rounded.
    seg = np.r_[0, np.cumsum(np.linalg.norm(np.diff(np.vstack([hp, hp[:1]]), axis=0), axis=1))]
    loop_ = np.vstack([hp, hp[:1]])
    side_poly = np.array([[np.interp(d, seg, loop_[:, 0]), np.interp(d, seg, loop_[:, 1])]
                          for d in np.arange(0, seg[-1], 0.0025)])
    side_poly = chaikin(side_poly, 1)
    print("WINDOW side outline", len(side_poly), "points, x %.1f..%.1f z %.1f..%.1f mm" % (
        side_poly[:, 0].min() * 1000, side_poly[:, 0].max() * 1000, side_poly[:, 1].min() * 1000, side_poly[:, 1].max() * 1000))


    def windows_of(c, n):
        """Which faces (centres c, normals n) are window glass."""
        g = np.zeros(len(c), dtype=bool)
        for (x0, x1, hw) in GLASS.values():
            g |= ((c[:, 0] > x0 + WIN_INSET) & (c[:, 0] < x1 - WIN_INSET) & (np.abs(c[:, 1]) < hw - WIN_INSET)
                  & (n[:, 2] > 0.2) & (c[:, 2] > 0.06))
        g |= (in_poly(c[:, 0], c[:, 2], side_poly) & (np.abs(n[:, 1]) > 0.3) & (np.abs(c[:, 1]) > 0.03)
              & (c[:, 2] > CABIN_Z - 0.01))
        return g

    bm = bmesh.new()
    bm.from_mesh(me)


    def cut(plane_co, plane_no, pick):
        faces = [f for f in bm.faces if pick(f)]
        if not faces:
            return 0
        geom = list({e for f in faces for e in f.edges}) + faces + list({v for f in faces for v in f.verts})
        bmesh.ops.bisect_plane(bm, geom=geom, plane_co=plane_co, plane_no=plane_no, dist=0.000005)
        return len(faces)

    ncut = 0
    for (x0, x1, hw) in GLASS.values():
        a, b, h = x0 + WIN_INSET, x1 - WIN_INSET, hw - WIN_INSET
        near_screen = lambda f, a=a, b=b, h=h: (f.normal.z > 0.1 and f.calc_center_median().z > 0.055
            and a - 0.003 < f.calc_center_median().x < b + 0.003 and abs(f.calc_center_median().y) < h + 0.003)
        for co, no, keep in (((a, 0, 0), (1, 0, 0), lambda f, a=a: abs(f.calc_center_median().x - a) < 0.003),
                             ((b, 0, 0), (1, 0, 0), lambda f, b=b: abs(f.calc_center_median().x - b) < 0.003),
                             ((0, h, 0), (0, 1, 0), lambda f, h=h: abs(f.calc_center_median().y - h) < 0.003),
                             ((0, -h, 0), (0, 1, 0), lambda f, h=h: abs(f.calc_center_median().y + h) < 0.003)):
            ncut += cut(Vector(co), Vector(no), lambda f, keep=keep: near_screen(f) and keep(f))
    loop_ = np.vstack([side_poly, side_poly[:1]])
    for i in range(len(side_poly)):
        (px_, pz_), (qx_, qz_) = loop_[i], loop_[i + 1]
        d = Vector((qx_ - px_, 0, qz_ - pz_)); ln = d.length
        if ln < 1e-6:
            continue
        d /= ln
        nrm_ = Vector((-d.z, 0, d.x))
        def pick(f, px_=px_, pz_=pz_, d=d, ln=ln):
            if abs(f.normal.y) < 0.2:
                return False
            c = f.calc_center_median()
            if abs(c.y) < 0.03:
                return False
            rx, rz = c.x - px_, c.z - pz_
            along = rx * d.x + rz * d.z
            return -0.0015 < along < ln + 0.0015 and abs(rx * nrm_.x + rz * nrm_.z) < 0.002
        ncut += cut(Vector((px_, 0, pz_)), nrm_, pick)
    bm.to_mesh(me)
    bm.free()
    me.update()
    c1, n1 = face_arrays(me)
    print("WINDOW cuts through", ncut, "faces; glass faces", int(windows_of(c1, n1).sum()))
if WHITE:
    # The windows: Tripo's dark window paint, each window's outline the convex
    # hull of its paint, seen from above (windscreen, rear window) or from the
    # side (side windows). The outline is cut into the mesh, so the edge is
    # sharp; the faces inside it on the glass's own surface are the glass.
    me = obj.data
    iw, ih = img_base.size
    bpx = np.empty(iw * ih * 4, dtype=np.float32); img_base.pixels.foreach_get(bpx); bpx = bpx.reshape(ih, iw, 4)
    cent0, norm0 = face_arrays(me)
    ls0 = np.empty(len(me.polygons), dtype=np.int64); me.polygons.foreach_get("loop_start", ls0)
    lt0 = np.empty(len(me.polygons), dtype=np.int64); me.polygons.foreach_get("loop_total", lt0)
    tuv0 = np.empty(len(me.loops) * 2); me.uv_layers[0].data.foreach_get("uv", tuv0); tuv0 = tuv0.reshape(-1, 2)
    fuv0 = np.add.reduceat(tuv0, ls0) / lt0[:, None]
    fc0 = bpx[np.clip((fuv0[:, 1] % 1 * ih).astype(int), 0, ih - 1), np.clip((fuv0[:, 0] % 1 * iw).astype(int), 0, iw - 1), :3]
    zmax_ = cent0[:, 2].max()
    _vc0 = np.empty(len(me.vertices) * 3); me.vertices.foreach_get("co", _vc0); _vc0 = _vc0.reshape(-1, 3)
    _lv0 = np.empty(len(me.loops), dtype=np.int64); me.loops.foreach_get("vertex_index", _lv0)
    def samples(f):
        """Points all over the faces f: corners, edge middles, centre."""
        a, b, c = (_vc0[_lv0[ls0[f] + k]] for k in range(3))
        return np.concatenate([cent0[f], a, b, c, (a + b) / 2, (b + c) / 2, (c + a) / 2, (a + b + cent0[f]) / 3,
                               (b + c + cent0[f]) / 3, (c + a + cent0[f]) / 3])
    dark0 = (fc0.max(1) < WIN_DARK) & (cent0[:, 2] > zmax_ * 0.5)

    def grow(m, k):
        for _ in range(k):
            g_ = m.copy()
            g_[1:] |= m[:-1]; g_[:-1] |= m[1:]; g_[:, 1:] |= m[:, :-1]; g_[:, :-1] |= m[:, 1:]
            m = g_
        return m

    def comps2d(pts, cell=0.001, open_=0):
        """Patches of points, biggest first. open_: strips narrower than
        about 2 * open_ mm (the wipers) are left out."""
        o = pts.min(0) - (2 + open_) * cell
        ij = ((pts - o) / cell).astype(int)
        shp = tuple(ij.max(0) + 3 + open_)
        occ = np.zeros(shp, dtype=bool); occ[ij[:, 0], ij[:, 1]] = True
        occ = ~grow(~grow(occ, 1), 1) # (close pinholes)
        if open_:
            occ = grow(~grow(~occ, open_), open_) & occ
        d = grow(occ, 1)
        lab = np.zeros(shp, dtype=np.int32); n = 0
        for i, j in zip(*np.nonzero(d)):
            if lab[i, j]:
                continue
            n += 1; lab[i, j] = n; stack = [(i, j)]
            while stack:
                a_, b_ = stack.pop()
                for a2, b2 in ((a_ + 1, b_), (a_ - 1, b_), (a_, b_ + 1), (a_, b_ - 1)):
                    if 0 <= a2 < shp[0] and 0 <= b2 < shp[1] and d[a2, b2] and not lab[a2, b2]:
                        lab[a2, b2] = n; stack.append((a2, b2))
        pl = lab[ij[:, 0], ij[:, 1]] * occ[ij[:, 0], ij[:, 1]]
        sizes = np.bincount(pl, minlength=n + 1); sizes[0] = 0
        return [np.where(pl == k)[0] for k in np.argsort(-sizes) if sizes[k] > 0]

    def trace(m):
        """The outer boundary of a blob (Moore neighbour tracing), as cells."""
        pad = np.zeros((m.shape[0] + 2, m.shape[1] + 2), dtype=bool); pad[1:-1, 1:-1] = m
        r0, c0 = np.argwhere(pad)[0]
        nb = [(0, -1), (-1, -1), (-1, 0), (-1, 1), (0, 1), (1, 1), (1, 0), (1, -1)]
        path = [(r0, c0)]; cur = (r0, c0); back = 0
        for _ in range(8 * m.size):
            for k in range(1, 9):
                d_ = (back + k) % 8
                r, c = cur[0] + nb[d_][0], cur[1] + nb[d_][1]
                if pad[r, c]:
                    pd = (back + k - 1) % 8
                    br, bc = cur[0] + nb[pd][0], cur[1] + nb[pd][1]
                    cur = (r, c); back = nb.index((br - r, bc - c))
                    break
            else:
                break
            if cur == (r0, c0):
                break
            path.append(cur)
        return np.array(path, dtype=np.float64) - 1

    def outline(p2, open_=0, cell=0.0005):
        """A window's outline: its paint drawn on a 0.5 mm grid, softened, its
        edge traced and smoothed into a clean line."""
        o = p2.min(0) - 0.006
        ij = ((p2 - o) / cell).astype(int)
        shp = tuple(ij.max(0) + int(0.012 / cell))
        m = np.zeros(shp, dtype=bool); m[ij[:, 0], ij[:, 1]] = True
        m = ~grow(~grow(m, 2), 2)
        if open_:
            m = grow(~grow(~m, open_), open_) & m
        # Softened (1 mm) and cut at half: the edge, free of the face steps.
        n_ = 1 << int(np.ceil(np.log2(max(shp) + 16)))
        big = np.zeros((n_, n_), dtype=np.float32); big[:shp[0], :shp[1]] = m
        fq = np.fft.fftfreq(n_); gk = np.exp(-2 * (np.pi * (0.001 / cell) * fq) ** 2)
        m = np.fft.irfft2(np.fft.rfft2(big) * gk[:, None] * gk[None, :n_ // 2 + 1], s=big.shape)[:shp[0], :shp[1]] > 0.5
        # (the biggest piece only)
        lab = np.zeros(shp, dtype=np.int32); nlab = 0; best = (0, 0)
        for i, j in zip(*np.nonzero(m)):
            if lab[i, j]:
                continue
            nlab += 1; lab[i, j] = nlab; stack = [(i, j)]; cnt = 0
            while stack:
                a_, b_ = stack.pop(); cnt += 1
                for a2, b2 in ((a_ + 1, b_), (a_ - 1, b_), (a_, b_ + 1), (a_, b_ - 1)):
                    if 0 <= a2 < shp[0] and 0 <= b2 < shp[1] and m[a2, b2] and not lab[a2, b2]:
                        lab[a2, b2] = nlab; stack.append((a2, b2))
            best = max(best, (cnt, nlab))
        hp = o + (trace(lab == best[1]) + 0.5) * cell
        # Smoothed along its length (1.5 mm), wrapping round.
        k = len(hp); fq = np.fft.fftfreq(k)
        sm = np.exp(-2 * (np.pi * (0.0015 / cell) * fq) ** 2)
        hp = np.stack([np.fft.ifft(np.fft.fft(hp[:, a_]) * sm).real for a_ in (0, 1)], 1)
        loop_ = np.vstack([hp, hp[:1]])
        seg = np.r_[0, np.cumsum(np.linalg.norm(np.diff(loop_, axis=0), axis=1))]
        poly = np.stack([np.interp(np.arange(0, seg[-1], 0.002), seg, loop_[:, k]) for k in (0, 1)], 1)
        return poly

    def surf_grid(p2, h, cell=0.002):
        """The glass's own surface: the outermost dark paint per 2 mm cell (the
        glass is always on the outside), spread out a little (4 mm) past it."""
        o = p2.min(0) - 0.01
        ij = ((p2 - o) / cell).astype(int); shp = ij.max(0) + int(0.02 / cell) + 2
        key = ij[:, 0] * shp[1] + ij[:, 1]
        order = np.argsort(key, kind="stable"); ks = key[order]; hs = h[order]
        g = np.full(shp[0] * shp[1], np.nan)
        uniq, start = np.unique(ks, return_index=True)
        for u, a_, b_ in zip(uniq, start, np.r_[start[1:], len(ks)]):
            g[u] = hs[a_:b_].max()
        g = g.reshape(shp)
        for _ in range(2): # (4 mm: only the glass itself has a surface)
            nanm = np.isnan(g)
            if not nanm.any():
                break
            acc = np.zeros_like(g); cnt = np.zeros_like(g)
            for sh_ in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                r_ = np.roll(g, sh_, (0, 1)); ok_ = ~np.isnan(r_)
                acc[ok_] += r_[ok_]; cnt[ok_] += 1
            fill = nanm & (cnt > 0)
            g[fill] = acc[fill] / cnt[fill]
        return o, cell, g

    def surf_at(sg, p2):
        o, cell, g = sg
        ij = np.clip(((p2 - o) / cell).astype(int), 0, np.array(g.shape) - 1)
        v_ = g[ij[:, 0], ij[:, 1]]
        return np.where(np.isnan(v_), -1e9, v_)

    SEG = 0.003 if LO else 0.002

    def poly_basis(u, v):
        return np.stack([u ** i * v ** j for i in range(5) for j in range(5 - i)], 1)

    def fit_surface(p2, h):
        """The glass as one smooth surface (a quartic), fitted to its paint;
        what stands off it (wipers, trim) is left out of the fit."""
        c = p2.mean(0); s_ = p2.std(0) * 2 + 1e-9
        A = poly_basis(*((p2 - c) / s_).T)
        keep = np.ones(len(h), dtype=bool)
        for _ in range(6):
            coef = np.linalg.lstsq(A[keep], h[keep], rcond=None)[0]
            r_ = h - A @ coef
            keep = np.abs(r_) < max(0.0006, 3 * np.median(np.abs(r_[keep])))
        return dict(c=c.tolist(), s=s_.tolist(), coef=coef.tolist(), rms=float(np.sqrt((r_[keep] ** 2).mean())), used=float(keep.mean()))

    def surf_fit(w, p2):
        f = w["fit"]
        return poly_basis(*((p2 - np.array(f["c"])) / np.array(f["s"])).T) @ np.array(f["coef"])

    def edge_dist(p2, pl):
        d = np.full(len(p2), 1e9); lp = np.vstack([pl, pl[:1]])
        for i in range(len(pl)):
            a_, b_ = lp[i], lp[i + 1]; ab = b_ - a_; L2 = max(ab @ ab, 1e-12)
            t_ = np.clip(((p2 - a_) @ ab) / L2, 0, 1)
            d = np.minimum(d, np.linalg.norm(p2 - (a_ + t_[:, None] * ab), axis=1))
        return d

    def polar(poly, c, n=2880):
        d = poly - c; a = np.arctan2(d[:, 1], d[:, 0]); r = np.hypot(d[:, 0], d[:, 1])
        o = np.argsort(a)
        th = -np.pi + (np.arange(n) + 0.5) * 2 * np.pi / n
        return th, np.interp(th, a[o], r[o], period=2 * np.pi)

    def dp(pts, tol):
        keep = np.zeros(len(pts), dtype=bool); keep[0] = keep[-1] = True
        stack = [(0, len(pts) - 1)]
        while stack:
            a, b = stack.pop()
            if b <= a + 1:
                continue
            ab = pts[b] - pts[a]; L_ = math.hypot(*ab)
            sg_ = pts[a + 1:b] - pts[a]
            d = np.abs(sg_[:, 0] * ab[1] - sg_[:, 1] * ab[0]) / L_ if L_ > 1e-9 else np.hypot(sg_[:, 0], sg_[:, 1])
            i = int(d.argmax())
            if d[i] > tol:
                keep[a + 1 + i] = True; stack += [(a, a + 1 + i), (a + 1 + i, b)]
        return pts[keep]

    def catmull(P, step):
        """A smooth closed curve through the points P (centripetal Catmull-Rom)."""
        n = len(P); out_ = []
        for i in range(n):
            p0, p1, p2, p3 = P[i - 1], P[i], P[(i + 1) % n], P[(i + 2) % n]
            t1 = np.linalg.norm(p1 - p0) ** 0.5; t2 = t1 + np.linalg.norm(p2 - p1) ** 0.5; t3 = t2 + np.linalg.norm(p3 - p2) ** 0.5
            t = np.linspace(t1, t2, max(2, int(np.linalg.norm(p2 - p1) / step)), endpoint=False)[:, None]
            A1 = (t1 - t) / t1 * p0 + t / t1 * p1
            A2 = (t2 - t) / (t2 - t1) * p1 + (t - t1) / (t2 - t1) * p2
            A3 = (t3 - t) / (t3 - t2) * p2 + (t - t2) / (t3 - t2) * p3
            B1 = (t2 - t) / t2 * A1 + t / t2 * A2
            B2 = (t3 - t) / (t3 - t1) * A2 + (t - t1) / (t3 - t1) * A3
            out_.append((t2 - t) / (t2 - t1) * B1 + (t - t1) / (t2 - t1) * B2)
        return np.vstack(out_)

    def resample(curve, step):
        lp = np.vstack([curve, curve[:1]])
        seg = np.r_[0, np.cumsum(np.linalg.norm(np.diff(lp, axis=0), axis=1))]
        n = max(8, int(round(seg[-1] / step)))
        t = np.arange(n) * seg[-1] / n
        return np.stack([np.interp(t, seg, lp[:, k]) for k in (0, 1)], 1)

    def clean(th, r, c):
        """The outline as a few points joined by one smooth curve: no wobble."""
        pts = c + np.stack([r * np.cos(th), r * np.sin(th)], 1)
        pts = np.roll(pts, -int(r.argmax()), axis=0)
        key = dp(np.vstack([pts, pts[:1]]), 0.0006)[:-1]
        return catmull(key, 0.0003), len(key)

    WINS = []
    if LO:
        for w in json.load(open(SHAPE))["wins"]:
            w["dense"] = np.array(w["dense"]); WINS.append(w)
    else:
        # Windscreen and rear window, from above: the two biggest patches facing up.
        cand = np.where(dark0 & (norm0[:, 2] > 0.3) & (np.abs(norm0[:, 1]) < 0.5))[0]
        cs = comps2d(cent0[cand][:, [0, 1]], cell=0.002, open_=2)[:2]
        for k in sorted(cs, key=lambda k: -cent0[cand[k], 0].mean()):
            f = cand[k]
            WINS.append(dict(name="windscreen" if not WINS else "rear window", kind="top", side=0,
                             raw=outline(samples(f)[:, [0, 1]], open_=6), zmin=float(cent0[f, 2].min()),
                             fit=fit_surface(cent0[f][:, [0, 1]], cent0[f, 2])))
        # The side windows, from the side: the biggest patch on each side.
        for side in (1, -1):
            cand = np.where(dark0 & (side * norm0[:, 1] > 0.45) & (side * cent0[:, 1] > 0.02))[0]
            f = cand[comps2d(cent0[cand][:, [0, 2]], cell=0.002)[0]]
            WINS.append(dict(name="left window" if side > 0 else "right window", kind="side", side=side,
                             raw=outline(samples(f)[:, [0, 2]]), zmin=float(cent0[f, 2].min()),
                             fit=fit_surface(cent0[f][:, [0, 2]], side * cent0[f, 1])))
        # Each outline a clean curve; the screens the same left and right, the
        # two side windows the same as each other.
        for w in WINS[:2]:
            c = np.array([w["raw"][:, 0].mean(), 0.0])
            th, r = polar(w["raw"], c)
            w["dense"], w["keys"] = clean(th, (r + r[::-1]) / 2, c)
        c = (WINS[2]["raw"].mean(0) + WINS[3]["raw"].mean(0)) / 2
        th, rl = polar(WINS[2]["raw"], c); _, rr = polar(WINS[3]["raw"], c)
        d_, k_ = clean(th, (rl + rr) / 2, c)
        for w in WINS[2:]:
            w["dense"], w["keys"] = d_, k_
        for w in WINS:
            print("WINDOW", w["name"], "curve through", w["keys"], "points; glass fit rms %.2f mm (%.0f%% of its paint)" % (
                w["fit"]["rms"] * 1000, w["fit"]["used"] * 100))
            del w["raw"], w["keys"]
    for w in WINS:
        w["poly"] = resample(w["dense"], SEG)
        pl = w["poly"]
        print("WINDOW", w["name"], len(pl), "points, %.1f..%.1f x %.1f..%.1f mm" % (
            pl[:, 0].min() * 1000, pl[:, 0].max() * 1000, pl[:, 1].min() * 1000, pl[:, 1].max() * 1000))

    def proj(w, c):
        return c[:, [0, 1]] if w["kind"] == "top" else c[:, [0, 2]]

    def windows_of(c, n, with_under=False, with_id=False):
        """Which faces are window glass (and which lie under the glass)."""
        g = np.zeros(len(c), dtype=bool); under = np.zeros(len(c), dtype=bool); wid = np.full(len(c), -1)
        for k, w in enumerate(WINS):
            pl = w["poly"]; p2 = proj(w, c)
            bb = np.where((p2[:, 0] > pl[:, 0].min()) & (p2[:, 0] < pl[:, 0].max())
                          & (p2[:, 1] > pl[:, 1].min()) & (p2[:, 1] < pl[:, 1].max()))[0]
            if w["kind"] == "top":
                h = c[bb, 2]; side_ok = h > w["zmin"] - 0.004; under_ok = np.ones(len(bb), dtype=bool)
            else:
                h = w["side"] * c[bb, 1]; side_ok = h > 0.005; under_ok = side_ok
            ins = in_poly(p2[bb, 0], p2[bb, 1], pl)
            dh = h - surf_fit(w, p2[bb])
            edge = edge_dist(p2[bb], pl)
            # On the glass's surface, or standing on it (wipers), or right at
            # its edge (Tripo's trim): all glass.
            facing = (n[bb, 2] > 0.2) if w["kind"] == "top" else (w["side"] * n[bb, 1] > 0.2)
            is_g = ins & side_ok & (dh < 0.012) & ((dh > -0.0025) | (facing & (dh > -0.008)) | ((edge < WIN_EDGE) & (dh > -0.012)))
            g[bb[is_g]] = True; wid[bb[is_g]] = k
            under[bb[ins & under_ok & ~is_g & (dh < 0) & (dh > -0.5)]] = True
        if with_id:
            return wid
        return (g, under & ~g) if with_under else g

    bm = bmesh.new()
    bm.from_mesh(me)
    bm.faces.ensure_lookup_table()
    ncut = 0
    NEAR = 0.015 if LO else 0.004
    for w in WINS:
        pl = w["poly"]; p2 = proj(w, cent0)
        lo2, hi2 = pl.min(0) - NEAR, pl.max(0) + NEAR
        bb = np.where((p2[:, 0] > lo2[0]) & (p2[:, 0] < hi2[0]) & (p2[:, 1] > lo2[1]) & (p2[:, 1] < hi2[1]))[0]
        dmin = edge_dist(p2[bb], pl)
        bm.faces.ensure_lookup_table()
        cand = {bm.faces[i] for i in bb[dmin < NEAR]}
        top = w["kind"] == "top"; side = w["side"]; zmin = w["zmin"]
        if top:
            ok = lambda f: f.normal.z > -0.2 and f.calc_center_median().z > zmin - 0.004
            ncut += cut_polyline(bm, cand, pl, lambda p, q: (Vector((p[0], p[1], 0)), Vector((-(q[1] - p[1]), q[0] - p[0], 0))),
                                 lambda co: (co.x, co.y), ok)
        else:
            ok = lambda f: side * f.calc_center_median().y > 0.005
            ncut += cut_polyline(bm, cand, pl, lambda p, q: (Vector((p[0], 0, p[1])), Vector((-(q[1] - p[1]), 0, q[0] - p[0]))),
                                 lambda co: (co.x, co.z), ok)
    bm.to_mesh(me)
    bm.free()
    me.update()
    # The glass itself: every window one smooth surface (its fit), blended
    # into the body over the last 3 mm so the edge stays where it was cut.
    c1, n1 = face_arrays(me)
    wid = windows_of(c1, n1, with_id=True)
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.faces.ensure_lookup_table()
    nflat = 0; folded = []
    for k, w in enumerate(WINS):
        faces = [bm.faces[i] for i in np.where(wid == k)[0]]
        verts = list({v for f in faces for v in f.verts})
        if not verts:
            continue
        P = np.array([v.co[:] for v in verts]); p2 = proj(w, P)
        top = w["kind"] == "top"; side = w["side"]
        h = P[:, 2] if top else side * P[:, 1]
        t_ = np.clip(edge_dist(p2, w["poly"]) / 0.003, 0, 1); wg = t_ * t_ * (3 - 2 * t_)
        tgt = surf_fit(w, p2)
        wg = np.where(h - tgt > 0.0006, 1.0, wg) # (what stands on the glass, wipers and trim, goes even at the edge)
        nh = h + wg * (tgt - h)
        for v, a_ in zip(verts, nh):
            if top:
                v.co.z = a_
            else:
                v.co.y = side * a_
        nflat += len(verts)
        bm.normal_update()
        for f in faces:
            if (f.normal.z if top else side * f.normal.y) < 0.05 or f.calc_area() < 1e-11:
                folded.append(f)
    # The wipers on the scuttle, just ahead of the windscreen: pressed flat
    # into the bodywork there (a shell has none).
    w = WINS[0]; pl = w["poly"]; cx_ = pl[:, 0].mean()
    bm.verts.ensure_lookup_table(); bm.normal_update()
    cv_ = [v for v in bm.verts if cx_ < v.co.x < pl[:, 0].max() + 0.02 and abs(v.co.y) < np.abs(pl[:, 1]).max() + 0.004
           and v.co.z > w["zmin"] - 0.012]
    P = np.array([v.co[:] for v in cv_]); nz_ = np.array([v.normal.z for v in cv_])
    d_ = edge_dist(P[:, :2], pl); band = ~in_poly(P[:, 0], P[:, 1], pl) & (d_ < 0.016)
    fb = fit_surface(P[band & (nz_ > 0.5)][:, :2], P[band & (nz_ > 0.5)][:, 2])
    f_ = poly_basis(*((P[:, :2] - np.array(fb["c"])) / np.array(fb["s"])).T) @ np.array(fb["coef"])
    t_ = np.clip(d_ / 0.003, 0, 1); t_ = t_ * t_ * (3 - 2 * t_)
    tgt = surf_fit(w, P[:, :2]) * (1 - t_) + f_ * t_
    # (fading out over the band's last 4 mm)
    fade = np.clip((0.016 - d_) / 0.004, 0, 1)
    mv = band & (P[:, 2] - tgt > 0.0003) & (P[:, 2] - tgt < 0.012)
    for i in np.where(mv)[0]:
        cv_[i].co.z = P[i, 2] + fade[i] * (tgt[i] - P[i, 2])
    bm.normal_update()
    mvs = {cv_[i] for i in np.where(mv)[0]}
    for f in {f for v in mvs for f in v.link_faces}:
        if f.is_valid and all(v in mvs for v in f.verts) and (f.normal.z < 0.05 or f.calc_area() < 1e-11):
            folded.append(f)
    print("WIPERS pressed flat: %d verts (scuttle fit rms %.2f mm)" % (int(mv.sum()), fb["rms"] * 1000))
    bmesh.ops.delete(bm, geom=list(set(folded)), context="FACES")
    bm.to_mesh(me)
    bm.free()
    me.update()
    print("GLASS smoothed", nflat, "verts; folded faces removed", len(folded))
    # Tripo flips some faces up top (its material shows both sides): a face
    # facing down with nothing above it is turned up.
    from mathutils.bvhtree import BVHTree
    bm = bmesh.new()
    bm.from_mesh(me)
    bvh_ = BVHTree.FromBMesh(bm)
    flip = []
    for f in bm.faces:
        if f.normal.z < -0.3:
            c = f.calc_center_median()
            if c.z > 0.03 and bvh_.ray_cast(c + Vector((0, 0, 0.00002)), Vector((0, 0, 1)))[0] is None:
                flip.append(f)
    bmesh.ops.reverse_faces(bm, faces=flip)
    bm.to_mesh(me)
    bm.free()
    me.update()
    print("FLIPPED faces facing down up top", len(flip))
    c1, n1 = face_arrays(me)
    g1, u1 = windows_of(c1, n1, True)
    print("WINDOW cuts through", ncut, "faces; glass faces", int(g1.sum()), "under the glass", int(u1.sum()))
cabin_v = np.zeros(len(obj.data.vertices), dtype=np.float32)
vco_ = np.empty(len(obj.data.vertices) * 3); obj.data.vertices.foreach_get("co", vco_); vco_ = vco_.reshape(-1, 3)
inside = (vco_[:, 0] > CABIN_X[0]) & (vco_[:, 0] < CABIN_X[1]) & (vco_[:, 2] > CABIN_Z)
# a soft edge (5 mm) so the flat normals fade in
edge = np.minimum.reduce([vco_[:, 0] - CABIN_X[0], CABIN_X[1] - vco_[:, 0], vco_[:, 2] - CABIN_Z])
cabin_v = np.clip(edge / 0.005, 0, 1).astype(np.float32)
att = obj.data.attributes.new("cabin", "FLOAT", "POINT")
att.data.foreach_set("value", cabin_v)
print("CABIN verts", int(inside.sum()))

# --- the livery layout ------------------------------------------------------------
me = obj.data
me.uv_layers[0].name = "Tripo"
me.uv_layers.new(name="Livery")
nf = len(me.polygons)
cent = np.empty(nf * 3); me.polygons.foreach_get("center", cent); cent = cent.reshape(-1, 3)
norm = np.empty(nf * 3); me.polygons.foreach_get("normal", norm); norm = norm.reshape(-1, 3)
vco = np.empty(len(me.vertices) * 3); me.vertices.foreach_get("co", vco); vco = vco.reshape(-1, 3)
lv = np.empty(len(me.loops), dtype=np.int64); me.loops.foreach_get("vertex_index", lv)
ls = np.empty(nf, dtype=np.int64); me.polygons.foreach_get("loop_start", ls)
lt = np.empty(nf, dtype=np.int64); me.polygons.foreach_get("loop_total", lt)
lface = np.repeat(np.arange(nf), lt)
lco = vco[lv]
lo, hi = vco.min(0), vco.max(0)
if WHITE and LO: # the detailed model's box, so the layout is the same to the pixel
    _sh = json.load(open(SHAPE)); lo, hi = np.array(_sh["lo"]), np.array(_sh["hi"])
elif WHITE:
    json.dump({"lo": lo.tolist(), "hi": hi.tolist(), "wins": [dict(name=w["name"], kind=w["kind"], side=w["side"],
        zmin=w["zmin"], fit=w["fit"], dense=w["dense"].tolist()) for w in WINS]}, open(SHAPE, "w"))
L, W, H = hi - lo
print("BOX", lo, hi)

# Pixel scale and the five views' places on the 4096 sheet (pixels, y down):
# the two sides and the top in rows, the front and back side by side below.
M0, G = 48, 48
S = (TEX_HI - 2 * M0 - 3 * G) / (3 * H + W)
S = min(S, (TEX_HI - 2 * M0) / L, (TEX_HI - 2 * M0 - G) / (2 * W))
Lp, Wp, Hp = L * S, W * S, H * S
views = {}
views["left"] = (M0, M0, Lp, Hp)
views["right"] = (M0, M0 + Hp + G, Lp, Hp)
views["top"] = (M0, M0 + 2 * (Hp + G), Lp, Wp)
row_d = M0 + 2 * (Hp + G) + Wp + G
views["front"] = (M0, row_d, Wp, Hp)
views["rear"] = (M0 + Wp + G, row_d, Wp, Hp)
assert row_d + Hp <= TEX_HI - M0 + 1, "layout overflows"
print("SCALE px/m", round(S))


def project(view, p):
    """(px, py, depth toward the viewer) for points p (n x 3) in a view."""
    x, y, z = p[:, 0], p[:, 1], p[:, 2]
    if view == "left":    # from +Y: front on the left
        return hi[0] - x, hi[2] - z, y
    if view == "right":   # from -Y: front on the right
        return x - lo[0], hi[2] - z, -y
    if view == "top":     # from above, front on the left: the right side is at the top
        return hi[0] - x, y - lo[1], z
    if view == "front":   # from ahead: the car's left is on the right
        return y - lo[1], hi[2] - z, x
    if view == "rear":    # from behind: the car's left is on the left
        return hi[1] - y, hi[2] - z, -x
    raise ValueError(view)

# Each face goes on the view it faces. Faces facing down, and side faces facing
# into the car (the insides of the arches), aren't painted: they get a plain
# dark grey material instead.
ax = np.argmax(np.abs(norm), 1)
sg = np.sign(norm[np.arange(nf), ax])
def _views_of(nn):
    a_ = np.argmax(np.abs(nn), 1); s_ = np.sign(nn[np.arange(nf), a_])
    c_ = np.full(nf, "grey", dtype=object)
    c_[(a_ == 0) & (s_ > 0)] = "front"
    c_[(a_ == 0) & (s_ < 0)] = "rear"
    c_[(a_ == 1) & (s_ > 0) & (cent[:, 1] > 0)] = "left"
    c_[(a_ == 1) & (s_ < 0) & (cent[:, 1] < 0)] = "right"
    c_[(a_ == 2) & (s_ > 0)] = "top"
    return c_
cls = _views_of(norm)
if WHITE:
    # The views' edges: drawn where the body turns from one to the next as a
    # whole, not face by face (which leaves them ragged, with specks either side).
    _le = np.empty(len(me.loops), dtype=np.int64); me.loops.foreach_get("edge_index", _le)
    _o = np.argsort(_le, kind="stable"); _e = _le[_o]; _f = lface[_o]
    _p = np.where(_e[1:] == _e[:-1])[0]
    fa, fb = _f[_p], _f[_p + 1]
    _ar = np.empty(nf); me.polygons.foreach_get("area", _ar)
    nsm = norm * _ar[:, None]
    for _ in range(6 if LO else 22):
        acc_ = nsm.copy()
        np.add.at(acc_, fa, nsm[fb]); np.add.at(acc_, fb, nsm[fa])
        nsm = acc_ / np.maximum(np.linalg.norm(acc_, axis=1, keepdims=True), 1e-20) * _ar[:, None]
    nsm /= np.maximum(np.linalg.norm(nsm, axis=1, keepdims=True), 1e-20)
    VN = {"front": (1, 0, 0), "rear": (-1, 0, 0), "left": (0, 1, 0), "right": (0, -1, 0), "top": (0, 0, 1)}
    names_ = list(VN); vn_ = np.array([VN[k] for k in names_], dtype=float)
    c2 = _views_of(nsm)
    i2 = np.array([names_.index(c_) if c_ in VN else -1 for c_ in c2])
    # (a face has to face its view enough to be painted from it)
    facing_ = np.where(i2 >= 0, (norm * vn_[np.maximum(i2, 0)]).sum(1), 1.0)
    okv = (cls != "grey") & (c2 != "grey") & (facing_ > 0.25)
    cls[okv] = c2[okv]
    for _ in range(3): # and no specks: a face takes the view most of its neighbours have
        ci = np.array([names_.index(c_) if c_ in VN else -1 for c_ in cls])
        cnt = np.zeros((nf, 5))
        m_ = ci[fb] >= 0; np.add.at(cnt, (fa[m_], ci[fb][m_]), _ar[fb][m_])
        m_ = ci[fa] >= 0; np.add.at(cnt, (fb[m_], ci[fa][m_]), _ar[fa][m_])
        own = np.where(ci >= 0, cnt[np.arange(nf), np.maximum(ci, 0)], 0)
        best = cnt.argmax(1)
        sw = (ci >= 0) & (cnt.max(1) > own * 1.01 + 1e-12) & ((norm * vn_[best]).sum(1) > 0.25)
        sw &= ~(((best == 2 + 1) & (cent[:, 1] < 0)) | ((best == 2) & (cent[:, 1] < 0))) if False else True
        sw &= ~((best == names_.index("left")) & (cent[:, 1] <= 0)) & ~((best == names_.index("right")) & (cent[:, 1] >= 0))
        cls[sw] = np.array(names_, dtype=object)[best[sw]]
    print("VIEWS smoothed; faces moved to another view", int((cls != _views_of(norm)).sum()))
if "liner" in me.attributes: # the new arches' liners
    _ln = np.zeros(nf, dtype=np.int32); me.attributes["liner"].data.foreach_get("value", _ln)
    cls[_ln == 1] = "grey"
# Whatever is under the windscreen and rear window is dark (seen through them).
for (x0, x1, hw, ea, eb, pa, qa, pb, qb) in screen_fit.values():
    X, Y = cent[:, 0], cent[:, 1]
    t = np.clip((X - ea) / (eb - ea), -0.15, 1.15)
    fit = (pa + qa * Y * Y) * (1 - t) + (pb + qb * Y * Y) * t + GLASS_BULGE * 4 * t * (1 - t) * np.clip(1 - (Y / hw) ** 2, 0, 1)
    under = (X > x0) & (X < x1) & (np.abs(Y) < hw) & (cent[:, 2] < fit - 0.0008) & (cent[:, 2] > 0.03)
    cls[under] = "grey"
    print("GLASS dark under a screen", int(under.sum()), "faces")
if WHITE: # whatever is under the glass is dark (seen through it)
    _g, _under = windows_of(cent, norm, True)
    cls[_under] = "grey"
    print("GLASS dark under it", int(_under.sum()), "faces")
    # Faces facing into the car up in the cabin (the pillars' and the window
    # trim's inner sides) are bodywork, painted from above.
    _in = (cls == "grey") & (ax == 1) & (cent[:, 2] > 0.06) & (norm[:, 2] > -0.1) & ~_under
    for w in WINS: # (but what's seen through a window stays dark)
        _ii = np.where(_in)[0]
        _p2 = proj(w, cent[_ii])
        _in[_ii[in_poly(_p2[:, 0], _p2[:, 1], w["poly"])]] = False
    cls[_in] = "top"
    _wip = np.zeros(nf, dtype=bool) # (no wipers: the glass is one smooth surface)
    # Just outside a window's edge nothing is dark: bodywork, painted from the
    # view it faces most (never the inside of the car).
    _out = np.zeros(nf, dtype=bool)
    for w in WINS:
        pl = w["poly"]; p2 = proj(w, cent)
        bb = np.where((p2[:, 0] > pl[:, 0].min() - WIN_EDGE) & (p2[:, 0] < pl[:, 0].max() + WIN_EDGE)
                      & (p2[:, 1] > pl[:, 1].min() - WIN_EDGE) & (p2[:, 1] < pl[:, 1].max() + WIN_EDGE)
                      & (cls == "grey") & ~_wip & ~_under & (cent[:, 2] > 0.06) & (norm[:, 2] > -0.3))[0]
        if w["kind"] == "side":
            bb = bb[w["side"] * cent[bb, 1] > 0.005]
        dd = np.full(len(bb), 1e9); lp = np.vstack([pl, pl[:1]])
        for i in range(len(pl)):
            a_, b_ = lp[i], lp[i + 1]; ab = b_ - a_; L2 = max(ab @ ab, 1e-12)
            t_ = np.clip(((p2[bb] - a_) @ ab) / L2, 0, 1)
            dd = np.minimum(dd, np.linalg.norm(p2[bb] - (a_ + t_[:, None] * ab), axis=1))
        _out[bb[(dd < WIN_EDGE) & ~in_poly(p2[bb, 0], p2[bb, 1], pl)]] = True
    _view = np.where(ax == 0, np.where(sg > 0, "front", "rear"),
                     np.where(ax == 1, np.where(cent[:, 1] > 0, "left", "right"), "top"))
    cls[_out] = _view[_out]
    print("WINDOW edges: bodywork outside them", int(_out.sum()))
    # Inside the car: a face with glass straight above it, or straight out to
    # its side, is seen only through the glass, so it is dark.
    from mathutils.bvhtree import BVHTree
    _bm = bmesh.new(); _bm.from_mesh(me)
    _bvh = BVHTree.FromBMesh(_bm)
    _cand = np.where((cls != "grey") & ~_g & (cent[:, 2] > 0.02))[0]
    _inside = np.zeros(nf, dtype=bool)
    for i in _cand:
        c_ = Vector(cent[i])
        for d_ in ((0, 0, 1), (0, 1 if cent[i, 1] > 0 else -1, 0)):
            dv = Vector(d_)
            h_ = _bvh.ray_cast(c_ + dv * 0.00003, dv)
            if h_[0] is not None and _g[h_[2]]:
                _inside[i] = True
                break
    _bm.free()
    cls[_inside] = "grey"
    print("CABIN seen through the glass", int(_inside.sum()))
    if os.environ.get("CAR_DEBUG"):
        np.savez(out + "/debug.npz", cent=cent, norm=norm, under=_under, wip=_wip, inn=_in, glass=_g,
                 cls=np.array([str(c_) for c_ in cls]), **{"poly_%d" % i: w["poly"] for i, w in enumerate(WINS)})
    print("CABIN inner sides painted", int(_in.sum()), "; wipers dark", int(_wip.sum()))
if WHITE:
    # Inside the cabin (its floor and whatever else lies well under the roof
    # and the glass) nothing is painted: a shell is hollow there.
    _x0 = min(w["poly"][:, 0].min() for w in WINS if w["kind"] == "top") + 0.004
    _x1 = max(w["poly"][:, 0].max() for w in WINS if w["kind"] == "top") - 0.004
    _hw = max(np.abs(w["poly"][:, 1]).max() for w in WINS if w["kind"] == "top") + 0.006
    _c = 0.002
    _tl = np.isin(lface, np.where((cls == "top") | _g)[0])
    _gi = ((lco[_tl, 0] - lo[0]) / _c).astype(int); _gj = ((lco[_tl, 1] - lo[1]) / _c).astype(int)
    _roof = np.full((_gi.max() + 3, _gj.max() + 3), -1e9)
    np.maximum.at(_roof, (_gi, _gj), lco[_tl, 2])
    _ci = np.clip(((cent[:, 0] - lo[0]) / _c).astype(int), 0, _roof.shape[0] - 1)
    _cj = np.clip(((cent[:, 1] - lo[1]) / _c).astype(int), 0, _roof.shape[1] - 1)
    _floor = ((cls != "grey") & ~_g & (cent[:, 0] > _x0) & (cent[:, 0] < _x1) & (np.abs(cent[:, 1]) < _hw)
              & (cent[:, 2] < _roof[_ci, _cj] - 0.012))
    cls[_floor] = "grey"
    print("CABIN floor and fittings dark", int(_floor.sum()))
grey = cls == "grey"
print("GREY faces", int(grey.sum()))

if WHITE:
    # --- the white shell's sheet is in panels like a full-size racing sim's
    # skin: each side with its pillars (a plain side view), the bonnet, roof and
    # boot (plain top views), the two bumpers, the wing. The panels' edges are
    # cut into the mesh here, the same on the detailed and the game model;
    # tools/unwrap_shell.py then lays the panels out.
    _pm = (~grey)[fa] & (~grey)[fb]
    _a, _b = fa[_pm], fb[_pm]
    _lab = np.arange(nf)
    while True: # the painted faces' connected parts
        _new = _lab.copy(); np.minimum.at(_new, _a, _lab[_b]); np.minimum.at(_new, _b, _lab[_a]); _new = _new[_new]
        if (_new == _lab).all():
            break
        _lab = _new
    _main = np.bincount(_lab, weights=np.where(grey, 0.0, _ar), minlength=nf).argmax()
    _code = np.where(grey, 0, np.where(_lab == _main, 2, 1)).astype(np.int32)
    _pj = os.path.join(os.path.dirname(SHAPE), "panels.json")
    if LO:
        PANELS = json.load(open(_pj))
    else:
        _ws = _g & (np.abs(cent[:, 1]) < 0.03) & (_code == 2)
        PANELS = dict(XF=0.208, XS=float(cent[_ws & (cent[:, 0] > 0), 0].max()) + 0.004,
                      XR=-0.168, XK=float(cent[_ws & (cent[:, 0] < 0), 0].min()) - 0.004)
        json.dump(PANELS, open(_pj, "w"))
    print("PANELS", PANELS)
    XF, XS, XR, XK = (PANELS[k] for k in ("XF", "XS", "XR", "XK"))
    # Side or top: where the body turns from one to the other (SIDE_K: a face
    # counts as side once it leans more than about 27 degrees from flat, so a
    # side panel is all of the car's side, shoulders and pillars included).
    # A number at each corner, above zero on the side; the edge between is cut
    # into the mesh where it passes zero. The game model reads the detailed
    # model's numbers, so both get the same edge.
    SIDE_K = 0.5
    _mainf = _code == 2
    _mv = np.zeros(len(vco), dtype=bool); _mv[lv[_mainf[lface]]] = True
    _sf = os.path.join(os.path.dirname(SHAPE), "sidefield.npz")
    if LO:
        from mathutils import kdtree as _kd
        _h = np.load(_sf)
        _tree = _kd.KDTree(len(_h["V"]))
        for _i, _c in enumerate(_h["V"]):
            _tree.insert(_c, _i)
        _tree.balance()
        _sv = np.zeros(len(vco))
        for _i in np.where(_mv)[0]:
            _sv[_i] = _h["s"][_tree.find(vco[_i])[1]]
    else:
        _pm2 = _mainf[fa] & _mainf[fb]
        _a2, _b2 = fa[_pm2], fb[_pm2]
        _sm = norm * _ar[:, None]
        for _ in range(20):
            _acc = _sm.copy(); np.add.at(_acc, _a2, _sm[_b2]); np.add.at(_acc, _b2, _sm[_a2])
            _sm = _acc / np.maximum(np.linalg.norm(_acc, axis=1, keepdims=True), 1e-20) * _ar[:, None]
        _sm = _sm / np.maximum(np.linalg.norm(_sm, axis=1, keepdims=True), 1e-20)
        _s = np.abs(_sm[:, 1]) - SIDE_K * _sm[:, 2]
        _side = (_s > 0) & _mainf
        def _parts_of(mask):
            k = mask[_a2] & mask[_b2]
            a, b = _a2[k], _b2[k]
            lab = np.arange(nf)
            while True:
                new = lab.copy(); np.minimum.at(new, a, lab[b]); np.minimum.at(new, b, lab[a]); new = new[new]
                if (new == lab).all():
                    return lab
                lab = new
        for _ in range(3): # no islands: small or middle-of-the-car steep bits are top, small flat bits are side
            _l = _parts_of(_side)
            _pa = np.bincount(_l, weights=_ar * _side, minlength=nf)
            _py = np.bincount(_l, weights=_ar * _side * np.abs(cent[:, 1]), minlength=nf) / np.maximum(_pa, 1e-12)
            _side &= ((_pa > 0.0004) & (_py > 0.045))[_l]
            _top = _mainf & ~_side
            _l = _parts_of(_top)
            _pa = np.bincount(_l, weights=_ar * _top, minlength=nf)
            _side |= _top & (_pa < 0.004)[_l]
        _ml = _mainf[lface]
        _w = np.bincount(lv[_ml], weights=_ar[lface[_ml]], minlength=len(vco))
        _sv = np.bincount(lv[_ml], weights=(_ar * _s)[lface[_ml]], minlength=len(vco)) / np.maximum(_w, 1e-20)
        _ns = np.bincount(lv[_ml], weights=_side[lface[_ml]].astype(float), minlength=len(vco))
        _nt = np.bincount(lv[_ml], minlength=len(vco)) - _ns
        _sv = np.where((_nt == 0) & (_sv <= 0), 0.02, np.where((_ns == 0) & (_sv >= 0), -0.02, _sv))
        np.savez(_sf, V=vco[_mv].astype(np.float32), s=_sv[_mv].astype(np.float32))
        print("SIDE faces", int(_side.sum()), "TOP faces", int((_mainf & ~_side).sum()))
    me.attributes.new("sv", "FLOAT", "POINT").data.foreach_set("value", _sv.astype(np.float32))
    me.attributes.new("uw", "INT", "FACE").data.foreach_set("value", _code)
    me.attributes.new("gl", "INT", "FACE").data.foreach_set("value", _g.astype(np.int32))
    bm = bmesh.new(); bm.from_mesh(me)
    _L = bm.faces.layers.int["uw"]
    _SV = bm.verts.layers.float["sv"]
    for v in bm.verts:
        v.tag = False
    _es = [e for e in bm.edges if (e.verts[0][_SV] > 0) != (e.verts[1][_SV] > 0) and any(f[_L] == 2 for f in e.link_faces)]
    for e in _es:
        a, b = e.verts
        t = a[_SV] / (a[_SV] - b[_SV])
        _, nv = bmesh.utils.edge_split(e, a, min(max(t, 0.02), 0.98))
        nv[_SV] = 0.0; nv.tag = True
    _nsp = 0
    for f in [f for f in bm.faces if f[_L] == 2]:
        tv = [v for v in f.verts if v.tag]
        if len(tv) == 2 and not any(tv[1] in e.verts for e in tv[0].link_edges):
            bmesh.utils.face_split(f, tv[0], tv[1]); _nsp += 1
    for f in bm.faces: # 2 side, 3 top
        if f[_L] == 2:
            q = [v[_SV] for v in f.verts if not v.tag]
            f[_L] = 2 if (sum(q) / len(q) if q else 0.0) > 0 else 3
    print("PANEL side/top edge: cut", len(_es), "edges,", _nsp, "faces")
    def plane_cut(axis, val, ok, codes=(2, 3)):
        fs = []
        for f in bm.faces:
            if f[_L] not in codes:
                continue
            cs = [v.co[axis] for v in f.verts]
            if min(cs) < val - 1e-6 and max(cs) > val + 1e-6 and ok(f.calc_center_median()):
                fs.append(f)
        geom = list({e for f in fs for e in f.edges}) + list({v for f in fs for v in f.verts}) + fs
        no = Vector((1, 0, 0)) if axis == 0 else Vector((0, 1, 0))
        bmesh.ops.bisect_plane(bm, geom=geom, dist=1e-7, plane_co=no * val, plane_no=no, clear_inner=False, clear_outer=False)
        print("PANEL cut", "xy"[axis], round(val, 4), len(fs), "faces")
    _m = 0.004
    plane_cut(0, XF, lambda c: True)
    plane_cut(0, XR, lambda c: True)
    plane_cut(0, XS, lambda c: True, codes=(3,))
    plane_cut(0, XK, lambda c: True, codes=(3,))
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
    bm.to_mesh(me); bm.free(); me.update()
    nf = len(me.polygons)
    cent = np.empty(nf * 3); me.polygons.foreach_get("center", cent); cent = cent.reshape(-1, 3)
    norm = np.empty(nf * 3); me.polygons.foreach_get("normal", norm); norm = norm.reshape(-1, 3)
    vco = np.empty(len(me.vertices) * 3); me.vertices.foreach_get("co", vco); vco = vco.reshape(-1, 3)
    lv = np.empty(len(me.loops), dtype=np.int64); me.loops.foreach_get("vertex_index", lv)
    ls = np.empty(nf, dtype=np.int64); me.polygons.foreach_get("loop_start", ls)
    lt = np.empty(nf, dtype=np.int64); me.polygons.foreach_get("loop_total", lt)
    assert (lt == 3).all()
    lface = np.repeat(np.arange(nf), lt)
    lco = vco[lv]
    _code = np.zeros(nf, dtype=np.int32); me.attributes["uw"].data.foreach_get("value", _code)
    _gi = np.zeros(nf, dtype=np.int32); me.attributes["gl"].data.foreach_get("value", _gi)
    me.attributes.remove(me.attributes["uw"]); me.attributes.remove(me.attributes["gl"]); me.attributes.remove(me.attributes["sv"])
    _g = _gi > 0
    grey = _code == 0
    cls = np.where(grey, "grey", "paint").astype(object)
    _mb = _code >= 2
    # 1 left side, 7 right side, 2 bonnet, 6 roof, 3 boot, 4 and 5 the bumpers
    piece = np.where(_code == 2, np.where(cent[:, 1] > 0, 1, 7), 0)
    piece[_code == 3] = np.where(cent[_code == 3, 0] > XS, 2, np.where(cent[_code == 3, 0] < XK, 3, 6))
    piece[_mb & (cent[:, 0] > XF)] = 4
    piece[_mb & (cent[:, 0] < XR)] = 5
    print("PANELS faces", np.bincount(piece[~grey], minlength=8))

# A face behind another in the same view (the boot under the wing) shares the
# paint of the one in front. Only the front ones are baked from Tripo's paint.
CELL = 0.0015
behind = np.zeros(nf, dtype=bool)
for view in ([] if WHITE else views):
    f = np.where(cls == view)[0]
    lm = np.isin(lface, f)
    pu, pv, d = project(view, lco[lm])
    gu = (pu / CELL).astype(int); gv = (pv / CELL).astype(int)
    grid = np.full((gu.max() + 2, gv.max() + 2), -1e9)
    np.maximum.at(grid, (gu, gv), d)
    cu, cv, cd = project(view, cent[f])
    cu = np.clip((cu / CELL).astype(int), 0, grid.shape[0] - 1)
    cv = np.clip((cv / CELL).astype(int), 0, grid.shape[1] - 1)
    b_ = cd < grid[cu, cv] - 0.0005 # only skips the bake: it can be strict
    behind[f[b_]] = True
    print("VIEW", view, len(f), "behind", int(b_.sum()))

uv = np.zeros((len(me.loops), 2))
lcls = cls[lface]
for view, (ox, oy, w, h) in views.items():
    lm = lcls == view
    pu, pv, _ = project(view, lco[lm])
    uv[lm, 0] = (ox + pu * S) / TEX_HI
    uv[lm, 1] = 1 - (oy + pv * S) / TEX_HI
if WHITE:
    import subprocess
    _pf = np.where(~grey)[0]
    _li = ls[_pf][:, None] + np.arange(3)
    _t = out + "/template/"
    np.savez(_t + "unwrap_in.npz", V=vco, T=lv[_li], piece=piece[_pf])
    _tool = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "unwrap_shell.py")
    if LO:
        _cmd = [PYEXE, _tool, "transfer", _t + "unwrap_in.npz", _t + "unwrap_uv.npz", os.path.join(os.path.dirname(SHAPE), "unwrap.npz")]
    else:
        _cmd = [PYEXE, _tool, "unwrap", _t + "unwrap_in.npz", _t + "unwrap.npz", _t + "layout.json"]
    print("UNWRAP", " ".join(_cmd)); sys.stdout.flush()
    subprocess.run(_cmd, check=True)
    _r = np.load(_t + ("unwrap_uv.npz" if LO else "unwrap.npz"))["UV"]
    uv[_li.ravel(), 0] = _r[..., 0].ravel()
    uv[_li.ravel(), 1] = 1 - _r[..., 1].ravel()
    os.remove(_t + "unwrap_in.npz")
me.uv_layers["Livery"].data.foreach_set("uv", uv.ravel())
# The windows (cut in above): their own tinted see-through material.
glass = (_g if WHITE else windows_of(cent, norm)) & ~grey
print("GLASS faces", int(glass.sum()))
mat_index = grey.astype(np.int32)
mat_index[glass] = 2
me.polygons.foreach_set("material_index", mat_index)
ga = me.attributes.new("glassf", "FLOAT", "FACE")
ga.data.foreach_set("value", glass.astype(np.float32))

if not WHITE:
    layout = {"size": TEX_HI, "views": {k: [round(v, 1) for v in b] for k, b in views.items()}}
    json.dump(layout, open(out + "/template/layout.json", "w"), indent=1)

# --- bake Tripo's maps across to the new layout ------------------------------------
scene = bpy.context.scene
scene.render.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = 1
scene.render.bake.margin = 24
scene.render.bake.use_clear = True
scene.view_settings.view_transform = "Standard"

bake_mat = bpy.data.materials.new("Bake")
bake_mat.use_nodes = True
# Baked on a copy holding only the painted faces in front.
bake_obj = obj.copy()
bake_obj.data = obj.data.copy()
bpy.context.scene.collection.objects.link(bake_obj)
bm = bmesh.new()
bm.from_mesh(bake_obj.data)
bm.faces.ensure_lookup_table()
drop = grey | behind
bmesh.ops.delete(bm, geom=[f for f in bm.faces if drop[f.index]], context="FACES")
bm.to_mesh(bake_obj.data)
bm.free()
bake_obj.data.materials.clear()
bake_obj.data.materials.append(bake_mat)
bpy.ops.object.select_all(action="DESELECT")
bake_obj.select_set(True)
bpy.context.view_layer.objects.active = bake_obj
nt = bake_mat.node_tree
nt.nodes.clear()
outn = nt.nodes.new("ShaderNodeOutputMaterial")
uvn = nt.nodes.new("ShaderNodeUVMap"); uvn.uv_map = "Tripo"
target = nt.nodes.new("ShaderNodeTexImage")


def bake_emit(img_src, name, colour, size):
    for n in list(nt.nodes):
        if n not in (outn, uvn, target):
            nt.nodes.remove(n)
    t = nt.nodes.new("ShaderNodeTexImage"); t.image = img_src
    nt.links.new(uvn.outputs["UV"], t.inputs["Vector"])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(t.outputs["Color"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], outn.inputs["Surface"])
    img = bpy.data.images.new(name, size, size)
    img.colorspace_settings.name = "sRGB" if colour else "Non-Color"
    target.image = img
    nt.nodes.active = target
    target.select = True
    bpy.ops.object.bake(type="EMIT", uv_layer="Livery", margin=24)
    print("BAKED", name)
    return img


def bake_normal(size):
    for n in list(nt.nodes):
        if n not in (outn, uvn, target):
            nt.nodes.remove(n)
    t = nt.nodes.new("ShaderNodeTexImage"); t.image = img_normal
    img_normal.colorspace_settings.name = "Non-Color"
    nt.links.new(uvn.outputs["UV"], t.inputs["Vector"])
    nm = nt.nodes.new("ShaderNodeNormalMap"); nm.uv_map = "Tripo"
    nt.links.new(t.outputs["Color"], nm.inputs["Color"])
    # No normal map on the glasshouse.
    at = nt.nodes.new("ShaderNodeAttribute"); at.attribute_name = "cabin"
    inv = nt.nodes.new("ShaderNodeMath"); inv.operation = "SUBTRACT"; inv.inputs[0].default_value = 1.0
    nt.links.new(at.outputs["Fac"], inv.inputs[1])
    nt.links.new(inv.outputs["Value"], nm.inputs["Strength"])
    b = nt.nodes.new("ShaderNodeBsdfDiffuse")
    nt.links.new(nm.outputs["Normal"], b.inputs["Normal"])
    nt.links.new(b.outputs["BSDF"], outn.inputs["Surface"])
    img = bpy.data.images.new("livery_normal", size, size)
    img.colorspace_settings.name = "Non-Color"
    target.image = img
    nt.nodes.active = target
    bpy.ops.object.bake(type="NORMAL", normal_space="TANGENT", uv_layer="Livery", margin=24)
    print("BAKED normal")
    return img


def bake_ao(size):
    for n in list(nt.nodes):
        if n not in (outn, uvn, target):
            nt.nodes.remove(n)
    b = nt.nodes.new("ShaderNodeBsdfDiffuse")
    nt.links.new(b.outputs["BSDF"], outn.inputs["Surface"])
    img = bpy.data.images.new("livery_ao", size, size)
    img.colorspace_settings.name = "Non-Color"
    target.image = img
    nt.nodes.active = target
    scene.cycles.samples = 32
    bpy.ops.object.bake(type="AO", uv_layer="Livery", margin=24)
    scene.cycles.samples = 1
    print("BAKED ao")
    return img

new_base = bake_emit(img_base, "livery_base", True, TEX_HI)
new_rm = bake_emit(img_rm, "livery_rm", False, TEX_HI)
new_normal = bake_normal(TEX_HI)
new_ao = bake_ao(2048)


def bake_mask(size):
    for n in list(nt.nodes):
        if n not in (outn, uvn, target):
            nt.nodes.remove(n)
    at = nt.nodes.new("ShaderNodeAttribute"); at.attribute_name = "glassf"
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(at.outputs["Fac"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], outn.inputs["Surface"])
    img = bpy.data.images.new("glass_raw", size, size)
    img.colorspace_settings.name = "Non-Color"
    target.image = img
    nt.nodes.active = target
    bpy.ops.object.bake(type="EMIT", uv_layer="Livery", margin=2)
    print("BAKED glass mask")
    return np.array(img.pixels[:], dtype=np.float32).reshape(size, size, 4)[:, :, 0]


def blur(a, sigma):
    """Gaussian blur (FFT, wraps at the sheet's edges: they're empty margin)."""
    n = a.shape[0]
    f = np.fft.fftfreq(n)
    g = np.exp(-2 * (np.pi * sigma * f) ** 2)
    return np.fft.irfft2(np.fft.rfft2(a) * g[:, None] * g[None, :n // 2 + 1], s=a.shape).astype(np.float32)

# The windows, crisp: the glass faces drawn in the layout, then smoothed into
# clean curves (Tripo's paint gives them ragged edges) and sharpened again.
# Tripo's dark window paint round the windows (ragged): filled from the body
# round it, in the stock paint.
raw = bake_mask(TEX_HI)
np.save(out + "/template/glass_mask.npy", raw.astype(np.float16))
bp = np.array(new_base.pixels[:], dtype=np.float32).reshape(TEX_HI, TEX_HI, 4)
stray = (blur(raw, 6.0) > 0.02) & (raw < 0.5) & (bp[:, :, :3].max(2) < 0.22)
keep = (~stray & (raw < 0.5)).astype(np.float32)
den = blur(keep, 12.0)
for ch in range(3):
    fill = blur(bp[:, :, ch] * keep, 12.0) / np.maximum(den, 1e-4)
    bp[:, :, ch] = np.where(stray, fill, bp[:, :, ch])
new_base.pixels.foreach_set(bp.ravel())
print("GLASS paint filled", int(stray.sum()), "px")


def srgb_lin(c):
    c = np.asarray(c, dtype=np.float32)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def tint(rgb, colour):
    """The white shell's paint (bright, unsaturated) in a colour (sRGB)."""
    mx = rgb.max(1); sat = (mx - rgb.min(1)) / np.maximum(mx, 1e-6)
    w = (np.clip((mx - 0.35) / 0.2, 0, 1) * np.clip((0.25 - sat) / 0.1, 0, 1))[:, None]
    return rgb * (1 - w) + rgb * srgb_lin(colour)[None, :] * w

WHITE_COLOURS = {"blaze": (0.11, 0.36, 0.86), "venom": (0.28, 0.78, 0.16), "scarlet": (0.82, 0.07, 0.07),
                 "sunburst": (0.98, 0.72, 0.08), "silver": (0.66, 0.68, 0.72)}
if WHITE:
    bpx_ = np.array(new_base.pixels[:], dtype=np.float32).reshape(-1, 4)
    white_px = bpx_.copy()
    new_base.pixels.foreach_set(bpx_.ravel())
print("GLASS faces see-through", int((mat_index == 2).sum()))


def save_png(img, path):
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()

save_png(new_base, out + "/template/stock_blaze.png")
save_png(new_ao, out + "/template/ao.png")
bpy.data.objects.remove(bake_obj)
obj.data.attributes.remove(obj.data.attributes["cabin"])
bpy.context.view_layer.objects.active = obj
obj.select_set(True)
underside = bpy.data.materials.new("Underside")
underside.use_nodes = True
ub = [n for n in underside.node_tree.nodes if n.type == "BSDF_PRINCIPLED"][0]
ub.inputs["Base Color"].default_value = (0.045, 0.047, 0.052, 1)
ub.inputs["Roughness"].default_value = 0.6
underside.use_backface_culling = False # it's what shows inside, through the glass
glass_mat = bpy.data.materials.new("Glass")
glass_mat.use_nodes = True
gb = [n for n in glass_mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"][0]
gb.inputs["Base Color"].default_value = (0.012, 0.016, 0.02, 1)
gb.inputs["Roughness"].default_value = 0.04
gb.inputs["Alpha"].default_value = 0.84
if hasattr(glass_mat, "surface_render_method"):
    glass_mat.surface_render_method = "BLENDED"
else:
    glass_mat.blend_method = "BLEND"
glass_mat.use_backface_culling = False
obj.data.materials.clear()
obj.data.materials.append(bake_mat)
obj.data.materials.append(underside)
obj.data.materials.append(glass_mat)
# (set again now the slots exist: Blender drops indices past the last slot)
obj.data.polygons.foreach_set("material_index", mat_index)
obj.data.update()

# --- the final material: one UV map, the baked maps --------------------------------
nt.nodes.clear()
outn = nt.nodes.new("ShaderNodeOutputMaterial")
p = nt.nodes.new("ShaderNodeBsdfPrincipled")
nt.links.new(p.outputs["BSDF"], outn.inputs["Surface"])
tb = nt.nodes.new("ShaderNodeTexImage"); tb.image = new_base
nt.links.new(tb.outputs["Color"], p.inputs["Base Color"])
tr = nt.nodes.new("ShaderNodeTexImage"); tr.image = new_rm
sep = nt.nodes.new("ShaderNodeSeparateColor")
nt.links.new(tr.outputs["Color"], sep.inputs["Color"])
nt.links.new(sep.outputs["Green"], p.inputs["Roughness"])
nt.links.new(sep.outputs["Blue"], p.inputs["Metallic"])
tn = nt.nodes.new("ShaderNodeTexImage"); tn.image = new_normal
nm = nt.nodes.new("ShaderNodeNormalMap")
nt.links.new(tn.outputs["Color"], nm.inputs["Color"])
nt.links.new(nm.outputs["Normal"], p.inputs["Normal"])
bake_mat.name = "TouringLivery"
me.uv_layers.remove(me.uv_layers["Tripo"])
new_base.name, new_rm.name, new_normal.name = "touring_body", "touring_rm", "touring_normal"
for img in (new_base, new_rm, new_normal):
    img.pack() # the exporter names images by file when they have one
    img.filepath_raw = ""


def strip_icc_bytes(b):
    """Drops a JPEG's ICC profile (APP2): Godot's JPEG loader rejects it."""
    out_ = bytearray(b[:2])
    i = 2
    while i < len(b):
        marker = b[i + 1]
        if marker == 0xDA:
            out_ += b[i:]
            break
        length = struct.unpack(">H", b[i + 2:i + 4])[0]
        if marker != 0xE2:
            out_ += b[i:i + 2 + length]
        i += 2 + length
    return bytes(out_)


def strip_glb_icc(path):
    b = open(path, "rb").read()
    jlen = struct.unpack("<I", b[12:16])[0]
    doc = json.loads(b[20:20 + jlen])
    blen = struct.unpack("<I", b[20 + jlen:24 + jlen])[0]
    binary = b[28 + jlen:28 + jlen + blen]
    images = {img["bufferView"] for img in doc.get("images", []) if img.get("mimeType") == "image/jpeg"}
    out_ = bytearray()
    for i, view in enumerate(doc["bufferViews"]):
        data = binary[view.get("byteOffset", 0):view.get("byteOffset", 0) + view["byteLength"]]
        if i in images:
            data = strip_icc_bytes(data)
        while len(out_) % 4:
            out_ += b"\x00"
        view["byteOffset"] = len(out_)
        view["byteLength"] = len(data)
        out_ += data
    while len(out_) % 4:
        out_ += b"\x00"
    doc["buffers"][0]["byteLength"] = len(out_)
    js = json.dumps(doc, separators=(",", ":")).encode()
    js += b" " * (-len(js) % 4)
    glb = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(out_))
    glb += struct.pack("<I", len(js)) + b"JSON" + js + struct.pack("<I", len(out_)) + b"BIN\x00" + bytes(out_)
    open(path, "wb").write(glb)


def export(path, quality):
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True,
        export_image_format="JPEG", export_jpeg_quality=quality, export_apply=True, export_yup=True)
    strip_glb_icc(path)
    print("EXPORTED", path, os.path.getsize(path))

_mi = np.empty(len(obj.data.polygons), dtype=np.int32); obj.data.polygons.foreach_get("material_index", _mi)
print("MATS", [m.name for m in obj.data.materials], np.bincount(_mi))
if WHITE:
    # (the game model is a second run with --lo; the stock liveries and the
    # templates are made by tools/make_livery_template.py)
    if LO:
        for img in (new_base, new_rm, new_normal):
            img.scale(TEX_LO, TEX_LO)
        export(out + "/touring_car.glb", 88)
    else:
        export(out + "/touring_car_hi.glb", 90)
    print("DONE")
    sys.exit(0)
export(out + "/touring_car_hi.glb", 90)

# --- the game model: fewer faces, 2048 maps ---------------------------------------
decimate(obj, LO_FACES)
for img in (new_base, new_rm, new_normal):
    img.scale(TEX_LO, TEX_LO)
export(out + "/touring_car.glb", 88)

# --- stock liveries: the paint (saturated blue) hue-shifted ------------------------
px = np.array(new_base.pixels[:], dtype=np.float32).reshape(-1, 4)


def hue_shift(rgb, deg, sat_scale=1.0, val_scale=1.0):
    r, g, b = rgb[:, 0], rgb[:, 1], rgb[:, 2]
    mx = rgb.max(1); mn = rgb.min(1); d = mx - mn
    h = np.zeros_like(mx)
    nz = d > 1e-6
    rm = nz & (mx == r); gm = nz & (mx == g) & ~rm; bm_ = nz & ~rm & ~gm
    h[rm] = ((g - b)[rm] / d[rm]) % 6
    h[gm] = (b - r)[gm] / d[gm] + 2
    h[bm_] = (r - g)[bm_] / d[bm_] + 4
    h = h * 60
    sat = np.where(mx > 0, d / np.maximum(mx, 1e-6), 0)
    w = np.clip((sat - 0.18) / 0.2, 0, 1) * np.clip(1 - np.abs(((h - 215 + 180) % 360) - 180) / 60, 0, 1)
    h2 = (h + deg * w) % 360
    s2 = np.clip(sat * (1 + (sat_scale - 1) * w), 0, 1)
    v2 = np.clip(mx * (1 + (val_scale - 1) * w), 0, 1)
    c = v2 * s2
    hp = h2 / 60
    x = c * (1 - np.abs(hp % 2 - 1))
    z = np.zeros_like(c)
    i = np.floor(hp).astype(int) % 6
    out_ = np.stack([np.select([i == k for k in range(6)], v) for v in (
        [c, x, z, z, x, c], [x, c, c, x, z, z], [z, z, x, c, c, x])], 1)
    return out_ + (v2 - c)[:, None]

liveries = {"venom": (125 - 215, 1.0, 1.0), "scarlet": (358 - 215, 1.05, 1.0), "sunburst": (46 - 215, 1.2, 1.75), "silver": (0, 0.08, 1.45)}
if WHITE:
    f_ = TEX_HI // TEX_LO # (the white paint, scaled down by averaging)
    wpx = white_px.reshape(TEX_LO, f_, TEX_LO, f_, 4).mean((1, 3)).reshape(-1, 4)
for lid, (deg, ss, vs) in liveries.items():
    rgb = tint(wpx[:, :3].copy(), WHITE_COLOURS[lid]) if WHITE else hue_shift(px[:, :3].copy(), deg, ss, vs)
    img = bpy.data.images.new("touring_" + lid, TEX_LO, TEX_LO)
    img.pixels = np.concatenate([rgb, px[:, 3:4]], 1).ravel().tolist()
    path = out + "/livery/touring_%s.jpg" % lid
    img.filepath_raw = path
    img.file_format = "JPEG"
    img.save(quality=85)
    data = strip_icc_bytes(open(path, "rb").read())
    open(path, "wb").write(data)
    print("LIVERY", lid)
print("DONE")

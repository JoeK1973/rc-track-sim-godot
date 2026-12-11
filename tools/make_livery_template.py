"""Makes the livery template pack (assets/livery_template/) from what
tools/blender/convert_touring_car_livery.py wrote.

    python tools/make_livery_template.py <blender out_dir> assets/livery_template

Writes:
  1 Guide.png             the car's shape (baked shading), panel lines and labels:
                          the bottom layer to paint over (the viewer can also show
                          it on the car)
  2 Wireframe overlay.png the panel lines and labels on a clear background: the
                          top layer while painting (like Le Mans Ultimate's "Wire")
  3 Stock blaze.jpg       the stock blue livery in the same layout, to start from
  README.txt
"""
import json, struct, sys, os
import numpy as np
from PIL import Image, ImageDraw, ImageFont

src, dst = sys.argv[1], sys.argv[2]
os.makedirs(dst, exist_ok=True)
here = os.path.dirname(os.path.abspath(__file__))
FONT = os.path.join(here, "..", "assets", "fonts", "Rajdhani-Bold.ttf")
layout = json.load(open(os.path.join(src, "template", "layout.json")))
N = layout["size"]


# --- panel lines from the game model: creases and the views' edges ---------------
def read_glb(path):
    b = open(path, "rb").read()
    jl = struct.unpack("<I", b[12:16])[0]
    d = json.loads(b[20:20 + jl])
    binary = b[28 + jl:]
    def acc(i):
        a = d["accessors"][i]
        v = d["bufferViews"][a["bufferView"]]
        off = v.get("byteOffset", 0) + a.get("byteOffset", 0)
        comp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[a["type"]]
        dt = {5126: np.float32, 5125: np.uint32, 5123: np.uint16}[a["componentType"]]
        return np.frombuffer(binary, dt, a["count"] * comp, off).reshape(-1, comp)
    names = [m.get("name", "") for m in d["materials"]]
    mesh = [pr for pr in d["meshes"][0]["primitives"] if names[pr["material"]] == "TouringLivery"][0]
    return acc(mesh["attributes"]["POSITION"]), acc(mesh["attributes"]["TEXCOORD_0"]), acc(mesh["indices"]).reshape(-1, 3)

pos, uv, tri = read_glb(os.path.join(src, "touring_car.glb"))
# Weld split vertices by position, so creases are found across UV seams.
_, weld = np.unique(np.round(pos / 1e-5).astype(np.int64), axis=0, return_inverse=True)
weld = weld.ravel()
p = pos[tri]
fn = np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0])
fn /= np.maximum(np.linalg.norm(fn, axis=1, keepdims=True), 1e-12)
edges = []
for a, b in ((0, 1), (1, 2), (2, 0)):
    edges.append(np.stack([tri[:, a], tri[:, b], np.arange(len(tri))], 1))
e = np.concatenate(edges)
key = np.sort(np.stack([weld[e[:, 0]], weld[e[:, 1]]], 1), axis=1)
order = np.lexsort((key[:, 1], key[:, 0]))
e, key = e[order], key[order]
same = np.all(key[1:] == key[:-1], axis=1)
lines = []
i = 0
n = len(e)
while i < n:
    j = i + 1
    while j < n and same[j - 1]:
        j += 1
    group = e[i:j]
    if j - i == 1:
        lines.append(group[0]) # an open edge: a view's outline or the body's edge
    else:
        # A crease, or the same edge laid out in two places (two views meet).
        f0, f1 = group[0, 2], group[1, 2]
        a0, b0, a1, b1 = group[0, 0], group[0, 1], group[1, 0], group[1, 1]
        if weld[a0] != weld[a1]:
            a1, b1 = b1, a1
        uv_apart = np.abs(uv[a0] - uv[a1]).max() > 1e-4 or np.abs(uv[b0] - uv[b1]).max() > 1e-4
        if uv_apart:
            lines.append(group[0]); lines.append(group[1])
        elif np.dot(fn[f0], fn[f1]) < np.cos(np.radians(55)):
            lines.append(group[0])
    i = j
lines = np.array(lines)
print("panel lines", len(lines))

AO = Image.open(os.path.join(src, "template", "ao.png")).convert("L").resize((N, N), Image.LANCZOS)
stock = Image.open(os.path.join(src, "template", "stock_blaze.png")).convert("RGB")
# Where the body is: anything the stock bake painted (the gaps are left black).
cover = np.array(stock.resize((N // 4, N // 4), Image.BILINEAR)).max(2) > 6
cover = Image.fromarray((cover * 255).astype(np.uint8)).resize((N, N), Image.BILINEAR)

wire = Image.new("RGBA", (N, N), (0, 0, 0, 0))
draw = ImageDraw.Draw(wire)
for a, b, _ in lines:
    (x0, y0), (x1, y1) = uv[a] * N, uv[b] * N
    draw.line([(x0, y0), (x1, y1)], fill=(20, 24, 30, 230), width=3)

big = ImageFont.truetype(FONT, 64)
small = ImageFont.truetype(FONT, 40)
LABELS = {
    "left": ("LEFT SIDE", "front at the left"), "right": ("RIGHT SIDE", "front at the right"),
    "top": ("TOP", "front at the left, right side at the top"), "front": ("FRONT", "seen from ahead"),
    "rear": ("BACK", "seen from behind"),
}
for view, (x, y, w, h) in layout["views"].items():
    t, sub = LABELS[view]
    draw.rectangle([x - 6, y - 6, x + w + 6, y + h + 6], outline=(255, 140, 30, 255), width=4)
    draw.text((x + 4, y + 2), t, font=big, fill=(255, 140, 30, 255))
    draw.text((x + 6, y + 66), sub, font=small, fill=(255, 140, 30, 220))
# The guide: light grey body shaded by the bake, on a dark sheet.
body = np.array(AO, dtype=np.float32) / 255.0
shade = (110 + 135 * np.clip(body, 0, 1)).astype(np.uint8)
grey = Image.merge("RGB", [Image.fromarray(shade)] * 3)
guide = Image.new("RGB", (N, N), (38, 40, 46))
guide.paste(grey, (0, 0), cover)
guide.paste(wire, (0, 0), wire)
guide.save(os.path.join(dst, "1 Guide.png"), optimize=True)
wire.save(os.path.join(dst, "2 Wireframe overlay.png"), optimize=True)
stock.save(os.path.join(dst, "3 Stock blaze.jpg"), quality=92)

open(os.path.join(dst, "README.txt"), "w", encoding="utf-8", newline="\r\n").write("""RC Track Sim - livery template (touring car)

The car's body is laid out flat, like a real RC body's painting template:
the left side, right side, top, front and back, each as seen from outside the
car. Whatever you paint on a view goes on that side of the car. The underside
isn't painted (it's always dark grey).

  1 Guide.png              the car's shape and panel lines: paint over it
  2 Wireframe overlay.png  the same lines on a clear background: keep it as
                           the top layer while you work, hide it before saving
  3 Stock blaze.jpg        the stock blue livery, if you'd rather start from it

How to make a livery
  1. Open "1 Guide.png" (or "3 Stock blaze.jpg") in any paint program that does
     layers: Photoshop, GIMP, Krita, Paint.NET, Affinity Photo.
  2. Add "2 Wireframe overlay.png" as a layer on top.
  3. Paint on layers in between. Paint a little past the outlines: the edges of
     each view wrap round onto the next one.
  4. Hide the wireframe and save a PNG or JPG (4096 x 4096) in the Liveries
     folder, the one above this Template folder. The file name is the livery's
     name in the game.
  5. In the game: Main menu > Liveries. Your design is in the list, and it
     updates every time you save, so you can keep the viewer open beside your
     paint program. Pick it and press "Use this livery".

Tips
  - Something that crosses from one view to another (a stripe over the bonnet
    and down the nose) has to be painted on both views.
  - Parts hidden behind others in a view share their paint: the boot under the
    wing gets whatever you paint on the wing in the top view.
  - Leave the windows dark: they're painted on, as on a real Lexan body.
  - "Template guide" in the viewer's list shows this guide on the car, so you
    can see exactly where each view goes.
  - Other players online see one of the stock liveries for now.
""")
print("written to", dst)

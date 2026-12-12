"""Makes the livery template pack and the stock liveries from what
tools/blender/convert_touring_car_livery.py wrote.

    python tools/make_livery_template.py <hi out_dir> assets/livery_template assets/textures/livery

Needs numpy, scipy, opencv, pillow and psd-tools.

Writes, in the template folder:
  Livery template.psd   layers: white body to paint on, empty Paint and
                        Stickers layers, the lights and grilles, and a group
                        of guides (windows and lights in red, panel lines,
                        labels) to hide before saving
  Livery template.png   the same, flat, guides showing (the viewer's "Template
                        guide" shows it on the car)
  Painted example.psd   a finished design, one colour to a layer
  Painted example.png   the same, flat: a livery as the game wants it
  Sticker sheet.png     numbers and made-up sponsors, on a clear background
  README.txt
and, in the liveries folder, the stock liveries touring_<id>.jpg (2048).
"""
import json, struct, sys, os
import numpy as np
import cv2
from scipy import ndimage
from PIL import Image, ImageDraw, ImageFont
from psd_tools import PSDImage
from psd_tools.constants import Compression
from psd_tools.psd.image_data import ImageData

hi_dir, dst, liv_dst = sys.argv[1:4]
os.makedirs(dst, exist_ok=True)
here = os.path.dirname(os.path.abspath(__file__))
FONT = os.path.join(here, "..", "assets", "fonts", "Rajdhani-Bold.ttf")
layout = json.load(open(os.path.join(hi_dir, "template", "layout.json")))
shape = json.load(open(os.path.join(hi_dir, "template", "shape.json")))
N = layout["size"]
LO, HI = np.array(shape["lo"]), np.array(shape["hi"])
S = layout["scale"]                              # px per metre
HW = float(max(-LO[1], HI[1]))                    # half the car's width


def read_glb(path):
    """{material: positions (game frame: x ahead, y left, z up), uv, triangles}"""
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
    out = {}
    for pr in d["meshes"][0]["primitives"]:
        g = acc(pr["attributes"]["POSITION"])
        out[names[pr["material"]]] = (np.stack([g[:, 0], -g[:, 2], g[:, 1]], 1), acc(pr["attributes"]["TEXCOORD_0"]),
                                      acc(pr["indices"]).reshape(-1, 3).astype(np.int64))
    return out


# --- where the body and the windows are on the sheet, and what part of the car
# --- every pixel is --------------------------------------------------------------
hi_m = read_glb(os.path.join(hi_dir, "touring_car_hi.glb"))

def raster(prim, ss=2):
    pos, uv, tri = prim
    p = (uv[tri] * N * ss * 16).round().astype(np.int32)
    img = np.zeros((N * ss, N * ss), np.uint8)
    for k in range(0, len(p), 20000):
        cv2.fillPoly(img, list(p[k:k + 20000]), 255, lineType=cv2.LINE_8, shift=4)
    return cv2.resize(img, (N, N), interpolation=cv2.INTER_AREA).astype(np.float32) / 255.0

body = raster(hi_m["TouringLivery"])
glass = raster(hi_m["Glass"])
# (slivers between the glass's faces are glass too)
glass = np.maximum(glass, cv2.morphologyEx((glass > 0.5).astype(np.uint8), cv2.MORPH_CLOSE, np.ones((9, 9), np.uint8)).astype(np.float32))
_h, _nh = ndimage.label(glass < 0.5)
glass = np.where((ndimage.sum(np.ones_like(_h), _h, np.arange(_nh + 1)) < 3000)[_h] & (glass < 0.5), 1.0, glass).astype(np.float32)
shell = np.maximum(body, glass)
# Pinholes in it (slivers between faces) are filled: only real gaps are left.
_h, _nh = ndimage.label(shell < 0.5)
_sz = ndimage.sum(np.ones_like(_h), _h, np.arange(_nh + 1))
_fill = (_sz < 4000)[_h] & (shell < 0.5)
shell = np.where(_fill, 1.0, shell).astype(np.float32)
body = np.where(_fill, 1.0, body).astype(np.float32)

P3, UV, TRI = hi_m["TouringLivery"]
P3 = P3[TRI]; U = UV[TRI] * N
el = np.maximum.reduce([np.abs(U[:, 0] - U[:, 1]).max(1), np.abs(U[:, 1] - U[:, 2]).max(1), np.abs(U[:, 2] - U[:, 0]).max(1)])
pos = np.zeros((N, N, 3), np.float32)
have = np.zeros((N, N), bool)
lv = np.clip(np.ceil(el * 1.6).astype(int), 1, 400)
for n in np.unique(lv):
    t = np.where(lv == n)[0]
    i, j = np.meshgrid(np.arange(n + 1), np.arange(n + 1), indexing="ij")
    ok = i + j <= n
    a = (i[ok] / n).astype(np.float32); b = (j[ok] / n).astype(np.float32); c = 1 - a - b
    uvp = a[None, :, None] * U[t, 0][:, None] + b[None, :, None] * U[t, 1][:, None] + c[None, :, None] * U[t, 2][:, None]
    pp = a[None, :, None] * P3[t, 0][:, None] + b[None, :, None] * P3[t, 1][:, None] + c[None, :, None] * P3[t, 2][:, None]
    px = np.clip(uvp[..., 0].astype(int), 0, N - 1).ravel(); py = np.clip(uvp[..., 1].astype(int), 0, N - 1).ravel()
    pos[py, px] = pp.reshape(-1, 3); have[py, px] = True
dist_, near = ndimage.distance_transform_edt(~have, return_distances=True, return_indices=True)
have_near = dist_ < 3
pos = pos[near[0], near[1]]
X, Y, Z = pos[..., 0], pos[..., 1], pos[..., 2]
# The paint runs a little past the body's edge, so that no dark shows at a seam.
spread = np.clip(cv2.dilate(shell, np.ones((17, 17), np.uint8)), 0, 1)
print("body", int((body > 0.5).sum()), "px; windows", int((glass > 0.5).sum()), "px; %.0f px/m" % S)


def rgba(colour, alpha):
    """A layer: one colour, alpha (0..1) as its coverage."""
    c = np.array(colour, dtype=np.uint8)
    out = np.empty((N, N, 4), np.uint8)
    out[..., :3] = c[:3]
    out[..., 3] = (np.clip(alpha, 0, 1) * 255).astype(np.uint8)
    return out

def hexc(s):
    s = s.lstrip("#")
    return tuple(int(s[i:i + 2], 16) for i in (0, 2, 4))

def over(base, layer, opacity=1.0, multiply=False):
    """base (h, w, 3 float) with an RGBA layer put over it."""
    a = layer[..., 3:4].astype(np.float32) / 255.0 * opacity
    c = layer[..., :3].astype(np.float32)
    if multiply:
        c = base * c / 255.0
    return base * (1 - a) + c * a


# --- lights and grilles: what Tripo painted there, lifted off the white body --------
stock = cv2.imread(os.path.join(hi_dir, "template", "stock_blaze.png"))[:, :, ::-1].astype(np.float32)
if stock.shape[0] != N:
    stock = cv2.resize(stock, (N, N), interpolation=cv2.INTER_LANCZOS4)
aY = np.abs(Y)
front = (X > 0.150) & (Z < 0.080) & (Z > 0.016) & ((Z < 0.047) | (aY > 0.034)) & ~((aY < 0.028) & (Z > 0.038)) # (not the badge)
rear = (X < -0.120) & (Z < 0.084)
zone = (front | rear) & (body > 0.6) & (glass < 0.05)
dark = np.clip((225.0 - stock.min(2)) / 110.0, 0, 1) * zone
keep = cv2.morphologyEx((dark > 0.35).astype(np.uint8), cv2.MORPH_OPEN, np.ones((5, 5), np.uint8))
lab, nl = ndimage.label(keep)
size = ndimage.sum(keep, lab, np.arange(nl + 1))
keep = (size >= 600)[lab] & (keep > 0)
grow = cv2.dilate(keep.astype(np.uint8), np.ones((9, 9), np.uint8)) > 0
lights_a = cv2.GaussianBlur((dark * grow).astype(np.float32), (0, 0), 0.8)
lights_a = np.where(lights_a > 0.75, 1.0, lights_a)
lights = np.empty((N, N, 4), np.uint8)
# (the colour under the alpha: the bake's own, taken off white)
la = np.clip(lights_a, 0.2, 1)[..., None]
lights[..., :3] = np.clip((stock - 255.0 * (1 - la)) / la, 0, 255).astype(np.uint8)
lights[..., 3] = (lights_a * 255).astype(np.uint8)
lights[lights[..., 3] == 0] = 0
lights_mask = cv2.dilate((lights_a > 0.3).astype(np.uint8), np.ones((7, 7), np.uint8)).astype(np.float32)
lights_mask = cv2.GaussianBlur(cv2.morphologyEx(lights_mask, cv2.MORPH_CLOSE, np.ones((25, 25), np.uint8)), (0, 0), 1.0)
print("lights and grilles", int((lights_a > 0.5).sum()), "px")


# --- guides ---------------------------------------------------------------------
def edge_of(mask, width):
    m = (mask > 0.5).astype(np.uint8)
    k = np.ones((width, width), np.uint8)
    e = cv2.dilate(m, k) - cv2.erode(m, k)
    return cv2.GaussianBlur(e.astype(np.float32), (0, 0), 0.7)

lines_a = np.clip(np.maximum.reduce([edge_of(shell, 3), edge_of(glass, 3), edge_of(lights_mask, 2) * 0.7]), 0, 1)
panel_lines = rgba((16, 20, 28), lines_a)

red = rgba((230, 30, 40), np.maximum(glass, lights_mask * (body > 0.3)) * 0.62)

big = ImageFont.truetype(FONT, 76)
small = ImageFont.truetype(FONT, 44)
LABELS = {
    "left": "LEFT SIDE  -  as you see it from the side, front at the left",
    "right": "RIGHT SIDE  -  as you see it from the side, front at the right",
    "bonnet": "BONNET", "roof": "ROOF  -  from above, front at the left", "boot": "BOOT",
    "front": "FRONT BUMPER  -  seen from ahead", "rear": "REAR BUMPER  -  seen from behind",
    "wing": "WING, on end", "parts": "SMALL PARTS  -  diffuser fins and trim",
}
lab_img = Image.new("RGBA", (N, N), (0, 0, 0, 0))
draw = ImageDraw.Draw(lab_img)
ORANGE = (255, 140, 30, 255)
for view, (x, y, w, h) in layout["views"].items():
    draw.text((x + 4, y - 52), LABELS[view], font=small, fill=ORANGE)

_sub = 2
_ps = pos[::_sub, ::_sub]; _ok = (body[::_sub, ::_sub] > 0.5) & have_near[::_sub, ::_sub]
def px_of(view, x, y, z):
    """Where a place on the car (m) is on the sheet, in one panel."""
    vx, vy, vw, vh = [int(v) // _sub for v in layout["views"][view]]
    d = ((_ps[vy:vy + vh + 1, vx:vx + vw + 1] - np.array([x, y, z], np.float32)) ** 2).sum(2)
    d[~_ok[vy:vy + vh + 1, vx:vx + vw + 1]] = 1e9
    j, i = np.unravel_index(np.argmin(d), d.shape)
    return (vx + i) * _sub, (vy + j) * _sub

notes_x, notes_y = int(layout["notes"][0]) + 10, int(layout["notes"][1]) + 20
notes = ["RC TRACK SIM", "TOURING CAR LIVERY", "", "Paint on the layers", "between 'Body' and", "'Lights and grilles'.", "",
         "Each piece is a panel", "of the body, drawn as", "you see it on the car.", "",
         "Red = windows and", "lights. The windows", "are always clear.", "", "Hide the GUIDES group", "before you save",
         "your PNG or JPG."]
for k, line in enumerate(notes):
    draw.text((notes_x, notes_y + k * 62), line, font=big if k < 2 else small, fill=ORANGE if k < 2 else (220, 224, 232, 255))
labels = np.array(lab_img)


# --- the painted example: a typical RC scheme, one colour to a layer ----------------
# u runs up the side from the sill, then over the top to the middle of the car,
# so a line drawn in (X, u) crosses from the side views onto the top view unbroken.
u = Z + np.maximum(HW - np.abs(Y), 0)

def tooth(u_, period, phase=0.0):
    """0..1: rises slowly, falls fast (a row of shards)."""
    f = np.mod(u_ / period + phase, 1.0)
    return np.where(f < 0.86, f / 0.86, (1 - f) / 0.14)

def cover(g):
    """Coverage of the pixels where g (metres) is above zero, anti-aliased."""
    return np.clip(g * S / 1.4 + 0.5, 0, 1)

# Front colour: over the nose and roof, back along the sides in long shards.
g_front = X - (0.100 - 0.50 * u - 0.130 * tooth(u, 0.100, 0.25))
# Rear colour: over the tail and wing, forward in shorter shards.
g_rear = (-0.130 + 0.070 * tooth(u, 0.100, 0.75)) - X

a_front = cover(g_front)
a_rear = cover(g_rear) * (1 - cover(g_front + 0.010))
a_shadow = np.clip(cover(g_front + 0.010) - a_front, 0, 1)
a_pin = np.clip(np.maximum(cover(g_front + 0.0165) - cover(g_front + 0.0125),
                           (cover(g_rear + 0.0075) - cover(g_rear + 0.0035)) * (1 - cover(g_front + 0.010))), 0, 1)

COLOURWAYS = { # id: name, base, front, rear and shadow, pinstripe, sticker ink, number
    "blaze":    ("Blue blaze",  "#f3f5f8", "#1f56d1", "#0c1018", "#35c8ff", "#0c1018", "7"),
    "venom":    ("Venom green", "#f3f5f8", "#2bd13e", "#0c1018", "#f2ee1c", "#0c1018", "23"),
    "scarlet":  ("Scarlet",     "#f3f5f8", "#d3202b", "#0c1018", "#c9ced6", "#0c1018", "4"),
    "sunburst": ("Sunburst",    "#f3f5f8", "#ffb300", "#0c1018", "#ff4a1c", "#0c1018", "81"),
    "silver":   ("Silver",      "#22252b", "#c3c8ce", "#0c1018", "#e0202c", "#f3f5f8", "12"),
}


# --- stickers -----------------------------------------------------------------------
def word(text, height, ink, slant=0.18, plate=None, pad=0.28):
    """A wordmark: slanted capitals, optionally on a plate."""
    f = ImageFont.truetype(FONT, int(height * 1.25))
    x0, y0, x1, y1 = f.getbbox(text)
    w, h = x1 - x0, y1 - y0
    p = int(height * pad) if plate else 4
    im = Image.new("RGBA", (w + 2 * p + int(h * slant) + 4, h + 2 * p), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    if plate:
        d.rounded_rectangle([0, 0, im.width - 1, im.height - 1], radius=int(height * 0.22), fill=plate)
    d.text((p - x0 + (0 if plate else int(h * slant)), p - y0), text, font=f, fill=ink)
    if not plate:
        im = im.transform(im.size, Image.AFFINE, (1, slant, -slant * im.height, 0, 1, 0), Image.BICUBIC)
    return im

def roundel(number, size, ink, ground, ring):
    ss = 3
    im = Image.new("RGBA", (size * ss, size * ss), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.ellipse([0, 0, size * ss - 1, size * ss - 1], fill=ring)
    m = int(size * ss * 0.07)
    d.ellipse([m, m, size * ss - 1 - m, size * ss - 1 - m], fill=ground)
    f = ImageFont.truetype(FONT, int(size * ss * (0.72 if len(number) == 1 else 0.6)))
    x0, y0, x1, y1 = f.getbbox(number)
    d.text(((size * ss - (x1 - x0)) / 2 - x0, (size * ss - (y1 - y0)) / 2 - y0), number, font=f, fill=ink)
    return im.resize((size, size), Image.LANCZOS)

def put(sheet, im, view, x, y, z, turn=0):
    if turn:
        im = im.rotate(turn, expand=True, resample=Image.BICUBIC)
    cx, cy = px_of(view, x, y, z)
    sheet.alpha_composite(im, (int(cx - im.width / 2), int(cy - im.height / 2)))

def stickers_for(ink, number, pin):
    """The example's stickers: a number on each door and the roof, made-up sponsors."""
    sh = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    white, black = (245, 246, 248, 255), (12, 16, 24, 255)
    num = roundel(number, 250, black, white, black)
    for view, side in (("left", HW), ("right", -HW)):
        put(sh, num, view, -0.012, side, 0.047)
        put(sh, word("APEX RC", 60, ink), view, -0.060, side, 0.078)
        put(sh, word("VOLTA", 50, white, plate=black), view, 0.075, side, 0.022)
    put(sh, roundel(number, 300, black, white, black), "roof", -0.012, 0.0, 0.11, turn=90)
    put(sh, word("TORQ", 110, white), "bonnet", 0.170, 0.0, 0.06, turn=270)
    put(sh, word("GRIDLINE", 62, white), "wing", -0.165, 0.0, 0.1)
    put(sh, word("KERB & CO", 54, white), "rear", -0.19, 0.0, 0.040)
    out = np.array(sh)
    out[..., 3] = (out[..., 3] * (body > 0.5) * (glass < 0.5)).astype(np.uint8)
    return out


def paint_layers(cw):
    name, base, front_c, rear_c, pin_c, ink, number = COLOURWAYS[cw]
    return [
        ("Base colour", rgba(hexc(base), spread)),
        ("Rear colour", rgba(hexc(rear_c), a_rear * spread)),
        ("Shadow line", rgba(hexc(rear_c), a_shadow * spread)),
        ("Front colour", rgba(hexc(front_c), a_front * spread)),
        ("Pinstripe", rgba(hexc(pin_c), a_pin * spread)),
    ], stickers_for(tuple(hexc(ink)) + (255,), number, pin_c)


def flatten(layers, sheet=(255, 255, 255)):
    img = np.empty((N, N, 3), np.float32)
    img[:] = sheet
    for l in layers:
        img = over(img, l)
    return img


# --- write the pack -------------------------------------------------------------------
SHEET = (38, 40, 46)
white_body = rgba((243, 245, 248), spread)
empty = np.zeros((N, N, 4), np.uint8)

def add(parent, psd, name, arr, opacity=255, mode=None, visible=True):
    ys, xs = np.where(arr[..., 3] > 0)
    if len(ys) == 0:
        l = psd.create_pixel_layer(Image.new("RGBA", (8, 8), (0, 0, 0, 0)), name=name)
    else:
        t, lft = int(ys.min()), int(xs.min())
        l = psd.create_pixel_layer(Image.fromarray(np.ascontiguousarray(arr[t:ys.max() + 1, lft:xs.max() + 1]), "RGBA"),
                                   name=name, top=t, left=lft)
    l.opacity = opacity
    if mode is not None:
        l.blend_mode = mode
    l.visible = visible
    if parent is not psd:
        parent.append(l)
    return l

def write_psd(path, paint, stickers, flat):
    psd = PSDImage.new("RGB", (N, N), color=SHEET)
    bg = np.empty((N, N, 4), np.uint8); bg[..., :3] = SHEET; bg[..., 3] = 255
    add(psd, psd, "Background", bg)
    add(psd, psd, "Body (white)", white_body)
    if len(paint) == 1:
        add(psd, psd, paint[0][0], paint[0][1])
    else:
        grp = psd.create_group(name="PAINT")
        for nm, arr in paint:
            add(grp, psd, nm, arr)
    add(psd, psd, "Stickers", stickers)
    add(psd, psd, "Lights and grilles (hide to paint your own)", lights)
    g = psd.create_group(name="GUIDES - hide before saving")
    add(g, psd, "Windows and lights (red)", red)
    add(g, psd, "Panel lines", panel_lines)
    add(g, psd, "Labels", labels)
    # (the flat picture other programs show for the file)
    whole = np.array(flat.convert("RGB"))
    data = ImageData(compression=Compression.RLE)
    data.set_data([whole[..., k].tobytes() for k in range(3)], psd._record.header)
    psd._record.image_data = data
    psd.save(path)
    print("wrote", path, "%.1f MB" % (os.path.getsize(path) / 1e6))

def guide_flat(paint, stickers):
    img = flatten([white_body] + [a for _, a in paint] + [stickers, lights], SHEET)
    for l in (red, panel_lines, labels):
        img = over(img, l)
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))

def livery_flat(paint, stickers):
    return Image.fromarray(np.clip(flatten([white_body] + [a for _, a in paint] + [stickers, lights]), 0, 255).astype(np.uint8))

if "--liveries-only" not in sys.argv:
    gf = guide_flat([], empty)
    write_psd(os.path.join(dst, "Livery template.psd"), [("Paint (yours)", empty)], empty, gf)
    gf.save(os.path.join(dst, "Livery template.png"), optimize=True)

os.makedirs(liv_dst, exist_ok=True)
for cw in COLOURWAYS:
    paint, st = paint_layers(cw)
    flat = livery_flat(paint, st)
    flat.resize((2048, 2048), Image.LANCZOS).save(os.path.join(liv_dst, "touring_%s.jpg" % cw), quality=93)
    if cw == "blaze" and "--liveries-only" not in sys.argv:
        write_psd(os.path.join(dst, "Painted example.psd"), paint, st, guide_flat(paint, st))
        flat.save(os.path.join(dst, "Painted example.png"), optimize=True)
    print("livery", cw)

# The sticker sheet: numbers and made-up sponsors to copy onto the Stickers layer.
if "--liveries-only" not in sys.argv:
    sh = Image.new("RGBA", (2048, 2048), (0, 0, 0, 0))
    white, black = (245, 246, 248, 255), (12, 16, 24, 255)
    for k in range(10):
        sh.alpha_composite(roundel(str(k), 180, black, white, black), (30 + k * 200, 30))
        sh.alpha_composite(roundel(str(k), 180, white, black, white), (30 + k * 200, 230))
        sh.alpha_composite(roundel(str(k), 180, black, (255, 208, 0, 255), black), (30 + k * 200, 430))
    yy = 660
    for nm in ("APEX RC", "TORQ", "GRIDLINE", "VOLTA", "KERB & CO", "HALFSHAFT", "NINE VOLT", "PITLANE"):
        xx = 30
        for im in (word(nm, 84, black), word(nm, 84, white, plate=black), word(nm, 84, black, plate=white),
                   word(nm, 84, white, plate=(211, 32, 43, 255))):
            sh.alpha_composite(im, (xx, yy)); xx += im.width + 40
        yy += 165
    sh.save(os.path.join(dst, "Sticker sheet.png"), optimize=True)

    open(os.path.join(dst, "README.txt"), "w", encoding="utf-8", newline="\r\n").write("""RC Track Sim - livery template (touring car)

An RC touring car body is a clear moulding that you paint. This template is the
same body cut into panels, the way a full-size racing sim's skin is, and each
panel is drawn just as you see it on the car, all at one scale. The panels:

  Left side        the car from its left, front at the left: wings, doors,
                   side windows and pillars
  Right side       the car from its right, front at the right
  Bonnet           from above, front at the left
  Roof             from above: windscreen, roof and rear window
  Boot             from above
  Front bumper     seen from ahead, with the nose's top edge folded up
  Rear bumper      seen from behind
  Wing             stood on end: seen from behind and above, end plates folded out
  Small parts      diffuser fins and trim

Bonnet, roof and boot sit in a row in the car's order, so a stripe down the
middle carries straight across them. Where the body curves from top to side
the paint is a little stretched on the car, as on any skin made of flat views.

The inside and the underside aren't painted.

  Livery template.psd   the blank template, in layers (Photoshop, GIMP, Krita,
                        Affinity Photo and Photopea all open it)
  Livery template.png   the same as one flat picture, for programs without PSD
  Painted example.psd   a finished design, one colour to a layer: what good
                        looks like, and something to start from
  Painted example.png   the same, flat: it is a livery the game can load
  Sticker sheet.png     numbers and made-up sponsors on a clear background

The layers, from the bottom
  Background            the dark sheet
  Body (white)          the body, white. Everything white here can be painted.
  Paint                 yours. Add as many layers as you like above the body.
  Stickers              numbers and sponsors go here, over the paint
  Lights and grilles    headlights, tail lamps and grilles. Hide this layer if
                        you'd rather paint your own.
  GUIDES                hide this whole group before you save:
    Windows and lights  red marks the windows, windscreens and lights. The
                        windows are always clear in the game: paint there
                        doesn't show.
    Panel lines         the body's edges, window lines and creases
    Labels              which panel is which

How to make a livery
  1. Open "Livery template.psd" (or "Painted example.psd").
  2. Paint on layers between "Body (white)" and "Lights and grilles". Paint a
     little past each panel's outline, so no gap shows where panels meet.
  3. Hide the GUIDES group and save a copy as PNG or JPG, 4096 x 4096, in the
     Liveries folder (the one above this Template folder). The file name is
     the livery's name in the game.
  4. In the game: Main menu > Liveries. Your design is in the list, and it
     updates every time you save, so you can keep the viewer open beside your
     paint program. Pick it and press "Use this livery".

Tips
  - A stripe runs unbroken from the roof down either side on the big panel.
    Where it crosses onto another panel (roof to bonnet, side to bumper) it
    has to be carried on there: the viewer shows whether the ends meet.
  - "Template guide" in the viewer's list shows the template on the car, so
    you can see exactly where each panel goes.
  - Other players online see one of the stock liveries for now.
""")
print("written to", dst)

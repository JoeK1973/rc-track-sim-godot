"""Flattens the touring car shell into its livery sheet: a true unwrap, panel by
panel, like a full-size racing sim's skin. Called by
tools/blender/convert_touring_car_livery.py (Blender's Python has no sparse
solver; this needs numpy and scipy).

    python tools/unwrap_shell.py unwrap   in.npz out.npz layout.json
    python tools/unwrap_shell.py transfer in.npz out.npz hi_out.npz

in.npz: V (n x 3, game frame: x ahead, y left, z up, metres), T (f x 3 painted
triangles), piece (f: 0 other parts, 1 left side, 2 bonnet, 3 boot,
4 front bumper, 5 rear bumper, 6 roof, 7 right side).
out.npz: UV (f x 3 x 2, sheet pixels over the sheet size, y down), and for
"unwrap" what "transfer" needs to give the game model the very same layout.

The sides are plain side views and the bonnet, roof and boot plain top views,
all at one scale, so each looks just like the car and nothing is skewed. The
bumpers are unrolled round the car's ends and the wing and small parts are
laid flat, with as little stretch as a flat sheet allows.
"""
import sys, json
import numpy as np
from scipy import sparse
from scipy.sparse import linalg as sla
from scipy.sparse.csgraph import connected_components
from scipy.spatial import cKDTree

SHEET = 4096
MARGIN, GAP = 56, 64
BUMPERS = (4, 5)
NAMES = {1: "left", 2: "bonnet", 3: "boot", 4: "front", 5: "rear", 6: "roof", 7: "right"}
# Panels that are straight views of the car: the sheet's x and y (y down) as
# directions on the car. Each is seen from outside, so lettering reads true.
_TOP = ((-1.0, 0.0, 0.0), (0.0, 1.0, 0.0))        # from above, front at the left
PROJ = {1: ((-1.0, 0.0, 0.0), (0.0, 0.0, -1.0)),  # left side: front at the left
        7: ((1.0, 0.0, 0.0), (0.0, 0.0, -1.0)),   # right side: front at the right
        2: _TOP, 3: _TOP, 6: _TOP}
NOTES_W = 800      # px kept beside the boot for the template's notes
TINY = 0.00004     # m2: parts smaller than this take the paint of the body beside them
ARAP = {0: 12, 4: 12, 5: 12}  # iterations of relaxing the panels that are laid flat


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-20)


def geometry(V, T):
    e1 = V[T[:, 1]] - V[T[:, 0]]; e2 = V[T[:, 2]] - V[T[:, 0]]
    cr = np.cross(e1, e2)
    A = np.maximum(np.linalg.norm(cr, axis=1) / 2, 1e-16)
    return A, cr / (2 * A[:, None]), V[T].mean(1)


def face_pairs(T, nv):
    """Pairs of faces sharing an edge (edges with just two faces)."""
    nf = len(T)
    E = np.sort(np.stack([T[:, [0, 1]], T[:, [1, 2]], T[:, [2, 0]]], 1).reshape(-1, 2), 1)
    ek = E[:, 0] * nv + E[:, 1]
    ef = np.repeat(np.arange(nf), 3)
    o = np.argsort(ek, kind="stable"); eks = ek[o]; efs = ef[o]
    same = eks[1:] == eks[:-1]
    return efs[:-1][same], efs[1:][same]


def corner_groups(T, fa, fb):
    """Corners of faces that are one point of one chart: (f x 3) ids, count."""
    nf = len(T)
    a = []; b = []
    for i in range(3):
        for j in range(3):
            m = T[fa, i] == T[fb, j]
            a.append(fa[m] * 3 + i); b.append(fb[m] * 3 + j)
    a = np.concatenate(a); b = np.concatenate(b)
    g = sparse.coo_matrix((np.ones(len(a)), (a, b)), shape=(nf * 3, nf * 3))
    n, lab = connected_components(g, directed=False)
    return lab.reshape(nf, 3), n


def frames(N, piece, sm):
    """The directions on each face that become the sheet's two axes."""
    X = np.array([1.0, 0, 0]); Y = np.array([0, 1.0, 0]); Z = np.array([0, 0, 1.0])
    pX = X - N * N[:, :1]; pY = Y - N * N[:, 1:2]
    lx = np.linalg.norm(pX, axis=1)
    # Roof, sides, bonnet, boot, wing: unrolled about the car's length.
    ga = np.where((lx > 0.25)[:, None], unit(pX), np.cross(unit(pY), N))
    # Bumpers: unrolled round the end of the car, upright as seen from outside.
    for p, sgn in ((4, 1.0), (5, -1.0)):
        m = piece == p
        zs = np.cross(Z, sm)                       # (the smoothed normal: no jitter from small details)
        zs = zs - N * (zs * N).sum(1, keepdims=True)
        flat = np.linalg.norm(np.cross(Z, sm), axis=1) < 0.35
        gs = np.where(flat[:, None], unit(sgn * pY), unit(zs))
        ga[m] = gs[m]
    return ga, np.cross(N, ga)


class Flattener:
    def __init__(self, V, T, TT, nv, A, N):
        self.TT, self.nv, self.A, self.N = TT, nv, A, N
        nf = len(T)
        self.GR = []
        rows = []; cols = []; vals = []
        w = np.sqrt(A)
        for i in range(3):
            e = V[T[:, (i + 2) % 3]] - V[T[:, (i + 1) % 3]]
            gr = np.cross(N, e) / (2 * A[:, None])
            self.GR.append(gr)
            for k in range(3):
                rows.append(np.arange(nf) * 3 + k); cols.append(TT[:, i]); vals.append(gr[:, k] * w)
        self.G = sparse.coo_matrix((np.concatenate(vals), (np.concatenate(rows), np.concatenate(cols))),
                                   shape=(nf * 3, nv)).tocsr()
        L = (self.G.T @ self.G + 1e-10 * sparse.eye(nv)).tocsc()
        self.lu = sla.splu(L)
        self.w = w

    def solve(self, target):
        return self.lu.solve(self.G.T @ (target * self.w[:, None]).reshape(-1))

    def grad(self, x):
        TT = self.TT
        return self.GR[0] * x[TT[:, 0], None] + self.GR[1] * x[TT[:, 1], None] + self.GR[2] * x[TT[:, 2], None]


def flatten(V, T, piece):
    nv0 = len(V)
    A, N, C = geometry(V, T)
    fa, fb = face_pairs(T, nv0)
    keep = piece[fa] == piece[fb]               # the panels' edges are the seams
    fa, fb = fa[keep], fb[keep]
    TT, nv = corner_groups(T, fa, fb)
    sm = N * A[:, None]
    for _ in range(20):
        acc = sm.copy(); np.add.at(acc, fa, sm[fb]); np.add.at(acc, fb, sm[fa])
        sm = unit(acc) * A[:, None]
    sm = unit(sm)
    ga, gb = frames(N, piece, sm)
    fl = Flattener(V, T, TT, nv, A, N)
    a = fl.solve(ga); b = fl.solve(gb)
    relax = np.array([ARAP.get(int(p), 0) for p in piece])
    for it in range(max(ARAP.values())):
        Ja, Jb = fl.grad(a), fl.grad(b)
        th = np.arctan2((Ja * gb).sum(1) - (Jb * ga).sum(1), (Ja * ga).sum(1) + (Jb * gb).sum(1))
        th = np.where(relax > it, th, 0.0)
        c, s = np.cos(th)[:, None], np.sin(th)[:, None]
        a = fl.solve(c * ga + s * gb); b = fl.solve(-s * ga + c * gb)
    Ja, Jb = fl.grad(a), fl.grad(b)
    det = (np.cross(Ja, Jb) * N).sum(1)
    # charts: connected through shared corners
    nf = len(T)
    gg = sparse.coo_matrix((np.ones(nf * 3), (np.repeat(np.arange(nf), 3), TT.reshape(-1))), shape=(nf, nv))
    nc, lab = connected_components(sparse.bmat([[None, gg], [gg.T, None]]), directed=False)
    chart = lab[:nf]
    ab = np.stack([a, b], 1)[TT]                  # f x 3 x 2, metres
    return ab, chart, nc, A, C, det, Ja, Jb, TT


def report(name, det, A, m):
    q = det[m]; w = A[m]; o = np.argsort(q); cw = np.cumsum(w[o]) / w.sum()
    pc = q[o][np.minimum(np.searchsorted(cw, [0.02, 0.5, 0.98]), len(q) - 1)]
    print("  %-8s area %.4f m2; sheet/car area, 2%%..98%% of it: %.2f %.2f %.2f; folded over %.2f%%"
          % (name, w.sum(), pc[0], pc[1], pc[2], 100 * w[q < 0].sum() / w.sum()))


def unwrap(src, dst, layout_path):
    d = np.load(src)
    V, T, piece = d["V"].astype(np.float64), d["T"].astype(np.int64), d["piece"].astype(np.int64)
    ab, chart, nc, A, C, det, Ja, Jb, TT = flatten(V, T, piece)
    nf = len(T)
    N_ = geometry(V, T)[1]
    # The sheet's axes, y down: body panels with the front at the left as seen
    # from above; bumpers upright as seen from outside the car.
    bump = np.isin(piece, BUMPERS)
    xy = np.where(bump[:, None, None], ab * np.array([1.0, -1.0]), ab * np.array([-1.0, 1.0]))
    # (how the sheet position changes with the place on the car, per face)
    Jx = np.where(bump[:, None], Ja, -Ja); Jy = np.where(bump[:, None], -Jb, Jb)
    P = V[T]
    for p, (ax, ay) in PROJ.items():
        m = piece == p
        ax = np.array(ax); ay = np.array(ay)
        xy[m] = np.stack([P[m] @ ax, P[m] @ ay], -1)
        Jx[m] = ax; Jy[m] = ay
        chart[m] = nc + p                           # one panel, whatever its loose bits
        det[m] = np.abs(N_[m] @ np.cross(ax, ay))
    nc += 8
    carea = np.bincount(chart, weights=A, minlength=nc)
    def turn(m):
        q = xy[m]
        xy[m] = np.stack([-q[..., 1], q[..., 0]], -1)
        Jx[m], Jy[m] = -Jy[m], Jx[m].copy()
    # The panels: each main-body piece's biggest chart is the panel; its other
    # bits, and the loose parts (wing, diffuser), are packed as parts.
    panel = {}
    for p, nm in NAMES.items():
        cs = np.unique(chart[piece == p])
        if len(cs):
            panel[nm] = int(cs[np.argmax(carea[cs])])
    others = [c for c in np.argsort(-carea) if c not in panel.values() and carea[c] > 0]
    wing = [c for c in others if carea[c] > 0.004][:1]
    if wing:
        panel["wing"] = int(wing[0])
    parts = [int(c) for c in others if c not in wing and carea[c] >= TINY]
    tiny = [int(c) for c in others if c not in wing and carea[c] < TINY]
    for nm, c in panel.items():
        report(nm, det, A, chart == c)
    print("  parts", len(parts), "; tiny bits", len(tiny))

    box = {}
    def bounds(c):
        q = xy[chart == c].reshape(-1, 2)
        return q.min(0), q.max(0)
    # The small parts lie across the sheet; the wing stands on end beside the sides.
    for c in parts:
        m = chart == c
        if np.ptp(xy[m][..., 1]) > np.ptp(xy[m][..., 0]) * 1.2:
            turn(m)
    if "wing" in panel:
        m = chart == panel["wing"]
        if np.ptp(xy[m][..., 0]) > np.ptp(xy[m][..., 1]):
            turn(m)
    for c in list(panel.values()) + parts:
        box[c] = bounds(c)
    size = {c: box[c][1] - box[c][0] for c in box}

    def place(S):
        """The two sides at the top with the wing on end beside them; below, the
        bonnet, roof and boot in the car's order, and the notes; below those the
        two bumpers and the small parts."""
        pos = {}
        sz = lambda nm: size[panel[nm]] * S if nm in panel else np.zeros(2)
        lim = SHEET - MARGIN
        y = MARGIN
        for nm in ("left", "right"):
            pos[panel[nm]] = (MARGIN, y); y += sz(nm)[1] + GAP
        x = MARGIN + max(sz("left")[0], sz("right")[0]) + GAP
        if "wing" in panel:
            pos[panel["wing"]] = (x, MARGIN)
            if x + sz("wing")[0] > lim:
                return None
            y = max(y, MARGIN + sz("wing")[1] + GAP)
        elif x - GAP > lim:
            return None
        y += 40                                   # (room for the next row's labels)
        x = MARGIN
        tops = [panel[nm] for nm in ("bonnet", "roof", "boot")]
        y0 = min(box[c][0][1] for c in tops)        # (one centre line for all three)
        for c in tops:
            pos[c] = (x, y + (box[c][0][1] - y0) * S); x += size[c][0] * S + GAP
        if x + NOTES_W > lim:
            return None
        hc = (max(box[c][1][1] for c in tops) - y0) * S
        notes = [x, y, lim - x, hc]
        y += hc + GAP + 40; x = MARGIN
        for nm in ("front", "rear"):
            pos[panel[nm]] = (x, y); x += sz(nm)[0] + GAP
        if x - GAP > lim or y + max(sz("front")[1], sz("rear")[1]) > lim:
            return None
        px0 = x; sx, sy, sh = x, y, 0
        pb = [px0, y, px0, y]
        for c in sorted(parts, key=lambda c: -size[c][1]):
            w, h = size[c][0] * S + 28, size[c][1] * S + 28
            if sx + w > lim:
                sx = px0; sy += sh; sh = 0
            if sy + h > lim or sx + w > lim:
                return None
            pos[c] = (sx, sy); sx += w; sh = max(sh, h)
            pb = [px0, y, max(pb[2], sx), max(pb[3], sy + h)]
        return pos, pb, notes

    S = 9500.0
    while True:
        got = place(S)
        if got:
            break
        S *= 0.99
    pos, parts_box, notes = got
    print("  scale %.0f px/m" % S)
    UV = np.zeros((nf, 3, 2))
    for c, (ox, oy) in pos.items():
        m = chart == c
        UV[m] = (xy[m] - box[c][0]) * S + np.array([ox, oy])
    # Tiny bits: kept their own shape, put on the body right beside them.
    big = np.isin(chart, list(pos.keys()))
    if tiny:
        tree = cKDTree(C[big]); bigc = UV[big].mean(1)
        for c in tiny:
            m = chart == c
            q = xy[m]; ctr = q.reshape(-1, 2).mean(0)
            _, k = tree.query(C[m].mean(0))
            UV[m] = (q - ctr) * S + bigc[k]
    views = {}
    for nm, c in panel.items():
        ox, oy = pos[c]
        views[nm] = [round(float(v), 1) for v in (ox, oy, size[c][0] * S, size[c][1] * S)]
    if parts:
        views["parts"] = [round(float(v), 1) for v in (parts_box[0], parts_box[1], parts_box[2] - parts_box[0], parts_box[3] - parts_box[1])]
    json.dump({"size": SHEET, "scale": float(S), "views": views, "notes": [round(float(v), 1) for v in notes]},
              open(layout_path, "w"), indent=1)
    np.savez(dst, UV=UV / SHEET, P=V[T], piece=piece, chart=chart, big=big, Ja=Jx * S / SHEET, Jb=Jy * S / SHEET)
    print("  wrote", dst)


def transfer(src, dst, hi_path):
    """The game model's layout, read off the detailed model's: each corner takes
    the sheet position of the same place on the detailed shell."""
    d = np.load(src); h = np.load(hi_path)
    V, T, piece = d["V"].astype(np.float64), d["T"].astype(np.int64), d["piece"].astype(np.int64)
    nf = len(T)
    A, N, C = geometry(V, T)
    hP, hUV, hJa, hJb, hpiece, hbig = h["P"], h["UV"], h["Ja"], h["Jb"], h["piece"], h["big"]
    hc = hP.mean(1); huv = hUV.mean(1)
    P = V[T]
    UV = np.zeros((nf, 3, 2))
    for p in np.unique(piece):
        m = np.where(piece == p)[0]
        hm = np.where((hpiece == p) & hbig)[0]
        if len(hm) == 0:
            hm = np.where(hbig)[0]
        tree = cKDTree(hc[hm])
        # One detailed face for the whole game face (its centre's), so the face
        # keeps one panel; the corners are read off that face's flat map.
        q = P[m] * 0.5 + C[m][:, None, :] * 0.5
        _, k = tree.query(q.reshape(-1, 3))
        k = hm[k].reshape(-1, 3)
        dp = P[m] - hc[k]
        UV[m, :, 0] = huv[k][..., 0] + (dp * hJa[k]).sum(2)
        UV[m, :, 1] = huv[k][..., 1] + (dp * hJb[k]).sum(2)
    # Corners that are one point of one panel get one position (their mean).
    fa, fb = face_pairs(T, len(V))
    near = np.linalg.norm(UV[fa].mean(1) - UV[fb].mean(1), axis=1) < 0.02
    keep = (piece[fa] == piece[fb]) & near
    TT, nv = corner_groups(T, fa[keep], fb[keep])
    flat = TT.reshape(-1)
    cnt = np.bincount(flat, minlength=nv)
    mean = np.stack([np.bincount(flat, weights=UV[..., k].reshape(-1), minlength=nv) / cnt for k in (0, 1)], 1)
    spread = np.abs(UV.reshape(-1, 2) - mean[flat]).max(1)
    ok = (np.bincount(flat, weights=(spread > 3.0 / SHEET), minlength=nv) == 0)[flat]
    out = np.where(ok[:, None], mean[flat], UV.reshape(-1, 2)).reshape(nf, 3, 2)
    print("  transfer: corners averaged %.1f%%, largest move %.2f px" % (100 * ok.mean(), spread[ok].max() * SHEET))
    np.savez(dst, UV=out)


if __name__ == "__main__":
    if sys.argv[1] == "unwrap":
        unwrap(sys.argv[2], sys.argv[3], sys.argv[4])
    else:
        transfer(sys.argv[2], sys.argv[3], sys.argv[4])

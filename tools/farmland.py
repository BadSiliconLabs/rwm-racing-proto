"""Farmland for the slice bake: cadastre-like field parcels, crops, poplar
plantations, and fossi (the drainage / irrigation ditches along roads and
between fields).

Parcels are generated inside the blocks left between roads, tracks and water.
Each block gets its own orientation (near the old N-S grid, sometimes skewed),
and is cut into long strips of irregular width with staggered ends and wavy
edges, which is what the Friulian cadastre looks like.
"""
import math
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

CROPS = {0: "none", 1: "maize", 2: "wheat", 3: "soy", 4: "bare", 5: "meadow", 6: "poplar"}
CROP_COLORS = {1: (104, 130, 58), 2: (178, 158, 90), 3: (92, 120, 58), 4: (128, 104, 78), 5: (112, 138, 72)}
ROW_SPACING = {1: 1.7, 2: 1.4, 3: 1.5}


def _hash(a, salt):
    return (a * 2654435761 + salt * 40503) % 1000003


def make_cadastre(lc, separators, rng):
    """Returns parcel ids (int64, 0 = not a field), crop type per parcel pixel,
    u/v coordinates in each parcel's own frame, and per-parcel orientation."""
    S = lc.shape[0]
    land = np.isin(lc, (4, 0)) & ~separators
    blocks, nb = ndimage.label(land)
    # per-block layout
    base = rng.choice([0.0, 0.5 * math.pi], size=nb + 1)
    jitter = rng.normal(0.0, math.radians(9.0), size=nb + 1)
    skew = rng.random(nb + 1) < 0.25
    theta = np.where(skew, rng.uniform(0, math.pi, nb + 1), base + jitter).astype(np.float32)
    # strips a bit wider than they are long-ish: real Friulian fields at this
    # scale read as broad patches, not ribbons (aspect about 1.3 to 3)
    width = rng.uniform(30.0, 62.0, nb + 1).astype(np.float32)
    length = width * rng.uniform(1.3, 3.0, nb + 1).astype(np.float32)
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32)
    th = theta[blocks]
    c, s = np.cos(th), np.sin(th)
    u = xx * c + yy * s
    v = -xx * s + yy * c
    # wavy, irregular edges: low-frequency domain warp
    def warp(sigma, amp):
        n = ndimage.gaussian_filter(rng.standard_normal((S // 4, S // 4)).astype(np.float32), sigma / 4.0)
        n = np.kron(n / (n.std() + 1e-6), np.ones((4, 4), np.float32))[:S, :S]
        return n * amp
    uw = u + warp(30.0, 4.5)
    vw = v + warp(40.0, 9.0)
    w = width[blocks]
    strip = np.floor(uw / w).astype(np.int64)
    # each strip is cut at its own offsets, so field ends are staggered
    strip_key = blocks.astype(np.int64) * 100003 + strip
    off = (_hash(strip_key, 7) % 1000).astype(np.float32) / 1000.0 * length[blocks]
    # strips are sometimes split lengthwise into two narrower fields
    cut = np.floor((vw + off) / length[blocks]).astype(np.int64)
    ids = np.where(land, strip_key * 1009 + cut + 1, 0)
    ids = merge_small_parcels(ids, blocks, min_area=900)
    # crop per parcel
    hsh = _hash(ids, 11) % 1000
    crop = np.select([hsh < 330, hsh < 570, hsh < 760, hsh < 880, hsh < 935], [1, 2, 3, 4, 5], default=6)
    crop = np.where(lc == 0, 5, crop)           # mapped meadows stay meadows
    crop = np.where(land, crop, 0).astype(np.uint8)
    return ids, crop, u, v, theta, blocks, strip_key


def merge_small_parcels(ids, blocks, min_area=900):
    """Slivers and offcuts (parcels under `min_area` m²) join the neighbouring
    parcel of the same block, so there are no tiny fields."""
    for _ in range(3):
        pid, inv, counts = np.unique(ids, return_inverse=True, return_counts=True)
        small = (counts[inv.reshape(ids.shape)] < min_area) & (ids > 0)
        if not small.any():
            break
        keep = (ids > 0) & ~small
        _, (ir, ic) = ndimage.distance_transform_edt(~keep, return_indices=True)
        near = ids[ir, ic]
        same_block = blocks[ir, ic] == blocks
        ids = np.where(small & same_block & (near > 0), near, ids)
    return ids


def fossi(ids, strip_key, lc, chains, road_clear, rng, S):
    """Ditch mask (1 m raster): along some edges between strips, and along both
    sides of many roads through open country."""
    field = ids > 0
    m = np.zeros((S, S), bool)
    # between strips (the long field edges), about a third of them
    for axis in (0, 1):
        a = strip_key
        b = np.roll(strip_key, -1, axis=axis)
        edge = (a != b) & field & np.roll(field, -1, axis=axis)
        pair = np.minimum(a, b) * 31 + np.maximum(a, b)
        keep = (_hash(pair, 3) % 100) < 34
        m |= edge & keep
    m = ndimage.binary_dilation(m, iterations=1)
    # road-side ditches: a band just outside the shoulder on both sides
    outer = Image.new("L", (S, S), 0)
    inner = Image.new("L", (S, S), 0)
    do, di = ImageDraw.Draw(outer), ImageDraw.Draw(inner)
    for c in chains:
        if c["kind"] == "track" or len(c["pts"]) < 2:
            continue
        spans = np.zeros(len(c["pts"]), bool)
        for a_, b_ in c["bridges"]:
            spans[max(0, a_ - 6):b_ + 7] = True
        pts = c["pts"]
        i = 0
        while i < len(pts):
            if spans[i]:
                i += 1
                continue
            j = i
            while j + 1 < len(pts) and not spans[j + 1]:
                j += 1
            seg = [tuple(p) for p in pts[i:j + 1]]
            if len(seg) >= 2 and (_hash(np.int64(len(seg) * 7919 + int(pts[i][0])), 5) % 100) < 70:
                w = int(round(c["width"]))
                do.line(seg, fill=1, width=w + 10, joint="curve")
                di.line(seg, fill=1, width=w + 7, joint="curve")
            i = j + 1
    road_ditch = (np.array(outer) > 0) & ~(np.array(inner) > 0)
    open_country = np.isin(lc, (4, 0, 3))
    m |= road_ditch & open_country
    m &= ~road_clear
    return m


def carve_fossi(h, level_ext, ditch_s, spacing, n, depth=0.6, water=0.25, rng=None, road_d=None):
    """Cut the ditches into the height grid; about two thirds hold a little water."""
    idx = np.clip((np.arange(n) * spacing).astype(int), 0, ditch_s.shape[0] - 1)
    d = ndimage.maximum_filter(ditch_s, size=2)[np.ix_(idx, idx)]
    if not d.any():
        return h, level_ext, d
    ref = ndimage.gaussian_filter(h, 1.5)
    edge = ndimage.binary_dilation(d) & ~d
    h = np.where(d, np.minimum(h, ref - depth), h)
    h = np.where(edge, np.minimum(h, ref - depth * 0.35), h)
    # which ditch stretches hold water: smooth noise so whole stretches are wet or dry
    noise = ndimage.gaussian_filter((rng or np.random.default_rng(3)).standard_normal(h.shape), 12.0)
    wet = d & (noise > -0.25 * noise.std()) & (level_ext <= -999)
    if road_d is not None:
        # water only in ditches well clear of any road, and its edge band too
        wet &= road_d > 7.0
    band = ndimage.binary_dilation(wet, iterations=1) & (level_ext <= -999)
    if road_d is not None:
        band &= road_d > 5.0
    lvl = ref - depth + water
    # band cells get the level of the nearest wet ditch cell (mesh edges tuck under the banks)
    if wet.any():
        _, (ir, ic) = ndimage.distance_transform_edt(~wet, return_indices=True)
        lvl_near = lvl[ir, ic]
        level_ext = np.where(band, lvl_near, level_ext).astype(np.float32)
    return h, level_ext, d


def crop_rows(ids, crop, theta_block, blocks, max_piece=10.0):
    """Row segments (x0, z0, x1, z1, type) in surface pixels for maize, wheat and
    soy parcels, running along each field's length."""
    S = ids.shape[0]
    flat = ids.ravel()
    sel = np.nonzero(np.isin(crop.ravel(), (1, 2, 3)))[0]
    if len(sel) == 0:
        return np.zeros((0, 5), np.float32)
    order = np.argsort(flat[sel], kind="stable")
    sel = sel[order]
    pid = flat[sel]
    starts = np.r_[0, np.nonzero(np.diff(pid))[0] + 1, len(pid)]
    out = []
    for a, b in zip(starts[:-1], starts[1:]):
        if b - a < 60:
            continue
        pix = sel[a:b]
        py, px = np.divmod(pix, S)
        t = int(crop.ravel()[pix[0]])
        th = float(theta_block[blocks.ravel()[pix[0]]])
        c, s = math.cos(th), math.sin(th)
        u = px * c + py * s
        v = -px * s + py * c
        sp = ROW_SPACING[t]
        target = flat[pix[0]]
        us = np.arange(u.min() + sp * 0.75, u.max() - sp * 0.5, sp)
        vs = np.arange(v.min(), v.max() + 1.0, 1.0)
        if len(us) == 0 or len(vs) < 3:
            continue
        UU, VV = np.meshgrid(us, vs, indexing="ij")
        X = UU * c - VV * s
        Y = UU * s + VV * c
        xi = np.clip(X.astype(int), 0, S - 1)
        yi = np.clip(Y.astype(int), 0, S - 1)
        inside = ids[yi, xi] == target
        # keep a metre clear of the field edge
        inside &= np.roll(inside, 1, axis=1) & np.roll(inside, -1, axis=1)
        for r in range(len(us)):
            row = inside[r]
            j = 0
            n = len(row)
            while j < n:
                if not row[j]:
                    j += 1
                    continue
                k = j
                while k + 1 < n and row[k + 1]:
                    k += 1
                if k - j >= 3:
                    v0 = vs[j]
                    while v0 < vs[k]:
                        v1 = min(v0 + max_piece, vs[k])
                        if v1 - v0 >= 2.0:
                            out.append((us[r] * c - v0 * s, us[r] * s + v0 * c, us[r] * c - v1 * s, us[r] * s + v1 * c, t))
                        v0 = v1
                j = k + 1
    return np.array(out, np.float32).reshape(-1, 5)


def poplar_lattice(ids, crop, u, v, spacing=6.0):
    """One poplar per spacing x spacing cell of each plantation, in the
    parcel's own grid (rows follow the field, not the map axes)."""
    S = ids.shape[0]
    pop = np.nonzero((crop == 6).ravel())[0]
    if len(pop) == 0:
        return np.zeros((0, 2), np.float32)
    cu = np.floor(u.ravel()[pop] / spacing).astype(np.int64)
    cv = np.floor(v.ravel()[pop] / spacing).astype(np.int64)
    key = ids.ravel()[pop] * 1000003 + cu * 4099 + cv
    # pick the pixel nearest each cell centre
    fu = np.abs(u.ravel()[pop] / spacing - cu - 0.5)
    fv = np.abs(v.ravel()[pop] / spacing - cv - 0.5)
    order = np.lexsort((fu + fv, key))
    key_sorted = key[order]
    first = np.r_[True, key_sorted[1:] != key_sorted[:-1]]
    chosen = pop[order[first]]
    near = (fu + fv)[order[first]] < 0.25
    chosen = chosen[near]
    py, px = np.divmod(chosen, S)
    return np.stack([px + 0.5, py + 0.5], axis=1).astype(np.float32)


def crop_grid(ids, crop, theta_block, blocks, keep_out, spacing, n):
    """Per height-grid cell: crop type (1 maize, 2 wheat, 3 soy), the field's
    row direction (0..255 over 180 deg) and a per-field shade (0..255).
    Cells must sit a metre inside their field, clear of roads and ditches."""
    S = ids.shape[0]
    grow = np.isin(crop, (1, 2, 3)) & ~keep_out
    # a metre inside the field: same parcel all around
    same = grow.copy()
    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        same &= np.roll(np.roll(ids, dy, 0), dx, 1) == ids
    same = ndimage.binary_erosion(same, iterations=1)
    c = (np.arange(n) * spacing + spacing * 0.5).astype(int).clip(0, S - 1)
    sub = np.ix_(c, c)
    t = np.where(same[sub], crop[sub], 0).astype(np.uint8)
    ang = (np.mod(theta_block[blocks[sub]], math.pi) / math.pi * 255.0).astype(np.uint8)
    shade = ((_hash(ids[sub], 17) % 256)).astype(np.uint8)
    # no micro plots: drop canopy patches smaller than 50 m²
    lab, nlab = ndimage.label(t > 0)
    if nlab:
        sizes = np.bincount(lab.ravel())
        t = np.where(sizes[lab] * spacing * spacing < 50.0, 0, t).astype(np.uint8)
    return np.stack([t, ang, shade], axis=-1)

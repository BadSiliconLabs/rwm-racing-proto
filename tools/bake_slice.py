#!/usr/bin/env python3
"""Bake the Milestone 1 slice (Tagliamento + magredi) from real open data.

Inputs (downloaded separately, see tools/README.md):
  - Copernicus GLO-30 DEM tile N46 E012 (GeoTIFF)
  - OpenStreetMap extract for the bbox as Overpass JSON

Outputs (in data/slice/):
  height.bin   float32 [N*N]   terrain height in game metres (grid spacing = SPACING)
  water.bin    float32 [N*N]   water surface height, or -1000 where dry
  surface.bin  uint8  [S*S]    surface class per game metre (see SURFACES)
  color.png    RGB    [S*S]    terrain colour texture (1 px = 1 game metre)
  trees.bin    float32 [T*4]   x, z, kind, scale
  meta.json    sizes, scales, points of interest, attribution

Scale: distances 1:10, heights 1:VSCALE. Game X = east, game Z = south, origin = map centre.
"""
import argparse, heapq, json, math, os, sys
import numpy as np
import tifffile
from PIL import Image, ImageDraw
from scipy import ndimage

# --- slice definition --------------------------------------------------------
LAT_N, LAT_S = 46.20, 46.02
LON_W, LON_E = 12.74, 13.00
GAME_SIZE = 2048            # metres (game) per side
N = 1025                    # height grid vertices per side -> 2 m spacing
SPACING = GAME_SIZE / (N - 1)
S = 2048                    # surface/colour raster per side -> 1 m per px
VSCALE = 4.0                # vertical compression

SURFACES = {                # id: (name, rgb)
    0: ("grass", (104, 134, 74)),
    1: ("asphalt", (62, 64, 66)),
    2: ("gravel", (196, 188, 168)),     # riverbed shingle
    3: ("magredi", (170, 160, 112)),    # dry stony grassland
    4: ("field", (140, 120, 80)),
    5: ("water", (70, 110, 120)),
    6: ("deep_water", (40, 80, 100)),
    7: ("woods", (66, 92, 52)),
    8: ("town", (150, 145, 135)),
    9: ("track", (170, 158, 128)),       # dirt/gravel tracks
}
FIELD_TINTS = [(138, 132, 78), (120, 134, 70), (132, 116, 82), (148, 140, 92), (108, 126, 66), (126, 128, 74)]


def make_parcels(rng):
    """Irregular field parcels on a loose N-S grid: bands of random height, each band
    split into strips of random width. Returns an int id per surface pixel."""
    ids = np.zeros((S, S), dtype=np.int64)
    y, band = 0, 0
    xs = np.arange(S)
    while y < S:
        hgt = int(rng.integers(28, 90))
        w = int(rng.integers(18, 60))
        off = int(rng.integers(0, w))
        strip = (xs + off) // w
        ids[y:y + hgt, :] = band * 100000 + strip[None, :]
        y += hgt
        band += 1
    return ids


def lonlat_to_px(lon, lat):
    """Real lon/lat -> surface raster pixel (float)."""
    x = (lon - LON_W) / (LON_E - LON_W) * S
    y = (LAT_N - lat) / (LAT_N - LAT_S) * S
    return x, y


def load_dem(path):
    a = tifffile.imread(path).astype(np.float32)
    H, W = a.shape  # tile covers lat 47..46 (top->bottom), lon 12..13
    jj, ii = np.meshgrid(np.arange(N), np.arange(N))
    lon = LON_W + jj / (N - 1) * (LON_E - LON_W)
    lat = LAT_N - ii / (N - 1) * (LAT_N - LAT_S)
    r = (47.0 - lat) * H
    c = (lon - 12.0) * W
    # light pre-smoothing removes canopy/building spikes from the surface model
    a = ndimage.gaussian_filter(a, 0.8)
    h = ndimage.map_coordinates(a, [r, c], order=3, mode="nearest")
    return h


# --- OSM ---------------------------------------------------------------------
def way_coords(el):
    return [lonlat_to_px(p["lon"], p["lat"]) for p in el.get("geometry", []) if p]


def assemble_rings(ways):
    """Join open member ways of a multipolygon into closed rings."""
    rings, open_ = [], [list(w) for w in ways if len(w) >= 2]
    while open_:
        ring = open_.pop()
        changed = True
        while changed and ring[0] != ring[-1]:
            changed = False
            for i, w in enumerate(open_):
                if w[0] == ring[-1]:
                    ring += w[1:]
                elif w[-1] == ring[-1]:
                    ring += w[::-1][1:]
                elif w[-1] == ring[0]:
                    ring = w[:-1] + ring
                elif w[0] == ring[0]:
                    ring = w[::-1][:-1] + ring
                else:
                    continue
                open_.pop(i)
                changed = True
                break
        if len(ring) >= 3:
            rings.append(ring)
    return rings


def polygons(el):
    """Return (outer_rings, inner_rings) in raster px for a way or relation."""
    if el["type"] == "way":
        c = way_coords(el)
        return ([c] if len(c) >= 3 else []), []
    outers, inners = [], []
    for m in el.get("members", []):
        if m.get("type") != "way" or "geometry" not in m:
            continue
        pts = [lonlat_to_px(p["lon"], p["lat"]) for p in m["geometry"] if p]
        (inners if m.get("role") == "inner" else outers).append(pts)
    return assemble_rings(outers), assemble_rings(inners)


def classify_area(t):
    n, lu, ww, w = t.get("natural"), t.get("landuse"), t.get("waterway"), t.get("water")
    if n == "water" or ww == "riverbank":
        return 5
    if n in ("shingle", "sand", "bare_rock") or lu == "quarry":
        return 2
    if n in ("grassland", "heath", "scrub"):
        return 3
    if n == "wood" or lu == "forest":
        return 7
    if lu in ("residential", "industrial"):
        return 8
    if lu in ("farmland", "orchard"):
        return 4
    if lu == "meadow":
        return 0
    return None


# Area draw order: later wins.
AREA_ORDER = [0, 4, 7, 3, 8, 2, 5]
ROAD_WIDTH = {"motorway": 10, "trunk": 9, "primary": 8, "secondary": 7, "tertiary": 6}
LINE_WATER_WIDTH = {"river": 11, "canal": 4, "stream": 2}


def rasterize(osm, args):
    surf = Image.new("L", (S, S), 4)   # unmapped plain land = farmland
    draw = ImageDraw.Draw(surf)
    by_class = {k: [] for k in AREA_ORDER}
    roads, tracks, water_lines, quarries = [], [], [], []
    for el in osm["elements"]:
        t = el.get("tags", {})
        hw = t.get("highway")
        if hw:
            c = way_coords(el)
            if len(c) >= 2:
                if hw in ROAD_WIDTH:
                    roads.append((c, ROAD_WIDTH[hw], hw))
                elif hw == "track":
                    tracks.append(c)
            continue
        ww = t.get("waterway")
        if ww in LINE_WATER_WIDTH and el["type"] == "way":
            water_lines.append((way_coords(el), LINE_WATER_WIDTH[ww], ww))
            continue
        k = classify_area(t)
        if k is None:
            continue
        outer, inner = polygons(el)
        by_class[k].append((outer, inner))
        if t.get("landuse") == "quarry":
            quarries.extend(outer)
    for k in AREA_ORDER:
        for outer, inner in by_class[k]:
            for r in outer:
                draw.polygon(r, fill=k)
            for r in inner:
                draw.polygon(r, fill=0)
    # tracks only where they cross open country (magredi, gravel, fields): at 1:10 the full
    # track network would be far too dense.
    s_np = np.array(surf)
    kept_tracks = 0
    road_lines = []
    for c in tracks:
        mid = c[len(c) // 2]
        x, y = int(min(S - 1, max(0, mid[0]))), int(min(S - 1, max(0, mid[1])))
        if s_np[y, x] in (2, 3) and kept_tracks < args.max_tracks:
            draw.line(c, fill=9, width=3)
            road_lines.append((c, 3.0, "track"))
            kept_tracks += 1
    for c, w, kind in water_lines:
        # river centre lines become the live channel through the gravel bed
        draw.line(c, fill=5, width=w)
    drawn_roads = 0
    for c, w, hw in sorted(roads, key=lambda r: r[1]):
        if hw == "tertiary" and not args.tertiary:
            continue
        draw.line(c, fill=1, width=w, joint="curve")
        road_lines.append((c, float(w), hw))
        drawn_roads += 1
    print(f"roads drawn {drawn_roads}, tracks {kept_tracks}, water lines {len(water_lines)}")
    return np.array(surf), quarries, road_lines


# --- height / water edits ------------------------------------------------------
def downsample_mask(mask_s):
    """1 m raster mask -> fraction on the 2 m height grid."""
    m = mask_s.astype(np.float32)
    # sample at vertex positions (vertex i at metre i*SPACING)
    idx = np.clip((np.arange(N) * SPACING).astype(int), 0, S - 1)
    return ndimage.uniform_filter(m, 3)[np.ix_(idx, idx)]


def _norm_smooth(v, mask, sigma):
    """Gaussian smoothing that only averages values inside `mask`."""
    num = ndimage.gaussian_filter(np.where(mask, v, 0.0), sigma)
    den = ndimage.gaussian_filter(mask.astype(np.float32), sigma)
    return np.where(den > 1e-4, num / np.maximum(den, 1e-4), v)


def solve_water_level(h, wet):
    """Water surface that only ever flows downhill: a priority flood from each
    water body's outlets (map border and lowest point). Bumps in the surface
    model (trees, gravel bars) can't make the river climb."""
    big = np.float32(1e9)
    low = ndimage.minimum_filter(np.where(wet, h, big), size=5)
    low = np.where(low >= big, h, low)
    hs = _norm_smooth(low, wet, 3.0)
    lab, n = ndimage.label(wet, structure=np.ones((3, 3)))
    level = np.full(h.shape, -1000.0, np.float32)
    seen = np.zeros(h.shape, bool)
    heap = []
    border = np.zeros_like(wet)
    border[0, :] = border[-1, :] = border[:, 0] = border[:, -1] = True
    seeds = [tuple(x) for x in np.argwhere(wet & border)]
    if n:
        seeds += [tuple(int(v) for v in m) for m in ndimage.minimum_position(np.where(wet, hs, big), lab, range(1, n + 1))]
    for r, c in seeds:
        if not seen[r, c]:
            seen[r, c] = True
            level[r, c] = hs[r, c]
            heapq.heappush(heap, (float(hs[r, c]), r, c))
    while heap:
        l, r, c = heapq.heappop(heap)
        for dr in (-1, 0, 1):
            for dc in (-1, 0, 1):
                rr, cc = r + dr, c + dc
                if 0 <= rr < N and 0 <= cc < N and wet[rr, cc] and not seen[rr, cc]:
                    seen[rr, cc] = True
                    nl = max(float(hs[rr, cc]), l)
                    level[rr, cc] = nl
                    heapq.heappush(heap, (nl, rr, cc))
    return _norm_smooth(level, wet, 1.5)


def build_roads(h, wet, level_ext, road_lines):
    """Roads as built objects: a height profile smoothed along the road, a flat
    cross-section, graded shoulders, and causeways where they cross water."""
    src = ndimage.gaussian_filter(h, 2.0)
    wet_d = ndimage.binary_dilation(wet, iterations=2)
    cl_h = np.full(h.shape, np.nan, np.float32)
    cl_w = np.zeros(h.shape, np.float32)
    out = []
    for coords, width, kind in road_lines:
        pts = np.array(coords, dtype=np.float64)
        if len(pts) < 2:
            continue
        seg = np.hypot(*np.diff(pts, axis=0).T)
        total = seg.sum()
        if total < 1.0:
            continue
        cum = np.concatenate([[0.0], np.cumsum(seg)])
        sd = np.append(np.arange(0.0, total, 2.0), total)
        x = np.interp(sd, cum, pts[:, 0])
        y = np.interp(sd, cum, pts[:, 1])
        gx, gy = x / SPACING, y / SPACING
        prof = ndimage.map_coordinates(src, [gy, gx], order=1, mode="nearest")
        ri = np.clip(np.round(gy).astype(int), 0, N - 1)
        ci = np.clip(np.round(gx).astype(int), 0, N - 1)
        over = wet_d[ri, ci]
        if over.any():
            idx = np.arange(len(sd))
            if (~over).sum() >= 2:
                prof = np.where(over, np.interp(idx, idx[~over], prof[~over]), prof)
            lv = level_ext[ri, ci]
            prof = np.where(over & (lv > -999), np.maximum(prof, lv + 0.9), prof)
        prof = ndimage.gaussian_filter1d(prof, 5.0, mode="nearest")
        if over.any():
            lv = level_ext[ri, ci]
            prof = np.where(over & (lv > -999), np.maximum(prof, lv + 0.7), prof)
        out.append({"k": kind, "w": width, "x": x - S / 2, "y": prof, "z": y - S / 2})
        upd = cl_w[ri, ci] < width
        cl_h[ri[upd], ci[upd]] = prof[upd]
        cl_w[ri[upd], ci[upd]] = width
    mask = ~np.isnan(cl_h)
    d, (ir, ic) = ndimage.distance_transform_edt(~mask, return_indices=True)
    d = d * SPACING
    rh = cl_h[ir, ic]
    rw = cl_w[ir, ic]
    half = rw * 0.5 + 1.0
    shoulder = np.where(rw >= 5.0, 8.0, 4.0)
    t = np.clip(1.0 - (d - half) / shoulder, 0.0, 1.0)
    wgt = np.where(d <= half, 1.0, t * t * (3.0 - 2.0 * t))
    return h * (1.0 - wgt) + (rh - 0.03) * wgt, out


def edit_heights(h_real, surf, rng, road_lines):
    h = (h_real - h_real.min()) / VSCALE
    water = downsample_mask(np.isin(surf, (5, 6)))
    gravel = downsample_mask(np.isin(surf, (2, 3)))

    # the DEM is a surface model: buildings and tree canopy show up as bumps.
    town = downsample_mask(surf == 8)
    woods = downsample_mask(surf == 7)
    flat = ndimage.gaussian_filter(h, 6.0)
    h = h * (1 - town) + flat * town
    h = h * (1 - woods * 0.8) + ndimage.gaussian_filter(h, 3.0) * woods * 0.8

    # stony texture on gravel / magredi and gentle undulation elsewhere
    n1 = ndimage.gaussian_filter(rng.standard_normal(h.shape), 1.2)
    n2 = ndimage.gaussian_filter(rng.standard_normal(h.shape), 4.0)
    h = h + n1 * 0.22 * gravel + n2 * 1.2 * (1 - water)

    # --- rivers: downhill-only surface a little below the banks, carved beds ---
    wet = water > 0.5
    level = solve_water_level(h, wet) - 0.35
    dist_in = ndimage.distance_transform_edt(wet) * SPACING          # metres from the shore
    depth = np.clip(0.3 + dist_in * 0.12, 0.3, 1.15)
    h = np.where(wet, level - depth, h)
    dist_out, (br, bc) = ndimage.distance_transform_edt(~wet, return_indices=True)
    dist_out = dist_out * SPACING
    near_level = level[br, bc]
    bank_min = near_level + 0.3 + dist_out * 0.12
    h = np.where(~wet & (dist_out <= 10.0), np.maximum(h, bank_min), h)
    # water surface: the river itself plus a thin band under the banks for the mesh edges
    level_ext = np.where(wet, level, np.where(dist_out <= 4.0, near_level, -1000.0))

    # --- roads: built on top, crossing water on causeways ---
    h, roads = build_roads(h, wet, level_ext, road_lines)
    return h.astype(np.float32), level_ext.astype(np.float32), dist_in, roads


def deep_water(surf, dist_grid):
    """Mark deep water (needs a snorkel) where far from the shore."""
    idx = np.clip((np.arange(S) / SPACING).astype(int), 0, N - 1)
    d = dist_grid[np.ix_(idx, idx)]
    out = surf.copy()
    out[(surf == 5) & (d > 3.5)] = 6
    return out


# --- colour -------------------------------------------------------------------
def make_color(surf, rng, parcels):
    lut = np.array([SURFACES[i][1] for i in range(len(SURFACES))], dtype=np.float32)
    col = lut[surf]
    # field patchwork: 40 m parcels on the Roman grid with different crops
    yy, xx = np.mgrid[0:S, 0:S]
    parcel = (parcels * 2654435761 % 1000003) % len(FIELD_TINTS)
    tints = np.array(FIELD_TINTS, dtype=np.float32)[parcel]
    is_field = surf == 4
    col[is_field] = tints[is_field]
    # crop rows, direction alternating per parcel
    vertical = (parcels * 40503 % 7) < 4
    rows = np.where(vertical, xx % 4 == 0, yy % 4 == 0) & is_field
    col[rows] *= 0.9
    # low-frequency and pixel noise
    lf = ndimage.gaussian_filter(rng.standard_normal((S // 8, S // 8)), 2.0)
    lf = np.kron(lf, np.ones((8, 8)))[:S, :S] * 10.0
    hf = rng.standard_normal((S, S)) * 1.5
    col += (lf + hf)[..., None]
    # gravel: scattered pale stones
    stones = (rng.random((S, S)) < 0.06) & np.isin(surf, (2, 3))
    col[stones] += 28
    return np.clip(col, 0, 255).astype(np.uint8)


# --- detail textures ------------------------------------------------------------------
D = 256   # detail tile size in px (one tile covers DETAIL_METRES in game)


def _wrap_noise(rng, sigma, amp=1.0):
    n = ndimage.gaussian_filter(rng.standard_normal((D, D)), sigma, mode="wrap")
    return n / (n.std() + 1e-6) * amp


def _pebbles(rng, count, rmin, rmax, base, light=0.35, gap=-0.35):
    """Tileable field of rounded stones lit from the top-left."""
    img = np.full((D, D), gap, dtype=np.float32)
    yy, xx = np.mgrid[0:D, 0:D]
    for _ in range(count):
        cx, cy, r = rng.uniform(0, D), rng.uniform(0, D), rng.uniform(rmin, rmax)
        dx = (xx - cx + D / 2) % D - D / 2
        dy = (yy - cy + D / 2) % D - D / 2
        rr = np.sqrt((dx / r) ** 2 + (dy / (r * rng.uniform(0.6, 1.0))) ** 2)
        inside = rr < 1.0
        shade = base + rng.uniform(-0.25, 0.25) + light * np.clip(-(dx + dy) / (r * 1.6), -1, 1)
        img = np.where(inside, np.maximum(img, shade - rr * 0.15), img)
    return img


def make_detail(rng):
    """One grayscale tile per surface id, mean ~0.5. The shader multiplies the
    macro colour by (detail * 2), so 0.5 means 'no change'."""
    tiles = []
    yy, xx = np.mgrid[0:D, 0:D]
    fine = lambda a: _wrap_noise(rng, 0.7, a)
    # 0 grass: short blades (vertically stretched noise) and darker clumps
    g = ndimage.gaussian_filter(rng.standard_normal((D, D)), (2.2, 0.5), mode="wrap")
    tiles.append(g / g.std() * 0.12 + _wrap_noise(rng, 10, 0.08) + fine(0.04))
    # 1 asphalt: fine aggregate grain and a few thin cracks
    a = fine(0.07) + _wrap_noise(rng, 2, 0.03)
    for _ in range(5):
        x, y = rng.uniform(0, D, 2)
        ang = rng.uniform(0, np.pi)
        for t in range(int(rng.integers(30, 90))):
            ang += rng.normal(0, 0.25)
            x, y = (x + np.cos(ang)) % D, (y + np.sin(ang)) % D
            a[int(y), int(x)] -= 0.25
    tiles.append(a)
    # 2 gravel (riverbed shingle): dense pale pebbles
    tiles.append(_pebbles(rng, 420, 4, 11, 0.1) + fine(0.05))
    # 3 magredi: dry grass with scattered stones and tufts
    m = ndimage.gaussian_filter(rng.standard_normal((D, D)), (1.8, 0.6), mode="wrap")
    m = m / m.std() * 0.08 + _wrap_noise(rng, 6, 0.06)
    st = _pebbles(rng, 70, 3, 8, 0.25, gap=-9)
    tiles.append(np.where(st > -5, st, m))
    # 4 field: ploughed furrows with clods
    f = np.sin(xx / D * 2 * np.pi * 12) * 0.14 + _wrap_noise(rng, 1.5, 0.08) + _wrap_noise(rng, 8, 0.05)
    tiles.append(f)
    # 5/6 water beds: smooth river stones (seen through the water)
    w = _pebbles(rng, 160, 8, 18, 0.0, light=0.25, gap=-0.2)
    tiles.append(w)
    tiles.append(w * 0.8)
    # 7 woods: leaf litter, blotchy and dark
    tiles.append(_wrap_noise(rng, 3, 0.12) + _wrap_noise(rng, 1, 0.06) - 0.04)
    # 8 town: square paving slabs (64 px = 1/4 tile) with grout
    slab = ((xx % 64 < 3) | (yy % 64 < 3)).astype(np.float32)
    jitter = np.kron(rng.uniform(-0.06, 0.06, (D // 64, D // 64)), np.ones((64, 64)))
    tiles.append(jitter + fine(0.04) - slab * 0.3)
    # 9 track: packed dirt with two wheel ruts and small gravel
    rut = np.exp(-(((xx % 128) - 40) / 10.0) ** 2) + np.exp(-(((xx % 128) - 88) / 10.0) ** 2)
    tiles.append(-rut * 0.12 + _pebbles(rng, 160, 2, 5, 0.1, gap=-9).clip(-0.4, 1) * 0.0 + fine(0.07) + _wrap_noise(rng, 5, 0.05))
    out = []
    for t in tiles:
        t = np.where(t < -5, 0, t)
        t = t - t.mean()
        out.append(np.clip(0.5 + t, 0.05, 0.95))
    strip = np.concatenate(out, axis=0)
    return (strip * 255).astype(np.uint8)


# --- trees --------------------------------------------------------------------
def place_trees(surf, h_real, rng):
    """kind 0 = poplar (plantation grid), 1 = broadleaf, 2 = shrub."""
    trees = []
    # woods: jittered 7 m grid; plantations in the plain become strict poplar rows
    step = 7
    for y in range(3, S, step):
        for x in range(3, S, step):
            s = surf[y, x]
            if s == 7:
                hv = h_real[min(N - 1, int(y / SPACING)), min(N - 1, int(x / SPACING))]
                if hv < 150.0:
                    trees.append((x - S / 2, y - S / 2, 0, rng.uniform(0.9, 1.15)))
                elif rng.random() < 0.8:
                    trees.append((x - S / 2 + rng.uniform(-2.5, 2.5), y - S / 2 + rng.uniform(-2.5, 2.5), 1, rng.uniform(0.7, 1.3)))
            elif s == 3 and rng.random() < 0.035:
                trees.append((x - S / 2 + rng.uniform(-3, 3), y - S / 2 + rng.uniform(-3, 3), 2, rng.uniform(0.6, 1.4)))
            elif s == 0 and rng.random() < 0.004:
                trees.append((x - S / 2 + rng.uniform(-3, 3), y - S / 2 + rng.uniform(-3, 3), 1, rng.uniform(0.8, 1.3)))
    return np.array(trees, dtype=np.float32)


# --- points of interest -----------------------------------------------------------
def find_pois(surf, h, quarries):
    def to_world(px, py):
        return float(px - S / 2), float(py - S / 2)

    def height_at(wx, wz):
        return float(h[int(np.clip((wz + GAME_SIZE / 2) / SPACING, 0, N - 1)), int(np.clip((wx + GAME_SIZE / 2) / SPACING, 0, N - 1))])

    pois = {}
    # Hamlet: Spilimbergo's position, snapped to the nearest asphalt
    sx, sy = lonlat_to_px(12.902, 46.111)
    road = np.argwhere(surf == 1)
    d = (road[:, 1] - sx) ** 2 + (road[:, 0] - sy) ** 2
    ry, rx = road[np.argmin(d)]
    hx, hz = to_world(rx, ry)
    pois["hamlet"] = {"x": hx, "z": hz, "y": height_at(hx, hz), "name": "Spilimbergo"}
    # Monolith: on the magredi near Vivaro, on the magredi pixel nearest that point
    mx, my = lonlat_to_px(12.775, 46.075)
    mag = np.argwhere(surf == 3)
    d = (mag[:, 1] - mx) ** 2 + (mag[:, 0] - my) ** 2
    py, px = mag[np.argmin(d)]
    wx, wz = to_world(px, py)
    pois["monolith"] = {"x": wx, "z": wz, "y": height_at(wx, wz)}
    # Floating rock: above the largest quarry pit (missing earth)
    if quarries:
        def area(r):
            a = 0.0
            for i in range(len(r)):
                x1, y1 = r[i]; x2, y2 = r[(i + 1) % len(r)]
                a += x1 * y2 - x2 * y1
            return abs(a) / 2
        q = max(quarries, key=area)
        cx = sum(p[0] for p in q) / len(q)
        cy = sum(p[1] for p in q) / len(q)
        wx, wz = to_world(cx, cy)
        pois["floating_rock"] = {"x": wx, "z": wz, "y": height_at(wx, wz), "pit_area_m2": area(q)}
    return pois


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dem", required=True)
    ap.add_argument("--osm", required=True)
    ap.add_argument("--out", default="data/slice")
    ap.add_argument("--preview", default=None, help="optional path for a preview PNG")
    ap.add_argument("--max-tracks", type=int, default=260)
    ap.add_argument("--tertiary", action="store_true", help="also draw tertiary roads")
    args = ap.parse_args()
    rng = np.random.default_rng(1977)
    os.makedirs(args.out, exist_ok=True)

    print("DEM...")
    h_real = load_dem(args.dem)
    print(f"  real height {h_real.min():.0f}..{h_real.max():.0f} m")
    print("OSM...")
    osm = json.load(open(args.osm))
    surf, quarries, road_lines = rasterize(osm, args)
    parcels = make_parcels(rng)
    # a few plain parcels become poplar plantations (the gridded artificial woods)
    poplar = ((parcels * 2246822519 % 1000003) % 100 < 7) & (surf == 4)
    surf[poplar] = 7
    print("heights & water...")
    h, water, dist, roads = edit_heights(h_real, surf, rng, road_lines)
    surf = deep_water(surf, dist)
    print("colour...")
    col = make_color(surf, rng, parcels)
    print("trees...")
    trees = place_trees(surf, h_real, rng)
    pois = find_pois(surf, h, quarries)

    h.tofile(os.path.join(args.out, "height.bin"))
    water.tofile(os.path.join(args.out, "water.bin"))
    surf.astype(np.uint8).tofile(os.path.join(args.out, "surface.bin"))
    Image.fromarray(col, "RGB").save(os.path.join(args.out, "color.png"), optimize=True)
    Image.fromarray(make_detail(rng), "L").convert("RGB").save(os.path.join(args.out, "detail.png"), optimize=True)
    trees.tofile(os.path.join(args.out, "trees.bin"))
    road_json = [{"k": r["k"], "w": r["w"], "p": [round(float(v), 2) for xyz in zip(r["x"], r["y"], r["z"]) for v in xyz]} for r in roads]
    json.dump(road_json, open(os.path.join(args.out, "roads.json"), "w"), separators=(",", ":"))
    print(f"roads exported: {len(road_json)}")
    counts = {SURFACES[k][0]: int((surf == k).sum()) for k in SURFACES}
    meta = {
        "game_size": GAME_SIZE, "grid": N, "spacing": SPACING, "surface_size": S,
        "vscale": VSCALE, "hscale": 10,
        "bbox": {"lat_n": LAT_N, "lat_s": LAT_S, "lon_w": LON_W, "lon_e": LON_E},
        "height_range": [float(h.min()), float(h.max())],
        "surfaces": {str(k): v[0] for k, v in SURFACES.items()},
        "surface_pixels": counts,
        "trees": int(len(trees)),
        "pois": pois,
        "attribution": "Map data © OpenStreetMap contributors (ODbL). Elevation: Copernicus DEM GLO-30 © DLR e.V. 2010-2014 and © Airbus Defence and Space GmbH 2014-2018, provided under COPERNICUS by the European Union and ESA.",
    }
    json.dump(meta, open(os.path.join(args.out, "meta.json"), "w"), indent=2)
    print(json.dumps({k: meta[k] for k in ("height_range", "trees", "pois", "surface_pixels")}, indent=1))

    if args.preview:
        shade = ndimage.sobel(h, 1) * 0.6 - ndimage.sobel(h, 0) * 0.6
        idx = np.clip((np.arange(S) / SPACING).astype(int), 0, N - 1)
        sh = shade[np.ix_(idx, idx)]
        pv = np.clip(col.astype(np.float32) + sh[..., None] * 6, 0, 255).astype(np.uint8)
        img = Image.fromarray(pv, "RGB")
        d = ImageDraw.Draw(img)
        for name, p in pois.items():
            x, y = p["x"] + S / 2, p["z"] + S / 2
            d.ellipse([x - 14, y - 14, x + 14, y + 14], outline=(255, 0, 0), width=4)
            d.text((x + 18, y - 8), name, fill=(255, 0, 0))
        img.resize((1024, 1024)).save(args.preview)


if __name__ == "__main__":
    main()

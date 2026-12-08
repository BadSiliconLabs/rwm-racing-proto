#!/usr/bin/env python3
"""Bake the Milestone 1 slice (Tagliamento + magredi) from real open data.

Inputs (downloaded separately, see tools/README.md):
  - Copernicus GLO-30 DEM tile N46 E012 (GeoTIFF)
  - OpenStreetMap extract for the bbox as Overpass JSON

Roads and rivers are built as one network first (see network.py); the surface
map, colour texture and trees are then derived from the final geometry so
everything lines up.

Outputs (in data/slice/):
  height.bin   float32 [N*N]   terrain height in game metres (grid spacing = SPACING)
  water.bin    float32 [N*N]   water surface height, or -1000 where dry
  surface.bin  uint8  [S*S]    surface class per game metre (see SURFACES)
  color.png    RGB    [S*S]    terrain colour texture (1 px = 1 game metre)
  trees.bin    float32 [T*4]   x, z, kind, scale
  roads.json   road/track centre lines with height profiles, bridge and ford ranges
  junctions.json  road junction patches (x, y, z, radius)
  detail.png   per-surface tiling detail textures (vertical strip)
  meta.json    sizes, scales, points of interest, attribution

Scale: distances 1:10, heights 1:VSCALE. Game X = east, game Z = south, origin = map centre.
"""
import argparse, json, math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import network as net
import farmland as farm
import buildings as bld
import edits as ed
import numpy as np
import tifffile
from PIL import Image, ImageDraw
from scipy import ndimage

# --- slice definition --------------------------------------------------------
# The map is centred on CENTRE; --size k makes it k times wider (k = 1: 20 km of
# real land, 2 km in the game). Keeping the centre and the scale means game
# coordinates (and hand edits) stay valid when the map grows.
CENTRE_LAT, CENTRE_LON = 46.11, 12.87
HALF_LAT, HALF_LON = 0.09, 0.13
LAT_N, LAT_S = 46.20, 46.02
LON_W, LON_E = 12.74, 13.00
GAME_SIZE = 2048            # metres (game) per side
N = 1025                    # height grid vertices per side -> 2 m spacing
SPACING = GAME_SIZE / (N - 1)
S = 2048                    # surface/colour raster per side -> 1 m per px


M_PER_DEG_LON = 2048 / (2 * HALF_LON)     # game metres per degree (fixed scale)
M_PER_DEG_LAT = 2048 / (2 * HALF_LAT)


def set_size(k, centre=None):
    global LAT_N, LAT_S, LON_W, LON_E, GAME_SIZE, N, SPACING, S, CENTRE_LAT, CENTRE_LON
    if centre:
        CENTRE_LAT, CENTRE_LON = centre
    LAT_N, LAT_S = CENTRE_LAT + HALF_LAT * k, CENTRE_LAT - HALF_LAT * k
    LON_W, LON_E = CENTRE_LON - HALF_LON * k, CENTRE_LON + HALF_LON * k
    GAME_SIZE = 2048 * k
    N = 1024 * k + 1
    SPACING = GAME_SIZE / (N - 1)
    S = 2048 * k
VSCALE = 4.0                # vertical compression
RELIEF = 0.55               # extra compression of local relief (hills, terraces)
MOUNTAIN = 0.4              # compression of heights above the local valley floor (hills, Prealps)
MOUNTAIN_KNEE = 3.0         # game metres above the floor before that starts (the plain stays as is)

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


def lonlat_to_px(lon, lat):
    """Real lon/lat -> surface raster pixel (float)."""
    x = (lon - LON_W) / (LON_E - LON_W) * S
    y = (LAT_N - lat) / (LAT_N - LAT_S) * S
    return x, y


def load_dem(paths):
    """Copernicus GLO-30 tiles (any number, named ..._N46_00_E012_00_DEM.tif),
    stitched into one mosaic and resampled onto the height grid."""
    import re
    tiles = {}
    for p in paths:
        m = re.search(r"([NS])(\d+)_00_([EW])(\d+)_00", os.path.basename(p))
        lat = int(m.group(2)) * (1 if m.group(1) == "N" else -1)
        lon = int(m.group(4)) * (1 if m.group(3) == "E" else -1)
        tiles[(lat, lon)] = p
    lat0, lat1 = math.floor(LAT_S), math.floor(LAT_N - 1e-9)
    lon0, lon1 = math.floor(LON_W), math.floor(LON_E - 1e-9)
    T = 3600
    mosaic = np.zeros(((lat1 - lat0 + 1) * T, (lon1 - lon0 + 1) * T), np.float32)
    for la in range(lat0, lat1 + 1):
        for lo in range(lon0, lon1 + 1):
            if (la, lo) not in tiles:
                sys.exit(f"missing DEM tile N{la} E{lo:03d}")
            a = tifffile.imread(tiles[(la, lo)]).astype(np.float32)
            assert a.shape == (T, T), a.shape
            r0 = (lat1 - la) * T
            c0 = (lo - lon0) * T
            mosaic[r0:r0 + T, c0:c0 + T] = a
    jj, ii = np.meshgrid(np.arange(N), np.arange(N))
    lon = LON_W + jj / (N - 1) * (LON_E - LON_W)
    lat = LAT_N - ii / (N - 1) * (LAT_N - LAT_S)
    r = (lat1 + 1 - lat) * T
    c = (lon - lon0) * T
    # light pre-smoothing removes canopy/building spikes from the surface model
    a = ndimage.gaussian_filter(mosaic, 0.8)
    return ndimage.map_coordinates(a, [r, c], order=3, mode="nearest")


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


def downsample_mask(mask_s):
    """1 m raster mask -> fraction on the 2 m height grid."""
    m = mask_s.astype(np.float32)
    # sample at vertex positions (vertex i at metre i*SPACING)
    idx = np.clip((np.arange(N) * SPACING).astype(int), 0, S - 1)
    return ndimage.uniform_filter(m, 3)[np.ix_(idx, idx)]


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
    # 4 field: soil clods and crop litter (rows come from the colour map, per parcel)
    tiles.append(_wrap_noise(rng, 1.5, 0.08) + _wrap_noise(rng, 5, 0.06) + fine(0.03))
    # 5/6 water beds: smooth river stones (seen through the water)
    w = _pebbles(rng, 160, 8, 18, 0.0, light=0.25, gap=-0.2)
    tiles.append(w)
    tiles.append(w * 0.8)
    # 7 woods / plantations: grassy understory with soft shade patches (not gravel)
    gw = ndimage.gaussian_filter(rng.standard_normal((D, D)), (2.0, 0.5), mode="wrap")
    tiles.append(gw / gw.std() * 0.09 + _wrap_noise(rng, 12, 0.07) + fine(0.03))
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


# --- OSM -> land cover, water, ways --------------------------------------------------
AREA_ORDER = [0, 4, 7, 3, 8, 2]
# by class, so a strada statale reads clearly wider than a provinciale
ROAD_WIDTH = {"motorway": 13, "trunk": 10.5, "primary": 8.5, "secondary": 6, "tertiary": 5}
WATERWAY = {"river": (11, 0.0), "canal": (4, 80.0), "stream": (2.5, 120.0)}   # width, minimum length (m)
COLORS = {k: v[1] for k, v in SURFACES.items()}


def _length(c):
    return float(sum(math.hypot(c[i + 1][0] - c[i][0], c[i + 1][1] - c[i][1]) for i in range(len(c) - 1)))


def clip_to_map(c, margin=6.0):
    """Split a polyline into the pieces that lie inside the map (OSM returns whole
    ways that cross the boundary)."""
    out, cur = [], []
    for p in c:
        inside = margin <= p[0] <= S - margin and margin <= p[1] <= S - margin
        if inside:
            cur.append(p)
        elif cur:
            if len(cur) >= 2:
                out.append(cur)
            cur = []
    if len(cur) >= 2:
        out.append(cur)
    return out


def parse_osm(osm, args):
    areas = {k: [] for k in AREA_ORDER}
    areas["industrial"] = []
    water_polys, quarries, roads, tracks, waterways = [], [], [], [], []
    for el in osm["elements"]:
        t = el.get("tags", {})
        hw = t.get("highway")
        if hw:
            c = way_coords(el)
            if len(c) >= 2:
                for piece in clip_to_map(c):
                    if hw in ROAD_WIDTH and (hw != "tertiary" or args.tertiary):
                        roads.append((piece, hw, float(ROAD_WIDTH[hw])))
                    elif hw == "track":
                        tracks.append(piece)
            continue
        ww = t.get("waterway")
        if ww in WATERWAY and el["type"] == "way":
            c = way_coords(el)
            width, min_len = WATERWAY[ww]
            if len(c) >= 2 and _length(c) >= min_len:
                waterways.append((c, ww, width))
            continue
        k = classify_area(t)
        if k is None:
            continue
        outer, inner = polygons(el)
        if k == 5:
            water_polys.append((outer, inner))
            continue
        areas[k].append((outer, inner))
        if t.get("landuse") == "industrial":
            areas["industrial"].append((outer, inner))
        if t.get("landuse") == "quarry":
            quarries.extend(outer)
    return areas, water_polys, quarries, roads, tracks, waterways


def land_cover(areas):
    img = Image.new("L", (S, S), 4)   # unmapped plain land = farmland
    d = ImageDraw.Draw(img)
    for k in AREA_ORDER:
        for outer, inner in areas[k]:
            for r in outer:
                d.polygon(r, fill=k)
            for r in inner:
                d.polygon(r, fill=4)
    return np.array(img)


def water_mask(water_polys, waterways):
    img = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(img)
    for outer, inner in water_polys:
        for r in outer:
            d.polygon(r, fill=1)
        for r in inner:
            d.polygon(r, fill=0)
    for c, kind, w in waterways:
        d.line(c, fill=1, width=max(1, int(round(w))), joint="curve")
    m = np.array(img) > 0
    # to the height grid: keep thin streams continuous (max over each 2x2 block)
    idx = np.clip((np.arange(N) * SPACING).astype(int), 0, S - 1)
    return ndimage.maximum_filter(m, size=2)[np.ix_(idx, idx)], m


def to_grid(mask_s):
    idx = np.clip((np.arange(N) * SPACING).astype(int), 0, S - 1)
    return ndimage.uniform_filter(mask_s.astype(np.float32), 3)[np.ix_(idx, idx)] > 0.5


def base_terrain(h_real, lc, wet, rng):
    h = (h_real - h_real.min()) / VSCALE
    # Distances shrink 10x but heights only 4x, so local slopes come out ~2.5x
    # steeper than reality. Keep the broad shape of the land, soften local relief.
    broad = ndimage.gaussian_filter(h, 25.0)
    h = broad + (h - broad) * RELIEF
    # Hills and mountains: compress the height above the local valley floor
    # (the plain and the valley bottoms keep theirs), so a real 8% mountain
    # road doesn't come out at 20% at this scale.
    floor = ndimage.gaussian_filter(ndimage.minimum_filter(h, size=301), 60.0)
    floor = np.minimum(floor, h)
    excess = h - floor
    h = floor + np.where(excess > MOUNTAIN_KNEE, MOUNTAIN_KNEE + (excess - MOUNTAIN_KNEE) * MOUNTAIN, excess)
    town = downsample_mask(lc == 8)
    woods = downsample_mask(lc == 7)
    # the DEM is a surface model: remove buildings and canopy, then light overall cleanup
    h = h * (1 - town) + ndimage.gaussian_filter(h, 6.0) * town
    h = h * (1 - woods * 0.85) + ndimage.gaussian_filter(h, 3.0) * woods * 0.85
    h = ndimage.gaussian_filter(h, 1.0)
    # gentle undulation in the open country (no high-frequency noise: that read as jagged)
    und = ndimage.gaussian_filter(rng.standard_normal(h.shape), 6.0)
    und = und / (und.std() + 1e-6) * 0.25
    return h + und * (1 - town) * (~wet)


# --- colour & surface from the final geometry -----------------------------------------
def to_surface_res(grid):
    yy = (np.arange(S) + 0.5) / SPACING
    return ndimage.map_coordinates(grid, np.meshgrid(yy, yy, indexing="ij"), order=1, mode="nearest").astype(np.float32)


def finish_maps(lc, h, level_ext, chains, farmland, rng):
    """Surface ids and colour from the final heights, water, fields and road ribbons."""
    ids, crop, pu, ditch_s = farmland
    defined = level_ext > -999
    _, (ir, ic) = ndimage.distance_transform_edt(~defined, return_indices=True)
    level_fill = level_ext[ir, ic]
    H1 = to_surface_res(h)
    L1 = to_surface_res(level_fill)
    band = to_surface_res(defined.astype(np.float32)) > 0.5
    depth = np.where(band, L1 - H1, -1.0)
    surf = lc.copy()
    surf[depth > 0.03] = 5
    surf[depth > 0.6] = 6
    lut = np.array([COLORS[i] for i in range(len(COLORS))], dtype=np.float32)
    col = lut[np.where(np.isin(surf, (5, 6)), 2, surf)]      # under water: riverbed gravel
    # fields: colour by crop, varied per parcel, with rows along the parcel
    crop_lut = np.zeros((8, 3), np.float32)
    for k, c in farm.CROP_COLORS.items():
        crop_lut[k] = c
    field = (crop > 0) & (crop < 6) & (surf < 5)
    var = ((ids * 2654435761 % 1000003) % 21 - 10).astype(np.float32)
    fc = crop_lut[crop] + var[..., None] * 1.2
    col[field] = fc[field]
    # poplar plantations: mown grass between the tree rows
    plant = (crop == 6) & (surf == 7)
    col[plant] = np.array([98, 128, 64], np.float32) + var[plant][..., None] * 1.5
    # fossi: damp dark green banks
    ditch = ditch_s & (surf < 5)
    col[ditch] = col[ditch] * 0.45 + np.array([70, 92, 52], np.float32) * 0.55
    # under water: wet riverbed stones, darker with depth (the water mesh adds the colour)
    wet = depth > 0.03
    bed = np.array([120, 116, 100], np.float32) * (1.0 - np.clip(depth, 0, 1.2)[..., None] * 0.35)
    col[wet] = bed[wet]
    # damp margin along the shore
    shore = (depth > -0.12) & ~wet & band
    col[shore] = col[shore] * 0.8 + np.array([110, 106, 90], np.float32) * 0.2
    lf = ndimage.gaussian_filter(rng.standard_normal((S // 8, S // 8)), 2.0)
    col += (np.kron(lf, np.ones((8, 8)))[:S, :S] * 10.0 + rng.standard_normal((S, S)) * 1.5)[..., None]
    stones = (rng.random((S, S)) < 0.06) & np.isin(surf, (2, 3))
    col[stones] += 28
    # roads: dusty shoulder, then the carriageway (the ribbon mesh sits on top)
    img = Image.fromarray(np.clip(col, 0, 255).astype(np.uint8), "RGB")
    sd_img = Image.fromarray(surf, "L")
    dc, ds = ImageDraw.Draw(img), ImageDraw.Draw(sd_img)
    for c in chains:
        pts = c["pts"]
        spans = np.zeros(len(pts), bool)
        for a, b in c["bridges"]:
            spans[a:b + 1] = True
        for i0, i1 in net.runs(~spans):
            seg = [tuple(p) for p in pts[i0:i1 + 1]]
            if len(seg) < 2:
                continue
            w = int(round(c["width"]))
            track = c["kind"] == "track"
            dc.line(seg, fill=(150, 140, 118) if not track else (160, 150, 124), width=w + 3, joint="curve")
            dc.line(seg, fill=(70, 72, 74) if not track else COLORS[9], width=w, joint="curve")
            ds.line(seg, fill=9 if track else 1, width=w, joint="curve")
    return np.array(sd_img), np.array(img), depth


def place_trees(surf, h_real, road_d, rng, poplars, crop, ditch_s):
    """kind 0 = poplar (plantation rows), 1 = broadleaf, 2 = shrub. Never on roads, in water or ditches."""
    trees = []
    keep_out = ditch_s | np.isin(surf, (1, 5, 6, 9))
    for x, y in poplars:
        xi, yi = int(x), int(y)
        if keep_out[yi, xi] or road_d[min(N - 1, int(y / SPACING)), min(N - 1, int(x / SPACING))] < 6.0:
            continue
        trees.append((x - S / 2, y - S / 2, 0, rng.uniform(0.9, 1.15)))
    step = 7
    for y in range(3, S, step):
        for x in range(3, S, step):
            gy, gx = min(N - 1, int(y / SPACING)), min(N - 1, int(x / SPACING))
            if road_d[gy, gx] < 6.0 or keep_out[y, x]:
                continue
            s = surf[y, x]
            if s == 7 and crop[y, x] != 6:
                if rng.random() < 0.8:
                    trees.append((x - S / 2 + rng.uniform(-2.5, 2.5), y - S / 2 + rng.uniform(-2.5, 2.5), 1, rng.uniform(0.7, 1.3)))
            elif s == 3 and rng.random() < 0.035:
                trees.append((x - S / 2 + rng.uniform(-3, 3), y - S / 2 + rng.uniform(-3, 3), 2, rng.uniform(0.6, 1.4)))
            elif s in (0, 4) and rng.random() < 0.003:
                trees.append((x - S / 2 + rng.uniform(-3, 3), y - S / 2 + rng.uniform(-3, 3), 1, rng.uniform(0.8, 1.3)))
    return np.array(trees, dtype=np.float32)


def find_pois(surf, h, quarries, road_d=None):
    def to_world(px, py):
        return float(px - S / 2), float(py - S / 2)

    def height_at(wx, wz):
        return float(h[int(np.clip((wz + GAME_SIZE / 2) / SPACING, 0, N - 1)), int(np.clip((wx + GAME_SIZE / 2) / SPACING, 0, N - 1))])

    pois = {}
    sx, sy = lonlat_to_px(12.902, 46.111)
    road = np.argwhere(surf == 1)
    ry, rx = road[np.argmin((road[:, 1] - sx) ** 2 + (road[:, 0] - sy) ** 2)]
    hx, hz = to_world(rx, ry)
    pois["hamlet"] = {"x": hx, "z": hz, "y": height_at(hx, hz), "name": "Spilimbergo"}
    mx, my = lonlat_to_px(12.775, 46.075)
    mag = np.argwhere(surf == 3)
    py, px = mag[np.argmin((mag[:, 1] - mx) ** 2 + (mag[:, 0] - my) ** 2)]
    wx, wz = to_world(px, py)
    pois["monolith"] = {"x": wx, "z": wz, "y": height_at(wx, wz)}
    if quarries:
        def area(r):
            return abs(sum(r[i][0] * r[(i + 1) % len(r)][1] - r[(i + 1) % len(r)][0] * r[i][1] for i in range(len(r)))) / 2
        q = max(quarries, key=area)
        wx, wz = to_world(sum(p[0] for p in q) / len(q), sum(p[1] for p in q) / len(q))
        pois["floating_rock"] = {"x": wx, "z": wz, "y": height_at(wx, wz), "pit_area_m2": area(q)}
    # more monoliths on bigger maps, each as far as possible from the other
    # strange places: on a hill near a road or track, on a gravel bar, in the fields
    if road_d is not None and GAME_SIZE > 2048:
        taken = [np.array([p["x"], p["z"]]) for p in pois.values()]
        m = 150
        yy, xx = np.mgrid[m:S - m:8, m:S - m:8]
        gx = np.clip((xx / SPACING).astype(int), 0, N - 1)
        gy = np.clip((yy / SPACING).astype(int), 0, N - 1)
        hh = h[gy, gx]
        near_road = road_d[gy, gx] < 120.0
        def far_from_taken(mask):
            if not mask.any():
                return None
            d = np.full(mask.shape, np.inf)
            for t in taken:
                d = np.minimum(d, np.hypot(xx - S / 2 - t[0], yy - S / 2 - t[1]))
            d = np.where(mask, d, -1)
            i = np.unravel_index(np.argmax(d), d.shape)
            return (float(xx[i] - S / 2), float(yy[i] - S / 2)) if d[i] > 600 else None
        dry = surf[yy, xx]
        inner = np.hypot(xx - S / 2, yy - S / 2) < S * 0.42
        hill = near_road & (hh > np.percentile(hh, 90)) & inner
        low = hh < np.percentile(hh, 50)
        for key, mask in (("monolith_hill", hill), ("monolith_river", (dry == 2) & low & inner), ("monolith_fields", (dry == 4) & inner)):
            at = far_from_taken(mask)
            if at:
                pois[key] = {"x": at[0], "z": at[1], "y": height_at(*at)}
                taken.append(np.array(at))
        # sky islands: high above the land, as far as possible from everything strange
        for k in range(3):
            at = far_from_taken(inner)
            if at:
                pois[f"sky_island_{k + 1}"] = {"x": at[0], "z": at[1], "y": height_at(*at)}
                taken.append(np.array(at))
    return pois


def petrol_spots(chains, towns):
    """A petrol station in every town (not village) except Spilimbergo, beside
    the main road nearest its centre. Stored on the town: pump = [x, z, along
    x, along z, side x, side z]; returns the positions."""
    road = [c for c in chains if c["kind"] != "track" and len(c["pts"]) > 8]
    if not road:
        return []
    P = np.concatenate([c["pts"][3:-3] for c in road])
    T = np.concatenate([np.gradient(c["pts"], axis=0)[3:-3] for c in road])
    W = np.concatenate([np.full(len(c["pts"]) - 6, c["width"]) for c in road])
    out = []
    for t in towns:
        if t["k"] != "town" or t["name"] == "Spilimbergo":
            continue
        c = np.array([t["x"] + S / 2, t["z"] + S / 2])
        d = np.hypot(*(P - c).T)
        i = int(np.argmin(d))
        if d[i] > 250.0:
            continue
        a = T[i] / (np.hypot(*T[i]) + 1e-9)
        side = np.array([-a[1], a[0]])
        if side @ (c - P[i]) < 0:          # build on the town side of the road
            side = -side
        at = P[i] + side * (W[i] * 0.5 + 8.5)
        t["pump"] = [round(float(at[0] - S / 2), 1), round(float(at[1] - S / 2), 1), round(float(a[0]), 3), round(float(a[1]), 3), round(float(side[0]), 3), round(float(side[1]), 3)]
        out.append((float(at[0] - S / 2), float(at[1] - S / 2)))
    return out


def direction_signs(chains, clusters, node_h, towns):
    """At each junction, on each main road leaving it: a small sign naming the
    village that road leads to (the named place nearest the road within its
    first 600 m, not the one you're in) and the real distance in km."""
    named = [t for t in towns if t["k"] in ("town", "village")]
    if not named:
        return []
    TP = np.array([[t["x"] + S / 2, t["z"] + S / 2] for t in named])
    out = []
    for c in chains:
        if c["kind"] == "track" or len(c["pts"]) < 6:
            continue
        for which in ("start", "end"):
            g = c.get(which)
            if g is None or g not in node_h:
                continue
            p = c["pts"] if which == "start" else c["pts"][::-1]
            seg = np.r_[0.0, np.cumsum(np.hypot(*np.diff(p, axis=0).T))]
            far = p[seg <= 600.0]
            centre = np.asarray(clusters[g])
            d_here = np.hypot(*(TP - centre).T)
            best, best_d = None, 1e9
            for k in range(0, len(far), 5):
                dd = np.hypot(*(TP - far[k]).T)
                dd = np.where(d_here < 90.0, np.inf, dd)          # not the village you're in
                i = int(np.argmin(dd))
                if dd[i] < 70.0 and dd[i] + seg[k] * 0.2 < best_d:
                    best, best_d = i, dd[i] + seg[k] * 0.2
            if best is None:
                continue
            i0 = min(len(p) - 1, 6)                                # ~12 m into the road
            t_ = p[min(i0 + 1, len(p) - 1)] - p[i0 - 1]
            t_ = t_ / (np.hypot(*t_) + 1e-9)
            side = np.array([-t_[1], t_[0]])
            at = p[i0] + side * (c["width"] * 0.5 + 1.6)
            km = max(1, int(round(np.hypot(*(TP[best] - centre)) * 1.25 * 10 / 1000)))
            out.append({"x": round(float(at[0] - S / 2), 1), "z": round(float(at[1] - S / 2), 1),
                        "fx": round(float(-t_[0]), 3), "fz": round(float(-t_[1]), 3),
                        "text": f"{named[best]['name']} {km}"})
    return out


def load_comuni(args):
    """The comuni (municipalities) for the map labels: the seat (admin_centre
    node) of each, or the middle of its boundary if it has none."""
    path = args.comuni
    if path is None:
        cand = os.path.join(os.path.dirname(args.osm), os.path.basename(args.osm).replace("osm_", "comuni_"))
        path = cand if os.path.exists(cand) else None
    if not path or not os.path.exists(path):
        return []
    d = json.load(open(path)).get("elements", [])
    seats = {e["tags"].get("name"): e for e in d if e["type"] == "node" and "tags" in e}
    out = []
    for r in d:
        if r["type"] != "relation":
            continue
        name = r.get("tags", {}).get("name")
        if not name:
            continue
        n = seats.get(name)
        lat, lon = (n["lat"], n["lon"]) if n else (r["center"]["lat"], r["center"]["lon"])
        x, y = lonlat_to_px(lon, lat)
        if 20 <= x <= S - 20 and 20 <= y <= S - 20:
            out.append({"name": name, "x": round(x - S / 2, 1), "z": round(y - S / 2, 1)})
    print(f"  {len(out)} comuni on the map")
    return out


def load_places(args):
    """Town, village and hamlet names inside the map, in game coordinates."""
    path = args.places
    if path is None:
        base = os.path.basename(args.osm).replace("osm_", "places_")
        cand = os.path.join(os.path.dirname(args.osm), base)
        path = cand if os.path.exists(cand) else None
    if not path or not os.path.exists(path):
        return []
    out = []
    for e in json.load(open(path)).get("elements", []):
        t = e.get("tags", {})
        if "lat" not in e or not t.get("name") or t.get("place") not in ("city", "town", "village", "hamlet"):
            continue
        if t.get("place") == "city":
            t = dict(t, place="town")          # cities are towns at this scale
        x, y = lonlat_to_px(e["lon"], e["lat"])
        if 30 <= x <= S - 30 and 30 <= y <= S - 30:
            out.append({"name": t["name"], "k": t["place"], "x": round(x - S / 2, 1), "z": round(y - S / 2, 1)})
    order = {"town": 0, "village": 1, "hamlet": 2}
    out.sort(key=lambda p: (order[p["k"]], p["name"]))
    print(f"  {len(out)} named places")
    return out


# --- main --------------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dem", required=True, nargs="+", help="Copernicus GLO-30 tiles covering the map")
    ap.add_argument("--osm", required=True)
    ap.add_argument("--out", default="data/slice")
    ap.add_argument("--preview", default=None, help="optional path for a preview PNG")
    ap.add_argument("--max-track-km", type=float, default=14.0, help="total length of gravel tracks kept (game km)")
    ap.add_argument("--tertiary", action="store_true", help="also include tertiary roads")
    ap.add_argument("--size", type=int, default=1, help="map size multiplier (1 = 20 km real / 2 km game)")
    ap.add_argument("--centre", default=None, help="map centre as lat,lon (default 46.11,12.87)")
    ap.add_argument("--edits", default="data/edits/edits.json", help="hand edits from the map editor")
    ap.add_argument("--comuni", default=None, help="OSM comuni (admin_level 8) with their seats; default: comuni_*.json next to --osm")
    ap.add_argument("--places", default=None, help="OSM place nodes (towns, villages); default: places_*.json next to --osm")
    args = ap.parse_args()
    centre = tuple(float(v) for v in args.centre.split(",")) if args.centre else None
    set_size(args.size, centre)
    args.max_track_km *= args.size * args.size
    edits = ed.load(args.edits, (CENTRE_LAT, CENTRE_LON), (M_PER_DEG_LON, M_PER_DEG_LAT))
    print(f"map {GAME_SIZE} m, lat {LAT_S:.3f}..{LAT_N:.3f}, lon {LON_W:.3f}..{LON_E:.3f}, {ed.count(edits)} hand edits")
    rng = np.random.default_rng(1977)
    os.makedirs(args.out, exist_ok=True)

    print("DEM + OSM...")
    h_real = load_dem(args.dem)
    areas, water_polys, quarries, road_ways, track_ways, waterways = parse_osm(json.load(open(args.osm)), args)
    road_ways, track_ways = ed.apply_roads(road_ways, track_ways, edits, S)
    # mountain streams: in the game's compressed relief they'd become staircases
    # of flooded terraces; keep only the ones on gentle ground
    kept = []
    for c, kind, w in waterways:
        if kind in ("stream", "canal") and len(c) >= 2:
            a = np.asarray(c, np.float32)
            seg = np.hypot(*(a[1:] - a[:-1]).T) * 10.0           # real metres
            hz = ndimage.map_coordinates(h_real, [a[:, 1] / SPACING, a[:, 0] / SPACING], order=1, mode="nearest")
            if seg.sum() > 0 and np.abs(np.diff(hz)).sum() / seg.sum() > 0.06:
                continue
        kept.append((c, kind, w))
    print(f"  dropped {len(waterways) - len(kept)} steep mountain streams")
    waterways = kept
    lc = ed.apply_surface(land_cover(areas), edits, S)
    wet, wet_s = water_mask(water_polys, waterways)
    if edits["water"]:
        wet_s = ed.apply_water(wet_s, edits, S)
        idx_ = np.clip((np.arange(N) * SPACING).astype(int), 0, S - 1)
        wet = ndimage.maximum_filter(wet_s, size=2)[np.ix_(idx_, idx_)]
    shingle = to_grid(lc == 2)
    print(f"  roads {len(road_ways)} ways, tracks {len(track_ways)}, waterways {len(waterways)}")

    print("terrain + rivers...")
    h = ed.apply_terrain(base_terrain(h_real, lc, wet, rng), edits, S, SPACING)
    # no fields on the hillsides and mountains: steep or high above the valley
    # floor, farmland becomes meadow (it may still be mown, never cropped)
    hs = ndimage.gaussian_filter(h, 2.0)
    gzz, gxx = np.gradient(hs, SPACING)
    slope = np.hypot(gxx, gzz)
    excess = h - ndimage.gaussian_filter(ndimage.minimum_filter(h, size=301), 60.0)
    hilly = ndimage.binary_dilation((slope > 0.12) | (excess > 18.0), iterations=3)
    idx_s = np.clip((np.arange(S) / SPACING).astype(int), 0, N - 1)
    hilly_s = hilly[np.ix_(idx_s, idx_s)]
    print(f"  farmland on hills turned to meadow: {int(((lc == 4) & hilly_s).sum()) / 1e6:.2f} km²")
    lc = np.where((lc == 4) & hilly_s, 0, lc).astype(np.uint8)
    h, level_ext, dist_in = net.carve_rivers(h, wet, SPACING, N)

    print("road network...")
    chains, junctions = net.build_chains(road_ways)
    for c in chains:
        c["pts"] = net.smooth_line(net.resample(c["pts"], 2.0), 1.5)
    chains, clusters = net.cluster_junctions(chains, junctions)
    chains = net.drop_parallel_duplicates(chains)
    # tracks: whole tracks (not single map pieces) that run mostly through the
    # open gravel / magredi, so a track never loses a piece in the middle
    all_tracks, _ = net.build_chains([(c, "track", 3.0) for c in track_ways])
    track_chains, budget = [], args.max_track_km * 1000.0
    for c in sorted(all_tracks, key=net.chain_length, reverse=True):
        pts = net.resample(c["pts"], 4.0)
        xi = np.clip(pts[:, 0].astype(int), 0, S - 1)
        yi = np.clip(pts[:, 1].astype(int), 0, S - 1)
        if np.isin(lc[yi, xi], (2, 3)).mean() < 0.6 or net.chain_length(c) < 12.0:
            continue
        if budget <= 0:
            break
        budget -= net.chain_length(c)
        c["pts"] = net.smooth_line(net.resample(c["pts"], 2.0), 1.5)
        c["start"] = c["end"] = None
        track_chains.append(c)
    joined_t = net.join_gaps(track_chains)
    sd_r, gx_r, gy_r = net.signed_distance(wet | shingle, SPACING)
    sd_t, gx_t, gy_t = net.signed_distance(wet, SPACING)
    stats = {"bridges": 0, "fords": 0, "pushed": 0}
    for group, (sd, gx, gy, clearance) in ((chains, (sd_r, gx_r, gy_r, 2.5)), (track_chains, (sd_t, gx_t, gy_t, 1.0))):
        for c in group:
            before = net.resample(c["pts"], 2.0)
            c["_crossings"] = net.resolve_conflicts(c, sd, gx, gy, SPACING, clearance)
            c["pts"] = net.relax_sharp_turns(c["pts"], c["width"] * 0.9)
            if len(before) != len(c["pts"]) or np.abs(before - c["pts"]).max() > 0.5:
                stats["pushed"] += 1
    chains, clusters = net.finalize_junctions(chains, clusters)
    joined_r = net.join_gaps(chains)
    def _crosses_water(a, b):
        q = net.resample(np.array([a, b]), 1.0)
        return bool((net.sample(sd_t, q[:, 0], q[:, 1], SPACING) < 0.5).any())
    tees = net.connect_dead_ends(chains, clusters, blocked=_crosses_water)
    print(f"  joined gaps: {joined_r} roads, {joined_t} tracks; {tees} roads extended to a T-junction")
    for c in chains:
        c["pts"] = net.resample(c["pts"], 2.0)
    radius = net.trim_at_junctions(chains, clusters)
    track_chains = net.trim_tracks_at_roads(track_chains, chains, SPACING, N)
    all_chains = []
    for group, (sd, gx, gy) in ((chains, (sd_r, gx_r, gy_r)), (track_chains, (sd_t, gx_t, gy_t))):
        for c in group:
            if len(c["pts"]) < 2:
                continue
            n_before = len(c["pts"])
            c["pts"] = net.resample(net.smooth_line(net.remove_loops(c["pts"], c["width"]), 1.0), 2.0) if n_before > 6 else c["pts"]
            stats["loops"] = stats.get("loops", 0) + int(len(c["pts"]) < n_before - 3)
            if len(c["pts"]) < 3:
                continue
            # crossings again on the final (trimmed) line
            d = net.sample(sd, c["pts"][:, 0], c["pts"][:, 1], SPACING)
            cross = [(a, b) for a, b in net.runs(d < c["width"] * 0.5 + 0.5) if net._is_crossing(c["pts"], d, gx, gy, SPACING, a, b)]
            net.road_profile(c, cross, h, level_ext, wet, shingle, SPACING)
            stats["bridges"] += len(c["bridges"])
            stats["fords"] += len(c["fords"])
            all_chains.append(c)
    # junction heights: mean of the road ends meeting there, then blend each end
    node_h = {}
    for c in all_chains:
        for g, idx in ((c.get("start"), 0), (c.get("end"), -1)):
            if g is not None:
                node_h.setdefault(g, []).append(c["y"][idx])
    node_h = {g: float(np.mean(v)) for g, v in node_h.items()}
    for c in all_chains:
        y = c["y"]
        for g, idx in ((c.get("start"), 0), (c.get("end"), len(y) - 1)):
            if g is None or g not in node_h:
                continue
            delta = node_h[g] - y[idx]
            for j in range(min(8, len(y))):
                k = idx + j if idx == 0 else idx - j
                w = 1.0 - j / 8.0
                y[k] += delta * w * w * (3 - 2 * w)
    net.smooth_profiles(all_chains, node_h)
    welded = 0
    for _ in range(3):     # meeting points of 3+ pieces settle over a few passes
        welded += net.weld_ends(all_chains, [clusters[g] for g in clusters if g in node_h])
    print(f"  welded {welded} road joins outside junctions")
    junction_shapes, junc_json = [], []
    for g, centre in clusters.items():
        if g not in node_h:
            continue
        poly = net.junction_polygon(g, np.asarray(centre), all_chains, radius[g])
        junction_shapes.append((poly, node_h[g]))
        junc_json.append({"x": round(float(centre[0] - S / 2), 2), "z": round(float(centre[1] - S / 2), 2),
                          "y": round(node_h[g], 2), "r": round(radius[g], 2),
                          "poly": [round(float(v), 2) for p in poly for v in (p[0] - S / 2, p[1] - S / 2)]})
    print(f"  {len(all_chains)} chains, {len(junc_json)} junctions, {stats}")

    h, road_d = net.apply_corridors(h, all_chains, wet, SPACING, N, junction_shapes)

    # check: the ground must never poke through a road (centre and both edges)
    bad, total = 0, 0
    for c in all_chains:
        p, y = c["pts"], c["y"]
        span = np.zeros(len(p), bool)
        for a, b in c["bridges"]:
            span[a:b + 1] = True
        t = np.gradient(p, axis=0)
        t /= np.hypot(t[:, 0], t[:, 1])[:, None] + 1e-9
        side = np.stack([-t[:, 1], t[:, 0]], axis=1) * c["width"] * 0.5
        for q in (p, p + side * 0.95, p - side * 0.95):
            g = net.sample(h, q[:, 0], q[:, 1], SPACING)
            over = (g > y + 0.02) & ~span
            bad += int(over.sum())
            total += int((~span).sum())
    print(f"  ground above road surface: {bad} of {total} samples")

    print("buildings...")
    ind_img = Image.new("L", (S, S), 0)
    di_ = ImageDraw.Draw(ind_img)
    for outer, inner in areas["industrial"]:
        for r_ in outer:
            di_.polygon(r_, fill=1)
    industrial = np.array(ind_img) > 0
    sidx_ = np.clip((np.arange(S) / SPACING).astype(int), 0, N - 1)
    road_d_s = road_d[np.ix_(sidx_, sidx_)]
    hx, hy = lonlat_to_px(12.902, 46.111)
    buildings = ed.apply_buildings(bld.place(lc, industrial, road_d_s, wet_s, (hx, hy), 150.0, rng, S), edits)
    near_bld = bld.footprint_mask(buildings, S, margin=7.0)
    # town ground with nothing on it becomes gardens and grass, not bare paving
    lc = np.where((lc == 8) & ~near_bld & (road_d_s > 6.0), 0, lc).astype(np.uint8)
    roofs = bld.footprint_mask(buildings, S)
    print(f"  {len(buildings)} buildings ({sum(b['k'] == 1 for b in buildings)} sheds)")

    print("farmland: parcels, fossi, crops...")
    sep_img = Image.fromarray(wet_s.astype(np.uint8), "L")
    sd_ = ImageDraw.Draw(sep_img)
    for c in all_chains:
        if len(c["pts"]) >= 2:
            sd_.line([tuple(p) for p in c["pts"]], fill=1, width=int(round(c["width"])) + 4, joint="curve")
    separators = ndimage.binary_dilation(np.array(sep_img) > 0, iterations=1)
    ids, crop, pu, pv, ptheta, pblocks, strip_key = farm.make_cadastre(lc, separators, rng)
    crop = ed.apply_crops(crop, ids, edits, S)
    lc = np.where(crop == 6, 7, lc).astype(np.uint8)            # poplar plantations
    sidx = np.clip((np.arange(S) / SPACING).astype(int), 0, N - 1)
    road_clear = road_d[np.ix_(sidx, sidx)] < 3.0
    ditch_s = farm.fossi(ids, strip_key, lc, all_chains, road_clear, rng, S)
    h, level_ext, ditch_g = farm.carve_fossi(h, level_ext, ditch_s, SPACING, N, rng=rng, road_d=road_d)
    # no crops within 20 m of a house, and no parcels under 50 m²
    pid, counts = np.unique(ids[ids > 0], return_counts=True)
    small = np.isin(ids, pid[counts < 50])
    near_house = bld.footprint_mask(buildings, S, margin=20.0)
    no_crop = (small | near_house) & np.isin(crop, (1, 2, 3, 4))
    crop = np.where(no_crop, 5, crop).astype(np.uint8)
    print(f"  crops removed near houses / tiny parcels: {int(no_crop.sum())} m²")
    canopy = farm.crop_grid(ids, crop, ptheta, pblocks, ditch_s | separators, SPACING, N)
    print(f"  parcels {len(np.unique(ids)) - 1}, ditch px {int(ditch_s.sum())}, canopy cells {int((canopy[..., 0] > 0).sum())}")

    # check: no water surface (river, ditch) above any road, outside deliberate fords
    flooded, total = 0, 0
    for c in all_chains:
        p, y = c["pts"], c["y"]
        ok = np.zeros(len(p), bool)
        for a_, b_ in c["fords"] + c["bridges"]:
            ok[max(0, a_ - 14):b_ + 15] = True
        t_ = np.gradient(p, axis=0)
        t_ /= np.hypot(t_[:, 0], t_[:, 1])[:, None] + 1e-9
        side = np.stack([-t_[:, 1], t_[:, 0]], axis=1) * c["width"] * 0.5
        for q in (p, p + side, p - side):
            lv = net.sample(level_ext, q[:, 0], q[:, 1], SPACING, order=0)
            bad = (lv > -999) & (lv > y - 0.02) & ~ok
            flooded += int(bad.sum())
            total += int((~ok).sum())
    print(f"  water above road surface: {flooded} of {total} samples")

    print("surfaces, colour, trees...")
    surf, col, depth = finish_maps(lc, h, level_ext, all_chains, (ids, crop, pu, ditch_s), rng)
    # roofs on the map texture (terra-cotta for houses, grey for sheds)
    col = col.copy()
    shed_m = bld.footprint_mask([b for b in buildings if b["k"] == 1], S)
    col[roofs & ~shed_m] = (150, 82, 62)
    col[shed_m] = (128, 130, 132)
    towns = load_places(args)
    pumps = petrol_spots(all_chains, towns)
    for q in pumps:
        buildings = [b for b in buildings if math.hypot(b["x"] - q[0], b["z"] - q[1]) > 16.0]
    print(f"  {len(pumps)} petrol stations in other towns")
    json.dump(buildings, open(os.path.join(args.out, "buildings.json"), "w"), separators=(",", ":"))
    trees = place_trees(surf, h_real, road_d, rng, farm.poplar_lattice(ids, crop, pu, pv), crop, ditch_s | bld.footprint_mask(buildings, S, margin=3.0))
    trees = ed.apply_trees(trees, edits)
    pois = find_pois(surf, h, quarries, road_d)
    for key, p_ in pois.items():
        if key.startswith("monolith") and len(trees):
            trees = trees[np.hypot(trees[:, 0] - p_["x"], trees[:, 1] - p_["z"]) > 16.0]
    for q in pumps:
        if len(trees):
            trees = trees[np.hypot(trees[:, 0] - q[0], trees[:, 1] - q[1]) > 13.0]
    # where each town / village sign stands: on the main road ~45 m from the centre,
    # beside the carriageway, facing the traffic heading in
    road_pts = [(c["pts"], c["width"]) for c in all_chains if c["kind"] != "track" and len(c["pts"]) > 6]
    if road_pts:
        P = np.concatenate([p_ for p_, _ in road_pts])
        T = np.concatenate([np.gradient(p_, axis=0) for p_, _ in road_pts])
        W = np.concatenate([np.full(len(p_), w_) for p_, w_ in road_pts])
        for t in towns:
            if t["k"] == "hamlet":
                continue
            c = np.array([t["x"] + S / 2, t["z"] + S / 2])
            d = np.hypot(*(P - c).T)
            score = np.where(d < 120.0, np.abs(d - 45.0), np.inf)
            i = int(np.argmin(score))
            if not np.isfinite(score[i]):
                continue
            tang = T[i] / (np.hypot(*T[i]) + 1e-9)
            to_c = (c - P[i]) / (d[i] + 1e-9)
            facing = -tang if tang @ to_c > 0 else tang
            side = np.array([-tang[1], tang[0]])
            at = P[i] + side * (W[i] * 0.5 + 2.0)
            t["sign"] = [round(float(at[0] - S / 2), 1), round(float(at[1] - S / 2), 1), round(float(facing[0]), 3), round(float(facing[1]), 3)]
    dir_signs = direction_signs(all_chains, clusters, node_h, towns)
    print(f"  {len(dir_signs)} direction signs at junctions")
    pois = ed.apply_pois(pois, edits, lambda x, z: float(h[int(np.clip((z + GAME_SIZE / 2) / SPACING, 0, N - 1)), int(np.clip((x + GAME_SIZE / 2) / SPACING, 0, N - 1))]))

    h.astype(np.float32).tofile(os.path.join(args.out, "height.bin"))
    level_ext.astype(np.float32).tofile(os.path.join(args.out, "water.bin"))
    surf.astype(np.uint8).tofile(os.path.join(args.out, "surface.bin"))
    Image.fromarray(col, "RGB").save(os.path.join(args.out, "color.png"), optimize=True)
    Image.fromarray(make_detail(rng), "L").convert("RGB").save(os.path.join(args.out, "detail.png"), optimize=True)
    trees.tofile(os.path.join(args.out, "trees.bin"))
    canopy.astype(np.uint8).tofile(os.path.join(args.out, "crop_grid.bin"))
    if os.path.exists(os.path.join(args.out, "crops.bin")):
        os.remove(os.path.join(args.out, "crops.bin"))
    road_json = []
    for c in all_chains:
        flat = []
        for (x, z), y in zip(c["pts"], c["y"]):
            flat += [round(float(x - S / 2), 2), round(float(y), 2), round(float(z - S / 2), 2)]
        road_json.append({"k": c["kind"], "w": c["width"], "p": flat, "br": c["bridges"], "fd": c["fords"]})
    json.dump(road_json, open(os.path.join(args.out, "roads.json"), "w"), separators=(",", ":"))
    json.dump(junc_json, open(os.path.join(args.out, "junctions.json"), "w"), separators=(",", ":"))
    counts = {SURFACES[k][0]: int((surf == k).sum()) for k in SURFACES}
    meta = {
        "game_size": GAME_SIZE, "grid": N, "spacing": SPACING, "surface_size": S,
        "vscale": VSCALE, "hscale": 10,
        "bbox": {"lat_n": LAT_N, "lat_s": LAT_S, "lon_w": LON_W, "lon_e": LON_E},
        "centre": [CENTRE_LAT, CENTRE_LON], "m_per_deg": [M_PER_DEG_LON, M_PER_DEG_LAT],
        "height_range": [float(h.min()), float(h.max())],
        "surfaces": {str(k): v[0] for k, v in SURFACES.items()},
        "surface_pixels": counts, "trees": int(len(trees)), "roads": len(road_json),
        "junctions": len(junc_json), "bridges": stats["bridges"], "fords": stats["fords"],
        "pois": pois,
        "caches": edits["caches"],
        "towns": towns,
        "comuni": load_comuni(args),
        "direction_signs": dir_signs,
        "edits_applied": {k: len(edits[k]) for k in ed.SECTIONS},
        "attribution": "Map data © OpenStreetMap contributors (ODbL). Elevation: Copernicus DEM GLO-30 © DLR e.V. 2010-2014 and © Airbus Defence and Space GmbH 2014-2018, provided under COPERNICUS by the European Union and ESA.",
    }
    json.dump(meta, open(os.path.join(args.out, "meta.json"), "w"), indent=2)
    print(json.dumps({k: meta[k] for k in ("height_range", "trees", "roads", "junctions", "bridges", "fords")}))

    if args.preview:
        shade = ndimage.sobel(h, 1) * 0.6 - ndimage.sobel(h, 0) * 0.6
        idx = np.clip((np.arange(S) / SPACING).astype(int), 0, N - 1)
        pv = np.clip(col.astype(np.float32) + shade[np.ix_(idx, idx)][..., None] * 6, 0, 255).astype(np.uint8)
        pv[depth > 0.03] = (pv[depth > 0.03] * 0.4 + np.array([40, 90, 160]) * 0.6).astype(np.uint8)
        img = Image.fromarray(pv, "RGB")
        d = ImageDraw.Draw(img)
        for c in all_chains:
            pts = [tuple(p) for p in c["pts"]]
            d.line(pts, fill=(230, 230, 230) if c["kind"] != "track" else (200, 180, 120), width=3)
            for a, b in c["bridges"]:
                d.line(pts[a:b + 1], fill=(255, 40, 40), width=7)
            for a, b in c["fords"]:
                d.line(pts[a:b + 1], fill=(40, 200, 255), width=7)
        for j in junc_json:
            pl = [(j["poly"][i] + S / 2, j["poly"][i + 1] + S / 2) for i in range(0, len(j["poly"]), 2)]
            d.polygon(pl, outline=(255, 220, 0))
        for name, p in pois.items():
            x, y = p["x"] + S / 2, p["z"] + S / 2
            d.ellipse([x - 14, y - 14, x + 14, y + 14], outline=(255, 0, 255), width=4)
        img.save(args.preview)


if __name__ == "__main__":
    main()

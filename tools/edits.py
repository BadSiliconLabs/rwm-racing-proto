"""Hand edits on top of the real-data bake (written by the map editor,
editor/map_editor.tscn, into data/edits/edits.json).

All coordinates are game metres (x east, z south, origin at the map centre),
so edits survive a rebake and a change of map size (the centre stays put).
Each section is applied at the stage of the bake where it belongs, so the
rest of the pipeline (road profiles, corridors, crops, colours) follows it:

  terrain        brushes on the height grid, after the base terrain
                 {"op": raise|lower|flatten|smooth, "x", "z", "r", "s", "h"?}
  surface        land cover paint {"x", "z", "r", "c"}: c = 0 meadow, 2 gravel,
                 3 magredi, 4 field, 7 woods, 8 town
  water          {"x", "z", "r", "on": true|false}: add a pond / dry it out
  roads_add      {"kind": primary|secondary|tertiary|track, "w"?, "pts": [[x, z], ...]}
  roads_remove   {"x", "z", "r"}: drop real roads/tracks passing within r
  buildings_add  {"x", "z", "w", "d", "h", "yaw", "k": 0 house | 1 shed, "c"?}
  buildings_remove {"x", "z", "r"}
  crops          {"x", "z", "r", "t"}: t = 0 none, 1 maize, 2 wheat, 3 soy, 4 bare, 5 meadow, 6 poplars
  trees_add      {"x", "z", "kind": 0 poplar | 1 broadleaf | 2 shrub, "s"?}
  trees_remove   {"x", "z", "r"}
  pois           {"hamlet": {"x", "z"}, "monolith": {...}, "floating_rock": {...}}
  caches         {"snorkel": {"x", "z"}, ...}: where a part lies (overrides the automatic spot)
"""
import json, math, os
import numpy as np
from scipy import ndimage

SECTIONS = ("terrain", "surface", "water", "roads_add", "roads_remove", "buildings_add",
            "buildings_remove", "crops", "trees_add", "trees_remove")
ROAD_WIDTH = {"motorway": 13.0, "trunk": 10.5, "primary": 8.5, "secondary": 6.0, "tertiary": 5.0, "track": 3.0}


def load(path, centre=None, m_per_deg=None):
    """Read the edits. If they were made on a map with another centre, every
    coordinate is shifted so they stay on the same real place."""
    e = {k: [] for k in SECTIONS}
    e["pois"], e["caches"] = {}, {}
    if path and os.path.exists(path):
        d = json.load(open(path))
        if centre and m_per_deg and "centre" in d and list(d["centre"]) != list(centre):
            dx = (d["centre"][1] - centre[1]) * m_per_deg[0]
            dz = (centre[0] - d["centre"][0]) * m_per_deg[1]
            d = shift(d, dx, dz)
            print(f"  edits shifted by ({dx:.0f}, {dz:.0f}) m for the new map centre")
        for k in SECTIONS:
            e[k] = list(d.get(k, []))
        e["pois"] = dict(d.get("pois", {}))
        e["caches"] = dict(d.get("caches", {}))
    return e


def shift(d, dx, dz):
    """Move every x/z (and road points) in an edits dict by (dx, dz)."""
    out = dict(d)
    for k in SECTIONS:
        items = []
        for b in d.get(k, []):
            b = dict(b)
            if "x" in b:
                b["x"], b["z"] = b["x"] + dx, b["z"] + dz
            if "pts" in b:
                b["pts"] = [[p[0] + dx, p[1] + dz] for p in b["pts"]]
            items.append(b)
        out[k] = items
    for k in ("pois", "caches"):
        out[k] = {n: {"x": v["x"] + dx, "z": v["z"] + dz} for n, v in d.get(k, {}).items()}
    return out


def count(e):
    return sum(len(e[k]) for k in SECTIONS) + len(e["pois"]) + len(e["caches"])


def _disk(shape, cx, cy, r, cell=1.0):
    """Index window and weights (smooth falloff) for a circle in raster cells."""
    rc = r / cell
    x0, x1 = max(0, int(cx - rc - 1)), min(shape[1], int(cx + rc + 2))
    y0, y1 = max(0, int(cy - rc - 1)), min(shape[0], int(cy + rc + 2))
    if x0 >= x1 or y0 >= y1:
        return None
    yy, xx = np.mgrid[y0:y1, x0:x1]
    d = np.hypot(xx - cx, yy - cy) / max(rc, 1e-6)
    w = np.clip(1.0 - d, 0.0, 1.0)
    w = w * w * (3 - 2 * w)
    return (slice(y0, y1), slice(x0, x1)), w, d <= 1.0


def apply_terrain(h, e, S, spacing):
    for b in e["terrain"]:
        cx, cy = (b["x"] + S / 2) / spacing, (b["z"] + S / 2) / spacing
        win = _disk(h.shape, cx, cy, float(b["r"]), spacing)
        if win is None:
            continue
        sl, w, _ = win
        s = float(b.get("s", 1.0))
        op = b.get("op", "raise")
        if op == "raise":
            h[sl] += w * s
        elif op == "lower":
            h[sl] -= w * s
        elif op == "flatten":
            target = float(b["h"]) if "h" in b else float(np.average(h[sl], weights=w + 1e-6))
            h[sl] += (target - h[sl]) * np.clip(w * s, 0, 1)
        elif op == "smooth":
            blur = ndimage.gaussian_filter(h[sl], 2.0)
            h[sl] += (blur - h[sl]) * np.clip(w * s, 0, 1)
    return h


def apply_surface(lc, e, S):
    for b in e["surface"]:
        win = _disk(lc.shape, b["x"] + S / 2, b["z"] + S / 2, float(b["r"]))
        if win is None:
            continue
        sl, _, inside = win
        lc[sl] = np.where(inside, int(b["c"]), lc[sl])
    return lc


def apply_water(wet_s, e, S):
    for b in e["water"]:
        win = _disk(wet_s.shape, b["x"] + S / 2, b["z"] + S / 2, float(b["r"]))
        if win is None:
            continue
        sl, _, inside = win
        wet_s[sl] = np.where(inside, bool(b.get("on", True)), wet_s[sl])
    return wet_s


def _near(coords, x, y, r):
    a = np.asarray(coords, np.float32)
    if len(a) == 0:
        return False
    if len(a) == 1:
        return math.hypot(a[0][0] - x, a[0][1] - y) <= r
    p, q = a[:-1], a[1:]
    d = q - p
    t = np.clip(((x - p[:, 0]) * d[:, 0] + (y - p[:, 1]) * d[:, 1]) / ((d ** 2).sum(1) + 1e-9), 0, 1)
    c = p + d * t[:, None]
    return bool((np.hypot(c[:, 0] - x, c[:, 1] - y) <= r).any())


def apply_roads(roads, tracks, e, S):
    """roads: [(coords_px, kind, width)], tracks: [coords_px]."""
    for b in e["roads_remove"]:
        x, y, r = b["x"] + S / 2, b["z"] + S / 2, float(b["r"])
        roads = [w for w in roads if not _near(w[0], x, y, r)]
        tracks = [w for w in tracks if not _near(w, x, y, r)]
    for b in e["roads_add"]:
        pts = [(p[0] + S / 2, p[1] + S / 2) for p in b["pts"]]
        if len(pts) < 2:
            continue
        kind = b.get("kind", "secondary")
        if kind == "track":
            tracks.append(pts)
        else:
            roads.append((pts, kind, float(b.get("w", ROAD_WIDTH.get(kind, 7.0)))))
    return roads, tracks


def apply_buildings(buildings, e):
    for b in e["buildings_remove"]:
        buildings = [q for q in buildings if math.hypot(q["x"] - b["x"], q["z"] - b["z"]) > b["r"]]
    for b in e["buildings_add"]:
        buildings.append({"x": float(b["x"]), "z": float(b["z"]), "w": float(b.get("w", 8.0)), "d": float(b.get("d", 9.0)),
                          "h": float(b.get("h", 6.5)), "yaw": float(b.get("yaw", 0.0)), "k": int(b.get("k", 0)), "c": int(b.get("c", 0))})
    return buildings


def apply_crops(crop, ids, e, S):
    for b in e["crops"]:
        win = _disk(crop.shape, b["x"] + S / 2, b["z"] + S / 2, float(b["r"]))
        if win is None:
            continue
        sl, _, inside = win
        crop[sl] = np.where(inside & (ids[sl] > 0), int(b["t"]), crop[sl])
    return crop


def apply_trees(trees, e):
    t = trees
    for b in e["trees_remove"]:
        if len(t):
            t = t[np.hypot(t[:, 0] - b["x"], t[:, 1] - b["z"]) > b["r"]]
    add = [(b["x"], b["z"], int(b.get("kind", 1)), float(b.get("s", 1.0))) for b in e["trees_add"]]
    if add:
        t = np.concatenate([t.reshape(-1, 4), np.array(add, np.float32)], axis=0)
    return t.astype(np.float32)


def apply_pois(pois, e, height_at):
    for name, p in e["pois"].items():
        q = dict(pois.get(name, {}))
        q["x"], q["z"] = float(p["x"]), float(p["z"])
        q["y"] = height_at(q["x"], q["z"])
        pois[name] = q
    return pois

"""Road and river network for the slice bake.

Everything here works in surface pixels (1 px = 1 game metre, origin top-left)
for geometry and on the 2 m height grid for terrain. The flow is:

  rivers:  wet mask -> downhill-only water level -> cut beds and banks (never raise)
  roads :  OSM ways -> merged graph chains + junctions -> pushed out of riverbeds
           -> crossings classified as ford or bridge -> height profiles
           -> terrain corridors (flat cross-section, graded shoulders)
"""
import heapq
import math
import numpy as np
from scipy import ndimage

BIG = np.float32(1e9)


# =============================================================================
# small helpers
# =============================================================================
def norm_smooth(v, mask, sigma):
    """Gaussian smoothing that only averages values inside `mask`."""
    num = ndimage.gaussian_filter(np.where(mask, v, 0.0), sigma)
    den = ndimage.gaussian_filter(mask.astype(np.float32), sigma)
    return np.where(den > 1e-4, num / np.maximum(den, 1e-4), v)


def sample(grid, x_px, y_px, spacing, order=1):
    """Bilinear sample of a height-grid array at surface-pixel coordinates."""
    return ndimage.map_coordinates(grid, [np.asarray(y_px) / spacing, np.asarray(x_px) / spacing], order=order, mode="nearest")


def resample(pts, step):
    """Polyline (n,2) -> evenly spaced points every `step` metres (keeps both ends)."""
    pts = np.asarray(pts, dtype=np.float64)
    seg = np.hypot(*np.diff(pts, axis=0).T)
    total = seg.sum()
    if total < 1e-6:
        return pts[:1]
    cum = np.concatenate([[0.0], np.cumsum(seg)])
    n = max(2, int(math.ceil(total / step)) + 1)
    s = np.linspace(0.0, total, n)
    return np.stack([np.interp(s, cum, pts[:, 0]), np.interp(s, cum, pts[:, 1])], axis=1)


def smooth_line(pts, sigma, keep_ends=True):
    if len(pts) < 3 or sigma <= 0:
        return pts
    out = np.stack([ndimage.gaussian_filter1d(pts[:, 0], sigma, mode="nearest"),
                    ndimage.gaussian_filter1d(pts[:, 1], sigma, mode="nearest")], axis=1)
    if keep_ends:
        # fade the smoothing in from fixed end points (junctions stay put)
        n = len(pts)
        ramp = np.clip(np.minimum(np.arange(n), np.arange(n)[::-1]) / max(1.0, sigma * 2.0), 0, 1)[:, None]
        out = pts * (1 - ramp) + out * ramp
    return out


def runs(mask):
    """Contiguous True runs in a 1-D bool array -> list of (start, end_inclusive)."""
    out = []
    i, n = 0, len(mask)
    while i < n:
        if mask[i]:
            j = i
            while j + 1 < n and mask[j + 1]:
                j += 1
            out.append((i, j))
            i = j + 1
        else:
            i += 1
    return out


# =============================================================================
# rivers
# =============================================================================
def priority_flood(hs, wet, n):
    """Water level that never rises toward an outlet (map border or lowest point
    of each water body). Classic priority-flood over the wet cells."""
    lab, count = ndimage.label(wet, structure=np.ones((3, 3)))
    level = np.full(hs.shape, -1000.0, np.float32)
    seen = np.zeros(hs.shape, bool)
    border = np.zeros_like(wet)
    border[0, :] = border[-1, :] = border[:, 0] = border[:, -1] = True
    seeds = [tuple(x) for x in np.argwhere(wet & border)]
    if count:
        seeds += [tuple(int(v) for v in m) for m in ndimage.minimum_position(np.where(wet, hs, BIG), lab, range(1, count + 1))]
    heap = []
    for r, c in seeds:
        if not seen[r, c]:
            seen[r, c] = True
            level[r, c] = hs[r, c]
            heap.append((float(hs[r, c]), r, c))
    heapq.heapify(heap)
    while heap:
        l, r, c = heapq.heappop(heap)
        for dr in (-1, 0, 1):
            for dc in (-1, 0, 1):
                rr, cc = r + dr, c + dc
                if 0 <= rr < n and 0 <= cc < n and wet[rr, cc] and not seen[rr, cc]:
                    seen[rr, cc] = True
                    nl = max(float(hs[rr, cc]), l)
                    level[rr, cc] = nl
                    heapq.heappush(heap, (nl, rr, cc))
    return level


def carve_rivers(h, wet, spacing, n):
    """Returns (h_carved, level_ext, dist_in).
    The water surface sits below the lowest nearby bank and only flows downhill.
    Terrain is only ever lowered: beds get deeper toward the middle and the banks
    are cut into gentle slopes, so water can never float above the land."""
    dry = ~wet
    # lowest dry ground within ~8 m of each wet cell
    bank_low = ndimage.minimum_filter(np.where(dry, h, BIG), size=9)
    low = ndimage.minimum_filter(np.where(wet, h, BIG), size=5)
    low = np.where(low >= BIG, h, low)
    hs = norm_smooth(low, wet, 3.0)
    hs = np.where(bank_low < BIG, np.minimum(hs, bank_low - 0.35), hs)
    level = priority_flood(hs, wet, n)
    # Hard rule: water never sits above its lowest nearby bank. The flood can
    # fill a dip behind a bump (e.g. a canal crossing a rise); clamping keeps the
    # surface in its trench instead of hanging in the air or spilling sideways.
    cap = np.where(bank_low < BIG, bank_low - 0.35, BIG)
    level = np.minimum(level, cap)
    level = np.minimum(norm_smooth(level, wet, 2.0), cap)

    dist_in = ndimage.distance_transform_edt(wet) * spacing
    depth = np.clip(0.3 + dist_in * 0.12, 0.3, 1.15)
    h = np.where(wet, np.minimum(h, level - depth), h)

    dist_out, (br, bc) = ndimage.distance_transform_edt(dry, return_indices=True)
    dist_out = dist_out * spacing
    near = level[br, bc]
    # cut gentle banks: a little above the water at the edge, steepening further out
    bank = near + 0.25 + dist_out * 0.16 + np.maximum(0.0, dist_out - 5.0) ** 2 * 0.06
    h = np.where(dry & (dist_out <= 14.0), np.minimum(h, bank), h)
    level_ext = np.where(wet, level, np.where(dist_out <= 6.0, near, -1000.0)).astype(np.float32)
    return h, level_ext, dist_in


# =============================================================================
# road graph
# =============================================================================
def _key(p):
    return (int(round(p[0] * 2)), int(round(p[1] * 2)))


def build_chains(ways):
    """ways: list of (pts_px, kind, width). Merges ways into continuous chains
    between junctions (nodes with degree != 2). Returns chains and junctions."""
    adj = {}
    pos = {}
    edge_info = {}
    for pts, kind, width in ways:
        keys = [_key(p) for p in pts]
        for p, k in zip(pts, keys):
            pos[k] = p
        for a, b in zip(keys[:-1], keys[1:]):
            if a == b:
                continue
            adj.setdefault(a, set()).add(b)
            adj.setdefault(b, set()).add(a)
            e = (min(a, b), max(a, b))
            if e not in edge_info or edge_info[e][1] < width:
                edge_info[e] = (kind, width)
    deg = {k: len(v) for k, v in adj.items()}
    used = set()
    chains = []

    def walk(start, nxt):
        path = [start, nxt]
        used.add((min(start, nxt), max(start, nxt)))
        prev, cur = start, nxt
        while deg.get(cur, 0) == 2:
            cand = [x for x in adj[cur] if x != prev]
            if not cand:
                break
            e = (min(cur, cand[0]), max(cur, cand[0]))
            if e in used:
                break
            used.add(e)
            path.append(cand[0])
            prev, cur = cur, cand[0]
        return path

    for k in adj:
        if deg[k] != 2:
            for nb in adj[k]:
                if (min(k, nb), max(k, nb)) not in used:
                    chains.append(walk(k, nb))
    for e in list(edge_info):
        if e not in used:          # loops without junctions
            chains.append(walk(e[0], e[1]))
    out = []
    for path in chains:
        kinds = [edge_info[(min(a, b), max(a, b))] for a, b in zip(path[:-1], path[1:])]
        width = max(w for _, w in kinds)
        kind = max(kinds, key=lambda kw: kw[1])[0]
        out.append({"keys": path, "pts": np.array([pos[k] for k in path], dtype=np.float64),
                    "kind": kind, "width": float(width)})
    junctions = {k: pos[k] for k, d in deg.items() if d >= 3}
    return out, junctions


# =============================================================================
# roads vs water
# =============================================================================
def signed_distance(obstacle, spacing):
    """Positive outside the obstacle, negative inside (metres), plus unit gradient."""
    sd = ndimage.distance_transform_edt(~obstacle) * spacing - ndimage.distance_transform_edt(obstacle) * spacing
    sd = ndimage.gaussian_filter(sd, 1.0)
    gy, gx = np.gradient(sd)
    norm = np.hypot(gx, gy) + 1e-6
    return sd, gx / norm, gy / norm


def resolve_conflicts(chain, sd, gx, gy, spacing, clearance, fixed_ends=True):
    """Push road points that run along a river (not across it) out of the
    riverbed. Returns crossing runs [(i0, i1)] on the final resampled polyline."""
    hw = chain["width"] * 0.5
    need = hw + clearance
    pts = resample(chain["pts"], 2.0)
    for _ in range(4):
        d = sample(sd, pts[:, 0], pts[:, 1], spacing)
        conflict = d < need
        moved = False
        for i0, i1 in runs(conflict):
            if _is_crossing(pts, d, gx, gy, spacing, i0, i1):
                continue
            idx = np.arange(i0, i1 + 1)
            if fixed_ends:
                idx = idx[(idx > 0) & (idx < len(pts) - 1)]
            if len(idx) == 0:
                continue
            ux = sample(gx, pts[idx, 0], pts[idx, 1], spacing)
            uy = sample(gy, pts[idx, 0], pts[idx, 1], spacing)
            push = (need - d[idx] + 0.5)
            pts[idx, 0] += ux * push
            pts[idx, 1] += uy * push
            moved = True
        if not moved:
            break
        pts = smooth_line(pts, 2.0, keep_ends=fixed_ends)
        pts = resample(pts, 2.0)
    d = sample(sd, pts[:, 0], pts[:, 1], spacing)
    crossings = [(i0, i1) for i0, i1 in runs(d < hw + 0.5) if _is_crossing(pts, d, gx, gy, spacing, i0, i1)]
    chain["pts"] = pts
    return crossings


def _is_crossing(pts, d, gx, gy, spacing, i0, i1):
    """A run is a crossing when the road enters from one bank and leaves from the
    other (the outward directions at entry and exit point opposite ways)."""
    n = len(pts)
    if i0 == 0 or i1 == n - 1:
        return False
    a, b = pts[i0 - 1], pts[i1 + 1]
    ga = np.array([sample(gx, [a[0]], [a[1]], spacing)[0], sample(gy, [a[0]], [a[1]], spacing)[0]])
    gb = np.array([sample(gx, [b[0]], [b[1]], spacing)[0], sample(gy, [b[0]], [b[1]], spacing)[0]])
    length = (i1 - i0 + 1) * 2.0
    return float(ga @ gb) < -0.2 and length < 600.0


# =============================================================================
# profiles
# =============================================================================
def road_profile(chain, crossings, terrain, level_ext, wet, shingle, spacing):
    """Height along the road: smoothed terrain, fords dipping just under the
    water, bridges spanning riverbeds with approach ramps. Sets chain['y'],
    chain['bridges'], chain['fords']."""
    pts = chain["pts"]
    xs, ys = pts[:, 0], pts[:, 1]
    prof = sample(ndimage.gaussian_filter(terrain, 2.0), xs, ys, spacing)
    prof = ndimage.gaussian_filter1d(prof, 4.0, mode="nearest")
    lvl = sample(level_ext, xs, ys, spacing, order=0)
    wet_p = sample(wet.astype(np.float32), xs, ys, spacing, order=0) > 0.5
    sh_p = sample(shingle.astype(np.float32), xs, ys, spacing, order=0) > 0.5
    bridges, fords = [], []
    n = len(pts)
    for i0, i1 in crossings:
        seg = slice(i0, i1 + 1)
        wet_len = wet_p[seg].sum() * 2.0
        bed_len = (wet_p[seg] | sh_p[seg]).sum() * 2.0
        lv = lvl[seg][lvl[seg] > -999]
        max_level = float(lv.max()) if len(lv) else float(prof[seg].max())
        min_level = float(lv.min()) if len(lv) else float(prof[seg].min())
        big = chain["kind"] != "track" and (wet_len > 10.0 or bed_len > 16.0)
        if big:
            a, b = max(0, i0 - 2), min(n - 1, i1 + 2)
            deck = max(max_level + 3.0, prof[a], prof[b])
            span = np.arange(a, b + 1)
            t = (span - a) / max(1, b - a)
            prof[span] = deck + np.sin(t * np.pi) * min(1.2, (b - a) * 2.0 * 0.008)
            # approach ramps (7 %) down to the original road
            for direction, start in ((-1, a), (1, b)):
                k = start + direction
                h_ramp = deck
                while 0 <= k < n:
                    h_ramp -= 2.0 * 0.07
                    if h_ramp <= prof[k]:
                        break
                    prof[k] = h_ramp
                    k += direction
            bridges.append([int(a), int(b)])
        else:
            # ford: the road dips just under the water surface across the stream
            target = min_level - 0.15
            core = np.arange(i0, i1 + 1)
            prof[core] = np.minimum(prof[core], target)
            for direction, start in ((-1, i0), (1, i1)):
                for j in range(1, 7):
                    k = start + direction * j
                    if 0 <= k < n:
                        w = j / 7.0
                        w = w * w * (3 - 2 * w)
                        prof[k] = min(prof[k], target * (1 - w) + prof[k] * w)
            fords.append([int(i0), int(i1)])
    # outside crossings a road never sits below nearby water (it would flood itself)
    crossing = np.zeros(n, bool)
    for a, b in bridges + fords:
        crossing[max(0, a - 7):min(n, b + 8)] = True
    near_water = (lvl > -999) & ~crossing
    prof = np.where(near_water, np.maximum(prof, lvl + 0.3), prof)
    chain["y"] = prof
    chain["bridges"] = bridges
    chain["fords"] = fords


def reconcile_junctions(chains, junctions):
    """All roads meeting at a junction share its height; ends blend over ~16 m."""
    heights = {}
    for c in chains:
        for end, idx in ((c["keys"][0], 0), (c["keys"][-1], -1)):
            if end in junctions:
                heights.setdefault(end, []).append(c["y"][idx])
    node_h = {k: float(np.mean(v)) for k, v in heights.items()}
    for c in chains:
        y = c["y"]
        n = len(y)
        for end, idx in ((c["keys"][0], 0), (c["keys"][-1], n - 1)):
            if end not in node_h:
                continue
            delta = node_h[end] - y[idx]
            for j in range(min(8, n)):
                k = idx + j if idx == 0 else idx - j
                w = 1.0 - j / 8.0
                y[k] += delta * w * w * (3 - 2 * w)
    return node_h


# =============================================================================
# terrain corridors
# =============================================================================
def apply_corridors(h, chains, wet, spacing, n):
    """Flat cross-section under each road with graded shoulders. Bridge spans
    leave the ground alone; outside crossings, river cells are protected."""
    cl_h = np.full(h.shape, np.nan, np.float32)
    cl_w = np.zeros(h.shape, np.float32)
    cl_flag = np.zeros(h.shape, np.uint8)     # 0 normal, 1 crossing (ford), 2 bridge span
    for c in chains:
        pts, y = c["pts"], c["y"]
        flag = np.zeros(len(pts), np.uint8)
        for a, b in c["fords"]:
            flag[a:b + 1] = 1
        for a, b in c["bridges"]:
            flag[a:b + 1] = 2
        # dense centre line (every ~1 m) so the raster has no gaps
        dense = resample(pts, 1.0)
        s_src = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(pts, axis=0).T))])
        s_dst = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(dense, axis=0).T))])
        yd = np.interp(s_dst, s_src, y)
        fd = flag[np.clip(np.searchsorted(s_src, s_dst), 0, len(flag) - 1)]
        ri = np.clip(np.round(dense[:, 1] / spacing).astype(int), 0, n - 1)
        ci = np.clip(np.round(dense[:, 0] / spacing).astype(int), 0, n - 1)
        upd = cl_w[ri, ci] <= c["width"]
        cl_h[ri[upd], ci[upd]] = yd[upd]
        cl_w[ri[upd], ci[upd]] = c["width"]
        cl_flag[ri[upd], ci[upd]] = fd[upd]
    mask = ~np.isnan(cl_h)
    d, (ir, ic) = ndimage.distance_transform_edt(~mask, return_indices=True)
    d = d * spacing
    rh, rw, rf = cl_h[ir, ic], cl_w[ir, ic], cl_flag[ir, ic]
    half = rw * 0.5 + 1.0
    shoulder = np.where(rw >= 5.0, 8.0, 4.0)
    t = np.clip(1.0 - (d - half) / shoulder, 0.0, 1.0)
    wgt = np.where(d <= half, 1.0, t * t * (3.0 - 2.0 * t))
    wgt = np.where(rf == 2, 0.0, wgt)                      # bridges: ground untouched
    wgt = np.where(wet & (rf == 0), 0.0, wgt)              # don't fill rivers beside roads
    out = h * (1.0 - wgt) + (rh - 0.03) * wgt
    return out, d, rw, rf

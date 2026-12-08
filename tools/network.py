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
    lo = np.full(n, -np.inf)          # hard limits kept through the final smoothing
    hi = np.full(n, np.inf)
    for i0, i1 in crossings:
        seg = slice(i0, i1 + 1)
        wet_len = wet_p[seg].sum() * 2.0
        bed_len = (wet_p[seg] | sh_p[seg]).sum() * 2.0
        lv = lvl[seg][lvl[seg] > -999]
        max_level = float(lv.max()) if len(lv) else float(prof[seg].max())
        min_level = float(lv.min()) if len(lv) else float(prof[seg].min())
        big = chain["kind"] != "track" and (wet_len > 10.0 or bed_len > 16.0)
        along = chain["kind"] != "track" and (i1 - i0) * 2.0 > 60.0 and wet_len > 0.7 * (i1 - i0) * 2.0
        if along:
            # a road running beside a canal or stream is not crossing it: it
            # just stays above the water (see near_water below)
            continue
        if not big and chain["kind"] in ("motorway", "trunk", "primary", "secondary"):
            # main roads go over small streams on culverts, level, never through them
            continue
        if big:
            a, b = max(0, i0 - 2), min(n - 1, i1 + 2)
            deck = max(max_level + 3.0, prof[a], prof[b])
            span = np.arange(a, b + 1)
            t = (span - a) / max(1, b - a)
            prof[span] = deck + np.sin(t * np.pi) * min(1.2, (b - a) * 2.0 * 0.008)
            lo[span] = max_level + 2.6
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
            hi[core] = min_level - 0.08
            for direction, start in ((-1, i0), (1, i1)):
                for j in range(1, 13):
                    k = start + direction * j
                    if 0 <= k < n:
                        w = j / 13.0
                        w = w * w * (3 - 2 * w)
                        prof[k] = min(prof[k], target * (1 - w) + prof[k] * w)
            fords.append([int(i0), int(i1)])
    # outside crossings a road never sits below nearby water (it would flood itself)
    crossing = np.zeros(n, bool)
    for a, b in bridges + fords:
        crossing[max(0, a - 16):min(n, b + 17)] = True
    near_water = (lvl > -999) & ~crossing
    prof = np.where(near_water, np.maximum(prof, lvl + 0.3), prof)
    lo = np.where(near_water, np.maximum(lo, lvl + 0.25), lo)
    chain["y"] = prof
    chain["lo"] = lo
    chain["hi"] = hi
    chain["bridges"] = bridges
    chain["fords"] = fords


def _soft_limits(y, lo, hi):
    """Push the profile above `lo` / below `hi` with smooth bumps instead of a
    hard clamp (a clamp turns a limit that switches on into a step)."""
    if lo is not None:
        d = np.where(np.isfinite(lo), np.maximum(lo - y, 0.0), 0.0)
        if d.any():
            bump = ndimage.gaussian_filter1d(ndimage.maximum_filter1d(d, 11), 3.0, mode="nearest")
            y = y + np.maximum(bump, d)
    if hi is not None:
        e = np.where(np.isfinite(hi), np.maximum(y - hi, 0.0), 0.0)
        if e.any():
            dip = ndimage.gaussian_filter1d(ndimage.maximum_filter1d(e, 11), 3.0, mode="nearest")
            y = y - np.maximum(dip, e)
    return y


def limit_grade(y, ds, max_grade=0.13, iterations=600, fixed=()):
    """Real roads don't climb walls: relax neighbouring samples until no step
    is steeper than `max_grade` (the terrain gets cut / filled to match)."""
    y = y.copy()
    lim = max_grade * np.maximum(ds, 0.5)
    for _ in range(iterations):
        dy = np.diff(y)
        over = np.abs(dy) - lim
        if over.max() <= 1e-3:
            break
        corr = np.where(over > 0, np.sign(dy) * over * 0.5, 0.0)
        y[:-1] += corr
        y[1:] -= corr
        for idx, hv in fixed:
            y[idx] = hv
    return y


def smooth_profiles(chains, node_h, passes=10, sigma=2.5):
    """Final pass: remove kinks from every road's height profile (they read as
    jolts in the car), keep grades drivable, and respect bridge decks above
    water, fords under it, roads above nearby rivers, and junction heights."""
    for c in chains:
        y = np.asarray(c["y"], dtype=np.float64)
        lo, hi = c.get("lo"), c.get("hi")
        if len(y) < 5:
            continue
        pts = c["pts"]
        ds = np.hypot(*np.diff(pts, axis=0).T)
        ends = []
        for g, idx in ((c.get("start"), 0), (c.get("end"), len(y) - 1)):
            if g is not None and g in node_h:
                ends.append((idx, node_h[g]))
        for _ in range(passes):
            y = ndimage.gaussian_filter1d(y, sigma, mode="nearest")
            y = _soft_limits(y, lo, hi)
            for idx, hv in ends:
                delta = hv - y[idx]
                for j in range(min(9, len(y))):
                    k = idx + j if idx == 0 else idx - j
                    w = 1.0 - j / 9.0
                    y[k] += delta * w * w * (3 - 2 * w)
        # grades: bridge decks stay put, everything else is relaxed to <= 13 %
        fixed = list(ends)
        for a, b in c.get("bridges", []):
            fixed += [(k, y[k]) for k in range(a, min(b + 1, len(y)))]
        y = limit_grade(y, ds, fixed=fixed)
        c["y"] = y


def weld_ends(chains, junction_centres, radius=4.0, keep_clear=3.0):
    """Road pieces that simply continue into each other (not at a junction)
    must meet at the same height: average and blend each end over ~16 m."""
    ends = []
    for ci, c in enumerate(chains):
        if len(c["y"]) < 2:
            continue
        for idx in (0, len(c["y"]) - 1):
            p = c["pts"][idx]
            if any(math.hypot(p[0] - j[0], p[1] - j[1]) < keep_clear for j in junction_centres):
                continue
            ends.append((ci, idx, p))
    used = set()
    welded = 0
    for a in range(len(ends)):
        if a in used:
            continue
        group = [a]
        for b in range(a + 1, len(ends)):
            if b in used:
                continue
            pa, pb = ends[a][2], ends[b][2]
            if math.hypot(pa[0] - pb[0], pa[1] - pb[1]) < radius:
                group.append(b)
        if len(group) < 2:
            continue
        used.update(group)
        target = float(np.mean([chains[ends[g][0]]["y"][ends[g][1]] for g in group]))
        for g in group:
            ci, idx, _ = ends[g]
            y = chains[ci]["y"]
            delta = target - y[idx]
            n = len(y)
            for j in range(min(9, n)):
                k = idx + j if idx == 0 else idx - j
                w = 1.0 - j / 9.0
                y[k] += delta * w * w * (3 - 2 * w)
        welded += 1
    return welded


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
# simplification at map scale
# =============================================================================
def chain_length(c):
    return float(np.hypot(*np.diff(c["pts"], axis=0).T).sum()) if len(c["pts"]) > 1 else 0.0


def cluster_junctions(chains, junctions, radius=10.0):
    """Merge junction nodes closer than `radius` (roundabouts, staggered
    crossroads and link roads collapse at 1:10) into one junction at their
    centroid. Chains are snapped to it; short pieces inside a cluster go."""
    # greedy clustering around a centre with a fixed reach: unlike single-linkage
    # it can never chain a whole town into one junction
    keys = list(junctions.keys())
    centres, members = [], []
    for k in keys:
        p = np.asarray(junctions[k], dtype=np.float64)
        best, best_d = -1, radius
        for i, c in enumerate(centres):
            d = math.hypot(p[0] - c[0], p[1] - c[1])
            if d < best_d:
                best, best_d = i, d
        if best < 0:
            centres.append(p.copy())
            members.append([k])
        else:
            members[best].append(k)
            centres[best] = np.mean([junctions[m] for m in members[best]], axis=0)
    groups = {members[i][0]: members[i] for i in range(len(members))}
    centroid = {members[i][0]: centres[i] for i in range(len(members))}

    def find(k):
        return first_of[k]
    first_of = {k: m[0] for m in members for k in m}
    node_of = {k: find(k) for k in keys}
    out = []
    for c in chains:
        a, b = c["keys"][0], c["keys"][-1]
        ga, gb = node_of.get(a), node_of.get(b)
        if ga is not None and ga == gb and chain_length(c) < 2.5 * radius:
            continue                       # piece of a roundabout / link inside the junction
        pts_c = c["pts"].copy()
        if ga is not None:
            pts_c[0] = centroid[ga]
        if gb is not None:
            pts_c[-1] = centroid[gb]
        c = dict(c, pts=pts_c, start=ga, end=gb)
        if chain_length(c) >= 3.0:
            out.append(c)
    # a cluster is a junction only if 3+ road ends still meet there
    count = {}
    for c in out:
        for g in (c["start"], c["end"]):
            if g is not None:
                count[g] = count.get(g, 0) + 1
    clusters = {g: centroid[g] for g, n in count.items() if n >= 3}
    for c in out:
        if c["start"] not in clusters:
            c["start"] = None
        if c["end"] not in clusters:
            c["end"] = None
    return out, clusters


def drop_parallel_duplicates(chains, cell=4.0):
    """Dual carriageways and parallel service roads become overlapping copies at
    1:10: keep the longest and drop chains that run on top of a kept one."""
    kept, grid = [], {}
    for c in sorted(chains, key=chain_length, reverse=True):
        pts = resample(c["pts"], 2.0)
        close = 0
        for p in pts:
            gx, gy = int(p[0] // cell), int(p[1] // cell)
            hit = False
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    for q, w in grid.get((gx + dx, gy + dy), ()):
                        if (q[0] - p[0]) ** 2 + (q[1] - p[1]) ** 2 < (0.6 * max(w, c["width"])) ** 2:
                            hit = True
                            break
                    if hit:
                        break
                if hit:
                    break
            close += hit
        if close > 0.6 * len(pts) and chain_length(c) < 400.0:
            continue
        kept.append(c)
        for p in pts:
            grid.setdefault((int(p[0] // cell), int(p[1] // cell)), []).append((p, c["width"]))
    return kept


def relax_sharp_turns(pts, min_radius, passes=6):
    """Smooth points whose turning radius is tighter than the road can draw."""
    pts = pts.copy()
    for _ in range(passes):
        if len(pts) < 3:
            return pts
        a, b, c = pts[:-2], pts[1:-1], pts[2:]
        ab = np.hypot(*(b - a).T)
        bc = np.hypot(*(c - b).T)
        ac = np.hypot(*(c - a).T)
        area2 = np.abs((b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0]))
        radius = ab * bc * ac / np.maximum(2 * area2, 1e-9)
        bad = np.nonzero(radius < min_radius)[0] + 1
        if len(bad) == 0:
            break
        pts[bad] = 0.25 * pts[bad - 1] + 0.5 * pts[bad] + 0.25 * pts[bad + 1]
    return pts


def _incident(chains, g):
    return [(c, "start") for c in chains if c.get("start") == g] + [(c, "end") for c in chains if c.get("end") == g]


def _oriented(c, at_end_is_g):
    """Return (pts, keys-free) copy of chain so that its LAST point is at the junction when at_end_is_g."""
    if at_end_is_g:
        return c["pts"], c["start"], c["end"]
    return c["pts"][::-1].copy(), c["end"], c["start"]


def finalize_junctions(chains, clusters):
    """Decide junctions after all simplification:
       * junctions joined by a stub shorter than their combined size merge;
       * exactly two roads meeting = a bend: join them into one road;
       * one road = dead end;  three or more = a real junction (gets a patch)."""
    clusters = {g: np.asarray(c, dtype=np.float64) for g, c in clusters.items()}

    def rad(g):
        return max([c["width"] * 0.5 + 2.0 for c, _ in _incident(chains, g)] + [4.0])
    changed = True
    while changed:
        changed = False
        for c in list(chains):
            a, b = c.get("start"), c.get("end")
            if a is None or b is None or a == b:
                continue
            if chain_length(c) < rad(a) + rad(b) + 2.0:
                clusters[a] = (clusters[a] + clusters[b]) * 0.5
                del clusters[b]
                chains.remove(c)
                for o in chains:
                    if o.get("start") == b:
                        o["start"] = a
                    if o.get("end") == b:
                        o["end"] = a
                for o in chains:
                    if o.get("start") == a:
                        o["pts"][0] = clusters[a]
                    if o.get("end") == a:
                        o["pts"][-1] = clusters[a]
                changed = True
                break
    # loops created by merging (both ends at the same junction and short) go
    chains[:] = [c for c in chains if not (c.get("start") is not None and c.get("start") == c.get("end") and chain_length(c) < 60.0)]
    real = {}
    for g in list(clusters):
        inc = _incident(chains, g)
        if len(inc) >= 3:
            real[g] = clusters[g]
        elif len(inc) == 2 and inc[0][0] is not inc[1][0]:
            (c1, e1), (c2, e2) = inc
            p1, s1, _ = _oriented(c1, e1 == "end")          # ends at g
            p2, _, t2 = _oriented(c2, e2 == "start")         # starts at g
            if e2 == "end":
                p2, t2 = c2["pts"][::-1].copy(), c2["start"]
            joined = dict(c1, pts=np.concatenate([p1, p2[1:]]), start=s1, end=t2, width=max(c1["width"], c2["width"]),
                          kind=c1["kind"] if c1["width"] >= c2["width"] else c2["kind"])
            chains.remove(c1)
            chains.remove(c2)
            chains.append(joined)
        else:
            for c, e in inc:
                c[e] = None
    for c in chains:
        if c.get("start") not in real:
            c["start"] = None
        if c.get("end") not in real:
            c["end"] = None
    return chains, real


def join_gaps(chains, max_gap=25.0):
    """Join road pieces that stop and restart: two free ends facing each other
    within `max_gap`, with no other road between them, become one road.
    Returns the number of joins."""
    joins = 0
    while True:
        ends = []
        for ci, c in enumerate(chains):
            p = c["pts"]
            if len(p) < 2:
                continue
            for which, idx, nb in (("start", 0, 1), ("end", len(p) - 1, len(p) - 2)):
                if c.get(which) is not None:
                    continue
                t = p[idx] - p[nb]
                t = t / (np.hypot(*t) + 1e-9)
                ends.append((ci, which, p[idx], t, c["kind"] == "track"))
        if len(ends) < 2:
            return joins
        E = np.array([e[2] for e in ends])
        T = np.array([e[3] for e in ends])
        best = None
        for a in range(len(ends)):
            dv = E - E[a]
            dist = np.hypot(dv[:, 0], dv[:, 1])
            ok = (dist > 0.3) & (dist < max_gap)
            ok &= np.array([e[0] != ends[a][0] and e[4] == ends[a][4] for e in ends])
            if not ok.any():
                continue
            u = dv / np.maximum(dist, 1e-9)[:, None]
            ok &= (u @ T[a] > 0.5) & (np.einsum("ij,ij->i", -u, T) > 0.5)
            for b in np.nonzero(ok)[0]:
                if best is None or dist[b] < best[0]:
                    best = (dist[b], a, int(b))
        if best is None:
            return joins
        _, a, b = best
        ca, wa = ends[a][0], ends[a][1]
        cb, wb = ends[b][0], ends[b][1]
        A, B = chains[ca], chains[cb]
        pa = A["pts"] if wa == "end" else A["pts"][::-1]
        pb = B["pts"] if wb == "start" else B["pts"][::-1]
        sa = A["start"] if wa == "end" else A["end"]
        eb = B["end"] if wb == "start" else B["start"]
        gap = resample(np.array([pa[-1], pb[0]]), 2.0)
        joined = dict(A if A["width"] >= B["width"] else B)
        joined["pts"] = np.concatenate([pa, gap[1:-1], pb])
        joined["start"], joined["end"] = sa, eb
        for i in sorted((ca, cb), reverse=True):
            chains.pop(i)
        chains.append(joined)
        joins += 1


def trim_at_junctions(chains, clusters):
    """Stop each road at the edge of its junction (the patch covers the middle).
    Returns per-junction radius."""
    radius = {}
    for c in chains:
        for g in (c["start"], c["end"]):
            if g is not None:
                radius[g] = max(radius.get(g, 4.0), c["width"] * 0.5 + 2.0)
    for c in chains:
        pts = c["pts"]
        keep = np.ones(len(pts), bool)
        for g, end in ((c["start"], 0), (c["end"], -1)):
            if g is None:
                continue
            d = np.hypot(pts[:, 0] - clusters[g][0], pts[:, 1] - clusters[g][1])
            r = radius[g] - 0.6
            if end == 0:
                i = 0
                while i < len(pts) - 2 and d[i] < r:
                    keep[i] = False
                    i += 1
            else:
                i = len(pts) - 1
                while i > 1 and d[i] < r:
                    keep[i] = False
                    i -= 1
        c["pts"] = pts[keep]
    return radius


def junction_polygon(g, centre, chains, radius):
    """Convex outline around the junction centre and the ends of the roads
    entering it, so the patch meets each carriageway edge cleanly."""
    from scipy.spatial import ConvexHull
    pts = [centre + radius * 0.62 * np.array([math.cos(a), math.sin(a)]) for a in np.linspace(0, 2 * math.pi, 12, endpoint=False)]
    for c in chains:
        p = c["pts"]
        if len(p) < 2:
            continue
        for gg, i0, i1 in ((c["start"], 0, 1), (c["end"], -1, -2)):
            if gg != g:
                continue
            t = p[i0] - p[i1]
            t = t / (np.hypot(*t) + 1e-9)
            side = np.array([-t[1], t[0]]) * c["width"] * 0.5
            pts += [p[i0] + side, p[i0] - side]
    pts = np.array(pts)
    hull = ConvexHull(pts)
    return pts[hull.vertices]


def trim_tracks_at_roads(tracks, road_chains, spacing, n):
    """Tracks stop at the road edge instead of running across the asphalt."""
    from PIL import Image, ImageDraw
    img = Image.new("L", (n, n), 0)
    d = ImageDraw.Draw(img)
    for c in road_chains:
        if len(c["pts"]) >= 2:
            d.line([tuple(p / spacing) for p in c["pts"]], fill=1, width=max(1, int(round((c["width"] + 2.5) / spacing))))
    road = np.array(img) > 0
    out = []
    for c in tracks:
        pts = resample(c["pts"], 2.0)
        on = sample(road.astype(np.float32), pts[:, 0], pts[:, 1], spacing, order=0) > 0.5
        for i0, i1 in runs(~on):
            piece = pts[i0:i1 + 1]
            if len(piece) >= 2 and np.hypot(*np.diff(piece, axis=0).T).sum() > 6.0:
                out.append(dict(c, pts=piece, start=None, end=None))
    return out


# =============================================================================
# terrain corridors
# =============================================================================
def apply_corridors(h, chains, wet, spacing, n, junction_shapes=()):
    """Cut the ground under every road (and junction patch) to just below the
    LOWEST road surface covering it, with graded shoulders outside. Bridge spans
    leave the ground alone; rivers beside roads are protected."""
    foot_h = np.full(h.shape, np.inf, np.float32)
    ford = np.zeros(h.shape, bool)
    for c in chains:
        pts, y = c["pts"], c["y"]
        if len(pts) < 2:
            continue
        flag = np.zeros(len(pts), np.uint8)
        for a, b in c["fords"]:
            flag[a:b + 1] = 1
        for a, b in c["bridges"]:
            flag[a:b + 1] = 2
        dense = resample(pts, 1.0)
        s_src = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(pts, axis=0).T))])
        s_dst = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(dense, axis=0).T))])
        yd = np.interp(s_dst, s_src, y)
        fd = flag[np.clip(np.searchsorted(s_src, s_dst), 0, len(flag) - 1)]
        sel = fd != 2
        if sel.sum() < 2:
            continue
        dense, yd, fd = dense[sel], yd[sel], fd[sel]
        # every cell within reach of ANY point of the road takes the lowest road
        # surface over it (switchbacks and overlaps can never bury a road)
        reach = c["width"] * 0.5 + 1.2
        rc = int(math.ceil(reach / spacing))
        offs = [(dy, dx) for dy in range(-rc, rc + 1) for dx in range(-rc, rc + 1) if math.hypot(dx, dy) * spacing <= reach + spacing * 0.5]
        gr = np.round(dense[:, 1] / spacing).astype(int)
        gc = np.round(dense[:, 0] / spacing).astype(int)
        for dy, dx in offs:
            rr = np.clip(gr + dy, 0, n - 1)
            cc = np.clip(gc + dx, 0, n - 1)
            np.minimum.at(foot_h, (rr, cc), yd.astype(np.float32))
            if (fd == 1).any():
                ford[rr[fd == 1], cc[fd == 1]] = True
    if junction_shapes:
        from PIL import Image, ImageDraw
        for poly, height in junction_shapes:
            img = Image.new("L", (n, n), 0)
            ImageDraw.Draw(img).polygon([tuple(p / spacing) for p in poly], fill=1)
            m = ndimage.binary_dilation(np.array(img) > 0, iterations=1)
            foot_h = np.where(m, np.minimum(foot_h, height), foot_h)
    footprint = np.isfinite(foot_h)
    d_out, (ir, ic) = ndimage.distance_transform_edt(~footprint, return_indices=True)
    d_out = d_out * spacing
    edge_h = foot_h[ir, ic]
    t = np.clip(1.0 - d_out / 6.0, 0.0, 1.0)
    wgt = np.where(footprint, 1.0, t * t * (3.0 - 2.0 * t))
    wgt = np.where(wet & ~footprint, 0.0, wgt)
    target = np.where(footprint, foot_h, edge_h) - 0.06
    out = h * (1.0 - wgt) + np.where(np.isfinite(target), target, h) * wgt
    # under the road itself the ground is never above the road (only lowered)
    out = np.where(footprint, np.minimum(out, foot_h - 0.06), out)
    return out, d_out


def remove_loops(pts, width, max_ahead=60):
    """Cut spikes and small loops where a line comes back over itself within
    its own width (left over from roundabouts and link roads at 1:10). Real
    hairpins whose legs stay a road-width apart are kept. Ends are kept."""
    p = [np.asarray(q, np.float64) for q in pts]
    lim = 0.6 * width
    changed = True
    while changed and len(p) > 3:
        changed = False
        seg = np.r_[0.0, np.cumsum([np.hypot(*(p[k + 1] - p[k])) for k in range(len(p) - 1)])]
        for i in range(len(p) - 2):
            for j in range(min(len(p) - 1, i + max_ahead), i + 1, -1):
                d = float(np.hypot(*(p[j] - p[i])))
                if d < lim and seg[j] - seg[i] > 2.5 * d + 3.0:
                    p = p[:i + 1] + p[j:]
                    changed = True
                    break
            if changed:
                break
    # then any reversal sharper than 100 degrees: drop the corner point
    changed = True
    while changed and len(p) > 3:
        changed = False
        for k in range(1, len(p) - 1):
            a, b = p[k] - p[k - 1], p[k + 1] - p[k]
            na, nb = np.hypot(*a), np.hypot(*b)
            if na > 1e-6 and nb > 1e-6 and np.dot(a, b) / (na * nb) < math.cos(math.radians(100)):
                del p[k]
                changed = True
                break
    return np.array(p)


def connect_dead_ends(chains, clusters, max_dist=30.0, blocked=None):
    """A road that stops short of another road (a T-junction lost at 1:10)
    is extended to it, the other road is split there and a junction is made.
    `blocked(p0, p1)` can veto an extension (e.g. one that crosses water).
    Run after join_gaps (end-to-end gaps) and finalize_junctions. Returns
    the number of new junctions."""
    made = 0
    for _ in range(200):
        done = False
        for ci, c in enumerate(chains):
            if c["kind"] == "track" or len(c["pts"]) < 3:
                continue
            for which in ("start", "end"):
                if c.get(which) is not None:
                    continue
                p = c["pts"] if which == "end" else c["pts"][::-1]
                e = p[-1]
                t = p[-1] - p[max(0, len(p) - 4)]
                t = t / (np.hypot(*t) + 1e-9)
                best = None
                for oi, o in enumerate(chains):
                    if oi == ci or o["kind"] == "track" or len(o["pts"]) < 12:
                        continue
                    q = o["pts"]
                    d = np.hypot(q[:, 0] - e[0], q[:, 1] - e[1])
                    k = int(np.argmin(d))
                    if d[k] > max_dist or d[k] < 1.0:
                        continue
                    # the meeting point must be well inside the other road (its
                    # ends are join_gaps' business) and roughly ahead of us
                    along = np.r_[0.0, np.cumsum(np.hypot(*np.diff(q, axis=0).T))]
                    if along[k] < 14.0 or along[-1] - along[k] < 14.0:
                        continue
                    u = (q[k] - e) / d[k]
                    if d[k] > 8.0 and u @ t < 0.3:
                        continue
                    if best is None or d[k] < best[0]:
                        best = (d[k], oi, k)
                if best is None:
                    continue
                _, oi, k = best
                o = chains[oi]
                jp = o["pts"][k].copy()
                if blocked is not None and blocked(e, jp):
                    continue
                g = ("dj", made)
                clusters[g] = jp
                ext = resample(np.array([e, jp]), 2.0)
                newp = np.concatenate([p, ext[1:]])
                c["pts"] = newp if which == "end" else newp[::-1]
                c[which] = g
                a = dict(o, pts=o["pts"][:k + 1].copy(), end=g)
                b = dict(o, pts=o["pts"][k:].copy(), start=g)
                chains[oi] = a
                chains.append(b)
                made += 1
                done = True
                break
            if done:
                break
        if not done:
            break
    return made

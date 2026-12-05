"""Buildings for the mapped residential and industrial areas (OSM gives the
areas, not the houses at this level of detail). Houses face the nearest road,
sheds go on industrial land; no overlaps, nothing on roads or water.
Town ground left empty afterwards becomes gardens instead of bare paving."""
import math
import numpy as np
from scipy import ndimage


def place(lc, industrial, road_d_s, water_s, exclude_centre, exclude_radius, rng, S):
    town = (lc == 8)
    occupied = np.zeros((S, S), bool)
    occupied |= water_s | (road_d_s < 4.0)
    gy, gx = np.gradient(road_d_s)
    out = []
    for kind, spacing, prob in ((1, 26.0, 0.8), (0, 13.0, 0.85)):
        mask = town & (industrial if kind == 1 else ~industrial)
        ys = np.arange(spacing * 0.5, S, spacing)
        xs = np.arange(spacing * 0.5, S, spacing)
        for y0 in ys:
            for x0 in xs:
                x = x0 + rng.uniform(-spacing * 0.3, spacing * 0.3)
                y = y0 + rng.uniform(-spacing * 0.3, spacing * 0.3)
                xi, yi = int(x), int(y)
                if not (0 <= xi < S and 0 <= yi < S) or not mask[yi, xi] or rng.random() > prob:
                    continue
                if math.hypot(x - exclude_centre[0], y - exclude_centre[1]) < exclude_radius:
                    continue
                rd = road_d_s[yi, xi]
                if kind == 0 and rd > 45.0 and rng.random() < 0.7:
                    continue           # houses cluster along the streets
                # long side parallel to the nearest road
                yaw = math.atan2(gy[yi, xi], gx[yi, xi]) if rd < 60 else rng.uniform(0, math.pi)
                if kind == 0:
                    w, d, h = rng.uniform(7, 11), rng.uniform(7, 10), rng.uniform(5.5, 8.5)
                else:
                    w, d, h = rng.uniform(16, 30), rng.uniform(12, 20), rng.uniform(6, 9)
                c, s = math.cos(yaw), math.sin(yaw)
                # footprint with a 2 m margin must be free
                hw, hd = w * 0.5 + 2.0, d * 0.5 + 2.0
                r = int(math.ceil(math.hypot(hw, hd)))
                y_lo, y_hi, x_lo, x_hi = max(0, yi - r), min(S, yi + r + 1), max(0, xi - r), min(S, xi + r + 1)
                yy, xx = np.mgrid[y_lo:y_hi, x_lo:x_hi]
                du = (xx - x) * c + (yy - y) * s
                dv = -(xx - x) * s + (yy - y) * c
                foot = (np.abs(du) <= hd) & (np.abs(dv) <= hw)
                if (occupied[y_lo:y_hi, x_lo:x_hi] & foot).any():
                    continue
                occupied[y_lo:y_hi, x_lo:x_hi] |= foot
                out.append({"x": round(x - S / 2, 2), "z": round(y - S / 2, 2), "w": round(w, 2), "d": round(d, 2),
                            "h": round(h, 2), "yaw": round(yaw, 3), "k": kind, "c": int(rng.integers(0, 6))})
    return out


def footprint_mask(buildings, S, margin=0.0):
    m = np.zeros((S, S), bool)
    for b in buildings:
        x, y = b["x"] + S / 2, b["z"] + S / 2
        c, s = math.cos(b["yaw"]), math.sin(b["yaw"])
        hw, hd = b["w"] * 0.5 + margin, b["d"] * 0.5 + margin
        r = int(math.ceil(math.hypot(hw, hd)))
        xi, yi = int(x), int(y)
        y_lo, y_hi, x_lo, x_hi = max(0, yi - r), min(S, yi + r + 1), max(0, xi - r), min(S, xi + r + 1)
        yy, xx = np.mgrid[y_lo:y_hi, x_lo:x_hi]
        du = (xx - x) * c + (yy - y) * s
        dv = -(xx - x) * s + (yy - y) * c
        # true distance from the footprint (rounded corners), not an inflated box
        ou = np.maximum(np.abs(du) - b["d"] * 0.5, 0.0)
        ov = np.maximum(np.abs(dv) - b["w"] * 0.5, 0.0)
        m[y_lo:y_hi, x_lo:x_hi] |= ou * ou + ov * ov <= margin * margin
    return m

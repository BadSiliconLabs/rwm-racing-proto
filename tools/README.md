# Map data pipeline

`bake_slice.py` turns real open data into the game files in `data/slice/`. The baked files are
committed, so you only need this to change the map.

Scale: distances 1:10 and heights 1:4. The slice is 20 × 20 km of real land (lat 46.02–46.20,
lon 12.74–13.00), around the Tagliamento near Spilimbergo and the magredi of the Cellina and
Meduna. It becomes 2 × 2 km in the game.

## 1. Get the source data

```sh
mkdir -p ~/orsetto-data && cd ~/orsetto-data
# Copernicus GLO-30 elevation tile (about 43 MB)
curl -O https://copernicus-dem-30m.s3.amazonaws.com/Copernicus_DSM_COG_10_N46_00_E012_00_DEM/Copernicus_DSM_COG_10_N46_00_E012_00_DEM.tif
# OpenStreetMap extract via Overpass (about 17 MB; retry later if the server is busy)
curl -A "orsetto-bake" -o osm.json --data-urlencode 'data=[out:json][timeout:180];(
way["highway"~"^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|track|service)$"](46.02,12.74,46.20,13.0);
way["natural"~"^(water|shingle|scrub|grassland|heath|wood|bare_rock|sand)$"](46.02,12.74,46.20,13.0);
relation["natural"~"^(water|shingle|scrub|grassland|heath|wood)$"](46.02,12.74,46.20,13.0);
way["waterway"~"^(riverbank|river|canal|stream)$"](46.02,12.74,46.20,13.0);
way["landuse"~"^(forest|farmland|meadow|orchard|residential|industrial|quarry)$"](46.02,12.74,46.20,13.0);
relation["landuse"~"^(forest|residential)$"](46.02,12.74,46.20,13.0);
);out geom;' https://overpass-api.de/api/interpreter
```

## 2. Bake

```sh
python3 -m venv .venv && .venv/bin/pip install -r tools/requirements.txt
.venv/bin/python tools/bake_slice.py \
  --dem ~/orsetto-data/Copernicus_DSM_COG_10_N46_00_E012_00_DEM.tif \
  --osm ~/orsetto-data/osm.json --out data/slice --preview /tmp/slice_preview.png
```

## Outputs

| File | Content |
|---|---|
| `height.bin` | float32, 1025 × 1025 terrain heights (2 m grid) |
| `water.bin` | float32, 1025 × 1025 water surface heights (−1000 where dry) |
| `surface.bin` | uint8, 2048 × 2048 surface types (1 m), see `scripts/world/surfaces.gd` |
| `color.png` | 2048 × 2048 terrain colour texture |
| `trees.bin` | float32 records of x, z, kind (0 poplar, 1 broadleaf, 2 shrub), scale |
| `roads.json` | road and track centre lines (x, y, z every 2 m), width, kind, bridge and ford index ranges |
| `junctions.json` | junction patches: x, y, z, radius |
| `detail.png` | tiling close-up detail texture per surface type |
| `buildings.json` | houses and sheds: x, z, width, depth, height, yaw, kind, colour |
| `crop_grid.bin` | uint8 per height cell: crop type, row direction, per-field shade |
| `meta.json` | sizes, scales, points of interest, data attribution |

What the bake does (road and river network code is in `network.py`):
- Unmapped plain land becomes a patchwork of irregular field parcels, and about 7% of parcels
  become poplar plantations.
- Towns and woods are smoothed, because the elevation model includes buildings and tree canopy.
- Rivers: the water level is solved downhill-only and capped below the lowest nearby bank, then
  the beds and banks are cut into the land (terrain is never raised).
- Roads: merged into chains between junctions, smoothed, pushed out of riverbeds when running
  alongside them, and crossings are classified as fords or bridges. Height profiles are
  smoothed and reconciled at junctions, then cut into the terrain with flat corridors.
- Surfaces, colours and trees are derived from the final heights, water and roads.

## Licences

The credits must keep this attribution, and the game shows it at startup:
- Map data © OpenStreetMap contributors (ODbL).
- Elevation: Copernicus DEM GLO-30 © DLR e.V. 2010–2014 and © Airbus Defence and Space GmbH
  2014–2018, provided under COPERNICUS by the European Union and ESA.

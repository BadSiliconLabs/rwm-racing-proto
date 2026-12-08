# Map data pipeline

`bake_slice.py` turns real open data into the game files in `data/slice/`. The baked files are
committed, so you only need this to change the map.

Scale: distances 1:10 and heights 1:4. The current map (`--size 3 --centre 46.035,13.005`) covers
60 × 60 km of real land (lat 45.765–46.305, lon 12.615–13.395): from Gemona, Tarcento and the first
Prealps down to Portogruaro, Latisana and Cervignano, with Pordenone, Spilimbergo, Udine and
Palmanova. It becomes 6 × 6 km in the game. `--size k` sets the size (k × 20 km real) and
`--centre lat,lon` where it sits; the scale never changes. The centre is written into the map data,
and saves, timed-run routes and editor edits made on an older centre are shifted automatically to
stay on the same real place.

## 1. Get the source data

```sh
mkdir -p ~/orsetto-data && cd ~/orsetto-data
# Copernicus GLO-30 elevation tiles (about 40 MB each)
for t in N45_00_E012_00 N45_00_E013_00 N46_00_E012_00 N46_00_E013_00; do
  f=Copernicus_DSM_COG_10_${t}_DEM
  curl -O https://copernicus-dem-30m.s3.amazonaws.com/$f/$f.tif
done
# OpenStreetMap via Overpass in 3 × 3 tiles (one big query times out; retry a tile that
# comes back with "502 Gateway Timeout"), then merged
T=path/to/repo/tools
i=0
for la in "45.765 45.945" "45.945 46.125" "46.125 46.305"; do
  for lo in "12.615 12.875" "12.875 13.135" "13.135 13.395"; do
    set -- $la $lo; bash $T/fetch_osm.sh $1 $3 $2 $4 osm60_$i.json; i=$((i+1)); sleep 5
  done
done
python3 $T/merge_osm.py osm_60km.json osm60_*.json
# comuni (admin_level 8) and their seats: the names on the paper map
curl -A "orsetto-bake" -o comuni_60km.json --data-urlencode 'data=[out:json][timeout:180];rel["boundary"="administrative"]["admin_level"="8"](45.765,12.615,46.305,13.395)->.c;.c out tags center;node(r.c:"admin_centre");out;' https://overpass-api.de/api/interpreter
# city / town / village / hamlet names (town signs, direction signs, petrol stations)
curl -A "orsetto-bake" -o places_60km.json --data-urlencode 'data=[out:json][timeout:120];node["place"~"^(city|town|village|hamlet)$"](45.765,12.615,46.305,13.395);out;' https://overpass-api.de/api/interpreter
```

## 2. Bake

```sh
python3 -m venv .venv && .venv/bin/pip install -r tools/requirements.txt
.venv/bin/python tools/bake_slice.py --size 3 --centre 46.035,13.005 \
  --dem ~/orsetto-data/Copernicus_DSM_COG_10_N4*_DEM.tif \
  --osm ~/orsetto-data/osm_60km.json --out data/slice --preview /tmp/slice_preview.png
godot --headless --path . --import      # refresh the imported colour texture
```

About 5½ minutes for the 60 km map. Hand edits from `data/edits/edits.json` are applied if the file
exists (`--edits` to use another file).

## 3. Edit by hand: the map editor

A developer tool, not part of the game (excluded from exports):

```sh
godot --path . res://editor/map_editor.tscn
```

It shows the baked map from above (colour, ground type or height view, with hill shading) and
records edits in `data/edits/edits.json`, which the bake applies at the right stage, so roads get
proper profiles, junctions and corridors, painted farmland gets fields and crops, and so on:

| Tool | Edit |
|---|---|
| Raise, Lower, Flatten, Smooth | terrain brushes (Ctrl+click with Flatten picks the target height) |
| Paint ground | land cover: meadow, farmland, magredi, gravel, woods, town |
| Add water, Dry water | ponds and channels, or remove water |
| Paint crops | maize, wheat, soy, bare soil, meadow, poplars (on fields) |
| Draw road, Remove road | new roads and tracks (points snap to existing roads), drop real ones |
| Add building, Remove buildings | houses and sheds (Q/E rotate) |
| Add tree, Remove trees | single trees, or clear an area |
| Move POI | the hamlet (game start), the monoliths, the floating rock |
| Place part | put an upgrade part's cache at a spot of your choice |
| Move edit | drag any hand edit (brush circle, building, tree, road point, POI, part spot) |
| Erase edit | delete any hand edit |

"Go to place" jumps to a village by name. Mouse wheel zooms, middle or right drag pans, `[` `]` (or Shift+wheel) change the brush. Ctrl+Z and
Ctrl+Shift+Z undo and redo, Ctrl+S saves, **F5 bakes** (runs the command above with the paths set in
the panel), **F6 starts the game at the cursor** (`--spawn=x,z`, no save file involved).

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

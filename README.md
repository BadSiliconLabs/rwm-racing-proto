# Orsetto

![Monolith on the magredi](screenshots/slice/05_magredi_monolith.png)

A hide-and-seek / manhunt driving game for desktop and Android, built with **Godot 4.5**, set in a
scaled-down, eerie Friuli Venezia Giulia: poplar grids, straight roads, gravel riverbeds, and
monoliths and floating rocks nobody explains. Everyone drives Orsetto, a small boxy '90s car.

- **Multiplayer (same Wi-Fi)**: one player hosts, the others join from the list. *Infection*
  rounds: hiders get a head start, hunters bump them to catch them, the caught join the hunt. Play
  on the whole map, in a zone around a comune, or in a shrinking zone.
- **Sandbox**: drive the map on your own to learn it; find and fit upgrade parts, timed runs.

Concept doc: https://claude.ai/artifact/SAfuRTZbA5KBtFJwW6nj1f · Deferred work: [docs/BACKLOG.md](docs/BACKLOG.md)

## Latest (v0.8 – v0.10): upgrades, the 4 × 4 km map, the map editor

| | |
|---|---|
| ![](screenshots/v010/workshop_panel.jpg) | ![](screenshots/v010/full_kit.jpg) |
| ![](screenshots/v010/map_names.jpg) | ![](screenshots/v010/editor_full.jpg) |
| ![](screenshots/v010/editor_edits.jpg) | ![](screenshots/v010/petrol_maniago.jpg) |
| ![](screenshots/v010/part_cache.jpg) | ![](screenshots/v010/pause_menu.jpg) |

What changed, release by release: [docs/WORKLOG.md](docs/WORKLOG.md).

## Milestone 1: the Tagliamento + magredi slice

| | |
|---|---|
| ![](screenshots/slice/03_tagliamento_fog.png) | ![](screenshots/slice/12_bridge_side.png) |
| ![](screenshots/slice/13_ford.png) | ![](screenshots/slice/14_junctions_from_above.png) |
| ![](screenshots/slice/16_maize.png) | ![](screenshots/slice/18_poplars.png) |
| ![](screenshots/slice/17_wheat.png) | ![](screenshots/slice/19_fields_from_above.png) |
| ![](screenshots/slice/21_maize_lane.png) | ![](screenshots/slice/20_village.png) |
| ![](screenshots/slice/06_floating_rock.png) | ![](screenshots/slice/07_night_lights.png) |

**The world: 6 × 6 km built from real data**
- 60 × 60 km of real land from the Prealps to Cervignano, scaled 1:10 (heights 1:4). It's built from the
  Copernicus elevation model and OpenStreetMap; the pipeline is described in [tools/README.md](tools/README.md).
- It includes the braided Tagliamento from the Pinzano gorge to Latisana, with live channels (some
  deep), the Meduna and Cellina gravel beds, the magredi, the San Daniele hills, the first Prealps,
  Pordenone, Udine, Palmanova and Cervignano, field strips and poplar plantations.
- **Map editor** (developer tool): `godot --path . res://editor/map_editor.tscn` paints terrain,
  ground, water and crops, draws and removes roads, places buildings, trees, points of interest
  and upgrade parts; the edits are re-applied by every bake. See [tools/README.md](tools/README.md).
- **Roads and rivers are generated together as one network** (`tools/network.py`):
  - **Rivers cut into the land and never raise it.** The water surface only flows downhill and
    never sits above its lowest bank. Beds deepen toward the middle (up to about 1.15 m), and the
    water colour shows depth.
  - **Roads are merged into continuous chains** between real junctions and smoothed into clean
    curves. Junction complexes that collapse at 1:10 are simplified: nearby junction nodes merge,
    roundabout and link pieces and duplicate dual carriageways go, two roads meeting become one
    road, and only meetings of 3 or more roads become junctions. Roads stop at the junction edge,
    where a polygon patch fits the incoming carriageways. Roads that would run inside a riverbed are pushed out onto the bank; this happens
    because roads keep their real width while the map shrinks 10x.
  - **River crossings are classified.** Shallow streams, and tracks through the braided bed, get
    **fords** where the road dips just under the water. The big rivers and deep channels get
    **bridges**, with a deck, railings, piers, approach ramps and collision; the river flows
    underneath.
  - **The ground is cut to the lowest road surface** within reach of every road point, so it can
    never come through a road; the bake checks this on every road sample.
  - **Each road has a height profile** smoothed along its length, a flat cross-section and
    graded shoulders. Roads meeting at a junction share its height, and junctions get an asphalt
    patch so the markings stop cleanly.
  - **Surfaces, colours and trees come from the final geometry.** The shoreline is where the water
    meets the terrain, and nothing grows on roads.
- **Farmland like the cadastre** (`tools/farmland.py`): fields are cut inside the blocks between
  roads, tracks and water into long, irregular strips. Each block has its own orientation, and the
  strips have staggered ends and wavy edges. Each parcel grows maize, wheat or soy, or is ploughed bare or
  meadow. Crops are drawn as a canopy at crop height, closed by a wall of plants at the field
  edge; the outline comes from marching squares over a smoothed crop field, so edges and lanes
  are smooth, and maize has ragged plant tips above its top. The canopy is irregular: its height rolls
  and dips, edges meander, wheat has lodged patches and colour varies in patches, with rows and stalks drawn by a shader aligned to each field; no crops grow in plots under 50 m² or within 20 m of a house; about 7% are poplar plantations, with the
  trees in rows on mown grass.
- **Crops give way:** driving through a field flattens the crops under the car (and a little ahead
  of it, so the lane is open when you arrive; also when the car is slightly in the air) and opens
  a lane; only the 64 m crop tile you are in is rebuilt.
  Maize leaves knee-high bent stalks, wheat lies flat and soy goes to bare ground. Standing crops
  slow the car a little (maize most). The trampled state is per 2 m cell and lives in the world
  data, ready for multiplayer.
- **Villages:** the mapped residential and industrial areas get houses (windows, shutters, tiled
  roofs) facing their streets and sheds on industrial land, with collision; empty town ground
  becomes gardens.
- **Road gaps joined:** road pieces that stop and restart with a strip of field between them are
  joined into one road (61 gaps down to 2).
- **Fossi:** drainage ditches along roughly a third of the long field edges and along most roads
  through open country. They are carved into the ground and about two thirds hold a little water.
- **Road joins are welded:** pieces that continue into each other meet at the same height. Hard
  limits become smooth bumps rather than steps, and grades are capped at 13%.
- **Local relief is softened.** Distances are 1:10 but heights 1:4, so slopes would otherwise
  be 2.5x too steep. The elevation model is also cleaned of buildings and canopy, with no
  high-frequency noise.
- **Roads have their own smooth collision** matching the visible surface, with sloped gravel
  shoulders, so the car drives on the road you see. Road height profiles get a final smoothing
  pass that keeps bridge decks, fords and junction heights.
- The terrain streams in 128 m chunks; chunk data is built on worker threads, so streaming
  doesn't stutter.
- Terrain chunks are 128 m with 3 levels of detail and a per-frame build budget.
  Physics exists only around the car, and trees have collision.
- Surface types change grip, rolling resistance and dust: asphalt, gravel, magredi, fields,
  grass, woods, town, tracks, water and deep water.

**Orsetto**
- An unbranded lookalike of a '90s city car. It's light, tall and underpowered, with visible body
  roll. Top speed is about 120 km/h.
- **Damage by part** is implemented but **switched off** (`damage_enabled = false` in
  `resources/orsetto_tuning.tres`). There is no engine flooding either: water deeper than the air
  intake just makes the engine struggle (very slow) until you fit the snorkel.
- **Fuel:** a 20-litre tank lasts about 12 minutes of full throttle.
- **Limp mode:** with no fuel, the car still crawls at about 15 km/h. There is never a game over.
- **Water:** the car wades at reduced speed. Deep channels need the snorkel to cross at a decent pace.
- **Upgrades: found out there, fitted at the workshop.** Ten slots (tyres, suspension, drivetrain,
  gearbox, air intake, lights, roof, front, underbody, boot), 16 parts: road, all-terrain and mud
  tyres; lift kit and long-travel suspension; 4×4 conversion; low-range and overdrive gearboxes;
  snorkel; light bar and fog lamps; roof rack and jerry cans; bull bar (pushes through crops); skid
  plates; ballast (against the wind); a forestry push bar (knocks trees down above ~30 km/h); and
  the floating stone, a strange part that lets Orsetto fly. Each part is data on top of the tuning, adds weight and
  appears on the model. Parts lie in wrecked cars, sheds and under tarps at the ends of tracks,
  marked by a hurricane lamp; stop next to one to take it. Radio Tagliamento passes on listeners'
  messages about where things were left. The workshop panel shows the slots, the parts you own and
  how the car drives, before and after.
- **Saving** is automatic: parts, the car's position, fuel and time of day.

**Places**
- **Spilimbergo**, a hamlet with houses, a bell tower, town signs, a petrol station (stop under
  the canopy to refuel) and a workshop (stop inside to repair and fit parts).
- **The monolith** on the magredi.
- **The floating rock** above a gravel-quarry pit, with grass and trees on top and dust falling.

**Time and weather:** a 24-minute day/night cycle, fog banks on the plain at dawn, and gusty
north-east wind that pushes the car, especially in the air.

**Diegetic interface**
- **The dashboard is the HUD:** speedometer, fuel and temperature needles, odometer, clock,
  warning lamps and a green LCD.
- **The car radio:** music, weather reports that match the real weather, and a numbers station
  that only comes in near the strange places. Static rises near them.
- Headlights switch on by themselves at dusk and in fog.

**Activities:** timed runs and ghost cars. Drop a START flag anywhere, then a FINISH flag; drive
out of the start ring to begin. The best run is saved and replayed as a ghost.

**Map and orbit camera:** a paper-style map shows your car, the petrol station and workshop, your
run flags, and the strange places once you've been near them. CAM switches between the default chase
camera and a free camera that you rotate around the car and that stays where you leave it.

**Look:** low-poly, rendered at one third resolution, with a limited-palette dither shader
(toggle with P).

## Controls

| Action | Keyboard | Gamepad | Touch |
|---|---|---|---|
| Gas / brake-reverse | W / S | RT / LT | GAS / BRAKE |
| Steer | A / D | left stick | drag on the left half, or TILT |
| Handbrake slide | Space | RB / B | H-BRAKE |
| Headlights | L | D-pad up | LIGHTS |
| Radio station | N | D-pad down | RADIO |
| Timed-run flag | T | Y | FLAG |
| Fly (with the floating stone) | F (hold) | R3 (hold) | FLY (hold) |
| Close workshop | E | Start | Drive out |
| Map (Z: zoom) | M | Guide | MAP (double-tap: zoom) |
| Camera: chase ↔ free | V, then hold right mouse + drag | L3, then right stick | CAM, then drag on the right side |
| Reset car | R | Back | RESET |
| Camera | C | R3 | |
| Pixel shader on/off | P | | |
| Debug info / touch UI | F1 / F2 | | |

## Build and run

Open `project.godot` in Godot 4.5.x and press F5. To build:

```sh
godot --headless --path . --export-debug Android   # build/android/orsetto.apk
godot --headless --path . --export-debug Linux     # build/linux/orsetto.x86_64
godot --headless --path . --export-debug Windows   # build/windows/orsetto.exe
```

Android exports need the export templates, the Android SDK (platform-tools,
build-tools 35, platform 35), JDK 17 or newer, and a debug keystore set in Editor Settings.

## Code map

```
scripts/vehicle/   arcade_vehicle (simulation), vehicle_condition (damage/fuel/heat),
                   vehicle_loadout (upgrades), vehicle_tuning, orsetto_visuals
scripts/world/     slice_world (data + queries), terrain_streamer, landmarks,
                   time_weather, surfaces, world_query
scripts/vehicle/   parts_catalog (upgrade parts as data)
scripts/world/     part_caches (where upgrade parts lie in the world)
scripts/game/      slice_game (the world), match_rules (hide and seek round), run_manager, player_progress
scripts/net/       net (autoload: host / join / discovery / lobby / car snapshots)
scripts/ui/        dashboard, garage_panel, touch_controls
scripts/audio/     engine_audio, radio
tools/             bake_slice.py (real data -> data/slice/), network, farmland, buildings, edits
editor/            map editor (developer tool, not exported)
tests/             headless and screenshot tests (see below)
```

The car simulation reads only a `VehicleInput` struct and a `WorldQuery` (surface, water, wind).
All of its state, including damage, fuel and loadout, is in `VehicleState`. This keeps
multiplayer ready to add later; see the backlog.

## Tests

```sh
godot --headless --path . -s res://tests/slice_test.gd    # surfaces, water, snorkel, fuel, landing damage
godot --headless --path . -s res://tests/stream_test.gd   # chunk build times, fast drive across chunks
godot --headless --path . -s res://tests/feel_test.gd     # handling metrics on the old racing test track
godot --headless --path . -s res://tests/upgrades_test.gd # parts: placement, pickup, effects, save file
godot --headless --path . -s res://tests/runs_test.gd     # timed runs: several routes, best times, ghosts
godot --headless --path . -s res://tests/strange_parts_test.gd # tree felling, flight, unlock all
# multiplayer: two instances play a round
godot --headless --path . -s res://tests/net_test.gd -- host &
godot --headless --path . -s res://tests/net_test.gd -- client
xvfb-run godot --path . -s res://tests/sky_test.gd -- /tmp/shots  # land on sky islands, fly to one
xvfb-run godot --path . -s res://tests/editor_test.gd     # map editor: preview, move, erase, undo
xvfb-run godot --path . -s res://tests/upgrade_shots.gd -- /tmp/shots   # car with parts, workshop, caches
xvfb-run godot --path . -s res://tests/editor_shots.gd -- /tmp/shots    # map editor
xvfb-run godot --path . -s res://tests/slice_screens.gd -- /tmp/shots
```

## Credits

Map data © OpenStreetMap contributors (ODbL). Elevation: Copernicus DEM GLO-30 © DLR e.V.
2010–2014 and © Airbus Defence and Space GmbH 2014–2018, provided under COPERNICUS by the
European Union and ESA.

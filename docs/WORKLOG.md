# Work log

Running log of autonomous work sessions, newest first.

## 2026-12-05: summary for review

Releases (APK on each): v0.7.4 → **v0.14.0**, https://github.com/BadSiliconLabs/rwm-racing-proto/releases

- **Upgrades** (v0.8): 10 slots, 16 parts found in the world (wrecks, sheds, tarps at dead-end
  tracks; radio hints), fitted at the workshop with a slot / part / stats panel; every part changes
  the handling and shows on the car. Automatic save.
- **Map 4 × 4 km** (v0.9): 40 km of real land, same centre and scale; mountains compressed above
  the valley floor (v0.9.2); road loops and lost T-junctions fixed (v0.9.2, v0.9.3).
- **Map editor** (v0.9, developer tool): `godot --path . res://editor/map_editor.tscn`. Terrain
  brushes with live preview, ground / water / crop paint, roads, buildings, trees, POIs, part
  spots; undo; F5 bakes, F6 plays at the cursor; place names and go-to-place. See tools/README.md.
- **World**: crops 20 m clear of houses, no plots under 50 m²; wind sways trees and crops; four
  monoliths; night glow and lights under the floating rock; 393 real place names on the map,
  144 town signs, 129 direction signs; petrol stations in four more towns.
- **Game**: pause menu (settings, detail level, tow home, start over, credits); many timed-run
  routes with their own ghosts; map discoveries and odometer saved.

Worth checking on a phone: frame rate and memory on the bigger map (only measured on desktop with
software rendering here), the Detail setting, readability of the new signs.

Known leftovers: 14 road ends still stop short of a road (water in between, or the end curls
away); a few primary-road samples above 20% grade in the hills; the `14_junction` screenshot in
`tests/slice_screens.gd` has an upside-down camera (old, test-only).

## 2026-12-05: upgrades, saving, map editor

### v0.14.0: hide and seek on the local network
- **Main menu**: your name and car colour; SANDBOX (the game so far: free driving, parts,
  saving), HOST A GAME, JOIN A GAME (games on the same Wi-Fi are listed automatically; or type the
  host's address, shown in the host's lobby).
- **Lobby**: players, and the host's round settings: mode (Infection), play area (whole map / zone
  around a comune / shrinking zone, with radius), head start, round length, hunters at the start,
  how often hiders are pinged, time of day.
- **Infection round**: hiders spawn spread out on roads in the zone and get a head start while the
  hunters wait behind a dark screen; then a hunter **bumping** a hider catches them and the hider
  becomes a hunter (flashing beacon on the roof). Hunters get the hiders' positions on the map and
  as red columns every N seconds (twice as often in the last third). Hiders outside the zone for
  10 s count as caught. The round ends when everyone is a hunter (hunters win) or when time runs out
  (the survivors win), then everyone goes back to the lobby. Name tags show your own team; hiders
  also see the hunters. The zone is an orange wall in the world and a circle on the map.
- **Networking**: Godot ENet, one host, up to 10 players. Every player simulates their own car and
  sends a 52-byte snapshot ~30 times a second; other cars follow the snapshots 0.1 s behind as
  kinematic bodies (so bumps work). The host owns roles, timers, pings and decides tags (both cars
  must be within 9 m). Android: Wi-Fi multicast permission added for finding games.
- Test: `tests/net_test.gd` runs two game instances (host and client) through discovery, lobby,
  a round with a catch, infection, the hunters' win and the return to the lobby.

### v0.13.1: comuni on the map, two-sided signs, road widths by class
- The paper map names only the comuni (municipalities), at their seat, from OSM admin_level 8
  boundaries (`comuni_60km.json`; 119 inside the map); frazioni and località are no longer labelled.
  Town signs still stand at frazioni, as in reality.
- Town and direction signs have their text on both faces, each reading the right way round.
- Roads are as wide as their class: motorway 13 m, trunk 10.5, primary (strade statali) 8.5,
  secondary (provinciali) 6, tertiary 5 (was 10 / 9 / 8 / 7 / 6).

### v0.13.0: the map reaches Cervignano
- 60 × 60 km of real land, 6 × 6 km in the game (was 40 / 4): lat 45.765–46.305, lon 12.615–13.395,
  from Gemona and Tarcento down to Portogruaro, Latisana, Cervignano and Aquileia, with Pordenone,
  Udine and Palmanova. 1,395 roads, 308 junctions, 2,671 buildings, 159k trees, 1,168 named places,
  15 petrol stations (Udine, Pordenone, Palmanova, Cervignano, Latisana...), 414 direction signs.
- The map centre moved south-east (46.035, 13.005), so game coordinates changed. The centre is now
  stored in the map data, and saves (car position), timed-run routes and ghosts, and editor edits
  made on the old centre are shifted automatically to the same real place. Trees knocked down are
  forgotten (trees were placed afresh).
- Bake: `--centre lat,lon`; cities count as towns. A road running beside a canal is no longer a
  long "ford" (it stays above the water), and main roads cross small streams on culverts instead of
  fording them: fords 427 → 35, water above road 19 → 4 samples.
- Memory: the road builders are freed after building and road meshes are indexed: 915 → 480 MB
  at startup on desktop (roads 540 → 105 MB). Startup about 1.7 s.

### v0.12.0: sky islands
- Three sky islands hang 68–80 m up, far from the other strange places (POIs `sky_island_1..3`,
  movable in the map editor): a broad slab of earth with grass, a few trees and a pale humming
  shard on top, dust falling from underneath so you can find them from the ground. You can land on
  them (floating stone), and each counts as a strange place once you are up there (map mark,
  numbers station, night glow).
- The floating rock can be landed on too (its top moves with it).
- Hovering holds its place: with no throttle, the air slows the car, so the wind can't carry it off.
- Trees knocked down stay down across restarts (kept in the save).
- Numbers station tiers follow the share of strange places found (now 8).
- Test: `tests/sky_test.gd` (land on an island and on the rock, fly up to an island and set down).

### v0.11.1: the push bar hits harder
- Works from about 16 km/h (was 30), across the whole bar and ~0.15 s ahead, so the car never
  stops dead on a trunk; each tree takes less speed off and dips the nose.
- Trees fall faster the harder they are hit and are shoved forward 1.5–9 m; at speed they are
  launched, spinning, and skid to a stop. A burst of leaves and wood chips, a crunch, and a camera
  kick that grows with speed. Driving into a poplar plantation at ~65 km/h: 6 trees down in 41 m,
  still at 68 km/h.

### v0.11.0: knock trees down, fly, unlock all
- **Forestry push bar** (front slot, found far to the west): above about 30 km/h, trees just ahead
  of the nose fall over away from the car instead of stopping it; each one costs a little speed and
  shakes the camera. The trunk stops colliding at once, and the tree stays down (world state,
  `SliceWorld.felled`), even when its chunk is rebuilt.
- **Floating stone** (new "Strange" slot, lying at the edge of the floating rock's pit): hold FLY
  (F key, right-stick click, or the FLY touch button that appears when it is fitted) and the car
  rises at 7 m/s up to 90 m above the ground. In the air the throttle pushes forward, steering turns
  it like a slow plane, and it stays level; let go and it glides down at about 5 m/s. The stone
  glows while lifting. Uses a little fuel.
- **Unlock all parts** in the pause menu.
- `VehicleInput` has a `fly` bit (still 4 bytes). Test: `tests/strange_parts_test.gd`.

### v0.10.3: better fields, cleaner flattening
- Fields are broad patches instead of ribbons: strips 30–62 m wide and 1.3–3 times as long, and
  slivers under 900 m² join their neighbour in the same block (17,018 → 12,318 parcels).
- No crops on hillsides or mountains: farmland that is steep (over 12% in game) or more than 18 m
  above the local valley floor becomes meadow (0.63 km²).
- Crops bend later: the look-ahead under the car went from 0.35 s to 0.1 s.
- The flattened crop now reaches one cell (2 m) under the standing crop next to it, so no bare
  strip opens between the two.

### v0.10.2: the numbers station listens
- On 104.7 the numbers station's fragments shift with each strange place you find ("... two of
  five. the stones count too ..."), up to all five. Never explained.

### v0.10.1: draw distances
- Town and direction signs are drawn only within 250 m, the new petrol stations within 500 m and
  part caches within 300 m: draw calls at the start view 543 → 402 (desktop measurement).

### Map editor: move tool, editor test
- "Move edit": drag any hand edit (brush circle, added building or tree, a point of a drawn road,
  a POI or a part spot); undoable. `tests/editor_test.gd` checks preview, pick, drag, erase, undo
  and go-to-place.

### v0.10.0: petrol in the other towns
- Petrol stations (canopy, pumps, kiosk, BENZINA) in Codroipo, Cordenons, Maniago and San Daniele
  del Friuli, beside the main road nearest each town centre, on the town side. Stop under any
  canopy to refuel; the map marks each one when zoomed in. Houses, trees and crops are cleared
  around them by the bake / at load.

### v0.9.9: direction signs
- 129 small white signs on the main roads leaving junctions, naming the village that road leads
  to (the nearest town or village along its first 600 m, never the one you're in) and the real
  distance in km ("Sequals 3"). Chosen by the bake (`direction_signs` in meta).

### Map editor: place names, go to place
- The editor shows town, village and hamlet names (and where each town sign stands), and a
  "Go to place" box jumps to any village by name. Fixed: loading an edits file with its version
  field broke the edit counter.

### v0.9.8: real place names
- 393 towns, villages and hamlets from OpenStreetMap (`places_40km.json`). The paper map writes
  their names (towns and villages at full view, hamlets too when zoomed; names that would overlap
  are left out, like a printed map). Every town and village other than Spilimbergo gets a white
  Italian town sign beside its main road ~45 m out, facing the traffic coming in (144 signs; the
  spot is chosen by the bake, so startup cost is ~10 ms).

### v0.9.7: detail setting, credits
- Pause menu: Detail (low / normal / high: view distance, tree and crop rings, sun shadows off on
  low) for older phones; Credits (map and elevation attribution, engine); the menu scrolls when
  taller than the screen.

### v0.9.6: many routes, remembered discoveries
- Timed runs: up to 12 routes at once, each with START n / FINISH n flags, its own best time and
  ghost. Driving into any start circle arms that route; FLAG twice there deletes it. The map
  shows S1/F1, S2/F2... Old single-route saves are converted. Test: `tests/runs_test.gd`.
- The "?" marks of strange places found on the map are kept in the save, and the odometer too.

### v0.9.5: night and dust
- After dark the monoliths' seams brighten and pulse slowly and cast a faint cold glow, and pale
  lights drift under the floating rock (fading in and out over ~20 s at dusk and dawn).
- Dust puffs and water splashes fade where they meet the ground (soft particles), instead of a
  hard flat cut.

### v0.9.4: wind in the trees and the crops, three more monoliths
- Tree crowns lean downwind and sway with gusts (the top moves most); waves roll over standing
  crops, with a lighter crest, stronger on windy afternoons. Driven by the game's wind through a
  shader global (`wind` in the project settings, set by TimeWeather).
- Three more monoliths on the grown map, each as far as possible from the other strange places:
  on a hilltop near a road in the north, on a gravel bar of the river in the south, and in the
  hill fields to the north-west (POIs `monolith_hill`, `monolith_river`, `monolith_fields`, movable
  in the map editor). Trees and crops are cleared around them; each is marked "?" on the map once
  found, and the radio's numbers station and static rise near any of them.

### Map editor: live terrain preview
- Terrain brushes (raise, lower, flatten, smooth) show at once in the hill shading, contours and
  height readout; the bake records which edits it applied (`meta.edits_applied`), so the editor
  previews only the newer ones. Height view spreads its colours over the plain, contours every 2 m.
- Bake from the editor tested end to end (same output as the command line, then reimport).

### v0.9.3: lost T-junctions restored
- A road that stops within 30 m of another road (a T-junction lost at 1:10) is extended to it, the
  other road is split there and a proper junction patch is made, unless water is in the way:
  22 restored (96 junctions now), 14 short ends remain (water between, or the end curls away).

### v0.9.2: gentler mountains, cleaner roads
- Hills and the Prealps are compressed above the local valley floor (×0.4 above 3 m; the plain
  and valley bottoms keep their heights). Road samples steeper than 20%: 444 → 67, steepest 87% → 39%.
  Highest point 472 → 275 game m.
- Roads that come back over themselves within their own width (leftovers of roundabouts and link
  roads) are cut, and reversals sharper than 100° are removed: no self-overlapping road remains.
- Known: in the new areas a few side roads end in a short hook ~15 m before the road they should
  join (e.g. x 1160, z 1600); the road-ride autopilot runs off there at 80 km/h.

### v0.9.1: pause menu
- Esc, gamepad Start or the new MENU touch button opens a pause menu: back to driving, pixel
  look, tilt steering, master / engine / radio volume (kept in `user://settings.cfg`), tow back
  to Spilimbergo, start over (forgets found parts; asks twice), quit (desktop).

### v0.9.0: the map grows to 4 × 4 km, and a map editor
- **Map 2× wider**: 40 × 40 km of real land (was 20 × 20), 4 × 4 km in the game, same centre and
  scale so all game coordinates still hold. Adds the Pinzano gorge and the Tagliamento to the north,
  the first Prealps, the San Daniele hills to the east, more of the Cellina–Meduna magredi to the
  west and the plain to the south. 641 roads, 879 buildings, 73k trees, 59 bridges, 120 fords;
  ground above road 6 of 138k samples, water above road 13 of 123k.
- Bake: `--size k` (map multiplier around a fixed centre), elevation from any number of
  Copernicus tiles stitched together, OSM fetched in quadrants and merged (`tools/fetch_osm.sh`,
  `tools/merge_osm.py`). The 40 km bake takes about 70 s. Source data lives in `~/orsetto-data`.
- Steep mountain streams (over 6% real slope) are dropped: in the compressed relief they became
  staircases of flooded terraces.
- **Map editor** (`editor/map_editor.tscn`, developer tool, excluded from exports): top-down
  view with colour / ground / height modes and hill shading; tools for terrain brushes, ground,
  water and crop paint, roads (draw, snap, remove), buildings, trees, POIs and part cache spots;
  undo/redo; saves `data/edits/edits.json`; F5 bakes, F6 launches the game at the cursor
  (`--spawn=x,z`). The bake applies the edits at the right stage (`tools/edits.py`), checked with
  a test edit of each kind.
- Part caches can be placed by hand (meta `caches`); placement code shared with the editor.

### v0.8.0: upgrades and saving
- Crop removal: no crops within 20 m of any house (true distance from the footprint), and no
  crop patches or plots under 50 m². The hamlet's own buildings clear crops the same way at load.
- **Parts system** (`scripts/vehicle/parts_catalog.gd`): 10 slots (tyres, suspension, drivetrain,
  gearbox, air intake, lights, roof, front, underbody, boot), one part each, 16 parts besides
  stock. Each part is data: changes to the tuning, plus weight (heavier = a little less pull).
  New tuning knobs: `offroad_accel_blend` (4×4), `slope_assist` (4×4, low range),
  `rough_drag_mult` (skid plates, suspension), `crop_drag_mult` (bull bar).
- **Parts in the world** (`scripts/world/part_caches.gd`): every findable part is in one place,
  picked deterministically from the baked data: wrecked cars, lean-to sheds and tarps at the ends of
  dead-end tracks, spread at least 140 m apart, better parts further from Spilimbergo. The snorkel
  is near the river, the light bar by the monolith, the ballast at the floating rock's pit. A hurricane
  lamp marks each one (visible at night). Stop next to it to take the part.
- **Radio hints**: every third line on Radio Tagliamento is a listener's message about a part left
  somewhere ("a fair way north-east of Spilimbergo, by the water").
- **Workshop panel** rewritten: slots on the left (a dot marks a slot with a new part waiting), the
  parts you own for that slot in the middle (tap to fit), and "how she drives" bars on the right
  with a marker showing the value before the last change. Unfound parts show as empty hooks.
- **Visuals** for every part on Orsetto: tyre widths and tread, coil-overs, roof rack with a crate,
  jerry cans, bull bar, fog lamps (with their own wide low light), skid plates, sandbags, 4×4 diff.
- **Save file** (`user://orsetto_save.json`, `scripts/game/player_progress.gd`): parts owned,
  caches emptied, loadout, car position, fuel, time of day. Saved on pickup, leaving the workshop,
  every 30 s, and when the app is backgrounded. Tests never touch it.
- Tests: `tests/upgrades_test.gd` (placement, pickup, per-part effects, acceleration runs, save
  round trip), `tests/upgrade_shots.gd` (screenshots).

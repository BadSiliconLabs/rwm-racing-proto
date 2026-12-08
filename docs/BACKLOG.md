# Orsetto: Not Implementing Yet

Everything from the concept (https://claude.ai/artifact/SAfuRTZbA5KBtFJwW6nj1f) that is **outside
Milestone 1**, plus known issues in the current prototype. Nothing here is rejected; it is just not
being built right now.

For reference, **Milestone 1** (the vertical slice) covers only:
- about 2 × 2 km of Tagliamento and magredi on streaming terrain from real elevation data, with
  surface types (asphalt, gravel, grass, mud, water);
- Orsetto with a placeholder model, the retuned "humble" feel, damage, fuel, limp mode and
  4 upgrades (all-terrain tyres, lift kit, snorkel, light bar);
- day/night, fog and wind gusts;
- one monolith, one floating rock, and one hamlet with a petrol station and workshop;
- the car radio and the dashboard UI;
- timed run and ghost car;
- the low-resolution render with the pixel shader, profiled on a real phone.

---

## World

- [ ] Full map: Friuli Venezia Giulia at 1:10, about 14 × 12 km (about 80 km² of land)
- [ ] Regions beyond the first slice:
  - [ ] **The Bassa**: poplar grids, irrigation ditches, straight roads on the Roman grid, farmhouses, morning fog
  - [ ] **Carso**: limestone, dry-stone walls, red sumac, doline, caves
  - [ ] **Coast and lagoons**: Marano and Grado, reed beds, dikes, fog on the water
  - [ ] **Collio and the east**: vineyard hills, winding lanes, old border posts
  - [ ] **Prealps and Carnia**: mountain passes and snow, forming the northern edge of the map
- [ ] Remaining towns and villages (Udine as a small town, hamlets with bell towers, empty industrial sheds)
- [x] Map grown to 40 × 40 km real (4 × 4 km in game) around the first slice (v0.9)
- [x] Map editor for hand edits on top of the real data (v0.9)
- [ ] Full OpenStreetMap import of roads and rivers for the whole region
- [x] Mountain compression above the valley floor (v0.9.2)
- [ ] Hand-tuning of the height compression at key places (Carso edge); the map editor's terrain brushes can do it locally
- [ ] 14 road ends still stop short of the road they meet (water in between, or the end curls away);
      fix by hand in the map editor (Draw road from the end to the road) or improve `connect_dead_ends`
- [x] Credits in the pause menu (v0.9.7)

## Supernatural layer

- [x] More monoliths across the map: four now (v0.9.4)
- [ ] Floating rocks above the Carso doline, with the link to the missing earth shown, never stated
- [x] Sky islands (v0.12): three, reachable with the floating stone
- [ ] Small wrongnesses: radio static near monoliths, roads ending in mid-air, a ghost car on empty straights
- [ ] "Strange" parts found near monoliths that let Orsetto reach floating rocks and sky islands

## Orsetto

- [ ] Final low-poly model: an unbranded '90s boxy city car lookalike (no real badges or names)
- [x] Upgrade slots and parts (v0.8): 10 slots, 16 parts, found in the world, fitted at the workshop
  - [ ] Tyres: studded (needs snow)
  - [ ] Roof: spare wheel, tent
  - [ ] Strange parts (see above)
- [ ] Field repairs using spare parts carried on the roof rack
- [ ] Tow hook and towing (needs multiplayer to be meaningful)
- [ ] Visual damage on the model (dents, broken lights, hanging bumper)

## Time and weather

- [ ] Full Bora: strong gusts on the Carso and coast, bent trees, flying dust (Milestone 1 has basic wind gusts)
- [ ] Summer thunderstorms: wet grip, rising rivers, gravel channels that change
- [ ] Snow in the mountains and on the high Carso; passes that close and open
- [ ] Seasons (open question: one fixed season or a cycle through the year)
- [x] Things that only appear at night: glowing monolith seams, lights under the floating rock (v0.9.5)
- [ ] More night-only things

## Diegetic storytelling

- [ ] Paper map in the glovebox that the player marks by hand
- [ ] Radio content: several local stations, weather reports, odd broadcasts that shift as you discover things
- [x] Town signs and place names on the map (v0.9.8)
- [x] Direction signs at junctions (v0.9.9)
- [ ] World storytelling content: abandoned cars, notes, inscriptions
- [ ] Phone-readable screen-space version of the dashboard, styled like the dashboard

## Activities

- [ ] **Hide and seek**: one car hides in the fog, poplar rows or a village; the others hunt with headlights and the radio
- [ ] **Convoy**: get the group, or a broken-down Orsetto, from A to B with fuel and damage in play
- [ ] The strange ghost car that appears near monoliths
- [ ] Sharing saved route times and ghosts with friends
- [ ] Starting activities anywhere the group happens to be (multiplayer version)

## Multiplayer

Done in v0.14: LAN host/join with discovery, lobby with settings, Infection rounds, bump to tag,
zones, pings, snapshot sync (each player simulates their own car; others follow snapshots).

- [ ] More modes: one fugitive (classic manhunt), hide-then-hunt without infection
- [ ] Online play (relay / dedicated server); joining a round in progress as a spectator
- [ ] Per-player loadouts chosen in the lobby; host rules for parts
- [ ] Hiders' tools: decoy pings, switching lights off, horn as bait; hunters' tools: radio triangulation
- [ ] Scoreboard across rounds

- [ ] Up to 10 players in one shared world
- [ ] Host-based setup on Godot's high-level multiplayer (ENet; WebSocket/WebRTC if needed)
- [ ] Clients send `VehicleInput` bytes every tick (redundantly, last N inputs, unreliable channel)
- [ ] Host simulates and broadcasts `VehicleState` snapshots at 20–30 Hz
- [ ] Client-side prediction for the local car with soft correction (blend over ~100–200 ms)
- [ ] Snapshot interpolation for remote cars (~100 ms behind, optional extrapolation)
- [ ] Lobby / joining friends
- [ ] Syncing world state: weather, time of day, activities, towing

## Systems

- [x] Saving and loading: automatic, the car is saved where it stands (v0.8)
- [x] Upgrade acquisition: parts are found in the world (wrecks, sheds, tarps), no money (v0.8)
- [x] Pause menu with settings: pixel look, tilt steering, volumes, tow home, start over (v0.9.1)
- [x] Detail setting (v0.9.7)
- [ ] More settings: render scale, control remapping

## Audio

- [ ] Sampled engine sounds to replace the procedural synth
- [ ] Ambient soundscapes per region and weather (wind, rain, insects, distant bells)
- [ ] Surface sounds: gravel, mud, water splashes

## Release and platforms

- [ ] Release signing key and a release (not debug) Android build
- [ ] Play Store setup (AAB build via Gradle, store listing)
- [ ] Testing across a range of Android phones (low-end Vulkan devices; consider a gl_compatibility fallback)
- [ ] Windows build: exported but never run; needs a test on a real Windows machine

## Open design questions

1. What is the game called? (Orsetto is the car.)
2. How are upgrades obtained: found in the world, bought, or both? Is there an economy?
3. One fixed season, or a slow cycle through the year?
4. Does the player ever leave the car on foot?
5. Save anywhere, or only in villages and workshops?

---

## Milestone 1: known issues and loose ends

- [ ] **Not yet run on a physical phone.** No profiling yet for frame rate, chunk streaming cost
      (about 3.5 ms per full-detail chunk on desktop; streaming is time-budgeted), touch button sizes
      or tilt direction.
- [ ] Engine and radio audio are synthesised per sample in GDScript. They are placeholders and may be
      heavy on low-end phones; replace them with sampled loops.
- [ ] The hamlet is sparse; houses that would touch the curving road are moved back or dropped.
- [ ] The monolith sits at the edge of the magredi, so the nearby ground is mostly fields.
- [ ] Part damage is switched off because it didn't feel good. It needs a redesign before
      switching it back on (`damage_enabled` in the tuning). Engine flooding was removed; deep
      water only slows a car without the snorkel.
- [ ] Junction patches are convex polygons. Kerb radii and give-way lines come later.
- [ ] Hairpins compressed at 1:10 can leave the upper leg's edge slightly raised over the lower one;
      they need retaining walls.
- [ ] Bridges are a single generic low-poly design. Where a road follows a gorge, the crossing
      becomes a long curved viaduct.
- [ ] Hills mapped as bare rock are drawn in the gravel colour; they need a rock material.
- [ ] Roads pushed out of riverbeds can end up closer to fields or woods than in reality.
- [ ] Crops are visual only: the car drives through the rows. Flattened tracks and a little drag
      would feel better.
- [ ] A few short steep spots (over 15%) remain at bridge ends, plus a handful of small (under 0.5 m)
      height steps where several gravel tracks meet.
- [ ] Ditches are carved on the 2 m height grid, so they read about 2–3 m wide rather than 1 m.
- [ ] Wind moves trees and crops (v0.9.4) but not yet dust or the camera.
- [ ] Orsetto's model is a placeholder built from boxes.
- [ ] Night readability needs a pass on a real screen; brightness depends a lot on the device.
- [ ] The old racing test track and lap AI remain only as a handling regression test
      (`scenes/test_track.tscn`); the drift mini-turbo and boost are switched off for Orsetto.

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
- [ ] Full OpenStreetMap import of roads and rivers, downscaled, then hand-authored on top
- [ ] Hand-tuning of the height compression (about 1:3–1:4) at key places: Carso edge, mountains
- [ ] Credits screen with OpenStreetMap / elevation data attribution

## Supernatural layer

- [ ] More monoliths across the map (Milestone 1 has one)
- [ ] Floating rocks above the Carso doline, with the link to the missing earth shown, never stated
- [ ] Sky islands (late-game places)
- [ ] Small wrongnesses: radio static near monoliths, roads ending in mid-air, a ghost car on empty straights
- [ ] "Strange" parts found near monoliths that let Orsetto reach floating rocks and sky islands

## Orsetto

- [ ] Final low-poly model: an unbranded '90s boxy city car lookalike (no real badges or names)
- [ ] Remaining upgrade slots and parts:
  - [ ] Tyres: road, studded (all-terrain is in Milestone 1)
  - [ ] Drivetrain: 4×4 kit, low-range gearbox
  - [ ] Suspension: long-travel (lift kit is in Milestone 1)
  - [ ] Lights: fog lamps (light bar is in Milestone 1)
  - [ ] Roof: rack, jerry cans, spare wheel, tent
  - [ ] Body: bull bar, skid plates, ballast (for the Bora)
  - [ ] Strange parts (see above)
- [ ] Field repairs using spare parts carried on the roof rack
- [ ] Tow hook and towing (needs multiplayer to be meaningful)
- [ ] Visual damage on the model (dents, broken lights, hanging bumper)

## Time and weather

- [ ] Full Bora: strong gusts on the Carso and coast, bent trees, flying dust (Milestone 1 has basic wind gusts)
- [ ] Summer thunderstorms: wet grip, rising rivers, gravel channels that change
- [ ] Snow in the mountains and on the high Carso; passes that close and open
- [ ] Seasons (open question: one fixed season or a cycle through the year)
- [ ] Things that only appear at night

## Diegetic storytelling

- [ ] Paper map in the glovebox that the player marks by hand
- [ ] Radio content: several local stations, weather reports, odd broadcasts that shift as you discover things
- [ ] World storytelling content: road signs, abandoned cars, notes, inscriptions
- [ ] Phone-readable screen-space version of the dashboard, styled like the dashboard

## Activities

- [ ] **Hide and seek**: one car hides in the fog, poplar rows or a village; the others hunt with headlights and the radio
- [ ] **Convoy**: get the group, or a broken-down Orsetto, from A to B with fuel and damage in play
- [ ] The strange ghost car that appears near monoliths
- [ ] Sharing saved route times and ghosts with friends
- [ ] Starting activities anywhere the group happens to be (multiplayer version)

## Multiplayer

- [ ] Up to 10 players in one shared world
- [ ] Host-based setup on Godot's high-level multiplayer (ENet; WebSocket/WebRTC if needed)
- [ ] Clients send `VehicleInput` bytes every tick (redundantly, last N inputs, unreliable channel)
- [ ] Host simulates and broadcasts `VehicleState` snapshots at 20–30 Hz
- [ ] Client-side prediction for the local car with soft correction (blend over ~100–200 ms)
- [ ] Snapshot interpolation for remote cars (~100 ms behind, optional extrapolation)
- [ ] Lobby / joining friends
- [ ] Syncing world state: weather, time of day, activities, towing

## Systems

- [ ] Saving and loading (open question: save anywhere, or only in villages and workshops)
- [ ] Upgrade acquisition and economy (open question: found, bought, or both)
- [ ] Settings menu: graphics quality, pixel shader on/off, controls, tilt steering, audio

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

## Current prototype: known issues and leftovers

- [ ] Tyre smoke puffs have a hard flat bottom where they cut into the ground (needs soft particles or a higher spawn point)
- [ ] Not yet tested on a physical Android phone: touch button sizes, frame rate
- [ ] Tilt steering direction may need flipping on some devices
- [ ] The procedural engine audio is generated per sample in GDScript and may be too heavy on low-end phones
- [ ] Racing-prototype pieces to retire or rethink for Orsetto: the oval test track, the lap-driving AI cars,
      and whether drift mini-turbo and boost fit an exploration game
- [ ] The handling is tuned as a racing car; Orsetto needs a lower-power, heavier-roll, more grounded profile

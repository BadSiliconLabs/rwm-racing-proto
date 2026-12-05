# Work log

Running log of autonomous work sessions, newest first.

## 2026-12-05: upgrades, saving, map editor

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

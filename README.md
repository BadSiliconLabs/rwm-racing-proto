# RWM Racing — Arcade Vehicle Controller Prototype

![Drift](screenshots/04_drift_lvl.png)

Third-person arcade car controller for **desktop (Linux/Windows/macOS) and Android**, built
with **Godot 4.5** (Jolt physics, mobile renderer). Everything — car, track, particles,
engine sound, touch UI — is generated in code, so there are no asset dependencies.

## Download

Android APK (arm64, debug-signed): see [Releases](../../releases/latest).

## Run it

1. Install Godot **4.5.x** (standard build, not .NET) from godotengine.org.
2. Open `project.godot` in the editor and press **F5**, or from a shell run `godot --path .`.

### Controls

| Action | Keyboard | Gamepad | Touch (Android) |
|---|---|---|---|
| Gas / Brake-Reverse | W / S (or ↑ / ↓) | RT / LT | GAS / BRAKE |
| Steer | A / D (or ← / →) | Left stick | Drag anywhere on left half (or TILT) |
| Drift | Space | RB / B | DRIFT |
| Boost | Shift | LB / Y | BOOST |
| Reset car | R | Back | RESET |
| Camera preset | C | R3 | — |
| Debug telemetry | F1 | | |
| Toggle touch UI (mouse emulates touch) | F2 | | |

**Drift → mini-turbo:** hold Drift while steering at speed. The car holds a slip angle and keeps
its speed. Steer into the drift to tighten the line, or against it to widen it. The sparks change
colour as the charge rises (blue → orange → purple). Release Drift to fire a mini-turbo whose
strength depends on the charge level. Drifting also refills the boost meter.

## Builds

`export_presets.cfg` has three presets: **Android** (arm64, APK without Gradle), **Linux** and **Windows**.

```sh
godot --headless --path . --export-debug Android   # -> build/android/rwm_racing_proto.apk
godot --headless --path . --export-debug Linux     # -> build/linux/rwm_racing_proto.x86_64
godot --headless --path . --export-debug Windows   # -> build/windows/rwm_racing_proto.exe
```

To export for Android you need:
- the Godot 4.5.x export templates (Editor → Manage Export Templates),
- the Android SDK (`platform-tools`, `build-tools;35.0.0`, `platforms;android-35`),
- JDK 17 or newer.

Set the SDK, JDK and debug keystore paths under Editor Settings → Export → Android. To install the
APK on a phone: `adb install -r build/android/rwm_racing_proto.apk`.
The mobile renderer needs a Vulkan-capable device; for very old phones, switch
`rendering_method.mobile` to `gl_compatibility`.

## Architecture

```
scripts/
  vehicle/
    vehicle_input.gd     VehicleInput  – one tick of driver intent (+ 4-byte net encoding)
    vehicle_state.gd     VehicleState  – full sim snapshot (for reconciliation / replays)
    vehicle_tuning.gd    VehicleTuning – every feel knob, as a Resource (.tres per car type)
    arcade_vehicle.gd    ArcadeVehicle – the simulation (RigidBody3D + raycast suspension)
    vehicle_visuals.gd   wheels, body lean, smoke, drift sparks, boost flame (cosmetic only)
  input/
    input_setup.gd       autoload, input map in code
    local_input_provider.gd  keyboard + gamepad + touch → VehicleInput
    ai_input_provider.gd     simple lap-driving AI → VehicleInput
  camera/chase_camera.gd   third-person camera (local only)
  audio/engine_audio.gd    procedural engine + tyre squeal
  ui/hud.gd, ui/touch_controls.gd
  world/test_track.gd      procedural banked circuit + infield playground
  game/game.gd             bootstrap; spawn_vehicle() is the single spawn seam
tests/                     headless feel/regression tests and a screenshot tour
```

### How the car works (`arcade_vehicle.gd`)
The car is **not** a tyre simulation. It uses a small set of rules, each tuned for feel:
- **Suspension:** 4 raycasts with spring/damper forces, set by frequency (Hz) and damping ratio, so
  the tuning doesn't depend on mass. Hits steeper than `max_drivable_slope_deg` are ignored, so a
  car can't climb walls.
- **Steering:** a yaw-rate controller. The target turn rate depends on speed (none when stopped,
  sharp at mid speed, calmer at top speed), and it is reached exponentially. This makes steering
  predictable on a keyboard and on a touch screen.
- **Grip:** removes sideways velocity at a fixed rate and *redirects* that momentum instead of
  scrubbing it, so cornering keeps your speed.
- **Drift:** kart-style. The *velocity vector* follows an arc, and the body holds a target slip
  angle against it. When the drift ends, grip eases back in, which gives the "catch".
- **Air:** the car self-levels in the air. Landing assist aligns it to the surface it's about to
  land on, and extra gravity keeps jumps punchy.
- **Recovery:** the car respawns upright automatically if it ends up on its roof or side. R
  respawns it manually.

Measured with the default tuning (`tests/feel_test.gd`): 0–100 km/h in 2.6 s, top speed about
150 km/h (about 200 with boost), a 25 m turning circle at 130 km/h, and a steady 34° drift that
keeps about 95% of its speed.

### Tuning
Select `Vehicle` in `scenes/vehicle.tscn` and edit the `tuning` resource in the Inspector, or save
variants as `.tres` files (truck, kart, …). F1 in-game shows live telemetry.
To replace the car art, put a mesh under `Visuals/BodyPivot` and move the `Wheel*` markers.

## Multiplayer readiness

The prototype is structured so networking can be added without touching the feel code:

1. **Input/sim separation.** `ArcadeVehicle` reads only `vehicle.input` and never the `Input`
   singleton. The local player, the AI and (later) the network all fill the same `VehicleInput`.
   `VehicleInput.to_bytes()` packs it into 4 bytes per tick.
2. **Snapshot state.** `get_state()` / `set_state()` cover the rigid body plus all controller state
   (boost, drift charge, timers), and each car has a `tick` counter.
3. **Cosmetics are separate.** Camera, visuals, audio and HUD only *read* telemetry, so remote cars
   render the same way from replicated state.
4. **One spawn seam.** `game.gd: spawn_vehicle(peer_id, slot, is_local)`. Spawn points come from
   `TestTrack.get_spawn_transform(slot)`.

Recommended next step: a **server-authoritative** model on Godot's high-level multiplayer
(ENet on desktop/LAN, WebSocket/WebRTC if needed):
- Clients send `VehicleInput` bytes every tick (redundantly, with the last N inputs, over unreliable channels).
- The server simulates every car and broadcasts `VehicleState` snapshots at 20–30 Hz.
- The local car uses client-side prediction. When a snapshot disagrees, correct it softly by
  blending the position and velocity error over about 100–200 ms rather than snapping. Jolt can't
  step a single body on its own, so full rollback isn't practical. Soft correction works well for
  arcade racing.
- Remote cars use snapshot interpolation about 100 ms behind, with optional extrapolation from velocity.

## Tests

```sh
godot --headless --path . -s res://tests/feel_test.gd     # handling metrics
godot --headless --path . -s res://tests/drive_test.gd    # scripted drive with AI cars
xvfb-run godot --path . -s res://tests/screenshot_tour.gd -- /tmp/shots [touch]
```

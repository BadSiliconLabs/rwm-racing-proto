## Arcade raycast-suspension car.
##
## Design rules (keep these when extending - they are what make multiplayer easy):
##  * The simulation reads ONLY `input` (a VehicleInput). Who fills it - the local
##    player, an AI, or the network - is not this script's business.
##  * All gameplay state lives in the RigidBody + a handful of fields that are
##    captured by get_state()/set_state(). No hidden timers elsewhere.
##  * Purely cosmetic stuff (wheel meshes, smoke, sound, camera) lives in other
##    nodes that only READ the telemetry exposed here, so remote cars can run
##    the exact same visuals from replicated state.
class_name ArcadeVehicle
extends RigidBody3D

signal landed(impact_speed: float)
signal impact(strength: float)
signal drift_started(direction: int)
signal drift_ended(boost_level: int)
signal boost_fired(level: int)
signal respawned
signal loadout_changed
signal part_damaged(part: String, amount: float)

@export var tuning: VehicleTuning
## Names of child Node3D markers placed at the top of each suspension strut.
## Names starting with "WheelF" are steered front wheels.
@export var wheel_marker_names := PackedStringArray(["WheelFL", "WheelFR", "WheelRL", "WheelRR"])

## Filled every physics tick by whoever controls this car.
var input := VehicleInput.new()
## What the car may ask about the world (surface, water, wind). Set by the level.
var world: WorldQuery = WorldQuery.new()
## Parts fitted; the effective `tuning` = loadout applied to `base_tuning`.
var loadout := VehicleLoadout.new()
var base_tuning: VehicleTuning

# --- per-wheel runtime data (read by VehicleVisuals) ---------------------------
class Wheel:
	var marker: Node3D
	var mount: Vector3          # local position of strut top
	var is_front: bool
	var is_left: bool
	var grounded := false
	var hit_distance := 0.0     # distance from mount to contact along -up (or max length)
	var compression := 0.0      # 0..1
	var contact_point := Vector3.ZERO
	var contact_normal := Vector3.UP
	var load := 0.0             # suspension force (N)
	var surface_override := -1  # set when the wheel is on an object that knows its surface (bridges)

var wheels: Array[Wheel] = []

# --- simulation state (snapshotted) -------------------------------------------
var tick: int = 0
var boost_amount: float = 0.35
var boost_timer: float = 0.0
var drift_dir: int = 0
var drift_charge: float = 0.0
var upside_down_time: float = 0.0
var spawn_transform := Transform3D.IDENTITY
var condition := VehicleCondition.new()
var lights_on := false
var sim_time: float = 0.0

# --- derived / smoothed values (recomputed from state, safe to not replicate) ---
var steer_smoothed: float = 0.0
var grip_current: float = 0.0
var grounded_count: int = 0
var forward_speed: float = 0.0
var lateral_speed: float = 0.0
var speed: float = 0.0
var ground_normal := Vector3.UP
var boost_active := false
var airborne_time: float = 0.0
var _prev_drift_held := false
var _pending_state: VehicleState = null
var _last_air_vertical_speed: float = 0.0
# surface / water telemetry
var current_surface: int = Surfaces.ASPHALT
var surface_rough: float = 0.0
var water_depth: float = 0.0
var limp := false
var flying := false          ## the floating stone is lifting the car this tick
## Another player's car in multiplayer: not simulated here, it follows the
## snapshots its owner sends (smoothly, ~0.1 s behind) as a kinematic body,
## so the local car still bumps into it.
var remote := false
var _snaps: Array = []       # [arrival time, PackedFloat32Array snapshot]
const SNAP_DELAY := 0.1


func _ready() -> void:
	if remote:
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		freeze = true
	if tuning == null:
		tuning = VehicleTuning.new()
	base_tuning = tuning
	tuning = loadout.apply(base_tuning)
	condition.fuel = tuning.fuel_capacity
	mass = tuning.mass
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = tuning.center_of_mass_offset
	can_sleep = false
	custom_integrator = false
	contact_monitor = true
	max_contacts_reported = 6
	continuous_cd = true
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp = 0.6
	if physics_material_override == null:
		var pm := PhysicsMaterial.new()
		pm.friction = 0.15      # scrape along walls instead of sticking
		pm.bounce = 0.1
		physics_material_override = pm
	grip_current = tuning.lateral_grip
	spawn_transform = global_transform
	for n in wheel_marker_names:
		var m := get_node_or_null(NodePath(n)) as Node3D
		if m == null:
			push_warning("ArcadeVehicle: missing wheel marker %s" % n)
			continue
		var w := Wheel.new()
		w.marker = m
		w.mount = m.position
		w.is_front = n.begins_with("WheelF")
		w.is_left = m.position.x < 0.0
		w.hit_distance = tuning.suspension_rest_length
		wheels.append(w)


# =============================================================================
# Simulation
# =============================================================================
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var dt := state.step
	tick += 1
	sim_time += dt
	if input.lights:
		lights_on = not lights_on

	if _pending_state != null:
		_apply_state_now(state, _pending_state)
		_pending_state = null

	if input.reset:
		_respawn(state, _upright_here(state.transform))
		return
	if state.transform.origin.y < -40.0:
		_respawn(state, spawn_transform)
		return

	var t := tuning
	var xf := state.transform
	var up := xf.basis.y
	var fwd := -xf.basis.z
	var lv := state.linear_velocity
	var av := state.angular_velocity
	var com_global := xf.origin + state.center_of_mass

	# --- smoothed steering (lets keyboard feel analog, gamepads stay crisp) ---
	var steer_target := clampf(input.steer, -1.0, 1.0)
	var steer_rate := t.steer_smoothing if absf(steer_target) > absf(steer_smoothed) else t.steer_return_smoothing
	steer_smoothed = move_toward(steer_smoothed, steer_target, steer_rate * dt)
	var steer_eff := clampf(steer_smoothed + condition.steer_pull(), -1.0, 1.0)

	# --- suspension ---------------------------------------------------------
	var space := state.get_space_state()
	var ray_len := t.suspension_rest_length + t.wheel_radius
	var wheel_mass := mass / maxf(1.0, float(wheels.size()))
	var omega := TAU * t.suspension_frequency
	var k := wheel_mass * omega * omega * lerpf(0.65, 1.0, condition.part("suspension"))
	var c := wheel_mass * 2.0 * t.suspension_damping * omega
	var max_force := wheel_mass * 9.81 * t.max_suspension_force_mult * 2.0
	var min_normal_y := cos(deg_to_rad(t.max_drivable_slope_deg))
	grounded_count = 0
	var normal_sum := Vector3.ZERO
	for w in wheels:
		var origin := xf * w.mount
		var q := PhysicsRayQueryParameters3D.create(origin, origin - up * ray_len, collision_mask, [get_rid()])
		var hit := space.intersect_ray(q)
		# Walls/kerbs are handled by the body collider; wheels only drive on floors.
		# (Relative to the car's own up so steep banks still work when already on them.)
		if not hit.is_empty() and (hit.normal as Vector3).dot(up) < min_normal_y:
			hit = {}
		if hit.is_empty():
			w.grounded = false
			w.hit_distance = t.suspension_rest_length
			w.compression = 0.0
			w.load = 0.0
			continue
		var dist: float = (hit.position - origin).length()
		var comp := ray_len - dist              # metres of spring compression
		var point_vel := lv + av.cross(origin - com_global)
		var comp_vel := -point_vel.dot(up)       # >0 while compressing
		var f := clampf(k * comp + c * comp_vel, 0.0, max_force)
		state.apply_force(up * f, origin - xf.origin)
		w.grounded = true
		w.hit_distance = dist - t.wheel_radius
		w.compression = clampf(comp / t.suspension_rest_length, 0.0, 1.0)
		w.contact_point = hit.position
		w.contact_normal = hit.normal
		w.load = f
		var col: Object = hit.get("collider")
		w.surface_override = int(col.get_meta("surface_id", -1)) if col != null else -1
		normal_sum += hit.normal
		grounded_count += 1

	var g_frac := float(grounded_count) / maxf(1.0, float(wheels.size()))
	ground_normal = normal_sum.normalized() if grounded_count > 0 else Vector3.UP

	# --- surface & water under the wheels -------------------------------------
	var s_grip := 0.0
	var s_drag := 0.0
	var s_accel := 0.0
	var s_rough := 0.0
	var contact_y := 0.0
	var counts := {}
	for w in wheels:
		if not w.grounded:
			continue
		var sid := w.surface_override if w.surface_override >= 0 else world.surface_at(w.contact_point.x, w.contact_point.z)
		counts[sid] = counts.get(sid, 0) + 1
		var sp := Surfaces.get_params(sid)
		var g: float = sp.grip
		var d: float = sp.drag
		var acc: float = sp.accel
		if sp.offroad:
			g = lerpf(g, 1.0, t.offroad_grip_blend)
			d *= t.offroad_drag_mult
			acc = lerpf(acc, 1.0, t.offroad_accel_blend)
		else:
			g *= t.onroad_grip_mult
		d *= lerpf(1.0, t.rough_drag_mult, clampf(sp.rough, 0.0, 1.0))
		s_grip += g
		s_drag += d + world.crop_drag_at(w.contact_point.x, w.contact_point.z) * t.crop_drag_mult
		s_accel += acc
		s_rough += sp.rough
		contact_y += w.contact_point.y
	if grounded_count > 0:
		var inv := 1.0 / grounded_count
		s_grip *= inv
		s_drag *= inv
		s_accel *= inv
		s_rough *= inv
		contact_y *= inv
		var best := -1
		for sid in counts:
			if best < 0 or counts[sid] > counts[best]:
				best = sid
		current_surface = best
	else:
		s_grip = 1.0
		s_accel = 1.0
		contact_y = xf.origin.y - 0.6
	s_grip *= condition.tyre_grip()
	surface_rough = s_rough
	var wl := world.water_level_at(xf.origin.x, xf.origin.z)
	water_depth = maxf(0.0, wl - contact_y) if wl > -1.0e9 else 0.0

	# Directions projected on the ground plane (or world plane in the air).
	var n := ground_normal if grounded_count > 0 else up
	var fwd_g := (fwd - n * fwd.dot(n)).normalized()
	var right_g := fwd_g.cross(n).normalized()
	forward_speed = lv.dot(fwd_g)
	lateral_speed = lv.dot(right_g)
	speed = lv.length()

	# Landing detection.
	if grounded_count > 0:
		if airborne_time > 0.25:
			var vs := absf(_last_air_vertical_speed)
			landed.emit(vs)
			if vs > t.landing_damage_threshold:
				var over := vs - t.landing_damage_threshold
				_damage_part("suspension", minf(over * 0.035, 0.3) * t.landing_damage_mult)
				_damage_part("tyres", minf(over * 0.01, 0.1) * t.landing_damage_mult)
		airborne_time = 0.0
	else:
		airborne_time += dt
		_last_air_vertical_speed = lv.y

	# --- extra gravity (snappier jumps) -------------------------------------
	lv += Vector3.DOWN * (t.extra_gravity + (t.air_extra_gravity if grounded_count == 0 else 0.0)) * dt

	# --- drift state machine -------------------------------------------------
	var drift_held := input.drift
	var grounded := grounded_count >= 2
	if drift_dir == 0:
		if drift_held and grounded and absf(steer_target) > 0.3 and forward_speed > t.drift_min_speed:
			drift_dir = 1 if steer_target > 0.0 else -1
			drift_charge = 0.0
			drift_started.emit(drift_dir)
			# small hop-free "kick" to break traction immediately
			lv += right_g * -float(drift_dir) * 1.2
	else:
		if not drift_held or forward_speed < t.drift_min_speed * 0.6:
			_end_drift()
		else:
			var inward := clampf(steer_smoothed * float(drift_dir), -1.0, 1.0) * 0.5 + 0.5
			if grounded:
				drift_charge += t.drift_charge_rate * dt * (0.4 + 0.8 * inward)
				boost_amount = minf(1.0, boost_amount + t.drift_boost_meter_gain * dt)
	_prev_drift_held = drift_held

	# --- boost ----------------------------------------------------------------
	boost_timer = maxf(0.0, boost_timer - dt)
	var using_meter := input.boost and boost_amount > 0.0 and t.boost_enabled
	if using_meter:
		boost_amount = maxf(0.0, boost_amount - t.boost_consumption * dt)
	else:
		boost_amount = minf(1.0, boost_amount + t.boost_regen * dt)
	boost_active = using_meter or boost_timer > 0.0

	# --- engine: fuel, heat, flooding, limp mode -------------------------------
	var throttle := clampf(input.throttle, 0.0, 1.0)
	if condition.fuel > 0.0:
		condition.fuel = maxf(0.0, condition.fuel - (t.fuel_idle_rate + t.fuel_throttle_rate * throttle) * dt)
	var heat_target := 82.0 + 30.0 * throttle * (1.0 - condition.part("radiator")) + 8.0 * throttle
	var heat_rate := 0.08 if heat_target > condition.engine_temp else 0.05
	condition.engine_temp = lerpf(condition.engine_temp, heat_target, 1.0 - exp(-heat_rate * dt))
	if condition.is_overheating():
		_damage_part("engine", 0.004 * dt)
	if grounded_count > 0 and surface_rough > 0.3 and speed > 14.0:
		var wear := (surface_rough - 0.3) * (speed - 14.0) * 0.00012 * t.rough_damage_mult * dt
		_damage_part("tyres", wear)
		_damage_part("suspension", wear * 0.5)
	condition.odometer += speed * dt / 1000.0
	limp = condition.is_limp()

	# --- longitudinal drive ---------------------------------------------------
	if grounded_count > 0:
		var top := t.max_speed + (t.boost_max_speed_bonus if boost_active else 0.0)
		var accel := t.acceleration * s_accel * condition.power_multiplier()
		# deeper than the air intake: the engine struggles (no damage, just slow)
		if water_depth > t.flood_depth:
			accel *= 0.55
		if limp:
			top = minf(top, t.limp_max_speed)
			accel = minf(accel, t.limp_acceleration)
		var a := 0.0
		var brake := clampf(input.brake, 0.0, 1.0)
		if throttle > 0.0 and forward_speed < top:
			var r := clampf(maxf(forward_speed, 0.0) / top, 0.0, 1.0)
			a += accel * throttle * (1.0 - pow(r, t.accel_curve_exp))
			# 4x4 / low range: give back part of what the slope takes away
			if t.slope_assist > 0.0 and fwd_g.y > 0.0 and not limp:
				a += (9.8 + t.extra_gravity) * fwd_g.y * t.slope_assist * throttle * 0.5
			if forward_speed < 0.0:   # pressing gas while rolling backwards = brake
				a += t.brake_deceleration * throttle
		if brake > 0.0:
			if forward_speed > 0.5:
				a -= t.brake_deceleration * brake
			elif forward_speed > -t.reverse_max_speed:
				a -= t.reverse_acceleration * brake
		# rolling resistance (surface + water) and coasting
		var resist := s_drag
		if throttle <= 0.01 and brake <= 0.01:
			resist += t.coast_deceleration
		a -= signf(forward_speed) * minf(resist, absf(forward_speed) / dt)
		if limp and forward_speed > top:
			a -= 3.0
		if drift_dir != 0:
			a *= t.drift_speed_keep
		elif drift_held and absf(forward_speed) > 1.0:
			# handbrake without a drift = scrub speed
			a -= signf(forward_speed) * 10.0
		var drive_dir := fwd_g
		if drift_dir != 0:
			# push along the path, not the (angled) nose, so the drift line stays clean
			var pv := lv - n * lv.dot(n)
			if pv.length() > 1.0:
				drive_dir = pv.normalized()
		lv += drive_dir * a * dt * g_frac
		# water: drag grows with speed and depth, so the car wades instead of sticking
		if water_depth > 0.02:
			var planar_w := lv - n * lv.dot(n)
			lv -= planar_w * (1.0 - exp(-water_depth * t.water_drag * dt))
		# downforce keeps the car glued in banks / over crests
		lv -= n * t.downforce * speed * speed * dt * g_frac

	if boost_active:
		var boost_dir := fwd_g if grounded_count > 0 else fwd
		var top_b := t.max_speed + t.boost_max_speed_bonus
		if forward_speed < top_b:
			lv += boost_dir * t.boost_acceleration * dt

	# wind gusts (stronger when airborne, nothing in the water)
	var wind := world.wind_at(xf.origin, sim_time)
	if wind != Vector3.ZERO:
		lv += wind * t.wind_exposure * (1.6 if grounded_count == 0 else 1.0) * dt

	# quadratic air drag
	lv -= lv * lv.length() * t.air_drag * dt

	# --- lateral grip ---------------------------------------------------------
	var grip_target := t.lateral_grip * s_grip
	if drift_dir != 0:
		grip_target = t.drift_lateral_grip
	elif grounded_count == 0:
		grip_target = t.air_lateral_grip
	# ease grip back in after a drift (the "catch")
	var grip_ease := 6.0 if grip_target > grip_current else 30.0
	grip_current = lerpf(grip_current, grip_target, 1.0 - exp(-grip_ease * dt))
	if grounded_count > 0 and drift_dir == 0:
		var planar := lv - n * lv.dot(n)
		var planar_speed := planar.length()
		var lat := planar.dot(right_g)
		var removed := lat * (1.0 - exp(-grip_current * dt)) * g_frac
		var new_planar := planar - right_g * removed
		# Redirect instead of scrubbing: keep most of the speed when the car is
		# mostly going forward (arcade cornering), but not when shoved sideways.
		var fwd_ratio := clampf(absf(planar.dot(fwd_g)) / maxf(planar_speed, 0.001), 0.0, 1.0)
		var keep := 0.9 * fwd_ratio
		if new_planar.length() > 0.001:
			new_planar = new_planar.normalized() * lerpf(new_planar.length(), planar_speed, keep)
		lv = lv - planar + new_planar

	# --- yaw (steering) ---------------------------------------------------------
	if grounded_count > 0:
		var desired_yaw := 0.0                    # +Y rotation turns LEFT in Godot
		var response := t.yaw_response
		if drift_dir != 0:
			# Kart-style drift: steer the velocity vector directly along an arc,
			# and hold the body at a slip angle relative to it.
			var into := steer_smoothed * float(drift_dir)          # -1 = counter-steer, +1 = tighten
			var path_turn := float(drift_dir) * (t.drift_turn_base + t.drift_turn_steer * into)
			var planar := lv - n * lv.dot(n)
			var rotated := planar.rotated(n, -path_turn * dt * g_frac)
			lv += rotated - planar
			var path_dir := rotated.normalized() if rotated.length() > 0.5 else fwd_g
			var slip_target := float(drift_dir) * (t.drift_slip_angle + t.drift_slip_steer * into)
			var slip_now := -path_dir.signed_angle_to(fwd_g, n)  # +ve = nose pointing right of path
			desired_yaw = -path_turn - (slip_target - slip_now) * t.drift_angle_response
			response = 20.0
		else:
			var s := absf(forward_speed)
			var low := clampf(s / t.steer_full_speed, 0.0, 1.0)
			var hi := clampf(s / t.max_speed, 0.0, 1.0)
			var rate := lerpf(t.max_yaw_rate, t.high_speed_yaw_rate, hi) * low * lerpf(1.0, s_grip, 0.5)
			desired_yaw = -steer_eff * rate * (1.0 if forward_speed >= -0.5 else -1.0)
		var current_yaw := av.dot(n)
		av += n * (desired_yaw - current_yaw) * (1.0 - exp(-response * dt)) * g_frac
		# roll damping: keeps the car flat in hard corners (no tipping over)
		av -= fwd * av.dot(fwd) * (1.0 - exp(-4.0 * dt)) * g_frac
	else:
		# --- air control ---------------------------------------------------
		var right := xf.basis.x
		av += right * (input.brake - input.throttle) * t.air_pitch_control * dt
		av += up * -steer_smoothed * t.air_yaw_control * dt
		# Landing assist: level out to the surface we're about to land on.
		var target_up := Vector3.UP
		var down_q := PhysicsRayQueryParameters3D.create(xf.origin, xf.origin + (Vector3.DOWN + lv * 0.02).normalized() * t.landing_assist_distance, collision_mask, [get_rid()])
		var down_hit := space.intersect_ray(down_q)
		if not down_hit.is_empty() and (down_hit.normal as Vector3).y > 0.5:
			target_up = down_hit.normal
		var align_axis := up.cross(target_up)
		av += align_axis * t.air_self_right * dt
		av *= exp(-t.air_angular_damping * dt)

	# --- flight (the floating stone) --------------------------------------------
	flying = false
	if t.flight_power > 0.0 and condition.fuel > 0.0:
		var g_total := 9.8 + t.extra_gravity + (t.air_extra_gravity if grounded_count == 0 else 0.0)
		if input.fly:
			flying = true
			var alt := INF
			var aq := PhysicsRayQueryParameters3D.create(xf.origin, xf.origin + Vector3.DOWN * (t.flight_ceiling + 20.0), collision_mask, [get_rid()])
			var ah := space.intersect_ray(aq)
			if not ah.is_empty():
				alt = xf.origin.y - (ah.position as Vector3).y
			var target_vy := t.flight_climb if alt < t.flight_ceiling else 0.0
			lv.y += g_total * dt                     # weightless...
			lv.y = move_toward(lv.y, target_vy, 9.0 * dt)   # ...then rise to the climb rate
			condition.fuel = maxf(0.0, condition.fuel - 0.02 * dt)
		elif grounded_count == 0 and lv.y < 0.0:
			# let go: the stone still holds most of the weight, a slow glide down
			lv.y += g_total * 0.7 * dt
			lv.y = maxf(lv.y, -5.0)
		if grounded_count == 0 and (flying or lv.y > -5.5):
			# in the air it handles like a slow, steady plane
			var f2 := Vector3(fwd.x, 0.0, fwd.z).normalized()
			var r2 := f2.cross(Vector3.UP)
			var flat_v := Vector3(lv.x, 0.0, lv.z)
			var throttle_air := clampf(input.throttle, 0.0, 1.0)
			if throttle_air > 0.0 and flat_v.dot(f2) < t.max_speed * 0.75:
				lv += f2 * t.acceleration * 0.55 * throttle_air * dt
			if input.brake > 0.0:
				lv -= flat_v * (1.0 - exp(-1.5 * input.brake * dt))
			elif flying and throttle_air <= 0.0:
				lv -= flat_v * (1.0 - exp(-0.9 * dt))      # hovering holds its place (the wind can't carry it off)
			lv -= r2 * flat_v.dot(r2) * (1.0 - exp(-2.5 * dt))   # no sideways drifting
			av.y = lerpf(av.y, -steer_smoothed * 1.4, 1.0 - exp(-4.0 * dt))
			var tilt := up.cross(Vector3.UP)                      # keep level
			av += tilt * 6.0 * dt
			av.x *= exp(-4.0 * dt)
			av.z *= exp(-4.0 * dt)

	# --- impacts (camera shake / sfx hooks) ------------------------------------
	var impulse_sum := 0.0
	for i in state.get_contact_count():
		impulse_sum += state.get_contact_impulse(i).length()
	if impulse_sum > 0.0:
		var dv := impulse_sum / mass
		if dv > 2.0:
			impact.emit(dv)
		if dv > t.impact_damage_threshold:
			var dmg := (dv - t.impact_damage_threshold) * 0.03 * t.impact_damage_mult
			# where did we hit? front hits break the radiator and lights
			var cp := state.get_contact_local_position(0)
			var local_z := (xf.affine_inverse() * cp).z
			if local_z < -0.8:
				_damage_part("radiator", dmg * 1.2)
				_damage_part("lights", dmg * 1.5)
				_damage_part("engine", dmg * 0.4)
			_damage_part("suspension", dmg * 0.6)

	# --- auto recovery ----------------------------------------------------------
	if up.dot(Vector3.UP) < 0.35 and (speed < 4.0 or grounded_count == 0):
		upside_down_time += dt
		if upside_down_time > t.auto_reset_after:
			_respawn(state, _upright_here(xf))
			return
	else:
		upside_down_time = 0.0

	state.linear_velocity = lv
	state.angular_velocity = av


func _end_drift() -> void:
	var level := 0
	for i in tuning.drift_boost_levels.size():
		if drift_charge >= tuning.drift_boost_levels[i]:
			level = i + 1
	if level > 0:
		boost_timer = maxf(boost_timer, tuning.drift_boost_times[level - 1])
		boost_fired.emit(level)
	drift_ended.emit(level)
	drift_dir = 0
	drift_charge = 0.0


func _damage_part(part_name: String, amount: float) -> void:
	if amount <= 0.0 or not tuning.damage_enabled:
		return
	condition.damage(part_name, amount)
	if amount > 0.02:
		part_damaged.emit(part_name, amount)


## Fit/remove parts. Rebuilds the effective tuning (physics picks it up next tick).
func set_loadout(id: String, on: bool) -> void:
	loadout.set_fitted(id, on)
	_refresh_tuning()


## Replace the whole loadout (slot -> part id, see VehicleLoadout.to_dict).
func set_loadout_dict(d: Dictionary) -> void:
	loadout.from_dict(d)
	_refresh_tuning()


func _refresh_tuning() -> void:
	tuning = loadout.apply(base_tuning)
	mass = tuning.mass
	center_of_mass = tuning.center_of_mass_offset
	condition.fuel = minf(condition.fuel, tuning.fuel_capacity)
	loadout_changed.emit()


## Workshop / petrol station services.
func repair_all() -> void:
	condition.repair_all()


func refuel(litres: float) -> void:
	condition.fuel = minf(tuning.fuel_capacity, condition.fuel + litres)


func _upright_here(xf: Transform3D) -> Transform3D:
	var f := -xf.basis.z
	f.y = 0.0
	if f.length() < 0.01:
		f = Vector3.FORWARD
	var b := Basis.looking_at(f.normalized(), Vector3.UP)
	return Transform3D(b, xf.origin + Vector3.UP * 1.5)


func _respawn(state: PhysicsDirectBodyState3D, xf: Transform3D) -> void:
	state.transform = xf
	state.linear_velocity = Vector3.ZERO
	state.angular_velocity = Vector3.ZERO
	drift_dir = 0
	drift_charge = 0.0
	boost_timer = 0.0
	upside_down_time = 0.0
	steer_smoothed = 0.0
	reset_physics_interpolation()
	respawned.emit()


# =============================================================================
# Telemetry helpers (read-only, for HUD / visuals / audio)
# =============================================================================
func get_speed_kmh() -> float:
	return absf(forward_speed) * 3.6

func is_drifting() -> bool:
	return drift_dir != 0

func get_drift_level() -> int:
	var level := 0
	for i in tuning.drift_boost_levels.size():
		if drift_charge >= tuning.drift_boost_levels[i]:
			level = i + 1
	return level


# =============================================================================
# Networking hooks
# =============================================================================
func get_state() -> VehicleState:
	var s := VehicleState.new()
	s.tick = tick
	s.transform = global_transform
	s.linear_velocity = linear_velocity
	s.angular_velocity = angular_velocity
	s.boost_amount = boost_amount
	s.boost_timer = boost_timer
	s.drift_dir = drift_dir
	s.drift_charge = drift_charge
	s.upside_down_time = upside_down_time
	s.lights_on = lights_on
	s.condition = condition.to_dict()
	s.loadout = loadout.to_dict()
	return s


## Applied at the start of the next physics step (safe to call any time).
func set_state(s: VehicleState) -> void:
	_pending_state = s


func _apply_state_now(state: PhysicsDirectBodyState3D, s: VehicleState) -> void:
	state.transform = s.transform
	state.linear_velocity = s.linear_velocity
	state.angular_velocity = s.angular_velocity
	tick = s.tick
	boost_amount = s.boost_amount
	boost_timer = s.boost_timer
	drift_dir = s.drift_dir
	drift_charge = s.drift_charge
	upside_down_time = s.upside_down_time
	lights_on = s.lights_on
	if not s.condition.is_empty():
		condition = VehicleCondition.from_dict(s.condition)
	if not s.loadout.is_empty() and s.loadout != loadout.to_dict():
		loadout.from_dict(s.loadout)
		_refresh_tuning.call_deferred()



# =============================================================================
# Network snapshots
# =============================================================================
## This car's state as a small packet: position, rotation, velocity, steering
## and a few flags (lights, flying, boost, drift direction).
func make_snapshot() -> PackedByteArray:
	var xf := global_transform
	var q := xf.basis.get_rotation_quaternion()
	var v := linear_velocity
	var flags := int(lights_on) | (int(flying) << 1) | (int(boost_active) << 2) | ((drift_dir + 1) << 3)
	return PackedFloat32Array([xf.origin.x, xf.origin.y, xf.origin.z, q.x, q.y, q.z, q.w, v.x, v.y, v.z,
		steer_smoothed, forward_speed, float(flags)]).to_byte_array()


func push_snapshot(bytes: PackedByteArray) -> void:
	var f := bytes.to_float32_array()
	if f.size() < 13:
		return
	_snaps.append([Time.get_ticks_msec() / 1000.0, f])
	if _snaps.size() > 30:
		_snaps.pop_front()


func _physics_process(_dt: float) -> void:
	if not remote or _snaps.is_empty():
		return
	var t := Time.get_ticks_msec() / 1000.0 - SNAP_DELAY
	var a: Array = _snaps[0]
	var b: Array = _snaps[0]
	for i in range(_snaps.size() - 1):
		if _snaps[i][0] <= t and _snaps[i + 1][0] >= t:
			a = _snaps[i]
			b = _snaps[i + 1]
			break
		if _snaps[i + 1][0] < t:
			a = _snaps[i + 1]
			b = _snaps[i + 1]
	var fa: PackedFloat32Array = a[1]
	var fb: PackedFloat32Array = b[1]
	var u := 0.0
	if b[0] > a[0]:
		u = clampf((t - float(a[0])) / (float(b[0]) - float(a[0])), 0.0, 1.0)
	var pa := Vector3(fa[0], fa[1], fa[2])
	var pb := Vector3(fb[0], fb[1], fb[2])
	var pos := pa.lerp(pb, u)
	if a == b:
		# no newer snapshot yet: carry on with the last velocity for a moment
		pos += Vector3(fb[7], fb[8], fb[9]) * clampf(t - float(b[0]), 0.0, 0.25)
	var qa := Quaternion(fa[3], fa[4], fa[5], fa[6])
	var qb := Quaternion(fb[3], fb[4], fb[5], fb[6])
	global_transform = Transform3D(Basis(qa.slerp(qb, u)), pos)
	linear_velocity = Vector3(fb[7], fb[8], fb[9])
	steer_smoothed = lerpf(fa[10], fb[10], u)
	forward_speed = lerpf(fa[11], fb[11], u)
	speed = linear_velocity.length()
	var flags := int(fb[12])
	lights_on = (flags & 1) != 0
	flying = (flags & 2) != 0
	boost_active = (flags & 4) != 0
	drift_dir = ((flags >> 3) & 3) - 1
	grounded_count = 0 if flying else 4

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

@export var tuning: VehicleTuning
## Names of child Node3D markers placed at the top of each suspension strut.
## Names starting with "WheelF" are steered front wheels.
@export var wheel_marker_names := PackedStringArray(["WheelFL", "WheelFR", "WheelRL", "WheelRR"])

## Filled every physics tick by whoever controls this car.
var input := VehicleInput.new()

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

var wheels: Array[Wheel] = []

# --- simulation state (snapshotted) -------------------------------------------
var tick: int = 0
var boost_amount: float = 0.35
var boost_timer: float = 0.0
var drift_dir: int = 0
var drift_charge: float = 0.0
var upside_down_time: float = 0.0
var spawn_transform := Transform3D.IDENTITY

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


func _ready() -> void:
	if tuning == null:
		tuning = VehicleTuning.new()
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

	# --- suspension ---------------------------------------------------------
	var space := state.get_space_state()
	var ray_len := t.suspension_rest_length + t.wheel_radius
	var wheel_mass := mass / maxf(1.0, float(wheels.size()))
	var omega := TAU * t.suspension_frequency
	var k := wheel_mass * omega * omega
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
		normal_sum += hit.normal
		grounded_count += 1

	var g_frac := float(grounded_count) / maxf(1.0, float(wheels.size()))
	ground_normal = normal_sum.normalized() if grounded_count > 0 else Vector3.UP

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
			landed.emit(absf(_last_air_vertical_speed))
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
	var using_meter := input.boost and boost_amount > 0.0
	if using_meter:
		boost_amount = maxf(0.0, boost_amount - t.boost_consumption * dt)
	else:
		boost_amount = minf(1.0, boost_amount + t.boost_regen * dt)
	boost_active = using_meter or boost_timer > 0.0

	# --- longitudinal drive ---------------------------------------------------
	if grounded_count > 0:
		var top := t.max_speed + (t.boost_max_speed_bonus if boost_active else 0.0)
		var a := 0.0
		var throttle := clampf(input.throttle, 0.0, 1.0)
		var brake := clampf(input.brake, 0.0, 1.0)
		if throttle > 0.0 and forward_speed < top:
			var r := clampf(maxf(forward_speed, 0.0) / top, 0.0, 1.0)
			a += t.acceleration * throttle * (1.0 - pow(r, t.accel_curve_exp))
			if forward_speed < 0.0:   # pressing gas while rolling backwards = brake
				a += t.brake_deceleration * throttle
		if brake > 0.0:
			if forward_speed > 0.5:
				a -= t.brake_deceleration * brake
			elif forward_speed > -t.reverse_max_speed:
				a -= t.reverse_acceleration * brake
		if throttle <= 0.01 and brake <= 0.01:
			a -= signf(forward_speed) * minf(t.coast_deceleration, absf(forward_speed) / dt)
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
		# downforce keeps the car glued in banks / over crests
		lv -= n * t.downforce * speed * speed * dt * g_frac

	if boost_active:
		var boost_dir := fwd_g if grounded_count > 0 else fwd
		var top_b := t.max_speed + t.boost_max_speed_bonus
		if forward_speed < top_b:
			lv += boost_dir * t.boost_acceleration * dt

	# quadratic air drag
	lv -= lv * lv.length() * t.air_drag * dt

	# --- lateral grip ---------------------------------------------------------
	var grip_target := t.lateral_grip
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
			var rate := lerpf(t.max_yaw_rate, t.high_speed_yaw_rate, hi) * low
			desired_yaw = -steer_smoothed * rate * (1.0 if forward_speed >= -0.5 else -1.0)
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

	# --- impacts (camera shake / sfx hooks) ------------------------------------
	var impulse_sum := 0.0
	for i in state.get_contact_count():
		impulse_sum += state.get_contact_impulse(i).length()
	if impulse_sum > 0.0:
		var dv := impulse_sum / mass
		if dv > 2.0:
			impact.emit(dv)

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

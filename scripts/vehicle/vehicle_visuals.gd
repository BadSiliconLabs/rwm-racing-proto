## Cosmetic layer for ArcadeVehicle: wheels, body lean, smoke, drift sparks,
## boost flame. Reads telemetry only, so it works identically for remote cars.
## If you drop an artist mesh under "BodyPivot", the placeholder isn't built.
class_name VehicleVisuals
extends Node3D

@export var body_color := Color(0.95, 0.35, 0.1)
@export var max_visual_steer := 0.55
@export var roll_per_g := 0.07           ## radians of body roll per g of lateral accel
@export var pitch_per_g := 0.05
@export var lean_stiffness := 140.0
@export var lean_damping := 13.0

const DRIFT_LEVEL_COLORS := [Color(1, 1, 1), Color(0.3, 0.7, 1.0), Color(1.0, 0.55, 0.1), Color(0.85, 0.3, 1.0)]

var vehicle: ArcadeVehicle
var _body_pivot: Node3D
var _wheel_nodes: Array[Node3D] = []     # pivot (steer) nodes
var _wheel_spin: Array[Node3D] = []
var _spin_angle := 0.0
var _prev_vel := Vector3.ZERO
var _roll := 0.0
var _roll_v := 0.0
var _pitch := 0.0
var _pitch_v := 0.0
var _smoke: Array[CPUParticles3D] = []
var _sparks: Array[CPUParticles3D] = []
var _flames: Array[MeshInstance3D] = []
var _spark_mat: StandardMaterial3D
var _wheel_parts: Array[Node] = []      # everything _build_wheels created (for rebuilds)


func _ready() -> void:
	vehicle = get_parent() as ArcadeVehicle
	assert(vehicle != null, "VehicleVisuals must be a child of ArcadeVehicle")
	_body_pivot = get_node_or_null("BodyPivot")
	if _body_pivot == null:
		_body_pivot = Node3D.new()
		_body_pivot.name = "BodyPivot"
		add_child(_body_pivot)
		_build_placeholder_body()
	# wheels must be created after the vehicle collected its markers
	_build_wheels.call_deferred()
	vehicle.boost_fired.connect(_on_boost_fired)
	vehicle.loadout_changed.connect(_on_loadout_changed)


func _on_loadout_changed() -> void:
	rebuild_wheels()


func rebuild_wheels() -> void:
	for n in _wheel_parts:
		n.queue_free()
	_wheel_parts.clear()
	_wheel_nodes.clear()
	_wheel_spin.clear()
	_smoke.clear()
	_sparks.clear()
	_build_wheels()


## Override to build tyre meshes for a specific car. Returns the node that spins.
func _make_tyre(spin: Node3D, radius: float, tire_mat: Material, rim_mat: Material) -> void:
	var tire := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = 0.32
	cm.radial_segments = 16
	tire.mesh = cm
	tire.material_override = tire_mat
	tire.rotation = Vector3(0, 0, PI * 0.5)
	spin.add_child(tire)
	var rim := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.34, radius * 1.3, 0.12)
	rim.mesh = bm
	rim.material_override = rim_mat
	spin.add_child(rim)


func set_color(c: Color) -> void:
	body_color = c
	var mi := _body_pivot.get_node_or_null("Chassis") as MeshInstance3D
	if mi:
		(mi.material_override as StandardMaterial3D).albedo_color = c


# -----------------------------------------------------------------------------
func _mat(c: Color, metallic := 0.0, rough := 0.6, emissive := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metallic
	m.roughness = rough
	if emissive:
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = 2.0
	return m


func _box(parent: Node3D, n: String, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = n
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _build_placeholder_body() -> void:
	_box(_body_pivot, "Chassis", Vector3(1.75, 0.45, 3.9), Vector3(0, 0.12, 0), _mat(body_color, 0.3, 0.35))
	_box(_body_pivot, "Cabin", Vector3(1.45, 0.42, 1.9), Vector3(0, 0.55, 0.25), _mat(Color(0.08, 0.1, 0.14), 0.2, 0.15))
	_box(_body_pivot, "Spoiler", Vector3(1.7, 0.08, 0.35), Vector3(0, 0.62, 1.75), _mat(Color(0.1, 0.1, 0.1)))
	_box(_body_pivot, "SpoilerL", Vector3(0.08, 0.3, 0.25), Vector3(-0.6, 0.45, 1.75), _mat(Color(0.1, 0.1, 0.1)))
	_box(_body_pivot, "SpoilerR", Vector3(0.08, 0.3, 0.25), Vector3(0.6, 0.45, 1.75), _mat(Color(0.1, 0.1, 0.1)))
	_box(_body_pivot, "HeadL", Vector3(0.4, 0.12, 0.05), Vector3(-0.55, 0.2, -1.96), _mat(Color(1, 0.95, 0.8), 0, 0.5, true))
	_box(_body_pivot, "HeadR", Vector3(0.4, 0.12, 0.05), Vector3(0.55, 0.2, -1.96), _mat(Color(1, 0.95, 0.8), 0, 0.5, true))
	_box(_body_pivot, "TailL", Vector3(0.45, 0.1, 0.05), Vector3(-0.55, 0.22, 1.96), _mat(Color(1, 0.1, 0.1), 0, 0.5, true))
	_box(_body_pivot, "TailR", Vector3(0.45, 0.1, 0.05), Vector3(0.55, 0.22, 1.96), _mat(Color(1, 0.1, 0.1), 0, 0.5, true))
	# boost flames
	var flame_mat := _mat(Color(0.4, 0.7, 1.0), 0, 0.5, true)
	flame_mat.emission_energy_multiplier = 4.0
	for x: float in [-0.4, 0.4]:
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.0
		cm.bottom_radius = 0.14
		cm.height = 0.9
		cm.radial_segments = 8
		mi.mesh = cm
		mi.material_override = flame_mat
		mi.rotation = Vector3(-PI * 0.5, 0, 0)
		mi.position = Vector3(x, 0.0, 2.4)
		mi.visible = false
		_body_pivot.add_child(mi)
		_flames.append(mi)


func _build_wheels() -> void:
	var t := vehicle.tuning
	var tire_mat := _mat(Color(0.06, 0.06, 0.06), 0, 0.9)
	var rim_mat := _mat(Color(0.75, 0.75, 0.78), 0.8, 0.3)
	var smoke_mat := StandardMaterial3D.new()
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	smoke_mat.vertex_color_use_as_albedo = true
	smoke_mat.albedo_texture = _soft_dot()
	smoke_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	# soft bottom where a puff meets the ground (no hard flat cut)
	smoke_mat.proximity_fade_enabled = true
	smoke_mat.proximity_fade_distance = 0.7
	_spark_mat = StandardMaterial3D.new()
	_spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_spark_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_spark_mat.vertex_color_use_as_albedo = true
	_spark_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_spark_mat.albedo_texture = _soft_dot()

	for w in vehicle.wheels:
		var pivot := Node3D.new()
		pivot.position = w.mount
		add_child(pivot)
		_wheel_parts.append(pivot)
		var spin := Node3D.new()
		pivot.add_child(spin)
		_make_tyre(spin, t.wheel_radius, tire_mat, rim_mat)
		_wheel_nodes.append(pivot)
		_wheel_spin.append(spin)

		if not w.is_front:
			var smoke := CPUParticles3D.new()
			smoke.local_coords = false
			smoke.emitting = false
			smoke.amount = 40
			smoke.lifetime = 0.9
			var qm := QuadMesh.new()
			qm.size = Vector2(1.4, 1.4)
			qm.material = smoke_mat
			smoke.mesh = qm
			smoke.direction = Vector3(0, 1, 0.3)
			smoke.spread = 25.0
			smoke.initial_velocity_min = 0.8
			smoke.initial_velocity_max = 2.0
			smoke.gravity = Vector3(0, 0.6, 0)
			smoke.scale_amount_min = 0.6
			smoke.scale_amount_max = 1.2
			var sc := Curve.new()
			sc.add_point(Vector2(0, 0.4))
			sc.add_point(Vector2(1, 2.2))
			smoke.scale_amount_curve = sc
			var grad := Gradient.new()
			grad.set_color(0, Color(0.85, 0.85, 0.85, 0.55))
			grad.set_color(1, Color(0.9, 0.9, 0.9, 0.0))
			smoke.color_ramp = grad
			add_child(smoke)
			_wheel_parts.append(smoke)
			_smoke.append(smoke)

			var sparks := CPUParticles3D.new()
			sparks.local_coords = false
			sparks.emitting = false
			sparks.amount = 30
			sparks.lifetime = 0.35
			var sq := QuadMesh.new()
			sq.size = Vector2(0.18, 0.18)
			sq.material = _spark_mat
			sparks.mesh = sq
			sparks.direction = Vector3(0, 1, 1)
			sparks.spread = 40.0
			sparks.initial_velocity_min = 3.0
			sparks.initial_velocity_max = 6.0
			sparks.gravity = Vector3(0, -12, 0)
			add_child(sparks)
			_wheel_parts.append(sparks)
			_sparks.append(sparks)


func _soft_dot() -> Texture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64
	return tex


## Extra condition for tyre dust (e.g. driving fast on gravel). Override per car/world.
func _dusty_now() -> bool:
	return false


func _on_boost_fired(level: int) -> void:
	for s in _sparks:
		s.color = DRIFT_LEVEL_COLORS[clampi(level, 0, 3)]
		s.restart()
	if OS.has_feature("mobile"):
		Input.vibrate_handheld(40 + 30 * level)


# -----------------------------------------------------------------------------
func _process(dt: float) -> void:
	if vehicle == null or _wheel_nodes.is_empty():
		return
	var t := vehicle.tuning
	var basis_inv := vehicle.global_basis.inverse()

	# --- wheels ---
	_spin_angle += vehicle.forward_speed / t.wheel_radius * dt
	var steer_vis := vehicle.steer_smoothed * max_visual_steer
	if vehicle.is_drifting():
		# counter-steer look while drifting
		steer_vis = -float(vehicle.drift_dir) * 0.35 + vehicle.steer_smoothed * 0.2
	var rear_i := 0
	for i in vehicle.wheels.size():
		var w: ArcadeVehicle.Wheel = vehicle.wheels[i]
		var pivot := _wheel_nodes[i]
		var target_y := w.mount.y - w.hit_distance
		pivot.position.y = lerpf(pivot.position.y, target_y, 1.0 - exp(-30.0 * dt))
		pivot.rotation.y = -steer_vis if w.is_front else 0.0
		_wheel_spin[i].rotation.x = -_spin_angle
		if not w.is_front and rear_i < _smoke.size():
			var smoke := _smoke[rear_i]
			var sparks := _sparks[rear_i]
			var contact := w.contact_point if w.grounded else global_transform * (pivot.position - Vector3(0, t.wheel_radius, 0))
			smoke.global_position = contact + Vector3.UP * 0.15
			sparks.global_position = contact + Vector3.UP * 0.05
			var sliding := absf(vehicle.lateral_speed) > 5.0 or _dusty_now()
			var burnout := vehicle.input.throttle > 0.5 and absf(vehicle.forward_speed) < 6.0 and vehicle.input.brake > 0.5
			smoke.emitting = w.grounded and (vehicle.is_drifting() or sliding or burnout)
			var lvl := vehicle.get_drift_level()
			sparks.emitting = w.grounded and vehicle.is_drifting() and lvl > 0
			if lvl > 0:
				sparks.color = DRIFT_LEVEL_COLORS[lvl]
			rear_i += 1

	# --- body lean (spring) from local acceleration ---
	var vel := vehicle.linear_velocity
	var acc := (vel - _prev_vel) / maxf(dt, 0.0001)
	_prev_vel = vel
	var local_acc := basis_inv * acc
	local_acc = local_acc.clamp(Vector3(-40, -40, -40), Vector3(40, 40, 40))
	var grounded := vehicle.grounded_count > 0
	var roll_target := (local_acc.x / 9.81) * roll_per_g if grounded else 0.0
	var pitch_target := -(local_acc.z / 9.81) * pitch_per_g if grounded else 0.0  # squat on accel, dive on brake
	if vehicle.is_drifting():
		roll_target += float(vehicle.drift_dir) * 0.04
	_roll_v += ((roll_target - _roll) * lean_stiffness - _roll_v * lean_damping) * dt
	_roll += _roll_v * dt
	_pitch_v += ((pitch_target - _pitch) * lean_stiffness - _pitch_v * lean_damping) * dt
	_pitch += _pitch_v * dt
	_roll = clampf(_roll, -0.15, 0.15)
	_pitch = clampf(_pitch, -0.1, 0.1)
	_body_pivot.rotation = Vector3(_pitch, 0.0, _roll)

	# --- boost flame ---
	for f in _flames:
		f.visible = vehicle.boost_active
		if f.visible:
			var s := randf_range(0.8, 1.25)
			f.scale = Vector3(1, s, 1)

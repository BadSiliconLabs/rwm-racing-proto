## Third-person chase camera. Purely cosmetic / local - never affects simulation.
## Feel features: yaw lag, swings toward velocity while drifting, pulls back +
## widens FOV with speed, extra FOV kick on boost, trauma-based shake on landings
## and impacts, wall avoidance, and stays calm while airborne.
class_name ChaseCamera
extends Camera3D

@export var target: ArcadeVehicle

## (distance, height, look_height) presets cycled with the camera button.
@export var presets: Array[Vector3] = [Vector3(6.2, 2.1, 1.0), Vector3(8.5, 3.0, 1.1), Vector3(4.6, 1.6, 0.9)]
@export var look_ahead: float = 4.0
@export var yaw_follow: float = 5.0           ## how fast the camera swings behind the car (1/s)
@export var air_yaw_follow: float = 1.2
@export var drift_velocity_bias: float = 0.45 ## 0 = look along car, 1 = look along velocity
@export var focus_follow_h: float = 16.0
@export var focus_follow_v: float = 7.0
@export var speed_pullback: float = 1.8       ## extra metres at top speed
@export var base_fov: float = 68.0
@export var speed_fov: float = 14.0
@export var boost_fov: float = 8.0
@export var shake_max_offset: float = 0.35
@export var shake_max_roll: float = 0.05

var _preset := 0
var _yaw := 0.0
var _focus := Vector3.ZERO
var _trauma := 0.0
var _boost_fov_cur := 0.0
var _t := 0.0
var _initialized := false


func _ready() -> void:
	top_level = true
	# we place the camera in _process from interpolated car transforms ourselves
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	if target:
		bind(target)


func bind(v: ArcadeVehicle) -> void:
	target = v
	v.landed.connect(func(s: float): add_trauma(clampf(s / 18.0, 0.0, 0.6)))
	v.impact.connect(func(s: float): add_trauma(clampf(s / 14.0, 0.0, 0.8)))
	v.boost_fired.connect(func(level: int): add_trauma(0.12 + 0.06 * level))
	v.respawned.connect(snap)
	snap()


func add_trauma(amount: float) -> void:
	_trauma = clampf(_trauma + amount, 0.0, 1.0)


func snap() -> void:
	_initialized = false


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("camera_next"):
		_preset = (_preset + 1) % presets.size()


func _process(dt: float) -> void:
	if target == null:
		return
	_t += dt
	var xf := target.get_global_transform_interpolated()
	var car_pos := xf.origin
	var fwd := -xf.basis.z
	fwd.y = 0.0
	if fwd.length() < 0.01:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()

	# Heading: car forward, biased toward the velocity while drifting / sliding.
	var heading := fwd
	var vel := target.linear_velocity
	vel.y = 0.0
	var spd := vel.length()
	if spd > 4.0 and target.forward_speed > 0.0:
		var slide := clampf(absf(target.lateral_speed) / 8.0, 0.0, 1.0)
		var bias := drift_velocity_bias * (1.0 if target.is_drifting() else slide)
		heading = fwd.slerp(vel / spd, bias).normalized()
	var target_yaw := atan2(heading.x, heading.z)

	if not _initialized:
		_yaw = target_yaw
		_focus = car_pos
		_initialized = true

	var follow := yaw_follow if target.grounded_count > 0 else air_yaw_follow
	_yaw = lerp_angle(_yaw, target_yaw, 1.0 - exp(-follow * dt))

	# Focus point lags a bit behind the car: conveys acceleration / landings.
	var fh := 1.0 - exp(-focus_follow_h * dt)
	var fv := 1.0 - exp(-focus_follow_v * dt)
	_focus.x = lerpf(_focus.x, car_pos.x, fh)
	_focus.z = lerpf(_focus.z, car_pos.z, fh)
	_focus.y = lerpf(_focus.y, car_pos.y, fv)

	var p := presets[_preset]
	var speed01 := clampf(absf(target.forward_speed) / target.tuning.max_speed, 0.0, 1.5)
	var dist := p.x + speed_pullback * speed01
	var dir := Vector3(sin(_yaw), 0.0, cos(_yaw))
	var desired := _focus - dir * dist + Vector3.UP * p.y
	var look_target := _focus + Vector3.UP * p.z + dir * look_ahead

	# Wall avoidance.
	var space := get_world_3d().direct_space_state
	var from := _focus + Vector3.UP * p.z
	var q := PhysicsRayQueryParameters3D.create(from, desired, 1, [target.get_rid()])
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		desired = hit.position + (from - desired).normalized() * 0.3

	global_position = desired
	look_at(look_target, Vector3.UP)

	# FOV
	_boost_fov_cur = lerpf(_boost_fov_cur, boost_fov if target.boost_active else 0.0, 1.0 - exp(-6.0 * dt))
	fov = base_fov + speed_fov * clampf(speed01, 0.0, 1.2) + _boost_fov_cur

	# Shake (trauma²) + subtle high-speed rumble.
	_trauma = maxf(0.0, _trauma - dt * 1.6)
	var rumble := 0.04 * clampf(speed01 - 0.6, 0.0, 1.0) * (1.0 if target.grounded_count > 0 else 0.0)
	var shake := _trauma * _trauma + rumble
	if shake > 0.0:
		var ox := _noise(_t * 23.0) * shake_max_offset * shake
		var oy := _noise(_t * 27.0 + 10.0) * shake_max_offset * shake
		global_position += global_basis.x * ox + global_basis.y * oy
		rotate_object_local(Vector3.FORWARD, _noise(_t * 19.0 + 20.0) * shake_max_roll * shake)


func _noise(x: float) -> float:
	# cheap smooth pseudo-noise in [-1, 1]
	return sin(x) * 0.6 + sin(x * 2.31 + 1.7) * 0.4

## Open-field feel metrics: acceleration, turning circle, drift slip angle &
## speed retention, mini-turbo, gap jump.
##   godot --headless --path . -s res://tests/feel_test.gd
extends SceneTree

var main: Node
var car: ArcadeVehicle
var t := 0.0
var phase := -1
var phase_t := 0.0
var samples := []
var log_t := 0.0

# name, duration, start transform (or null = continue), actions
var phases := [
	["accel 0-100", 4.0, Transform3D(Basis.looking_at(Vector3.RIGHT), Vector3(-200, 1.2, 175)), ["accelerate"]],
	["full lock @ speed", 3.0, null, ["accelerate", "steer_left"]],
	["straighten", 1.5, null, ["accelerate"]],
	["drift right", 3.0, null, ["accelerate", "steer_right", "drift"]],
	["release (mini-turbo)", 1.5, null, ["accelerate"]],
	["gap jump run-up", 4.5, Transform3D(Basis.looking_at(Vector3.RIGHT), Vector3(-110, 1.2, -25)), ["accelerate"]],
	["coast", 2.0, null, []],
]


func _initialize() -> void:
	main = load("res://scenes/test_track.tscn").instantiate()
	main.spawn_ai_opponents = 0
	root.add_child(main)


func _start_phase(i: int) -> void:
	phase = i
	phase_t = 0.0
	samples.clear()
	var p: Array = phases[i]
	if p[2] != null:
		var s := car.get_state()
		s.transform = p[2]
		s.linear_velocity = Vector3.ZERO
		s.angular_velocity = Vector3.ZERO
		car.set_state(s)
	print("\n=== ", p[0], " ===")


func _physics_process(dt: float) -> bool:
	if car == null:
		car = main.vehicles.get(1)
		car.boost_fired.connect(func(l): print("  >> mini-turbo level ", l))
		car.landed.connect(func(s): print("  >> landed, vertical speed %.1f" % s))
		car.impact.connect(func(s): print("  >> impact %.1f" % s))
		_start_phase(0)
		return false
	t += dt
	phase_t += dt
	var p: Array = phases[phase]
	for a in ["accelerate", "brake", "steer_left", "steer_right", "drift", "boost"]:
		if a in p[3]:
			Input.action_press(a)
		else:
			Input.action_release(a)
	var vel := car.linear_velocity
	var fwd := -car.global_basis.z
	var slip := rad_to_deg(Vector2(fwd.x, fwd.z).angle_to(Vector2(vel.x, vel.z))) if Vector2(vel.x, vel.z).length() > 2.0 else 0.0
	samples.append([phase_t, car.get_speed_kmh(), slip, car.angular_velocity.y, car.global_position])
	log_t += dt
	if log_t >= 0.25:
		log_t = 0.0
		print("  t=%4.2f kmh=%5.1f slip=%6.1f° yaw=%5.2f gnd=%d y=%5.2f up=%.2f drift=%d lvl=%d boostT=%.2f" % [
			phase_t, car.get_speed_kmh(), slip, car.angular_velocity.y, car.grounded_count, car.global_position.y,
			car.global_basis.y.y, car.drift_dir, car.get_drift_level(), car.boost_timer])
	if phase_t >= p[1]:
		_report(p[0])
		if phase + 1 >= phases.size():
			quit()
			return false
		_start_phase(phase + 1)
	return false


func _report(n: String) -> void:
	if n == "accel 0-100":
		for s in samples:
			if s[1] >= 100.0:
				print("  RESULT 0-100 km/h: %.2fs" % s[0])
				break
	if n == "full lock @ speed":
		var yaw := 0.0
		var spd := 0.0
		var cnt := 0
		for s in samples:
			if s[0] > 1.0:
				yaw += absf(s[3]); spd += s[1] / 3.6; cnt += 1
		if cnt > 0 and yaw > 0.0:
			print("  RESULT turning radius at %.0f km/h: %.1f m" % [spd / cnt * 3.6, (spd / cnt) / (yaw / cnt)])
	if n == "drift right":
		var sl := 0.0
		var cnt := 0
		for s in samples:
			if s[0] > 0.8:
				sl += absf(s[2]); cnt += 1
		print("  RESULT avg drift slip angle %.1f°, speed %.0f -> %.0f km/h" % [sl / maxf(cnt, 1), samples[0][1], samples[-1][1]])

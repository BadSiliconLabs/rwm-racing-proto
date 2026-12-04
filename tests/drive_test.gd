## Headless smoke/feel test: drives the local car through a scripted sequence
## using real input actions and prints telemetry.
##   godot --headless --path . -s res://tests/drive_test.gd
extends SceneTree

var main: Node
var car: ArcadeVehicle
var t := 0.0
var next_log := 0.0
var events: Array[String] = []

# [start, end, actions]
var script_steps := [
	[0.0, 1.5, []],
	[1.5, 6.0, ["accelerate"]],
	[6.0, 7.5, ["accelerate", "steer_right"]],
	[7.5, 10.0, ["accelerate", "steer_right", "drift"]],
	[10.0, 11.0, ["accelerate"]],
	[11.0, 12.5, ["accelerate", "boost"]],
	[12.5, 14.0, ["brake"]],
	[14.0, 16.0, ["brake"]],
	[16.0, 17.0, []],
]


func _initialize() -> void:
	main = load("res://scenes/test_track.tscn").instantiate()
	root.add_child(main)


func _physics_process(dt: float) -> bool:
	if car == null:
		car = main.vehicles.get(1)
		car.drift_started.connect(func(d): events.append("%.2f drift_started %d" % [t, d]))
		car.drift_ended.connect(func(l): events.append("%.2f drift_ended lvl %d" % [t, l]))
		car.boost_fired.connect(func(l): events.append("%.2f boost_fired %d" % [t, l]))
		car.landed.connect(func(s): events.append("%.2f landed %.1f" % [t, s]))
		car.impact.connect(func(s): events.append("%.2f impact %.1f" % [t, s]))
	t += dt
	var active: Array = []
	for s in script_steps:
		if t >= s[0] and t < s[1]:
			active = s[2]
	for a in ["accelerate", "brake", "steer_left", "steer_right", "drift", "boost"]:
		if a in active:
			Input.action_press(a)
		else:
			Input.action_release(a)
	if t >= next_log:
		next_log += 0.5
		var up := car.global_basis.y
		print("t=%5.2f pos=(%7.1f %5.2f %7.1f) fwd=%6.2f lat=%6.2f kmh=%5.1f gnd=%d up=%.3f yawrate=%6.2f drift=%d chg=%.2f boost=%.2f/%.2f" % [
			t, car.global_position.x, car.global_position.y, car.global_position.z, car.forward_speed,
			car.lateral_speed, car.get_speed_kmh(), car.grounded_count, up.dot(Vector3.UP),
			car.angular_velocity.y, car.drift_dir, car.drift_charge, car.boost_amount, car.boost_timer])
	if t > 17.0:
		for e in events:
			print("EVENT ", e)
		for id in main.vehicles:
			var v: ArcadeVehicle = main.vehicles[id]
			print("vehicle %d pos %s speed %.1f up %.2f" % [id, v.global_position, v.forward_speed, v.global_basis.y.y])
		quit()
	return false

## Renders a scripted drive and saves screenshots (needs a display / xvfb).
##   godot --path . -s res://tests/screenshot_tour.gd -- <out_dir> [touch]
extends SceneTree

var main: Node
var car: ArcadeVehicle
var t := 0.0
var out_dir := "user://shots"
var show_touch := false
var shots := {1.6: "01_start", 4.5: "02_speed", 7.3: "03_drift", 8.6: "04_drift_lvl", 9.4: "05_miniturbo", 12.8: "06_jump_air", 13.6: "07_landing"}
var taken := {}

var steps := [
	[0.0, 1.0, null, []],
	[1.0, 6.5, null, ["accelerate"]],
	[6.5, 9.2, Transform3D(Basis.looking_at(Vector3.RIGHT), Vector3(-200, 1.2, 175)), ["accelerate", "steer_right", "drift"]],
	[9.2, 10.5, null, ["accelerate"]],
	[10.5, 14.5, Transform3D(Basis.looking_at(Vector3.RIGHT), Vector3(-105, 1.2, -25)), ["accelerate"]],
]
var applied := {}


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	show_touch = "touch" in args
	DirAccess.make_dir_recursive_absolute(out_dir)
	main = load("res://scenes/test_track.tscn").instantiate()
	root.add_child(main)


func _physics_process(dt: float) -> bool:
	if car == null:
		car = main.vehicles.get(1)
		main.get_node("UI/TouchControls").visible = show_touch
		return false
	t += dt
	for i in steps.size():
		var s: Array = steps[i]
		if t >= s[0] and t < s[1]:
			if s[2] != null and not applied.has(i):
				applied[i] = true
				var st := car.get_state()
				st.transform = s[2]
				st.linear_velocity = -s[2].basis.z * 25.0
				st.angular_velocity = Vector3.ZERO
				car.set_state(st)
				main.get_node("ChaseCamera").snap()
			for a in ["accelerate", "brake", "steer_left", "steer_right", "drift", "boost"]:
				if a in s[3]:
					Input.action_press(a)
				else:
					Input.action_release(a)
	return false


func _process(_dt: float) -> bool:
	for k in shots:
		if t >= k and not taken.has(k):
			taken[k] = true
			var img := root.get_texture().get_image()
			img.save_png("%s/%s.png" % [out_dir, shots[k]])
			print("saved ", shots[k])
	if t > 14.0:
		quit()
	return false

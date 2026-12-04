## Drive into a maize field and a wheat field, then look back at the lane.
##   godot --path . -s res://tests/trample_shots.gd -- <out_dir>
extends SceneTree
var game; var car: ArcadeVehicle; var out := "user://"; var t := 0.0; var step := 0; var kinds := [1, 2]; var ki := 0
func _initialize():
	var a := OS.get_cmdline_user_args()
	if a.size() > 0: out = a[0]
	game = load("res://scenes/slice.tscn").instantiate(); root.add_child(game)
func _field_edge(kind: int) -> Vector3:
	var w: SliceWorld = game.world
	var cg := w.crop_grid
	var sp: Vector3 = game.landmarks.spawn.origin
	var best := Vector3.ZERO; var bd := INF
	for gz in range(4, w.grid - 30, 2):
		for gx in range(8, w.grid - 30, 2):
			if cg[(gz * w.grid + gx) * 3] != kind or cg[(gz * w.grid + gx - 4) * 3] != 0: continue
			# 20 cells (40 m) of the same crop straight ahead (east)
			var ok := true
			for k in range(0, 20, 4):
				if cg[(gz * w.grid + gx + k) * 3] != kind: ok = false; break
			if not ok: continue
			var p := Vector3(gx * w.spacing - w.half, 0, gz * w.spacing - w.half)
			var d := Vector2(p.x - sp.x, p.z - sp.z).length()
			if d > 80.0 and d < bd: bd = d; best = p
	return best
func _physics_process(dt):
	if game.car == null: return false
	if car == null:
		car = game.car
		_start()
		return false
	t += dt
	if step == 0:
		Input.action_press("accelerate")
		if t > 2.0: Input.action_press("steer_left")
		if t > 3.4:
			Input.action_release("accelerate"); Input.action_release("steer_left"); Input.action_press("brake"); step = 1
	elif step == 1 and t > 4.2:
		Input.action_release("brake")
		game.camera.free_mode = true
		game.camera.orbit_yaw = PI * 0.9
		game.camera.orbit_pitch = 0.45
		game.camera._preset = 1
		step = 2
	elif step == 2 and t > 5.6:
		root.get_texture().get_image().save_png("%s/trample_%d.png" % [out, kinds[ki]]); print("saved ", kinds[ki])
		ki += 1
		if ki >= kinds.size(): quit(); return false
		game.camera.free_mode = false; game.camera.orbit_yaw = 0; game.camera.orbit_pitch = 0
		_start()
	return false
func _start():
	var e := _field_edge(kinds[ki]) - Vector3(8, 0, 0)
	var st := car.get_state()
	st.transform = Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(e.x, game.world.height_at(e.x, e.z) + 0.8, e.z))
	st.linear_velocity = Vector3.ZERO; st.angular_velocity = Vector3.ZERO
	car.set_state(st); game.streamer.prime(e); game.camera.snap()
	game.time_weather.hours = 15.0; game.time_weather.paused = true
	t = 0.0; step = 0

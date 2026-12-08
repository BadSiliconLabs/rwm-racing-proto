## Sky islands: the car lands on one and stays, it counts as found; the
## floating rock can be landed on; a flight up to an island.
##   godot --path . -s res://tests/sky_test.gd -- [out_dir]
extends SceneTree
var game; var car: ArcadeVehicle; var step := 0; var t := 0.0; var mark := 0.0; var fails := 0; var out := ""
var isl := Vector3.ZERO
func _initialize():
	var a := OS.get_cmdline_user_args()
	if a.size() > 0: out = a[0]
	game = load("res://scenes/slice.tscn").instantiate(); root.add_child(game)
func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok: fails += 1
func _put(p: Vector3, dir := Vector3.FORWARD) -> void:
	var st := car.get_state()
	st.transform = Transform3D(Basis.looking_at(dir, Vector3.UP), p)
	st.linear_velocity = Vector3.ZERO; st.angular_velocity = Vector3.ZERO
	car.set_state(st)
	game.streamer.prime(p)
func _shot(n: String) -> void:
	if out != "": root.get_texture().get_image().save_png("%s/%s.png" % [out, n])
func _physics_process(dt):
	if game.car == null: return false
	if car == null:
		car = game.car
		game.time_weather.hours = 15.5
		isl = game.landmarks.strange_places.get("sky_island_1", Vector3.ZERO)
		_check(isl != Vector3.ZERO and isl.y - game.world.height_at(isl.x, isl.z) > 60.0, "sky island 1 hangs %.0f m up" % (isl.y - game.world.height_at(isl.x, isl.z)))
		_put(isl + Vector3(4, 12, 0)); mark = 0.0
		return false
	t += dt
	match step:
		0:
			if t > 4.0:
				_check(car.grounded_count >= 3 and absf(car.global_position.y - isl.y) < 14.0, "landed on the island and stays there")
				_check(game.map_view._discovered.has("sky_island_1"), "counts as found")
				_shot("s1_on_island")
				var rock: Vector3 = game.landmarks.floating_rock_pos
				_put(rock + Vector3(1, 8, 0)); step = 1; mark = t
		1:
			if t - mark > 3.0:
				_check(car.grounded_count >= 3 and car.global_position.y > game.landmarks.floating_rock_pos.y, "landed on the floating rock")
				# fly up to island 2 from 60 m out
				car.set_loadout_dict({"strange": "floating_stone"})
				var i2: Vector3 = game.landmarks.strange_places["sky_island_2"]
				var g: float = game.world.height_at(i2.x - 70, i2.z)
				_put(Vector3(i2.x - 70, g + 1.0, i2.z), Vector3(1, 0, 0)); step = 2; mark = t
		2:
			if t - mark > 1.5:
				Input.action_press("fly"); step = 3; mark = t
		3:
			var i2: Vector3 = game.landmarks.strange_places["sky_island_2"]
			if car.global_position.y > i2.y + 6.0:
				Input.action_press("accelerate")
				var to := i2 - car.global_position
				to.y = 0
				var f := -car.global_basis.z
				f.y = 0
				var ang := f.normalized().signed_angle_to(to.normalized(), Vector3.UP)
				var st := clampf(-ang * 2.0, -1.0, 1.0)
				Input.action_release("steer_left"); Input.action_release("steer_right")
				if st > 0.0: Input.action_press("steer_right", st)
				else: Input.action_press("steer_left", -st)
			if t - mark > 4.0 and t - mark < 4.05: _shot("s2_climbing")
			if car.global_position.y > i2.y + 6.0 and Vector2(car.global_position.x - i2.x, car.global_position.z - i2.z).length() < 5.0:
				# over the middle: let go and glide down onto it
				Input.action_release("accelerate"); Input.action_release("fly")
				Input.action_release("steer_left"); Input.action_release("steer_right")
				step = 4; mark = t
			elif t - mark > 45.0:
				Input.action_release("fly"); step = 4; mark = t
		4:
			Input.action_press("brake")
			if car.grounded_count >= 3 or t - mark > 30.0:
				Input.action_release("brake")
				var i2: Vector3 = game.landmarks.strange_places["sky_island_2"]
				_shot("s3_landed_from_flight")
				_check(car.grounded_count >= 3 and absf(car.global_position.y - i2.y) < 14.0, "flew up and set down on island 2 (car y %.0f, island %.0f)" % [car.global_position.y, i2.y])
				print("SKY TEST %s (%d failures)" % ["PASSED" if fails == 0 else "FAILED", fails]); quit()
	return false

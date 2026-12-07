## Forestry push bar (trees fall at speed), floating stone (flight), unlock all.
##   godot --headless --path . -s res://tests/strange_parts_test.gd
extends SceneTree
var game; var car: ArcadeVehicle; var step := 0; var t := 0.0; var mark := 0.0; var fails := 0
var tree := {}; var tree2 := {}; var y0 := 0.0; var log_t := 0.0
func _initialize():
	game = load("res://scenes/slice.tscn").instantiate(); root.add_child(game)
func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok: fails += 1
func _place(p: Vector3, dir: Vector3) -> void:
	var st := car.get_state()
	p.y = game.world.height_at(p.x, p.z) + 0.8
	st.transform = Transform3D(Basis.looking_at(dir, Vector3.UP), p)
	st.linear_velocity = Vector3.ZERO; st.angular_velocity = Vector3.ZERO
	car.set_state(st)
	game.streamer.prime(p)
## A lone tree with 45 m of open, dry, gentle ground before it (approach along +x).
func _lone_tree(skip: Dictionary) -> Dictionary:
	var w: SliceWorld = game.world
	var t := w.trees
	for i in range(0, t.size(), 4):
		if int(t[i + 2]) == 2: continue
		var x := t[i]; var z := t[i + 1]
		if Vector2(x, z).length() > 1500.0 or (not skip.is_empty() and Vector2(x - skip.x, z - skip.z).length() < 200.0): continue
		var ok := true
		var h0 := w.height_at(x, z)
		for k in range(3, 46, 3):
			var px := x - k
			if absf(w.height_at(px, z) - h0) > 1.5 or w.water_level_at(px, z) > w.height_at(px, z) - 0.2 or w.surface_at(px, z) in [Surfaces.WATER, Surfaces.DEEP_WATER]:
				ok = false; break
		if not ok: continue
		for j in range(0, t.size(), 4):
			if j != i and int(t[j + 2]) != 2 and t[j] > x - 48 and t[j] < x + 6 and absf(t[j + 1] - z) < 4.0:
				ok = false; break
		if ok: return {"x": x, "z": z, "key": SliceWorld.tree_key(x, z)}
	return {}
## Steer at a tree (a simple driver), so the run-up stays on line.
func _aim(tr: Dictionary) -> void:
	var to := Vector3(tr.x, 0, tr.z) - car.global_position
	to.y = 0
	var f := -car.global_basis.z
	f.y = 0
	var a := f.normalized().signed_angle_to(to.normalized(), Vector3.UP)
	var st := clampf(-a * 3.0, -1.0, 1.0)
	if st > 0.0:
		Input.action_release("steer_left"); Input.action_press("steer_right", st)
	else:
		Input.action_release("steer_right"); Input.action_press("steer_left", -st)


func _physics_process(dt):
	if game.car == null: return false
	if car == null:
		car = game.car
		game._on_menu_action("unlock_all")
		var all := true
		for id in PartsCatalog.PARTS: all = all and game.progress.owns(id)
		_check(all, "unlock all: every part owned")
		tree = _lone_tree({})
		tree2 = _lone_tree(tree)
		_check(not tree.is_empty() and not tree2.is_empty(), "found lone trees to drive at")
		car.set_loadout_dict({"front": "forestry_bar"})
		_place(Vector3(tree.x - 40, 0, tree.z), Vector3(1, 0, 0)); mark = 0.0
		return false
	t += dt
	match step:
		0:
			if t < 2.0:
				return false      # let the terrain stream in around the new spot
			Input.action_press("accelerate")
			_aim(tree)
			if t - mark > 9.0:
				_check(game.world.felled.has(tree.key), "forestry bar: the tree went down")
				_check(car.get_speed_kmh() > 20.0, "and the car kept going (%.0f km/h)" % car.get_speed_kmh())
				var fallen: Array = game.streamer._fallen
				var top := (fallen[0] as Node3D).global_basis.y if not fallen.is_empty() else Vector3.UP
				_check(top.y < 0.25 and top.x > 0.8, "it fell over, away from the car (top points %s)" % str(top.snapped(Vector3.ONE * 0.01)))
				Input.action_release("accelerate")
				Input.action_release("steer_left"); Input.action_release("steer_right")
				car.set_loadout_dict({})
				_place(Vector3(tree2.x - 40, 0, tree2.z), Vector3(1, 0, 0)); step = 1; mark = t
		1:
			Input.action_press("accelerate")
			_aim(tree2)
			if t - mark > 5.0:
				_check(not game.world.felled.has(tree2.key), "without the bar the tree stands")
				_check(car.global_position.x < tree2.x + 1.0, "and stops the car")
				Input.action_release("accelerate")
				Input.action_release("steer_left"); Input.action_release("steer_right")
				car.set_loadout_dict({"strange": "floating_stone"})
				_place(game.landmarks.spawn.origin, -game.landmarks.spawn.basis.z); step = 2; mark = t
		2:
			if t - mark > 1.0:
				y0 = car.global_position.y; step = 3; mark = t
		3:
			Input.action_press("fly")
			if t - mark > 5.0:
				_check(car.global_position.y - y0 > 20.0, "floating stone: climbed %.0f m in 5 s" % (car.global_position.y - y0))
				_check(car.flying, "flying flag set")
				step = 4; mark = t; y0 = car.global_position.x
				Input.action_press("accelerate")
		4:
			if t - mark > 3.0:
				var hv := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
				_check(hv * 3.6 > 30.0, "throttle moves it through the air (%.0f km/h)" % (hv * 3.6))
				Input.action_release("fly"); Input.action_release("accelerate")
				step = 5; mark = t
		5:
			if t - mark > 2.0:
				_check(car.linear_velocity.y > -5.6 and car.grounded_count == 0, "let go: slow glide down (%.1f m/s)" % car.linear_velocity.y)
				print("STRANGE PARTS TEST %s (%d failures)" % ["PASSED" if fails == 0 else "FAILED", fails]); quit()
	return false

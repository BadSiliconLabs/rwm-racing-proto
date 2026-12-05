## Timed runs: two routes, a run on the second, best time and ghost saved and
## loaded back, deleting a route. (Uses user://runs.json; it is restored after.)
##   godot --headless --path . -s res://tests/runs_test.gd
extends SceneTree
var game; var car: ArcadeVehicle; var runs: RunManager; var step := 0; var t := 0.0; var mark := 0.0; var fails := 0
var backup := ""
func _initialize():
	if FileAccess.file_exists(RunManager.SAVE_PATH):
		backup = FileAccess.get_file_as_string(RunManager.SAVE_PATH)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(RunManager.SAVE_PATH))
	game = load("res://scenes/slice.tscn").instantiate(); root.add_child(game)
func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok: fails += 1
func _put(p: Vector3) -> void:
	var st := car.get_state()
	st.transform = Transform3D(Basis.IDENTITY, Vector3(p.x, game.world.height_at(p.x, p.z) + 0.8, p.z))
	st.linear_velocity = Vector3.ZERO; st.angular_velocity = Vector3.ZERO
	car.set_state(st)
func _physics_process(dt):
	if game.car == null: return false
	if car == null:
		car = game.car; runs = game.runs; mark = 0.0
		runs.routes.clear(); runs.state = RunManager.State.NO_ROUTE
	t += dt
	if t - mark < 0.4: return false
	mark = t
	var o: Vector3 = game.landmarks.spawn.origin
	match step:
		0: _put(o)
		1: runs.flag_pressed(); _put(o + Vector3(80, 0, 0))
		2: runs.flag_pressed()
		3: _check(runs.routes.size() == 1, "first route made"); _put(o + Vector3(0, 0, 60))
		4: runs.flag_pressed(); _put(o + Vector3(0, 0, 160))
		5: runs.flag_pressed()
		6: _check(runs.routes.size() == 2, "second route made"); _put(o + Vector3(0, 0, 60))
		7: _check(runs.state == RunManager.State.ARMED and runs.active == 1, "armed at route 2's start"); _put(o + Vector3(0, 0, 90))
		8: _check(runs.is_running(), "running after leaving the gate"); _put(o + Vector3(0, 0, 160))
		9:
			_check(runs.routes[1].best > 0.0 and not runs.is_running(), "finished with a time (%.2f)" % runs.routes[1].best)
			var rm := RunManager.new(); rm.world = game.world; root.add_child(rm)
			_check(rm.routes.size() == 2 and absf(rm.routes[1].best - runs.routes[1].best) < 0.01 and (rm.routes[1].ghost as PackedFloat32Array).size() > 0, "routes, best and ghost load back")
			rm.queue_free()
			_put(o)
		10: _check(runs.state == RunManager.State.ARMED and runs.active == 0, "armed at route 1"); runs.flag_pressed(); runs.flag_pressed()
		11:
			_check(runs.routes.size() == 1, "route deleted with FLAG twice")
			if backup != "":
				var f := FileAccess.open(RunManager.SAVE_PATH, FileAccess.WRITE); f.store_string(backup)
			else:
				DirAccess.remove_absolute(ProjectSettings.globalize_path(RunManager.SAVE_PATH))
			print("RUNS TEST %s (%d failures)" % ["PASSED" if fails == 0 else "FAILED", fails]); quit()
	step += 1
	return false

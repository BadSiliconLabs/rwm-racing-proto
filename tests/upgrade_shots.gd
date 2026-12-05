## Screenshots: Orsetto with the full kit (day and night), the workshop panel,
## and part caches.
##   godot --path . -s res://tests/upgrade_shots.gd -- <out_dir>
extends SceneTree
var game
var t := 0.0
var out := "user://"
var step := 0
var mark := 0.0


func _initialize():
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	game = load("res://scenes/slice.tscn").instantiate()
	root.add_child(game)


func _shot(n):
	root.get_texture().get_image().save_png("%s/%s.png" % [out, n])
	print("saved ", n)


func _place(p: Vector3, yaw := 0.0):
	var st: VehicleState = game.car.get_state()
	p.y = game.world.height_at(p.x, p.z) + 0.8
	st.transform = Transform3D(Basis(Vector3.UP, yaw), p)
	st.linear_velocity = Vector3.ZERO
	st.angular_velocity = Vector3.ZERO
	game.car.set_state(st)


func _physics_process(dt):
	if game.car == null:
		return false
	t += dt
	var car: ArcadeVehicle = game.car
	match step:
		0:
			if t > 1.0:
				game.time_weather.hours = 11.0
				car.set_loadout_dict({"tyres": "mud_tyres", "suspension": "long_travel", "drivetrain": "four_by_four",
					"lights": "fog_lamps", "roof": "jerry_cans", "front": "bull_bar", "under": "skid_plates", "boot": "ballast"})
				game.toggle_free_camera()
				step = 1
				mark = t
		1:
			game.camera.orbit(Vector2(-2.4, 0.25) * dt / 1.5)
			if t - mark > 1.6:
				_shot("u01_full_kit_front")
				step = 2
				mark = t
		2:
			game.camera.orbit(Vector2(2.6, 0.0) * dt / 1.2)
			if t - mark > 1.3:
				_shot("u02_full_kit_rear")
				car.set_loadout_dict({"tyres": "all_terrain", "lights": "light_bar", "roof": "roof_rack", "intake": "snorkel", "suspension": "lift_kit"})
				step = 3
				mark = t
		3:
			if t - mark > 0.8:
				_shot("u03_rack_lightbar")
				game.time_weather.hours = 22.5
				car.set_loadout_dict({"lights": "fog_lamps", "front": "bull_bar"})
				car.lights_on = true
				step = 4
				mark = t
		4:
			car.lights_on = true
			if t - mark > 1.2:
				_shot("u04_night_fog_lamps")
				game.time_weather.hours = 12.0
				car.lights_on = false
				game.toggle_free_camera()
				game.progress.add_part("snorkel")
				game.progress.add_part("road_tyres")
				var wz: Vector3 = game.landmarks.workshop_zone.global_position
				_place(wz, 0.0)
				step = 5
				mark = t
		5:
			if t - mark > 2.5:
				_shot("u05_workshop_panel")
				game.garage.close_panel()
				step = 6
				mark = t
				_go_cache(0)
		6, 7, 8:
			if t - mark > 2.5:
				_shot("u0%d_cache_%d" % [step, step - 6])
				if step == 8:
					quit()
					return false
				step += 1
				mark = t
				_go_cache(step - 6)
	return false


func _go_cache(kind: int):
	for id in game.caches.caches:
		var c: Dictionary = game.caches.caches[id]
		if int(c.kind) == kind:
			var p: Vector3 = c.pos
			# park 14 m away, facing it, out of pickup range
			var dir := Vector3(1, 0, 0.4).normalized()
			var at := p + dir * 14.0
			_place(at, atan2(dir.x, dir.z))
			game.streamer.prime(at)
			return

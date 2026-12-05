## Upgrades: where the part caches are, picking one up, what each part does to
## the tuning, a straight-line run per tyre/gearbox choice, and the save file.
##   godot --headless --path . -s res://tests/upgrades_test.gd
extends SceneTree

var game: Node
var car: ArcadeVehicle
var stage := 0
var timer := 0.0
var runs := []          # [label, loadout dict, surface spot]
var run_i := -1
var run_max := 0.0
var spot_road := Transform3D.IDENTITY
var spot_off := Vector3.ZERO
var fails := 0


func _initialize() -> void:
	game = load("res://scenes/slice.tscn").instantiate()
	root.add_child(game)


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		fails += 1


func _physics_process(dt: float) -> bool:
	if car == null:
		car = game.car
		if car == null:
			return false
		_static_checks()
		spot_road = game.landmarks.spawn
		spot_off = _find_surface(Surfaces.MAGREDI)
		runs = [
			["stock, asphalt", {}, false],
			["road tyres, asphalt", {"tyres": "road_tyres"}, false],
			["overdrive, asphalt", {"gearbox": "overdrive"}, false],
			["low range, asphalt", {"gearbox": "low_range"}, false],
			["stock, magredi", {}, true],
			["mud tyres, magredi", {"tyres": "mud_tyres"}, true],
			["4x4 + all-terrain, magredi", {"tyres": "all_terrain", "drivetrain": "four_by_four"}, true],
		]
		stage = 1
		return false
	match stage:
		1:
			# pickup: put the car next to the first cache, stopped
			var id: String = game.caches.caches.keys()[0]
			var p: Vector3 = game.caches.caches[id].pos
			_place(Transform3D(Basis.IDENTITY, p + Vector3(3, 0, 0)))
			stage = 2
			timer = 0.0
		2:
			timer += dt
			if timer > 1.5:
				var id: String = game.caches.caches.keys()[0]
				var part: String = game.caches.caches[id].part
				_check(game.progress.is_found(id) and game.progress.owns(part), "stopping at the %s cache picks the part up" % part)
				stage = 3
				_next_run()
		3:
			timer += dt
			Input.action_press("accelerate")
			if timer <= 3.0:
				run_max = car.get_speed_kmh()
			if timer > 3.0:
				Input.action_release("accelerate")
				var r: Array = runs[run_i]
				print("  run  %-28s %5.1f km/h after 3 s (%s)" % [r[0], run_max, Surfaces.NAMES[car.current_surface]])
				runs[run_i].append(run_max)
				if run_i + 1 < runs.size():
					_next_run()
				else:
					_compare()
					_save_check()
					print("UPGRADES TEST %s (%d failures)" % ["PASSED" if fails == 0 else "FAILED", fails])
					quit(0 if fails == 0 else 1)
	return false


func _next_run() -> void:
	run_i += 1
	timer = 0.0
	run_max = 0.0
	var r: Array = runs[run_i]
	car.set_loadout_dict(r[1])
	car.condition.fuel = car.tuning.fuel_capacity
	if r[2]:
		_place(Transform3D(Basis.IDENTITY, spot_off))
	else:
		_place(spot_road)


func _place(xf: Transform3D) -> void:
	var w: SliceWorld = game.world
	xf.origin.y = w.height_at(xf.origin.x, xf.origin.z) + 0.9
	var st := car.get_state()
	st.transform = xf
	st.linear_velocity = Vector3.ZERO
	st.angular_velocity = Vector3.ZERO
	car.set_state(st)


func _find_surface(sid: int) -> Vector3:
	var w: SliceWorld = game.world
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 20000:
		var x := rng.randf_range(-w.half + 100, w.half - 100)
		var z := rng.randf_range(-w.half + 100, w.half - 100)
		var ok := true
		for k in 12:
			# a straight 120 m of that surface ahead (towards -Z), flat-ish
			var zz := z - k * 10.0
			if w.surface_at(x, zz) != sid or absf(w.height_at(x, zz) - w.height_at(x, z)) > 3.0:
				ok = false
				break
		if ok:
			return Vector3(x, 0, z)
	return Vector3.ZERO


func _static_checks() -> void:
	var c: PartCaches = game.caches
	print("caches placed: %d" % c.caches.size())
	var hamlet: Vector3 = game.landmarks.spawn.origin
	for id in c.caches:
		var p: Vector3 = c.caches[id].pos
		print("  %-14s at (%7.1f, %7.1f)  %5.0f m from the hamlet" % [id, p.x, p.z, Vector2(p.x - hamlet.x, p.z - hamlet.z).length()])
	var placed := 0
	for id in PartsCatalog.PARTS:
		if not PartsCatalog.is_stock(id) and not id in PlayerProgress.STARTER_PARTS:
			placed += 1
			_check(c.caches.has(id), "%s has a place in the world" % id)
	_check(c.caches.size() == placed, "every findable part placed once (%d)" % placed)
	# every part changes the tuning the way its description says
	var base := car.base_tuning
	var lo := VehicleLoadout.new()
	for id in PartsCatalog.PARTS:
		if PartsCatalog.is_stock(id):
			continue
		lo = VehicleLoadout.new()
		lo.fit(id)
		var t := lo.apply(base)
		_check(t.mass > base.mass or PartsCatalog.PARTS[id].kg == 0, "%s adds weight" % id)
	lo = VehicleLoadout.new()
	lo.fit("snorkel")
	_check(lo.apply(base).flood_depth > base.flood_depth, "snorkel raises wading depth")
	lo.fit("jerry_cans")
	_check(lo.apply(base).fuel_capacity == base.fuel_capacity + 20.0, "jerry cans add 20 l")
	lo.fit("bull_bar")
	_check(lo.apply(base).crop_drag_mult < 0.5, "bull bar halves crop drag")
	lo.fit("ballast")
	_check(lo.apply(base).wind_exposure < base.wind_exposure, "ballast cuts wind push")
	lo.fit("lift_kit")
	lo.fit("long_travel")
	_check(lo.part_in("suspension") == "long_travel", "one part per slot")
	# old save format still loads
	lo.from_dict({"snorkel": true, "light_bar": true, "all_terrain": false})
	_check(lo.has("snorkel") and lo.has("light_bar") and lo.part_in("tyres") == "stock_tyres", "old loadout format loads")
	var d := lo.to_dict()
	var lo2 := VehicleLoadout.new()
	lo2.from_dict(d)
	_check(lo2.to_dict() == d, "loadout round-trips")


func _compare() -> void:
	var top := {}
	for r in runs:
		top[r[0]] = r[3]
	_check(top["road tyres, asphalt"] >= top["stock, asphalt"] - 0.5, "road tyres no slower on asphalt")
	_check(top["low range, asphalt"] > top["stock, asphalt"], "low range pulls harder off the line")
	var lo := VehicleLoadout.new()
	lo.fit("low_range")
	_check(lo.apply(car.base_tuning).max_speed < car.base_tuning.max_speed * 0.7, "low range tops out lower")
	_check(top["mud tyres, magredi"] > top["stock, magredi"], "mud tyres faster on magredi")
	_check(top["4x4 + all-terrain, magredi"] > top["stock, magredi"], "4x4 faster on magredi")


func _save_check() -> void:
	var p := PlayerProgress.new()
	p.add_part("snorkel")
	p.mark_found("snorkel")
	p.loadout = {"intake": "snorkel"}
	p.car_transform = Transform3D(Basis(Vector3.UP, 0.7), Vector3(10, 20, 30))
	p.has_car_transform = true
	var q := PlayerProgress.new()
	q.from_dict(JSON.parse_string(JSON.stringify(p.to_dict())))
	_check(q.owns("snorkel") and q.is_found("snorkel") and q.loadout == p.loadout, "progress round-trips through JSON")
	_check(q.car_transform.origin.is_equal_approx(Vector3(10, 20, 30)) and absf(q.car_transform.basis.get_euler().y - 0.7) < 0.01, "car position round-trips")
	_check(q.owns("all_terrain") and q.owns("roof_rack"), "starter parts owned")

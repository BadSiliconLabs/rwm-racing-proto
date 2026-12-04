## Screenshot tour of the slice (needs a display / xvfb).
##   godot --path . -s res://tests/slice_screens.gd -- <out_dir>
extends SceneTree

var game: Node
var car: ArcadeVehicle
var out_dir := "user://slice_shots"
var shots: Array = []
var idx := -1
var timer := 0.0
var steer_actions: Array = []


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	game = load("res://scenes/slice.tscn").instantiate()
	root.add_child(game)


func _setup_list() -> void:
	var w: SliceWorld = game.world
	var lm: Landmarks = game.landmarks
	var sp: Transform3D = lm.spawn
	var mono: Vector3 = lm.monolith_pos
	var rock: Vector3 = lm.floating_rock_pos
	var deep := _find(w, Surfaces.DEEP_WATER, sp.origin)
	var gravel := _find(w, Surfaces.GRAVEL, deep)
	shots = [
		# name, position, yaw toward, hour, actions, wait, extra
		["01_hamlet_morning", sp.origin, sp.origin - sp.basis.z * 50.0, 10.5, [], 1.5, ""],
		["02_hamlet_services", sp.origin + sp.basis.z * 5.0, sp.origin - sp.basis.z * 30.0, 16.0, [], 1.5, "cam_far"],
		["03_tagliamento_fog", gravel, deep, 7.2, ["accelerate"], 2.5, ""],
		["04_river_crossing", deep - (deep - gravel).normalized() * 18.0, deep, 12.0, ["accelerate"], 2.2, "snorkel"],
		["05_magredi_monolith", mono + Vector3(70, 0, 60), mono, 17.6, ["accelerate"], 2.0, ""],
		["06_floating_rock", rock + Vector3(60, 0, 55), rock, 14.0, ["accelerate"], 1.6, ""],
		["07_night_lights", sp.origin, sp.origin - sp.basis.z * 50.0, 22.5, ["accelerate"], 2.0, "lightbar"],
		["08_pixel_off", mono + Vector3(70, 0, 60), mono, 17.6, ["accelerate"], 2.0, "nopixel"],
		["10_country_road", _road_point("secondary", false, 0), _road_point("secondary", false, 12), 15.5, [], 1.5, "cam_far"],
		["11_bridge", _feature("br", -45, 0), _feature("br", 0, 0), 13.0, [], 1.5, "cam_far"],
		["12_bridge_side", _feature("br", 0, 1) + _side("br", 45.0), _feature("br", 0, 1), 16.0, [], 1.5, "cam_far"],
		["13_ford", _feature("fd", -14, 0), _feature("fd", 0, 0), 11.0, [], 1.5, "cam_far"],
		["14_junction", _junction(-22.0), _junction(0.0), 12.0, [], 1.5, "cam_far"],
		["15_canal_quarry", rock + Vector3(-90, 0, 40), rock + Vector3(-10, 0, -20), 15.0, [], 1.5, "cam_far"],
		["16_maize", _crop_spot(1, 0.0), _crop_spot(1, 40.0), 10.5, [], 1.6, "cam_far"],
		["17_wheat", _crop_spot(2, 0.0), _crop_spot(2, 40.0), 17.0, [], 1.6, "cam_far"],
		["18_poplars", _poplar_spot(-25.0), _poplar_spot(0.0), 9.5, [], 1.6, "cam_far"],
		["20_village", _village(36.0), _village(0.0), 11.0, [], 1.6, "cam_far"],
		["09_garage", lm.workshop_zone.global_position, lm.workshop_zone.global_position + Vector3(1, 0, 0), 11.0, [], 1.0, "garage"],
	]


## Just outside a field of the given crop type near the hamlet, looking along it.
func _crop_spot(kind: int, ahead: float) -> Vector3:
	var w: SliceWorld = game.world
	var cg: PackedByteArray = w.crop_grid
	var sp: Vector3 = game.landmarks.spawn.origin
	var best := Vector2i(-1, -1)
	var bd := INF
	for gz in range(2, w.grid - 2, 3):
		for gx in range(2, w.grid - 2, 3):
			var k := (gz * w.grid + gx) * 3
			if cg[k] != kind:
				continue
			# field edge: the cell 3 cells west has no crop
			if cg[(gz * w.grid + gx - 3) * 3] != 0:
				continue
			var p := Vector3(gx * w.spacing - w.half, 0, gz * w.spacing - w.half)
			var d := Vector2(p.x - sp.x, p.z - sp.z).length()
			if d > 100.0 and d < bd:
				bd = d
				best = Vector2i(gx, gz)
	if best.x < 0:
		return sp
	var pos := Vector3(best.x * w.spacing - w.half - 7.0, 0, best.y * w.spacing - w.half)
	return pos + Vector3(0, 0, -ahead)


func _poplar_spot(back: float) -> Vector3:
	var t: PackedFloat32Array = game.world.trees
	var sp: Vector3 = game.landmarks.spawn.origin
	var best := Vector3.ZERO
	var bd := INF
	for i in range(0, t.size(), 4):
		if int(t[i + 2]) != 0:
			continue
		var d := Vector2(t[i] - sp.x, t[i + 1] - sp.z).length()
		if d > 150.0 and d < bd:
			bd = d
			best = Vector3(t[i], 0, t[i + 1])
	return best + Vector3(back, 0, back * 0.6)


## Looking at the densest cluster of town buildings from `back` metres away.
func _village(back: float) -> Vector3:
	var list: Array = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "buildings.json"))
	var best: Dictionary = list[0]
	var bn := -1
	for b in list:
		var n := 0
		for o in list:
			if Vector2(o.x - b.x, o.z - b.z).length() < 45.0:
				n += 1
		if n > bn:
			bn = n
			best = b
	return Vector3(best.x, 0, best.z) + Vector3(back * 0.8, 0, back * 0.6)


var _roads_cache: Array = []


func _roads() -> Array:
	if _roads_cache.is_empty():
		_roads_cache = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "roads.json"))
	return _roads_cache


## Point `offset` samples before/after the middle of the longest bridge ("br") or a ford ("fd").
## `which` picks the n-th candidate (longest first).
func _feature(key: String, offset: int, which: int) -> Vector3:
	var cands := []
	for r in _roads():
		for f in r.get(key, []):
			cands.append([int(f[1]) - int(f[0]), r, f])
	cands.sort_custom(func(x, y): return x[0] > y[0])
	if cands.is_empty():
		return game.landmarks.spawn.origin
	var c: Array = cands[mini(which, cands.size() - 1)]
	var p: Array = c[1].p
	var mid := (int(c[2][0]) + int(c[2][1])) / 2 + offset
	mid = clampi(mid, 0, p.size() / 3 - 1)
	return Vector3(p[mid * 3], 0, p[mid * 3 + 2])


## Sideways offset from a bridge, to look at it from the riverbed.
func _side(key: String, dist: float) -> Vector3:
	var a := _feature(key, -3, 1)
	var b := _feature(key, 3, 1)
	var t := (b - a).normalized()
	return Vector3(-t.z, 0, t.x) * dist


## A view toward the busiest junction near the hamlet.
func _junction(back: float) -> Vector3:
	var js: Array = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "junctions.json"))
	var sp: Vector3 = game.landmarks.spawn.origin
	var best: Dictionary = js[0]
	for j in js:
		if Vector2(j.x - sp.x, j.z - sp.z).length() < Vector2(best.x - sp.x, best.z - sp.z).length():
			best = j
	return Vector3(best.x, 0, best.z) + Vector3(back * 0.7, 0, back * 0.7)


## A point on a road (optionally where it crosses water), offset along it by `ahead` samples.
func _road_point(kind: String, over_water: bool, ahead: int) -> Vector3:
	var w: SliceWorld = game.world
	var roads: Array = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "roads.json"))
	var sp: Vector3 = game.landmarks.spawn.origin
	for r in roads:
		if kind != "" and r.k != kind:
			continue
		var p: Array = r.p
		var n := p.size() / 3
		if n < 80:
			continue
		for i in range(30, n - 30):
			var x: float = p[i * 3]
			var z: float = p[i * 3 + 2]
			var wet := w.water_level_at(x, z) > -1.0e9
			if over_water != wet:
				continue
			if not over_water and Vector2(x - sp.x, z - sp.z).length() < 300.0:
				continue
			var j := clampi(i + ahead, 0, n - 1)
			return Vector3(p[j * 3], 0, p[j * 3 + 2])
	return sp


func _find(w: SliceWorld, s: int, near: Vector3) -> Vector3:
	var best := INF
	var out := near
	for z in range(-1000, 1000, 5):
		for x in range(-1000, 1000, 5):
			if w.surface_at(x, z) == s:
				var d := Vector2(x - near.x, z - near.z).length()
				if d < best:
					best = d
					out = Vector3(x, 0, z)
	return out


func _physics_process(dt: float) -> bool:
	if car == null:
		car = game.car
		if car == null:
			return false
		_setup_list()
		_next()
		return false
	timer -= dt
	if timer <= 0.0:
		_capture()
		_next()
	return false


func _next() -> void:
	idx += 1
	if idx >= shots.size():
		quit()
		return
	var s: Array = shots[idx]
	var w: SliceWorld = game.world
	var pos: Vector3 = s[1]
	var look: Vector3 = s[2]
	var dir := (look - pos)
	dir.y = 0.0
	var yaw := atan2(-dir.x, -dir.z)
	car.repair_all()
	car.set_loadout("snorkel", s[6] == "snorkel")
	car.set_loadout("light_bar", s[6] == "lightbar")
	car.set_loadout("all_terrain", s[6] == "lightbar")
	var st := car.get_state()
	st.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, w.height_at(pos.x, pos.z) + 0.8, pos.z))
	st.linear_velocity = Vector3.ZERO
	st.angular_velocity = Vector3.ZERO
	st.lights_on = s[6] == "lightbar"
	st.condition = car.condition.to_dict()
	st.loadout = car.loadout.to_dict()
	car.set_state(st)
	game.streamer.prime(pos)
	game.time_weather.hours = s[3]
	game.time_weather.paused = true
	game.camera.snap()
	game._set_pixel_mode(s[6] != "nopixel")
	game.camera._preset = 1 if s[6] == "cam_far" else 0
	car.lights_on = s[6] == "lightbar"
	for a in ["accelerate", "brake", "steer_left", "steer_right"]:
		if a in s[4]:
			Input.action_press(a)
		else:
			Input.action_release(a)
	if s[6] == "garage":
		game.garage.open_panel.call_deferred()
	else:
		game.garage.visible = false
	timer = s[5]


func _capture() -> void:
	var s: Array = shots[idx]
	var img := root.get_texture().get_image()
	img.save_png("%s/%s.png" % [out_dir, s[0]])
	print("saved ", s[0])

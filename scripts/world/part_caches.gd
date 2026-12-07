## Parts lying around the world, waiting to be found: in a wrecked car at the
## end of a track, under a tarp, in a lean-to shed. Drive up, stop, and the part
## goes in the boot; the mechanic fits it at the workshop.
##
## Places are picked from the baked data, deterministically, so every player
## (and every client in multiplayer) finds the same part in the same place:
## dead-end tracks, spread out, better parts further from the hamlet. A few
## parts have their own logic (the snorkel near the river, the light bar by
## the monolith).
class_name PartCaches
extends Node3D

signal part_found(part_id: String, cache_id: String)

const PICKUP_RADIUS := 7.0
const PICKUP_SPEED := 4.0       ## m/s: you have to stop (or nearly)
const MIN_SPACING := 140.0
## Parts placed in the world, roughly from easy (close) to far.
const ORDER := ["fog_lamps", "road_tyres", "bull_bar", "lift_kit", "jerry_cans", "skid_plates",
		"ballast", "low_range", "overdrive", "mud_tyres", "four_by_four", "forestry_bar", "long_travel"]

var world: SliceWorld
var landmarks: Landmarks
var progress: PlayerProgress
var vehicle: ArcadeVehicle
## cache id -> {part, pos (Vector3), kind, node, loot (Node3D)}
var caches := {}


func build(w: SliceWorld, lm: Landmarks, prog: PlayerProgress) -> void:
	world = w
	landmarks = lm
	progress = prog
	var spots := place_spots()
	for part in spots:
		var pos: Vector3 = spots[part]
		var kind := int(abs(hash(part))) % 3
		var c := {"part": part, "pos": pos, "kind": kind}
		_build_cache(c)
		caches[part] = c
		if progress.is_found(part):
			_empty(c)


## Where each part is: {part_id: Vector3}. Needs only `world` (the map
## editor calls it too). Spots set by hand in the editor (meta "caches") win.
func place_spots() -> Dictionary:
	var out := {}
	var hamlet := Vector3.ZERO
	var p := world.poi("hamlet")
	if not p.is_empty():
		hamlet = Vector3(p.x, 0, p.z)
	var cands := _dead_ends()
	# special spots first
	var mono := world.poi("monolith")
	if not mono.is_empty():
		out["light_bar"] = _dry_near(Vector3(mono.x, 0, mono.z), 22.0)
	var pit := world.poi("floating_rock")
	if not pit.is_empty():
		var rp := Vector3(pit.x, 0, pit.z)
		var r := sqrt(float(pit.get("pit_area_m2", 2000.0)) / PI) + 14.0
		# the floating stone lies at the edge of the pit the rock came out of
		out["floating_stone"] = _dry_near(rp + (hamlet - rp).normalized() * r, 6.0)
	# the snorkel: the dead end closest to deep water, not too far from home
	var best := -1
	var best_score := INF
	for i in cands.size():
		var wd := _water_distance(cands[i])
		if wd > 45.0:
			continue
		var score := cands[i].distance_to(hamlet) + wd * 4.0
		if score < best_score:
			best_score = score
			best = i
	if best >= 0:
		out["snorkel"] = cands[best]
		cands.remove_at(best)
	# spread the rest out: greedy, in a fixed pseudo-random order
	var order := range(cands.size())
	order.sort_custom(func(a, b): return _h(cands[a]) < _h(cands[b]))
	var picked: Array[Vector3] = []
	for v in out.values():
		picked.append(v)
	var chosen: Array[Vector3] = []
	for i in order:
		var c: Vector3 = cands[i]
		if c.distance_to(hamlet) < 140.0:
			continue
		var ok := true
		for q in picked:
			if Vector2(q.x - c.x, q.z - c.z).length() < MIN_SPACING:
				ok = false
				break
		if ok:
			picked.append(c)
			chosen.append(c)
		if chosen.size() >= ORDER.size():
			break
	chosen.sort_custom(func(a, b): return a.distance_to(hamlet) < b.distance_to(hamlet))
	for i in mini(chosen.size(), ORDER.size()):
		out[ORDER[i]] = chosen[i]
	var manual: Dictionary = world.meta.get("caches", {})
	for k in manual:
		if PartsCatalog.PARTS.has(k):
			out[k] = Vector3(float(manual[k].x), 0, float(manual[k].z))
	for k in out:
		var v: Vector3 = out[k]
		v.y = world.height_at(v.x, v.z)
		out[k] = v
	return out


func _h(v: Vector3) -> int:
	return int(abs(hash(Vector2i(int(v.x), int(v.z))))) % 100003


## Ends of gravel tracks that lead nowhere (no other road within 12 m).
func _dead_ends() -> Array[Vector3]:
	var out: Array[Vector3] = []
	var path := SliceWorld.DIR + "roads.json"
	if not FileAccess.file_exists(path):
		return out
	var roads = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(roads) != TYPE_ARRAY:
		return out
	const CELL := 12.0
	var grid := {}
	for ri in roads.size():
		var pts: Array = roads[ri].p
		for i in range(0, pts.size() / 3):
			var key := Vector2i(int(floor(pts[i * 3] / CELL)), int(floor(pts[i * 3 + 2] / CELL)))
			if not grid.has(key):
				grid[key] = {}
			grid[key][ri] = true
	for ri in roads.size():
		var r: Dictionary = roads[ri]
		if r.k != "track":
			continue
		var pts: Array = r.p
		var n := pts.size() / 3
		if n < 2:
			continue
		for e in [0, n - 1]:
			var x: float = pts[e * 3]
			var z: float = pts[e * 3 + 2]
			if not world.in_bounds(x, z, 40.0):
				continue
			var alone := true
			var k0 := Vector2i(int(floor(x / CELL)), int(floor(z / CELL)))
			for dx in [-1, 0, 1]:
				for dz in [-1, 0, 1]:
					for other in grid.get(k0 + Vector2i(dx, dz), {}):
						if other != ri:
							alone = false
			if not alone:
				continue
			# a few metres back from the very end, beside the track
			var j := clampi(e + (3 if e == 0 else -3), 0, n - 1)
			var dir := Vector3(x - pts[j * 3], 0, z - pts[j * 3 + 2]).normalized()
			var side := dir.cross(Vector3.UP)
			var c := Vector3(x, 0, z) - dir * 3.0 + side * 4.5
			if world.water_level_at(c.x, c.z) > world.height_at(c.x, c.z) - 0.2:
				continue
			out.append(c)
	return out


func _water_distance(c: Vector3) -> float:
	for r: float in [5.0, 10.0, 20.0, 30.0, 45.0]:
		for i in 12:
			var a := TAU * i / 12.0
			var q: Vector3 = c + Vector3(cos(a), 0, sin(a)) * r
			if world.water_level_at(q.x, q.z) > world.height_at(q.x, q.z) + 0.3:
				return r
	return INF


func _dry_near(c: Vector3, r: float) -> Vector3:
	for k in range(0, 24):
		var a := TAU * k / 8.0 + 0.3
		var rr := r + 6.0 * float(k / 8)
		var q: Vector3 = c + Vector3(cos(a), 0, sin(a)) * rr
		if world.water_level_at(q.x, q.z) < world.height_at(q.x, q.z) - 0.2:
			return q
	return c


# --- visuals -------------------------------------------------------------------------
func _build_cache(c: Dictionary) -> void:
	var root := Node3D.new()
	root.name = "Cache_" + c.part
	add_child(root)
	var pos: Vector3 = c.pos
	var yaw := float(_h(pos) % 628) / 100.0
	root.transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	world.clear_crops_around(pos, root.basis, 3.0, 3.0, 2.0)
	var rust := _mat(Color(0.45, 0.25, 0.14))
	var wood := _mat(Color(0.42, 0.3, 0.18))
	var tarp := _mat(Color(0.2, 0.32, 0.38))
	var loot := Node3D.new()
	loot.name = "Loot"
	match int(c.kind):
		0:
			# a wrecked car: low shell, no wheels, sunk on one side
			var shell := Node3D.new()
			root.add_child(shell)
			shell.rotation = Vector3(0.05, 0.0, 0.09)
			_box(shell, Vector3(1.6, 0.6, 3.4), Vector3(0, 0.25, 0), rust, true)
			_box(shell, Vector3(1.4, 0.45, 1.7), Vector3(0, 0.78, 0.25), _mat(Color(0.3, 0.2, 0.14)), false)
			_box(shell, Vector3(0.3, 0.06, 0.4), Vector3(0.4, 1.03, 0.7), _mat(Color(0.5, 0.48, 0.45)), false)
			# the part: a crate leaning on the open boot
			root.add_child(loot)
			_box(loot, Vector3(0.9, 0.55, 0.7), Vector3(1.4, 0.27, 1.3), wood, false)
		1:
			# a lean-to shed with a crate inside
			var shed := Node3D.new()
			root.add_child(shed)
			for x: float in [-1.8, 1.8]:
				for z: float in [-1.3, 1.3]:
					_box(shed, Vector3(0.14, 2.4, 0.14), Vector3(x, 1.2, z), wood, false)
			var roof := _box(shed, Vector3(4.2, 0.08, 3.2), Vector3(0, 2.45, 0), _mat(Color(0.5, 0.5, 0.48)), false)
			roof.rotation.x = 0.12
			_box(shed, Vector3(3.8, 1.4, 0.08), Vector3(0, 0.7, 1.35), wood, true)
			root.add_child(loot)
			_box(loot, Vector3(1.0, 0.6, 0.8), Vector3(-0.6, 0.3, 0.2), wood, false)
		_:
			# a tarp over something, weighed down with tyres
			root.add_child(loot)
			var t := _box(loot, Vector3(1.8, 0.9, 1.3), Vector3(0, 0.4, 0), tarp, false)
			t.rotation.z = 0.06
			for x: float in [-1.1, 1.1]:
				var tyre := MeshInstance3D.new()
				var cm := CylinderMesh.new()
				cm.top_radius = 0.32
				cm.bottom_radius = 0.32
				cm.height = 0.2
				cm.radial_segments = 8
				tyre.mesh = cm
				tyre.material_override = _mat(Color(0.08, 0.08, 0.08))
				tyre.position = Vector3(x, 0.1, 0.6)
				root.add_child(tyre)
	# a hurricane lamp hanging on a post: the only sign from afar, mostly at night
	var post := _box(root, Vector3(0.1, 1.9, 0.1), Vector3(-1.4, 0.95, -1.4), wood, false)
	post.name = "Post"
	var lamp_mat := _mat(Color(1.0, 0.75, 0.35))
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(1.0, 0.7, 0.3)
	lamp_mat.emission_energy_multiplier = 2.5
	_box(loot, Vector3(0.18, 0.24, 0.18), Vector3(-1.4, 1.75, -1.4), lamp_mat, false)
	var light := OmniLight3D.new()
	light.position = Vector3(-1.4, 1.75, -1.4)
	light.omni_range = 7.0
	light.light_energy = 1.2
	light.light_color = Color(1.0, 0.72, 0.4)
	light.distance_fade_enabled = true
	light.distance_fade_begin = 50.0
	light.distance_fade_length = 20.0
	loot.add_child(light)
	c.node = root
	c.loot = loot
	# small things: only drawn within 300 m (the lamp's light fades at 70 m anyway)
	for g in root.find_children("*", "GeometryInstance3D", true, false):
		(g as GeometryInstance3D).visibility_range_end = 300.0


## Show or hide each cache's loot to match the progress (after a reset).
func refresh() -> void:
	for id in caches:
		var loot: Node3D = caches[id].get("loot")
		if loot:
			loot.visible = not progress.is_found(id)


func _empty(c: Dictionary) -> void:
	var loot: Node3D = c.get("loot")
	if loot:
		loot.visible = false


func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, collide: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	if collide:
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		cs.shape = bs
		body.add_child(cs)
		mi.add_child(body)
	return mi


func _mat(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 1.0
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return m


# --- pickup ----------------------------------------------------------------------------
func _physics_process(_dt: float) -> void:
	if vehicle == null or progress == null:
		return
	if vehicle.linear_velocity.length() > PICKUP_SPEED:
		return
	var vp := vehicle.global_position
	for id in caches:
		var c: Dictionary = caches[id]
		if progress.is_found(id):
			continue
		var p: Vector3 = c.pos
		if Vector2(p.x - vp.x, p.z - vp.z).length() < PICKUP_RADIUS and absf(p.y - vp.y) < 4.0:
			progress.mark_found(id)
			progress.add_part(c.part)
			_empty(c)
			part_found.emit(c.part, id)


## For the radio and tests: where a part is (Vector3.INF if not placed).
func position_of(part_id: String) -> Vector3:
	return caches[part_id].pos if caches.has(part_id) else Vector3.INF

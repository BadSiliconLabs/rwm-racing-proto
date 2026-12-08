## Hand-placed (procedurally built) places of the slice: the hamlet with its
## petrol station and workshop, the monolith, and the floating rock.
class_name Landmarks
extends Node3D

var world: SliceWorld
var fuel_zone: Area3D                  ## Spilimbergo's
var fuel_zones: Array[Area3D] = []     ## every petrol station on the map
var workshop_zone: Area3D
var monolith_pos := Vector3.ZERO
## Every strange place (monoliths, the floating rock): poi key -> position.
var strange_places := {}
var floating_rock_pos := Vector3.ZERO
var spawn := Transform3D.IDENTITY
var hamlet_name := ""

var _rock: Node3D
var _rock_base_y := 0.0
var _t := 0.0
## Set by the game: at night the strange places wake up a little.
var time_weather: TimeWeather
var _night := 0.0
var _seams: Array[StandardMaterial3D] = []
var _mono_lights: Array[OmniLight3D] = []
var _wisps: Array[MeshInstance3D] = []
var _wisp_mat: StandardMaterial3D


func build(w: SliceWorld) -> void:
	world = w
	_build_hamlet()
	_build_monolith("monolith")
	for key in world.meta.get("pois", {}):
		if key.begins_with("monolith_"):
			_build_monolith(key)
	_build_floating_rock()
	strange_places["floating_rock"] = floating_rock_pos
	for key in world.meta.get("pois", {}):
		if key.begins_with("sky_island_"):
			_build_sky_island(key)
	var n0 := get_child_count()
	_build_town_signs()
	_build_direction_signs()
	_fade_out(n0, 250.0)        # signs: small, many; only drawn near the car
	n0 = get_child_count()
	for t in world.meta.get("towns", []):
		if t.has("pump"):
			var q: Array = t.pump
			var pos := Vector3(q[0], 0, q[1])
			world.clear_crops_around(pos, Basis.IDENTITY, 12.0, 12.0, 2.0)
			_petrol_station(pos, Vector3(q[2], 0, q[3]), Vector3(q[4], 0, q[5]))
	_fade_out(n0, 500.0)


func _process(dt: float) -> void:
	_t += dt
	if _rock:
		_rock.position.y = _rock_base_y + sin(_t * 0.35) * 0.7
		_rock.rotation.y += dt * 0.03
	# night: seams brighten and pulse, a faint glow, pale lights under the rock
	var target := 1.0 if time_weather and time_weather.is_night() else 0.0
	_night = move_toward(_night, target, dt * 0.05)
	var pulse := 0.5 + 0.5 * sin(_t * 0.7)
	for m in _seams:
		m.emission_energy_multiplier = lerpf(1.4, 4.5 + 2.0 * pulse, _night)
	for l in _mono_lights:
		l.visible = _night > 0.02
		l.light_energy = _night * (0.9 + 0.5 * pulse)
	if _wisp_mat:
		_wisp_mat.albedo_color.a = _night * 0.85
		_wisp_mat.emission_energy_multiplier = 2.0 * _night
		for i in _wisps.size():
			var w := _wisps[i]
			w.visible = _night > 0.02
			var a := _t * (0.05 + 0.013 * i) + i * 1.7
			var r := 6.0 + 5.0 * sin(_t * 0.09 + i)
			w.position = floating_rock_pos + Vector3(cos(a) * r, -16.0 + 7.0 * sin(_t * 0.13 + i * 2.1), sin(a) * r)


# =============================================================================
# Hamlet
# =============================================================================
func _road_direction(center: Vector3) -> Vector3:
	# principal axis of the asphalt pixels around the point
	var sxx := 0.0
	var szz := 0.0
	var sxz := 0.0
	var count := 0
	for dz in range(-30, 31, 2):
		for dx in range(-30, 31, 2):
			if world.surface_at(center.x + dx, center.z + dz) == Surfaces.ASPHALT:
				sxx += dx * dx
				szz += dz * dz
				sxz += dx * dz
				count += 1
	if count < 4:
		return Vector3(0, 0, -1)
	var angle := 0.5 * atan2(2.0 * sxz, sxx - szz)
	return Vector3(cos(angle), 0, sin(angle)).normalized()


## Start on the road itself: the centre line point ~40 m before the hamlet,
## facing along the road toward it.
func _road_spawn(c: Vector3, along: Vector3) -> Transform3D:
	var fallback := Transform3D(Basis.looking_at(along, Vector3.UP), c + Vector3.UP - along * 40.0)
	var roads = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "roads.json"))
	if typeof(roads) != TYPE_ARRAY:
		return fallback
	var best := INF
	var best_p: Array = []
	var best_i := 0
	for r in roads:
		if r.k == "track":
			continue
		var p: Array = r.p
		for i in range(0, p.size() / 3):
			var d := Vector2(float(p[i * 3]) - c.x, float(p[i * 3 + 2]) - c.z).length_squared()
			if d < best:
				best = d
				best_p = p
				best_i = i
	if best_p.is_empty():
		return fallback
	var n := best_p.size() / 3
	# walk back ~40 m along the road (2 m samples), whichever end has room
	var dir := -1 if best_i >= 20 else 1
	var j := clampi(best_i + dir * 20, 0, n - 1)
	var k := clampi(j - dir, 0, n - 1)
	var pos := Vector3(best_p[j * 3], best_p[j * 3 + 1] + 1.0, best_p[j * 3 + 2])
	var nxt := Vector3(best_p[k * 3], best_p[j * 3 + 1] + 1.0, best_p[k * 3 + 2])
	var fwd := (nxt - pos)
	fwd.y = 0.0
	if fwd.length() < 0.01:
		return fallback
	return Transform3D(Basis.looking_at(fwd.normalized(), Vector3.UP), pos)


func _ground(x: float, z: float) -> float:
	return world.height_at(x, z)


func _footprint_min(center: Vector3, half_x: float, half_z: float, basis: Basis) -> float:
	var m := INF
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var p := center + basis.x * half_x * sx + basis.z * half_z * sz
			m = minf(m, _ground(p.x, p.z))
	return minf(m, _ground(center.x, center.z))


func _build_hamlet() -> void:
	var p := world.poi("hamlet")
	hamlet_name = p.get("name", "Hamlet")
	var c := Vector3(p.x, 0, p.z)
	c.y = _ground(c.x, c.z)
	var along := _road_direction(c)
	var side := along.cross(Vector3.UP).normalized()
	spawn = _road_spawn(c, along)

	var wall_cols := [Color(0.86, 0.8, 0.66), Color(0.82, 0.7, 0.56), Color(0.9, 0.86, 0.76), Color(0.78, 0.74, 0.66), Color(0.84, 0.66, 0.5)]
	var roof_col := Color(0.62, 0.3, 0.2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	# houses along both sides of the road
	for i in range(-5, 6):
		for sgn: float in [-1.0, 1.0]:
			if i == 0 or (i == 1 and sgn > 0) or (i == -1 and sgn < 0):
				continue   # leave space for the services
			if rng.randf() < 0.2:
				continue
			var size := Vector3(rng.randf_range(7, 10), rng.randf_range(5.5, 8.0), rng.randf_range(7, 11))
			var hb := Basis.looking_at(along, Vector3.UP)
			# start close to the road and step back until clear of the asphalt
			var pos := c + along * (i * 15.0 + rng.randf_range(-2, 2)) + side * sgn * (10.0 + rng.randf_range(0.0, 2.0))
			pos = _clear_of_road(pos, hb, size.x * 0.5, size.z * 0.5, side * sgn)
			if world.surface_at(pos.x, pos.z) in [Surfaces.WATER, Surfaces.DEEP_WATER]:
				continue
			_house(pos, along, size, wall_cols[rng.randi() % wall_cols.size()], roof_col, rng.randf() < 0.3)
	# petrol station on one side, workshop on the other
	var ab := Basis.looking_at(along, Vector3.UP)
	var fuel_pos := _clear_of_road(c + side * 13.0 + along * 4.0, ab, 6.0, 7.0, side)
	_petrol_station(fuel_pos, along, side)
	var shop_pos := _clear_of_road(c - side * 15.0 - along * 10.0, Basis.looking_at(side, Vector3.UP), 6.5, 5.0, -side)
	_workshop(shop_pos, along, side)
	# bell tower behind the houses
	var tower_pos := _clear_of_road(c - side * 30.0 + along * 22.0, ab, 2.5, 2.5, -side)
	_bell_tower(tower_pos, along)
	# town signs at both ends
	for sgn: float in [-1.0, 1.0]:
		var sp := c + along * sgn * 85.0 + side * 6.0
		_town_sign(sp, along * -sgn)


func _static_box(parent: Node3D, size: Vector3, xf: Transform3D, mat: Material, collide := true) -> MeshInstance3D:
	# buildings and other solid things keep crops 4 m away
	if collide and world and size.x > 1.5 and size.z > 1.5:
		world.clear_crops_around(xf.origin, xf.basis, size.x * 0.5, size.z * 0.5, 20.0)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.transform = xf
	parent.add_child(mi)
	if collide:
		var body := StaticBody3D.new()
		body.transform = xf
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		cs.shape = bs
		body.add_child(cs)
		parent.add_child(body)
	return mi


func _mat(c: Color, rough := 0.9) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m


func _roof(parent: Node3D, size: Vector3, xf: Transform3D, mat: Material) -> void:
	# simple gable roof: a prism along the building's long axis
	var pm := PrismMesh.new()
	pm.size = Vector3(size.x + 0.6, size.y, size.z + 0.6)
	var mi := MeshInstance3D.new()
	mi.mesh = pm
	mi.material_override = mat
	mi.transform = xf
	parent.add_child(mi)


## True when a rectangle (plus a margin) touches the road.
func _blocks_road(center: Vector3, basis: Basis, half_x: float, half_z: float, margin := 2.0) -> bool:
	for sx in range(-2, 3):
		for sz in range(-2, 3):
			var p := center + basis.x * (half_x + margin) * sx * 0.5 + basis.z * (half_z + margin) * sz * 0.5
			if world.surface_at(p.x, p.z) == Surfaces.ASPHALT:
				return true
	return false


## Push a building away from the road along `out` until it is clear.
func _clear_of_road(center: Vector3, basis: Basis, half_x: float, half_z: float, out: Vector3) -> Vector3:
	var p := center
	for i in 12:
		if not _blocks_road(p, basis, half_x, half_z):
			return p
		p += out * 2.0
	return p


func _house(pos: Vector3, along: Vector3, size: Vector3, wall: Color, roof: Color, shutters_green: bool) -> void:
	var b := Basis.looking_at(along, Vector3.UP)
	if _blocks_road(pos, b, size.x * 0.5, size.z * 0.5):
		return
	var base := _footprint_min(pos, size.x * 0.5, size.z * 0.5, b) - 0.6
	var h := size.y + 0.6
	var xf := Transform3D(b, Vector3(pos.x, base + h * 0.5, pos.z))
	_static_box(self, Vector3(size.x, h, size.z), xf, _mat(wall))
	_roof(self, Vector3(size.x, 2.2, size.z), Transform3D(b, Vector3(pos.x, base + h + 1.1, pos.z)), _mat(roof))
	# windows with shutters on the road side
	var shutter := _mat(Color(0.3, 0.42, 0.3) if shutters_green else Color(0.45, 0.32, 0.22))
	var glass := _mat(Color(0.15, 0.17, 0.2), 0.3)
	for fl: float in [1.6, 4.2]:
		if fl > size.y - 1.0:
			continue
		for wx: float in [-size.x * 0.25, size.x * 0.25]:
			for sgn: float in [-1.0, 1.0]:
				var face := b.x.cross(Vector3.UP).normalized() * sgn
				var wpos := Vector3(pos.x, base + 0.6 + fl, pos.z) + b.x * wx + face * (size.z * 0.5 + 0.02)
				_static_box(self, Vector3(0.8, 1.1, 0.05), Transform3D(b, wpos), glass, false)
				_static_box(self, Vector3(0.35, 1.15, 0.06), Transform3D(b, wpos + b.x * 0.6), shutter, false)
				_static_box(self, Vector3(0.35, 1.15, 0.06), Transform3D(b, wpos - b.x * 0.6), shutter, false)


func _petrol_station(pos: Vector3, along: Vector3, side: Vector3) -> void:
	var b := Basis.looking_at(along, Vector3.UP)
	var g := _ground(pos.x, pos.z)
	var white := _mat(Color(0.92, 0.92, 0.9))
	var accent := _mat(Color(0.85, 0.55, 0.1))
	# forecourt slab, canopy on four posts, two pumps, a kiosk
	_static_box(self, Vector3(12, 0.3, 14), Transform3D(b, Vector3(pos.x, g + 0.05, pos.z)), _mat(Color(0.45, 0.45, 0.46)), false)
	for sx: float in [-4.5, 4.5]:
		for sz: float in [-5.0, 5.0]:
			var pp := pos + b.x * sx + b.z * sz
			_static_box(self, Vector3(0.35, 4.6, 0.35), Transform3D(b, Vector3(pp.x, g + 2.3, pp.z)), white)
	_static_box(self, Vector3(11, 0.6, 13), Transform3D(b, Vector3(pos.x, g + 4.9, pos.z)), white, false)
	_static_box(self, Vector3(11.1, 0.25, 13.1), Transform3D(b, Vector3(pos.x, g + 4.6, pos.z)), accent, false)
	for sz: float in [-2.5, 2.5]:
		var pp := pos + b.z * sz
		_static_box(self, Vector3(0.6, 1.6, 1.0), Transform3D(b, Vector3(pp.x, g + 0.8, pp.z)), accent)
	var kiosk := pos + side * 9.0
	_static_box(self, Vector3(5, 3, 6), Transform3D(b, Vector3(kiosk.x, g + 1.5, kiosk.z)), white)
	_label(Vector3(pos.x, g + 5.6, pos.z), "BENZINA", b, 1.4, Color(0.1, 0.1, 0.1))
	var z := _zone(Vector3(pos.x, g + 1.0, pos.z), Vector3(10, 4, 13), b, "fuel")
	fuel_zones.append(z)
	if fuel_zone == null:
		fuel_zone = z


func _workshop(pos: Vector3, along: Vector3, side: Vector3) -> void:
	# the shed opens toward the road
	var b := Basis.looking_at(side, Vector3.UP)
	var g := _footprint_min(pos, 6, 5, b) - 0.3
	var wall := _mat(Color(0.7, 0.68, 0.62))
	var dark := _mat(Color(0.12, 0.12, 0.12))
	var back := pos - side * 4.5
	_static_box(self, Vector3(12, 5.5, 0.4), Transform3D(b, Vector3(back.x, g + 2.75, back.z)), wall)
	for sx: float in [-6.0, 6.0]:
		var sp := pos + b.x * sx - side * 0.5
		_static_box(self, Vector3(0.4, 5.5, 8), Transform3D(b, Vector3(sp.x, g + 2.75, sp.z)), wall)
	_static_box(self, Vector3(12.8, 0.4, 9.2), Transform3D(b, Vector3(pos.x - side.x * 0.5, g + 5.7, pos.z - side.z * 0.5)), _mat(Color(0.45, 0.47, 0.5)), false)
	_static_box(self, Vector3(11.6, 0.1, 8), Transform3D(b, Vector3(pos.x, g + 0.05, pos.z)), dark, false)
	var sign_pos := pos + side * 3.6
	_label(Vector3(sign_pos.x, g + 6.4, sign_pos.z), "OFFICINA", Basis.looking_at(-side, Vector3.UP), 1.3, Color(0.1, 0.1, 0.1), Color(0.95, 0.85, 0.3))
	workshop_zone = _zone(Vector3(pos.x, g + 1.0, pos.z), Vector3(10, 4, 7), b, "workshop")


func _bell_tower(pos: Vector3, along: Vector3) -> void:
	var b := Basis.looking_at(along, Vector3.UP)
	var g := _footprint_min(pos, 2, 2, b) - 0.5
	var stone := _mat(Color(0.82, 0.78, 0.7))
	_static_box(self, Vector3(3.6, 22, 3.6), Transform3D(b, Vector3(pos.x, g + 11, pos.z)), stone)
	_static_box(self, Vector3(3.9, 0.4, 3.9), Transform3D(b, Vector3(pos.x, g + 18, pos.z)), stone, false)
	_static_box(self, Vector3(1.2, 2.0, 3.7), Transform3D(b, Vector3(pos.x, g + 19.5, pos.z)), _mat(Color(0.15, 0.15, 0.17)), false)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 2.4
	cone.height = 5.0
	cone.radial_segments = 4
	var mi := MeshInstance3D.new()
	mi.mesh = cone
	mi.material_override = _mat(Color(0.55, 0.28, 0.2))
	mi.transform = Transform3D(b.rotated(Vector3.UP, PI * 0.25), Vector3(pos.x, g + 24.5, pos.z))
	add_child(mi)


func _town_sign(pos: Vector3, facing: Vector3, name := "") -> void:
	if name == "":
		name = hamlet_name
	var text := name.to_upper()
	var w := maxf(2.8, 0.36 * text.length() + 0.4)
	var g := _ground(pos.x, pos.z)
	var b := Basis.looking_at(-facing, Vector3.UP)
	var post := _mat(Color(0.5, 0.5, 0.5))
	_static_box(self, Vector3(0.1, 2.2, 0.1), Transform3D(b, Vector3(pos.x, g + 1.1, pos.z) - b.x * (w * 0.4)), post)
	_static_box(self, Vector3(0.1, 2.2, 0.1), Transform3D(b, Vector3(pos.x, g + 1.1, pos.z) + b.x * (w * 0.4)), post)
	_static_box(self, Vector3(w, 0.8, 0.06), Transform3D(b, Vector3(pos.x, g + 2.2, pos.z)), _sign_black(), false)
	_static_box(self, Vector3(w - 0.15, 0.66, 0.08), Transform3D(b, Vector3(pos.x, g + 2.2, pos.z)), _sign_white(), false)
	# the name on both faces, each reading the right way round
	_label(Vector3(pos.x, g + 2.2, pos.z) + facing.normalized() * 0.06, text, b, 0.5, Color(0.08, 0.08, 0.08), Color(0, 0, 0, 0), false)
	_label(Vector3(pos.x, g + 2.2, pos.z) - facing.normalized() * 0.06, text, b * Basis(Vector3.UP, PI), 0.5, Color(0.08, 0.08, 0.08), Color(0, 0, 0, 0), false)


var _sign_mats := []


func _sign_black() -> StandardMaterial3D:
	if _sign_mats.is_empty():
		_sign_mats = [_mat(Color(0.1, 0.1, 0.1)), _mat(Color(0.95, 0.95, 0.93))]
	return _sign_mats[0]


func _sign_white() -> StandardMaterial3D:
	_sign_black()
	return _sign_mats[1]


## A sky island: a broad slab of land hanging ~75 m up, grass and a few trees
## on top, a pale shard humming in the middle. Only reachable by flying.
func _build_sky_island(key: String) -> void:
	var p := world.poi(key)
	if p.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var g := _ground(p.x, p.z)
	var r := rng.randf_range(16.0, 22.0)
	var pos := Vector3(p.x, g + rng.randf_range(68.0, 80.0), p.z)
	strange_places[key] = pos
	var root := Node3D.new()
	root.name = key.capitalize().replace(" ", "")
	root.position = pos
	root.rotation.y = rng.randf_range(0, TAU)
	add_child(root)
	var earth := _mat(Color(0.52, 0.47, 0.4))
	var grass_m := _mat(Color(0.44, 0.52, 0.32))
	var body := MeshInstance3D.new()
	body.mesh = _rock_mesh(r, rng.randi_range(20, 90))
	body.material_override = earth
	root.add_child(body)
	var top := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r * 0.8
	cm.bottom_radius = r * 0.85
	cm.height = 0.6
	cm.radial_segments = 12
	top.mesh = cm
	top.material_override = grass_m
	top.position = Vector3(0, r * 0.47, 0)       # just above the rock's flattened top
	root.add_child(top)
	var sb := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var cy := CylinderShape3D.new()
	cy.radius = r * 0.8
	cy.height = 1.0
	cs.shape = cy
	cs.position = Vector3(0, r * 0.47 - 0.2, 0)
	sb.add_child(cs)
	var cs2 := CollisionShape3D.new()
	var sp := SphereShape3D.new()
	sp.radius = r * 0.75
	cs2.shape = sp
	cs2.position = Vector3(0, -r * 0.35, 0)
	sb.add_child(cs2)
	root.add_child(sb)
	var surface_y := r * 0.47 + 0.3
	# a few trees, bent the same way, and stones
	for i in rng.randi_range(3, 6):
		var a := rng.randf_range(0, TAU)
		var d := rng.randf_range(r * 0.3, r * 0.7)
		var tr := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.2
		cone.bottom_radius = 1.1
		cone.height = rng.randf_range(4.0, 8.0)
		cone.radial_segments = 6
		tr.mesh = cone
		tr.material_override = _mat(Color(0.27, 0.4, 0.22))
		tr.position = Vector3(cos(a) * d, surface_y + cone.height * 0.5, sin(a) * d)
		tr.rotation.z = 0.12
		root.add_child(tr)
	# the shard: pale, faintly glowing, humming
	var shard_m := StandardMaterial3D.new()
	shard_m.albedo_color = Color(0.85, 0.9, 0.92)
	shard_m.emission_enabled = true
	shard_m.emission = Color(0.6, 0.9, 1.0)
	shard_m.emission_energy_multiplier = 1.6
	_seams.append(shard_m)
	var shard := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.9, 6.0, 0.5)
	shard.mesh = bm
	shard.material_override = shard_m
	shard.position = Vector3(0, surface_y + 3.0, 0)
	shard.rotation = Vector3(0.1, 0.5, -0.08)
	root.add_child(shard)
	var glow := OmniLight3D.new()
	glow.position = Vector3(0, surface_y + 4.0, 0)
	glow.omni_range = 18.0
	glow.light_color = Color(0.6, 0.9, 1.0)
	glow.light_energy = 0.0
	glow.visible = false
	root.add_child(glow)
	_mono_lights.append(glow)
	# dust falling from the underside, so you can find it from below
	var dust := CPUParticles3D.new()
	dust.amount = 24
	dust.lifetime = 6.0
	dust.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	dust.emission_sphere_radius = r * 0.4
	dust.position = Vector3(0, -r * 0.6, 0)
	dust.gravity = Vector3(0, -2.5, 0)
	var dq := QuadMesh.new()
	dq.size = Vector2(0.25, 0.25)
	var dmat := StandardMaterial3D.new()
	dmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dmat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	dmat.albedo_color = Color(0.6, 0.55, 0.48)
	dq.material = dmat
	dust.mesh = dq
	root.add_child(dust)


## Small white direction signs on the roads leaving each junction: the
## village that way and its distance (real km), readable from the junction.
func _build_direction_signs() -> void:
	var post := _mat(Color(0.5, 0.5, 0.5))
	for d in world.meta.get("direction_signs", []):
		var text := str(d.text).to_upper()
		var w := maxf(1.6, 0.27 * text.length() + 0.3)
		var pos := Vector3(d.x, 0, d.z)
		var g := _ground(pos.x, pos.z)
		var facing := Vector3(d.fx, 0, d.fz).normalized()
		if facing == Vector3.ZERO:
			continue
		var b := Basis.looking_at(-facing, Vector3.UP)
		_static_box(self, Vector3(0.08, 2.0, 0.08), Transform3D(b, Vector3(pos.x, g + 1.0, pos.z)), post)
		_static_box(self, Vector3(w, 0.5, 0.05), Transform3D(b, Vector3(pos.x, g + 1.95, pos.z)), _sign_black(), false)
		_static_box(self, Vector3(w - 0.1, 0.4, 0.07), Transform3D(b, Vector3(pos.x, g + 1.95, pos.z)), _sign_white(), false)
		_label(Vector3(pos.x, g + 1.95, pos.z) + facing * 0.05, text, b, 0.34, Color(0.08, 0.08, 0.08), Color(0, 0, 0, 0), false)
		_label(Vector3(pos.x, g + 1.95, pos.z) - facing * 0.05, text, b * Basis(Vector3.UP, PI), 0.34, Color(0.08, 0.08, 0.08), Color(0, 0, 0, 0), false)


## A town sign by the road at every other town and village on the map (spot
## and direction chosen by the bake: the main road as you come in).
func _build_town_signs() -> void:
	var hp := world.poi("hamlet")
	for t in world.meta.get("towns", []):
		if not t.has("sign") or str(t.name) == hamlet_name:
			continue
		if not hp.is_empty() and Vector2(t.x - hp.x, t.z - hp.z).length() < 200.0:
			continue
		var sg: Array = t.sign
		_town_sign(Vector3(sg[0], 0, sg[1]), Vector3(sg[2], 0, sg[3]), str(t.name))


func _label(pos: Vector3, text: String, b: Basis, px: float, col: Color, outline := Color(0, 0, 0, 0), double_sided := true) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = 64
	l.pixel_size = px / 64.0
	l.modulate = col
	l.outline_modulate = outline
	l.outline_size = 12 if outline.a > 0.0 else 0
	l.double_sided = double_sided
	l.transform = Transform3D(b, pos)
	add_child(l)


## Draw distance for everything added since child `from` (mobile: fewer draw calls).
func _fade_out(from: int, dist: float) -> void:
	for i in range(from, get_child_count()):
		var n := get_child(i)
		for g in [n] + n.find_children("*", "GeometryInstance3D", true, false):
			if g is GeometryInstance3D:
				(g as GeometryInstance3D).visibility_range_end = dist
				(g as GeometryInstance3D).visibility_range_end_margin = dist * 0.1
				(g as GeometryInstance3D).visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED


func _zone(pos: Vector3, size: Vector3, b: Basis, kind: String) -> Area3D:
	var a := Area3D.new()
	a.name = kind.capitalize() + "Zone"
	a.collision_layer = 0
	a.collision_mask = 2
	a.monitoring = true
	a.transform = Transform3D(b, pos)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	a.add_child(cs)
	a.set_meta("kind", kind)
	add_child(a)
	return a


# =============================================================================
# Supernatural
# =============================================================================
func _build_monolith(key: String) -> void:
	var p := world.poi(key)
	if p.is_empty():
		return
	var g := _ground(p.x, p.z)
	var pos := Vector3(p.x, g, p.z)
	if key == "monolith":
		monolith_pos = pos
	strange_places[key] = pos
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var root := Node3D.new()
	root.name = key.capitalize().replace(" ", "")
	root.position = pos
	root.rotation = Vector3(deg_to_rad(rng.randf_range(-3, 3)), rng.randf_range(0, TAU), deg_to_rad(rng.randf_range(-3, 3)))
	world.clear_crops_around(pos, Basis.IDENTITY, 12.0, 12.0, 3.0)
	add_child(root)
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.1, 0.11, 0.13)
	stone.roughness = 0.35
	stone.metallic = 0.4
	var size := Vector3(2.8, 19.0, 1.1)
	var xf := Transform3D(Basis(), Vector3(0, size.y * 0.5 - 1.5, 0))
	_static_box(root, size, xf, stone)
	# a faint seam of light down one face
	var seam := StandardMaterial3D.new()
	seam.albedo_color = Color(0.55, 0.8, 0.85)
	seam.emission_enabled = true
	seam.emission = Color(0.55, 0.85, 0.9)
	seam.emission_energy_multiplier = 1.4
	seam.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_seams.append(seam)
	var glow := OmniLight3D.new()
	glow.position = Vector3(0.6, 7.0, 1.2)
	glow.omni_range = 22.0
	glow.light_color = Color(0.55, 0.85, 0.9)
	glow.light_energy = 0.0
	glow.visible = false
	glow.distance_fade_enabled = true
	glow.distance_fade_begin = 150.0
	glow.distance_fade_length = 40.0
	root.add_child(glow)
	_mono_lights.append(glow)
	_static_box(root, Vector3(0.06, 15.0, 0.02), Transform3D(Basis(), Vector3(0.4, 8.0, 0.56)), seam, false)
	# a loose ring of pale stones around it
	var pale := _mat(Color(0.8, 0.78, 0.72))
	for i in 14:
		var a := TAU * i / 14.0 + rng.randf_range(-0.1, 0.1)
		var r := rng.randf_range(9.0, 11.0)
		var sp := pos + Vector3(cos(a) * r, 0, sin(a) * r)
		var s := rng.randf_range(0.4, 0.9)
		_static_box(self, Vector3(s, s * 0.7, s), Transform3D(Basis(Vector3.UP, a), Vector3(sp.x, _ground(sp.x, sp.z) + s * 0.25, sp.z)), pale, false)


func _rock_mesh(radius: float, seed_i: int, flat_top := true) -> ArrayMesh:
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = 9
	sm.rings = 5
	var arrays := sm.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	var cache := {}
	for i in verts.size():
		var v := verts[i]
		var key := Vector3i(roundi(v.x * 100), roundi(v.y * 100), roundi(v.z * 100))
		if not cache.has(key):
			var n := v.normalized()
			var d := 1.0 + rng.randf_range(-0.18, 0.18)
			var nv := n * radius * d
			if flat_top and nv.y > radius * 0.25:
				nv.y = radius * 0.25 + (nv.y - radius * 0.25) * 0.25
			if nv.y < 0.0:
				nv.y *= 1.7    # long tapering underside, like earth torn out of the ground
			cache[key] = nv
		verts[i] = cache[key]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)     # flat shaded facets
	for i in idx:
		st.add_vertex(verts[i])
	st.generate_normals()
	return st.commit()


func _build_floating_rock() -> void:
	var p := world.poi("floating_rock")
	if p.is_empty():
		return
	var g := _ground(p.x, p.z)
	floating_rock_pos = Vector3(p.x, g + 28.0, p.z)
	_rock = Node3D.new()
	_rock.name = "FloatingRock"
	_rock.position = floating_rock_pos
	_rock_base_y = floating_rock_pos.y
	add_child(_rock)
	# pale lights that drift under the rock after dark
	_wisp_mat = StandardMaterial3D.new()
	_wisp_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_wisp_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_wisp_mat.albedo_color = Color(0.8, 0.95, 1.0, 0.0)
	_wisp_mat.emission_enabled = true
	_wisp_mat.emission = Color(0.7, 0.9, 1.0)
	var wm := SphereMesh.new()
	wm.radius = 0.25
	wm.height = 0.5
	wm.radial_segments = 6
	wm.rings = 3
	for i in 7:
		var w := MeshInstance3D.new()
		w.mesh = wm
		w.material_override = _wisp_mat
		w.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		w.visible = false
		add_child(w)
		_wisps.append(w)
	var top := _mat(Color(0.48, 0.5, 0.36))
	var earth := _mat(Color(0.55, 0.5, 0.42))
	var big := MeshInstance3D.new()
	big.mesh = _rock_mesh(10.0, 3)
	big.material_override = earth
	_rock.add_child(big)
	# a patch of grass and a couple of trees on top: it used to be ground
	# you can land on it now (the floating stone): the top moves with the rock
	var land := AnimatableBody3D.new()
	land.sync_to_physics = true
	var lcs := CollisionShape3D.new()
	var lcy := CylinderShape3D.new()
	lcy.radius = 7.6
	lcy.height = 1.2
	lcs.shape = lcy
	lcs.position = Vector3(0, 4.5, 0)
	land.add_child(lcs)
	var under := CollisionShape3D.new()
	var usp := SphereShape3D.new()
	usp.radius = 8.0
	under.shape = usp
	under.position = Vector3(0, -3.0, 0)
	land.add_child(under)
	_rock.add_child(land)
	var grass := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 7.5
	cyl.bottom_radius = 8.0
	cyl.height = 0.3
	cyl.radial_segments = 9
	grass.mesh = cyl
	grass.material_override = top
	grass.position = Vector3(0, 4.7, 0)
	_rock.add_child(grass)
	for i in 3:
		var tr := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.3
		cone.bottom_radius = 1.0
		cone.height = 7.0
		cone.radial_segments = 6
		tr.mesh = cone
		tr.material_override = _mat(Color(0.3, 0.42, 0.22))
		tr.position = Vector3(-3.0 + i * 2.8, 8.3, -1.5 + (i % 2) * 2.5)
		_rock.add_child(tr)
	for i in 5:
		var small := MeshInstance3D.new()
		small.mesh = _rock_mesh(1.0 + i * 0.4, 10 + i, false)
		small.material_override = earth
		var a := TAU * i / 5.0
		small.position = Vector3(cos(a) * 15.0, -4.0 + i * 1.5, sin(a) * 15.0)
		_rock.add_child(small)
	# dust and pebbles trickling from the underside
	var dust := CPUParticles3D.new()
	dust.amount = 30
	dust.lifetime = 4.0
	dust.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	dust.emission_sphere_radius = 4.0
	dust.position = Vector3(0, -10, 0)
	dust.gravity = Vector3(0, -3, 0)
	dust.direction = Vector3.DOWN
	var qm := BoxMesh.new()
	qm.size = Vector3(0.12, 0.12, 0.12)
	qm.material = earth
	dust.mesh = qm
	_rock.add_child(dust)

## Procedurally built test level: a banked, elevated oval circuit + an infield
## playground (ramps, gap jump, bumps, slalom, pushable crates/cones).
## Everything is generated so the prototype has zero asset dependencies.
class_name TestTrack
extends Node3D

@export var radius_x := 150.0
@export var radius_z := 85.0
@export var road_width := 18.0
@export var samples := 280
@export var max_bank_deg := 16.0
@export var hill_height := 5.0

const SKIRT_RUN := 2.0   # embankment slope: metres outward per metre of height (~27°)

var _road_tex: ImageTexture
var _grid_tex: ImageTexture


func _ready() -> void:
	_road_tex = _make_road_texture()
	_grid_tex = _make_grid_texture()
	_build_environment()
	_build_ground()
	_build_circuit()
	_build_infield()


# =============================================================================
# Public: spawn grid on the start straight (multiplayer-ready)
# =============================================================================
func get_spawn_transform(slot: int) -> Transform3D:
	var row := slot / 2
	var col := slot % 2
	var theta := PI * 0.5 - 0.02 - 0.06 * float(row)   # flat top of the north straight
	var c := _center(theta)
	var tng := (_center(theta + 0.001) - c).normalized()
	var across := tng.cross(Vector3.UP).normalized()
	var pos := c + across * (col * 2.0 - 1.0) * 3.5 + Vector3.UP * 1.2
	return Transform3D(Basis.looking_at(tng, Vector3.UP), pos)


## Track angle (0..TAU) closest to a world position (used by AI / lap logic).
func theta_at(pos: Vector3) -> float:
	return fposmod(atan2(pos.z / radius_z, pos.x / radius_x), TAU)


## Point on the road surface at angle theta, offset sideways (+ = outside).
func lane_point(theta: float, offset: float) -> Vector3:
	var c := _center(theta)
	var out := Vector3(c.x, 0, c.z).normalized()
	return c + out * offset


# =============================================================================
# Circuit
# =============================================================================
func _center(theta: float) -> Vector3:
	# elevation: flat at the banked ends, crests on the straights (airtime!)
	# base lift keeps the low (inner) edge of the banked curves at ground level
	var base := road_width * 0.5 * sin(deg_to_rad(max_bank_deg)) + 0.05
	var y := base + hill_height * (0.5 - 0.5 * cos(2.0 * theta))
	return Vector3(radius_x * cos(theta), y, radius_z * sin(theta))


func _bank(theta: float) -> float:
	var c := cos(theta)
	return deg_to_rad(max_bank_deg) * c * c


func _build_circuit() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var kerb := SurfaceTool.new()
	kerb.begin(Mesh.PRIMITIVE_TRIANGLES)
	var skirt := SurfaceTool.new()
	skirt.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hw := road_width * 0.5
	var kerb_h := 1.6
	var rows: Array = []
	var dist := 0.0
	var prev := Vector3.ZERO
	for i in samples + 1:
		var th := TAU * float(i) / float(samples)
		var c := _center(th)
		var tng := (_center(th + 0.002) - _center(th - 0.002)).normalized()
		var inward := -Vector3(c.x, 0, c.z).normalized()
		inward = (inward - tng * inward.dot(tng)).normalized()
		var b := _bank(th)
		var up := Vector3.UP
		var n := (up * cos(b) + inward * sin(b)).normalized()
		var across := tng.cross(n).normalized()
		if i > 0:
			dist += c.distance_to(prev)
		prev = c
		rows.append({"c": c, "n": n, "a": across, "d": dist})

	for i in samples:
		var r0: Dictionary = rows[i]
		var r1: Dictionary = rows[i + 1]
		var l0: Vector3 = r0.c - r0.a * hw
		var rr0: Vector3 = r0.c + r0.a * hw
		var l1: Vector3 = r1.c - r1.a * hw
		var rr1: Vector3 = r1.c + r1.a * hw
		var v0: float = r0.d / road_width
		var v1: float = r1.d / road_width
		_quad(st, l0, rr0, rr1, l1, r0.n, r1.n, Vector2(0, v0), Vector2(1, v0), Vector2(1, v1), Vector2(0, v1))
		# kerb walls (both edges)
		for side: float in [-1.0, 1.0]:
			var e0: Vector3 = r0.c + r0.a * hw * side
			var e1: Vector3 = r1.c + r1.a * hw * side
			var is_inner: bool = (e0 - r0.c).dot(-Vector3(r0.c.x, 0, r0.c.z)) > 0.0
			if is_inner and minf(e0.y, e1.y) < 0.9:
				continue   # open inner edge at ground level -> drive into the infield
			var t0: Vector3 = e0 + r0.n * kerb_h
			var t1: Vector3 = e1 + r1.n * kerb_h
			var wn: Vector3 = -r0.a * side
			_quad(kerb, e0, e1, t1, t0, wn, wn, Vector2(v0, 0), Vector2(v1, 0), Vector2(v1, 1), Vector2(v0, 1))
		# embankment skirts: solid, drivable slopes from the road edges to the
		# ground, so nothing can get wedged under an elevated section
		for side: float in [-1.0, 1.0]:
			var e0: Vector3 = r0.c + r0.a * hw * side
			var e1: Vector3 = r1.c + r1.a * hw * side
			var o0: Vector3 = r0.a * side
			o0.y = 0.0
			o0 = o0.normalized()
			var o1: Vector3 = r1.a * side
			o1.y = 0.0
			o1 = o1.normalized()
			var g0: Vector3 = e0 + o0 * (e0.y * SKIRT_RUN)
			g0.y = -0.1
			var g1: Vector3 = e1 + o1 * (e1.y * SKIRT_RUN)
			g1.y = -0.1
			var sn0: Vector3 = (Vector3.UP * SKIRT_RUN + o0).normalized()
			var sn1: Vector3 = (Vector3.UP * SKIRT_RUN + o1).normalized()
			_quad(skirt, e0, e1, g1, g0, sn0, sn1, Vector2(e0.x, e0.z) * 0.1, Vector2(e1.x, e1.z) * 0.1, Vector2(g1.x, g1.z) * 0.1, Vector2(g0.x, g0.z) * 0.1)

	var road_mat := StandardMaterial3D.new()
	road_mat.albedo_texture = _road_tex
	road_mat.roughness = 0.85
	road_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	road_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var kerb_mat := _mat(Color(0.85, 0.85, 0.88))
	kerb_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_add_trimesh("Road", st.commit(), road_mat)
	_add_trimesh("Kerbs", kerb.commit(), kerb_mat)
	var skirt_mat := StandardMaterial3D.new()
	skirt_mat.albedo_texture = _grid_tex
	skirt_mat.albedo_color = Color(0.85, 0.8, 0.7)
	skirt_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	skirt_mat.roughness = 0.95
	_add_trimesh("Embankment", skirt.commit(), skirt_mat)


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n0: Vector3, n1: Vector3,
		ua: Vector2, ub: Vector2, uc: Vector2, ud: Vector2) -> void:
	for v in [[a, n0, ua], [b, n0, ub], [c, n1, uc], [a, n0, ua], [c, n1, uc], [d, n1, ud]]:
		st.set_normal(v[1])
		st.set_uv(v[2])
		st.add_vertex(v[0])


func _add_trimesh(n: String, mesh: ArrayMesh, mat: Material) -> void:
	var body := StaticBody3D.new()
	body.name = n
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	var shape := mesh.create_trimesh_shape()
	shape.backface_collision = true
	cs.shape = shape
	body.add_child(cs)
	add_child(body)


# =============================================================================
# Infield playground
# =============================================================================
func _build_infield() -> void:
	var ramp_mat := _mat(Color(0.95, 0.65, 0.15))
	var jump_mat := _mat(Color(0.2, 0.55, 0.95))
	# small ramps
	_wedge(Vector3(8, 1.2, 10), Vector3(-40, 0, 20), 0.0, ramp_mat)
	_wedge(Vector3(8, 2.0, 14), Vector3(-15, 0, 20), 0.0, ramp_mat)
	_wedge(Vector3(10, 3.2, 18), Vector3(15, 0, 20), 0.0, ramp_mat)
	# gap jump: kicker -> gap -> landing
	# drive along +X: kicker (-68..-54), 12 m gap, plateau (-42..-30), landing slope (-30..-8)
	_wedge(Vector3(12, 3.5, 14), Vector3(-61, 0, -25), -PI * 0.5, jump_mat)
	_add_static_box(Vector3(12, 3.5, 12), Vector3(-36, 1.75, -25), jump_mat)
	_wedge(Vector3(12, 3.5, 22), Vector3(-19, 0, -25), PI * 0.5, jump_mat)
	# washboard bumps
	var bump_mat := _mat(Color(0.4, 0.4, 0.45))
	for i in 10:
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.7
		cm.bottom_radius = 0.7
		cm.height = 12.0
		mi.mesh = cm
		mi.material_override = bump_mat
		var body := StaticBody3D.new()
		body.position = Vector3(40 + i * 3.2, -0.35, -25)
		body.rotation = Vector3(PI * 0.5, 0, 0)   # cylinder axis along Z, drive along X
		body.add_child(mi)
		var cs := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.7
		cyl.height = 12.0
		cs.shape = cyl
		body.add_child(cs)
		add_child(body)
	# slalom poles
	var pole_mat := _mat(Color(1, 1, 1))
	for i in 8:
		_add_static_box(Vector3(0.5, 2.5, 0.5), Vector3(-70 + i * 18, 1.25, 50 + (6.0 if i % 2 == 0 else -6.0)), pole_mat)
	# crates & cones (dynamic)
	var crate_mat := _mat(Color(0.6, 0.42, 0.25))
	for x in 4:
		for y in 3:
			_crate(Vector3(70 + x * 1.3, 0.6 + y * 1.2, 30), crate_mat)
	var cone_mat := _mat(Color(1.0, 0.4, 0.05))
	for i in 12:
		var a := TAU * i / 12.0
		_cone(Vector3(-90 + cos(a) * 12, 0.4, -55 + sin(a) * 12), cone_mat)


func _wedge(size: Vector3, ground_center: Vector3, yaw: float, mat: Material) -> void:
	# PrismMesh with left_to_right=1 is a right triangle (vertical face at +X);
	# rotate so the slope rises along -Z (driving direction) before yaw.
	var pm := PrismMesh.new()
	pm.left_to_right = 1.0
	pm.size = Vector3(size.z, size.y, size.x)
	var body := StaticBody3D.new()
	body.position = ground_center + Vector3(0, size.y * 0.5, 0)
	body.rotation = Vector3(0, yaw + PI * 0.5, 0)
	var mi := MeshInstance3D.new()
	mi.mesh = pm
	mi.material_override = mat
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	cs.shape = pm.create_convex_shape()
	body.add_child(cs)
	add_child(body)


func _crate(pos: Vector3, mat: Material) -> void:
	var rb := RigidBody3D.new()
	rb.mass = 25.0
	rb.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE * 1.1
	mi.mesh = bm
	mi.material_override = mat
	rb.add_child(mi)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3.ONE * 1.1
	cs.shape = bs
	rb.add_child(cs)
	add_child(rb)


func _cone(pos: Vector3, mat: Material) -> void:
	var rb := RigidBody3D.new()
	rb.mass = 4.0
	rb.position = pos
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.05
	cm.bottom_radius = 0.35
	cm.height = 0.8
	mi.mesh = cm
	mi.material_override = mat
	rb.add_child(mi)
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.3
	cyl.height = 0.8
	cs.shape = cyl
	rb.add_child(cs)
	add_child(rb)


# =============================================================================
# Ground / environment
# =============================================================================
func _build_ground() -> void:
	var body := StaticBody3D.new()
	body.name = "Ground"
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(1200, 2, 1200)
	cs.shape = bs
	cs.position = Vector3(0, -1, 0)
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1200, 1200)
	mi.mesh = pm
	var m := StandardMaterial3D.new()
	m.albedo_texture = _grid_tex
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.125, 0.125, 0.125)
	m.roughness = 0.95
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mi.material_override = m
	body.add_child(mi)
	add_child(body)
	# boundary walls
	var wall_mat := _mat(Color(0.3, 0.32, 0.36))
	for s: float in [-1.0, 1.0]:
		_add_static_box(Vector3(500, 4, 2), Vector3(0, 2, 230 * s), wall_mat)
		_add_static_box(Vector3(2, 4, 460), Vector3(250 * s, 2, 0), wall_mat)


func _build_environment() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-50), deg_to_rad(-35), 0)
	sun.light_energy = 1.2
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	add_child(sun)
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.25, 0.45, 0.8)
	sm.sky_horizon_color = Color(0.7, 0.8, 0.92)
	sm.ground_horizon_color = Color(0.7, 0.8, 0.92)
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.7, 0.8, 0.92)
	env.fog_density = 0.0025
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


# =============================================================================
# Helpers
# =============================================================================
func _mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.8
	return m


func _add_static_box(size: Vector3, pos: Vector3, mat: Material, collide := true) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	body.add_child(mi)
	if collide:
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		cs.shape = bs
		body.add_child(cs)
	add_child(body)


func _make_grid_texture() -> ImageTexture:
	var s := 256
	var img := Image.create(s, s, true, Image.FORMAT_RGB8)
	for y in s:
		for x in s:
			var checker := ((x / 128) + (y / 128)) % 2 == 0
			var c := Color(0.36, 0.52, 0.3) if checker else Color(0.32, 0.47, 0.27)
			if x % 128 < 3 or y % 128 < 3:
				c = Color(0.45, 0.6, 0.38)
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _make_road_texture() -> ImageTexture:
	var w := 128
	var h := 128
	var img := Image.create(w, h, true, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for y in h:
		for x in w:
			var g := 0.2 + rng.randf() * 0.04
			var c := Color(g, g, g * 1.05)
			if x < 4 or x >= w - 4:
				c = Color(0.9, 0.9, 0.9) if (y / 16) % 2 == 0 else Color(0.85, 0.15, 0.12)   # rumble strips
			elif x >= w / 2 - 1 and x <= w / 2 and y < h / 2:
				c = Color(0.95, 0.85, 0.3)   # dashed centre line
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

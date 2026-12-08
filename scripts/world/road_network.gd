## Builds the road network from data/slice/roads.json and junctions.json:
##  * ribbons following each road's height profile, flat across, just above the
##    graded terrain; markings fade out at junctions and fords;
##  * junction patches (plain asphalt discs) so crossing roads don't garble;
##  * bridges over the big rivers: deck, slab sides, railings, piers, collision.
## Meshes are merged per region and material to keep draw calls low on phones.
class_name RoadNetwork
extends Node3D

const REGION := 512.0
const LIFT_ROAD := 0.05
const LIFT_TRACK := 0.04
const LIFT_JUNCTION := 0.07
const MARKED := ["motorway", "trunk", "primary", "secondary"]
const PIER_SPACING := 14.0
const SHOULDER := 1.1        ## sloped gravel strip outside the asphalt (m)
const SHOULDER_DROP := 0.14  ## how far it slopes down to meet the ground

var world: SliceWorld
var junctions: Array = []
var _junction_grid := {}     # Vector2i(cell 32 m) -> [junction]
var _mats := {}
var _tools := {}             # "rx,rz|mat" -> SurfaceTool
var _faces := {}             # "rx,rz|surface" -> PackedVector3Array (collision)


func build(w: SliceWorld) -> void:
	world = w
	var roads = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "roads.json"))
	var js = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "junctions.json"))
	if typeof(roads) != TYPE_ARRAY:
		push_warning("RoadNetwork: no roads.json")
		return
	junctions = js if typeof(js) == TYPE_ARRAY else []
	for j in junctions:
		var cell := Vector2i(int(floor(j.x / 32.0)), int(floor(j.z / 32.0)))
		if not _junction_grid.has(cell):
			_junction_grid[cell] = []
		_junction_grid[cell].append(j)
	_make_materials()
	for r in roads:
		_add_road(r)
	for j in junctions:
		_add_junction(j)
	for key in _tools:
		var mi := MeshInstance3D.new()
		var stool := _tools[key] as SurfaceTool
		stool.index()            # shared vertices: about a third of the memory
		mi.mesh = stool.commit()
		mi.material_override = _mats[key.split("|")[1]]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	# The car drives on exactly the surface it sees: smooth road collision per
	# region (the graded ground under the road sits a few cm lower).
	for key in _faces:
		var body := StaticBody3D.new()
		body.collision_layer = 1
		body.set_meta("surface_id", int(key.split("|")[1]))
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(_faces[key])
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		add_child(body)
	# the builders hold every vertex again; the meshes and shapes have them now
	_tools.clear()
	_faces.clear()


# --- helpers -------------------------------------------------------------------------
func _tool(at: Vector3, mat: String) -> SurfaceTool:
	var key := "%d,%d|%s" % [int(floor((at.x + world.half) / REGION)), int(floor((at.z + world.half) / REGION)), mat]
	if not _tools.has(key):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_tools[key] = st
	return _tools[key]


func _add_faces(at: Vector3, surface: int, tris: Array) -> void:
	var key := "%d,%d|%d" % [int(floor((at.x + world.half) / REGION)), int(floor((at.z + world.half) / REGION)), surface]
	if not _faces.has(key):
		_faces[key] = PackedVector3Array()
	var arr: PackedVector3Array = _faces[key]
	arr.append_array(PackedVector3Array(tris))
	_faces[key] = arr


func _near_junction(p: Vector3, extra: float) -> bool:
	var c := Vector2i(int(floor(p.x / 32.0)), int(floor(p.z / 32.0)))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			for j in _junction_grid.get(c + Vector2i(dx, dz), []):
				if Vector2(p.x - j.x, p.z - j.z).length() < float(j.r) + extra:
					return true
	return false


# --- ribbons ---------------------------------------------------------------------------
func _add_road(r: Dictionary) -> void:
	var p: Array = r.p
	var n := p.size() / 3
	if n < 2:
		return
	var kind: String = r.k
	var track := kind == "track"
	var width: float = r.w
	var lift := LIFT_TRACK if track else LIFT_ROAD
	var pts: Array[Vector3] = []
	for i in n:
		pts.append(Vector3(p[i * 3], float(p[i * 3 + 1]) + lift, p[i * 3 + 2]))
	var no_marks := PackedByteArray()
	no_marks.resize(n)
	for f in r.get("fd", []):
		for i in range(int(f[0]), int(f[1]) + 1):
			no_marks[clampi(i, 0, n - 1)] = 1
	var marked := kind in MARKED
	var mat := "track" if track else ("marked" if marked else "plain")
	var st := _tool(pts[n / 2], mat)
	# left/right edge points with averaged tangents
	var left: Array[Vector3] = []
	var right: Array[Vector3] = []
	var mark := PackedFloat32Array()
	var v := PackedFloat32Array()
	var dist := 0.0
	for i in n:
		var a := pts[maxi(i - 1, 0)]
		var b := pts[mini(i + 1, n - 1)]
		var t := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var side := Vector3(-t.z, 0, t.x) * width * 0.5
		left.append(pts[i] - side)
		right.append(pts[i] + side)
		if i > 0:
			dist += pts[i].distance_to(pts[i - 1])
		v.append(dist / 6.0)          # markings repeat every 6 m (3 m dash, 3 m gap)
		var m := 1.0
		if no_marks[i] == 1 or _near_junction(pts[i], 3.0):
			m = 0.0
		mark.append(m)
	var surface := Surfaces.TRACK if track else Surfaces.ASPHALT
	var tris := []
	for i in range(1, n):
		tris.append_array([left[i - 1], right[i - 1], right[i], left[i - 1], right[i], left[i]])
	_add_faces(pts[n / 2], surface, tris)
	# shoulders: a gentle slope from the road edge down to the ground, so a wheel
	# leaving the asphalt rolls off instead of dropping off a step
	if not track:
		var stri := []
		var sst := _tool(pts[n / 2], "shoulder")
		var bridged := PackedByteArray()
		bridged.resize(n)
		for b in r.get("br", []):
			for i in range(int(b[0]), int(b[1]) + 1):
				bridged[clampi(i, 0, n - 1)] = 1
		for i in range(1, n):
			if bridged[i] == 1 or bridged[i - 1] == 1:
				continue
			for side in [-1.0, 1.0]:
				var e0: Vector3 = left[i - 1] if side < 0 else right[i - 1]
				var e1: Vector3 = left[i] if side < 0 else right[i]
				var o0 := (e0 - pts[i - 1]).normalized() * SHOULDER + Vector3(0, -SHOULDER_DROP, 0)
				var o1 := (e1 - pts[i]).normalized() * SHOULDER + Vector3(0, -SHOULDER_DROP, 0)
				o0.y = -SHOULDER_DROP
				o1.y = -SHOULDER_DROP
				var q := [e0, e1, e1 + o1, e0, e1 + o1, e0 + o0]
				stri.append_array(q)
				for k in 6:
					sst.set_color(Color(0, 0, 0))
					sst.set_normal(Vector3.UP)
					var pq: Vector3 = q[k]
					sst.set_uv(Vector2(pq.x, pq.z) / 3.0)
					sst.add_vertex(pq)
		_add_faces(pts[n / 2], Surfaces.TRACK, stri)
	for i in range(1, n):
		var quad := [[left[i - 1], 0.0, v[i - 1], mark[i - 1]], [right[i - 1], 1.0, v[i - 1], mark[i - 1]], [right[i], 1.0, v[i], mark[i]],
				[left[i - 1], 0.0, v[i - 1], mark[i - 1]], [right[i], 1.0, v[i], mark[i]], [left[i], 0.0, v[i], mark[i]]]
		for q in quad:
			st.set_color(Color(q[3], 0, 0))
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(q[1], q[2]))
			st.add_vertex(q[0])
	for b in r.get("br", []):
		_add_bridge(left, right, pts, int(b[0]), int(b[1]), width)


func _add_junction(j: Dictionary) -> void:
	var c := Vector3(j.x, float(j.y) + LIFT_JUNCTION, j.z)
	var st := _tool(c, "patch")
	var ring: Array[Vector3] = []
	var poly: Array = j.get("poly", [])
	if poly.size() >= 6:
		# convex outline around the junction and the ends of the roads entering it
		for i in range(0, poly.size(), 2):
			ring.append(Vector3(poly[i], c.y - 0.03, poly[i + 1]))
	else:
		var radius: float = j.r
		for i in 18:
			var a0 := TAU * i / 18
			ring.append(c + Vector3(cos(a0) * radius, -0.03, sin(a0) * radius))
	var tris := []
	for i in ring.size():
		var p0 := ring[i]
		var p1 := ring[(i + 1) % ring.size()]
		tris.append_array([c, p0, p1])
		for q in [c, p0, p1]:
			st.set_color(Color(0, 0, 0))
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(q.x, q.z) / 4.0)
			st.add_vertex(q)
	_add_faces(c, Surfaces.ASPHALT, tris)


# --- bridges -----------------------------------------------------------------------------
func _add_bridge(left: Array[Vector3], right: Array[Vector3], centre: Array[Vector3], a: int, b: int, width: float) -> void:
	a = clampi(a, 0, centre.size() - 1)
	b = clampi(b, 0, centre.size() - 1)
	if b - a < 2:
		return
	var root := Node3D.new()
	root.name = "Bridge"
	add_child(root)
	var concrete := _mats["concrete"] as Material
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var thick := 0.9
	var down := Vector3(0, -thick, 0)
	for i in range(a + 1, b + 1):
		var l0 := left[i - 1]
		var l1 := left[i]
		var r0 := right[i - 1]
		var r1 := right[i]
		# slab sides and underside
		_quad(st, l0, l1, l1 + down, l0 + down)
		_quad(st, r1, r0, r0 + down, r1 + down)
		_quad(st, l0 + down, l1 + down, r1 + down, r0 + down)
	# railings: posts every 2 m and a top rail on both sides
	for side in [left, right]:
		for i in range(a, b + 1):
			var p: Vector3 = side[i]
			_box(st, p + Vector3(0, 0.5, 0), Vector3(0.12, 1.0, 0.12), Basis())
		for i in range(a + 1, b + 1):
			var p0: Vector3 = side[i - 1]
			var p1: Vector3 = side[i]
			var mid := (p0 + p1) * 0.5 + Vector3(0, 1.0, 0)
			var dir := (p1 - p0)
			var basis := Basis.looking_at(dir.normalized(), Vector3.UP) if dir.length() > 0.01 else Basis()
			_box(st, mid, Vector3(0.1, 0.1, dir.length() + 0.05), basis)
	# piers down to the riverbed
	var dist := 0.0
	var next_pier := PIER_SPACING * 0.6
	for i in range(a + 1, b):
		dist += centre[i].distance_to(centre[i - 1])
		if dist >= next_pier:
			next_pier += PIER_SPACING
			var top := centre[i].y - thick
			var ground := world.height_at(centre[i].x, centre[i].z) - 1.0
			if top - ground > 0.5:
				var dir := (centre[i + 1] - centre[i - 1])
				dir.y = 0
				var basis := Basis.looking_at(dir.normalized(), Vector3.UP)
				_box(st, Vector3(centre[i].x, (top + ground) * 0.5, centre[i].z), Vector3(width * 0.7, top - ground, 1.4), basis)
	var mi := MeshInstance3D.new()
	st.generate_normals()
	mi.mesh = st.commit()
	mi.material_override = concrete
	root.add_child(mi)
	# collision: deck surface plus railings (cars ride on it like ground)
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.set_meta("surface_id", Surfaces.ASPHALT)
	for side in [left, right]:
		for i in range(a + 1, b + 1):
			var p0: Vector3 = side[i - 1]
			var p1: Vector3 = side[i]
			var dir := p1 - p0
			if dir.length() < 0.05:
				continue
			var rail := CollisionShape3D.new()
			var bs := BoxShape3D.new()
			bs.size = Vector3(0.2, 1.1, dir.length())
			rail.shape = bs
			rail.transform = Transform3D(Basis.looking_at(dir.normalized(), Vector3.UP), (p0 + p1) * 0.5 + Vector3(0, 0.55, 0))
			body.add_child(rail)
	root.add_child(body)


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for p in [a, b, c, a, c, d]:
		st.add_vertex(p)


func _box(st: SurfaceTool, centre: Vector3, size: Vector3, basis: Basis) -> void:
	var bm := BoxMesh.new()
	bm.size = size
	st.append_from(bm, 0, Transform3D(basis, centre))


# --- materials -----------------------------------------------------------------------------
func _make_materials() -> void:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_disabled, specular_disabled;
uniform sampler2D base_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mark_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool has_marks = true;
varying float mark;
void vertex() {
	mark = COLOR.r;
}
void fragment() {
	vec3 c = texture(base_tex, UV).rgb;
	if (has_marks) {
		vec4 m = texture(mark_tex, UV);
		c = mix(c, m.rgb, m.a * mark);
	}
	ALBEDO = c;
	// roads are flat: always light them as facing up, whatever the triangle winding
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	ROUGHNESS = 0.92;
}
"""
	var asphalt := _asphalt_texture(true)
	_mats["marked"] = _shader_mat(sh, asphalt, _marking_texture(), true)
	_mats["plain"] = _shader_mat(sh, asphalt, null, false)
	_mats["patch"] = _shader_mat(sh, _asphalt_texture(false), null, false)
	_mats["track"] = _shader_mat(sh, _track_texture(), null, false)
	_mats["shoulder"] = _shader_mat(sh, _shoulder_texture(), null, false)
	var concrete := StandardMaterial3D.new()
	concrete.albedo_color = Color(0.68, 0.67, 0.63)
	concrete.roughness = 0.95
	concrete.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats["concrete"] = concrete


func _shader_mat(sh: Shader, base: Texture2D, marks: Texture2D, has_marks: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("base_tex", base)
	m.set_shader_parameter("mark_tex", marks)
	m.set_shader_parameter("has_marks", has_marks)
	return m


func _asphalt_texture(worn_edges: bool) -> ImageTexture:
	var w := 64
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for y in h:
		for x in w:
			var g := 0.25 + rng.randf_range(-0.035, 0.035)
			var c := Color(g, g, g * 1.04)
			if worn_edges and (x < 2 or x >= w - 2):
				c = c.darkened(0.2)
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _marking_texture() -> ImageTexture:
	var w := 64
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var paint := Color(0.88, 0.88, 0.84, 1.0)
	for y in h:
		for x in [3, 4, w - 5, w - 4]:
			img.set_pixel(x, y, paint)
		if y < h / 2:
			for x in [w / 2 - 1, w / 2]:
				img.set_pixel(x, y, paint)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _shoulder_texture() -> ImageTexture:
	var img := Image.create(32, 32, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 13
	for y in 32:
		for x in 32:
			img.set_pixel(x, y, Color(0.6, 0.57, 0.5) * (0.85 + rng.randf() * 0.25))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _track_texture() -> ImageTexture:
	var w := 32
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	for y in h:
		for x in w:
			var base := Color(0.8, 0.75, 0.62) * (0.9 + rng.randf() * 0.2)
			var u := float(x) / w
			# two wheel ruts, a thin grassy strip in the middle, grassy edges
			if absf(u - 0.5) < 0.05 or u < 0.04 or u > 0.96:
				base = base.lerp(Color(0.52, 0.56, 0.36), 0.5)
			elif absf(u - 0.27) < 0.08 or absf(u - 0.73) < 0.08:
				base = base.darkened(0.08)
			img.set_pixel(x, y, base)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

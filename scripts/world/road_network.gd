## Builds the road surfaces from data/slice/roads.json: flat ribbons following
## each road's smoothed height profile, sitting just above the graded terrain.
## Asphalt roads get edge lines and a dashed centre line; tracks are gravel.
## Roads are merged into a few region meshes to keep draw calls low on phones.
class_name RoadNetwork
extends Node3D

const REGION := 512.0
const LIFT := {"motorway": 0.09, "trunk": 0.085, "primary": 0.08, "secondary": 0.07, "tertiary": 0.06, "track": 0.05}
const MARKED := ["motorway", "trunk", "primary", "secondary"]

var world: SliceWorld


func build(w: SliceWorld) -> void:
	world = w
	var f := FileAccess.open(SliceWorld.DIR + "roads.json", FileAccess.READ)
	if f == null:
		push_warning("RoadNetwork: no roads.json")
		return
	var roads: Array = JSON.parse_string(f.get_as_text())
	var mats := {
		"marked": _material(_asphalt_texture(true)),
		"plain": _material(_asphalt_texture(false)),
		"track": _material(_track_texture()),
	}
	var tools := {}   # "region|mat" -> SurfaceTool
	for r in roads:
		var p: Array = r.p
		if p.size() < 6:
			continue
		var kind: String = r.k
		var mat_key := "track" if kind == "track" else ("marked" if kind in MARKED else "plain")
		var mid := p.size() / 6 * 3
		var region := Vector2i(int(floor((float(p[mid]) + world.half) / REGION)), int(floor((float(p[mid + 2]) + world.half) / REGION)))
		var key := "%d,%d|%s" % [region.x, region.y, mat_key]
		if not tools.has(key):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			tools[key] = st
		_ribbon(tools[key], p, float(r.w), LIFT.get(kind, 0.06))
	for key in tools:
		var st: SurfaceTool = tools[key]
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = mats[key.split("|")[1]]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)


func _ribbon(st: SurfaceTool, p: Array, width: float, lift: float) -> void:
	var n := p.size() / 3
	var pts: Array[Vector3] = []
	for i in n:
		pts.append(Vector3(p[i * 3], p[i * 3 + 1] + lift, p[i * 3 + 2]))
	var dist := 0.0
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	var prev_v := 0.0
	for i in n:
		var a := pts[maxi(i - 1, 0)]
		var b := pts[mini(i + 1, n - 1)]
		var t := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var side := Vector3(-t.z, 0, t.x) * width * 0.5
		var l := pts[i] - side
		var rr := pts[i] + side
		if i > 0:
			dist += pts[i].distance_to(pts[i - 1])
			var v := dist / 6.0          # texture repeats every 6 m (3 m dash, 3 m gap)
			for q in [[prev_l, 0.0, prev_v], [prev_r, 1.0, prev_v], [rr, 1.0, v], [prev_l, 0.0, prev_v], [rr, 1.0, v], [l, 0.0, v]]:
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2(q[1], q[2]))
				st.add_vertex(q[0])
			prev_v = v
		prev_l = l
		prev_r = rr


func _material(tex: Texture2D) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.roughness = 0.92
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


func _asphalt_texture(marked: bool) -> ImageTexture:
	var w := 64
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for y in h:
		for x in w:
			var g := 0.24 + rng.randf_range(-0.035, 0.035)
			var c := Color(g, g, g * 1.04)
			if marked:
				var edge := x == 2 or x == 3 or x == w - 3 or x == w - 4
				var centre := (x == w / 2 - 1 or x == w / 2) and y < h / 2
				if edge or centre:
					c = Color(0.86, 0.86, 0.82) * (0.92 + rng.randf() * 0.08)
			# darker worn edges
			if x < 2 or x >= w - 2:
				c = c.darkened(0.25)
			img.set_pixel(x, y, c)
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

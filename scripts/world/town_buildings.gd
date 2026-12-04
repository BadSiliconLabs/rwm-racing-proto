## Houses and sheds from data/slice/buildings.json (placed by the bake in the
## mapped residential and industrial areas). Drawn as instanced boxes + roofs
## per region (few draw calls), windows from a shader, box collision each.
class_name TownBuildings
extends Node3D

const REGION := 512.0
const WALLS := [Color(0.86, 0.8, 0.66), Color(0.82, 0.7, 0.56), Color(0.9, 0.86, 0.76),
		Color(0.78, 0.74, 0.66), Color(0.84, 0.66, 0.5), Color(0.8, 0.78, 0.72)]
const ROOFS := [Color(0.62, 0.3, 0.2), Color(0.56, 0.27, 0.19), Color(0.66, 0.34, 0.24)]
const SHED_WALLS := [Color(0.62, 0.64, 0.66), Color(0.55, 0.6, 0.66), Color(0.7, 0.68, 0.62)]

var world: SliceWorld


func build(w: SliceWorld) -> void:
	world = w
	var path := SliceWorld.DIR + "buildings.json"
	if not FileAccess.file_exists(path):
		return
	var list = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(list) != TYPE_ARRAY:
		return
	var wall_mat := _wall_material()
	var roof_mat := StandardMaterial3D.new()
	roof_mat.vertex_color_use_as_albedo = true
	roof_mat.roughness = 1.0
	roof_mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	var regions := {}
	for b in list:
		var key := Vector2i(int(floor((b.x + world.half) / REGION)), int(floor((b.z + world.half) / REGION)))
		if not regions.has(key):
			regions[key] = []
		regions[key].append(b)
	for key in regions:
		_build_region(regions[key], wall_mat, roof_mat)


func _build_region(items: Array, wall_mat: Material, roof_mat: Material) -> void:
	var walls := MultiMesh.new()
	walls.transform_format = MultiMesh.TRANSFORM_3D
	walls.use_colors = true
	walls.use_custom_data = true
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE
	walls.mesh = bm
	walls.instance_count = items.size()
	var roofs := MultiMesh.new()
	roofs.transform_format = MultiMesh.TRANSFORM_3D
	roofs.use_colors = true
	var pm := PrismMesh.new()
	pm.size = Vector3.ONE
	roofs.mesh = pm
	roofs.instance_count = items.size()
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var rid := body.get_rid()
	var i := 0
	for b in items:
		var w: float = b.w
		var d: float = b.d
		var h: float = b.h
		var yaw: float = b.yaw
		var shed: bool = int(b.k) == 1
		var basis := Basis(Vector3.UP, PI * 0.5 - yaw)
		var c := Vector3(b.x, 0, b.z)
		# sit on the lowest corner, with a foundation into the slope
		var lo := INF
		var hi := -INF
		for sx in [-0.5, 0.5]:
			for sz in [-0.5, 0.5]:
				var p := c + basis * Vector3(w * sx, 0, d * sz)
				var g := world.height_at(p.x, p.z)
				lo = minf(lo, g)
				hi = maxf(hi, g)
		var base := lo - 0.5
		var top := hi + h
		var height := top - base
		var centre := Vector3(c.x, base + height * 0.5, c.z)
		walls.set_instance_transform(i, Transform3D(basis.scaled(Vector3(w, height, d)), centre))
		var palette: Array = SHED_WALLS if shed else WALLS
		walls.set_instance_color(i, palette[int(b.c) % palette.size()])
		walls.set_instance_custom_data(i, Color(1.0 if shed else 0.0, top - base, 0, 0))
		if shed:
			roofs.set_instance_transform(i, Transform3D(basis.scaled(Vector3(w + 0.4, 0.4, d + 0.4)), Vector3(c.x, top + 0.2, c.z)))
			roofs.set_instance_color(i, Color(0.45, 0.47, 0.5))
		else:
			# gable roof, ridge along the long side
			var roof_basis := basis if w >= d else basis * Basis(Vector3.UP, PI * 0.5)
			var rw := (w if w >= d else d) + 0.6
			var rd := (d if w >= d else w) + 0.6
			roofs.set_instance_transform(i, Transform3D((roof_basis * Basis(Vector3.UP, PI * 0.5)).scaled(Vector3(rd, 2.2, rw)), Vector3(c.x, top + 1.1, c.z)))
			roofs.set_instance_color(i, ROOFS[int(b.c) % ROOFS.size()])
		var shape := BoxShape3D.new()
		shape.size = Vector3(w, height, d)
		PhysicsServer3D.body_add_shape(rid, shape.get_rid(), Transform3D(basis, centre))
		body.set_meta("shape_%d" % i, shape)       # keep the shape resource alive
		i += 1
	var wmi := MultiMeshInstance3D.new()
	wmi.multimesh = walls
	wmi.material_override = wall_mat
	add_child(wmi)
	var rmi := MultiMeshInstance3D.new()
	rmi.multimesh = roofs
	rmi.material_override = roof_mat
	add_child(rmi)
	add_child(body)


## Walls with a window grid on houses (sheds stay plain), from the instance size.
func _wall_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode specular_disabled;
varying vec3 lpos;
varying vec3 lnrm;
varying vec3 scale;
varying float shed;
void vertex() {
	lpos = VERTEX;
	lnrm = NORMAL;
	scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	shed = INSTANCE_CUSTOM.x;
	COLOR = COLOR;
}
void fragment() {
	vec3 c = COLOR.rgb;
	if (shed < 0.5 && abs(lnrm.y) < 0.5) {
		float across = (abs(lnrm.x) > 0.5 ? lpos.z * scale.z : lpos.x * scale.x);
		float up = (lpos.y + 0.5) * scale.y;
		float wx = fract(across / 3.0 + 0.5);
		float floor_h = fract((up - 1.2) / 2.8);
		bool window = wx > 0.35 && wx < 0.65 && floor_h > 0.25 && floor_h < 0.7 && up > 1.0 && up < scale.y - 1.0;
		if (window) { c = vec3(0.14, 0.16, 0.2); }
		else if ((wx > 0.27 && wx < 0.35 || wx > 0.65 && wx < 0.73) && floor_h > 0.25 && floor_h < 0.7 && up > 1.0 && up < scale.y - 1.0) {
			c = vec3(0.3, 0.42, 0.3);    // green shutters
		}
	} else if (shed > 0.5 && abs(lnrm.y) < 0.5) {
		// corrugated panels
		float across = (abs(lnrm.x) > 0.5 ? lpos.z * scale.z : lpos.x * scale.x);
		c *= 0.9 + 0.1 * step(0.5, fract(across / 0.8));
	}
	ALBEDO = c;
	ROUGHNESS = 1.0;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	return m

## Streams the slice around one or more anchors (usually the cars).
##  * visual chunks (terrain mesh + water + trees) with 3 levels of detail,
##    built a few per frame, nearest first;
##  * collision chunks (heightmap + tree trunks) only right around each anchor,
##    built immediately so a car can never outrun its ground.
class_name TerrainStreamer
extends Node3D

@export var chunk_cells: int = 64          ## height cells per chunk side (64 * 2 m = 128 m)
@export var visible_rings: int = 5         ## chunks around the anchor that are drawn
@export var tree_rings: int = 3            ## chunks around the anchor that show trees
@export var collision_rings: int = 1       ## chunks around each anchor with physics
@export var build_budget_ms: float = 3.0   ## per frame; at least one chunk is built when queued

var world: SliceWorld
var anchors: Array[Node3D] = []
## What the visual chunks follow (the active camera's subject); defaults to anchors[0].
var view_anchor: Node3D

var _chunks_per_side: int
var _chunk_size: float
var _visual := {}        # Vector2i -> {node, lod}
var _collision := {}     # Vector2i -> StaticBody3D
var _tree_buckets := {}  # Vector2i -> PackedFloat32Array (x, z, kind, scale)
var _terrain_mat: ShaderMaterial
var _water_mat: ShaderMaterial
var _tree_meshes := {}   # kind -> Mesh
var _center := Vector2i(-999, -999)
var _queue: Array[Vector2i] = []


func setup(w: SliceWorld) -> void:
	world = w
	_chunk_size = chunk_cells * world.spacing
	_chunks_per_side = int(ceil(float(world.grid - 1) / chunk_cells))
	_make_materials()
	_make_tree_meshes()
	_bucket_trees()


## Build everything around a point synchronously (loading screen / spawn).
func prime(pos: Vector3) -> void:
	_update_center(pos, true)
	while not _queue.is_empty():
		_build_next()
	_update_collision()


func _process(_dt: float) -> void:
	if world == null or anchors.is_empty():
		return
	var a: Node3D = view_anchor if is_instance_valid(view_anchor) else anchors[0]
	if is_instance_valid(a):
		_update_center(a.global_position, false)
	var t0 := Time.get_ticks_usec()
	while not _queue.is_empty():
		_build_next()
		if (Time.get_ticks_usec() - t0) / 1000.0 > build_budget_ms:
			break


func _physics_process(_dt: float) -> void:
	if world != null:
		_update_collision()


# =============================================================================
func _chunk_of(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor((pos.x + world.half) / _chunk_size)), int(floor((pos.z + world.half) / _chunk_size)))


func _valid(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < _chunks_per_side and c.y < _chunks_per_side


func _lod_for(ring: int) -> int:
	if ring <= 1:
		return 1
	if ring <= 3:
		return 2
	return 4


func _update_center(pos: Vector3, force: bool) -> void:
	var c := _chunk_of(pos)
	if c == _center and not force:
		return
	_center = c
	var wanted := {}
	for dz in range(-visible_rings, visible_rings + 1):
		for dx in range(-visible_rings, visible_rings + 1):
			var cc := c + Vector2i(dx, dz)
			if _valid(cc):
				wanted[cc] = maxi(absi(dx), absi(dz))
	# drop far chunks
	for cc in _visual.keys():
		if not wanted.has(cc):
			(_visual[cc].node as Node).queue_free()
			_visual.erase(cc)
	# queue new chunks / LOD changes, nearest first
	_queue.clear()
	var keys := wanted.keys()
	keys.sort_custom(func(a, b): return wanted[a] < wanted[b])
	for cc in keys:
		var ring: int = wanted[cc]
		var lod := _lod_for(ring)
		var trees := ring <= tree_rings
		if not _visual.has(cc) or _visual[cc].lod != lod or _visual[cc].trees != trees:
			_queue.append(cc)


func _build_next() -> void:
	var cc: Vector2i = _queue.pop_front()
	var ring := maxi(absi(cc.x - _center.x), absi(cc.y - _center.y))
	if ring > visible_rings:
		return
	var lod := _lod_for(ring)
	var with_trees := ring <= tree_rings
	var node := Node3D.new()
	node.name = "Chunk_%d_%d" % [cc.x, cc.y]
	node.add_child(_build_terrain_mesh(cc, lod))
	var wmesh := _build_water_mesh(cc, lod)
	if wmesh:
		node.add_child(wmesh)
	if with_trees:
		var t := _build_trees(cc)
		if t:
			node.add_child(t)
	add_child(node)
	if _visual.has(cc):
		(_visual[cc].node as Node).queue_free()
	_visual[cc] = {"node": node, "lod": lod, "trees": with_trees}


# --- terrain mesh ----------------------------------------------------------------
func _build_terrain_mesh(cc: Vector2i, step: int) -> MeshInstance3D:
	var n := chunk_cells / step + 1
	var verts := PackedVector3Array()
	verts.resize(n * n + 4 * n)
	var normals := PackedVector3Array()
	normals.resize(n * n + 4 * n)
	var ix0 := cc.x * chunk_cells
	var iz0 := cc.y * chunk_cells
	var sp := world.spacing
	var i := 0
	for z in n:
		for x in n:
			var gx := ix0 + x * step
			var gz := iz0 + z * step
			verts[i] = Vector3(gx * sp - world.half, world.h_at_index(gx, gz), gz * sp - world.half)
			var dhx := world.h_at_index(gx + step, gz) - world.h_at_index(gx - step, gz)
			var dhz := world.h_at_index(gx, gz + step) - world.h_at_index(gx, gz - step)
			normals[i] = Vector3(-dhx, 2.0 * step * sp, -dhz).normalized()
			i += 1
	var idx := PackedInt32Array()
	for z in n - 1:
		for x in n - 1:
			var a := z * n + x
			idx.append_array([a, a + 1, a + n, a + 1, a + n + 1, a + n])
	# skirts hide cracks between different LODs
	var edges := [
		range(0, n),                                  # top row
		range(n * (n - 1), n * n),                    # bottom row
		range(0, n * n, n),                           # left column
		range(n - 1, n * n, n),                       # right column
	]
	var base := n * n
	for e in edges:
		var list: Array = Array(e)
		for k in list.size():
			var v: Vector3 = verts[list[k]]
			verts[base + k] = v - Vector3(0, 3.0, 0)
			normals[base + k] = normals[list[k]]
		for k in list.size() - 1:
			var a: int = list[k]
			var b: int = list[k + 1]
			idx.append_array([a, b, base + k, b, base + k + 1, base + k])
			idx.append_array([a, base + k, b, b, base + k, base + k + 1])
		base += list.size()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _terrain_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if step > 1 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return mi


func _build_water_mesh(cc: Vector2i, step: int) -> MeshInstance3D:
	var ix0 := cc.x * chunk_cells
	var iz0 := cc.y * chunk_cells
	var sp := world.spacing
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	for z in range(0, chunk_cells, step):
		for x in range(0, chunk_cells, step):
			var c := [Vector2i(ix0 + x, iz0 + z), Vector2i(ix0 + x + step, iz0 + z), Vector2i(ix0 + x + step, iz0 + z + step), Vector2i(ix0 + x, iz0 + z + step)]
			var lv := []
			var sum := 0.0
			var wet := 0
			for p in c:
				var w := world.water_at_index(p.x, p.y)
				lv.append(w)
				if w > -999.0:
					sum += w
					wet += 1
			if wet == 0:
				continue
			var avg := sum / wet
			var q := []
			var dc := []
			for k in 4:
				var p: Vector2i = c[k]
				var y: float = lv[k] if lv[k] > -999.0 else avg
				q.append(Vector3(p.x * sp - world.half, y, p.y * sp - world.half))
				# water depth at this vertex drives colour and opacity
				dc.append(Color(clampf((y - world.h_at_index(p.x, p.y)) / 2.0, 0.0, 1.0), 0, 0))
			verts.append_array([q[0], q[1], q[2], q[0], q[2], q[3]])
			cols.append_array([dc[0], dc[1], dc[2], dc[0], dc[2], dc[3]])
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _water_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


# --- trees -------------------------------------------------------------------------
func _bucket_trees() -> void:
	var t := world.trees
	for i in range(0, t.size(), 4):
		var cc := _chunk_of(Vector3(t[i], 0, t[i + 1]))
		if not _tree_buckets.has(cc):
			_tree_buckets[cc] = PackedFloat32Array()
		(_tree_buckets[cc] as PackedFloat32Array).append_array([t[i], t[i + 1], t[i + 2], t[i + 3]])


func _build_trees(cc: Vector2i) -> Node3D:
	if not _tree_buckets.has(cc):
		return null
	var t: PackedFloat32Array = _tree_buckets[cc]
	var by_kind := {}
	for i in range(0, t.size(), 4):
		var k := int(t[i + 2])
		if not by_kind.has(k):
			by_kind[k] = []
		by_kind[k].append(i)
	var root := Node3D.new()
	for k in by_kind:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _tree_meshes[k]
		var list: Array = by_kind[k]
		mm.instance_count = list.size()
		for j in list.size():
			var i: int = list[j]
			var x := t[i]
			var z := t[i + 1]
			var s := t[i + 3]
			var yaw := fmod(x * 12.9898 + z * 78.233, TAU)
			var b := Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s))
			mm.set_instance_transform(j, Transform3D(b, Vector3(x, world.height_at(x, z) - 0.2, z)))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		root.add_child(mmi)
	return root


# --- collision ------------------------------------------------------------------------
func _update_collision() -> void:
	var wanted := {}
	for a in anchors:
		if not is_instance_valid(a):
			continue
		var c := _chunk_of(a.global_position)
		for dz in range(-collision_rings, collision_rings + 1):
			for dx in range(-collision_rings, collision_rings + 1):
				var cc := c + Vector2i(dx, dz)
				if _valid(cc):
					wanted[cc] = true
	for cc in _collision.keys():
		if not wanted.has(cc):
			(_collision[cc] as Node).queue_free()
			_collision.erase(cc)
	for cc in wanted:
		if not _collision.has(cc):
			_collision[cc] = _build_collision(cc)


func _build_collision(cc: Vector2i) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "Col_%d_%d" % [cc.x, cc.y]
	body.collision_layer = 1
	body.add_to_group("terrain")
	var n := chunk_cells + 1
	var sp := world.spacing
	var data := PackedFloat32Array()
	data.resize(n * n)
	var ix0 := cc.x * chunk_cells
	var iz0 := cc.y * chunk_cells
	for z in n:
		for x in n:
			data[z * n + x] = world.h_at_index(ix0 + x, iz0 + z) / sp
	var shape := HeightMapShape3D.new()
	shape.map_width = n
	shape.map_depth = n
	shape.map_data = data
	var cs := CollisionShape3D.new()
	cs.shape = shape
	# heightmap cells are 1 unit apart: scale uniformly by the grid spacing
	cs.scale = Vector3(sp, sp, sp)
	var center := Vector3((ix0 + chunk_cells * 0.5) * sp - world.half, 0.0, (iz0 + chunk_cells * 0.5) * sp - world.half)
	body.position = center
	body.add_child(cs)
	# tree trunks (poplars and broadleaf; shrubs are drive-through)
	if _tree_buckets.has(cc):
		var t: PackedFloat32Array = _tree_buckets[cc]
		var trunk := CylinderShape3D.new()
		trunk.radius = 0.3
		trunk.height = 4.0
		for i in range(0, t.size(), 4):
			if int(t[i + 2]) == 2:
				continue
			var tc := CollisionShape3D.new()
			tc.shape = trunk
			tc.position = Vector3(t[i], world.height_at(t[i], t[i + 1]) + 2.0, t[i + 1]) - center
			body.add_child(tc)
	add_child(body)
	return body


# --- materials & meshes ---------------------------------------------------------------------
func _make_materials() -> void:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_back, diffuse_lambert, specular_disabled;
// map-wide colour (1 px = 1 m), smoothly filtered
uniform sampler2D color_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// surface id per metre (nearest) selects a tiling detail texture
uniform sampler2D surface_tex : filter_nearest, repeat_disable;
uniform sampler2DArray detail_tex : filter_linear_mipmap, repeat_enable;
uniform float map_size = 2048.0;
uniform float detail_metres = 3.0;
uniform float detail_strength = 0.9;
uniform float detail_fade = 80.0;
varying vec3 world_pos;
void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	vec2 uv = (world_pos.xz + map_size * 0.5) / map_size;
	vec3 macro = texture(color_tex, uv).rgb;
	float id = floor(texture(surface_tex, uv).r * 255.0 + 0.5);
	float d = texture(detail_tex, vec3(world_pos.xz / detail_metres, id)).r;
	float k = detail_strength * (1.0 - smoothstep(detail_fade * 0.4, detail_fade, length(VERTEX)));
	ALBEDO = macro * mix(1.0, d * 2.0, k);
	ROUGHNESS = 1.0;
}
"""
	_terrain_mat = ShaderMaterial.new()
	_terrain_mat.shader = sh
	_terrain_mat.set_shader_parameter("color_tex", load(SliceWorld.DIR + "color.png"))
	_terrain_mat.set_shader_parameter("surface_tex", _surface_texture())
	_terrain_mat.set_shader_parameter("detail_tex", _detail_texture())
	_terrain_mat.set_shader_parameter("map_size", world.size)

	var wsh := Shader.new()
	wsh.code = """
shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx, depth_draw_opaque;
uniform vec4 deep : source_color = vec4(0.08, 0.2, 0.27, 0.93);
uniform vec4 shallow : source_color = vec4(0.45, 0.62, 0.6, 0.35);
varying vec3 world_pos;
varying float depth;
void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	depth = COLOR.r;
	VERTEX.y += sin(world_pos.x * 0.35 + TIME * 1.3) * 0.03 + sin(world_pos.z * 0.27 - TIME * 1.1) * 0.03;
}
void fragment() {
	float ripple = sin(world_pos.x * 1.7 + TIME * 2.0) * sin(world_pos.z * 1.3 - TIME * 1.6);
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	// deeper water is darker and more opaque; a pale foam line where it meets the bank
	vec4 c = mix(shallow, deep, clamp(depth * 1.4 + fres * 0.3, 0.0, 1.0));
	float foam = (1.0 - smoothstep(0.02, 0.12, depth)) * (0.6 + 0.4 * ripple);
	ALBEDO = mix(c.rgb + ripple * 0.03, vec3(0.85, 0.88, 0.86), foam * 0.6);
	ALPHA = max(c.a, foam * 0.7);
	ROUGHNESS = 0.08;
	METALLIC = 0.0;
}
"""
	_water_mat = ShaderMaterial.new()
	_water_mat.shader = wsh


func _surface_texture() -> ImageTexture:
	var img := Image.create_from_data(world.surf_size, world.surf_size, false, Image.FORMAT_R8, world.surface)
	return ImageTexture.create_from_image(img)


## detail.png is a vertical strip of 256 px tiles, one per surface id.
func _detail_texture() -> Texture2DArray:
	var strip := (load(SliceWorld.DIR + "detail.png") as Texture2D).get_image()
	if strip.is_compressed():
		strip.decompress()
	strip.convert(Image.FORMAT_RGB8)
	var tile := strip.get_width()
	var layers: Array[Image] = []
	for i in strip.get_height() / tile:
		var im := strip.get_region(Rect2i(0, i * tile, tile, tile))
		im.generate_mipmaps()
		layers.append(im)
	var arr := Texture2DArray.new()
	arr.create_from_images(layers)
	return arr


func _make_tree_meshes() -> void:
	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.36, 0.3, 0.24)
	trunk_mat.roughness = 1.0
	# poplar: tall thin column
	_tree_meshes[0] = _tree_mesh(trunk_mat, Color(0.33, 0.45, 0.22), 0.14, 3.0, 1.1, 10.0, 6, 0.0)
	# broadleaf: round low-poly crown
	_tree_meshes[1] = _tree_mesh(trunk_mat, Color(0.26, 0.38, 0.18), 0.2, 2.2, 2.8, 4.8, 7, 1.0)
	# magredi shrub
	_tree_meshes[2] = _tree_mesh(trunk_mat, Color(0.42, 0.44, 0.24), 0.06, 0.3, 0.9, 1.1, 5, 1.0)


func _tree_mesh(trunk_mat: Material, leaf: Color, tr: float, th: float, cr: float, ch: float, seg: int, roundness: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	var mesh := ArrayMesh.new()
	var trunk := CylinderMesh.new()
	trunk.top_radius = tr * 0.7
	trunk.bottom_radius = tr
	trunk.height = th
	trunk.radial_segments = 5
	trunk.rings = 1
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0, th * 0.5, 0)))
	st.set_material(trunk_mat)
	st.commit(mesh)
	var crown: PrimitiveMesh
	if roundness > 0.5:
		var sm := SphereMesh.new()
		sm.radius = cr
		sm.height = ch
		sm.radial_segments = seg
		sm.rings = 3
		crown = sm
	else:
		var cm := CylinderMesh.new()
		cm.top_radius = cr * 0.25
		cm.bottom_radius = cr
		cm.height = ch
		cm.radial_segments = seg
		cm.rings = 2
		crown = cm
	var leaf_mat := StandardMaterial3D.new()
	leaf_mat.albedo_color = leaf
	leaf_mat.roughness = 1.0
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(crown, 0, Transform3D(Basis(), Vector3(0, th + ch * 0.45, 0)))
	st.set_material(leaf_mat)
	st.commit(mesh)
	return mesh

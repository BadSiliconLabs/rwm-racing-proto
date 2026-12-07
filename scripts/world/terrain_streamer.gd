## Streams the slice around one or more anchors (usually the cars).
##  * visual chunks (terrain mesh + water + trees) with 3 levels of detail.
##    Their vertex data is computed on worker threads; the main thread only
##    turns finished data into meshes, so streaming doesn't stutter.
##  * collision chunks (heightmap + tree trunks) around each anchor. The ring
##    the car is on is always present; the next ring is pre-built one chunk
##    per physics frame so the car never waits for its ground.
class_name TerrainStreamer
extends Node3D

@export var chunk_cells: int = 64          ## height cells per chunk side (64 * 2 m = 128 m)
@export var visible_rings: int = 5         ## chunks around the anchor that are drawn
@export var tree_rings: int = 3            ## chunks around the anchor that show trees
@export var crop_rings: int = 2            ## chunks around the anchor that show crop fields in 3D
@export var collision_rings: int = 1       ## chunks around each anchor that must have physics
@export var prefetch_rings: int = 2        ## physics chunks built ahead of time, one per frame
@export var max_tasks: int = 3             ## chunk builds running on worker threads at once
@export var adds_per_frame: int = 2        ## finished chunks turned into meshes per frame

var world: SliceWorld
var anchors: Array[Node3D] = []
## What the visual chunks follow (the camera's subject); defaults to anchors[0].
var view_anchor: Node3D

var _chunks_per_side: int
var _chunk_size: float
var _visual := {}        # Vector2i -> {node, lod, trees}
var _collision := {}     # Vector2i -> {body: StaticBody3D}
var _tree_buckets := {}  # Vector2i -> PackedFloat32Array (x, z, kind, scale)
var _crop_mat: ShaderMaterial
var _terrain_mat: ShaderMaterial
var _water_mat: ShaderMaterial
var _tree_meshes := {}   # kind -> Mesh
var _trunk_shape: CylinderShape3D
var _trunk_index := {}   # Vector2i chunk -> {tree key: shape index in that chunk's body}
var _fallen_root: Node3D
var _fallen: Array[Node3D] = []
var _center := Vector2i(-999, -999)
var _wanted := {}        # Vector2i -> ring
var _queue: Array[Vector2i] = []
var _tasks := {}         # task id -> [cc, lod, trees]
var _done: Array = []    # finished chunk data waiting to be added
var _mutex := Mutex.new()


func setup(w: SliceWorld) -> void:
	world = w
	_chunk_size = chunk_cells * world.spacing
	_chunks_per_side = int(ceil(float(world.grid - 1) / chunk_cells))
	_make_materials()
	_make_tree_meshes()
	_bucket_trees()
	_crop_mat = _make_crop_material()
	_trunk_shape = CylinderShape3D.new()
	_trunk_shape.radius = 0.3
	_trunk_shape.height = 4.0


## Build everything around a point synchronously (loading / spawn / teleport).
func prime(pos: Vector3) -> void:
	_update_center(pos, true)
	for cc in _queue:
		var ring: int = _wanted[cc]
		_add_chunk(_compute_chunk(cc, _lod_for(ring), ring <= tree_rings, ring <= crop_rings))
	_queue.clear()
	_update_collision(true, pos)


func _exit_tree() -> void:
	for id in _tasks:
		WorkerThreadPool.wait_for_task_completion(id)


func _process(_dt: float) -> void:
	if world == null or anchors.is_empty():
		return
	var a: Node3D = view_anchor if is_instance_valid(view_anchor) else anchors[0]
	if is_instance_valid(a):
		_update_center(a.global_position, false)
	_update_crop_rebuilds()
	# collect finished background builds
	for id in _tasks.keys():
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			_tasks.erase(id)
	# start new builds, nearest first
	while _tasks.size() < max_tasks and not _queue.is_empty():
		var cc: Vector2i = _queue.pop_front()
		if not _wanted.has(cc):
			continue
		var ring: int = _wanted[cc]
		var lod := _lod_for(ring)
		var trees := ring <= tree_rings
		var crops := ring <= crop_rings
		var id := WorkerThreadPool.add_task(_build_task.bind(cc, lod, trees, crops), false, "chunk")
		_tasks[id] = [cc, lod, trees]
	# add a few finished chunks to the scene
	_mutex.lock()
	var ready := _done.slice(0, adds_per_frame)
	_done = _done.slice(adds_per_frame)
	_mutex.unlock()
	for data in ready:
		var cc: Vector2i = data.cc
		if _wanted.has(cc) and _lod_for(_wanted[cc]) == data.lod:
			_add_chunk(data)


func _physics_process(_dt: float) -> void:
	if world != null:
		_update_collision(false, Vector3.ZERO)


func _build_task(cc: Vector2i, lod: int, trees: bool, crops: bool) -> void:
	var data := _compute_chunk(cc, lod, trees, crops)
	_mutex.lock()
	_done.append(data)
	_mutex.unlock()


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
	_wanted.clear()
	for dz in range(-visible_rings, visible_rings + 1):
		for dx in range(-visible_rings, visible_rings + 1):
			var cc := c + Vector2i(dx, dz)
			if _valid(cc):
				_wanted[cc] = maxi(absi(dx), absi(dz))
	for cc in _visual.keys():
		if not _wanted.has(cc):
			(_visual[cc].node as Node).queue_free()
			_visual.erase(cc)
	_queue.clear()
	var keys := _wanted.keys()
	keys.sort_custom(func(a, b): return _wanted[a] < _wanted[b])
	for cc in keys:
		var ring: int = _wanted[cc]
		var lod := _lod_for(ring)
		var trees := ring <= tree_rings
		var crops := ring <= crop_rings
		if not _visual.has(cc) or _visual[cc].lod != lod or _visual[cc].trees != trees or _visual[cc].crops != crops:
			_queue.append(cc)


# --- background: pure data, no scene access ------------------------------------------
func _compute_chunk(cc: Vector2i, step: int, with_trees: bool, with_crops := false) -> Dictionary:
	var g := world.grid
	var hts := world.heights
	var wat := world.water
	var sp := world.spacing
	var half := world.half
	var n := chunk_cells / step + 1
	var ix0 := cc.x * chunk_cells
	var iz0 := cc.y * chunk_cells
	var gmax := g - 1
	# --- terrain vertices + normals (direct array reads, clamped indices) ---
	var verts := PackedVector3Array()
	verts.resize(n * n + 4 * n)
	var normals := PackedVector3Array()
	normals.resize(n * n + 4 * n)
	var i := 0
	for z in n:
		var gz := mini(iz0 + z * step, gmax)
		var zl := maxi(gz - step, 0) * g
		var zh := mini(gz + step, gmax) * g
		var row := gz * g
		for x in n:
			var gx := mini(ix0 + x * step, gmax)
			verts[i] = Vector3(gx * sp - half, hts[row + gx], gz * sp - half)
			var dhx := hts[row + mini(gx + step, gmax)] - hts[row + maxi(gx - step, 0)]
			var dhz := hts[zh + gx] - hts[zl + gx]
			normals[i] = Vector3(-dhx, 2.0 * step * sp, -dhz).normalized()
			i += 1
	var idx := PackedInt32Array()
	idx.resize((n - 1) * (n - 1) * 6)
	var k := 0
	for z in n - 1:
		for x in n - 1:
			var a := z * n + x
			idx[k] = a
			idx[k + 1] = a + 1
			idx[k + 2] = a + n
			idx[k + 3] = a + 1
			idx[k + 4] = a + n + 1
			idx[k + 5] = a + n
			k += 6
	# skirts hide cracks between different LODs
	var base := n * n
	for e in 4:
		for j in n:
			var src: int
			match e:
				0: src = j
				1: src = n * (n - 1) + j
				2: src = j * n
				_: src = j * n + n - 1
			verts[base + j] = verts[src] - Vector3(0, 3.0, 0)
			normals[base + j] = normals[src]
			if j < n - 1:
				var nxt: int
				match e:
					0: nxt = j + 1
					1: nxt = n * (n - 1) + j + 1
					2: nxt = (j + 1) * n
					_: nxt = (j + 1) * n + n - 1
				idx.append_array([src, nxt, base + j, nxt, base + j + 1, base + j])
				idx.append_array([src, base + j, nxt, nxt, base + j, base + j + 1])
		base += n
	# --- water: quads where any corner has a water level ---
	var wverts := PackedVector3Array()
	var wcols := PackedColorArray()
	for z in range(0, chunk_cells, step):
		for x in range(0, chunk_cells, step):
			var x0 := mini(ix0 + x, gmax)
			var x1 := mini(ix0 + x + step, gmax)
			var z0 := mini(iz0 + z, gmax)
			var z1 := mini(iz0 + z + step, gmax)
			var l00 := wat[z0 * g + x0]
			var l10 := wat[z0 * g + x1]
			var l11 := wat[z1 * g + x1]
			var l01 := wat[z1 * g + x0]
			var wet := int(l00 > -999.0) + int(l10 > -999.0) + int(l11 > -999.0) + int(l01 > -999.0)
			if wet == 0:
				continue
			var avg := (maxf(l00, 0.0) * float(l00 > -999.0) + maxf(l10, 0.0) * float(l10 > -999.0) + maxf(l11, 0.0) * float(l11 > -999.0) + maxf(l01, 0.0) * float(l01 > -999.0)) / wet
			if l00 <= -999.0: l00 = avg
			if l10 <= -999.0: l10 = avg
			if l11 <= -999.0: l11 = avg
			if l01 <= -999.0: l01 = avg
			var q0 := Vector3(x0 * sp - half, l00, z0 * sp - half)
			var q1 := Vector3(x1 * sp - half, l10, z0 * sp - half)
			var q2 := Vector3(x1 * sp - half, l11, z1 * sp - half)
			var q3 := Vector3(x0 * sp - half, l01, z1 * sp - half)
			var c0 := Color(clampf((l00 - hts[z0 * g + x0]) * 0.5, 0.0, 1.0), 0, 0)
			var c1 := Color(clampf((l10 - hts[z0 * g + x1]) * 0.5, 0.0, 1.0), 0, 0)
			var c2 := Color(clampf((l11 - hts[z1 * g + x1]) * 0.5, 0.0, 1.0), 0, 0)
			var c3 := Color(clampf((l01 - hts[z1 * g + x0]) * 0.5, 0.0, 1.0), 0, 0)
			wverts.append_array([q0, q1, q2, q0, q2, q3])
			wcols.append_array([c0, c1, c2, c0, c2, c3])
	# --- trees: instance transforms per kind ---
	var tree_xf := {}
	var tree_keys := {}
	if with_trees and _tree_buckets.has(cc):
		var t: PackedFloat32Array = _tree_buckets[cc]
		for j in range(0, t.size(), 4):
			var kind := int(t[j + 2])
			var x := t[j]
			var zz := t[j + 1]
			var key := SliceWorld.tree_key(x, zz)
			if world.felled.has(key):
				continue
			if not tree_xf.has(kind):
				tree_xf[kind] = []
				tree_keys[kind] = []
			var s := t[j + 3]
			var yaw := fmod(x * 12.9898 + zz * 78.233, TAU)
			tree_xf[kind].append(Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s)), Vector3(x, world.height_at(x, zz) - 0.2, zz)))
			tree_keys[kind].append(key)
	var crop_mesh := _crop_arrays(cc) if with_crops else []
	return {"cc": cc, "lod": step, "trees": with_trees, "crops": with_crops, "verts": verts, "normals": normals, "idx": idx,
			"wverts": wverts, "wcols": wcols, "tree_xf": tree_xf, "tree_keys": tree_keys, "crop": crop_mesh}


# --- main thread: make meshes from finished data ---------------------------------------
func _add_chunk(d: Dictionary) -> void:
	var cc: Vector2i = d.cc
	var node := Node3D.new()
	node.name = "Chunk_%d_%d" % [cc.x, cc.y]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = d.verts
	arrays[Mesh.ARRAY_NORMAL] = d.normals
	arrays[Mesh.ARRAY_INDEX] = d.idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _terrain_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if d.lod == 1 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(mi)
	if not (d.wverts as PackedVector3Array).is_empty():
		var wa := []
		wa.resize(Mesh.ARRAY_MAX)
		wa[Mesh.ARRAY_VERTEX] = d.wverts
		wa[Mesh.ARRAY_COLOR] = d.wcols
		var wm := ArrayMesh.new()
		wm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, wa)
		var wmi := MeshInstance3D.new()
		wmi.mesh = wm
		wmi.material_override = _water_mat
		wmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(wmi)
	var tree_mm := {}
	for kind in d.tree_xf:
		var list: Array = d.tree_xf[kind]
		var mm := MultiMesh.new()
		tree_mm[kind] = mm
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _tree_meshes[kind]
		mm.instance_count = list.size()
		for j in list.size():
			mm.set_instance_transform(j, list[j])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		node.add_child(mmi)
	var crop_nodes := []
	var tiles: Array = d.get("crop", [])
	for q in 4:
		var cmi: MeshInstance3D = _crop_mesh(tiles[q]) if q < tiles.size() else null
		if cmi:
			node.add_child(cmi)
		crop_nodes.append(cmi)
	add_child(node)
	if _visual.has(cc):
		(_visual[cc].node as Node).queue_free()
	_visual[cc] = {"node": node, "lod": d.lod, "trees": d.trees, "crops": d.get("crops", false), "crop_nodes": crop_nodes,
		"tree_mm": tree_mm, "tree_keys": d.get("tree_keys", {})}


func _crop_mesh(cm: Array) -> MeshInstance3D:
	if cm.is_empty():
		return null
	var ca := []
	ca.resize(Mesh.ARRAY_MAX)
	ca[Mesh.ARRAY_VERTEX] = cm[0]
	ca[Mesh.ARRAY_NORMAL] = cm[1]
	ca[Mesh.ARRAY_COLOR] = cm[2]
	ca[Mesh.ARRAY_TEX_UV] = cm[3]
	ca[Mesh.ARRAY_TEX_UV2] = cm[4]
	var cmesh := ArrayMesh.new()
	cmesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ca)
	var cmi := MeshInstance3D.new()
	cmi.name = "Crops"
	cmi.mesh = cmesh
	cmi.material_override = _crop_mat
	cmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return cmi


# --- trees ---------------------------------------------------------------------------------
## Trees (not shrubs) whose trunk lies within `radius` of `p`: [{x, z, kind, scale, key}].
func trees_near(p: Vector3, radius: float) -> Array:
	var out := []
	var c := _chunk_of(p)
	for dz in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			var cc := c + Vector2i(dx, dz)
			if not _tree_buckets.has(cc):
				continue
			var t: PackedFloat32Array = _tree_buckets[cc]
			for i in range(0, t.size(), 4):
				if int(t[i + 2]) == 2:
					continue
				var d := Vector2(t[i] - p.x, t[i + 1] - p.z).length()
				if d > radius:
					continue
				var key := SliceWorld.tree_key(t[i], t[i + 1])
				if world.felled.has(key):
					continue
				out.append({"x": t[i], "z": t[i + 1], "kind": int(t[i + 2]), "scale": t[i + 3], "key": key, "cc": cc})
	return out


## Knock a tree down: its trunk stops colliding at once, the standing tree
## disappears and a copy falls over away from `push` and stays lying there.
func fell_tree(tree: Dictionary, push: Vector3) -> void:
	var key: Vector2i = tree.key
	if world.felled.has(key):
		return
	world.felled[key] = true
	var cc: Vector2i = tree.cc
	if _collision.has(cc) and _trunk_index.has(cc) and _trunk_index[cc].has(key):
		var body: StaticBody3D = _collision[cc]
		PhysicsServer3D.body_set_shape_disabled(body.get_rid(), _trunk_index[cc][key], true)
	if _visual.has(cc):
		var v: Dictionary = _visual[cc]
		var kind: int = tree.kind
		if v.tree_keys.has(kind):
			var k: int = (v.tree_keys[kind] as Array).find(key)
			if k >= 0:
				var mm: MultiMesh = v.tree_mm[kind]
				mm.set_instance_transform(k, Transform3D(Basis().scaled(Vector3(0.001, 0.001, 0.001)), Vector3(tree.x, -500, tree.z)))
	# the falling copy: the harder the hit, the faster it goes and the further
	# it is thrown; at speed it is launched, spinning, and skids to a stop
	if _fallen_root == null:
		_fallen_root = Node3D.new()
		_fallen_root.name = "FallenTrees"
		add_child(_fallen_root)
	var s: float = tree.scale
	var base := Vector3(tree.x, world.height_at(tree.x, tree.z) - 0.2, tree.z)
	var pivot := Node3D.new()
	pivot.position = base
	var yaw := fmod(float(tree.x) * 12.9898 + float(tree.z) * 78.233, TAU)
	var mi := MeshInstance3D.new()
	mi.mesh = _tree_meshes[tree.kind]
	mi.transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s)), Vector3.ZERO)
	pivot.add_child(mi)
	_fallen_root.add_child(pivot)
	var flat := Vector3(push.x, 0, push.z)
	var spd := flat.length()
	var dir := flat / spd if spd > 0.01 else Vector3.FORWARD
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	# a little to one side, never straight: it reads as being knocked, not tipped
	dir = dir.rotated(Vector3.UP, rng.randf_range(-0.35, 0.35))
	var axis := Vector3.UP.cross(dir).normalized()
	var hard := clampf((spd - 4.0) / 18.0, 0.0, 1.0)          # 0 at ~15 km/h, 1 at ~80 km/h
	var fall_t := lerpf(0.75, 0.32, hard)
	var throw := lerpf(1.5, 9.0, hard) * s                       # metres it is shoved along
	var lift := lerpf(0.0, 2.2, hard * hard)                      # launched at speed
	var spin := rng.randf_range(-0.6, 0.6) * hard                 # turns as it goes
	var end_pos := base + dir * throw
	end_pos.y = world.height_at(end_pos.x, end_pos.z) - 0.1
	var tw := pivot.create_tween()
	tw.set_parallel(true)
	tw.tween_method(func(a: float): pivot.basis = Basis(Vector3.UP, spin * a / 1.5) * Basis(axis, a), 0.0, deg_to_rad(88.0), fall_t).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_method(func(u: float):
		var p := base.lerp(end_pos, 1.0 - (1.0 - u) * (1.0 - u))      # fast, then slows on the ground
		p.y = lerpf(base.y, end_pos.y, u) + lift * 4.0 * u * (1.0 - u)
		pivot.position = p, 0.0, 1.0, fall_t + 0.45 * hard + 0.15)
	tw.set_parallel(false)
	tw.tween_method(func(a: float): pivot.basis = Basis(Vector3.UP, spin / 1.5 * deg_to_rad(88.0)) * Basis(axis, a), deg_to_rad(88.0), deg_to_rad(82.0), 0.12)
	tw.tween_method(func(a: float): pivot.basis = Basis(Vector3.UP, spin / 1.5 * deg_to_rad(88.0)) * Basis(axis, a), deg_to_rad(82.0), deg_to_rad(87.0), 0.18)
	_fallen.append(pivot)
	if _fallen.size() > 300:
		(_fallen.pop_front() as Node).queue_free()
	_burst(base + Vector3.UP * 1.2, flat, hard)


var _burst_mat: StandardMaterial3D
var _crunch: AudioStreamWAV


## Leaves, twigs and wood chips flying off a hit tree, and a crunch.
func _burst(at: Vector3, push: Vector3, hard: float) -> void:
	if _burst_mat == null:
		_burst_mat = StandardMaterial3D.new()
		_burst_mat.vertex_color_use_as_albedo = true
		_burst_mat.roughness = 1.0
	var p := CPUParticles3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.18, 0.06, 0.12)
	bm.material = _burst_mat
	p.mesh = bm
	p.one_shot = true
	p.explosiveness = 0.95
	p.amount = int(lerpf(24, 70, hard))
	p.lifetime = 1.6
	p.direction = (push.normalized() * 0.6 + Vector3.UP).normalized()
	p.spread = 55.0
	p.initial_velocity_min = 3.0 + 4.0 * hard
	p.initial_velocity_max = 7.0 + 9.0 * hard
	p.angular_velocity_min = -400.0
	p.angular_velocity_max = 400.0
	p.gravity = Vector3(0, -9.0, 0)
	p.damping_min = 1.0
	p.damping_max = 3.0
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 1.2
	var grad := Gradient.new()
	grad.set_color(0, Color(0.3, 0.45, 0.18))
	grad.set_color(1, Color(0.5, 0.38, 0.22))
	p.color_initial_ramp = grad
	p.position = at
	add_child(p)
	p.emitting = true
	get_tree().create_timer(2.0).timeout.connect(p.queue_free)
	# crunch: a short burst of noise over a low thud, made once
	if _crunch == null:
		_crunch = AudioStreamWAV.new()
		_crunch.format = AudioStreamWAV.FORMAT_16_BITS
		_crunch.mix_rate = 22050
		var n := 22050 * 6 / 10
		var data := PackedByteArray()
		data.resize(n * 2)
		var r := RandomNumberGenerator.new()
		r.seed = 5
		var lp := 0.0
		for i in n:
			var tt := float(i) / 22050.0
			var crack := r.randf_range(-1.0, 1.0) * exp(-tt * 9.0) * (0.6 + 0.4 * float(r.randf() < 0.3))
			lp = lerpf(lp, crack, 0.35)
			var thud := sin(TAU * (70.0 - 30.0 * tt) * tt) * exp(-tt * 7.0)
			var v := clampf(lp * 0.8 + thud * 0.7, -1.0, 1.0)
			data.encode_s16(i * 2, int(v * 30000.0))
		_crunch.data = data
	var sp := AudioStreamPlayer3D.new()
	sp.stream = _crunch
	sp.position = at
	sp.volume_db = lerpf(-4.0, 4.0, hard)
	sp.pitch_scale = randf_range(0.85, 1.1)
	sp.unit_size = 12.0
	add_child(sp)
	sp.play()
	sp.finished.connect(sp.queue_free)


func _bucket_trees() -> void:
	var tmp := {}
	var t := world.trees
	for i in range(0, t.size(), 4):
		var cc := _chunk_of(Vector3(t[i], 0, t[i + 1]))
		if not tmp.has(cc):
			tmp[cc] = []
		tmp[cc].append_array([t[i], t[i + 1], t[i + 2], t[i + 3]])
	# packed arrays are values in GDScript: build them once, then store
	for cc in tmp:
		_tree_buckets[cc] = PackedFloat32Array(tmp[cc])


# --- crops --------------------------------------------------------------------------------
## Crop fields as a canopy: a surface at crop height that follows the ground,
## closed by a wall of plants at the field edge. Rows, stalks and the ragged
## maize top come from the crop shader, aligned to each field's direction.
## Pure data (runs on worker threads).
const CROP_HEIGHT := {1: 2.0, 2: 0.8, 3: 0.5}
## after a car went through: maize leaves bent stalks, wheat lies flat, soy is gone
const CROP_BENT := {1: 0.35, 2: 0.12, 3: 0.0}
const MAIZE_CREST := 0.35   ## ragged plant tips above the flat maize top

var _crop_dirty := {}       # Vector3i (chunk x, chunk z, tile) -> true
var _crop_jobs := {}        # task id -> Vector3i tile
var _crop_done: Array = []
var _noise_cache := {}      # Vector2i chunk -> [height noise, edge noise] (per-corner)


## Flatten crops under these points (usually the car's footprint) and queue
## a canopy rebuild for the chunks that changed.
func trample(points: Array) -> void:
	for cell in world.trample(points):
		var cc := Vector2i(cell.x / chunk_cells, cell.y / chunk_cells)
		var q := int((cell.x % chunk_cells) >= CROP_TILE) + 2 * int((cell.y % chunk_cells) >= CROP_TILE)
		_crop_dirty[Vector3i(cc.x, cc.y, q)] = true
		# cells on a tile edge also change the neighbouring tile's outline
		for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nb: Vector2i = cell + o * 2
			var ncc := Vector2i(nb.x / chunk_cells, nb.y / chunk_cells)
			var nq := int((nb.x % chunk_cells) >= CROP_TILE) + 2 * int((nb.y % chunk_cells) >= CROP_TILE)
			_crop_dirty[Vector3i(ncc.x, ncc.y, nq)] = true


func _crop_job(tile: Vector3i) -> void:
	var arr := _crop_tile_arrays(Vector2i(tile.x, tile.y), tile.z)
	_mutex.lock()
	_crop_done.append({"tile": tile, "crop": arr})
	_mutex.unlock()


func _update_crop_rebuilds() -> void:
	for id in _crop_jobs.keys():
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			_crop_jobs.erase(id)
	for tile in _crop_dirty.keys():
		if _crop_jobs.values().has(tile):
			continue
		_crop_dirty.erase(tile)
		var cc := Vector2i(tile.x, tile.y)
		if _visual.has(cc) and _visual[cc].get("crops", false):
			# high priority: these jump ahead of streaming work
			var id := WorkerThreadPool.add_task(_crop_job.bind(tile), true, "crops")
			_crop_jobs[id] = tile
	_mutex.lock()
	var ready := _crop_done
	_crop_done = []
	_mutex.unlock()
	for d in ready:
		var tile: Vector3i = d.tile
		var cc := Vector2i(tile.x, tile.y)
		if not _visual.has(cc) or not _visual[cc].has("crop_nodes"):
			continue
		var node: Node3D = _visual[cc].node
		var nodes: Array = _visual[cc].crop_nodes
		var old = nodes[tile.z]
		if is_instance_valid(old):
			node.remove_child(old)
			old.queue_free()
		var mi := _crop_mesh(d.crop)
		if mi:
			node.add_child(mi)
		nodes[tile.z] = mi


## Smooth canopy outlines with marching squares. Each crop state (standing or
## flattened maize / wheat, standing soy) becomes a 0..1 field on the cell
## corners, lightly blurred; the outline is where it crosses 0.5. The canopy
## top fills the inside and the plant walls follow the same outline, so field
## edges and trampled lanes are diagonal / curved instead of 2 m steps.
## Crop meshes come in tiles of CROP_TILE x CROP_TILE cells (64 m), 4 per
## chunk, so trampling only rebuilds the small tile the car is in.
const CROP_TILE := 32


func _tile_origin(cc: Vector2i, q: int) -> Vector2i:
	return Vector2i(cc.x * chunk_cells + (q % 2) * CROP_TILE, cc.y * chunk_cells + (q / 2) * CROP_TILE)


## All 4 crop tiles of a chunk (pure data, worker thread).
func _crop_arrays(cc: Vector2i) -> Array:
	var out := []
	for q in 4:
		out.append(_crop_tile_arrays(cc, q))
	return out


func _crop_tile_arrays(cc: Vector2i, tile_q: int) -> Array:
	var origin := _tile_origin(cc, tile_q)
	var size := CROP_TILE
	var key := Vector3i(cc.x, cc.y, tile_q)
	var cg := world.crop_grid
	if cg.is_empty():
		return []
	var tr := world.trampled
	var g := world.grid
	var gmax := g - 1
	var sp := world.spacing
	var half := world.half
	var M := 3                               # margin cells (blur + neighbours)
	var n := size + 2 * M                    # cells in the work area per side
	var cx0 := origin.x - M
	var cz0 := origin.y - M
	# which crop states occur here, and per-cell state ids
	var state := PackedInt32Array()
	state.resize(n * n)
	var angle := PackedFloat32Array()
	angle.resize(n * n)
	var shade := PackedFloat32Array()
	shade.resize(n * n)
	var present := {}
	for z in n:
		var gz := clampi(cz0 + z, 0, gmax - 1)
		for x in n:
			var gx := clampi(cx0 + x, 0, gmax - 1)
			var ci := gz * g + gx
			var t := int(cg[ci * 3])
			var sid := 0
			if t != 0:
				sid = t * 2 + int(tr[ci])        # 2,3 maize  4,5 wheat  6,7 soy
				angle[z * n + x] = float(cg[ci * 3 + 1]) / 255.0 * PI
				shade[z * n + x] = 0.9 + 0.2 * float(cg[ci * 3 + 2]) / 255.0
			state[z * n + x] = sid
			if sid != 0:
				present[sid] = true
	if present.is_empty():
		return []
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var cn := n + 1                          # corners per side
	# irregularity, from world position so neighbouring chunks agree:
	#  hn: canopy height (two octaves), wn: edge wobble. Never changes for a
	#  chunk, so it is cached (trample rebuilds reuse it).
	var hn: PackedFloat32Array
	var wn: PackedFloat32Array
	_mutex.lock()
	var cached = _noise_cache.get(key)
	_mutex.unlock()
	if cached != null:
		hn = cached[0]
		wn = cached[1]
	else:
		hn = PackedFloat32Array()
		hn.resize(cn * cn)
		wn = PackedFloat32Array()
		wn.resize(cn * cn)
		for z in cn:
			for x in cn:
				var px := (cx0 + x) * sp - half
				var pz := (cz0 + z) * sp - half
				hn[z * cn + x] = _vnoise(px, pz, 11.0, 7) * 0.7 + _vnoise(px, pz, 4.0, 13) * 0.3
				wn[z * cn + x] = _vnoise(px, pz, 6.0, 29)
		_mutex.lock()
		_noise_cache[key] = [hn, wn]
		_mutex.unlock()
	for sid_v in present:
		var sid: int = sid_v
		var t: int = sid / 2
		var flat: bool = (sid % 2) == 1
		var ht: float = CROP_BENT.get(t, 0.0) if flat else CROP_HEIGHT.get(t, 0.6)
		if ht <= 0.01:
			continue
		# which cells this layer covers. The flattened layer also reaches a cell
		# under the standing crop next to it: it is lower, so it stays hidden
		# there, and no bare strip opens between the two.
		var mem := PackedByteArray()
		mem.resize(n * n)
		for i in n * n:
			mem[i] = 1 if state[i] == sid else 0
		if flat:
			var standing := sid - 1
			for z in range(1, n - 1):
				for x in range(1, n - 1):
					var i := z * n + x
					if state[i] != standing:
						continue
					for o in [-1, 1, -n, n, -n - 1, -n + 1, n - 1, n + 1]:
						if state[i + o] == sid:
							mem[i] = 1
							break
		# corner field: share of the 4 surrounding cells in this layer, then a light blur
		var f := PackedFloat32Array()
		f.resize(cn * cn)
		for z in range(1, n):
			for x in range(1, n):
				var c := 0
				c += mem[(z - 1) * n + x - 1]
				c += mem[(z - 1) * n + x]
				c += mem[z * n + x - 1]
				c += mem[z * n + x]
				f[z * cn + x] = c * 0.25
		var fb := f.duplicate()
		for z in range(1, cn - 1):
			for x in range(1, cn - 1):
				var i := z * cn + x
				fb[i] = f[i] * 0.5 + (f[i - 1] + f[i + 1] + f[i - cn] + f[i + cn]) * 0.125
				# meandering edges: nudge the field where it is neither fully in nor out
				if fb[i] > 0.02 and fb[i] < 0.98:
					fb[i] += (wn[i] - 0.5) * 0.45
		# canopy height per corner: rises and dips, thin spots, lodged wheat
		var amp: float = 0.25
		if not flat:
			amp = {1: 0.14, 2: 0.15, 3: 0.2}.get(t, 0.1)
		var hc := PackedFloat32Array()
		hc.resize(cn * cn)
		for i in cn * cn:
			var v := hn[i]
			var hh := ht * (1.0 + (v - 0.5) * 2.0 * amp)
			if v < 0.18 and not flat:
				hh *= 0.55 if t == 2 else 0.8      # lodged wheat / thin patches
			hc[i] = hh
		# march the cells inside the chunk
		for z in range(M, M + size):
			for x in range(M, M + size):
				var v0 := fb[z * cn + x]
				var v1 := fb[z * cn + x + 1]
				var v2 := fb[(z + 1) * cn + x + 1]
				var v3 := fb[(z + 1) * cn + x]
				if v0 < 0.5 and v1 < 0.5 and v2 < 0.5 and v3 < 0.5:
					continue
				var wx := (cx0 + x) * sp - half
				var wz := (cz0 + z) * sp - half
				if v0 >= 0.5 and v1 >= 0.5 and v2 >= 0.5 and v3 >= 0.5 and mem[z * n + x] == 1:
					# fast path: fully inside the field, a plain quad on the grid heights
					var gx := clampi(cx0 + x, 0, gmax - 1)
					var gz := clampi(cz0 + z, 0, gmax - 1)
					var hts := world.heights
					var qa := Vector3(wx, hts[gz * g + gx] - 0.05 + hc[z * cn + x], wz)
					var qb := Vector3(wx + sp, hts[gz * g + gx + 1] - 0.05 + hc[z * cn + x + 1], wz)
					var qc := Vector3(wx + sp, hts[(gz + 1) * g + gx + 1] - 0.05 + hc[(z + 1) * cn + x + 1], wz + sp)
					var qd := Vector3(wx, hts[(gz + 1) * g + gx] - 0.05 + hc[(z + 1) * cn + x], wz + sp)
					verts.append_array([qa, qb, qc, qa, qc, qd])
					var cq := Color(shade[z * n + x], shade[z * n + x], shade[z * n + x])
					var uq := Vector2(angle[z * n + x], float(t))
					var tq := Vector2(2.0 if flat else 1.0, 1.0)
					for _i in 6:
						norms.append(Vector3.UP)
						cols.append(cq)
						uvs.append(uq)
						uv2s.append(tq)
					continue
				var corners := [Vector2(wx, wz), Vector2(wx + sp, wz), Vector2(wx + sp, wz + sp), Vector2(wx, wz + sp)]
				var vals := [v0, v1, v2, v3]
				# polygon of the inside part, walking the cell boundary
				var poly: Array[Vector2] = []
				var cross: Array[Vector2] = []
				for k in 4:
					var a: Vector2 = corners[k]
					var b: Vector2 = corners[(k + 1) % 4]
					var va: float = vals[k]
					var vb: float = vals[(k + 1) % 4]
					if va >= 0.5:
						poly.append(a)
					if (va >= 0.5) != (vb >= 0.5):
						var p := a.lerp(b, clampf((0.5 - va) / (vb - va), 0.0, 1.0))
						poly.append(p)
						cross.append(p)
				# per-cell look: from this cell if it is in the state, else a neighbour that is
				var ci := z * n + x
				var ref := ci
				if mem[ci] != 1:
					for o in [-1, 1, -n, n, -n - 1, -n + 1, n - 1, n + 1]:
						if ci + o >= 0 and ci + o < n * n and mem[ci + o] == 1:
							ref = ci + o
							break
				var col := Color(shade[ref], shade[ref], shade[ref])
				var uv := Vector2(angle[ref], float(t))
				var top_flag := 2.0 if flat else 1.0
				# top: fan over the inside polygon
				var h0 := hc[z * cn + x]
				var h1 := hc[z * cn + x + 1]
				var h2 := hc[(z + 1) * cn + x + 1]
				var h3 := hc[(z + 1) * cn + x]
				var top: Array[Vector3] = []
				for q in poly:
					var qu := clampf((q.x - wx) / sp, 0.0, 1.0)
					var qw := clampf((q.y - wz) / sp, 0.0, 1.0)
					var qh := lerpf(lerpf(h0, h1, qu), lerpf(h3, h2, qu), qw)
					top.append(Vector3(q.x, world.height_at(q.x, q.y) - 0.05 + qh, q.y))
				for k in range(1, top.size() - 1):
					verts.append_array([top[0], top[k], top[k + 1]])
					for _i in 3:
						norms.append(Vector3.UP)
						cols.append(col)
						uvs.append(uv)
						uv2s.append(Vector2(top_flag, 1.0))
				# walls along the outline (pairs of crossings)
				for k in range(0, cross.size() - 1, 2):
					var p0: Vector2 = cross[k]
					var p1: Vector2 = cross[k + 1]
					var d := p1 - p0
					if d.length() < 0.01:
						continue
					var nrm := Vector2(-d.y, d.x).normalized()
					# make the normal point out of the field (toward the lower side)
					var mid := (p0 + p1) * 0.5
					var probe := mid + nrm * 0.4
					var u := clampf((probe.x - wx) / sp, 0.0, 1.0)
					var w := clampf((probe.y - wz) / sp, 0.0, 1.0)
					var val := lerpf(lerpf(v0, v1, u), lerpf(v3, v2, u), w)
					if val > 0.5:
						nrm = -nrm
					var g0 := world.height_at(p0.x, p0.y) - 0.05
					var g1 := world.height_at(p1.x, p1.y) - 0.05
					var b0 := Vector3(p0.x, g0, p0.y)
					var b1 := Vector3(p1.x, g1, p1.y)
					# standing maize: the wall rises a little above the flat top and the
					# shader cuts that crest into ragged plant tips (no holes below the top)
					var crest := MAIZE_CREST if (t == 1 and not flat) else 0.0
					var u0 := clampf((p0.x - wx) / sp, 0.0, 1.0)
					var w0 := clampf((p0.y - wz) / sp, 0.0, 1.0)
					var u1 := clampf((p1.x - wx) / sp, 0.0, 1.0)
					var w1 := clampf((p1.y - wz) / sp, 0.0, 1.0)
					var hp0 := lerpf(lerpf(h0, h1, u0), lerpf(h3, h2, u0), w0)
					var hp1 := lerpf(lerpf(h0, h1, u1), lerpf(h3, h2, u1), w1)
					var t0 := b0 + Vector3(0, hp0 + crest, 0)
					var t1 := b1 + Vector3(0, hp1 + crest, 0)
					var n3 := Vector3(nrm.x, 0, nrm.y)
					verts.append_array([b0, b1, t1, b0, t1, t0])
					var wall_kind := 0.0
					if crest > 0.0:
						wall_kind = clampf(((hp0 + hp1) * 0.5) / ((hp0 + hp1) * 0.5 + crest), 0.11, 0.99)
					for fr in [0.0, 0.0, 1.0, 0.0, 1.0, 1.0]:
						norms.append(n3)
						cols.append(col)
						uvs.append(uv)
						uv2s.append(Vector2(wall_kind, fr))
	if verts.is_empty():
		return []
	return [verts, norms, cols, uvs, uv2s]


static func _hash2(ix: int, iz: int, seed: int) -> float:
	var h := (ix * 374761393 + iz * 668265263 + seed * 2147483647) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return float(h & 0xffff) / 65535.0


## Smooth value noise in 0..1 at world (x, z) with feature size `scale` metres.
static func _vnoise(x: float, z: float, scale: float, seed: int) -> float:
	var fx := x / scale
	var fz := z / scale
	var ix := int(floor(fx))
	var iz := int(floor(fz))
	var tx := fx - ix
	var tz := fz - iz
	tx = tx * tx * (3.0 - 2.0 * tx)
	tz = tz * tz * (3.0 - 2.0 * tz)
	var a := _hash2(ix, iz, seed)
	var b := _hash2(ix + 1, iz, seed)
	var c := _hash2(ix, iz + 1, seed)
	var d := _hash2(ix + 1, iz + 1, seed)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


func _make_crop_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;
varying vec3 wpos;
varying vec2 info;      // x: row angle, y: crop type
varying vec2 part;      // x: 1 top / 0 wall, y: height fraction
varying float wave;
global uniform vec4 wind;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	info = UV;
	part = UV2;
	// gusts roll across the field as waves, downwind
	float d = dot(wpos.xz, wind.xy);
	wave = (sin(d * 0.35 - TIME * 2.2) * 0.6 + sin(d * 0.13 - TIME * 0.9 + wpos.x * 0.05) * 0.4) * clamp(wind.z, 0.0, 2.0);
	bool standing = UV2.x > 0.5 && UV2.x < 1.5;
	if (standing) {
		VERTEX.y += wave * 0.05;
		VERTEX.xz += wind.xy * max(wave, 0.0) * 0.06;
	}
}
void fragment() {
	int t = int(info.y + 0.5);
	vec3 low; vec3 high; float spacing;
	if (t == 1) { low = vec3(0.17, 0.29, 0.1); high = vec3(0.42, 0.55, 0.21); spacing = 0.9; }
	else if (t == 2) { low = vec3(0.55, 0.45, 0.2); high = vec3(0.86, 0.74, 0.38); spacing = 0.45; }
	else { low = vec3(0.14, 0.26, 0.09); high = vec3(0.3, 0.45, 0.16); spacing = 0.7; }
	vec2 dir = vec2(cos(info.x), sin(info.x));
	float across = dot(wpos.xz, dir) / spacing;          // rows run along the field
	float along = dot(wpos.xz, vec2(-dir.y, dir.x));
	// fade the row pattern out where it would alias
	float aa = clamp(1.0 - fwidth(across) * 1.5, 0.0, 1.0);
	float row = 0.5 + 0.5 * cos(across * 6.2832);
	float clump = hash(floor(vec2(across, along / (spacing * 1.3))));
	vec3 c;
	if (part.x > 1.5) {
		// flattened by a car: drier, broken stalks lying around
		float lying = hash(floor(wpos.xz * 2.5));
		c = mix(low, high, 0.35 + 0.45 * lying) * vec3(1.08, 1.0, 0.78);
	} else if (part.x > 0.5) {
		c = mix(low, high, mix(0.6, row * 0.75 + clump * 0.25, aa));
	} else {
		// field edge: stalks, darker toward the ground
		float stalk = hash(floor(vec2((wpos.x + wpos.z) / (spacing * 0.5), 0.0)));
		c = mix(low * 0.7, high, part.y * 0.8 + stalk * 0.2);
		// ragged plant tips: only in the crest ABOVE the flat canopy top, so the
		// wall below the top is always closed (no holes into the field)
		if (part.x > 0.1) {
			// part.x carries this wall's top-of-canopy fraction (below it: always solid)
			float top = part.x;
			if (part.y > top + (1.0 - top) * stalk) { discard; }
		}
	}
	// larger patches of drier / greener crop
	vec2 q = wpos.xz / 14.0;
	vec2 qi = floor(q);
	vec2 qf = smoothstep(0.0, 1.0, fract(q));
	float pa = mix(mix(hash(qi), hash(qi + vec2(1.0, 0.0)), qf.x), mix(hash(qi + vec2(0.0, 1.0)), hash(qi + vec2(1.0, 1.0)), qf.x), qf.y);
	c *= mix(vec3(0.9, 0.94, 0.86), vec3(1.07, 1.03, 0.92), pa);
	if (part.x > 0.5 && part.x < 1.5) { c *= 1.0 + 0.07 * wave; }   // the wave's lighter crest
	ALBEDO = c * COLOR.rgb;
	ROUGHNESS = 1.0;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


# --- collision ------------------------------------------------------------------------------
func _update_collision(sync_all: bool, extra: Vector3) -> void:
	var must := {}
	var nice := {}
	var points: Array[Vector3] = []
	for a in anchors:
		if is_instance_valid(a):
			points.append(a.global_position)
	if sync_all:
		points.append(extra)
	for p in points:
		var c := _chunk_of(p)
		for dz in range(-prefetch_rings, prefetch_rings + 1):
			for dx in range(-prefetch_rings, prefetch_rings + 1):
				var cc := c + Vector2i(dx, dz)
				if not _valid(cc):
					continue
				if maxi(absi(dx), absi(dz)) <= collision_rings:
					must[cc] = true
				else:
					nice[cc] = true
	for cc in _collision.keys():
		if not must.has(cc) and not nice.has(cc):
			(_collision[cc] as Node).queue_free()
			_collision.erase(cc)
	for cc in must:
		if not _collision.has(cc):
			_collision[cc] = _build_collision(cc)
	if sync_all:
		for cc in nice:
			if not _collision.has(cc):
				_collision[cc] = _build_collision(cc)
		return
	for cc in nice:
		if not _collision.has(cc):
			_collision[cc] = _build_collision(cc)
			break           # one prefetched chunk per physics frame


func _build_collision(cc: Vector2i) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "Col_%d_%d" % [cc.x, cc.y]
	body.collision_layer = 1
	body.add_to_group("terrain")
	var n := chunk_cells + 1
	var g := world.grid
	var hts := world.heights
	var sp := world.spacing
	var inv := 1.0 / sp
	var data := PackedFloat32Array()
	data.resize(n * n)
	var ix0 := cc.x * chunk_cells
	var iz0 := cc.y * chunk_cells
	for z in n:
		var row := mini(iz0 + z, g - 1) * g
		for x in n:
			data[z * n + x] = hts[row + mini(ix0 + x, g - 1)] * inv
	var shape := HeightMapShape3D.new()
	shape.map_width = n
	shape.map_depth = n
	shape.map_data = data
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.scale = Vector3(sp, sp, sp)      # heightmap cells are 1 unit apart
	var center := Vector3((ix0 + chunk_cells * 0.5) * sp - world.half, 0.0, (iz0 + chunk_cells * 0.5) * sp - world.half)
	body.position = center
	body.add_child(cs)
	# tree trunks: straight into the physics server (no node per tree), added
	# before the body enters the world so the physics engine builds it once
	if _tree_buckets.has(cc):
		var t: PackedFloat32Array = _tree_buckets[cc]
		var rid := body.get_rid()
		var srid := _trunk_shape.get_rid()
		var index := {}
		var count := 0
		for i in range(0, t.size(), 4):
			if int(t[i + 2]) == 2:
				continue
			var key := SliceWorld.tree_key(t[i], t[i + 1])
			if world.felled.has(key):
				continue
			var pos := Vector3(t[i], world.height_at(t[i], t[i + 1]) + 2.0, t[i + 1]) - center
			PhysicsServer3D.body_add_shape(rid, srid, Transform3D(Basis(), pos))
			index[key] = count + 1          # shape 0 is the heightmap
			count += 1
		_trunk_index[cc] = index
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


var _leaf_sh: Shader


## Crowns lean downwind and sway with the gusts; the top moves most.
func _leaf_shader() -> Shader:
	if _leaf_sh:
		return _leaf_sh
	_leaf_sh = Shader.new()
	_leaf_sh.code = """
shader_type spatial;
render_mode specular_disabled;
uniform vec3 leaf_color : source_color;
uniform float sway_from = 2.0;
uniform float sway_height = 5.0;
global uniform vec4 wind;
void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = clamp((VERTEX.y - sway_from * 0.6) / (sway_height + sway_from * 0.4), 0.0, 1.0);
	float phase = dot(wp.xz, wind.xy) * 0.06 + (MODEL_MATRIX[3].x + MODEL_MATRIX[3].z) * 0.13;
	float gust = 0.5 + 0.5 * sin(TIME * 1.1 + phase) * sin(TIME * 0.47 + phase * 0.6);
	float s = clamp(wind.z, 0.0, 2.5);
	vec3 off = vec3(wind.x, 0.0, wind.y) * s * (0.1 + 0.35 * gust) * h * h;
	off += vec3(sin(TIME * 2.6 + phase * 4.0), 0.0, cos(TIME * 2.3 + phase * 3.0)) * 0.05 * s * h;
	VERTEX += inverse(mat3(MODEL_MATRIX)) * off;
}
void fragment() {
	ALBEDO = leaf_color;
	ROUGHNESS = 1.0;
}
"""
	return _leaf_sh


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
	var leaf_mat := ShaderMaterial.new()
	leaf_mat.shader = _leaf_shader()
	leaf_mat.set_shader_parameter("leaf_color", leaf)
	leaf_mat.set_shader_parameter("sway_from", th)
	leaf_mat.set_shader_parameter("sway_height", ch)
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(crown, 0, Transform3D(Basis(), Vector3(0, th + ch * 0.45, 0)))
	st.set_material(leaf_mat)
	st.commit(mesh)
	return mesh

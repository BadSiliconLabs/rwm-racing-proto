## Timed runs and ghost cars. Anyone can drop a START flag and a FINISH flag
## anywhere on the map; driving out of a start circle starts the clock. Many
## routes can exist at once; each keeps its best time and its ghost.
##
## FLAG button: away from any start, place a start -> place its finish.
## In a start circle: FLAG twice deletes that route. While running: aborts.
class_name RunManager
extends Node3D

signal message(text: String, seconds: float)

const SAVE_PATH := "user://runs.json"
const GATE_RADIUS := 7.0
const MIN_ROUTE_LENGTH := 40.0
const MAX_ROUTES := 12

enum State { NO_ROUTE, START_PLACED, READY, ARMED, RUNNING }

var vehicle: ArcadeVehicle
var world: SliceWorld
var state := State.NO_ROUTE
## [{start: Vector3, yaw: float, finish: Vector3, best: float, ghost: PackedFloat32Array, flags: [Node3D]}]
var routes: Array = []
var active := -1                     ## route the car is armed on / running

var _start := Vector3.ZERO           # pending start (START_PLACED)
var _start_yaw := 0.0
var _pending_flag: Node3D
var _start_time := 0.0
var _clock := 0.0
var _rec := PackedFloat32Array()     # x y z qx qy qz qw per physics tick
var _ghost_node: Node3D
var _clear_confirm := 0.0


func _ready() -> void:
	_load()


static func format_time(t: float) -> String:
	if t <= 0.0:
		return "--:--.--"
	var m := int(t / 60.0)
	var s := fmod(t, 60.0)
	return "%02d:%05.2f" % [m, s]


func is_running() -> bool:
	return state == State.RUNNING


func elapsed() -> float:
	return _clock - _start_time if state == State.RUNNING else 0.0


func best_time() -> float:
	return float(routes[active].best) if active >= 0 and active < routes.size() else 0.0


func _idle_state() -> State:
	return State.READY if not routes.is_empty() else State.NO_ROUTE


## The FLAG button.
func flag_pressed() -> void:
	var p := vehicle.global_position
	match state:
		State.NO_ROUTE, State.READY:
			if routes.size() >= MAX_ROUTES:
				message.emit("TOO MANY ROUTES\ndelete one at its start", 3.0)
				return
			_start = p
			var f := -vehicle.global_basis.z
			_start_yaw = atan2(f.x, f.z)
			state = State.START_PLACED
			_pending_flag = _make_flag(_start, "START", Color(0.2, 0.75, 0.3), _start_yaw)
			message.emit("START FLAG PLACED\ndrive, then FLAG again", 4.0)
		State.START_PLACED:
			if _flat_dist(p, _start) < MIN_ROUTE_LENGTH:
				message.emit("TOO CLOSE TO START\nfinish must be %d m away" % int(MIN_ROUTE_LENGTH), 3.0)
				return
			if _pending_flag:
				_pending_flag.queue_free()
				_pending_flag = null
			var r := {"start": _start, "yaw": _start_yaw, "finish": p, "best": 0.0, "ghost": PackedFloat32Array(), "flags": []}
			routes.append(r)
			_make_route_flags(r)
			state = State.READY
			_save()
			message.emit("ROUTE %d READY  %d m\ngo back to its START" % [routes.size(), int(_flat_dist(_start, p))], 4.0)
		State.ARMED:
			if _clear_confirm > 0.0:
				_delete_route(active)
				message.emit("ROUTE DELETED", 2.5)
			else:
				_clear_confirm = 3.0
				message.emit("DELETE THIS ROUTE?\npress FLAG again", 3.0)
		State.RUNNING:
			state = State.ARMED if _flat_dist(p, routes[active].start) < GATE_RADIUS else _idle_state()
			if state != State.ARMED:
				active = -1
			_hide_ghost()
			message.emit("RUN ABORTED", 2.5)


func _physics_process(dt: float) -> void:
	_clock += dt
	_clear_confirm = maxf(0.0, _clear_confirm - dt)
	if vehicle == null:
		return
	var p := vehicle.global_position
	match state:
		State.READY:
			for i in routes.size():
				if _flat_dist(p, routes[i].start) < GATE_RADIUS:
					state = State.ARMED
					active = i
					var b: float = routes[i].best
					message.emit("ROUTE %d\n%s - drive out to begin" % [i + 1, ("best " + format_time(b)) if b > 0.0 else "no time yet"], 3.0)
					break
		State.ARMED:
			if _flat_dist(p, routes[active].start) > GATE_RADIUS:
				state = State.RUNNING
				_start_time = _clock
				_rec = PackedFloat32Array()
				_show_ghost()
		State.RUNNING:
			var q := vehicle.global_basis.get_rotation_quaternion()
			_rec.append_array([p.x, p.y, p.z, q.x, q.y, q.z, q.w])
			_drive_ghost()
			if _flat_dist(p, routes[active].finish) < GATE_RADIUS:
				_finish_run()


func _finish_run() -> void:
	var t := elapsed()
	var r: Dictionary = routes[active]
	state = State.READY
	_hide_ghost()
	var best: float = r.best
	if best <= 0.0 or t < best:
		var delta := (" -" + format_time(best - t)) if best > 0.0 else ""
		r.best = t
		r.ghost = _rec
		_save()
		message.emit("NEW BEST %s\n%s" % [format_time(t), delta.strip_edges()], 6.0)
	else:
		message.emit("TIME %s\nbest %s  +%.2f" % [format_time(t), format_time(best), t - best], 6.0)
	active = -1


func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _delete_route(i: int) -> void:
	if i < 0 or i >= routes.size():
		return
	for f in routes[i].flags:
		if is_instance_valid(f):
			f.queue_free()
	routes.remove_at(i)
	active = -1
	state = _idle_state()
	_save()


## Kept for older callers: the map's S/F marks of the route being placed.
var _finish: Vector3:
	get:
		return routes[-1].finish if not routes.is_empty() else Vector3.ZERO


# --- ghost -------------------------------------------------------------------------------
func _show_ghost() -> void:
	if active < 0 or (routes[active].ghost as PackedFloat32Array).size() < 7:
		return
	if _ghost_node == null:
		_ghost_node = _make_ghost_mesh()
		add_child(_ghost_node)
	_ghost_node.visible = true


func _hide_ghost() -> void:
	if _ghost_node:
		_ghost_node.visible = false


func _drive_ghost() -> void:
	if _ghost_node == null or not _ghost_node.visible:
		return
	var _ghost: PackedFloat32Array = routes[active].ghost
	var frame := mini(_rec.size() / 7 - 1, _ghost.size() / 7 - 1)
	var i := frame * 7
	var pos := Vector3(_ghost[i], _ghost[i + 1], _ghost[i + 2])
	var q := Quaternion(_ghost[i + 3], _ghost[i + 4], _ghost[i + 5], _ghost[i + 6])
	_ghost_node.global_transform = Transform3D(Basis(q), pos)


func _make_ghost_mesh() -> Node3D:
	var root := Node3D.new()
	root.name = "Ghost"
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.7, 0.9, 1.0, 0.35)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = Color(0.5, 0.8, 1.0)
	mat.emission_energy_multiplier = 0.5
	for part in [[Vector3(1.5, 0.55, 3.34), Vector3(0, 0.1, 0)], [Vector3(1.4, 0.52, 1.86), Vector3(0, 0.65, 0.24)]]:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = part[0]
		mi.mesh = bm
		mi.position = part[1]
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
	return root


# --- flags -----------------------------------------------------------------------------
func _make_route_flags(r: Dictionary) -> void:
	var n := routes.find(r) + 1
	r.flags = [_make_flag(r.start, "START %d" % n, Color(0.2, 0.75, 0.3), r.yaw), _make_flag(r.finish, "FINISH %d" % n, Color(0.95, 0.95, 0.95), 0.0)]


func _rebuild_flags() -> void:
	for r in routes:
		for f in r.flags:
			if is_instance_valid(f):
				f.queue_free()
		r.flags = []
	for r in routes:
		_make_route_flags(r)


func _make_flag(p: Vector3, text: String, col: Color, yaw: float) -> Node3D:
	var root := Node3D.new()
	var g := world.height_at(p.x, p.z) if world else p.y
	root.position = Vector3(p.x, g, p.z)
	add_child(root)
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.85, 0.85, 0.85)
	var flag_mat := StandardMaterial3D.new()
	flag_mat.albedo_color = col
	flag_mat.emission_enabled = true
	flag_mat.emission = col
	flag_mat.emission_energy_multiplier = 0.6
	flag_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	for side: float in [-1.0, 1.0]:
		var pole := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.06
		cm.bottom_radius = 0.06
		cm.height = 4.0
		pole.mesh = cm
		pole.material_override = pole_mat
		pole.position = Vector3(side * GATE_RADIUS * 0.8, 2.0, 0)
		root.add_child(pole)
	var banner := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(GATE_RADIUS * 1.6, 0.7, 0.05)
	banner.mesh = bm
	banner.material_override = flag_mat
	banner.position = Vector3(0, 3.7, 0)
	root.add_child(banner)
	var l := Label3D.new()
	l.text = text
	l.font_size = 64
	l.pixel_size = 0.012
	l.modulate = Color(0.05, 0.05, 0.05)
	l.double_sided = true
	l.position = Vector3(0, 3.7, 0.04)
	root.add_child(l)
	# ring on the ground showing the gate
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = GATE_RADIUS - 0.25
	tm.outer_radius = GATE_RADIUS
	tm.rings = 24
	tm.ring_segments = 4
	ring.mesh = tm
	ring.material_override = flag_mat
	ring.position.y = 0.15
	root.add_child(ring)
	root.rotation.y = yaw
	return root


# --- persistence -------------------------------------------------------------------------
func _ghost_path(i: int) -> String:
	return SAVE_PATH.replace(".json", "_ghost_%d.bin" % i)


func _save() -> void:
	var list := []
	for i in routes.size():
		var r: Dictionary = routes[i]
		list.append({"start": [r.start.x, r.start.y, r.start.z, r.yaw], "finish": [r.finish.x, r.finish.y, r.finish.z], "best": r.best})
		var g := FileAccess.open(_ghost_path(i), FileAccess.WRITE)
		if g:
			g.store_buffer((r.ghost as PackedFloat32Array).to_byte_array())
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"routes": list, "centre": world.centre() if world else []}))


func _shift_ghost(g: PackedFloat32Array, moved: Vector2) -> PackedFloat32Array:
	if moved != Vector2.ZERO:
		for i in range(0, g.size(), 7):
			g[i] += moved.x
			g[i + 2] += moved.y
	return g


func _load() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var d = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if typeof(d) != TYPE_DICTIONARY:
		return
	var list: Array = d.get("routes", [])
	if d.has("state") and d.state == "ready":
		# the old single-route format
		list = [{"start": d.start, "finish": d.finish, "best": d.get("best", 0.0)}]
		var old := SAVE_PATH.replace(".json", "_ghost.bin")
		if FileAccess.file_exists(old):
			DirAccess.rename_absolute(ProjectSettings.globalize_path(old), ProjectSettings.globalize_path(_ghost_path(0)))
	var moved := world.shift_from(d.get("centre", [46.11, 12.87])) if world else Vector2.ZERO
	for i in list.size():
		var e: Dictionary = list[i]
		var st: Array = e.start.duplicate()
		var fi: Array = e.finish.duplicate()
		st[0] += moved.x
		st[2] += moved.y
		fi[0] += moved.x
		fi[2] += moved.y
		var gp := _ghost_path(i)
		routes.append({"start": Vector3(st[0], st[1], st[2]), "yaw": float(st[3]), "finish": Vector3(fi[0], fi[1], fi[2]),
			"best": float(e.get("best", 0.0)), "flags": [],
			"ghost": _shift_ghost(FileAccess.get_file_as_bytes(gp).to_float32_array(), moved) if FileAccess.file_exists(gp) else PackedFloat32Array()})
	state = _idle_state()
	_rebuild_flags.call_deferred()

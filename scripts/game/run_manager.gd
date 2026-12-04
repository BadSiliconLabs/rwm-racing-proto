## Timed runs and ghost cars. Anyone can drop a START flag and a FINISH flag
## anywhere on the map; driving out of the start circle starts the clock.
## The best run of each route is saved as a ghost and raced next time.
##
## FLAG button: place start -> place finish -> (route ready) clear route (press twice).
## While running, FLAG aborts the run.
class_name RunManager
extends Node3D

signal message(text: String, seconds: float)

const SAVE_PATH := "user://runs.json"
const GATE_RADIUS := 7.0
const MIN_ROUTE_LENGTH := 40.0

enum State { NO_ROUTE, START_PLACED, READY, ARMED, RUNNING }

var vehicle: ArcadeVehicle
var world: SliceWorld
var state := State.NO_ROUTE

var _start := Vector3.ZERO
var _start_yaw := 0.0
var _finish := Vector3.ZERO
var _best := 0.0
var _start_time := 0.0
var _clock := 0.0
var _rec := PackedFloat32Array()     # x y z qx qy qz qw per physics tick
var _ghost := PackedFloat32Array()
var _ghost_node: Node3D
var _start_flag: Node3D
var _finish_flag: Node3D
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
	return _best


## The FLAG button.
func flag_pressed() -> void:
	var p := vehicle.global_position
	match state:
		State.NO_ROUTE:
			_start = p
			var f := -vehicle.global_basis.z
			_start_yaw = atan2(f.x, f.z)
			state = State.START_PLACED
			_rebuild_flags()
			message.emit("START FLAG PLACED\ndrive, then FLAG again", 4.0)
		State.START_PLACED:
			if p.distance_to(_start) < MIN_ROUTE_LENGTH:
				message.emit("TOO CLOSE TO START\nfinish must be %d m away" % int(MIN_ROUTE_LENGTH), 3.0)
				return
			_finish = p
			_best = 0.0
			_ghost = PackedFloat32Array()
			state = State.READY
			_rebuild_flags()
			_save()
			message.emit("ROUTE READY  %d m\ngo back to START" % int(_start.distance_to(_finish)), 4.0)
		State.READY, State.ARMED:
			if _clear_confirm > 0.0:
				_clear_route()
				message.emit("ROUTE CLEARED", 2.5)
			else:
				_clear_confirm = 3.0
				message.emit("CLEAR THIS ROUTE?\npress FLAG again", 3.0)
		State.RUNNING:
			state = State.READY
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
			if _flat_dist(p, _start) < GATE_RADIUS:
				state = State.ARMED
				message.emit("AT START\ndrive out to begin", 3.0)
		State.ARMED:
			if _flat_dist(p, _start) > GATE_RADIUS:
				state = State.RUNNING
				_start_time = _clock
				_rec = PackedFloat32Array()
				_show_ghost()
		State.RUNNING:
			var q := vehicle.global_basis.get_rotation_quaternion()
			_rec.append_array([p.x, p.y, p.z, q.x, q.y, q.z, q.w])
			_drive_ghost()
			if _flat_dist(p, _finish) < GATE_RADIUS:
				_finish_run()


func _finish_run() -> void:
	var t := elapsed()
	state = State.READY
	_hide_ghost()
	if _best <= 0.0 or t < _best:
		var delta := (" -" + format_time(_best - t)) if _best > 0.0 else ""
		_best = t
		_ghost = _rec
		_save()
		message.emit("NEW BEST %s\n%s" % [format_time(t), delta.strip_edges()], 6.0)
	else:
		message.emit("TIME %s\nbest %s  +%.2f" % [format_time(t), format_time(_best), t - _best], 6.0)


func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _clear_route() -> void:
	state = State.NO_ROUTE
	_best = 0.0
	_ghost = PackedFloat32Array()
	_rebuild_flags()
	_save()


# --- ghost -------------------------------------------------------------------------------
func _show_ghost() -> void:
	if _ghost.size() < 7:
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
func _rebuild_flags() -> void:
	for f in [_start_flag, _finish_flag]:
		if f:
			f.queue_free()
	_start_flag = null
	_finish_flag = null
	if state != State.NO_ROUTE:
		_start_flag = _make_flag(_start, "START", Color(0.2, 0.75, 0.3))
	if state in [State.READY, State.ARMED, State.RUNNING]:
		_finish_flag = _make_flag(_finish, "FINISH", Color(0.95, 0.95, 0.95))


func _make_flag(p: Vector3, text: String, col: Color) -> Node3D:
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
	if text == "START":
		root.rotation.y = _start_yaw
	return root


# --- persistence -------------------------------------------------------------------------
func _save() -> void:
	var d := {"state": "none"}
	if state != State.NO_ROUTE:
		d = {
			"state": "ready" if state != State.START_PLACED else "start",
			"start": [_start.x, _start.y, _start.z, _start_yaw],
			"finish": [_finish.x, _finish.y, _finish.z],
			"best": _best,
		}
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(d))
	var g := FileAccess.open(SAVE_PATH.replace(".json", "_ghost.bin"), FileAccess.WRITE)
	if g:
		g.store_buffer(_ghost.to_byte_array())


func _load() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var d = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if typeof(d) != TYPE_DICTIONARY or d.get("state", "none") == "none":
		return
	var s: Array = d.start
	_start = Vector3(s[0], s[1], s[2])
	_start_yaw = s[3]
	if d.state == "ready":
		var f: Array = d.finish
		_finish = Vector3(f[0], f[1], f[2])
		_best = d.get("best", 0.0)
		state = State.READY
		var gp := SAVE_PATH.replace(".json", "_ghost.bin")
		if FileAccess.file_exists(gp):
			_ghost = FileAccess.get_file_as_bytes(gp).to_float32_array()
	else:
		state = State.START_PLACED
	_rebuild_flags.call_deferred()

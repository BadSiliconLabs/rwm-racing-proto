## Paper-style map of the slice, drawn from the baked terrain colour texture.
## Shows the car, the services in the hamlet, timed-run flags, and the strange
## places once you have been near them (you discover them, the map doesn't).
class_name MapView
extends Control

const DISCOVER_RADIUS := 180.0

var world: SliceWorld
var vehicle: ArcadeVehicle
var landmarks: Landmarks
var runs: RunManager
var rules: MatchRules          ## during a match: zone, pings, team mates
var zoomed := false

var _tex: Texture2D
var _discovered := {}
var _close: Button
var _map_rect := Rect2()


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_tex = load(SliceWorld.DIR + "color.png")
	_close = Button.new()
	_close.text = "  CLOSE ✕  "
	_close.add_theme_font_size_override("font_size", 22)
	_close.custom_minimum_size = Vector2(150, 56)
	_close.pressed.connect(func(): visible = false)
	add_child(_close)


func toggle() -> void:
	visible = not visible


func _input(event: InputEvent) -> void:
	# tap outside the map closes it
	if visible and event is InputEventScreenTouch and event.pressed and not event.double_tap:
		var p := make_input_local(event).position as Vector2
		if not _map_rect.grow(12).has_point(p) and not _close.get_global_rect().has_point(event.position):
			visible = false
			get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("map"):
		toggle()
	elif visible and event.is_action_pressed("ui_cancel"):
		visible = false
	elif visible and event.is_action_pressed("map_zoom"):
		zoomed = not zoomed
	elif visible and event is InputEventScreenTouch and event.pressed and event.double_tap:
		zoomed = not zoomed


func _process(_dt: float) -> void:
	if vehicle == null or landmarks == null:
		return
	var p := vehicle.global_position
	for key in landmarks.strange_places:
		var pos: Vector3 = landmarks.strange_places[key]
		# sky islands count only once you are up there
		var near: bool = p.distance_to(pos) < 45.0 if key.begins_with("sky_island") else Vector2(p.x - pos.x, p.z - pos.z).length() < DISCOVER_RADIUS
		if not _discovered.has(key) and near:
			_discovered[key] = true
	if visible:
		queue_redraw()


## world (x, z) -> screen, for the current view rectangle
func _to_screen(x: float, z: float, view: Rect2, dst: Rect2) -> Vector2:
	var u := (x + world.half - view.position.x) / view.size.x
	var v := (z + world.half - view.position.y) / view.size.y
	return dst.position + Vector2(u, v) * dst.size


func _draw() -> void:
	if world == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.55))
	var side := minf(size.x, size.y) * 0.92
	var dst := Rect2((size - Vector2(side, side)) * 0.5, Vector2(side, side))
	_map_rect = dst
	_close.position = Vector2(minf(dst.end.x + 16.0, size.x - _close.size.x - 12.0), dst.position.y)
	if dst.end.x + 16.0 + _close.size.x > size.x:
		_close.position = Vector2(dst.end.x - _close.size.x - 8.0, dst.position.y + 8.0)
	var car := vehicle.global_position
	var view := Rect2(0, 0, world.size, world.size)
	if zoomed:
		var span := world.size / 3.5
		var c := Vector2(car.x + world.half, car.z + world.half)
		var o := (c - Vector2(span, span) * 0.5).clamp(Vector2.ZERO, Vector2(world.size - span, world.size - span))
		view = Rect2(o, Vector2(span, span))
	# paper: cream border and a warm, faded print of the terrain
	draw_rect(dst.grow(10), Color(0.93, 0.89, 0.78))
	draw_texture_rect_region(_tex, dst, view, Color(1.0, 0.95, 0.82, 0.92))
	draw_rect(dst, Color(0.35, 0.3, 0.22), false, 2.0)
	var font := get_theme_default_font()
	var ink := Color(0.22, 0.16, 0.1)
	# hamlet services (only legible when zoomed in)
	if zoomed:
		for fz in landmarks.fuel_zones:
			var fp := _to_screen(fz.global_position.x, fz.global_position.z, view, dst)
			if dst.has_point(fp):
				_label(font, fp, "BENZINA", ink)
		_label(font, _to_screen(landmarks.workshop_zone.global_position.x, landmarks.workshop_zone.global_position.z, view, dst), "OFFICINA", ink)
	# a name that would overlap one already written is left out
	var used: Array[Rect2] = []
	var hp0 := world.poi("hamlet")
	if not hp0.is_empty():
		var c0 := _to_screen(hp0.x, hp0.z, view, dst)
		used.append(Rect2(c0 + Vector2(-60, -70 if zoomed else -40), Vector2(120, 34)))
	# only the comuni (municipalities), at their seat, like a road map;
	# older bakes without them fall back to towns and villages
	var names: Array = world.meta.get("comuni", [])
	if names.is_empty():
		names = world.meta.get("towns", []).filter(func(x): return x.k != "hamlet")
	for t in names:
		if str(t.name) == landmarks.hamlet_name:
			continue
		var fs := 12 if zoomed else 11
		var tp := _to_screen(t.x, t.z, view, dst)
		if not dst.has_point(tp):
			continue
		var w := font.get_string_size(str(t.name), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var r := Rect2(tp + Vector2(-w * 0.5 - 3, -8 - fs - 2), Vector2(w + 6, fs + 14))
		var clash := false
		for u in used:
			if u.intersects(r):
				clash = true
				break
		if clash:
			continue
		used.append(r)
		_label(font, tp, str(t.name), Color(0.3, 0.24, 0.16), fs)
	var hp := world.poi("hamlet")
	_label(font, _to_screen(hp.x, hp.z, view, dst) + Vector2(0, -48 if zoomed else -22), landmarks.hamlet_name.to_upper(), ink, 16)
	# places you've found, marked like a pencil note
	for key in landmarks.strange_places:
		if _discovered.has(key):
			var sp: Vector3 = landmarks.strange_places[key]
			_mark(font, _to_screen(sp.x, sp.z, view, dst), "?", Color(0.15, 0.2, 0.35))
	# timed-run flags
	if runs:
		for i in runs.routes.size():
			var r: Dictionary = runs.routes[i]
			_mark(font, _to_screen(r.start.x, r.start.z, view, dst), "S%d" % (i + 1), Color(0.1, 0.5, 0.2))
			_mark(font, _to_screen(r.finish.x, r.finish.z, view, dst), "F%d" % (i + 1), Color(0.5, 0.1, 0.1))
		if runs.state == RunManager.State.START_PLACED:
			_mark(font, _to_screen(runs._start.x, runs._start.z, view, dst), "S", Color(0.1, 0.5, 0.2))
	if rules:
		_draw_match(font, view, dst)
	# the car: an arrow pointing where it faces
	var cp := _to_screen(car.x, car.z, view, dst)
	var f := -vehicle.global_basis.z
	var dir := Vector2(f.x, f.z).normalized()
	var perp := Vector2(-dir.y, dir.x)
	var s := 12.0
	draw_colored_polygon(PackedVector2Array([cp + dir * s, cp - dir * s * 0.7 + perp * s * 0.7, cp - dir * s * 0.3, cp - dir * s * 0.7 - perp * s * 0.7]), Color(0.85, 0.15, 0.1))
	# legend
	var hint := "M / Esc close   Z zoom" if not OS.has_feature("mobile") else "double-tap to zoom, tap outside to close"
	draw_string(font, dst.position + Vector2(0, -18), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1, 1, 1, 0.8))
	var scale_m := 200.0
	var px := scale_m / view.size.x * dst.size.x
	var sb := dst.position + Vector2(dst.size.x - px - 12, dst.size.y - 14)
	draw_line(sb, sb + Vector2(px, 0), ink, 3.0)
	draw_string(font, sb + Vector2(0, -6), "%d m" % int(scale_m), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, ink)


func _label(font: Font, p: Vector2, text: String, col: Color, fs := 13) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_circle(p, 4.0, col)
	draw_string_outline(font, p + Vector2(-w * 0.5, -8), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(0.95, 0.92, 0.82))
	draw_string(font, p + Vector2(-w * 0.5, -8), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


func _draw_match(font: Font, view: Rect2, dst: Rect2) -> void:
	# the play zone
	if rules.zone.kind != "map":
		var c := rules.zone_centre()
		var cs := _to_screen(c.x, c.z, view, dst)
		var rs := rules.radius() / view.size.x * dst.size.x
		draw_arc(cs, rs, 0.0, TAU, 96, Color(1.0, 0.5, 0.15, 0.9), 3.0, true)
	# hiders pinged (hunters only), fading
	if rules.my_role() == "hunter":
		for id in rules.pings:
			var pg: Dictionary = rules.pings[id]
			var a := clampf(1.0 - float(pg.age) / 40.0, 0.2, 1.0)
			_mark(font, _to_screen(pg.pos.x, pg.pos.z, view, dst), "?", Color(0.8, 0.1, 0.05, a))
	# team mates
	var me := Net.my_id()
	for id in rules.roles:
		if id == me or rules.roles[id] != rules.my_role():
			continue
		var v: Node3D = rules.game.car_of(id)
		if v and v.visible:
			var p := _to_screen(v.global_position.x, v.global_position.z, view, dst)
			draw_circle(p, 6.0, Color(1.0, 0.4, 0.3) if rules.roles[id] == "hunter" else Color(0.3, 0.8, 0.4))
			draw_string(font, p + Vector2(8, 4), rules.player_name(id), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.15, 0.1, 0.05))


func _mark(font: Font, p: Vector2, text: String, col: Color) -> void:
	draw_arc(p, 11.0, 0, TAU, 20, col, 2.5)
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	draw_string(font, p + Vector2(-w * 0.5, 6), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, col)

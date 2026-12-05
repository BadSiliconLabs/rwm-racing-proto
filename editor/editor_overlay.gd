## Draws the map editor's vector layers in game metres (x east, y = game z
## south): roads, buildings, POIs, part caches, and the hand edits on top.
## Line widths and labels are kept a constant size on screen.
extends Node2D

const SURF_COLORS := [Color8(104, 134, 74), Color8(62, 64, 66), Color8(196, 188, 168), Color8(170, 160, 112),
	Color8(140, 120, 80), Color8(70, 110, 120), Color8(40, 80, 100), Color8(66, 92, 52), Color8(150, 145, 135), Color8(170, 158, 128)]
const CROP_COLORS := [Color(0.5, 0.5, 0.5), Color(0.35, 0.55, 0.15), Color(0.85, 0.72, 0.3), Color(0.3, 0.5, 0.2),
	Color(0.5, 0.38, 0.25), Color(0.45, 0.62, 0.3), Color(0.2, 0.42, 0.2)]
const TERRAIN_COLORS := {"raise": Color(0.3, 0.9, 0.3), "lower": Color(0.95, 0.3, 0.25), "flatten": Color(0.3, 0.55, 1.0), "smooth": Color(0.3, 0.9, 0.95)}

var ed                      ## the MapEditor (data owner)
var zoom := 1.0             ## screen px per metre
var font: Font


func _ready() -> void:
	font = ThemeDB.fallback_font


func px(n: float) -> float:
	return n / zoom


func _label(p: Vector2, text: String, col := Color.WHITE, size := 13) -> void:
	draw_set_transform(p, 0.0, Vector2.ONE / zoom)
	draw_string(font, Vector2(8, -6), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(0, 0, 0, 0.8))
	draw_string(font, Vector2(7, -7), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw() -> void:
	if ed == null or ed.meta.is_empty():
		return
	var L: Dictionary = ed.layers
	if L.roads:
		for r in ed.roads:
			var pts: PackedVector2Array = r.pts
			if pts.size() < 2:
				continue
			var col := Color(0.92, 0.92, 0.92, 0.9) if r.k != "track" else Color(0.85, 0.72, 0.45, 0.9)
			draw_polyline(pts, col, maxf(float(r.w) * 0.6, px(1.5)))
			for span in r.br:
				draw_polyline(pts.slice(int(span[0]), int(span[1]) + 1), Color(1, 0.25, 0.2), maxf(float(r.w), px(3)))
			for span in r.fd:
				draw_polyline(pts.slice(int(span[0]), int(span[1]) + 1), Color(0.2, 0.8, 1.0), maxf(float(r.w), px(3)))
	if L.buildings:
		for b in ed.buildings:
			_rect(Vector2(b.x, b.z), float(b.w), float(b.d), float(b.yaw), Color(0.75, 0.42, 0.32) if int(b.k) == 0 else Color(0.55, 0.57, 0.6), true)
	if L.caches:
		for part in ed.cache_spots:
			var p: Vector3 = ed.cache_spots[part]
			var manual: bool = ed.edits.caches.has(part)
			var c := Color(1.0, 0.75, 0.2) if not manual else Color(1.0, 0.45, 0.9)
			var s := px(7)
			draw_colored_polygon(PackedVector2Array([Vector2(p.x, p.z - s), Vector2(p.x + s, p.z), Vector2(p.x, p.z + s), Vector2(p.x - s, p.z)]), c)
			_label(Vector2(p.x, p.z), PartsCatalog.display_name(part), c, 12)
	if L.pois:
		for t in ed.meta.get("towns", []):
			if t.k == "hamlet" and zoom < 0.6:
				continue
			var tp := Vector2(t.x, t.z)
			draw_circle(tp, px(2.5), Color(0.1, 0.08, 0.05))
			_label(tp, str(t.name), Color(1, 0.95, 0.8), 13 if t.k == "town" else 11)
			if t.has("sign"):
				var sg: Array = t.sign
				draw_rect(Rect2(Vector2(sg[0], sg[1]) - Vector2.ONE * px(3), Vector2.ONE * px(6)), Color(1, 1, 1))
		for name in ed.meta.pois:
			var q: Dictionary = ed.meta.pois[name]
			var pos := Vector2(q.x, q.z)
			if ed.edits.pois.has(name):
				pos = Vector2(ed.edits.pois[name].x, ed.edits.pois[name].z)
			draw_circle(pos, px(9), Color(1, 0.2, 1, 0.9), false, px(3))
			draw_circle(pos, px(2.5), Color(1, 0.2, 1))
			_label(pos, str(q.get("name", name)), Color(1, 0.6, 1), 14)
		draw_circle(ed.spawn_hint, px(4), Color(0.2, 1.0, 0.4))
	if L.edits:
		_draw_edits()
	_draw_tool_preview()


func _rect(c: Vector2, w: float, d: float, yaw: float, col: Color, filled: bool) -> void:
	# game basis: Basis(UP, PI/2 - yaw); width along local x, depth along local z
	var a := PI * 0.5 - yaw
	var ax := Vector2(cos(a), -sin(a))      # local x in (x, z)
	var az := Vector2(sin(a), cos(a))       # local z in (x, z)
	var pts := PackedVector2Array([c + ax * w * 0.5 + az * d * 0.5, c - ax * w * 0.5 + az * d * 0.5,
		c - ax * w * 0.5 - az * d * 0.5, c + ax * w * 0.5 - az * d * 0.5])
	if filled:
		draw_colored_polygon(pts, col)
	pts.append(pts[0])
	draw_polyline(pts, col.darkened(0.4), px(1))


func _draw_edits() -> void:
	var e: Dictionary = ed.edits
	for b in e.terrain:
		var c: Color = TERRAIN_COLORS.get(b.op, Color.WHITE)
		draw_circle(Vector2(b.x, b.z), float(b.r), Color(c, 0.12))
		draw_circle(Vector2(b.x, b.z), float(b.r), Color(c, 0.6), false, px(1))
	for b in e.surface:
		draw_circle(Vector2(b.x, b.z), float(b.r), Color(SURF_COLORS[int(b.c)], 0.55))
	for b in e.water:
		draw_circle(Vector2(b.x, b.z), float(b.r), Color(0.2, 0.45, 0.95, 0.5) if b.get("on", true) else Color(0.6, 0.45, 0.25, 0.5))
	for b in e.crops:
		draw_circle(Vector2(b.x, b.z), float(b.r), Color(CROP_COLORS[int(b.t)], 0.55))
	for b in e.roads_add:
		var pts := PackedVector2Array()
		for q in b.pts:
			pts.append(Vector2(q[0], q[1]))
		if pts.size() >= 2:
			draw_polyline(pts, Color(1.0, 0.55, 0.1), maxf(float(b.get("w", 6.0)) * 0.6, px(3)))
		for q in pts:
			draw_circle(q, px(3), Color(1.0, 0.75, 0.3))
	for b in e.roads_remove:
		_cross(Vector2(b.x, b.z), float(b.r), Color(1, 0.15, 0.1))
	for b in e.buildings_add:
		_rect(Vector2(b.x, b.z), float(b.get("w", 8)), float(b.get("d", 9)), float(b.get("yaw", 0)), Color(1.0, 0.3, 0.8, 0.85), true)
	for b in e.buildings_remove:
		_cross(Vector2(b.x, b.z), float(b.r), Color(1, 0.3, 0.6))
	for b in e.trees_add:
		draw_circle(Vector2(b.x, b.z), maxf(1.5, px(3)), Color(0.2, 0.9, 0.3))
	for b in e.trees_remove:
		_cross(Vector2(b.x, b.z), float(b.r), Color(0.4, 0.9, 0.2))


func _cross(c: Vector2, r: float, col: Color) -> void:
	draw_circle(c, r, Color(col, 0.15))
	draw_circle(c, r, col, false, px(1.5))
	var k := r * 0.7
	draw_line(c + Vector2(-k, -k), c + Vector2(k, k), col, px(2))
	draw_line(c + Vector2(-k, k), c + Vector2(k, -k), col, px(2))


func _draw_tool_preview() -> void:
	var m: Vector2 = ed.mouse_world
	match ed.tool:
		"raise", "lower", "flatten", "smooth", "surface", "water_add", "water_remove", "crops", "road_remove", "building_remove", "tree_remove":
			draw_circle(m, ed.radius, Color(1, 1, 1, 0.9), false, px(1.5))
		"building_add":
			_rect(m, ed.bld_w, ed.bld_d, ed.bld_yaw, Color(1.0, 0.3, 0.8, 0.5), true)
		"road_draw":
			if ed.road_pts.size() > 0:
				var pts: PackedVector2Array = ed.road_pts.duplicate()
				pts.append(m)
				draw_polyline(pts, Color(1.0, 0.8, 0.2, 0.9), px(3))
				for q in ed.road_pts:
					draw_circle(q, px(3.5), Color(1, 0.9, 0.4))
		"erase":
			draw_circle(m, px(12), Color(1, 0.3, 0.3, 0.9), false, px(1.5))

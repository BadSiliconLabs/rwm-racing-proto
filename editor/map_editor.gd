## Orsetto map editor (developer tool, not part of the game or the APK).
##   godot --path . res://editor/map_editor.tscn
##
## Shows the baked map from above and records hand edits in
## data/edits/edits.json. The bake (tools/bake_slice.py) applies them on top
## of the real data, so roads get proper profiles, crops follow new fields and
## so on. Press Bake to rebuild data/slice, then Play here to drive it.
##
## Mouse: wheel zoom, middle/right drag pan, left = tool. Keys: Ctrl+Z undo,
## Ctrl+Shift+Z redo, Ctrl+S save, F5 bake, F6 play at the cursor,
## [ ] brush size, Q/E rotate building, Enter finish road, Esc cancel,
## Tab next view mode, 1-9 pick a tool.
extends Node

const EDITS_PATH := "res://data/edits/edits.json"
const CFG_PATH := "user://map_editor.cfg"
const SECTIONS := ["terrain", "surface", "water", "roads_add", "roads_remove", "buildings_add",
	"buildings_remove", "crops", "trees_add", "trees_remove"]
const TOOLS := [
	["inspect", "Inspect"], ["raise", "Raise"], ["lower", "Lower"], ["flatten", "Flatten"], ["smooth", "Smooth"],
	["surface", "Paint ground"], ["water_add", "Add water"], ["water_remove", "Dry water"], ["crops", "Paint crops"],
	["road_draw", "Draw road"], ["road_remove", "Remove road"], ["building_add", "Add building"],
	["building_remove", "Remove buildings"], ["tree_add", "Add tree"], ["tree_remove", "Remove trees"],
	["poi", "Move POI"], ["cache", "Place part"], ["move", "Move edit"], ["erase", "Erase edit"],
]
const SURFACE_CHOICES := [[0, "Meadow / grass"], [4, "Farmland"], [3, "Magredi"], [2, "Gravel / shingle"], [7, "Woods"], [8, "Town"]]
const CROP_CHOICES := [[1, "Maize"], [2, "Wheat"], [3, "Soy"], [4, "Bare soil"], [5, "Meadow"], [6, "Poplars"], [0, "No crop"]]
const ROAD_CHOICES := ["secondary", "primary", "tertiary", "track"]
const VIEW_MODES := ["Colour", "Surface", "Height"]

# --- data -------------------------------------------------------------------------
var meta := {}
var size := 2048.0
var half := 1024.0
var grid := 1025
var spacing := 2.0
var heights := PackedFloat32Array()        ## baked heights + preview of terrain edits not baked yet
var base_heights := PackedFloat32Array()   ## as baked
var baked_terrain := 0                     ## how many terrain edits the bake already applied
var _height_img: Image
var _height_tex: ImageTexture
var _preview_dirty := false
var surface := PackedByteArray()
var roads := []             ## {k, w, pts: PackedVector2Array, br, fd}
var buildings := []
var trees := PackedFloat32Array()
var cache_spots := {}       ## part -> Vector3
var spawn_hint := Vector2.ZERO
var edits := {}
var dirty := false
var _undo: Array[String] = []
var _redo: Array[String] = []

# --- tool state -----------------------------------------------------------------------
var tool := "inspect"
var radius := 20.0
var strength := 0.6
var flatten_h := -1.0       ## < 0: flatten to the local average
var surface_class := 0
var crop_type := 1
var road_kind := "secondary"
var road_pts := PackedVector2Array()
var bld_w := 8.0
var bld_d := 9.0
var bld_yaw := 0.0
var bld_kind := 0
var tree_kind := 1
var poi_name := "hamlet"
var cache_part := "snorkel"
var layers := {"roads": true, "buildings": true, "trees": true, "pois": true, "caches": true, "edits": true}
var view_mode := 0
var mouse_world := Vector2.ZERO
var _stroke_last := Vector2.INF
var _painting := false
var _panning := false
var _baking := false
var _bake_thread: Thread
var _bake_log := ""

# --- nodes -----------------------------------------------------------------------------
var cam: Camera2D
var map_rect: TextureRect
var map_mat: ShaderMaterial
var overlay: Node2D
var tree_layer: Node2D
var ui: CanvasLayer
var status: Label
var log_box: TextEdit
var tool_buttons := {}
var radius_label: Label
var options_box: VBoxContainer
var cfg := ConfigFile.new()


func _ready() -> void:
	get_window().title = "Orsetto map editor"
	get_window().size = Vector2i(1600, 950)
	get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	cfg.load(CFG_PATH)
	_build_scene()
	_build_ui()
	reload_all()


# =============================================================================
# Loading and saving
# =============================================================================
func reload_all() -> void:
	var dir := ProjectSettings.globalize_path("res://data/slice/")
	var m = JSON.parse_string(FileAccess.get_file_as_string(dir + "meta.json"))
	if typeof(m) != TYPE_DICTIONARY:
		_msg("No baked map in data/slice. Run tools/bake_slice.py first.")
		return
	meta = m
	size = meta.game_size
	half = size * 0.5
	grid = int(meta.grid)
	spacing = meta.spacing
	base_heights = FileAccess.get_file_as_bytes(dir + "height.bin").to_float32_array()
	heights = base_heights.duplicate()
	baked_terrain = int(meta.get("edits_applied", {}).get("terrain", 0))
	surface = FileAccess.get_file_as_bytes(dir + "surface.bin")
	trees = FileAccess.get_file_as_bytes(dir + "trees.bin").to_float32_array()
	var water := FileAccess.get_file_as_bytes(dir + "water.bin")
	roads.clear()
	var rj = JSON.parse_string(FileAccess.get_file_as_string(dir + "roads.json"))
	for r in rj:
		var pts := PackedVector2Array()
		var p: Array = r.p
		for i in range(0, p.size(), 3):
			pts.append(Vector2(p[i], p[i + 2]))
		roads.append({"k": r.k, "w": r.w, "pts": pts, "br": r.get("br", []), "fd": r.get("fd", [])})
	var bj = JSON.parse_string(FileAccess.get_file_as_string(dir + "buildings.json"))
	buildings = bj if typeof(bj) == TYPE_ARRAY else []
	if meta.pois.has("hamlet"):
		spawn_hint = Vector2(meta.pois.hamlet.x, meta.pois.hamlet.z)
	# textures
	var col := Image.load_from_file(dir + "color.png")
	map_mat.set_shader_parameter("color_tex", ImageTexture.create_from_image(col))
	_height_img = Image.create_from_data(grid, grid, false, Image.FORMAT_RF, heights.to_byte_array())
	_height_tex = ImageTexture.create_from_image(_height_img)
	map_mat.set_shader_parameter("height_tex", _height_tex)
	var wimg := Image.create_from_data(grid, grid, false, Image.FORMAT_RF, water)
	map_mat.set_shader_parameter("water_tex", ImageTexture.create_from_image(wimg))
	var ss := int(meta.surface_size)
	var simg := Image.create_from_data(ss, ss, false, Image.FORMAT_R8, surface)
	map_mat.set_shader_parameter("surface_tex", ImageTexture.create_from_image(simg))
	map_mat.set_shader_parameter("spacing", spacing)
	map_mat.set_shader_parameter("grid", float(grid))
	map_mat.set_shader_parameter("hmin", float(meta.height_range[0]))
	map_mat.set_shader_parameter("hmax", float(meta.height_range[1]))
	map_rect.position = Vector2(-half, -half)
	map_rect.size = Vector2(size, size)
	load_edits()
	baked_terrain = mini(baked_terrain, edits.terrain.size())
	_rebuild_preview()
	_compute_caches()
	if cam.zoom.x < 0.05:
		_fit_view()
	_redraw()
	_msg("Loaded %d m map: %d roads, %d buildings, %d trees. %d hand edits." % [int(size), roads.size(), buildings.size(), trees.size() / 4, _edit_count()])


func _compute_caches() -> void:
	var w := SliceWorld.new()
	if not w.load_data():
		return
	# the editor's own pending cache moves show without a rebake
	w.meta["caches"] = edits.caches
	var pc := PartCaches.new()
	pc.world = w
	cache_spots = pc.place_spots()
	pc.free()


func load_edits() -> void:
	edits = {}
	for s in SECTIONS:
		edits[s] = []
	edits["pois"] = {}
	edits["caches"] = {}
	if FileAccess.file_exists(EDITS_PATH):
		var d = JSON.parse_string(FileAccess.get_file_as_string(EDITS_PATH))
		if typeof(d) == TYPE_DICTIONARY:
			# edits made on a map with another centre: shift them to stay put
			if d.has("centre") and not meta.is_empty():
				var c: Array = meta.get("centre", [46.11, 12.87])
				var m: Array = meta.get("m_per_deg", [2048.0 / 0.26, 2048.0 / 0.18])
				var dx := (float(d.centre[1]) - float(c[1])) * float(m[0])
				var dz := (float(c[0]) - float(d.centre[0])) * float(m[1])
				if absf(dx) > 0.01 or absf(dz) > 0.01:
					d = _shift_edits(d, dx, dz)
					dirty = true
			for k in d:
				if edits.has(k) and typeof(d[k]) == typeof(edits[k]):
					edits[k] = d[k]
	dirty = false


func _shift_edits(d: Dictionary, dx: float, dz: float) -> Dictionary:
	for k in SECTIONS:
		for b in d.get(k, []):
			if b.has("x"):
				b.x = float(b.x) + dx
				b.z = float(b.z) + dz
			if b.has("pts"):
				for q in b.pts:
					q[0] = float(q[0]) + dx
					q[1] = float(q[1]) + dz
	for k in ["pois", "caches"]:
		for n in d.get(k, {}):
			d[k][n].x = float(d[k][n].x) + dx
			d[k][n].z = float(d[k][n].z) + dz
	return d


func save_edits() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://data/edits"))
	var f := FileAccess.open(EDITS_PATH, FileAccess.WRITE)
	var out := {"version": 1, "centre": meta.get("centre", [46.11, 12.87])}
	for k in edits:
		if (edits[k] is Array and not edits[k].is_empty()) or (edits[k] is Dictionary and not edits[k].is_empty()):
			out[k] = edits[k]
	f.store_string(JSON.stringify(out, "\t"))
	f.close()
	dirty = false
	_msg("Saved %d edits to data/edits/edits.json" % _edit_count())


func _edit_count() -> int:
	var n := 0
	for k in edits:
		if edits[k] is Array or edits[k] is Dictionary:
			n += edits[k].size()
	return n


func _push_undo() -> void:
	_undo.append(JSON.stringify(edits))
	if _undo.size() > 200:
		_undo.pop_front()
	_redo.clear()
	dirty = true


func undo() -> void:
	if _undo.is_empty():
		return
	_redo.append(JSON.stringify(edits))
	edits = JSON.parse_string(_undo.pop_back())
	dirty = true
	_after_edit()


func redo() -> void:
	if _redo.is_empty():
		return
	_undo.append(JSON.stringify(edits))
	edits = JSON.parse_string(_redo.pop_back())
	dirty = true
	_after_edit()


func _after_edit() -> void:
	if tool == "cache" or tool == "erase":
		_compute_caches()
	_rebuild_preview()
	_redraw()


# --- live preview of terrain edits that are not baked yet ----------------------------
func _rebuild_preview() -> void:
	if base_heights.is_empty():
		return
	heights = base_heights.duplicate()
	for i in range(baked_terrain, edits.terrain.size()):
		_apply_terrain_op(edits.terrain[i])
	_preview_dirty = true


func _apply_terrain_op(b: Dictionary) -> void:
	var cx := (float(b.x) + half) / spacing
	var cz := (float(b.z) + half) / spacing
	var rc := float(b.r) / spacing
	var x0 := maxi(0, int(cx - rc - 1))
	var x1 := mini(grid - 1, int(cx + rc + 1))
	var z0 := maxi(0, int(cz - rc - 1))
	var z1 := mini(grid - 1, int(cz + rc + 1))
	var s := float(b.get("s", 1.0))
	var op: String = b.get("op", "raise")
	var target := float(b.get("h", -1.0))
	if op == "flatten" and target < 0.0:
		target = height_at(float(b.x), float(b.z))
	var src := heights.duplicate() if op == "smooth" else heights
	for iz in range(z0, z1 + 1):
		for ix in range(x0, x1 + 1):
			var d := Vector2(ix - cx, iz - cz).length() / maxf(rc, 0.001)
			if d >= 1.0:
				continue
			var w := 1.0 - d
			w = w * w * (3.0 - 2.0 * w)
			var k := iz * grid + ix
			match op:
				"raise":
					heights[k] += w * s
				"lower":
					heights[k] -= w * s
				"flatten":
					heights[k] += (target - heights[k]) * clampf(w * s, 0.0, 1.0)
				"smooth":
					var acc := 0.0
					for dz in [-2, -1, 0, 1, 2]:
						for dx in [-2, -1, 0, 1, 2]:
							acc += src[clampi(iz + dz, 0, grid - 1) * grid + clampi(ix + dx, 0, grid - 1)]
					heights[k] += (acc / 25.0 - heights[k]) * clampf(w * s, 0.0, 1.0)


func _flush_preview() -> void:
	if not _preview_dirty or _height_img == null:
		return
	_preview_dirty = false
	_height_img.set_data(grid, grid, false, Image.FORMAT_RF, heights.to_byte_array())
	_height_tex.update(_height_img)


# =============================================================================
# World queries
# =============================================================================
func height_at(x: float, z: float) -> float:
	if heights.is_empty():
		return 0.0
	var gx := clampf((x + half) / spacing, 0, grid - 1.001)
	var gz := clampf((z + half) / spacing, 0, grid - 1.001)
	var ix := int(gx)
	var iz := int(gz)
	var fx := gx - ix
	var fz := gz - iz
	var h00 := heights[iz * grid + ix]
	var h10 := heights[iz * grid + ix + 1]
	var h01 := heights[(iz + 1) * grid + ix]
	var h11 := heights[(iz + 1) * grid + ix + 1]
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)


func surface_at(x: float, z: float) -> int:
	var ss := int(meta.get("surface_size", 0))
	if surface.is_empty():
		return -1
	var px := clampi(int(x + half), 0, ss - 1)
	var pz := clampi(int(z + half), 0, ss - 1)
	return surface[pz * ss + px]


# =============================================================================
# Scene
# =============================================================================
func _build_scene() -> void:
	var world := Node2D.new()
	world.name = "World"
	add_child(world)
	map_rect = TextureRect.new()
	map_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	map_rect.stretch_mode = TextureRect.STRETCH_SCALE
	map_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ph := Image.create(4, 4, false, Image.FORMAT_RGB8)
	map_rect.texture = ImageTexture.create_from_image(ph)
	map_mat = ShaderMaterial.new()
	map_mat.shader = _map_shader()
	map_rect.material = map_mat
	map_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	world.add_child(map_rect)
	tree_layer = Node2D.new()
	tree_layer.set_script(load("res://editor/editor_trees.gd"))
	tree_layer.ed = self
	world.add_child(tree_layer)
	overlay = Node2D.new()
	overlay.set_script(load("res://editor/editor_overlay.gd"))
	overlay.ed = self
	world.add_child(overlay)
	cam = Camera2D.new()
	cam.zoom = Vector2(0.01, 0.01)
	world.add_child(cam)
	cam.make_current()


func _map_shader() -> Shader:
	var s := Shader.new()
	s.code = """
shader_type canvas_item;
uniform sampler2D color_tex : filter_linear;
uniform sampler2D height_tex : filter_linear;
uniform sampler2D water_tex : filter_nearest;
uniform sampler2D surface_tex : filter_nearest;
uniform float spacing = 2.0;
uniform float grid = 1025.0;
uniform float hmin = 0.0;
uniform float hmax = 100.0;
uniform int mode = 0;
uniform bool shade = true;
const vec3 PAL[10] = vec3[](vec3(0.41,0.53,0.29), vec3(0.24,0.25,0.26), vec3(0.77,0.74,0.66), vec3(0.67,0.63,0.44),
	vec3(0.55,0.47,0.31), vec3(0.27,0.43,0.47), vec3(0.16,0.31,0.39), vec3(0.26,0.36,0.2), vec3(0.59,0.57,0.53), vec3(0.67,0.62,0.5));
void fragment() {
	vec2 uv = UV;
	float e = 1.0 / grid;
	float hl = texture(height_tex, uv - vec2(e, 0)).r;
	float hr = texture(height_tex, uv + vec2(e, 0)).r;
	float hu = texture(height_tex, uv - vec2(0, e)).r;
	float hd = texture(height_tex, uv + vec2(0, e)).r;
	float h = texture(height_tex, uv).r;
	vec3 n = normalize(vec3(hl - hr, 2.0 * spacing, hu - hd));
	float lit = clamp(dot(n, normalize(vec3(-0.6, 0.7, -0.5))) * 1.25, 0.25, 1.3);
	vec3 c;
	if (mode == 0) {
		c = texture(color_tex, uv).rgb;
	} else if (mode == 1) {
		int id = int(texture(surface_tex, uv).r * 255.0 + 0.5);
		c = PAL[clamp(id, 0, 9)];
	} else {
		float t = pow(clamp((h - hmin) / max(hmax - hmin, 0.01), 0.0, 1.0), 0.45);
		c = mix(vec3(0.15, 0.35, 0.2), vec3(0.75, 0.65, 0.45), smoothstep(0.0, 0.6, t));
		c = mix(c, vec3(0.95), smoothstep(0.6, 1.0, t));
		// contour lines every 2 m of game height
		float band = abs(fract(h / 2.0) - 0.5);
		c *= 0.82 + 0.18 * smoothstep(0.0, 0.06, band);
	}
	if (shade) { c *= lit; }
	float w = texture(water_tex, uv).r;
	if (w > h + 0.03) {
		c = mix(c, vec3(0.15, 0.35, 0.6), clamp((w - h) * 0.8 + 0.35, 0.35, 0.85));
	}
	COLOR = vec4(c, 1.0);
}
"""
	return s


# =============================================================================
# UI
# =============================================================================
func _build_ui() -> void:
	ui = CanvasLayer.new()
	add_child(ui)
	var panel := PanelContainer.new()
	panel.position = Vector2(8, 8)
	panel.custom_minimum_size = Vector2(300, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.1, 0.11, 0.92)
	sb.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", sb)
	ui.add_child(panel)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(300, 900)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(v)
	var title := Label.new()
	title.text = "ORSETTO MAP EDITOR"
	title.add_theme_color_override("font_color", Color(0.95, 0.82, 0.3))
	v.add_child(title)
	var tg := GridContainer.new()
	tg.columns = 2
	v.add_child(tg)
	var group := ButtonGroup.new()
	var i := 0
	for t in TOOLS:
		var b := Button.new()
		b.text = ("%d " % (i + 1) if i < 9 else "") + t[1]
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(138, 28)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(func(): set_tool(t[0]))
		tg.add_child(b)
		tool_buttons[t[0]] = b
		i += 1
	(tool_buttons["inspect"] as Button).button_pressed = true
	v.add_child(HSeparator.new())
	options_box = VBoxContainer.new()
	v.add_child(options_box)
	v.add_child(HSeparator.new())
	# layers and view
	var lh := Label.new()
	lh.text = "Layers"
	v.add_child(lh)
	var lg := GridContainer.new()
	lg.columns = 3
	v.add_child(lg)
	for k in layers:
		var c := CheckBox.new()
		c.text = k
		c.button_pressed = layers[k]
		c.toggled.connect(func(on): layers[k] = on; _redraw())
		lg.add_child(c)
	var go := LineEdit.new()
	go.placeholder_text = "Go to place… (type a village, Enter)"
	go.text_submitted.connect(func(q): _goto_place(q); go.release_focus())
	v.add_child(go)
	var vm := OptionButton.new()
	for m in VIEW_MODES:
		vm.add_item(m)
	vm.item_selected.connect(func(idx): view_mode = idx; map_mat.set_shader_parameter("mode", idx))
	v.add_child(vm)
	var sh := CheckBox.new()
	sh.text = "Hill shading"
	sh.button_pressed = true
	sh.toggled.connect(func(on): map_mat.set_shader_parameter("shade", on))
	v.add_child(sh)
	v.add_child(HSeparator.new())
	# actions
	var ag := GridContainer.new()
	ag.columns = 2
	v.add_child(ag)
	for a in [["Save  (Ctrl+S)", save_edits], ["Undo  (Ctrl+Z)", undo], ["Bake  (F5)", bake], ["Play here  (F6)", func(): play_at(_view_centre())],
			["Reload map", reload_all], ["Fit view", _fit_view]]:
		var b := Button.new()
		b.text = a[0]
		b.custom_minimum_size = Vector2(138, 30)
		b.pressed.connect(a[1])
		ag.add_child(b)
	# bake settings
	var bs := Label.new()
	bs.text = "Bake inputs (saved in user://map_editor.cfg)"
	bs.add_theme_font_size_override("font_size", 12)
	v.add_child(bs)
	for k in [["python", _default_python()], ["dem", "~/orsetto-data/Copernicus_DSM_COG_10_N4*_DEM.tif"], ["osm", "~/orsetto-data/osm_60km.json"]]:
		var le := LineEdit.new()
		le.text = cfg.get_value("bake", k[0], k[1])
		le.tooltip_text = k[0]
		le.placeholder_text = k[0]
		le.text_changed.connect(func(t): cfg.set_value("bake", k[0], t); cfg.save(CFG_PATH))
		v.add_child(le)
	log_box = TextEdit.new()
	log_box.custom_minimum_size = Vector2(280, 150)
	log_box.editable = false
	log_box.add_theme_font_size_override("font_size", 11)
	v.add_child(log_box)
	# status bar
	status = Label.new()
	status.position = Vector2(320, 8)
	status.add_theme_color_override("font_color", Color.WHITE)
	status.add_theme_color_override("font_outline_color", Color.BLACK)
	status.add_theme_constant_override("outline_size", 4)
	ui.add_child(status)
	set_tool("inspect")


func _default_python() -> String:
	if FileAccess.file_exists("res://.venv/bin/python"):
		return ProjectSettings.globalize_path("res://.venv/bin/python")
	return "python3"


func _opt(label: String, items: Array, current: int, cb: Callable) -> void:
	var l := Label.new()
	l.text = label
	options_box.add_child(l)
	var o := OptionButton.new()
	for it in items:
		o.add_item(str(it))
	o.selected = current
	o.item_selected.connect(cb)
	options_box.add_child(o)


func _slider(label: String, lo: float, hi: float, step: float, val: float, cb: Callable) -> Label:
	var l := Label.new()
	l.text = "%s: %s" % [label, str(snappedf(val, step))]
	options_box.add_child(l)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = val
	s.value_changed.connect(func(x): l.text = "%s: %s" % [label, str(snappedf(x, step))]; cb.call(x))
	options_box.add_child(s)
	return l


func set_tool(t: String) -> void:
	tool = t
	road_pts.clear()
	if tool_buttons.has(t):
		(tool_buttons[t] as Button).set_pressed_no_signal(true)
	for c in options_box.get_children():
		c.queue_free()
	var help := Label.new()
	help.autowrap_mode = TextServer.AUTOWRAP_WORD
	help.custom_minimum_size = Vector2(280, 0)
	help.add_theme_font_size_override("font_size", 12)
	help.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	options_box.add_child(help)
	if t in ["raise", "lower", "flatten", "smooth", "surface", "water_add", "water_remove", "crops", "road_remove", "building_remove", "tree_remove"]:
		radius_label = _slider("Radius (m)  [ ]", 2.0, 200.0, 1.0, radius, func(x): radius = x)
	match t:
		"inspect":
			help.text = "Hover to read height and ground. Drag with the middle or right button to pan, wheel to zoom."
		"raise", "lower":
			_slider("Strength (m per dab)", 0.05, 5.0, 0.05, strength, func(x): strength = x)
			help.text = "Drag to %s the ground. Heights are game metres (real ÷ 4)." % t
		"flatten":
			_slider("Strength", 0.05, 1.0, 0.05, minf(strength, 1.0), func(x): strength = x)
			_slider("Target height (-1 = local average)", -1.0, 300.0, 0.5, flatten_h, func(x): flatten_h = x)
			help.text = "Drag to level the ground. Ctrl+click picks the target height."
		"smooth":
			_slider("Strength", 0.05, 1.0, 0.05, minf(strength, 1.0), func(x): strength = x)
			help.text = "Drag to soften bumps and steps."
		"surface":
			var cur := 0
			for k in SURFACE_CHOICES.size():
				if SURFACE_CHOICES[k][0] == surface_class:
					cur = k
			_opt("Ground", SURFACE_CHOICES.map(func(a): return a[1]), cur, func(idx): surface_class = SURFACE_CHOICES[idx][0])
			help.text = "Paint the land cover. Farmland is cut into fields with crops; woods get trees; town gets houses."
		"water_add", "water_remove":
			help.text = "Paint ponds and channels (the bake carves a bed and finds the water level), or dry water out."
		"crops":
			var cur := 0
			for k in CROP_CHOICES.size():
				if CROP_CHOICES[k][0] == crop_type:
					cur = k
			_opt("Crop", CROP_CHOICES.map(func(a): return a[1]), cur, func(idx): crop_type = CROP_CHOICES[idx][0])
			help.text = "Paint crops on farmland (only where there are fields)."
		"road_draw":
			_opt("Kind", ROAD_CHOICES, ROAD_CHOICES.find(road_kind), func(idx): road_kind = ROAD_CHOICES[idx])
			help.text = "Click to add points, Enter or right-click to finish, Backspace removes the last point, Esc cancels. Start and end on an existing road to join it."
		"road_remove":
			help.text = "Click on a road or track: the real-world ways passing inside the circle are dropped at the next bake."
		"building_add":
			_opt("Kind", ["House", "Shed"], bld_kind, func(idx): bld_kind = idx)
			_slider("Width (m)", 4.0, 40.0, 0.5, bld_w, func(x): bld_w = x)
			_slider("Depth (m)", 4.0, 40.0, 0.5, bld_d, func(x): bld_d = x)
			help.text = "Click to place. Q/E rotate."
		"building_remove":
			help.text = "Click: generated buildings inside the circle are removed."
		"tree_add":
			_opt("Kind", ["Poplar", "Broadleaf", "Shrub"], tree_kind, func(idx): tree_kind = idx)
			help.text = "Click to plant (drag to plant a row)."
		"tree_remove":
			help.text = "Click or drag: trees inside the circle are removed."
		"poi":
			var names: Array = meta.get("pois", {}).keys() if not meta.is_empty() else ["hamlet", "monolith", "floating_rock"]
			poi_name = poi_name if poi_name in names else names[0]
			_opt("Place", names, names.find(poi_name), func(idx): poi_name = names[idx])
			help.text = "Click to move the selected point of interest (the hamlet is where the game starts)."
		"cache":
			var parts: Array = []
			for id in PartsCatalog.PARTS:
				if not PartsCatalog.is_stock(id) and not id in PlayerProgress.STARTER_PARTS:
					parts.append(id)
			cache_part = cache_part if cache_part in parts else parts[0]
			_opt("Part", parts.map(func(a): return PartsCatalog.display_name(a)), parts.find(cache_part), func(idx): cache_part = parts[idx])
			help.text = "Click to put the selected part there (otherwise its spot is picked automatically). Pink = placed by hand."
		"move":
			help.text = "Drag any hand edit: a brush circle, an added building or tree, a point of a drawn road, a POI or a part spot."
		"erase":
			help.text = "Click on any hand edit (circle, road, building, marker) to delete it."
	_redraw()


func _msg(t: String) -> void:
	if log_box:
		log_box.text = t + "\n" + log_box.text.substr(0, 4000)


# =============================================================================
# Input
# =============================================================================
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		mouse_world = cam.get_global_mouse_position()
		if _panning:
			cam.position -= event.relative / cam.zoom.x
			_view_changed()
		elif _painting:
			_paint(false)
		elif not _moving.is_empty() and (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_move_to(mouse_world)
		_update_status()
		overlay.queue_redraw()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				var f := 1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15
				if mb.shift_pressed:
					radius = clampf(radius * f, 1.0, 400.0)
					set_tool(tool)
				else:
					_zoom_at(f, cam.get_global_mouse_position())
		elif mb.button_index == MOUSE_BUTTON_MIDDLE or (mb.button_index == MOUSE_BUTTON_RIGHT and not (tool == "road_draw" and road_pts.size() > 0)):
			_panning = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and tool == "road_draw":
			_finish_road()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			mouse_world = cam.get_global_mouse_position()
			if mb.pressed:
				if mb.ctrl_pressed and tool == "flatten":
					flatten_h = height_at(mouse_world.x, mouse_world.y)
					set_tool("flatten")
				else:
					_click()
			else:
				_painting = false
				_stroke_last = Vector2.INF
				if not _moving.is_empty():
					if _moving[0] in ["caches", "pois"]:
						_compute_caches()
					_moving = []
	elif event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if k.ctrl_pressed and k.keycode == KEY_Z:
			if k.shift_pressed:
				redo()
			else:
				undo()
		elif k.ctrl_pressed and k.keycode == KEY_Y:
			redo()
		elif k.ctrl_pressed and k.keycode == KEY_S:
			save_edits()
		elif k.keycode == KEY_F5:
			bake()
		elif k.keycode == KEY_F6:
			play_at(mouse_world)
		elif k.keycode == KEY_BRACKETLEFT:
			radius = maxf(1.0, radius / 1.25)
			set_tool(tool)
		elif k.keycode == KEY_BRACKETRIGHT:
			radius = minf(400.0, radius * 1.25)
			set_tool(tool)
		elif k.keycode == KEY_Q:
			bld_yaw += PI / 12.0
			overlay.queue_redraw()
		elif k.keycode == KEY_E:
			bld_yaw -= PI / 12.0
			overlay.queue_redraw()
		elif k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			_finish_road()
		elif k.keycode == KEY_BACKSPACE and road_pts.size() > 0:
			road_pts.remove_at(road_pts.size() - 1)
			overlay.queue_redraw()
		elif k.keycode == KEY_ESCAPE:
			road_pts.clear()
			overlay.queue_redraw()
		elif k.keycode == KEY_TAB:
			view_mode = (view_mode + 1) % VIEW_MODES.size()
			map_mat.set_shader_parameter("mode", view_mode)
		elif k.keycode >= KEY_1 and k.keycode <= KEY_9:
			set_tool(TOOLS[k.keycode - KEY_1][0])


func _process(_dt: float) -> void:
	_flush_preview()
	# keyboard pan
	var d := Vector2(Input.get_axis("ui_left", "ui_right"), Input.get_axis("ui_up", "ui_down"))
	if d != Vector2.ZERO:
		cam.position += d * 900.0 * _dt / cam.zoom.x
		_view_changed()
	if _baking and _bake_thread and not _bake_thread.is_alive():
		_bake_thread.wait_to_finish()
		_bake_thread = null
		_baking = false
		_msg(_bake_log)
		reload_all()
		_msg("Bake finished.")


func _zoom_at(f: float, at: Vector2) -> void:
	var z := clampf(cam.zoom.x * f, 0.02, 40.0)
	var before := at
	cam.zoom = Vector2(z, z)
	# keep the point under the mouse still
	var after := cam.get_global_mouse_position()
	cam.position += before - after
	_view_changed()


func _fit_view() -> void:
	var vs := get_viewport().get_visible_rect().size
	var z := minf(vs.x, vs.y) / size * 0.95
	cam.zoom = Vector2(z, z)
	cam.position = Vector2.ZERO
	_view_changed()


func _goto_place(q: String) -> void:
	q = q.strip_edges().to_lower()
	if q == "":
		return
	var best = null
	for t in meta.get("towns", []):
		var n := str(t.name).to_lower()
		if n == q:
			best = t
			break
		if best == null and n.begins_with(q):
			best = t
	if best == null:
		for t in meta.get("towns", []):
			if q in str(t.name).to_lower():
				best = t
				break
	if best == null:
		_msg("No place called \"%s\"." % q)
		return
	cam.position = Vector2(best.x, best.z)
	cam.zoom = Vector2(2.0, 2.0)
	_view_changed()
	_msg("%s (%s)" % [best.name, best.k])


func _view_centre() -> Vector2:
	return cam.position


func _view_changed() -> void:
	overlay.zoom = cam.zoom.x
	tree_layer.zoom = cam.zoom.x
	var vs := get_viewport().get_visible_rect().size / cam.zoom.x
	tree_layer.view_rect = Rect2(cam.position - vs * 0.5, vs)
	_redraw()


func _redraw() -> void:
	if overlay:
		overlay.queue_redraw()
	if tree_layer:
		tree_layer.queue_redraw()


func _update_status() -> void:
	var m := mouse_world
	var s := surface_at(m.x, m.y)
	var sname: String = Surfaces.NAMES[s] if s >= 0 and s < Surfaces.NAMES.size() else "?"
	status.text = "x %.1f  z %.1f   height %.2f m   %s   |   zoom %.2f px/m   |   tool: %s   |   %d edits%s%s" % [
		m.x, m.y, height_at(m.x, m.y), sname, cam.zoom.x, tool, _edit_count(), "  (unsaved)" if dirty else "", "   BAKING…" if _baking else ""]


# =============================================================================
# Tools
# =============================================================================
func _click() -> void:
	var m := mouse_world
	match tool:
		"raise", "lower", "flatten", "smooth", "surface", "water_add", "water_remove", "crops", "tree_remove", "tree_add":
			_push_undo()
			_painting = true
			_stroke_last = Vector2.INF
			_paint(true)
		"road_draw":
			road_pts.append(_snap_to_road(m))
		"road_remove":
			_push_undo()
			edits.roads_remove.append({"x": _r(m.x), "z": _r(m.y), "r": _r(radius)})
		"building_add":
			_push_undo()
			edits.buildings_add.append({"x": _r(m.x), "z": _r(m.y), "w": bld_w, "d": bld_d, "h": 6.5 if bld_kind == 0 else 7.5,
				"yaw": snappedf(bld_yaw, 0.001), "k": bld_kind, "c": randi() % 6})
		"building_remove":
			_push_undo()
			edits.buildings_remove.append({"x": _r(m.x), "z": _r(m.y), "r": _r(radius)})
		"poi":
			_push_undo()
			edits.pois[poi_name] = {"x": _r(m.x), "z": _r(m.y)}
		"cache":
			_push_undo()
			edits.caches[cache_part] = {"x": _r(m.x), "z": _r(m.y)}
			_compute_caches()
		"erase":
			_erase_near(m)
		"move":
			_moving = _pick_edit(m)
			if not _moving.is_empty():
				_push_undo()
	_redraw()


func _paint(first: bool) -> void:
	var m := mouse_world
	var step := maxf(radius * 0.3, 1.0) if tool != "tree_add" else 6.0
	if not first and _stroke_last != Vector2.INF and m.distance_to(_stroke_last) < step:
		return
	_stroke_last = m
	var x := _r(m.x)
	var z := _r(m.y)
	match tool:
		"raise", "lower", "smooth":
			edits.terrain.append({"op": tool, "x": x, "z": z, "r": _r(radius), "s": snappedf(strength, 0.01)})
			_apply_terrain_op(edits.terrain[-1])
			_preview_dirty = true
		"flatten":
			var b := {"op": "flatten", "x": x, "z": z, "r": _r(radius), "s": snappedf(minf(strength, 1.0), 0.01)}
			if flatten_h >= 0.0:
				b["h"] = snappedf(flatten_h, 0.01)
			else:
				# lock the level at the stroke's first dab so a drag makes a flat pad
				flatten_h = height_at(x, z)
				b["h"] = snappedf(flatten_h, 0.01)
				_reset_flatten_after_stroke.call_deferred()
			edits.terrain.append(b)
			_apply_terrain_op(b)
			_preview_dirty = true
		"surface":
			edits.surface.append({"x": x, "z": z, "r": _r(radius), "c": surface_class})
		"water_add", "water_remove":
			edits.water.append({"x": x, "z": z, "r": _r(radius), "on": tool == "water_add"})
		"crops":
			edits.crops.append({"x": x, "z": z, "r": _r(radius), "t": crop_type})
		"tree_add":
			edits.trees_add.append({"x": x, "z": z, "kind": tree_kind, "s": snappedf(randf_range(0.8, 1.2), 0.01)})
		"tree_remove":
			edits.trees_remove.append({"x": x, "z": z, "r": _r(radius)})
	overlay.queue_redraw()


func _reset_flatten_after_stroke() -> void:
	# keep the locked level while the button is held, then go back to "average"
	if _painting:
		_reset_flatten_after_stroke.call_deferred()
		return
	flatten_h = -1.0


func _finish_road() -> void:
	if road_pts.size() >= 2:
		_push_undo()
		var pts := []
		for p in road_pts:
			pts.append([_r(p.x), _r(p.y)])
		edits.roads_add.append({"kind": road_kind, "pts": pts})
		_msg("Road added (%d points). Bake to build it." % pts.size())
	road_pts.clear()
	_redraw()


## Snap a road point onto a nearby existing road (within 8 m), so new roads join.
func _snap_to_road(p: Vector2) -> Vector2:
	var best := p
	var bd := 8.0
	for r in roads:
		var pts: PackedVector2Array = r.pts
		for i in range(0, pts.size()):
			var d := pts[i].distance_to(p)
			if d < bd:
				bd = d
				best = pts[i]
	return best


## The hand edit nearest the mouse: [section, index or key, road point index or -1].
func _pick_edit(m: Vector2) -> Array:
	var tol := 12.0 / cam.zoom.x
	var best_d := INF
	var best: Array = []
	for s in SECTIONS:
		var arr: Array = edits[s]
		for i in arr.size():
			var b: Dictionary = arr[i]
			if s == "roads_add":
				for k in b.pts.size():
					var d := m.distance_to(Vector2(b.pts[k][0], b.pts[k][1]))
					if d < tol and d < best_d:
						best_d = d
						best = [s, i, k]
			else:
				var d := m.distance_to(Vector2(b.x, b.z))
				if b.has("r"):
					d = maxf(0.0, d - float(b.r) * 0.5)
				if d < tol + (float(b.get("r", 0.0)) * 0.5 if b.has("r") else 0.0) and d < best_d:
					best_d = d
					best = [s, i, -1]
	for dict_name in ["pois", "caches"]:
		for k in edits[dict_name]:
			var d := m.distance_to(Vector2(edits[dict_name][k].x, edits[dict_name][k].z))
			if d < tol and d < best_d:
				best_d = d
				best = [dict_name, k, -1]
	return best


var _moving: Array = []


func _move_to(m: Vector2) -> void:
	if _moving.is_empty():
		return
	var sec: String = _moving[0]
	var x := _r(m.x)
	var z := _r(m.y)
	if sec == "roads_add":
		edits.roads_add[_moving[1]].pts[_moving[2]] = [x, z]
	elif sec in ["pois", "caches"]:
		edits[sec][_moving[1]] = {"x": x, "z": z}
	else:
		edits[sec][_moving[1]].x = x
		edits[sec][_moving[1]].z = z
	if sec == "terrain":
		_rebuild_preview()
	_redraw()


func _erase_near(m: Vector2) -> void:
	var tol := 12.0 / cam.zoom.x
	var best_d := INF
	var best: Array = []
	for s in SECTIONS:
		var arr: Array = edits[s]
		for i in arr.size():
			var b: Dictionary = arr[i]
			var d := INF
			if s == "roads_add":
				for q in b.pts:
					d = minf(d, m.distance_to(Vector2(q[0], q[1])))
			else:
				var c := Vector2(b.x, b.z)
				d = m.distance_to(c)
				if b.has("r"):
					d = maxf(0.0, d - float(b.r)) if d < float(b.r) else d - float(b.r)
			if d < tol and d < best_d:
				best_d = d
				best = [s, i]
	for dict_name in ["pois", "caches"]:
		for k in edits[dict_name]:
			var c := Vector2(edits[dict_name][k].x, edits[dict_name][k].z)
			var d := m.distance_to(c)
			if d < tol and d < best_d:
				best_d = d
				best = [dict_name, k]
	if best.is_empty():
		return
	_push_undo()
	if best[0] in ["pois", "caches"]:
		edits[best[0]].erase(best[1])
		_compute_caches()
	else:
		if best[0] == "terrain" and best[1] < baked_terrain:
			baked_terrain -= 1
			_msg("That terrain edit is already baked: bake again to see it gone.")
		(edits[best[0]] as Array).remove_at(best[1])
		_rebuild_preview()


func _r(v: float) -> float:
	return snappedf(v, 0.1)


# =============================================================================
# Bake and play
# =============================================================================
func bake() -> void:
	if _baking:
		return
	save_edits()
	var proj := ProjectSettings.globalize_path("res://")
	var py: String = cfg.get_value("bake", "python", _default_python())
	var dem: String = cfg.get_value("bake", "dem", "~/orsetto-data/Copernicus_DSM_COG_10_N4*_DEM.tif")
	var osm: String = cfg.get_value("bake", "osm", "~/orsetto-data/osm_60km.json")
	var k := int(round(size / 2048.0))
	var log_path := ProjectSettings.globalize_path("user://bake.log")
	var godot := OS.get_executable_path()
	var c: Array = meta.get("centre", [46.11, 12.87])
	var cmd := "cd '%s' && '%s' tools/bake_slice.py --size %d --centre %s,%s --dem %s --osm %s --out data/slice --edits data/edits/edits.json > '%s' 2>&1 && '%s' --headless --path . --import >> '%s' 2>&1" % [
		proj, py.replace("~", OS.get_environment("HOME")), k, str(c[0]), str(c[1]), dem.replace("~", OS.get_environment("HOME")), osm.replace("~", OS.get_environment("HOME")), log_path, godot, log_path]
	_msg("Baking… (a few minutes; log in %s)" % log_path)
	_baking = true
	_bake_thread = Thread.new()
	_bake_thread.start(func():
		var out := []
		var code := OS.execute("bash", ["-c", cmd], out, true)
		var log := FileAccess.get_file_as_string(log_path)
		var lines := log.split("\n")
		_bake_log = ("Bake exit code %d\n" % code) + "\n".join(lines.slice(maxi(0, lines.size() - 25))))


func play_at(p: Vector2) -> void:
	if dirty:
		_msg("Note: unsaved / unbaked edits are not in the game until you bake.")
	var args := ["--path", ProjectSettings.globalize_path("res://"), "res://scenes/slice.tscn", "--", "--spawn=%.1f,%.1f" % [p.x, p.y]]
	OS.create_process(OS.get_executable_path(), args)
	_msg("Launched the game at (%.0f, %.0f)." % [p.x, p.y])

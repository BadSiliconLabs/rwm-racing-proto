## The workshop ("OFFICINA") panel: shows part condition, repairs, and fits or
## removes upgrades. Opens when Orsetto stops inside the workshop.
## For now upgrades are free (the economy is an open design question).
class_name GaragePanel
extends PanelContainer

signal closed

var vehicle: ArcadeVehicle
var _bars := {}
var _toggles := {}
var _status: Label


func _ready() -> void:
	visible = false
	set_anchors_preset(Control.PRESET_CENTER)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.13, 0.12, 0.11, 0.96)
	sb.border_color = Color(0.95, 0.82, 0.3)
	sb.set_border_width_all(3)
	sb.set_content_margin_all(18)
	add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	add_child(v)
	var title := Label.new()
	title.text = "OFFICINA"
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", Color(0.95, 0.82, 0.3))
	v.add_child(title)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 16)
	v.add_child(_status)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 28)
	v.add_child(cols)
	# condition column
	var cond := VBoxContainer.new()
	cond.name = "Condition"
	cond.custom_minimum_size = Vector2(240, 0)
	cols.add_child(cond)
	cond.add_child(_heading("CONDITION"))
	for p in VehicleCondition.PARTS:
		var row := HBoxContainer.new()
		var l := Label.new()
		l.text = p.capitalize()
		l.custom_minimum_size = Vector2(100, 0)
		row.add_child(l)
		var bar := ProgressBar.new()
		bar.max_value = 100
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(130, 18)
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(0, 0, 0, 0.5)
		bar.add_theme_stylebox_override("background", bg)
		bar.add_theme_stylebox_override("fill", StyleBoxFlat.new())
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(bar)
		cond.add_child(row)
		_bars[p] = bar
	var repair := _button("Repair everything")
	repair.pressed.connect(func(): vehicle.repair_all(); _refresh())
	cond.add_child(repair)
	# upgrades column
	var up := VBoxContainer.new()
	up.custom_minimum_size = Vector2(320, 0)
	cols.add_child(up)
	up.add_child(_heading("PARTS"))
	for id in VehicleLoadout.UPGRADES:
		var info: Dictionary = VehicleLoadout.UPGRADES[id]
		var b := _button(info.name)
		b.toggle_mode = true
		b.tooltip_text = info.desc
		b.toggled.connect(func(on): vehicle.set_loadout(id, on); _refresh())
		up.add_child(b)
		var d := Label.new()
		d.text = info.desc
		d.autowrap_mode = TextServer.AUTOWRAP_WORD
		d.custom_minimum_size = Vector2(320, 0)
		d.add_theme_font_size_override("font_size", 13)
		d.add_theme_color_override("font_color", Color(1, 1, 1, 0.65))
		up.add_child(d)
		_toggles[id] = b
	var close := _button("Drive out")
	close.pressed.connect(close_panel)
	v.add_child(close)


func _heading(t: String) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", Color(0.95, 0.82, 0.3))
	return l


func _button(t: String) -> Button:
	var b := Button.new()
	b.text = t
	b.custom_minimum_size = Vector2(0, 46)
	b.add_theme_font_size_override("font_size", 18)
	return b


func open_panel() -> void:
	visible = true
	# while damage is paused only flooding can need a repair
	var cond := find_child("Condition", true, false) as Control
	if cond:
		cond.visible = vehicle.tuning.damage_enabled or vehicle.condition.flooded
	_refresh()
	reset_size()
	position = (get_viewport_rect().size - size) * 0.5
	(_toggles.values()[0] as Button).grab_focus()


func close_panel() -> void:
	visible = false
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed("interact") or event.is_action_pressed("ui_cancel")):
		close_panel()
		get_viewport().set_input_as_handled()


func _refresh() -> void:
	if vehicle == null:
		return
	for p in _bars:
		var bar: ProgressBar = _bars[p]
		var v := vehicle.condition.part(p)
		bar.value = v * 100.0
		(bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color = Color(0.85, 0.2, 0.15).lerp(Color(0.95, 0.75, 0.2), clampf(v * 2.0, 0.0, 1.0)).lerp(Color(0.35, 0.8, 0.35), clampf(v * 2.0 - 1.0, 0.0, 1.0))
	for id in _toggles:
		var b: Button = _toggles[id]
		b.set_pressed_no_signal(vehicle.loadout.has(id))
		b.text = ("✓ " if b.button_pressed else "+ ") + VehicleLoadout.UPGRADES[id].name
	var worst := vehicle.condition.worst_part()
	var w := vehicle.condition.part(worst)
	_status.text = "All good." if w > 0.95 else "The %s needs attention (%d%%)." % [worst, int(w * 100)]
	if vehicle.condition.flooded:
		_status.text = "Water in the engine. Repair it before driving on."

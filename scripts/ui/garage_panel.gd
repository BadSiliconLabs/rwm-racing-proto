## The workshop ("OFFICINA") panel. Opens when Orsetto stops inside the
## workshop. Left: the car's slots and what is fitted. Middle: the parts you
## own for the selected slot (tap to fit; fitting is free, the mechanic owes
## you). Right: how the car drives now, with a marker where it was before the
## last change. Parts you have not found yet show as empty hooks on the wall.
class_name GaragePanel
extends PanelContainer

signal closed
signal loadout_changed

const GOLD := Color(0.95, 0.82, 0.3)

var vehicle: ArcadeVehicle
var progress: PlayerProgress

var _status: Label
var _slot_box: VBoxContainer
var _parts_box: VBoxContainer
var _desc: Label
var _stat_bars := {}       # stat -> {bar, prev}
var _slot_buttons := {}
var _selected := "tyres"
var _prev_stats := {}
var _repair: Button


func _ready() -> void:
	visible = false
	set_anchors_preset(Control.PRESET_CENTER)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.13, 0.12, 0.11, 0.96)
	sb.border_color = GOLD
	sb.set_border_width_all(3)
	sb.set_content_margin_all(16)
	add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	add_child(v)
	var top := HBoxContainer.new()
	v.add_child(top)
	var title := Label.new()
	title.text = "OFFICINA"
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", GOLD)
	top.add_child(title)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(sp)
	var close := _button("Drive out", 150)
	close.pressed.connect(close_panel)
	top.add_child(close)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 15)
	_status.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD
	_status.custom_minimum_size = Vector2(900, 0)
	v.add_child(_status)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 18)
	v.add_child(cols)
	# slots
	var sc := ScrollContainer.new()
	sc.custom_minimum_size = Vector2(250, 400)
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	cols.add_child(sc)
	_slot_box = VBoxContainer.new()
	_slot_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(_slot_box)
	for s in PartsCatalog.SLOTS:
		var b := _button("", 240)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size.y = 40
		b.add_theme_font_size_override("font_size", 14)
		b.pressed.connect(func(): _select(s))
		_slot_box.add_child(b)
		_slot_buttons[s] = b
	# parts for the slot
	var mid := VBoxContainer.new()
	mid.custom_minimum_size = Vector2(330, 0)
	cols.add_child(mid)
	_parts_box = VBoxContainer.new()
	_parts_box.add_theme_constant_override("separation", 6)
	mid.add_child(_parts_box)
	_desc = Label.new()
	_desc.autowrap_mode = TextServer.AUTOWRAP_WORD
	_desc.custom_minimum_size = Vector2(330, 0)
	_desc.add_theme_font_size_override("font_size", 13)
	_desc.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	mid.add_child(_desc)
	# stats
	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(290, 0)
	cols.add_child(right)
	right.add_child(_heading("HOW SHE DRIVES"))
	for st in PartsCatalog.STATS:
		var l := Label.new()
		l.text = st
		l.add_theme_font_size_override("font_size", 13)
		right.add_child(l)
		var holder := Control.new()
		holder.custom_minimum_size = Vector2(280, 14)
		right.add_child(holder)
		var bar := ProgressBar.new()
		bar.max_value = 1.0
		bar.step = 0.001
		bar.show_percentage = false
		bar.set_anchors_preset(Control.PRESET_FULL_RECT)
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(0, 0, 0, 0.5)
		bar.add_theme_stylebox_override("background", bg)
		var fill := StyleBoxFlat.new()
		fill.bg_color = Color(0.85, 0.75, 0.35)
		bar.add_theme_stylebox_override("fill", fill)
		holder.add_child(bar)
		var mark := ColorRect.new()
		mark.color = Color(1, 1, 1, 0.85)
		mark.size = Vector2(3, 14)
		holder.add_child(mark)
		_stat_bars[st] = {"bar": bar, "mark": mark, "holder": holder}
	_repair = _button("Repair everything", 280)
	_repair.pressed.connect(func(): vehicle.repair_all(); _refresh())
	right.add_child(_repair)


func _heading(t: String) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", GOLD)
	return l


func _button(t: String, w := 0) -> Button:
	var b := Button.new()
	b.text = t
	b.custom_minimum_size = Vector2(w, 46)
	b.add_theme_font_size_override("font_size", 17)
	return b


func open_panel() -> void:
	visible = true
	_prev_stats = _current_stats()
	_repair.visible = vehicle.tuning.damage_enabled
	# open on a slot with something new in it, if any
	if progress:
		for id in progress.unfitted(vehicle.loadout):
			_selected = PartsCatalog.slot_of(id)
			break
	_select(_selected)
	reset_size()
	position = (get_viewport_rect().size - size) * 0.5
	(_slot_buttons[_selected] as Button).grab_focus()


func close_panel() -> void:
	visible = false
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed("interact") or event.is_action_pressed("ui_cancel")):
		close_panel()
		get_viewport().set_input_as_handled()


func _select(slot: String) -> void:
	_selected = slot
	for c in _parts_box.get_children():
		c.queue_free()
	_parts_box.add_child(_heading(PartsCatalog.SLOT_NAMES[slot].to_upper()))
	var missing := 0
	for id in PartsCatalog.parts_for(slot):
		if progress and not progress.owns(id):
			missing += 1
			continue
		var info: Dictionary = PartsCatalog.PARTS[id]
		var b := _button("", 330)
		b.toggle_mode = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.set_pressed_no_signal(vehicle.loadout.has(id))
		var kg: int = info.kg
		b.text = ("✓ " if b.button_pressed else "   ") + info.name + ("   +%d kg" % kg if kg > 0 else "")
		b.pressed.connect(func(): _fit(id))
		b.focus_entered.connect(func(): _desc.text = info.desc)
		b.mouse_entered.connect(func(): _desc.text = info.desc)
		_parts_box.add_child(b)
	if missing > 0:
		var l := Label.new()
		l.text = ("An empty hook on the wall." if missing == 1 else "%d empty hooks on the wall." % missing) + " Parts turn up out there: wrecks, sheds, under tarps."
		l.autowrap_mode = TextServer.AUTOWRAP_WORD
		l.custom_minimum_size = Vector2(330, 0)
		l.add_theme_font_size_override("font_size", 13)
		l.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
		_parts_box.add_child(l)
	_desc.text = PartsCatalog.PARTS[vehicle.loadout.part_in(slot)].desc
	_refresh()


func _fit(id: String) -> void:
	_prev_stats = _current_stats()
	vehicle.set_loadout(id, true)
	if progress:
		progress.loadout = vehicle.loadout.to_dict()
	loadout_changed.emit()
	_select(_selected)
	_desc.text = PartsCatalog.PARTS[id].desc


func _current_stats() -> Dictionary:
	return PartsCatalog.stats(vehicle.tuning, vehicle.base_tuning)


func _refresh() -> void:
	if vehicle == null:
		return
	for s in _slot_buttons:
		var b: Button = _slot_buttons[s]
		var fitted := vehicle.loadout.part_in(s)
		var new_here := false
		if progress:
			for id in progress.unfitted(vehicle.loadout):
				if PartsCatalog.slot_of(id) == s:
					new_here = true
		b.text = "%s%s: %s" % ["● " if new_here else "", PartsCatalog.SLOT_NAMES[s], PartsCatalog.display_name(fitted)]
		b.modulate = GOLD if s == _selected else Color.WHITE
	var now := _current_stats()
	for st in _stat_bars:
		var e: Dictionary = _stat_bars[st]
		var bar: ProgressBar = e.bar
		bar.value = now[st]
		var prev: float = _prev_stats.get(st, now[st])
		var mark: ColorRect = e.mark
		mark.position = Vector2(prev * 280.0 - 1.0, 0)
		var fill := bar.get_theme_stylebox("fill") as StyleBoxFlat
		fill.bg_color = Color(0.45, 0.8, 0.4) if now[st] > prev + 0.005 else (Color(0.85, 0.35, 0.25) if now[st] < prev - 0.005 else Color(0.85, 0.75, 0.35))
	var kg := vehicle.loadout.extra_mass()
	var found := progress.owned.size() if progress else 0
	var total := PartsCatalog.PARTS.size() - PartsCatalog.SLOTS.size()
	_status.text = "Weight %d kg (+%d over stock).  Parts found: %d of %d." % [int(vehicle.tuning.mass), int(kg), found, total]
	if progress:
		var waiting := progress.unfitted(vehicle.loadout)
		if not waiting.is_empty():
			var names: Array[String] = []
			for id in waiting:
				names.append(PartsCatalog.display_name(id))
			_status.text += "  On the bench: " + ", ".join(names) + "."
	if vehicle.condition.flooded:
		_status.text = "Water in the engine. Repair it before driving on."

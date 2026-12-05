## Pause menu and settings (Esc, Start, or the MENU touch button). Settings
## are kept in user://settings.cfg and applied by the game at start.
class_name PauseMenu
extends PanelContainer

signal setting_changed(key: String, value: Variant)
signal action(name: String)

const PATH := "user://settings.cfg"
const DEFAULTS := {"pixel": true, "tilt": false, "master": 0.9, "engine": 0.8, "radio": 0.7, "touch": -1}

var cfg := ConfigFile.new()
var _confirm_reset := false
var _reset_btn: Button
var _box: VBoxContainer


static func load_settings() -> Dictionary:
	var c := ConfigFile.new()
	c.load(PATH)
	var out := {}
	for k in DEFAULTS:
		out[k] = c.get_value("settings", k, DEFAULTS[k])
	return out


func _ready() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	cfg.load(PATH)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.1, 0.1, 0.95)
	sb.border_color = Color(0.95, 0.82, 0.3)
	sb.set_border_width_all(3)
	sb.set_content_margin_all(20)
	add_theme_stylebox_override("panel", sb)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 10)
	_box.custom_minimum_size = Vector2(420, 0)
	add_child(_box)
	var title := Label.new()
	title.text = "PAUSA"
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", Color(0.95, 0.82, 0.3))
	_box.add_child(title)
	_button("Back to driving", func(): close())
	_toggle("Pixel look", "pixel")
	_toggle("Tilt steering (phone)", "tilt")
	_slider("Volume", "master")
	_slider("Engine", "engine")
	_slider("Radio", "radio")
	_button("Tow me back to Spilimbergo", func(): action.emit("home"); close())
	_reset_btn = _button("Start over (forget found parts)", _reset_pressed)
	_reset_btn.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
	if not OS.has_feature("mobile"):
		_button("Quit", func(): action.emit("quit"))


func _value(key: String) -> Variant:
	return cfg.get_value("settings", key, DEFAULTS[key])


func _store(key: String, v: Variant) -> void:
	cfg.set_value("settings", key, v)
	cfg.save(PATH)
	setting_changed.emit(key, v)


func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 52)
	b.add_theme_font_size_override("font_size", 19)
	b.pressed.connect(cb)
	_box.add_child(b)
	return b


func _toggle(text: String, key: String) -> void:
	var c := CheckButton.new()
	c.text = text
	c.button_pressed = bool(_value(key))
	c.custom_minimum_size = Vector2(0, 46)
	c.add_theme_font_size_override("font_size", 18)
	c.toggled.connect(func(on): _store(key, on))
	_box.add_child(c)


func _slider(text: String, key: String) -> void:
	var h := HBoxContainer.new()
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(110, 0)
	l.add_theme_font_size_override("font_size", 18)
	h.add_child(l)
	var s := HSlider.new()
	s.min_value = 0.0
	s.max_value = 1.0
	s.step = 0.05
	s.value = float(_value(key))
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size = Vector2(0, 40)
	s.value_changed.connect(func(v): _store(key, v))
	h.add_child(s)
	_box.add_child(h)


func _reset_pressed() -> void:
	if not _confirm_reset:
		_confirm_reset = true
		_reset_btn.text = "Sure? Tap again to start over"
		return
	_confirm_reset = false
	_reset_btn.text = "Start over (forget found parts)"
	action.emit("reset_save")
	close()


func _unhandled_input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed("ui_cancel") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_START)):
		close()
		get_viewport().set_input_as_handled()


func open() -> void:
	visible = true
	_confirm_reset = false
	_reset_btn.text = "Start over (forget found parts)"
	get_tree().paused = true
	reset_size()
	position = (get_viewport_rect().size - size) * 0.5
	(_box.get_child(1) as Button).grab_focus()


func close() -> void:
	visible = false
	get_tree().paused = false


func toggle() -> void:
	if visible:
		close()
	else:
		open()

## Multi-touch on-screen controls, drawn procedurally (no assets needed).
##  Left half  : floating horizontal steering stick (put your thumb anywhere)
##               or device-tilt steering (toggle "TILT").
##  Right side : GAS, BRAKE, DRIFT, BOOST. Fingers can slide between buttons.
class_name TouchControls
extends Control

var throttle: float = 0.0
var brake: float = 0.0
var steer: float = 0.0
var drift: bool = false
var boost: bool = false
var tilt_steering: bool = false

const STICK_RANGE := 110.0
const TILT_FULL_LOCK := 0.45   # fraction of g for full steering lock

var _reset_requested := false
var _touches := {}             # index -> {role, origin, pos}
var _buttons := {}             # role -> {center, radius, label, color}
var _tilt_neutral := 0.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = DisplayServer.is_touchscreen_available() or OS.has_feature("mobile")
	resized.connect(_layout)
	_layout()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_touch"):
		visible = not visible
		# lets you test the touch UI with a mouse on desktop
		Input.emulate_touch_from_mouse = visible and not DisplayServer.is_touchscreen_available()
		_release_all()


func consume_reset() -> bool:
	var r := _reset_requested
	_reset_requested = false
	return r


func _layout() -> void:
	var s := size
	var u := minf(s.x, s.y) / 720.0
	var r_big := 95.0 * u
	var r_mid := 72.0 * u
	var r_small := 38.0 * u
	var m := 40.0 * u
	var gas := Vector2(s.x - m - r_big, s.y - m - r_big)
	_buttons = {
		"gas": {"c": gas, "r": r_big, "label": "GAS", "col": Color(0.2, 0.85, 0.35)},
		"brake": {"c": gas + Vector2(-r_big - r_mid - 30.0 * u, 25.0 * u), "r": r_mid, "label": "BRAKE", "col": Color(0.9, 0.3, 0.25)},
		"drift": {"c": gas + Vector2(-r_big - r_mid - 30.0 * u, -r_mid - r_big - 10.0 * u), "r": r_mid, "label": "DRIFT", "col": Color(0.95, 0.75, 0.2)},
		"boost": {"c": gas + Vector2(0, -r_big - r_mid - 25.0 * u), "r": r_mid, "label": "BOOST", "col": Color(0.3, 0.6, 1.0)},
		"reset": {"c": Vector2(s.x - m - r_small, m + r_small + 40.0 * u), "r": r_small, "label": "RESET", "col": Color(0.7, 0.7, 0.7)},
		"tilt": {"c": Vector2(s.x - m * 2.0 - r_small * 3.0, m + r_small + 40.0 * u), "r": r_small, "label": "TILT", "col": Color(0.7, 0.7, 0.7)},
	}
	queue_redraw()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventScreenTouch:
		var e := make_input_local(event) as InputEventScreenTouch
		if e.pressed:
			var role := _role_at(e.position)
			if role == "":
				role = "steer" if e.position.x < size.x * 0.5 else ""
			if role == "reset":
				_reset_requested = true
			elif role == "tilt":
				tilt_steering = not tilt_steering
				_tilt_neutral = 0.0
			elif role != "":
				_touches[e.index] = {"role": role, "origin": e.position, "pos": e.position}
		else:
			_touches.erase(e.index)
		_recompute()
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var d := make_input_local(event) as InputEventScreenDrag
		if _touches.has(d.index):
			var t: Dictionary = _touches[d.index]
			t.pos = d.position
			if t.role != "steer":
				# slide between pedal buttons without lifting the finger
				var r := _role_at(d.position)
				if r in ["gas", "brake", "drift", "boost"]:
					t.role = r
			_recompute()
			get_viewport().set_input_as_handled()


func _process(_dt: float) -> void:
	if visible and tilt_steering:
		var g := Input.get_gravity()
		# Landscape: tilting the device like a steering wheel moves gravity along
		# the device's (portrait-native) Y axis. Sign may need flipping per device.
		var raw := g.y / 9.81
		steer = clampf((raw - _tilt_neutral) / TILT_FULL_LOCK, -1.0, 1.0)
		queue_redraw()


func _role_at(p: Vector2) -> String:
	for role in _buttons:
		var b: Dictionary = _buttons[role]
		if p.distance_to(b.c) <= b.r * 1.15:
			return role
	return ""


func _recompute() -> void:
	throttle = 0.0
	brake = 0.0
	drift = false
	boost = false
	if not tilt_steering:
		steer = 0.0
	for idx in _touches:
		var t: Dictionary = _touches[idx]
		match t.role:
			"gas": throttle = 1.0
			"brake": brake = 1.0
			"drift": drift = true
			"boost": boost = true
			"steer":
				if not tilt_steering:
					var dx: float = t.pos.x - t.origin.x
					steer = clampf(dx / STICK_RANGE, -1.0, 1.0)
	queue_redraw()


func _release_all() -> void:
	_touches.clear()
	_recompute()


func _draw() -> void:
	var font := get_theme_default_font()
	for role in _buttons:
		var b: Dictionary = _buttons[role]
		var pressed := false
		for idx in _touches:
			if _touches[idx].role == role:
				pressed = true
		if role == "tilt" and tilt_steering:
			pressed = true
		var col: Color = b.col
		draw_circle(b.c, b.r, Color(col, 0.45 if pressed else 0.18))
		draw_arc(b.c, b.r, 0.0, TAU, 48, Color(col, 0.9), 3.0, true)
		var fs := int(b.r * 0.32)
		var tw := font.get_string_size(b.label, HORIZONTAL_ALIGNMENT_CENTER, -1, fs).x
		draw_string(font, b.c + Vector2(-tw * 0.5, fs * 0.35), b.label, HORIZONTAL_ALIGNMENT_CENTER, -1, fs, Color(1, 1, 1, 0.9))
	# steering stick
	for idx in _touches:
		var t: Dictionary = _touches[idx]
		if t.role == "steer" and not tilt_steering:
			draw_line(t.origin - Vector2(STICK_RANGE, 0), t.origin + Vector2(STICK_RANGE, 0), Color(1, 1, 1, 0.35), 6.0, true)
			draw_circle(t.origin + Vector2(steer * STICK_RANGE, 0), 34.0, Color(1, 1, 1, 0.55))
	if tilt_steering:
		var c := Vector2(size.x * 0.25, size.y - 80.0)
		draw_line(c - Vector2(STICK_RANGE, 0), c + Vector2(STICK_RANGE, 0), Color(1, 1, 1, 0.35), 6.0, true)
		draw_circle(c + Vector2(steer * STICK_RANGE, 0), 22.0, Color(0.3, 0.6, 1.0, 0.8))
	elif _touches.is_empty():
		var hint := "drag here to steer"
		draw_string(font, Vector2(size.x * 0.22, size.y * 0.55), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color(1, 1, 1, 0.35))

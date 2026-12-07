## Multi-touch on-screen controls, drawn procedurally (no assets needed).
##  Left half  : floating horizontal steering stick (put your thumb anywhere)
##               or device-tilt steering (toggle "TILT").
##  Right side : GAS, BRAKE, HANDBRAKE. Fingers can slide between them.
##  Top right  : one-shot buttons (FLAG, RADIO, LIGHTS, TILT, RESET).
class_name TouchControls
extends Control

var throttle: float = 0.0
var brake: float = 0.0
var steer: float = 0.0
var drift: bool = false
var boost: bool = false
var tilt_steering: bool = false
var fly: bool = false
## The FLY button only shows with the floating stone fitted.
var show_fly := false:
	set(v):
		show_fly = v
		queue_redraw()

const STICK_RANGE := 110.0
const TILT_FULL_LOCK := 0.45   # fraction of g for full steering lock
const HOLD_ROLES := ["gas", "brake", "drift", "fly"]
const TAP_ROLES := ["flag", "radio", "lights", "tilt", "reset", "map", "cam", "menu"]
## While the free camera flies, only the top buttons react (drags go to the camera).
var buttons_only := false

var _taps := {}                # role -> pending tap
var _orbit_delta := Vector2.ZERO
var _touches := {}             # index -> {role, origin, pos}
var _buttons := {}             # role -> {c, r, label, col}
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


## Camera orbit drag accumulated since last call (pixels).
func consume_orbit() -> Vector2:
	var d := _orbit_delta
	_orbit_delta = Vector2.ZERO
	return d


## True once per tap of a one-shot button.
func consume(role: String) -> bool:
	var r: bool = _taps.get(role, false)
	_taps[role] = false
	return r


func consume_reset() -> bool:
	return consume("reset")


func _layout() -> void:
	var s := size
	var u := minf(s.x, s.y) / 720.0
	var r_big := 95.0 * u
	var r_mid := 72.0 * u
	var r_small := 34.0 * u
	var m := 40.0 * u
	var gas := Vector2(s.x - m - r_big, s.y - m - r_big)
	_buttons = {
		"gas": {"c": gas, "r": r_big, "label": "GAS", "col": Color(0.2, 0.85, 0.35)},
		"brake": {"c": gas + Vector2(-r_big - r_mid - 30.0 * u, 25.0 * u), "r": r_mid, "label": "BRAKE", "col": Color(0.9, 0.3, 0.25)},
		"drift": {"c": gas + Vector2(-r_big * 0.4, -r_big - r_mid - 20.0 * u), "r": r_mid * 0.85, "label": "H-BRAKE", "col": Color(0.95, 0.75, 0.2)},
		"fly": {"c": gas + Vector2(-r_big * 0.4, -r_big - r_mid * 2.75 - 40.0 * u), "r": r_mid * 0.85, "label": "FLY", "col": Color(0.6, 0.85, 1.0)},
	}
	var labels := {"flag": "FLAG", "radio": "RADIO", "lights": "LIGHTS", "tilt": "TILT", "reset": "RESET", "map": "MAP", "cam": "CAM", "menu": "MENU"}
	var x := s.x - m - r_small
	for role in ["reset", "tilt", "lights", "radio", "flag", "map", "cam", "menu"]:
		_buttons[role] = {"c": Vector2(x, m + r_small), "r": r_small, "label": labels[role], "col": Color(0.75, 0.75, 0.75)}
		x -= r_small * 2.0 + 14.0 * u
	queue_redraw()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventScreenTouch:
		var e := make_input_local(event) as InputEventScreenTouch
		if e.pressed:
			var role := _role_at(e.position)
			if buttons_only and not role in TAP_ROLES:
				return
			if role == "":
				# left half steers; free space on the right orbits the camera
				role = "steer" if e.position.x < size.x * 0.5 else "orbit"
			if role == "tilt":
				tilt_steering = not tilt_steering
				_tilt_neutral = 0.0
			elif role in TAP_ROLES:
				_taps[role] = true
			elif role != "":
				_touches[e.index] = {"role": role, "origin": e.position, "pos": e.position}
			if role != "":
				get_viewport().set_input_as_handled()
		else:
			if _touches.has(e.index):
				get_viewport().set_input_as_handled()
			_touches.erase(e.index)
		_recompute()
	elif event is InputEventScreenDrag:
		var d := make_input_local(event) as InputEventScreenDrag
		if _touches.has(d.index):
			var t: Dictionary = _touches[d.index]
			if t.role == "orbit":
				_orbit_delta += d.position - t.pos
			t.pos = d.position
			if t.role != "steer" and t.role != "orbit":
				# slide between pedal buttons without lifting the finger
				var r := _role_at(d.position)
				if r in HOLD_ROLES:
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
		if role == "fly" and not show_fly:
			continue
		var b: Dictionary = _buttons[role]
		if p.distance_to(b.c) <= b.r * 1.15:
			return role
	return ""


func _recompute() -> void:
	throttle = 0.0
	brake = 0.0
	drift = false
	fly = false
	if not tilt_steering:
		steer = 0.0
	for idx in _touches:
		var t: Dictionary = _touches[idx]
		match t.role:
			"gas": throttle = 1.0
			"brake": brake = 1.0
			"drift": drift = true
			"fly": fly = true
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
		if buttons_only and not role in TAP_ROLES:
			continue
		if role == "fly" and not show_fly:
			continue
		var b: Dictionary = _buttons[role]
		var pressed := false
		for idx in _touches:
			if _touches[idx].role == role:
				pressed = true
		if role == "tilt" and tilt_steering:
			pressed = true
		var col: Color = b.col
		draw_circle(b.c, b.r, Color(col, 0.45 if pressed else 0.16))
		draw_arc(b.c, b.r, 0.0, TAU, 48, Color(col, 0.85), 2.5, true)
		var fs := int(b.r * (0.3 if b.r > 50 else 0.36))
		var tw := font.get_string_size(b.label, HORIZONTAL_ALIGNMENT_CENTER, -1, fs).x
		draw_string(font, b.c + Vector2(-tw * 0.5, fs * 0.35), b.label, HORIZONTAL_ALIGNMENT_CENTER, -1, fs, Color(1, 1, 1, 0.9))
	for idx in _touches:
		var t: Dictionary = _touches[idx]
		if t.role == "steer" and not tilt_steering:
			draw_line(t.origin - Vector2(STICK_RANGE, 0), t.origin + Vector2(STICK_RANGE, 0), Color(1, 1, 1, 0.35), 6.0, true)
			draw_circle(t.origin + Vector2(steer * STICK_RANGE, 0), 34.0, Color(1, 1, 1, 0.55))
	if tilt_steering:
		var c := Vector2(size.x * 0.25, size.y - 80.0)
		draw_line(c - Vector2(STICK_RANGE, 0), c + Vector2(STICK_RANGE, 0), Color(1, 1, 1, 0.35), 6.0, true)
		draw_circle(c + Vector2(steer * STICK_RANGE, 0), 22.0, Color(0.3, 0.6, 1.0, 0.8))
	elif _touches.is_empty() and not buttons_only:
		draw_string(font, Vector2(size.x * 0.06, size.y * 0.62), "drag here to steer", HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color(1, 1, 1, 0.35))

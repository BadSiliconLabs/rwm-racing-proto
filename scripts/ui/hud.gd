## Speedometer, boost meter, drift-charge indicator, debug telemetry (F1).
class_name HUD
extends Control

@export var vehicle: ArcadeVehicle
@export var engine_audio: EngineAudio

var _speed: Label
var _gear: Label
var _drift: Label
var _debug: Label
var _help: Label
var _boost_bg: ColorRect
var _boost_fill: ColorRect
var _show_debug := false

const LEVEL_COLORS := [Color(1, 1, 1), Color(0.3, 0.7, 1.0), Color(1.0, 0.55, 0.1), Color(0.85, 0.3, 1.0)]


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_speed = _label(64, Vector2(24, 0), Control.PRESET_BOTTOM_LEFT)
	_gear = _label(22, Vector2(28, 0), Control.PRESET_BOTTOM_LEFT)
	_drift = _label(30, Vector2(0, 90), Control.PRESET_CENTER_TOP)
	_debug = _label(16, Vector2(16, 16), Control.PRESET_TOP_LEFT)
	_help = _label(15, Vector2(16, 16), Control.PRESET_TOP_LEFT)
	_help.text = "W/S or ↑/↓ gas/brake   A/D steer   SPACE drift   SHIFT boost   R reset   C camera   F1 debug   F2 touch UI\nGamepad: RT/LT gas/brake, stick steer, RB/B drift, LB/Y boost"
	_help.modulate = Color(1, 1, 1, 0.75)
	_boost_bg = ColorRect.new()
	_boost_bg.color = Color(0, 0, 0, 0.45)
	add_child(_boost_bg)
	_boost_fill = ColorRect.new()
	_boost_fill.color = Color(0.3, 0.6, 1.0)
	add_child(_boost_fill)
	if OS.has_feature("mobile"):
		_help.visible = false


func _label(sz: int, offset: Vector2, preset: int) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", sz)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	l.add_theme_constant_override("outline_size", 6)
	l.set_anchors_preset(preset)
	l.position += offset
	add_child(l)
	return l


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_debug"):
		_show_debug = not _show_debug


func _process(_dt: float) -> void:
	if vehicle == null:
		return
	var s := size
	_speed.text = "%d km/h" % int(vehicle.get_speed_kmh())
	_speed.position = Vector2(28, s.y - 130)
	_gear.position = Vector2(32, s.y - 52)
	_gear.text = "GEAR %d" % engine_audio.gear if engine_audio else ""
	if vehicle.forward_speed < -0.5:
		_gear.text = "GEAR R"
	var bw := 260.0
	_boost_bg.position = Vector2(28, s.y - 160)
	_boost_bg.size = Vector2(bw, 14)
	_boost_fill.position = _boost_bg.position + Vector2(2, 2)
	_boost_fill.size = Vector2((bw - 4) * vehicle.boost_amount, 10)
	_boost_fill.color = Color(0.5, 0.85, 1.0) if vehicle.boost_active else Color(0.3, 0.6, 1.0)

	if vehicle.is_drifting():
		var lvl := vehicle.get_drift_level()
		_drift.text = ["DRIFT", "DRIFT ●", "DRIFT ●●", "DRIFT ●●●"][lvl]
		_drift.modulate = LEVEL_COLORS[lvl]
		_drift.position = Vector2(s.x * 0.5 - 70, 90)
	elif vehicle.boost_timer > 0.0:
		_drift.text = "TURBO!"
		_drift.position = Vector2(s.x * 0.5 - 60, 90)
	else:
		_drift.text = ""

	var touch_ui := get_node_or_null("../TouchControls") as Control
	_help.visible = not _show_debug and not OS.has_feature("mobile") and not (touch_ui and touch_ui.visible)
	_debug.visible = _show_debug
	if _show_debug:
		_debug.text = "FPS %d  tick %d\nfwd %.1f m/s  lat %.1f m/s\ngrounded %d/4  air %.2fs\nsteer in %.2f  smoothed %.2f\ndrift dir %d  charge %.2f  grip %.1f\nboost %.2f  timer %.2f\ninput bytes %s" % [
			Engine.get_frames_per_second(), vehicle.tick, vehicle.forward_speed, vehicle.lateral_speed,
			vehicle.grounded_count, vehicle.airborne_time, vehicle.input.steer, vehicle.steer_smoothed,
			vehicle.drift_dir, vehicle.drift_charge, vehicle.grip_current, vehicle.boost_amount,
			vehicle.boost_timer, vehicle.input.to_bytes().hex_encode()]

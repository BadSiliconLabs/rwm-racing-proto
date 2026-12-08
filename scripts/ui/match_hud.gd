## The match overlay: role and clock at the top, big messages in the middle,
## a line about the zone, and a dark veil over the hunters during the head start.
class_name MatchHud
extends Control

var rules: MatchRules
var _top: Label
var _big: Label
var _small: Label
var _veil: ColorRect
var _veil_text: Label
var _big_t := 0.0
var _small_t := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_veil = ColorRect.new()
	_veil.color = Color(0.02, 0.02, 0.04, 0.88)
	_veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_veil.visible = false
	add_child(_veil)
	_veil_text = _label(40, Color(0.95, 0.82, 0.3))
	_veil_text.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_veil.add_child(_veil_text)
	_top = _label(24, Color.WHITE)
	_top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_top.offset_top = 8
	_top.offset_bottom = 48
	add_child(_top)
	_big = _label(46, Color(0.95, 0.82, 0.3))
	_big.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_big.offset_bottom = -120
	add_child(_big)
	_small = _label(20, Color(1, 1, 1, 0.9))
	_small.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_small.offset_top = -170
	_small.offset_bottom = -130
	add_child(_small)


func _label(size: int, col: Color) -> Label:
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("outline_size", 8)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func show_message(text: String, secs: float, big: bool) -> void:
	if big:
		_big.text = text
		_big_t = secs
	else:
		_small.text = text
		_small_t = secs


func _process(dt: float) -> void:
	if rules == null:
		return
	_big_t -= dt
	_small_t -= dt
	_big.modulate.a = clampf(_big_t, 0.0, 1.0)
	_small.modulate.a = clampf(_small_t, 0.0, 1.0)
	var role := rules.my_role()
	var m := int(rules.t_left) / 60
	var s := int(rules.t_left) % 60
	var clock := "%d:%02d" % [m, s]
	var left := rules.hiders().size()
	match rules.phase:
		MatchRules.Phase.LOADING:
			_top.text = "Waiting for everyone to load the map…"
		MatchRules.Phase.HEADSTART:
			_top.text = "%s   ·   head start %s" % ["HUNTER" if role == "hunter" else "HIDER", clock]
		MatchRules.Phase.HUNT:
			_top.text = "%s   ·   %s   ·   %d hider%s left" % ["HUNTER" if role == "hunter" else "HIDER", clock, left, "" if left == 1 else "s"]
		MatchRules.Phase.ENDED:
			_top.text = "Back to the lobby in a moment"
	_top.add_theme_color_override("font_color", Color(1.0, 0.45, 0.35) if role == "hunter" else Color(0.55, 1.0, 0.6))
	var hold := rules.phase == MatchRules.Phase.HEADSTART and role == "hunter"
	_veil.visible = hold
	if hold:
		_veil_text.text = "The hiders are getting away…\n%s" % clock

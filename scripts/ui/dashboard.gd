## Orsetto's dashboard as the HUD: speedometer, fuel and temperature needles,
## odometer, warning lamps and a green LCD shared by the radio, services and
## the stopwatch. Drawn procedurally; scales with the screen for phones.
class_name Dashboard
extends Control

var vehicle: ArcadeVehicle
var radio: CarRadio
var runs: RunManager
var time_weather: TimeWeather
var show_debug := false

var _lcd_override := ""
var _lcd_timer := 0.0
var _scroll := 0.0
var _speed_needle := 0.0
var _fuel_needle := 1.0
var _temp_needle := 0.0
var _blink := 0.0

const PANEL := Color(0.09, 0.09, 0.1, 0.92)
const RIM := Color(0.22, 0.22, 0.24)
const DIAL := Color(0.05, 0.05, 0.06)
const INK := Color(0.92, 0.92, 0.88)
const NEEDLE := Color(1.0, 0.45, 0.15)
const LCD_BG := Color(0.24, 0.32, 0.14)
const LCD_INK := Color(0.08, 0.12, 0.04)


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_debug"):
		show_debug = not show_debug


## Show a message on the LCD for a while (services, stopwatch results...).
func lcd_message(text: String, seconds := 3.0) -> void:
	_lcd_override = text
	_lcd_timer = seconds


func _process(dt: float) -> void:
	if vehicle == null:
		return
	_lcd_timer = maxf(0.0, _lcd_timer - dt)
	_scroll += dt
	_blink += dt
	var k := 1.0 - exp(-8.0 * dt)
	_speed_needle = lerpf(_speed_needle, vehicle.get_speed_kmh(), k)
	_fuel_needle = lerpf(_fuel_needle, vehicle.condition.fuel / vehicle.tuning.fuel_capacity, 1.0 - exp(-2.0 * dt))
	_temp_needle = lerpf(_temp_needle, clampf((vehicle.condition.engine_temp - 40.0) / 90.0, 0.0, 1.0), 1.0 - exp(-2.0 * dt))
	queue_redraw()


func _draw() -> void:
	if vehicle == null:
		return
	var u := minf(size.x / 1280.0, size.y / 720.0) * 0.78
	u = maxf(u, 0.5)
	var w := 560.0 * u
	var h := 150.0 * u
	var o := Vector2((size.x - w) * 0.5, size.y - h - 8.0 * u)
	var font := get_theme_default_font()
	# panel
	draw_rect(Rect2(o, Vector2(w, h)), PANEL)
	draw_rect(Rect2(o, Vector2(w, h)), RIM, false, 3.0 * u)

	# --- speedometer (0..140 km/h) ---
	var sc := o + Vector2(95.0 * u, 92.0 * u)
	var sr := 70.0 * u
	_dial(sc, sr, 0.0, 140.0, 20.0, _speed_needle, font, u)
	draw_string(font, sc + Vector2(-16 * u, 30 * u), "km/h", HORIZONTAL_ALIGNMENT_LEFT, -1, int(11 * u), Color(INK, 0.7))

	# --- fuel & temperature (small dials on the right) ---
	var fc := o + Vector2(w - 122.0 * u, 75.0 * u)
	_small_gauge(fc, 34.0 * u, _fuel_needle, "E", "F", "FUEL", font, u, vehicle.condition.fuel < 3.0)
	var tc := o + Vector2(w - 45.0 * u, 75.0 * u)
	_small_gauge(tc, 34.0 * u, _temp_needle, "C", "H", "TEMP", font, u, vehicle.condition.is_overheating())

	# --- odometer ---
	var odo := "%06.1f" % vehicle.condition.odometer
	var orect := Rect2(o + Vector2(190 * u, 18 * u), Vector2(110 * u, 24 * u))
	draw_rect(orect, DIAL)
	draw_string(font, orect.position + Vector2(8 * u, 18 * u), odo.replace(".", " "), HORIZONTAL_ALIGNMENT_LEFT, -1, int(17 * u), INK)
	draw_string(font, orect.position + Vector2(orect.size.x + 6 * u, 18 * u), "km", HORIZONTAL_ALIGNMENT_LEFT, -1, int(11 * u), Color(INK, 0.6))

	# --- clock ---
	if time_weather:
		draw_string(font, o + Vector2(w - 110 * u, 30 * u), time_weather.time_string(), HORIZONTAL_ALIGNMENT_LEFT, -1, int(16 * u), Color(INK, 0.85))

	# --- warning lamps ---
	var lamps := [
		["FUEL", Color(1.0, 0.65, 0.1), vehicle.condition.fuel < 3.0],
		["TEMP", Color(1.0, 0.2, 0.15), vehicle.condition.is_overheating()],
		["ENG", Color(1.0, 0.65, 0.1), vehicle.limp or vehicle.condition.part("engine") < 0.5],
		["LGT", Color(0.3, 0.9, 0.4), vehicle.lights_on],
		["H2O", Color(0.3, 0.6, 1.0), vehicle.water_depth > 0.3],
	]
	var lx := o.x + 190 * u
	for l in lamps:
		var on: bool = l[2]
		var col: Color = l[1]
		var blink_off: bool = on and l[0] in ["FUEL", "TEMP"] and fmod(_blink, 1.0) > 0.6
		var c := col if on and not blink_off else Color(col, 0.12)
		var r := Rect2(Vector2(lx, o.y + 52 * u), Vector2(38 * u, 18 * u))
		draw_rect(r, Color(0, 0, 0, 0.5))
		var tw := font.get_string_size(l[0], HORIZONTAL_ALIGNMENT_LEFT, -1, int(11 * u)).x
		draw_string(font, r.position + Vector2((r.size.x - tw) * 0.5, 14 * u), l[0], HORIZONTAL_ALIGNMENT_LEFT, -1, int(11 * u), c)
		lx += 42 * u

	# --- LCD: stopwatch > service message > radio ---
	var lcd := Rect2(o + Vector2(190 * u, 80 * u), Vector2(w - 360 * u, 56 * u))
	draw_rect(lcd, LCD_BG)
	draw_rect(lcd, Color(0, 0, 0, 0.6), false, 2.0 * u)
	var line1 := ""
	var line2 := ""
	if runs and runs.is_running():
		line1 = "CHRONO  " + RunManager.format_time(runs.elapsed())
		line2 = ("BEST " + RunManager.format_time(runs.best_time())) if runs.best_time() > 0.0 else "NO BEST YET"
	elif _lcd_timer > 0.0:
		var parts := _lcd_override.split("\n")
		line1 = parts[0]
		line2 = parts[1] if parts.size() > 1 else ""
	elif radio:
		line1 = radio.display_name()
		line2 = _scrolling(radio.text, 26)
	draw_string(font, lcd.position + Vector2(8 * u, 21 * u), line1, HORIZONTAL_ALIGNMENT_LEFT, lcd.size.x - 12 * u, int(15 * u), LCD_INK)
	draw_string(font, lcd.position + Vector2(8 * u, 43 * u), line2, HORIZONTAL_ALIGNMENT_LEFT, lcd.size.x - 12 * u, int(14 * u), LCD_INK)

	if show_debug:
		_draw_debug(font)


func _scrolling(t: String, chars: int) -> String:
	if t.length() <= chars:
		return t
	var padded := t + "     "
	var start := int(_scroll * 5.0) % padded.length()
	return (padded + padded).substr(start, chars)


func _dial(c: Vector2, r: float, vmin: float, vmax: float, step: float, value: float, font: Font, u: float) -> void:
	draw_circle(c, r, DIAL)
	draw_arc(c, r, 0.0, TAU, 40, RIM, 2.0 * u, true)
	var a0 := deg_to_rad(140.0)
	var a1 := deg_to_rad(400.0)
	var v := vmin
	while v <= vmax + 0.01:
		var a := lerpf(a0, a1, (v - vmin) / (vmax - vmin))
		var dir := Vector2(cos(a), sin(a))
		draw_line(c + dir * r * 0.8, c + dir * r * 0.95, INK, 2.0 * u)
		var label := str(int(v))
		var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, int(10 * u)).x
		draw_string(font, c + dir * r * 0.62 + Vector2(-tw * 0.5, 4 * u), label, HORIZONTAL_ALIGNMENT_LEFT, -1, int(10 * u), Color(INK, 0.8))
		v += step
	var na := lerpf(a0, a1, clampf((value - vmin) / (vmax - vmin), 0.0, 1.05))
	draw_line(c, c + Vector2(cos(na), sin(na)) * r * 0.88, NEEDLE, 3.0 * u, true)
	draw_circle(c, 5.0 * u, RIM)


func _small_gauge(c: Vector2, r: float, frac: float, lo: String, hi: String, title: String, font: Font, u: float, warn: bool) -> void:
	draw_circle(c, r, DIAL)
	draw_arc(c, r, 0.0, TAU, 32, RIM, 2.0 * u, true)
	var a0 := deg_to_rad(200.0)
	var a1 := deg_to_rad(340.0)
	draw_arc(c, r * 0.8, a0, a1, 16, Color(INK, 0.5), 2.0 * u, true)
	draw_string(font, c + Vector2(cos(a0), sin(a0)) * r * 0.75 + Vector2(-4 * u, 14 * u), lo, HORIZONTAL_ALIGNMENT_LEFT, -1, int(10 * u), INK)
	draw_string(font, c + Vector2(cos(a1), sin(a1)) * r * 0.75 + Vector2(-4 * u, 14 * u), hi, HORIZONTAL_ALIGNMENT_LEFT, -1, int(10 * u), INK)
	var na := lerpf(a0, a1, clampf(frac, 0.0, 1.0))
	draw_line(c, c + Vector2(cos(na), sin(na)) * r * 0.85, NEEDLE if not warn else Color(1, 0.2, 0.15), 2.5 * u, true)
	var tw := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, int(9 * u)).x
	draw_string(font, c + Vector2(-tw * 0.5, r * 0.62), title, HORIZONTAL_ALIGNMENT_LEFT, -1, int(9 * u), Color(INK, 0.7))


func _draw_debug(font: Font) -> void:
	var v := vehicle
	var lines := [
		"FPS %d   tick %d" % [Engine.get_frames_per_second(), v.tick],
		"pos %s" % str(v.global_position.snapped(Vector3(0.1, 0.1, 0.1))),
		"surface %s  rough %.2f  water %.2f m" % [Surfaces.NAMES[v.current_surface], v.surface_rough, v.water_depth],
		"fwd %.1f  lat %.1f m/s  grounded %d" % [v.forward_speed, v.lateral_speed, v.grounded_count],
		"fuel %.1f l  temp %.0f°C  limp %s  flooded %s" % [v.condition.fuel, v.condition.engine_temp, v.limp, v.condition.flooded],
		"parts %s" % str(v.condition.parts),
		"loadout %s" % str(v.loadout.fitted),
	]
	if time_weather:
		lines.append("time %s  day %d  fog %.2f  wind %.2f" % [time_weather.time_string(), time_weather.day, time_weather.fog_amount, time_weather.wind_level])
	var y := 24.0
	for l in lines:
		draw_string_outline(font, Vector2(14, y), l, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 4, Color(0, 0, 0, 0.8))
		draw_string(font, Vector2(14, y), l, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1, 1, 1))
		y += 19.0

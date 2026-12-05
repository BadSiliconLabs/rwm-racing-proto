## Day/night cycle, fog and wind. Owns the sun, moon and environment.
## Fog sits on the plain at dawn; wind gusts vary through the day and feed
## SliceWorld.wind_* so the car simulation can read them.
class_name TimeWeather
extends Node3D

signal hour_changed(hour: int)

@export var day_length_minutes: float = 24.0   ## real minutes for a full day
@export var start_hour: float = 7.0
@export var paused := false

var hours: float = 7.0
var day: int = 1
var fog_amount: float = 0.0     ## 0..1, for the radio and gameplay
var wind_level: float = 1.0     ## 0..~2.5
var world: SliceWorld

var _sun: DirectionalLight3D
var _moon: DirectionalLight3D
var _env: Environment
var _sky: ProceduralSkyMaterial
var _last_hour := -1
var _fog_seed := 0.0
var _wind_seed := 0.0


func _ready() -> void:
	hours = start_hour
	_sun = DirectionalLight3D.new()
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 90.0
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	add_child(_sun)
	_moon = DirectionalLight3D.new()
	_moon.light_color = Color(0.55, 0.65, 0.9)
	_moon.shadow_enabled = false
	add_child(_moon)
	_env = Environment.new()
	_sky = ProceduralSkyMaterial.new()
	_sky.sun_angle_max = 20.0
	var sky := Sky.new()
	sky.sky_material = _sky
	_env.background_mode = Environment.BG_SKY
	_env.sky = sky
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_env.fog_enabled = true
	_env.fog_sky_affect = 0.85
	var we := WorldEnvironment.new()
	we.environment = _env
	add_child(we)
	_apply()


func is_night() -> bool:
	return hours < 6.2 or hours > 19.6


func time_string() -> String:
	return "%02d:%02d" % [int(hours), int(fmod(hours, 1.0) * 60.0)]


func _process(dt: float) -> void:
	if not paused:
		hours += dt / (day_length_minutes * 60.0) * 24.0
		if hours >= 24.0:
			hours -= 24.0
			day += 1
	_apply()
	var h := int(hours)
	if h != _last_hour:
		_last_hour = h
		hour_changed.emit(h)


func _apply() -> void:
	# --- sun & moon ---
	var sun_angle := (hours - 6.0) / 12.0 * PI        # 0 at 6:00, PI at 18:00
	var elev := sin(sun_angle)
	_sun.rotation = Vector3(-sun_angle, deg_to_rad(-30.0), 0)
	var day_f := clampf(elev * 3.0 + 0.15, 0.0, 1.0)
	var golden := clampf(1.0 - absf(elev) * 4.0, 0.0, 1.0) * day_f
	_sun.light_energy = 1.15 * day_f
	_sun.light_color = Color(1.0, 0.96, 0.9).lerp(Color(1.0, 0.62, 0.35), golden)
	_sun.visible = day_f > 0.01
	_moon.rotation = Vector3(-(sun_angle + PI), deg_to_rad(40.0), 0)
	_moon.light_energy = 0.32 * (1.0 - day_f)
	_moon.visible = day_f < 0.99

	# --- sky colours ---
	var night_top := Color(0.03, 0.05, 0.12)
	var night_hor := Color(0.1, 0.13, 0.2)
	var day_top := Color(0.32, 0.5, 0.78)
	var day_hor := Color(0.74, 0.8, 0.86)
	var dusk_hor := Color(0.95, 0.58, 0.36)
	var top := night_top.lerp(day_top, day_f)
	var hor := night_hor.lerp(day_hor, day_f).lerp(dusk_hor, golden * 0.8)
	_sky.sky_top_color = top
	_sky.sky_horizon_color = hor
	_sky.ground_horizon_color = hor
	_sky.ground_bottom_color = hor.darkened(0.4)
	_env.ambient_light_energy = lerpf(0.75, 1.0, day_f)

	# --- fog: thick on the plain around dawn, light haze otherwise, varies by day ---
	var dawn := clampf(1.0 - absf(hours - 7.0) / 2.5, 0.0, 1.0)
	var from_late := fposmod(hours - 23.0 + 12.0, 24.0) - 12.0     # hours from 23:00, -12..12
	var night_mist := clampf(1.0 - absf(from_late) / 3.0, 0.0, 1.0) * 0.3
	var day_variation := 0.5 + 0.5 * sin(float(day) * 2.1 + 0.6)
	fog_amount = clampf(dawn * (0.35 + 0.65 * day_variation) + night_mist, 0.0, 1.0)
	_env.fog_density = lerpf(0.0011, 0.022, fog_amount * fog_amount)
	_env.fog_light_color = hor.lerp(Color(0.8, 0.82, 0.84) * lerpf(0.15, 1.0, day_f), 0.5)
	_env.fog_light_energy = lerpf(0.3, 1.0, day_f)

	# --- wind: calmer at night, gusty afternoons, some windy days ---
	var afternoon := clampf(1.0 - absf(hours - 15.0) / 6.0, 0.0, 1.0)
	var windy_day := 0.6 + 0.8 * clampf(sin(float(day) * 1.3 + 2.0), 0.0, 1.0)
	wind_level = (0.3 + 0.9 * afternoon) * windy_day
	if world:
		world.wind_strength = wind_level
		var a := deg_to_rad(40.0) + sin(float(day) * 0.7) * 0.6   # mostly from the north-east
		world.wind_dir = Vector3(-sin(a), 0, cos(a)).normalized()
		# shader global "wind" (project settings): xy = direction on the ground, z = strength
		RenderingServer.global_shader_parameter_set(&"wind", Vector4(world.wind_dir.x, world.wind_dir.z, wind_level, 0.0))

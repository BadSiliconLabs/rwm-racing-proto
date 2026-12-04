## The car radio: the game's only "narrator". Procedural audio (music, muffled
## voices, a numbers station, static) plus a text line the dashboard shows like
## an RDS display. Nothing is explained; fragments only.
class_name CarRadio
extends AudioStreamPlayer

signal station_changed(index: int)

const STATIONS := [
	{"freq": "OFF", "name": "", "kind": "off"},
	{"freq": "88.6", "name": "RADIO TAGLIAMENTO", "kind": "music"},
	{"freq": "93.2", "name": "METEO FVG", "kind": "talk"},
	{"freq": "104.7", "name": "", "kind": "numbers"},
]

const MUSIC_LINES := [
	"Radio Tagliamento, music for the long roads.",
	"Dedicated to everyone driving the gravel tonight.",
	"Still no news from the quarry. Back to the music.",
	"A listener in Vivaro says the stones moved again. Probably the wind.",
	"Next: an old one. Turn it up.",
]
const NUMBERS_LINES := [
	"four. seven. one. one. zero.",
	"... the ground remembers where it was ...",
	"nine. nine. two. four.",
	"... not up. back ...",
	"three. three. eight. one. six.",
	"... it is not finished ...",
	"one. one. one. zero. seven.",
]

@export var vehicle: ArcadeVehicle
var time_weather: TimeWeather
var landmarks: Landmarks
var station := 1
var text := ""
var interference := 0.0     ## 0..1, rises near the monolith and the floating rock

var _playback: AudioStreamGeneratorPlayback
var _rate := 11025.0
var _line_timer := 0.0
var _line_index := 0
var _t := 0.0               # audio time in samples / rate
var _lp := 0.0
var _syll := 0.0
var _numbers_strength := 0.0
var _rng := RandomNumberGenerator.new()
# music
const SCALE := [0, 3, 5, 7, 10, 12, 15]   # minor pentatonic-ish, in semitones
var _note_f := 220.0
var _bass_f := 110.0
var _note_env := 0.0
var _beat_acc := 0.0
var _phase := Vector3.ZERO


func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = _rate
	gen.buffer_length = 0.12
	stream = gen
	volume_db = -9.0
	play()
	_playback = get_stream_playback()
	_rng.seed = 11
	_pick_line()


func next_station() -> void:
	station = (station + 1) % STATIONS.size()
	_line_index = 0
	_pick_line()
	station_changed.emit(station)


func display_name() -> String:
	var s: Dictionary = STATIONS[station]
	if s.kind == "off":
		return "RADIO OFF"
	if s.kind == "numbers":
		return "%s FM" % s.freq
	return "%s %s" % [s.freq, s.name]


func _process(dt: float) -> void:
	if vehicle == null:
		return
	# interference from the strange places
	var p := vehicle.global_position
	var near := INF
	if landmarks:
		near = minf(p.distance_to(landmarks.monolith_pos), p.distance_to(landmarks.floating_rock_pos))
	interference = clampf(1.0 - near / 260.0, 0.0, 1.0)
	_numbers_strength = clampf(1.0 - near / 700.0, 0.0, 1.0)
	_line_timer -= dt
	if _line_timer <= 0.0:
		_pick_line()
	_fill()


func _pick_line() -> void:
	var kind: String = STATIONS[station].kind
	_line_timer = 9.0
	match kind:
		"off":
			text = ""
		"music":
			text = MUSIC_LINES[_line_index % MUSIC_LINES.size()]
			_line_timer = 14.0
		"talk":
			text = _weather_line(_line_index)
		"numbers":
			if _numbers_strength < 0.15:
				text = "· · ·"
			else:
				text = NUMBERS_LINES[_line_index % NUMBERS_LINES.size()]
	_line_index += 1


func _weather_line(i: int) -> String:
	if time_weather == null:
		return "Meteo FVG."
	var tw := time_weather
	match i % 5:
		0:
			return "Meteo FVG. It is %s." % tw.time_string()
		1:
			if tw.fog_amount > 0.5:
				return "Thick fog on the plain. Drive with your lights on."
			if tw.fog_amount > 0.2:
				return "Patches of fog along the rivers this morning."
			return "Good visibility across the plain."
		2:
			if tw.wind_level > 1.3:
				return "Strong gusts from the north-east on the gravel beds. Hold the wheel."
			if tw.wind_level > 0.7:
				return "Moderate wind from the north-east."
			return "Calm air on the plain."
		3:
			return "The petrol station in %s is open. The workshop too." % (landmarks.hamlet_name if landmarks else "town")
		_:
			if tw.is_night():
				return "Night on the plain. Watch for the river crossings."
			return "Water is high in the Tagliamento channels. Cross with care."


func _fill() -> void:
	if _playback == null:
		return
	var frames := _playback.get_frames_available()
	if frames <= 0:
		return
	var kind: String = STATIONS[station].kind
	var buf := PackedVector2Array()
	buf.resize(frames)
	var static_amt := 0.0
	var signal_amt := 1.0
	match kind:
		"off":
			signal_amt = 0.0
		"numbers":
			signal_amt = _numbers_strength
			static_amt = 0.35 * (1.0 - _numbers_strength) + 0.05
		_:
			signal_amt = 1.0 - interference * 0.7
			static_amt = 0.03 + interference * 0.5
	if kind == "off":
		static_amt = 0.0
	var beat_len := _rate * 60.0 / 92.0 / 2.0   # eighth notes at 92 bpm
	for i in frames:
		_t += 1.0
		var s := 0.0
		match kind:
			"music":
				_beat_acc += 1.0
				if _beat_acc >= beat_len:
					_beat_acc = 0.0
					var deg: int = SCALE[_rng.randi() % SCALE.size()]
					_note_f = 220.0 * pow(2.0, deg / 12.0)
					_note_env = 1.0
					if _rng.randf() < 0.25:
						_bass_f = 110.0 * pow(2.0, SCALE[_rng.randi() % 4] / 12.0) * 0.5
				_note_env *= 0.9994
				_phase.x = fmod(_phase.x + _note_f / _rate, 1.0)
				_phase.y = fmod(_phase.y + _bass_f / _rate, 1.0)
				s = sin(_phase.x * TAU) * 0.35 * _note_env + (0.6 if _phase.y < 0.5 else -0.6) * 0.12
			"talk", "numbers":
				# muffled voice: buzz + noise shaped by a syllable rhythm
				var rate := 5.0 if kind == "talk" else 2.2
				_syll = 0.5 + 0.5 * sin(_t / _rate * TAU * rate + sin(_t / _rate * 1.3) * 2.0)
				var gate := 1.0 if _syll > 0.35 else 0.0
				var pitch := 118.0 if kind == "talk" else 92.0
				_phase.z = fmod(_phase.z + pitch / _rate, 1.0)
				var buzz := (_phase.z * 2.0 - 1.0) * 0.5 + _rng.randf_range(-0.3, 0.3)
				_lp = lerpf(_lp, buzz, 0.25)
				s = _lp * gate * _syll * 0.8
				if kind == "numbers" and fmod(_t, _rate * 6.0) < _rate * 0.25:
					_phase.x = fmod(_phase.x + 660.0 / _rate, 1.0)
					s = sin(_phase.x * TAU) * 0.3       # the interval chime
		var noise := _rng.randf_range(-1.0, 1.0)
		var out := s * signal_amt * 0.5 + noise * static_amt * 0.35
		buf[i] = Vector2(out, out)
	_playback.push_buffer(buf)

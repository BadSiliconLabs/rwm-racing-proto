## Procedural engine + tire squeal synth (no audio assets needed).
## Fake gearbox: RPM climbs and drops through gears as speed rises.
## Replace with sampled loops later; the rpm/load/slip values stay useful.
class_name EngineAudio
extends AudioStreamPlayer

@export var vehicle: ArcadeVehicle
@export var idle_rpm := 1100.0
@export var redline_rpm := 7200.0
@export var gear_ratios := PackedFloat32Array([0.0, 0.16, 0.32, 0.5, 0.7, 0.9, 1.25])
@export var engine_volume := 0.35
@export var squeal_volume := 0.12

var rpm := 1100.0
var gear := 1
var _playback: AudioStreamGeneratorPlayback
var _phase := 0.0
var _sub_phase := 0.0
var _squeal_phase := 0.0
var _rate := 22050.0
var _load := 0.0
var _slip := 0.0
var _lp := 0.0


func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = _rate
	gen.buffer_length = 0.08
	stream = gen
	volume_db = -4.0
	play()
	_playback = get_stream_playback()


func _process(dt: float) -> void:
	if vehicle == null or _playback == null:
		return
	var t := vehicle.tuning
	var s := absf(vehicle.forward_speed) / (t.max_speed + t.boost_max_speed_bonus * 0.5)
	# pick gear
	gear = 1
	for i in range(1, gear_ratios.size() - 1):
		if s >= gear_ratios[i]:
			gear = i + 1
	var lo := gear_ratios[gear - 1]
	var hi := gear_ratios[gear]
	var in_gear := clampf((s - lo) / maxf(hi - lo, 0.001), 0.0, 1.0)
	var throttle := vehicle.input.throttle
	var target_rpm := lerpf(idle_rpm + 1200.0 * float(gear > 1), redline_rpm, in_gear)
	if vehicle.grounded_count == 0:
		target_rpm = lerpf(target_rpm, redline_rpm, throttle * 0.8)   # free-rev in the air
	elif s < 0.05:
		target_rpm = lerpf(idle_rpm, redline_rpm * 0.55, throttle)    # revving on the spot
	rpm = lerpf(rpm, target_rpm, 1.0 - exp(-10.0 * dt))
	_load = lerpf(_load, maxf(throttle, 0.3 if vehicle.boost_active else 0.0), 1.0 - exp(-8.0 * dt))
	var slipping := vehicle.grounded_count > 0 and (vehicle.is_drifting() or absf(vehicle.lateral_speed) > 5.0)
	_slip = lerpf(_slip, 1.0 if slipping else 0.0, 1.0 - exp(-12.0 * dt))
	_fill()


func _fill() -> void:
	var frames := _playback.get_frames_available()
	if frames <= 0:
		return
	var f0 := rpm / 60.0 * 2.0           # 4-cyl firing frequency
	var inc := f0 / _rate
	var squeal_inc := (900.0 + 120.0 * sin(Time.get_ticks_msec() * 0.01)) / _rate
	var vol := engine_volume * (0.55 + 0.45 * _load)
	var buf := PackedVector2Array()
	buf.resize(frames)
	for i in frames:
		_phase = fmod(_phase + inc, 1.0)
		_sub_phase = fmod(_sub_phase + inc * 0.5, 1.0)
		var saw := _phase * 2.0 - 1.0
		var pulse := 1.0 if _phase < 0.3 else -0.4
		var sub := sin(_sub_phase * TAU)
		var raw := saw * 0.35 + pulse * 0.25 * _load + sub * 0.4 + randf_range(-1.0, 1.0) * 0.08 * _load
		_lp = lerpf(_lp, raw, 0.35 + 0.4 * _load)       # brighter under load
		var sample := _lp * vol
		if _slip > 0.01:
			_squeal_phase = fmod(_squeal_phase + squeal_inc, 1.0)
			sample += (sin(_squeal_phase * TAU) * 0.5 + randf_range(-1.0, 1.0) * 0.5) * squeal_volume * _slip
		buf[i] = Vector2(sample, sample)
	_playback.push_buffer(buf)

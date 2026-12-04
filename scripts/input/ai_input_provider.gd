## Minimal AI that drives laps around the TestTrack centreline by producing the
## same VehicleInput a player would. Doubles as a stand-in "remote player".
class_name AIInputProvider
extends Node

@export var vehicle: ArcadeVehicle
@export var track: TestTrack
@export var look_ahead := 0.12        ## radians of track angle ahead to aim at
@export var lane_offset := 0.0
@export var target_speed := 30.0

var current := VehicleInput.new()


func _physics_process(_dt: float) -> void:
	if vehicle == null or track == null:
		return
	var p := vehicle.global_position
	var theta := track.theta_at(p)
	var aim := track.lane_point(theta + look_ahead, lane_offset)
	var to_aim := aim - p
	to_aim.y = 0.0
	var fwd := -vehicle.global_basis.z
	fwd.y = 0.0
	var ang := fwd.signed_angle_to(to_aim.normalized(), Vector3.UP)   # +ve = aim is to the left
	current.steer = clampf(-ang * 2.5, -1.0, 1.0)
	var spd := vehicle.forward_speed
	var corner_slow := clampf(1.0 - absf(ang) * 1.5, 0.45, 1.0)
	var want := target_speed * corner_slow
	current.throttle = 1.0 if spd < want else 0.0
	current.brake = 0.6 if spd > want + 6.0 else 0.0
	current.drift = false
	current.boost = vehicle.boost_amount > 0.8 and absf(ang) < 0.05
	current.reset = vehicle.upside_down_time > 1.0
	vehicle.input.copy_from(current)

## One tick of driver intent. The vehicle simulation ONLY reads this – never
## the Input singleton – so the same struct can come from the local player,
## an AI, a replay, or (later) the network.
class_name VehicleInput
extends RefCounted

var throttle: float = 0.0   ## 0..1
var brake: float = 0.0      ## 0..1 (brake / reverse)
var steer: float = 0.0      ## -1 (left) .. 1 (right)
var drift: bool = false     ## handbrake / drift button held
var boost: bool = false     ## boost button held
var reset: bool = false     ## respawn request (edge-triggered by provider)
var lights: bool = false    ## toggle headlights (edge-triggered by provider)
var fly: bool = false       ## hold to rise (only does something with the floating stone fitted)


func copy_from(o: VehicleInput) -> void:
	throttle = o.throttle
	brake = o.brake
	steer = o.steer
	drift = o.drift
	boost = o.boost
	reset = o.reset
	lights = o.lights
	fly = o.fly


func clear() -> void:
	throttle = 0.0
	brake = 0.0
	steer = 0.0
	drift = false
	boost = false
	reset = false
	lights = false
	fly = false


## Compact 4-byte encoding for network transport (quantized analog axes).
func to_bytes() -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(4)
	b[0] = int(round(clampf(throttle, 0.0, 1.0) * 255.0))
	b[1] = int(round(clampf(brake, 0.0, 1.0) * 255.0))
	b[2] = int(round((clampf(steer, -1.0, 1.0) * 0.5 + 0.5) * 255.0))
	b[3] = int(drift) | (int(boost) << 1) | (int(reset) << 2) | (int(lights) << 3) | (int(fly) << 4)
	return b


static func from_bytes(b: PackedByteArray) -> VehicleInput:
	var i := VehicleInput.new()
	if b.size() < 4:
		return i
	i.throttle = b[0] / 255.0
	i.brake = b[1] / 255.0
	i.steer = (b[2] / 255.0 - 0.5) * 2.0
	i.drift = (b[3] & 1) != 0
	i.boost = (b[3] & 2) != 0
	i.reset = (b[3] & 4) != 0
	i.lights = (b[3] & 8) != 0
	i.fly = (b[3] & 16) != 0
	return i

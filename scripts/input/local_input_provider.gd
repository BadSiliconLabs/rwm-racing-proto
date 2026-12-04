## Samples local devices (keyboard, gamepad, touch, tilt) every physics tick and
## writes a VehicleInput into the controlled vehicle.
## In multiplayer, this same VehicleInput is what gets sent to the server.
class_name LocalInputProvider
extends Node

signal input_sampled(tick_input: VehicleInput)

@export var vehicle: ArcadeVehicle
@export var touch_controls: TouchControls

var current := VehicleInput.new()


func _physics_process(_dt: float) -> void:
	if vehicle == null:
		return
	var i := current
	i.throttle = Input.get_action_strength("accelerate")
	i.brake = Input.get_action_strength("brake")
	i.steer = Input.get_axis("steer_left", "steer_right")
	i.drift = Input.is_action_pressed("drift")
	i.boost = Input.is_action_pressed("boost")
	i.reset = Input.is_action_just_pressed("reset_car")

	if touch_controls != null and touch_controls.visible:
		i.throttle = maxf(i.throttle, touch_controls.throttle)
		i.brake = maxf(i.brake, touch_controls.brake)
		if absf(touch_controls.steer) > absf(i.steer):
			i.steer = touch_controls.steer
		i.drift = i.drift or touch_controls.drift
		i.boost = i.boost or touch_controls.boost
		i.reset = i.reset or touch_controls.consume_reset()

	# Gamepad sticks: apply a response curve for finer centre control.
	i.steer = signf(i.steer) * pow(absf(i.steer), 1.35)

	vehicle.input.copy_from(i)
	input_sampled.emit(i)

## Samples local devices (keyboard, gamepad, touch, tilt) every physics tick and
## writes a VehicleInput into the controlled vehicle.
## In multiplayer, this same VehicleInput is what gets sent to the server.
class_name LocalInputProvider
extends Node

signal input_sampled(tick_input: VehicleInput)

@export var vehicle: ArcadeVehicle
@export var touch_controls: TouchControls
var time_weather: TimeWeather
## Off while the free camera is flying: the car gets no input (it rolls to a stop).
var enabled := true
var _was_night := false

var current := VehicleInput.new()


func _physics_process(_dt: float) -> void:
	if vehicle == null:
		return
	var i := current
	if not enabled:
		i.clear()
		vehicle.input.copy_from(i)
		return
	i.throttle = Input.get_action_strength("accelerate")
	i.brake = Input.get_action_strength("brake")
	i.steer = Input.get_axis("steer_left", "steer_right")
	i.drift = Input.is_action_pressed("drift")
	i.boost = Input.is_action_pressed("boost")
	i.reset = Input.is_action_just_pressed("reset_car")
	i.lights = Input.is_action_just_pressed("lights")
	i.fly = Input.is_action_pressed("fly")

	if touch_controls != null and touch_controls.visible:
		i.throttle = maxf(i.throttle, touch_controls.throttle)
		i.brake = maxf(i.brake, touch_controls.brake)
		if absf(touch_controls.steer) > absf(i.steer):
			i.steer = touch_controls.steer
		i.drift = i.drift or touch_controls.drift
		i.boost = i.boost or touch_controls.boost
		i.reset = i.reset or touch_controls.consume_reset()
		i.lights = i.lights or touch_controls.consume("lights")
		i.fly = i.fly or touch_controls.fly

	# Gamepad sticks: apply a response curve for finer centre control.
	i.steer = signf(i.steer) * pow(absf(i.steer), 1.35)

	# headlights come on by themselves at dusk and go off at dawn,
	# unless the player switched them manually since
	if time_weather:
		var night := time_weather.is_night() or time_weather.fog_amount > 0.6
		if night != _was_night:
			_was_night = night
			if vehicle.lights_on != night:
				i.lights = true
	vehicle.input.copy_from(i)
	input_sampled.emit(i)

## Autoload: builds the input map in code so bindings are easy to read/diff
## and can be rebound at runtime later.
extends Node

const DEADZONE := 0.12


func _enter_tree() -> void:
	_action("accelerate", [KEY_W, KEY_UP], [], [JOY_AXIS_TRIGGER_RIGHT, 1.0], [JOY_BUTTON_A])
	_action("brake", [KEY_S, KEY_DOWN], [], [JOY_AXIS_TRIGGER_LEFT, 1.0], [JOY_BUTTON_X])
	_action("steer_left", [KEY_A, KEY_LEFT], [], [JOY_AXIS_LEFT_X, -1.0], [JOY_BUTTON_DPAD_LEFT])
	_action("steer_right", [KEY_D, KEY_RIGHT], [], [JOY_AXIS_LEFT_X, 1.0], [JOY_BUTTON_DPAD_RIGHT])
	_action("drift", [KEY_SPACE], [], [], [JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_B])
	_action("boost", [KEY_SHIFT], [], [], [JOY_BUTTON_LEFT_SHOULDER])
	_action("lights", [KEY_L], [], [], [JOY_BUTTON_DPAD_UP])
	_action("radio", [KEY_N], [], [], [JOY_BUTTON_DPAD_DOWN])
	_action("run_flag", [KEY_T], [], [], [JOY_BUTTON_Y])
	_action("interact", [KEY_E], [], [], [JOY_BUTTON_START])
	_action("toggle_pixel", [KEY_P], [], [], [])
	_action("map", [KEY_M], [], [], [JOY_BUTTON_GUIDE])
	_action("map_zoom", [KEY_Z], [], [], [])
	_action("free_camera", [KEY_V], [], [], [JOY_BUTTON_LEFT_STICK])  # orbit lock
	_action("reset_car", [KEY_R], [], [], [JOY_BUTTON_BACK])
	_action("toggle_touch", [KEY_F2], [], [], [])
	_action("toggle_debug", [KEY_F1], [], [], [])
	_action("camera_next", [KEY_C], [], [], [])
	_action("fly", [KEY_F], [], [], [JOY_BUTTON_RIGHT_STICK])


func _action(action_name: String, keys: Array, _mouse: Array, axis: Array, buttons: Array) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name, DEADZONE)
	for k in keys:
		var e := InputEventKey.new()
		e.physical_keycode = k
		InputMap.action_add_event(action_name, e)
	if axis.size() == 2:
		var j := InputEventJoypadMotion.new()
		j.axis = axis[0]
		j.axis_value = axis[1]
		InputMap.action_add_event(action_name, j)
	for b in buttons:
		var jb := InputEventJoypadButton.new()
		jb.button_index = b
		InputMap.action_add_event(action_name, jb)

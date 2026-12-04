## Free-flying camera for looking around (photo / scouting mode).
## Desktop: WASD move, Q/E down/up, Shift faster, right-drag to look.
## Gamepad: left stick move, right stick look, LT/RT down/up.
## Touch: drag on the left half to move, on the right half to look.
class_name FreeCamera
extends Camera3D

@export var speed := 18.0
@export var fast_mult := 4.0
@export var look_sens := 0.003
@export var touch_look_sens := 0.006

var active := false
var _yaw := 0.0
var _pitch := -0.2
var _mouse_look := false
var _touch_move := {}     # index -> origin
var _touch_move_vec := Vector2.ZERO
var _touch_look := -1


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	far = 1200.0


func enter(from: Camera3D) -> void:
	active = true
	global_transform = from.global_transform
	var f := -global_basis.z
	_yaw = atan2(-f.x, -f.z)
	_pitch = asin(clampf(f.y, -1.0, 1.0))
	fov = from.fov
	make_current()


func exit() -> void:
	active = false
	_mouse_look = false
	_touch_move.clear()
	_touch_move_vec = Vector2.ZERO
	_touch_look = -1
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _input(event: InputEvent) -> void:
	if not active:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		_mouse_look = event.pressed
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if event.pressed else Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseMotion and _mouse_look:
		_rotate(event.relative * look_sens)
	elif event is InputEventScreenTouch:
		var w := get_window().size.x * 0.5
		if event.pressed:
			if event.position.x < w:
				_touch_move[event.index] = event.position
			else:
				_touch_look = event.index
		else:
			if _touch_move.has(event.index):
				_touch_move.erase(event.index)
				_touch_move_vec = Vector2.ZERO
			if event.index == _touch_look:
				_touch_look = -1
	elif event is InputEventScreenDrag:
		if event.index == _touch_look:
			_rotate(event.relative * touch_look_sens)
		elif _touch_move.has(event.index):
			_touch_move_vec = ((event.position - _touch_move[event.index]) / 110.0).limit_length(1.0)


func _rotate(d: Vector2) -> void:
	_yaw -= d.x
	_pitch = clampf(_pitch - d.y, -1.45, 1.45)


func _process(dt: float) -> void:
	if not active:
		return
	# right stick look
	var look := Vector2(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X), Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	if look.length() > 0.15:
		_rotate(look * dt * 2.2)
	basis = Basis.from_euler(Vector3(_pitch, _yaw, 0.0))
	var move := Vector3.ZERO
	move.z -= float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S))
	move.x += float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
	move.y += float(Input.is_physical_key_pressed(KEY_E)) - float(Input.is_physical_key_pressed(KEY_Q))
	var stick := Vector2(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
	if stick.length() > 0.15:
		move.x += stick.x
		move.z += stick.y
	move.y += Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT) - Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT)
	move.x += _touch_move_vec.x
	move.z += _touch_move_vec.y
	var sp := speed * (fast_mult if Input.is_physical_key_pressed(KEY_SHIFT) else 1.0)
	var horizontal := basis * Vector3(move.x, 0.0, move.z)
	global_position += (horizontal + Vector3.UP * move.y) * sp * dt

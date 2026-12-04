## Bootstrap: builds the level, spawns cars, wires local-only systems
## (input, camera, audio, HUD) to the locally controlled car.
##
## Multiplayer seam: `spawn_vehicle(peer_id, slot, is_local)` is the single
## place cars are created. A future NetworkManager calls it for each peer and
## attaches a network input source instead of LocalInputProvider for remotes.
extends Node3D

const VehicleScene := preload("res://scenes/vehicle.tscn")
const PLAYER_COLORS := [Color(0.95, 0.35, 0.1), Color(0.15, 0.55, 0.95), Color(0.3, 0.8, 0.3), Color(0.85, 0.2, 0.7)]

@export var spawn_ai_opponents := 2

@onready var track: TestTrack = $TestTrack
@onready var camera: ChaseCamera = $ChaseCamera
@onready var hud: HUD = $UI/HUD
@onready var touch: TouchControls = $UI/TouchControls

var vehicles := {}   # peer_id -> ArcadeVehicle


func _ready() -> void:
	# player starts at the back of the grid, AI ahead
	var local := spawn_vehicle(1, spawn_ai_opponents, true)
	for i in spawn_ai_opponents:
		var ai_car := spawn_vehicle(100 + i, i, false)
		var ai := AIInputProvider.new()
		ai.name = "AIDriver"
		ai.vehicle = ai_car
		ai.track = track
		ai.lane_offset = -3.5 + 7.0 * float(i % 2)
		ai.target_speed = 26.0 + 4.0 * i
		ai_car.add_child(ai)
	camera.bind(local)


func spawn_vehicle(peer_id: int, slot: int, is_local: bool) -> ArcadeVehicle:
	var v := VehicleScene.instantiate() as ArcadeVehicle
	v.name = "Vehicle_%d" % peer_id
	v.set_meta("peer_id", peer_id)
	add_child(v)
	v.global_transform = track.get_spawn_transform(slot)
	v.spawn_transform = v.global_transform
	v.reset_physics_interpolation()
	var color_idx := 0 if is_local else 1 + (peer_id % (PLAYER_COLORS.size() - 1))
	(v.get_node("Visuals") as VehicleVisuals).set_color(PLAYER_COLORS[color_idx])
	if is_local:
		var provider := LocalInputProvider.new()
		provider.name = "LocalInput"
		provider.vehicle = v
		provider.touch_controls = touch
		v.add_child(provider)
		var audio := EngineAudio.new()
		audio.name = "EngineAudio"
		audio.vehicle = v
		v.add_child(audio)
		hud.vehicle = v
		hud.engine_audio = audio
	vehicles[peer_id] = v
	return v

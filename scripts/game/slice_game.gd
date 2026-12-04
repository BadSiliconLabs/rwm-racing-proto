## Milestone 1 bootstrap: the Tagliamento + magredi slice with Orsetto.
## Builds the world inside a low-resolution SubViewport (pixel look), wires the
## local player's car to input, camera, audio, radio, dashboard and services.
extends Node

const OrsettoScene := preload("res://scenes/orsetto.tscn")
const PIXEL_SHRINK := 3

@onready var view: SubViewportContainer = $View
@onready var viewport: SubViewport = $View/Viewport
@onready var world_root: Node3D = $View/Viewport/World
@onready var dashboard: Dashboard = $UI/Dashboard
@onready var touch: TouchControls = $UI/TouchControls
@onready var garage: GaragePanel = $UI/Garage
@onready var credits: Label = $UI/Credits
@onready var map_view: MapView = $UI/Map

var world := SliceWorld.new()
var time_weather: TimeWeather
var streamer: TerrainStreamer
var landmarks: Landmarks
var runs: RunManager
var camera: ChaseCamera
var radio: CarRadio
var car: ArcadeVehicle
var pixel_mode := true
var free_cam: FreeCamera

var _stopped_in_shop := 0.0
var _shop_open_done := false
var _fuel_msg_timer := 0.0


func _ready() -> void:
	if not world.load_data():
		push_error("Slice data missing: run tools/bake_slice.py")
		return
	time_weather = TimeWeather.new()
	time_weather.name = "TimeWeather"
	time_weather.world = world
	world_root.add_child(time_weather)

	streamer = TerrainStreamer.new()
	streamer.name = "Terrain"
	world_root.add_child(streamer)
	streamer.setup(world)

	var roads := RoadNetwork.new()
	roads.name = "Roads"
	world_root.add_child(roads)
	roads.build(world)

	landmarks = Landmarks.new()
	landmarks.name = "Landmarks"
	world_root.add_child(landmarks)
	landmarks.build(world)

	car = spawn_vehicle(1, landmarks.spawn, true)
	streamer.anchors.append(car)
	streamer.prime(car.global_position)

	runs = RunManager.new()
	runs.name = "Runs"
	runs.vehicle = car
	runs.world = world
	world_root.add_child(runs)
	runs.message.connect(dashboard.lcd_message)

	camera = ChaseCamera.new()
	camera.name = "Camera"
	camera.presets = [Vector3(5.6, 2.3, 0.25), Vector3(8.0, 3.2, 0.4), Vector3(4.0, 1.7, 0.2)]
	camera.base_fov = 64.0
	camera.speed_fov = 10.0
	camera.speed_pullback = 1.2
	camera.far = 900.0
	world_root.add_child(camera)
	camera.bind(car)
	camera.make_current()

	free_cam = FreeCamera.new()
	free_cam.name = "FreeCamera"
	world_root.add_child(free_cam)
	map_view.world = world
	map_view.vehicle = car
	map_view.landmarks = landmarks
	map_view.runs = runs

	dashboard.vehicle = car
	dashboard.radio = radio
	dashboard.runs = runs
	dashboard.time_weather = time_weather
	garage.vehicle = car
	garage.closed.connect(func(): _shop_open_done = true)
	car.part_damaged.connect(_on_part_damaged)
	credits.text = world.meta.get("attribution", "")
	get_tree().create_timer(10.0).timeout.connect(func(): credits.visible = false)
	_set_pixel_mode(true)


func spawn_vehicle(peer_id: int, xf: Transform3D, is_local: bool) -> ArcadeVehicle:
	var v := OrsettoScene.instantiate() as ArcadeVehicle
	v.name = "Orsetto_%d" % peer_id
	v.set_meta("peer_id", peer_id)
	v.world = world
	xf.origin.y = world.height_at(xf.origin.x, xf.origin.z) + 1.0
	v.transform = xf
	world_root.add_child(v)
	v.spawn_transform = xf
	v.reset_physics_interpolation()
	if is_local:
		var provider := LocalInputProvider.new()
		provider.name = "LocalInput"
		provider.vehicle = v
		provider.touch_controls = touch
		provider.time_weather = time_weather
		v.add_child(provider)
		var audio := EngineAudio.new()
		audio.name = "EngineAudio"
		audio.vehicle = v
		audio.idle_rpm = 900.0
		audio.redline_rpm = 6000.0
		audio.gear_ratios = PackedFloat32Array([0.0, 0.15, 0.32, 0.52, 0.74, 1.05])
		audio.engine_volume = 0.3
		v.add_child(audio)
		radio = CarRadio.new()
		radio.name = "Radio"
		radio.vehicle = v
		radio.time_weather = time_weather
		radio.landmarks = landmarks
		v.add_child(radio)
	return v


func _set_pixel_mode(on: bool) -> void:
	pixel_mode = on
	view.stretch_shrink = PIXEL_SHRINK if on else 1
	(view.material as ShaderMaterial).set_shader_parameter("enabled", on)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_pixel"):
		_set_pixel_mode(not pixel_mode)
	elif event.is_action_pressed("free_camera"):
		toggle_free_camera()


func toggle_free_camera() -> void:
	var provider := car.get_node("LocalInput") as LocalInputProvider
	if free_cam.active:
		free_cam.exit()
		camera.make_current()
		camera.snap()
		streamer.view_anchor = null
		provider.enabled = true
		touch.buttons_only = false
		dashboard.visible = true
		dashboard.lcd_message("CAMERA\nback to the car", 1.5)
	else:
		free_cam.enter(camera)
		streamer.view_anchor = free_cam
		provider.enabled = false
		touch.buttons_only = true
		dashboard.visible = false



func _process(_dt: float) -> void:
	if car == null:
		return
	if Input.is_action_just_pressed("run_flag") or touch.consume("flag"):
		runs.flag_pressed()
	if Input.is_action_just_pressed("radio") or touch.consume("radio"):
		radio.next_station()
	if touch.consume("map"):
		map_view.toggle()
	if touch.consume("cam"):
		toggle_free_camera()


func _physics_process(dt: float) -> void:
	if car == null:
		return
	var slow := car.linear_velocity.length() < 2.0
	# petrol station: stop under the canopy to refuel
	if landmarks.fuel_zone.overlaps_body(car) and slow:
		var before := car.condition.fuel
		car.refuel(3.0 * dt)
		_fuel_msg_timer -= dt
		if car.condition.fuel > before and _fuel_msg_timer <= 0.0:
			_fuel_msg_timer = 0.25
			dashboard.lcd_message("BENZINA\n%.1f / %.0f l" % [car.condition.fuel, car.tuning.fuel_capacity], 1.5)
	# workshop: stop inside to open the panel
	var in_shop := landmarks.workshop_zone.overlaps_body(car)
	if in_shop and car.linear_velocity.length() < 1.0:
		_stopped_in_shop += dt
		if _stopped_in_shop > 0.6 and not garage.visible and not _shop_open_done:
			garage.open_panel()
	else:
		_stopped_in_shop = 0.0
	if not in_shop:
		_shop_open_done = false
		if garage.visible:
			garage.close_panel()
			_shop_open_done = false


func _on_part_damaged(part: String, amount: float) -> void:
	if part == "engine" and car.condition.flooded:
		dashboard.lcd_message("ENGINE FLOODED\nlimp to the workshop", 5.0)
	elif amount > 0.06:
		dashboard.lcd_message("%s DAMAGED\n%d%%" % [part.to_upper(), int(car.condition.part(part) * 100)], 3.0)

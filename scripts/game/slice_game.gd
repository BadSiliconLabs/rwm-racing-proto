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
var caches: PartCaches
var progress := PlayerProgress.new()
## Load and write the save file. Off when a test script drives the game.
var persist := true
var pixel_mode := true
var menu: PauseMenu
var _autosave := 0.0

var _stopped_in_shop := 0.0
var _shop_open_done := false
var _fuel_msg_timer := 0.0


func _ready() -> void:
	if not world.load_data():
		push_error("Slice data missing: run tools/bake_slice.py")
		return
	# tests run as a custom SceneTree script: keep them away from the player's save
	if get_tree().get_script() != null:
		persist = false
	# the map editor's "Play here": --spawn=x,z (no save file involved)
	var dev_spawn := Vector2.INF
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--spawn="):
			var xz := a.trim_prefix("--spawn=").split(",")
			if xz.size() == 2:
				dev_spawn = Vector2(float(xz[0]), float(xz[1]))
				persist = false
	var resumed := persist and progress.load_save()
	if resumed:
		var moved := world.shift_from(progress.centre)
		if moved != Vector2.ZERO:
			# the map was grown around another centre: same real place, new
			# coordinates. Trees were placed afresh, so felled ones come back.
			progress.car_transform.origin += Vector3(moved.x, 0, moved.y)
			progress.felled = []
		for k in progress.felled:
			world.felled[Vector2i(int(k[0]), int(k[1]))] = true
	progress.centre = world.centre()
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

	var town := TownBuildings.new()
	town.name = "Town"
	world_root.add_child(town)
	town.build(world)

	landmarks = Landmarks.new()
	landmarks.name = "Landmarks"
	landmarks.time_weather = time_weather
	world_root.add_child(landmarks)
	landmarks.build(world)

	caches = PartCaches.new()
	caches.name = "PartCaches"
	world_root.add_child(caches)
	caches.build(world, landmarks, progress)

	var start := landmarks.spawn
	if resumed and progress.has_car_transform and world.in_bounds(progress.car_transform.origin.x, progress.car_transform.origin.z, 20.0):
		start = progress.car_transform
	if dev_spawn != Vector2.INF:
		start = Transform3D(Basis.IDENTITY, Vector3(dev_spawn.x, 0, dev_spawn.y))
	car = spawn_vehicle(1, start, true)
	if resumed:
		car.set_loadout_dict(progress.loadout)
		if progress.fuel >= 0.0:
			car.condition.fuel = minf(progress.fuel, car.tuning.fuel_capacity)
		if progress.time_of_day >= 0.0:
			time_weather.hours = progress.time_of_day
		car.condition.odometer = progress.distance_km
	caches.vehicle = car
	radio.caches = caches
	radio.progress = progress
	caches.part_found.connect(_on_part_found)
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

	camera.touch = touch
	map_view.world = world
	map_view.vehicle = car
	map_view.landmarks = landmarks
	map_view.runs = runs
	map_view._discovered = progress.discovered      # shared: marks survive a restart

	dashboard.vehicle = car
	dashboard.radio = radio
	dashboard.runs = runs
	dashboard.time_weather = time_weather
	garage.vehicle = car
	garage.progress = progress
	garage.closed.connect(func(): _shop_open_done = true; save_game())
	car.part_damaged.connect(_on_part_damaged)
	credits.text = world.meta.get("attribution", "")
	get_tree().create_timer(10.0).timeout.connect(func(): credits.visible = false)
	_set_pixel_mode(true)
	menu = PauseMenu.new()
	menu.name = "PauseMenu"
	$UI.add_child(menu)
	menu.setting_changed.connect(_apply_setting)
	menu.action.connect(_on_menu_action)
	if persist:
		var st := PauseMenu.load_settings()
		for k in st:
			_apply_setting(k, st[k])


func spawn_vehicle(peer_id: int, xf: Transform3D, is_local: bool) -> ArcadeVehicle:
	var v := OrsettoScene.instantiate() as ArcadeVehicle
	v.name = "Orsetto_%d" % peer_id
	v.set_meta("peer_id", peer_id)
	v.world = world
	xf.origin.y = maxf(world.height_at(xf.origin.x, xf.origin.z) + 1.0, xf.origin.y + 0.5)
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
	var start_btn: bool = event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_START
	if (event.is_action_pressed("ui_cancel") or start_btn) and not garage.visible and not map_view.visible and not menu.visible:
		menu.open()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_pixel"):
		_set_pixel_mode(not pixel_mode)
	elif event.is_action_pressed("free_camera"):
		toggle_free_camera()


func toggle_free_camera() -> void:
	var free := camera.toggle_free_mode()
	dashboard.lcd_message("FREE CAMERA\ndrag to look around" if free else "CHASE CAMERA\nbehind the car", 2.0)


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
	if touch.consume("menu"):
		menu.open()


func _physics_process(dt: float) -> void:
	if car == null:
		return
	_autosave += dt
	if _autosave > 30.0:
		_autosave = 0.0
		save_game()
	# crops give way under the car: its underside, plus a short look ahead
	# (~0.1 s) to hide the tile rebuild, without bending them visibly early
	var v := car.linear_velocity
	if v.length() > 0.6:
		var xf := car.global_transform
		var ahead := Vector3(v.x, 0, v.z) * 0.1
		var pts := []
		for lx: float in [-0.7, 0.0, 0.7]:
			for lz: float in [-1.6, -0.5, 0.6, 1.6]:
				var p := xf * Vector3(lx, -0.25, lz)
				pts.append(p)
				pts.append(p + ahead)
		streamer.trample(pts)
	_ram_trees()
	touch.show_fly = car.tuning.flight_power > 0.0
	var slow := car.linear_velocity.length() < 2.0
	# petrol station: stop under the canopy to refuel
	var at_pump := false
	for z in landmarks.fuel_zones:
		if z.overlaps_body(car):
			at_pump = true
			break
	if at_pump and slow:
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
	if car.tuning.damage_enabled and amount > 0.06:
		dashboard.lcd_message("%s DAMAGED\n%d%%" % [part.to_upper(), int(car.condition.part(part) * 100)], 3.0)


func _on_part_found(part_id: String, _cache_id: String) -> void:
	dashboard.lcd_message("FOUND: %s\nfit it at the officina" % PartsCatalog.display_name(part_id).to_upper(), 5.0)
	save_game()


## Write the save file (no-op in tests). The car is saved where it stands,
## upright, so a reload never starts on its roof.
func save_game() -> void:
	if not persist or car == null:
		return
	var xf := car.global_transform
	var fwd := -xf.basis.z
	progress.car_transform = Transform3D(Basis(Vector3.UP, atan2(-fwd.x, -fwd.z)), xf.origin)
	progress.has_car_transform = true
	progress.loadout = car.loadout.to_dict()
	progress.fuel = car.condition.fuel
	progress.time_of_day = time_weather.hours
	progress.distance_km = car.condition.odometer
	progress.felled = []
	for k in world.felled:
		progress.felled.append([k.x, k.y])
	progress.save()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		save_game()


func _apply_setting(key: String, v: Variant) -> void:
	match key:
		"pixel":
			_set_pixel_mode(bool(v))
		"tilt":
			touch.tilt_steering = bool(v)
		"master":
			AudioServer.set_bus_volume_db(0, linear_to_db(maxf(float(v), 0.001)))
		"engine":
			var ea := car.get_node_or_null("EngineAudio") as AudioStreamPlayer
			if ea:
				ea.volume_db = -4.0 + linear_to_db(maxf(float(v), 0.001))
		"radio":
			if radio:
				radio.volume_db = -9.0 + linear_to_db(maxf(float(v), 0.001))
		"detail":
			# 0 low: shorter view, fewer trees and crops in 3D, no sun shadows
			var d := clampi(int(v), 0, 2)
			streamer.visible_rings = [4, 5, 7][d]
			streamer.tree_rings = [2, 3, 4][d]
			streamer.crop_rings = [1, 2, 3][d]
			camera.far = [620.0, 900.0, 1250.0][d]
			var sun := time_weather.get_node_or_null("Sun") as DirectionalLight3D
			if sun == null:
				sun = time_weather.get("_sun") as DirectionalLight3D
			if sun:
				sun.shadow_enabled = d > 0


func _on_menu_action(what: String) -> void:
	match what:
		"home":
			_teleport(landmarks.spawn)
			dashboard.lcd_message("TOWED HOME\nSpilimbergo", 3.0)
		"reset_save":
			PlayerProgress.delete_save()
			progress.reset()
			map_view._discovered = progress.discovered
			# (trees already down stay down until the next start)
			car.set_loadout_dict({})
			car.condition.fuel = car.tuning.fuel_capacity
			caches.refresh()
			_teleport(landmarks.spawn)
			save_game()
			dashboard.lcd_message("A NEW START\nthe parts are out there again", 4.0)
		"quit":
			save_game()
			get_tree().quit()
		"unlock_all":
			for id in PartsCatalog.PARTS:
				progress.add_part(id)
			save_game()
			dashboard.lcd_message("ALL PARTS UNLOCKED\nfit them at the officina", 4.0)


func _teleport(xf: Transform3D) -> void:
	var st := car.get_state()
	xf.origin.y = maxf(world.height_at(xf.origin.x, xf.origin.z) + 1.0, xf.origin.y)
	st.transform = xf
	st.linear_velocity = Vector3.ZERO
	st.angular_velocity = Vector3.ZERO
	car.set_state(st)
	streamer.prime(xf.origin)


## With the forestry push bar, trees ahead of the nose go down when the car is
## fast enough. The bar is wide and reaches a little ahead, so the car never
## stops dead on a trunk; each tree takes only a little speed off.
func _ram_trees() -> void:
	if car.tuning.tree_ram <= 0.0:
		return
	var v := car.linear_velocity
	var flat := Vector3(v.x, 0, v.z)
	if flat.length() < car.tuning.tree_ram_speed or car.forward_speed < car.tuning.tree_ram_speed:
		return
	var xf := car.global_transform
	var hit := 0
	for k in 4:
		# sweep ~0.15 s ahead, across the width of the bar
		var p := xf * Vector3(0, 0, -2.2) + flat * (0.05 * k)
		for tree in streamer.trees_near(p, 2.0):
			streamer.fell_tree(tree, flat)
			hit += 1
	if hit > 0:
		car.apply_central_impulse(-flat.normalized() * car.mass * 0.45 * hit)
		car.apply_torque_impulse(-xf.basis.x * car.mass * 0.35)      # the nose dips into it
		camera_shake(clampf(0.35 + flat.length() * 0.02 * hit, 0.35, 0.8))


func camera_shake(amount: float) -> void:
	camera.add_trauma(amount)

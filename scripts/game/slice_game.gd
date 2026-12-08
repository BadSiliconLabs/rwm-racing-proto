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
# --- multiplayer match (Net.in_match) ---
var match_rules: MatchRules
var hud: MatchHud
var remotes := {}                 ## peer id -> ArcadeVehicle following that player's snapshots
var _send_tick := 0
var _zone_wall: MeshInstance3D
var _beacons := {}                ## peer id -> [Node3D, OmniLight3D]
var _ping_marks: Array[Node3D] = []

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
	if Net.in_match:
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

	if not Net.in_match:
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
	if caches:
		caches.vehicle = car
		caches.part_found.connect(_on_part_found)
	radio.caches = caches
	radio.progress = progress
	streamer.anchors.append(car)
	streamer.prime(car.global_position)

	if not Net.in_match:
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
	if Net.in_match:
		var st2 := PauseMenu.load_settings()
		for k in st2:
			_apply_setting(k, st2[k])
		_setup_match()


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
	if (Input.is_action_just_pressed("run_flag") or touch.consume("flag")) and runs:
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
	if Net.in_match:
		_match_tick(dt)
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
	# workshop: stop inside to open the panel (not during a match)
	var in_shop := landmarks.workshop_zone.overlaps_body(car) and not Net.in_match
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
		"leave":
			Net.leave()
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



# =============================================================================
# Multiplayer match
# =============================================================================
func _setup_match() -> void:
	var t: Array = Net.TIMES[clampi(int(Net.settings.get("time", 0)), 0, Net.TIMES.size() - 1)]
	time_weather.hours = float(t[0])
	time_weather.paused = true          # everyone plays at the same hour
	var me := Net.my_id()
	var info: Dictionary = Net.players.get(me, Net.my_info())
	car.set_loadout_dict(info.get("loadout", {}))
	car.set_meta("peer_id", me)
	_paint(car, Color(info.get("color", "b82919")))
	for id in Net.players:
		if id != me:
			_spawn_remote(id)
	Net.car_state.connect(_on_car_state)
	Net.session_ended.connect(_on_session_ended)
	match_rules = MatchRules.new()
	match_rules.name = "Match"
	match_rules.game = self
	add_child(match_rules)
	hud = MatchHud.new()
	hud.rules = match_rules
	$UI.add_child(hud)
	$UI.move_child(hud, 1)
	map_view.rules = match_rules
	_zone_wall = _make_zone_wall()
	world_root.add_child(_zone_wall)
	credits.visible = false
	match_rules.local_ready.call_deferred()


func _paint(v: ArcadeVehicle, c: Color) -> void:
	var vis := v.get_node_or_null("Visuals")
	if vis and vis.has_method("set_color"):
		vis.set_color(c)


func _spawn_remote(id: int) -> void:
	var info: Dictionary = Net.players.get(id, {})
	var v := OrsettoScene.instantiate() as ArcadeVehicle
	v.remote = true
	v.name = "Remote_%d" % id
	v.set_meta("peer_id", id)
	v.world = world
	v.transform = Transform3D(Basis.IDENTITY, Vector3(0, -800, 0))
	v.visible = false
	world_root.add_child(v)
	v.set_loadout_dict(info.get("loadout", {}))
	_paint(v, Color(info.get("color", "2f5ab2")))
	var tag := Label3D.new()
	tag.name = "NameTag"
	tag.text = str(info.get("name", "?"))
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.no_depth_test = true
	tag.fixed_size = true
	tag.pixel_size = 0.0022
	tag.font_size = 40
	tag.outline_size = 10
	tag.position = Vector3(0, 2.4, 0)
	v.add_child(tag)
	remotes[id] = v


func remove_remote(id: int) -> void:
	if remotes.has(id):
		(remotes[id] as Node).queue_free()
		remotes.erase(id)


func car_of(id: int) -> Node3D:
	if id == Net.my_id():
		return car
	return remotes.get(id)


func _on_car_state(id: int, bytes: PackedByteArray) -> void:
	var v: ArcadeVehicle = remotes.get(id)
	if v:
		v.push_snapshot(bytes)
		v.visible = true


## Start of the round: move to the spawn point the host picked.
func place_local(pos: Vector3, yaw: float) -> void:
	_teleport(Transform3D(Basis(Vector3.UP, yaw), pos))


## Hunters wait during the head start (and everyone stops at the end).
func hold_local(on: bool) -> void:
	var p := car.get_node_or_null("LocalInput") as LocalInputProvider
	if p:
		p.enabled = not on
	if on:
		var st := car.get_state()
		st.linear_velocity = Vector3.ZERO
		st.angular_velocity = Vector3.ZERO
		car.set_state(st)


## Hunters carry a flashing beacon; name tags show your own team (hiders also
## see the hunters, hunters never see hiders' names through the hedges).
func apply_roles(r: Dictionary) -> void:
	var me := Net.my_id()
	var my_role: String = r.get(me, "")
	for id in r:
		var v := car_of(id)
		if v == null:
			continue
		var hunter: bool = r[id] == "hunter"
		if hunter and not _beacons.has(id):
			_beacons[id] = _make_beacon(v)
		if _beacons.has(id):
			(_beacons[id][0] as Node3D).visible = hunter
		var tag := v.get_node_or_null("NameTag") as Label3D
		if tag:
			tag.visible = hunter or my_role == "hider"
			tag.modulate = Color(1.0, 0.45, 0.35) if hunter else Color(0.55, 1.0, 0.6)


func _make_beacon(v: Node3D) -> Array:
	var b := Node3D.new()
	b.name = "Beacon"
	b.position = Vector3(0, 1.05, 0.2)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.3, 0.5, 1.0)
	for x: float in [-0.25, 0.25]:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.3, 0.14, 0.2)
		mi.mesh = bm
		mi.material_override = mat
		mi.position = Vector3(x, 0, 0)
		b.add_child(mi)
	var light := OmniLight3D.new()
	light.omni_range = 14.0
	light.light_color = Color(0.3, 0.5, 1.0)
	light.light_energy = 2.0
	b.add_child(light)
	v.add_child(b)
	return [b, light]


func show_pings(p: Dictionary) -> void:
	for m in _ping_marks:
		m.queue_free()
	_ping_marks.clear()
	for id in p:
		var pos: Vector3 = p[id].pos
		var col := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 1.5
		cm.bottom_radius = 1.5
		cm.height = 160.0
		cm.cap_top = false
		cm.cap_bottom = false
		col.mesh = cm
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(1.0, 0.3, 0.2, 0.45)
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		col.material_override = mat
		col.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		col.position = Vector3(pos.x, world.height_at(pos.x, pos.z) + 80.0, pos.z)
		world_root.add_child(col)
		_ping_marks.append(col)


func _make_zone_wall() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 1.0
	cm.bottom_radius = 1.0
	cm.height = 1.0
	cm.radial_segments = 96
	cm.cap_top = false
	cm.cap_bottom = false
	mi.mesh = cm
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never;
void fragment() {
	float band = step(0.5, fract(UV.y * 60.0 + TIME * 0.3));
	float fade = 1.0 - UV.y;
	ALBEDO = vec3(1.0, 0.55, 0.2);
	ALPHA = (0.10 + 0.12 * band) * smoothstep(0.0, 0.15, 1.0 - fade) ;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	return mi


func _match_tick(_dt: float) -> void:
	car.condition.fuel = car.tuning.fuel_capacity      # no fuel stops in a round
	_send_tick += 1
	if _send_tick % 2 == 0:
		Net.send_car_state(car.make_snapshot())
	# zone wall
	if match_rules and match_rules.zone.kind != "map" and match_rules.phase != MatchRules.Phase.LOADING:
		var r := match_rules.radius()
		var c := match_rules.zone_centre()
		_zone_wall.visible = true
		_zone_wall.scale = Vector3(r, 300.0, r)
		_zone_wall.position = Vector3(c.x, world.height_at(c.x, c.z) + 100.0, c.z)
	# beacons flash blue / red
	var flash := int(Time.get_ticks_msec() / 250) % 2 == 0
	for id in _beacons:
		var l: OmniLight3D = _beacons[id][1]
		l.light_color = Color(0.3, 0.5, 1.0) if flash else Color(1.0, 0.25, 0.2)
	for m in _ping_marks:
		var mat := (m as MeshInstance3D).material_override as StandardMaterial3D
		mat.albedo_color.a = maxf(0.0, mat.albedo_color.a - _dt * 0.05)


func _on_session_ended(_reason: String) -> void:
	if is_inside_tree():
		get_tree().change_scene_to_file("res://scenes/menu.tscn")

## Orsetto: a small, boxy, unbranded '90s Italian city car.
## Builds the placeholder low-poly body, fitted upgrade parts, headlights,
## gravel dust and water splashes. Purely cosmetic (reads telemetry only).
class_name OrsettoVisuals
extends VehicleVisuals

const PAINT := Color(0.72, 0.16, 0.12)       # faded red
const PLASTIC := Color(0.09, 0.09, 0.09)
const GLASS := Color(0.12, 0.16, 0.2)
const DUST_SURFACES := [Surfaces.GRAVEL, Surfaces.MAGREDI, Surfaces.TRACK, Surfaces.FIELD, Surfaces.GRASS]

var _paint_mat: StandardMaterial3D
var _head_mat: StandardMaterial3D
var _bar_mat: StandardMaterial3D
var _headlights: Array[SpotLight3D] = []
var _bar_light: SpotLight3D
var _fog_mat: StandardMaterial3D
var _fog_lights: Array[SpotLight3D] = []
var _stone_mat: StandardMaterial3D
var _stone_light: OmniLight3D
var _stone_glow := 0.0
var _parts := {}            # upgrade id -> Node3D
var _splash: CPUParticles3D
var _flicker_t := 0.0


func _init() -> void:
	body_color = PAINT
	roll_per_g = 0.11
	pitch_per_g = 0.075
	lean_stiffness = 95.0
	lean_damping = 9.0
	max_visual_steer = 0.5


func _ready() -> void:
	super._ready()
	_build_lights()
	_build_splash()
	_refresh_parts()


func _on_loadout_changed() -> void:
	super._on_loadout_changed()
	_refresh_parts()


func set_color(c: Color) -> void:
	body_color = c
	if _paint_mat:
		_paint_mat.albedo_color = c


# -----------------------------------------------------------------------------
func _build_placeholder_body() -> void:
	_paint_mat = _mat(body_color, 0.1, 0.55)
	var plastic := _mat(PLASTIC, 0.0, 0.85)
	var glass := _mat(GLASS, 0.3, 0.1)
	var b := _body_pivot
	# lower body and flat bonnet
	_box(b, "Chassis", Vector3(1.5, 0.55, 3.34), Vector3(0, 0.1, 0), _paint_mat)
	var hood := _box(b, "Hood", Vector3(1.44, 0.06, 0.78), Vector3(0, 0.39, -1.24), _paint_mat)
	hood.rotation.x = deg_to_rad(4.0)
	# tall glasshouse: glass block, flat roof, upright tailgate
	_box(b, "Glass", Vector3(1.38, 0.46, 1.86), Vector3(0, 0.63, 0.24), glass)
	_box(b, "Roof", Vector3(1.42, 0.06, 1.86), Vector3(0, 0.89, 0.24), _paint_mat)
	var ws := _box(b, "Windshield", Vector3(1.36, 0.52, 0.05), Vector3(0, 0.62, -0.78), glass)
	ws.rotation.x = deg_to_rad(-24.0)
	for x: float in [-0.7, 0.7]:
		var ap := _box(b, "APillar", Vector3(0.05, 0.53, 0.06), Vector3(x, 0.62, -0.78), _paint_mat)
		ap.rotation.x = deg_to_rad(-24.0)
		_box(b, "BPillar", Vector3(0.05, 0.46, 0.1), Vector3(x, 0.63, 0.1), _paint_mat)
		_box(b, "CPillar", Vector3(0.05, 0.46, 0.14), Vector3(x, 0.63, 1.1), _paint_mat)
		_box(b, "Mirror", Vector3(0.12, 0.09, 0.07), Vector3(x * 1.1, 0.48, -0.62), plastic)
	# black plastic: bumpers, side rubbing strips, grille
	_box(b, "BumperF", Vector3(1.54, 0.2, 0.14), Vector3(0, -0.06, -1.7), plastic)
	_box(b, "BumperR", Vector3(1.54, 0.2, 0.14), Vector3(0, -0.06, 1.7), plastic)
	_box(b, "StripL", Vector3(0.03, 0.09, 2.6), Vector3(-0.765, 0.02, 0.0), plastic)
	_box(b, "StripR", Vector3(0.03, 0.09, 2.6), Vector3(0.765, 0.02, 0.0), plastic)
	_box(b, "Grille", Vector3(0.6, 0.14, 0.04), Vector3(0, 0.24, -1.68), plastic)
	# square headlights, small rectangular tail lights, number plate
	_head_mat = _mat(Color(1.0, 0.95, 0.8), 0.0, 0.3, true)
	_box(b, "HeadL", Vector3(0.3, 0.18, 0.04), Vector3(-0.52, 0.24, -1.68), _head_mat)
	_box(b, "HeadR", Vector3(0.3, 0.18, 0.04), Vector3(0.52, 0.24, -1.68), _head_mat)
	var tail := _mat(Color(0.85, 0.08, 0.06), 0.0, 0.4, true)
	_box(b, "TailL", Vector3(0.16, 0.26, 0.04), Vector3(-0.64, 0.24, 1.68), tail)
	_box(b, "TailR", Vector3(0.16, 0.26, 0.04), Vector3(0.64, 0.24, 1.68), tail)
	_box(b, "Plate", Vector3(0.42, 0.1, 0.02), Vector3(0, 0.08, 1.78), _mat(Color(0.92, 0.92, 0.9)))

	# --- upgrade parts (hidden until fitted) ---
	# roof light bar
	var bar := Node3D.new()
	bar.name = "LightBar"
	b.add_child(bar)
	_box(bar, "Bar", Vector3(1.2, 0.1, 0.12), Vector3(0, 0.98, -0.5), plastic)
	_bar_mat = _mat(Color(1.0, 0.97, 0.85), 0.0, 0.3, true)
	for i in 4:
		_box(bar, "Lamp", Vector3(0.18, 0.08, 0.03), Vector3(-0.42 + i * 0.28, 0.98, -0.57), _bar_mat)
	_parts["light_bar"] = bar
	# snorkel up the right A-pillar
	var snork := Node3D.new()
	snork.name = "Snorkel"
	b.add_child(snork)
	var pipe := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.055
	cm.bottom_radius = 0.055
	cm.height = 0.95
	cm.radial_segments = 8
	pipe.mesh = cm
	pipe.material_override = plastic
	pipe.position = Vector3(0.78, 0.5, -0.72)
	pipe.rotation.x = deg_to_rad(-22.0)
	snork.add_child(pipe)
	_box(snork, "Head", Vector3(0.14, 0.12, 0.2), Vector3(0.78, 0.98, -0.58), plastic)
	_parts["snorkel"] = snork
	# lift kit: visible as chunky mud flaps behind the wheels
	var lift := Node3D.new()
	lift.name = "MudFlaps"
	b.add_child(lift)
	for x: float in [-0.64, 0.64]:
		_box(lift, "Flap", Vector3(0.26, 0.24, 0.02), Vector3(x, -0.22, 1.42), plastic)
	_parts["lift_kit"] = lift
	# long-travel: mud flaps too, plus orange coil-overs showing in the arches
	var lt := Node3D.new()
	lt.name = "LongTravel"
	b.add_child(lt)
	var orange := _mat(Color(0.95, 0.5, 0.1), 0.2, 0.5)
	for x: float in [-0.64, 0.64]:
		_box(lt, "Flap", Vector3(0.28, 0.3, 0.02), Vector3(x, -0.25, 1.42), plastic)
	for x: float in [-0.56, 0.56]:
		for z: float in [-1.12, 1.1]:
			_box(lt, "Coil", Vector3(0.08, 0.34, 0.08), Vector3(x, -0.02, z), orange)
	_parts["long_travel"] = lt
	var steel := _mat(Color(0.32, 0.33, 0.34), 0.6, 0.45)
	var dark_steel := _mat(Color(0.16, 0.16, 0.17), 0.5, 0.6)
	# roof rack (also the base of the jerry cans)
	for id: String in ["roof_rack", "jerry_cans"]:
		var rack := Node3D.new()
		rack.name = "Rack_" + id
		b.add_child(rack)
		for x: float in [-0.62, 0.62]:
			_box(rack, "Rail", Vector3(0.05, 0.05, 1.7), Vector3(x, 0.99, 0.24), dark_steel)
		for z: float in [-0.5, 0.1, 0.7]:
			_box(rack, "Bar", Vector3(1.3, 0.04, 0.05), Vector3(0, 0.99, z), dark_steel)
		for x: float in [-0.62, 0.62]:
			for z: float in [-0.55, 1.03]:
				_box(rack, "Foot", Vector3(0.06, 0.1, 0.06), Vector3(x, 0.94, z), dark_steel)
		if id == "jerry_cans":
			var green := _mat(Color(0.28, 0.36, 0.2), 0.1, 0.6)
			for x: float in [-0.3, 0.3]:
				var can := _box(rack, "Can", Vector3(0.18, 0.34, 0.44), Vector3(x, 1.18, 0.62), green)
				can.rotation.z = 0.0
				_box(rack, "Cap", Vector3(0.05, 0.06, 0.05), Vector3(x, 1.38, 0.48), dark_steel)
		else:
			_box(rack, "Crate", Vector3(0.6, 0.22, 0.42), Vector3(0.18, 1.12, 0.5), _mat(Color(0.5, 0.36, 0.2), 0.0, 0.9))
		_parts[id] = rack
	# bull bar
	var bull := Node3D.new()
	bull.name = "BullBar"
	b.add_child(bull)
	for x: float in [-0.48, 0.48]:
		_box(bull, "Upright", Vector3(0.07, 0.62, 0.07), Vector3(x, 0.12, -1.86), steel)
	_box(bull, "Top", Vector3(1.04, 0.07, 0.07), Vector3(0, 0.43, -1.86), steel)
	_box(bull, "Low", Vector3(1.5, 0.08, 0.08), Vector3(0, -0.12, -1.84), steel)
	_box(bull, "Mid", Vector3(1.04, 0.05, 0.05), Vector3(0, 0.15, -1.87), steel)
	_parts["bull_bar"] = bull
	# fog lamps: two round-ish lamps under the bumper
	var fog := Node3D.new()
	fog.name = "FogLamps"
	b.add_child(fog)
	_fog_mat = _mat(Color(1.0, 0.85, 0.45), 0.0, 0.3, true)
	for x: float in [-0.5, 0.5]:
		_box(fog, "Housing", Vector3(0.2, 0.14, 0.08), Vector3(x, -0.2, -1.74), plastic)
		_box(fog, "Lens", Vector3(0.15, 0.1, 0.02), Vector3(x, -0.2, -1.79), _fog_mat)
	_parts["fog_lamps"] = fog
	# skid plate: a steel sheet under the nose
	var skid := Node3D.new()
	skid.name = "SkidPlates"
	b.add_child(skid)
	var plate := _box(skid, "Plate", Vector3(1.2, 0.04, 1.1), Vector3(0, -0.2, -1.2), steel)
	plate.rotation.x = deg_to_rad(-10.0)
	_box(skid, "Tank", Vector3(1.0, 0.04, 0.8), Vector3(0, -0.19, 0.9), steel)
	_parts["skid_plates"] = skid
	# ballast: sandbags visible through the rear glass
	var bal := Node3D.new()
	bal.name = "Ballast"
	b.add_child(bal)
	var sack := _mat(Color(0.62, 0.55, 0.4), 0.0, 1.0)
	for i in 3:
		_box(bal, "Sack", Vector3(0.36, 0.16, 0.26), Vector3(-0.42 + i * 0.42, 0.44, 1.32), sack)
	_parts["ballast"] = bal
	# 4x4: a rear diff and a little badge on the tailgate
	var awd := Node3D.new()
	awd.name = "FourByFour"
	b.add_child(awd)
	_box(awd, "Diff", Vector3(0.3, 0.22, 0.26), Vector3(0, -0.24, 1.1), dark_steel)
	_box(awd, "Axle", Vector3(1.1, 0.07, 0.07), Vector3(0, -0.24, 1.1), dark_steel)
	_box(awd, "Badge", Vector3(0.26, 0.07, 0.02), Vector3(0.4, 0.44, 1.74), _mat(Color(0.85, 0.85, 0.82), 0.6, 0.3))
	_parts["four_by_four"] = awd
	# forestry push bar: a heavy black frame with vertical bars, wider than the car
	var fb := Node3D.new()
	fb.name = "ForestryBar"
	b.add_child(fb)
	var black := _mat(Color(0.08, 0.08, 0.08), 0.4, 0.6)
	_box(fb, "Top", Vector3(1.75, 0.12, 0.12), Vector3(0, 0.62, -1.95), black)
	_box(fb, "Low", Vector3(1.75, 0.14, 0.14), Vector3(0, -0.16, -1.92), black)
	for i in 6:
		_box(fb, "Bar", Vector3(0.07, 0.82, 0.07), Vector3(-0.8 + i * 0.32, 0.23, -1.96), black)
	for x: float in [-0.88, 0.88]:
		var arm := _box(fb, "Arm", Vector3(0.1, 0.1, 0.9), Vector3(x, 0.62, -1.55), black)
		arm.rotation.x = deg_to_rad(18.0)
	_parts["forestry_bar"] = fb
	# floating stone: a pale stone bolted under the floor, it glows while lifting
	var fs := Node3D.new()
	fs.name = "FloatingStone"
	b.add_child(fs)
	_stone_mat = _mat(Color(0.82, 0.86, 0.85), 0.0, 0.5, true)
	_stone_mat.emission = Color(0.6, 0.9, 1.0)
	var stone := _box(fs, "Stone", Vector3(0.7, 0.2, 0.9), Vector3(0, -0.26, 0.1), _stone_mat)
	stone.rotation = Vector3(0.05, 0.4, -0.04)
	_stone_light = OmniLight3D.new()
	_stone_light.position = Vector3(0, -0.5, 0.1)
	_stone_light.omni_range = 6.0
	_stone_light.light_color = Color(0.6, 0.9, 1.0)
	_stone_light.light_energy = 0.0
	fs.add_child(_stone_light)
	_parts["floating_stone"] = fs


func _make_tyre(spin: Node3D, radius: float, tire_mat: Material, rim_mat: Material) -> void:
	var tyre := vehicle.loadout.part_in("tyres") if vehicle != null else "stock_tyres"
	var tire := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	# chunky, blocky tread off-road; wide and smooth for the road
	cm.height = {"all_terrain": 0.25, "mud_tyres": 0.29, "road_tyres": 0.22}.get(tyre, 0.18)
	cm.radial_segments = {"all_terrain": 9, "mud_tyres": 7}.get(tyre, 14)
	cm.rings = 1
	tire.mesh = cm
	tire.material_override = tire_mat
	tire.rotation = Vector3(0, 0, PI * 0.5)
	spin.add_child(tire)
	# small steel wheel with a hubcap
	var hub := MeshInstance3D.new()
	var hm := CylinderMesh.new()
	hm.top_radius = radius * 0.55
	hm.bottom_radius = radius * 0.55
	hm.height = cm.height + 0.02
	hm.radial_segments = 8
	hub.mesh = hm
	hub.material_override = rim_mat
	hub.rotation = Vector3(0, 0, PI * 0.5)
	spin.add_child(hub)
	var spoke := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(cm.height + 0.04, radius * 0.9, 0.06)
	spoke.mesh = bm
	spoke.material_override = tire_mat
	spin.add_child(spoke)


func _build_wheels() -> void:
	super._build_wheels()
	# Orsetto kicks up dust rather than tyre smoke
	for s in _smoke:
		var grad := Gradient.new()
		grad.set_color(0, Color(0.78, 0.72, 0.6, 0.5))
		grad.set_color(1, Color(0.8, 0.75, 0.65, 0.0))
		s.color_ramp = grad
		s.amount = 24


func _dusty_now() -> bool:
	return vehicle.current_surface in DUST_SURFACES and absf(vehicle.forward_speed) > 9.0 and vehicle.water_depth < 0.05


func _build_lights() -> void:
	for x: float in [-0.52, 0.52]:
		var l := SpotLight3D.new()
		l.position = Vector3(x, 0.24, -1.75)
		l.spot_range = 38.0
		l.spot_angle = 32.0
		l.spot_attenuation = 0.8
		l.light_energy = 3.0
		l.light_color = Color(1.0, 0.94, 0.8)
		l.shadow_enabled = false
		l.rotation.x = deg_to_rad(-6.0)
		_body_pivot.add_child(l)
		_headlights.append(l)
	_bar_light = SpotLight3D.new()
	_bar_light.position = Vector3(0, 1.0, -0.6)
	_bar_light.spot_range = 85.0
	_bar_light.spot_angle = 22.0
	_bar_light.light_energy = 5.0
	_bar_light.light_color = Color(1.0, 0.98, 0.9)
	_bar_light.rotation.x = deg_to_rad(-4.0)
	_body_pivot.add_child(_bar_light)
	# fog lamps: wide, short and low, aimed at the verge
	for x: float in [-0.5, 0.5]:
		var f := SpotLight3D.new()
		f.position = Vector3(x, -0.2, -1.8)
		f.spot_range = 22.0
		f.spot_angle = 55.0
		f.light_energy = 2.2
		f.light_color = Color(1.0, 0.86, 0.5)
		f.rotation.x = deg_to_rad(-12.0)
		f.rotation.y = deg_to_rad(10.0 if x < 0 else -10.0)
		_body_pivot.add_child(f)
		_fog_lights.append(f)


func _build_splash() -> void:
	_splash = CPUParticles3D.new()
	_splash.local_coords = false
	_splash.emitting = false
	_splash.amount = 40
	_splash.lifetime = 0.6
	var qm := QuadMesh.new()
	qm.size = Vector2(0.5, 0.5)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _soft_dot()
	m.proximity_fade_enabled = true
	m.proximity_fade_distance = 0.4
	qm.material = m
	_splash.mesh = qm
	_splash.direction = Vector3(0, 1, 0)
	_splash.spread = 60.0
	_splash.initial_velocity_min = 2.0
	_splash.initial_velocity_max = 5.0
	_splash.gravity = Vector3(0, -12, 0)
	_splash.color = Color(0.85, 0.92, 0.95, 0.7)
	_splash.position = Vector3(0, -0.3, -1.6)
	add_child(_splash)


func _refresh_parts() -> void:
	for id in _parts:
		(_parts[id] as Node3D).visible = vehicle.loadout.has(id)


func _process(dt: float) -> void:
	super._process(dt)
	if vehicle == null:
		return
	# headlights: energy follows the lights part, flicker when damaged
	var health := vehicle.condition.part("lights")
	var on := vehicle.lights_on and health > 0.05
	var e := 1.0
	if on and health < 0.5:
		_flicker_t += dt
		e = 0.4 + 0.6 * float(sin(_flicker_t * 37.0) * sin(_flicker_t * 11.0) > -0.3)
	for l in _headlights:
		l.visible = on
		l.light_energy = 3.0 * health * e
	_bar_light.visible = on and vehicle.loadout.has("light_bar")
	_head_mat.emission_energy_multiplier = (2.5 * e) if on else 0.2
	_bar_mat.emission_energy_multiplier = 3.0 if _bar_light.visible else 0.1
	var fog_on := on and vehicle.loadout.has("fog_lamps")
	for f in _fog_lights:
		f.visible = fog_on
	_fog_mat.emission_energy_multiplier = 2.5 if fog_on else 0.1
	# the floating stone glows while it lifts
	_stone_glow = move_toward(_stone_glow, 1.0 if vehicle.flying else 0.0, dt * 3.0)
	if _stone_mat:
		_stone_mat.emission_energy_multiplier = 0.2 + 3.0 * _stone_glow
		_stone_light.light_energy = 2.0 * _stone_glow
		_stone_light.visible = _stone_glow > 0.01
	# water splash
	_splash.emitting = vehicle.water_depth > 0.08 and absf(vehicle.forward_speed) > 2.0
	_splash.speed_scale = clampf(absf(vehicle.forward_speed) / 10.0, 0.6, 1.6)
	# bent suspension makes the body sit crooked
	_body_pivot.rotation.z += (1.0 - vehicle.condition.part("suspension")) * 0.05

## Headless checks for the Milestone 1 slice: Orsetto on real terrain, surfaces,
## water and flooding, snorkel, fuel and limp mode, landing damage, wind.
##   godot --headless --path . -s res://tests/slice_test.gd
extends SceneTree

var game: Node
var car: ArcadeVehicle
var world: SliceWorld
var t := 0.0
var phase := -1
var phase_t := 0.0
var log_t := 0.0
var results := []
var deep_spot := Vector3.ZERO
var magredi_spot := Vector3.ZERO
var max_speed := 0.0

# name, seconds, setup callable name, actions
var phases := [
	["spawn settle", 2.0, "", []],
	["accelerate on asphalt", 14.0, "", ["accelerate"]],
	["magredi run", 8.0, "to_magredi", ["accelerate"]],
	["deep water, stock", 5.0, "to_deep", ["accelerate"]],
	["deep water, snorkel", 5.0, "to_deep_snorkel", ["accelerate"]],
	["out of fuel", 6.0, "empty_tank", ["accelerate"]],
	["hard landing", 3.0, "drop", []],
]


func _initialize() -> void:
	game = load("res://scenes/slice.tscn").instantiate()
	root.add_child(game)


func _physics_process(dt: float) -> bool:
	if car == null:
		car = game.car
		world = game.world
		if car == null:
			return false
		_find_spots()
		_start(0)
		return false
	t += dt
	phase_t += dt
	var p: Array = phases[phase]
	for a in ["accelerate", "brake", "steer_left", "steer_right", "drift"]:
		if a in p[3]:
			Input.action_press(a)
		else:
			Input.action_release(a)
	max_speed = maxf(max_speed, car.get_speed_kmh())
	log_t += dt
	if log_t >= 1.0:
		log_t = 0.0
		print("  t=%4.1f kmh=%5.1f surf=%-10s water=%.2f gnd=%d y=%6.2f fuel=%5.2f limp=%s flooded=%s susp=%.2f" % [
			phase_t, car.get_speed_kmh(), Surfaces.NAMES[car.current_surface], car.water_depth, car.grounded_count,
			car.global_position.y, car.condition.fuel, car.limp, car.condition.flooded, car.condition.part("suspension")])
	if phase_t >= p[1]:
		results.append("%s: max %.0f km/h, end %.0f km/h, surface %s, limp %s, flooded %s, suspension %.2f" % [
			p[0], max_speed, car.get_speed_kmh(), Surfaces.NAMES[car.current_surface], car.limp, car.condition.flooded, car.condition.part("suspension")])
		if phase + 1 >= phases.size():
			print("\n== RESULTS")
			for r in results:
				print("  ", r)
			print("  wind at car: %s (strength %.2f)" % [world.wind_at(car.global_position, car.sim_time), world.wind_strength])
			print("  pois: ", world.meta.pois)
			quit()
			return false
		_start(phase + 1)
	return false


func _start(i: int) -> void:
	phase = i
	phase_t = 0.0
	max_speed = 0.0
	var p: Array = phases[i]
	print("\n=== ", p[0])
	if p[2] != "":
		call(p[2])


func _find_spots() -> void:
	# deep water nearest the hamlet, and magredi near the monolith
	var best := INF
	var hp := car.global_position
	for z in range(-1000, 1000, 6):
		for x in range(-1000, 1000, 6):
			var s := world.surface_at(x, z)
			# inside a real channel: deep water all around, not a tiny pocket
			if s == Surfaces.DEEP_WATER and world.surface_at(x + 5, z) == s and world.surface_at(x - 5, z) == s \
					and world.surface_at(x, z + 5) == s and world.surface_at(x, z - 5) == s:
				var d := Vector2(x - hp.x, z - hp.z).length()
				if d < best:
					best = d
					deep_spot = Vector3(x, 0, z)
	var m: Dictionary = world.poi("monolith")
	magredi_spot = Vector3(m.x + 40.0, 0, m.z + 40.0)
	print("deep water at %s (%.0f m from hamlet), magredi at %s" % [deep_spot, best, magredi_spot])


func _teleport(pos: Vector3, yaw := 0.0, up := 1.0) -> void:
	var s := car.get_state()
	pos.y = world.height_at(pos.x, pos.z) + up
	s.transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	s.linear_velocity = Vector3.ZERO
	s.angular_velocity = Vector3.ZERO
	car.set_state(s)
	game.streamer.prime(pos)


func to_magredi() -> void:
	_teleport(magredi_spot, 0.6)


func to_deep() -> void:
	car.repair_all()
	_teleport(deep_spot)


func to_deep_snorkel() -> void:
	car.repair_all()
	car.set_loadout("snorkel", true)
	_teleport(deep_spot)


func empty_tank() -> void:
	car.repair_all()
	car.condition.fuel = 0.05
	_teleport(Vector3(game.landmarks.spawn.origin.x, 0, game.landmarks.spawn.origin.z), 0.0)


func drop() -> void:
	car.repair_all()
	car.condition.fuel = 10.0
	_teleport(magredi_spot, 0.0, 14.0)

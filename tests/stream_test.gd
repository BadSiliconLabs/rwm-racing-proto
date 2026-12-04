## Streaming check: time chunk builds, then drive fast across many chunk
## boundaries and make sure the car never loses the ground.
##   godot --headless --path . -s res://tests/stream_test.gd
extends SceneTree

var game: Node
var car: ArcadeVehicle
var t := 0.0
var lowest_clearance := INF
var fell := false
var start := Vector3.ZERO


func _initialize() -> void:
	game = load("res://scenes/slice.tscn").instantiate()
	root.add_child(game)


func _physics_process(dt: float) -> bool:
	if car == null:
		car = game.car
		if car == null:
			return false
		var s: TerrainStreamer = game.streamer
		var t0 := Time.get_ticks_usec()
		for i in 20:
			s._build_terrain_mesh(Vector2i(4 + i % 5, 4 + i / 5), 1).free()
		print("terrain chunk (64x64, full detail): %.2f ms" % ((Time.get_ticks_usec() - t0) / 20000.0))
		t0 = Time.get_ticks_usec()
		for i in 20:
			s._build_collision(Vector2i(4 + i % 5, 4 + i / 5)).free()
		print("collision chunk: %.2f ms" % ((Time.get_ticks_usec() - t0) / 20000.0))
		t0 = Time.get_ticks_usec()
		var n := 0
		for i in 20:
			var tr := s._build_trees(Vector2i(4 + i % 5, 4 + i / 5))
			if tr:
				tr.free()
				n += 1
		print("tree chunk: %.2f ms" % ((Time.get_ticks_usec() - t0) / 20000.0))
		# fast straight line across the map, boosted up to 40 m/s
		var st := car.get_state()
		var p := Vector3(-900, 0, -300)
		p.y = game.world.height_at(p.x, p.z) + 1.0
		st.transform = Transform3D(Basis(Vector3.UP, -PI * 0.5), p)
		st.linear_velocity = Vector3(40, 0, 0)
		car.set_state(st)
		game.streamer.prime(p)
		start = p
		return false
	t += dt
	car.input.throttle = 1.0
	# keep it fast and straight so it crosses a chunk every ~3 s
	var v := car.linear_velocity
	car.linear_velocity = Vector3(40.0, v.y, 0.0)
	var g: float = game.world.height_at(car.global_position.x, car.global_position.z)
	lowest_clearance = minf(lowest_clearance, car.global_position.y - g)
	if car.global_position.y < g - 2.0:
		fell = true
	if t > 40.0 or car.global_position.x > 950.0:
		print("drove %.0f m in %.1f s; lowest body clearance above terrain %.2f m; fell through: %s; visual chunks %d; collision chunks %d" % [
			car.global_position.x - start.x, t, lowest_clearance, fell, game.streamer._visual.size(), game.streamer._collision.size()])
		quit()
	return false

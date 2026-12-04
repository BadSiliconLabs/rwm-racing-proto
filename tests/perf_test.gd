## Frame-time check while driving fast across chunk boundaries (finds hitches).
##   godot --headless --path . -s res://tests/perf_test.gd
extends SceneTree
var game; var car; var t := 0.0; var last := 0; var frames := PackedFloat32Array(); var phys_max := 0.0
var spikes := []
var mode := ""
func _initialize():
	var a := OS.get_cmdline_user_args()
	if a.size() > 0: mode = a[0]
	game = load("res://scenes/slice.tscn").instantiate(); root.add_child(game)
func _physics_process(dt):
	if game.car == null: return false
	if car == null:
		car = game.car
		var st = car.get_state()
		var p := Vector3(-900, 0, 200); p.y = game.world.height_at(p.x, p.z) + 1.0
		st.transform = Transform3D(Basis(Vector3.UP, -PI * 0.5), p); st.linear_velocity = Vector3(30, 0, 0)
		car.set_state(st); game.streamer.prime(p)
		if mode == "noaudio":
			car.get_node("EngineAudio").set_process(false); car.get_node("Radio").set_process(false)
		if mode == "noui":
			game.dashboard.set_process(false); game.dashboard.visible = false; game.map_view.set_process(false)
		return false
	var v = car.linear_velocity; car.linear_velocity = Vector3(30.0, v.y, 0.0)
	return false
func _process(dt):
	if car == null: return false
	var now := Time.get_ticks_usec()
	if last > 0:
		var ms := (Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
		frames.append(ms)
		if ms > 4.0: spikes.append([snappedf(t, 0.1), snappedf(ms, 0.1), car.global_position.x])
	last = now
	t += dt
	if t > 25.0:
		var a := Array(frames); a.sort()
		print("frames %d  median %.2f ms  p99 %.2f ms  max %.2f ms  spikes>4ms %d" % [a.size(), a[a.size()/2], a[int(a.size()*0.99)], a[-1], spikes.size()])
		print("first spikes (t, ms, x): ", spikes.slice(0, 12))
		quit()
	return false

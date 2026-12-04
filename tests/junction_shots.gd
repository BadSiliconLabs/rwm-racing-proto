## Top-down-ish views of several junctions using the free camera.
##   godot --path . -s res://tests/junction_shots.gd -- <out_dir>
extends SceneTree
var game; var out := "user://"; var list := []; var i := -1; var timer := 0.0
func _initialize():
	var a := OS.get_cmdline_user_args()
	if a.size() > 0: out = a[0]
	game = load("res://scenes/slice.tscn").instantiate(); root.add_child(game)
func _physics_process(dt):
	if game.car == null: return false
	if list.is_empty():
		var js: Array = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "junctions.json"))
		var sp: Vector3 = game.landmarks.spawn.origin
		js.sort_custom(func(x, y): return Vector2(x.x - sp.x, x.z - sp.z).length() < Vector2(y.x - sp.x, y.z - sp.z).length())
		list = js.slice(0, 6)
		game.time_weather.hours = 12.0
		game.time_weather.paused = true
		game.toggle_free_camera()
		_next()
		return false
	timer -= dt
	if timer <= 0.0:
		root.get_texture().get_image().save_png("%s/junction_%d.png" % [out, i]); print("saved ", i)
		_next()
	return false
func _next():
	i += 1
	if i >= list.size(): quit(); return
	var j: Dictionary = list[i]
	var target := Vector3(j.x, j.y, j.z)
	game.free_cam.global_position = target + Vector3(0, 22, 16)
	game.free_cam._yaw = 0.0
	game.free_cam._pitch = -0.95
	game.streamer.view_anchor = game.free_cam
	game.streamer.prime(target)
	timer = 1.2

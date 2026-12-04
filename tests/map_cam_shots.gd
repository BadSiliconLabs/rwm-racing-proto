## Screenshots of the map (full + zoomed) and the free camera.
##   godot --path . -s res://tests/map_cam_shots.gd -- <out_dir>
extends SceneTree
var game; var t := 0.0; var out := "user://"; var step := 0
func _initialize():
	var a := OS.get_cmdline_user_args()
	if a.size() > 0: out = a[0]
	game = load("res://scenes/slice.tscn").instantiate(); root.add_child(game)
func _shot(n):
	root.get_texture().get_image().save_png("%s/%s.png" % [out, n]); print("saved ", n)
func _physics_process(dt):
	if game.car == null: return false
	t += dt
	if step == 0 and t > 1.0:
		game.map_view.visible = true; step = 1
	elif step == 1 and t > 1.6:
		_shot("map_full"); game.map_view.zoomed = true; step = 2
	elif step == 2 and t > 2.2:
		_shot("map_zoom"); game.map_view.visible = false; game.toggle_free_camera(); step = 3
	elif step == 3:
		Input.action_release("accelerate")
		# fly up and back, look down at the hamlet
		game.free_cam.global_position += Vector3(0, 9, 7) * dt
		game.free_cam._pitch = -0.45
		if t > 6.0:
			_shot("free_camera"); quit()
	return false

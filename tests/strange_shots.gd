## Screenshots: a tree falling in front of the forestry bar, and Orsetto flying.
##   godot --path . -s res://tests/strange_shots.gd -- <out_dir>
extends "res://tests/strange_parts_test.gd"
var out := ""; var shot_step := 0; var shot_t := 0.0
func _initialize():
	out = OS.get_cmdline_user_args()[0]
	super._initialize()
func _physics_process(dt):
	var r = super._physics_process(dt)
	if game.car == null: return false
	shot_t += dt
	game.time_weather.hours = 16.0
	if shot_step == 0 and game.world.felled.size() > 0:
		shot_step = 1; shot_t = 0.0
	elif shot_step == 1 and shot_t > 0.9:
		root.get_texture().get_image().save_png(out + "/x1_tree_falls.png"); shot_step = 2
	elif shot_step == 2 and step == 4 and t - mark > 2.0:
		root.get_texture().get_image().save_png(out + "/x2_flying.png"); shot_step = 3
	return r

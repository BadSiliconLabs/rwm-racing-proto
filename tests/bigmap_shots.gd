## Screenshots of the grown map: the in-game map, the hills, the gorge, the far plain.
##   godot --path . -s res://tests/bigmap_shots.gd -- <out_dir>
extends SceneTree
var game; var t := 0.0; var out := "user://"; var step := 0; var mark := 0.0
var spots := [["b02_prealps_road", Vector2(380, -1650)], ["b03_san_daniele_hills", Vector2(1500, -700)], ["b04_south_plain", Vector2(300, 1600)], ["b05_cellina_west", Vector2(-1500, -300)]]
func _initialize():
	var a := OS.get_cmdline_user_args()
	if a.size() > 0: out = a[0]
	game = load("res://scenes/slice.tscn").instantiate(); root.add_child(game)
func _shot(n):
	root.get_texture().get_image().save_png("%s/%s.png" % [out, n]); print("saved ", n)
func _road_near(p: Vector2) -> Transform3D:
	var roads = JSON.parse_string(FileAccess.get_file_as_string("res://data/slice/roads.json"))
	var best := INF; var bp := Vector3.ZERO; var bd := Vector3.FORWARD
	for r in roads:
		var a: Array = r.p
		for i in range(0, a.size() / 3 - 3, 3):
			var q := Vector3(a[i * 3], a[i * 3 + 1], a[i * 3 + 2])
			var d := Vector2(q.x - p.x, q.z - p.y).length()
			if d < best:
				best = d; bp = q
				bd = Vector3(a[i * 3 + 9] - q.x, 0, a[i * 3 + 11] - q.z).normalized()
	return Transform3D(Basis.looking_at(bd, Vector3.UP), bp + Vector3.UP)
func _go(p: Vector2):
	var xf := _road_near(p)
	game._teleport(xf)
	game.time_weather.hours = 15.0
func _physics_process(dt):
	if game.car == null: return false
	t += dt
	match step:
		0:
			if t > 1.0:
				game.map_view.visible = true; step = 1; mark = t
		1:
			if t - mark > 0.6:
				_shot("b01_map"); game.map_view.visible = false; step = 2; mark = t; _go(spots[0][1])
		_:
			var i: int = step - 2
			if t - mark > 3.5:
				_shot(spots[i][0])
				if i + 1 >= spots.size():
					quit(); return false
				step += 1; mark = t; _go(spots[i + 1][1])
	return false

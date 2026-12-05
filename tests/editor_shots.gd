## Screenshots of the map editor with a few edits of each kind (not saved).
##   godot --path . -s res://tests/editor_shots.gd -- <out_dir>
extends SceneTree
var ed; var t := 0.0; var out := "user://"; var step := 0
func _initialize():
	var a := OS.get_cmdline_user_args()
	if a.size() > 0: out = a[0]
	ed = load("res://editor/map_editor.tscn").instantiate(); root.add_child(ed)
func _shot(n):
	root.get_texture().get_image().save_png("%s/%s.png" % [out, n]); print("saved ", n)
func _process(dt):
	t += dt
	if step == 0 and t > 1.0:
		_shot("e01_full"); step = 1
		var h: Dictionary = ed.meta.pois.hamlet
		ed.cam.position = Vector2(h.x, h.z); ed.cam.zoom = Vector2(2.0, 2.0); ed._view_changed()
		# a few edits of each kind around the hamlet
		var c := Vector2(h.x, h.z)
		ed.edits.terrain.append({"op": "raise", "x": c.x + 120, "z": c.y - 80, "r": 30, "s": 6})
		ed.edits.terrain.append({"op": "lower", "x": c.x - 150, "z": c.y - 30, "r": 25, "s": 4})
		ed.edits.terrain.append({"op": "flatten", "x": c.x + 60, "z": c.y - 120, "r": 20, "s": 1, "h": 18})
		ed.edits.surface.append({"x": c.x - 120, "z": c.y + 90, "r": 35, "c": 7})
		ed.edits.water.append({"x": c.x - 60, "z": c.y - 120, "r": 18, "on": true})
		ed.edits.crops.append({"x": c.x + 150, "z": c.y + 120, "r": 25, "t": 1})
		ed.edits.roads_add.append({"kind": "track", "pts": [[c.x - 30, c.y + 30], [c.x - 90, c.y + 60], [c.x - 160, c.y + 40]]})
		ed.edits.roads_remove.append({"x": c.x + 100, "z": c.y + 40, "r": 8})
		ed.edits.buildings_add.append({"x": c.x + 40, "z": c.y + 60, "w": 9, "d": 12, "yaw": 0.4, "k": 0})
		ed.edits.trees_add.append({"x": c.x - 20, "z": c.y - 60, "kind": 0})
		ed.edits.caches["snorkel"] = {"x": c.x + 30, "z": c.y - 40}
		ed._compute_caches()
		ed._rebuild_preview()
		ed.set_tool("raise")
	elif step == 1 and t > 2.0:
		_shot("e02_hamlet_edits"); step = 2
		ed.map_mat.set_shader_parameter("mode", 2)
	elif step == 2 and t > 2.6:
		_shot("e03_height_view"); step = 3
		ed.map_mat.set_shader_parameter("mode", 1)
	elif step == 3 and t > 3.2:
		_shot("e04_surface_view"); quit()

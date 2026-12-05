## Map editor logic without the mouse: edits, move, erase, undo, preview, go to place.
##   godot --headless --path . -s res://tests/editor_test.gd
extends SceneTree
var ed; var fails := 0; var done := false
func _initialize():
	ed = load("res://editor/map_editor.tscn").instantiate(); root.add_child(ed)
func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok: fails += 1
func _process(_d):
	if done or ed.meta.is_empty(): return false
	done = true
	var c := Vector2(ed.meta.pois.hamlet.x, ed.meta.pois.hamlet.z)
	ed.cam.zoom = Vector2(2, 2)
	ed._push_undo()
	ed.edits.buildings_add.append({"x": c.x + 50, "z": c.y, "w": 8, "d": 9, "yaw": 0, "k": 0})
	ed.edits.roads_add.append({"kind": "track", "pts": [[c.x, c.y + 40], [c.x + 30, c.y + 60]]})
	var h0: float = ed.height_at(c.x - 80, c.y)
	ed.edits.terrain.append({"op": "raise", "x": c.x - 80, "z": c.y, "r": 20, "s": 3})
	ed._rebuild_preview()
	_check(absf(ed.height_at(c.x - 80, c.y) - h0 - 3.0) < 0.05, "raise previews +3 m at the centre")
	var pick: Array = ed._pick_edit(Vector2(c.x + 50.5, c.y))
	_check(pick.size() == 3 and pick[0] == "buildings_add", "pick the added building")
	ed._moving = pick
	ed._move_to(Vector2(c.x + 70, c.y + 5))
	_check(absf(ed.edits.buildings_add[0].x - (c.x + 70)) < 0.2, "drag moves it")
	ed._moving = ed._pick_edit(Vector2(c.x + 30, c.y + 60))
	ed._move_to(Vector2(c.x + 35, c.y + 70))
	_check(absf(ed.edits.roads_add[0].pts[1][1] - (c.y + 70)) < 0.2, "drag a road point")
	ed._moving = []
	var n: int = ed._edit_count()
	ed._erase_near(Vector2(c.x + 70, c.y + 5))
	_check(ed._edit_count() == n - 1, "erase removes one edit")
	ed.undo()
	_check(ed._edit_count() == n, "undo brings it back")
	ed._goto_place("dignano")
	_check(ed.cam.position.distance_to(c) > 100.0, "go to place moves the view")
	print("EDITOR TEST %s (%d failures)" % ["PASSED" if fails == 0 else "FAILED", fails]); quit()
	return false

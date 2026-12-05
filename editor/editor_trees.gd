## Trees for the map editor: drawn only when zoomed in, only in view.
extends Node2D

var ed
var view_rect := Rect2()
var zoom := 1.0


func _draw() -> void:
	if ed == null or not ed.layers.trees or zoom < 1.2:
		return
	var t: PackedFloat32Array = ed.trees
	var cols := [Color(0.15, 0.45, 0.2), Color(0.2, 0.5, 0.15), Color(0.45, 0.5, 0.25)]
	var r := view_rect.grow(10.0)
	for i in range(0, t.size(), 4):
		var x := t[i]
		var z := t[i + 1]
		if x < r.position.x or z < r.position.y or x > r.end.x or z > r.end.y:
			continue
		draw_circle(Vector2(x, z), 1.6 * t[i + 3], cols[clampi(int(t[i + 2]), 0, 2)])

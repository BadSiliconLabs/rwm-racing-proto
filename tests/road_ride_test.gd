## Drives along the longest road with a simple follow-the-line autopilot and
## measures ride smoothness: surface under the wheels, vertical jolts, airtime.
##   godot --headless --path . -s res://tests/road_ride_test.gd
extends SceneTree
var game; var car: ArcadeVehicle; var pts: Array[Vector3] = []; var t := 0.0; var i_near := 0
var vy_prev := 0.0; var jolts := PackedFloat32Array(); var airborne := 0; var frames := 0; var on_asphalt := 0
var road_gap := PackedFloat32Array()
var big := []
func _initialize():
	game = load("res://scenes/slice.tscn").instantiate(); root.add_child(game)
func _physics_process(dt):
	if game.car == null: return false
	if car == null:
		car = game.car
		var roads: Array = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "roads.json"))
		var best = null
		for r in roads:
			if r.k != "track" and r.br.is_empty() and (best == null or r.p.size() > best.p.size()): best = r
		var p: Array = best.p
		for k in range(0, p.size(), 3): pts.append(Vector3(p[k], p[k + 1], p[k + 2]))
		var a := pts[5]; var b := pts[8]; var d := b - a
		var st := car.get_state()
		st.transform = Transform3D(Basis(Vector3.UP, atan2(-d.x, -d.z)), a + Vector3(0, 0.8, 0))
		car.set_state(st); game.streamer.prime(a)
		print("road ", best.k, " length %.0f m" % (pts.size() * 2.0))
		return false
	t += dt
	if t < 1.0: return false
	# autopilot: aim 12 m ahead on the road, hold ~22 m/s
	var p := car.global_position
	var best_d := INF
	for k in range(maxi(0, i_near - 5), mini(pts.size(), i_near + 40)):
		var dd := Vector2(pts[k].x - p.x, pts[k].z - p.z).length()
		if dd < best_d: best_d = dd; i_near = k
	if i_near >= pts.size() - 8:
		_report(); return false
	var aim := pts[mini(i_near + 6, pts.size() - 1)]
	var to := aim - p; to.y = 0
	var f := -car.global_basis.z; f.y = 0
	var ang := f.normalized().signed_angle_to(to.normalized(), Vector3.UP)
	car.input.steer = clampf(-ang * 2.0, -1, 1)
	car.input.throttle = 1.0 if car.forward_speed < 22.0 else 0.0
	car.input.brake = 0.0
	var gp: Node = game.car.get_node("LocalInput"); gp.set_physics_process(false)
	frames += 1
	if car.grounded_count == 0: airborne += 1
	if car.current_surface == Surfaces.ASPHALT: on_asphalt += 1
	var vy: float = car.linear_velocity.y
	var jolt: float = absf(vy - vy_prev) / dt
	jolts.append(jolt)
	if jolt > 10.0:
		var surf := []
		for w in car.wheels: surf.append(w.surface_override)
		big.append("%.0f m @ i%d surf %s gnd %d speed %.0f" % [jolt, i_near, str(surf), car.grounded_count, car.forward_speed])
	vy_prev = vy
	# how far the wheels ride below the visible road surface
	for w in car.wheels:
		if w.grounded: road_gap.append(pts[i_near].y + 0.05 - w.contact_point.y)
	if t > 90.0: _report()
	return false
func _report():
	var j := Array(jolts); j.sort()
	var g := Array(road_gap); g.sort()
	print("drove %.0f m in %.1f s  asphalt %.0f%%  airborne frames %d" % [i_near * 2.0, t, 100.0 * on_asphalt / maxi(frames, 1), airborne])
	print("vertical accel  median %.2f  p99 %.2f  max %.2f m/s^2" % [j[j.size() / 2], j[int(j.size() * 0.99)], j[-1]])
	print("big jolts: ", big.slice(0, 10))
	print("wheel contact below road surface: median %.3f m  p95 %.3f m" % [g[g.size() / 2], g[int(g.size() * 0.95)]])
	quit()

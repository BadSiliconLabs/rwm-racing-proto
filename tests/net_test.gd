## Two game instances on this machine play a round:
##   godot --headless --path . -s res://tests/net_test.gd -- host
##   godot --headless --path . -s res://tests/net_test.gd -- client
## The host waits for the client, starts a round (zone around Spilimbergo, short
## head start, frequent pings); whoever is the hunter drives into the hider.
## Checks: lobby sync, both cars move on the other screen, the tag, infection,
## the hunters' win, and the return to the lobby.
extends SceneTree

var role := "host"
var t := 0.0
var step := 0
var mark := 0.0
var fails := 0
var saw_remote_move := false
var start_pos := Vector3.ZERO
var net: Node            # the Net autoload (looked up at run time: tests compile before autoloads)


var shots := ""
var _shot_done := {}


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		role = a[0]
	if a.size() > 1:
		shots = a[1]


## Screenshot once per name (only when an output folder is given).
func _shot(n: String) -> void:
	if shots == "" or _shot_done.has(n):
		return
	_shot_done[n] = true
	root.get_texture().get_image().save_png("%s/%s_%s.png" % [shots, role, n])
	print("[%s] starting" % role)


func _check(ok: bool, what: String) -> void:
	print("[%s] %s %s" % [role, "ok  " if ok else "FAIL", what])
	if not ok:
		fails += 1


func _game():
	var s := current_scene
	return s if s and s.has_method("place_local") else null


func _quit() -> void:
	print("[%s] NET TEST %s (%d failures)" % [role, "PASSED" if fails == 0 else "FAILED", fails])
	quit(0 if fails == 0 else 1)


func _process(dt: float) -> bool:
	if net == null:
		net = root.get_node("Net")
	t += dt
	if t > 150.0:
		_check(false, "finished in time (stuck at step %d)" % step)
		_quit()
		return false
	match step:
		0:
			net.my_name = role.capitalize()
			if role == "host":
				_check(net.host_game() == OK, "hosting")
				net.settings.area = "zone"
				net.settings.zone_centre = "Spilimbergo"
				net.settings.zone_radius = 500.0
				net.settings.headstart = 3
				net.settings.round_minutes = 2
				net.settings.ping_every = 5
				step = 1
			else:
				net.listen_for_hosts(true)
				step = 10
			mark = t
		10:
			# the client finds the game on the network, then joins it
			if not net.hosts.is_empty():
				var ip: String = net.hosts.keys()[0]
				_check(true, "found %s's game on the network at %s" % [net.hosts[ip].name, ip])
				net.join_game(ip)
				step = 1
				mark = t
			elif t - mark > 8.0:
				_check(false, "found the game on the network")
				net.join_game("127.0.0.1")
				step = 1
				mark = t
		1:
			if net.players.size() == 2:
				_check(true, "both players in the lobby")
				_check(net.settings.zone_radius == 500.0, "settings reached everyone")
				step = 2
				mark = t
				if role == "host":
					if shots != "":
						var m: Node = load("res://scenes/menu.tscn").instantiate()
						root.add_child(m)
						current_scene = m
						step = 11          # screenshot the lobby first
					else:
						net.start_match.call_deferred()
			elif t - mark > 20.0:
				_check(false, "client joined")
				_quit()
		11:
			if t - mark > 1.5:
				_shot("1_lobby")
				net.start_match.call_deferred()
				step = 2
		2:
			var g = _game()
			if g and g.match_rules and g.match_rules.phase == MatchRules.Phase.HEADSTART:
				_check(true, "round started, my role: %s" % g.match_rules.my_role())
				_check(g.match_rules.roles.size() == 2 and g.match_rules.hiders().size() == 1, "one hunter, one hider")
				step = 3
				mark = t
		3:
			if t - mark > 1.2:
				_shot("2_headstart")
			var g = _game()
			if g.match_rules.phase == MatchRules.Phase.HUNT:
				step = 4
				mark = t
				var other: Node3D = g.remotes.values()[0]
				start_pos = other.global_position
		4:
			var g = _game()
			var other: Node3D = g.remotes.values()[0]
			if other.global_position.distance_to(start_pos) > 3.0:
				saw_remote_move = true
			if t - mark > 0.9 and t - mark < 1.0:
				_shot("3_hunt")
				g.map_view.visible = true
			if t - mark > 1.5 and t - mark < 1.6:
				_shot("4_map")
				g.map_view.visible = false
			if g.match_rules.my_role() == "hunter" and t - mark > 1.0 and t - mark < 1.1:
				# drive at the hider: start 25 m away, facing it
				var o := other.global_position
				var from := o + Vector3(25, 0, 0)
				g._teleport(Transform3D(Basis.looking_at(o - from, Vector3.UP), from))
			if g.match_rules.my_role() == "hunter" and t - mark > 2.5:
				Input.action_press("accelerate")
				var to: Vector3 = other.global_position - g.car.global_position
				to.y = 0.0
				var f: Vector3 = -g.car.global_basis.z
				f.y = 0.0
				var st := clampf(-f.normalized().signed_angle_to(to.normalized(), Vector3.UP) * 3.0, -1.0, 1.0)
				Input.action_release("steer_left")
				Input.action_release("steer_right")
				if st > 0.0:
					Input.action_press("steer_right", st)
				elif st < 0.0:
					Input.action_press("steer_left", -st)
				# missed it: line up again
				if to.length() > 40.0 and int(t * 10) % 50 == 0:
					var o2 := other.global_position
					var from2 := o2 + Vector3(25, 0, 0)
					g._teleport(Transform3D(Basis.looking_at(o2 - from2, Vector3.UP), from2))
			if g.match_rules.my_role() == "hider" and t - mark < 0.8:
				Input.action_press("accelerate")       # move a little so the other side sees it
			else:
				if g.match_rules.my_role() == "hider":
					Input.action_release("accelerate")
			if g.match_rules.phase == MatchRules.Phase.ENDED:
				Input.action_release("accelerate")
				_check(g.match_rules.result.get("winner") == "hunters", "the hider was caught: hunters win")
				_check(g.match_rules.hiders().is_empty(), "infection: everyone is a hunter now")
				_check(saw_remote_move, "the other player's car moved on my screen")
				step = 12
				mark = t
		12:
			if t - mark > 0.6:
				_shot("5_end")
				step = 5
				mark = t
			elif t - mark > 60.0:
				_check(false, "the hider got caught within a minute")
				_quit()
		5:
			var s := current_scene
			if s and s.name == "Menu":
				_check(net.is_online() and net.players.size() == 2, "back in the lobby together")
				step = 6
				mark = t
			elif t - mark > 25.0:
				_check(false, "back to the lobby")
				_quit()
		6:
			if t - mark > 1.0:
				if role == "host":
					net.leave()
				_quit()
	return false

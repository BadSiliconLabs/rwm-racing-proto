## One hide-and-seek round, "infection" style:
##   LOADING   everyone loads the map
##   HEADSTART hiders get away; hunters wait where they spawned
##   HUNT      a hunter bumping a hider catches them: the hider becomes a hunter.
##             Hiders' positions are pinged to the hunters every so often.
##             Hiders who stay outside the play zone too long are caught too.
##   ENDED     everyone caught (hunters win) or time up (survivors win)
## The host decides; everyone runs the same node (/root/Slice/Match) for RPCs.
class_name MatchRules
extends Node

enum Phase { LOADING, HEADSTART, HUNT, ENDED }
const OUT_GRACE := 10.0         ## seconds outside the zone before you count as caught
const TAG_RANGE := 9.0          ## host check: the two cars must really be this close
const BACK_TO_LOBBY := 12.0

var game                         ## slice_game
var phase := Phase.LOADING
var roles := {}                  ## peer id -> "hunter" | "hider"
var t_left := 0.0                ## seconds left in this phase
var hunt_time := 0.0
var round_secs := 600.0
var zone := {"kind": "map", "x": 0.0, "z": 0.0, "r0": 0.0, "r1": 0.0, "name": ""}
var pings := {}                  ## peer id -> {pos: Vector3, age: float}
var result := {}                 ## {winner, survivors: [names]}
var log_lines: Array[String] = []

var _loaded := {}
var _load_wait := 0.0
var _ping_t := 0.0
var _sync_t := 0.0
var _outside := 0.0
var _out_reported := false
var _tag_sent := {}
var _end_t := 0.0


func _ready() -> void:
	name = "Match"
	Net.players_changed.connect(_on_players_changed)


# --- helpers ---------------------------------------------------------------------------
func my_role() -> String:
	return roles.get(Net.my_id(), "")


func player_name(id: int) -> String:
	return str(Net.players.get(id, {}).get("name", "?"))


func hiders() -> Array:
	return roles.keys().filter(func(k): return roles[k] == "hider")


## Current radius of the play zone (INF on the whole map).
func radius() -> float:
	match zone.kind:
		"zone":
			return float(zone.r0)
		"shrink":
			return lerpf(float(zone.r0), float(zone.r1), clampf(hunt_time / maxf(round_secs, 1.0), 0.0, 1.0))
	return INF


func zone_centre() -> Vector3:
	return Vector3(float(zone.x), 0, float(zone.z))


func _say(text: String, secs := 3.0, big := false) -> void:
	log_lines.append(text)
	if log_lines.size() > 6:
		log_lines.pop_front()
	if game and game.hud:
		game.hud.show_message(text, secs, big)


# --- loading -----------------------------------------------------------------------------
## Called by the game once the local world is ready.
func local_ready() -> void:
	if Net.is_host():
		_on_loaded(1)
	else:
		_report_loaded.rpc_id(1)


@rpc("any_peer", "reliable")
func _report_loaded() -> void:
	if Net.is_host():
		_on_loaded(multiplayer.get_remote_sender_id())


func _on_loaded(id: int) -> void:
	_loaded[id] = true
	if phase == Phase.LOADING and _loaded.size() >= Net.players.size():
		_setup()


## Host: roles, play zone and spawn points, then the head start begins.
func _setup() -> void:
	var s: Dictionary = Net.settings
	var rng := RandomNumberGenerator.new()
	rng.seed = int(Net.match_info.get("seed", 1))
	var ids: Array = Net.players.keys().filter(func(i): return _loaded.has(i))
	ids.sort()
	for i in range(ids.size() - 1, 0, -1):          # shuffle
		var j := rng.randi_range(0, i)
		var tmp = ids[i]
		ids[i] = ids[j]
		ids[j] = tmp
	var n_hunt := clampi(int(s.hunters), 1, maxi(1, ids.size() - 1))
	var r := {}
	for k in ids.size():
		r[ids[k]] = "hunter" if k < n_hunt else "hider"
	# the play zone
	var z := {"kind": str(s.area), "x": 0.0, "z": 0.0, "r0": float(s.zone_radius), "r1": float(s.shrink_to), "name": ""}
	if z.kind != "map":
		var c := _comune(str(s.zone_centre))
		if c.is_empty():
			var all: Array = game.world.meta.get("comuni", [])
			c = all[rng.randi_range(0, all.size() - 1)] if not all.is_empty() else {"name": "", "x": 0.0, "z": 0.0}
		z.x = float(c.x)
		z.z = float(c.z)
		z.name = str(c.name)
	var spawns := _spawn_points(r, z, rng)
	_start.rpc(r, z, spawns, int(s.headstart), float(s.round_minutes) * 60.0)


func _comune(n: String) -> Dictionary:
	for c in game.world.meta.get("comuni", []):
		if str(c.name) == n:
			return c
	return {}


## Road points: hunters together near the middle, hiders spread out around.
func _spawn_points(r: Dictionary, z: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var roads = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "roads.json"))
	var centre := Vector2(float(z.x), float(z.z))
	var rad: float = float(z.r0) if z.kind != "map" else 2200.0
	var pts: Array = []           # [Vector2 pos, yaw]
	for road in roads:
		var p: Array = road.p
		for i in range(4, p.size() / 3 - 4, 6):
			var q := Vector2(p[i * 3], p[i * 3 + 2])
			if q.distance_to(centre) < rad * 0.85:
				var d := Vector2(p[i * 3 + 3] - p[i * 3 - 3], p[i * 3 + 5] - p[i * 3 - 1])
				pts.append([q, atan2(-d.x, -d.y)])
	var out := {}
	if pts.is_empty():
		pts.append([centre, 0.0])
	# hunters: the road point nearest the centre, then side by side along it
	pts.sort_custom(func(a, b): return a[0].distance_squared_to(centre) < b[0].distance_squared_to(centre))
	var hp: Vector2 = pts[0][0]
	var hyaw: float = pts[0][1]
	var k := 0
	for id in r:
		if r[id] == "hunter":
			var off := Vector2(cos(hyaw), -sin(hyaw)) * (k - 0.5) * 4.0 + Vector2(-sin(hyaw), -cos(hyaw)) * (k / 2) * 7.0
			out[id] = [hp.x + off.x, hp.y + off.y, hyaw]
			k += 1
	# hiders: random road points, far from the hunters and from each other
	var taken: Array[Vector2] = [hp]
	for id in r:
		if r[id] != "hider":
			continue
		var best = null
		for attempt in 200:
			var c: Array = pts[rng.randi_range(0, pts.size() - 1)]
			var q: Vector2 = c[0]
			var ok := q.distance_to(hp) > minf(rad * 0.35, 400.0)
			for t in taken:
				if q.distance_to(t) < minf(rad * 0.15, 150.0):
					ok = false
			if ok:
				best = c
				break
		if best == null:
			best = pts[rng.randi_range(0, pts.size() - 1)]
		taken.append(best[0])
		out[id] = [best[0].x, best[0].y, best[1]]
	return out


@rpc("authority", "call_local", "reliable")
func _start(r: Dictionary, z: Dictionary, spawns: Dictionary, headstart: int, secs: float) -> void:
	roles = r
	zone = z
	round_secs = secs
	hunt_time = 0.0
	phase = Phase.HEADSTART
	t_left = float(headstart)
	var me := Net.my_id()
	if spawns.has(me):
		var s: Array = spawns[me]
		game.place_local(Vector3(s[0], 0, s[1]), float(s[2]))
	game.apply_roles(roles)
	game.hold_local(my_role() == "hunter")
	if my_role() == "hunter":
		_say("YOU HUNT\nthe hiders have %d s to get away" % headstart, 6.0, true)
	else:
		_say("HIDE!\nthe hunters set off in %d s" % headstart, 6.0, true)
	if zone.kind != "map":
		_say("Play zone: %s, %d m around" % [zone.name, int(zone.r0)], 6.0)


# --- the round ---------------------------------------------------------------------------
func _process(dt: float) -> void:
	if phase == Phase.HEADSTART or phase == Phase.HUNT:
		t_left = maxf(0.0, t_left - dt)
	if phase == Phase.HUNT:
		hunt_time += dt
	for id in pings:
		pings[id].age += dt
	if not Net.is_host():
		return
	match phase:
		Phase.LOADING:
			_load_wait += dt
			if _load_wait > 45.0 and not _loaded.is_empty():
				_setup()          # someone is stuck loading: start without them
		Phase.HEADSTART:
			if t_left <= 0.0:
				_phase.rpc(Phase.HUNT, round_secs, 0.0)
		Phase.HUNT:
			var every := float(Net.settings.ping_every)
			if every > 0.0:
				_ping_t += dt
				# pings come twice as often in the last third
				if _ping_t >= (every * 0.5 if hunt_time > round_secs * 0.66 else every):
					_ping_t = 0.0
					var spots := {}
					for id in hiders():
						var c: Node3D = game.car_of(id)
						if c:
							spots[id] = [c.global_position.x, c.global_position.z]
					if not spots.is_empty():
						_ping.rpc(spots)
			if t_left <= 0.0:
				_finish("hiders")
		Phase.ENDED:
			_end_t += dt
			if _end_t > BACK_TO_LOBBY:
				_end_t = -1000.0
				Net.back_to_lobby()
	_sync_t += dt
	if _sync_t > 1.0 and phase != Phase.LOADING:
		_sync_t = 0.0
		_sync.rpc(phase, t_left, hunt_time)


@rpc("authority", "call_remote", "unreliable_ordered")
func _sync(p: int, left: float, ht: float) -> void:
	if p == phase:
		t_left = left
		hunt_time = ht


@rpc("authority", "call_local", "reliable")
func _phase(p: int, left: float, ht: float) -> void:
	phase = p as Phase
	t_left = left
	hunt_time = ht
	if phase == Phase.HUNT:
		game.hold_local(false)
		if my_role() == "hunter":
			_say("THE HUNT BEGINS\nbump a hider to catch them", 5.0, true)
		else:
			_say("THEY'RE COMING", 4.0, true)


@rpc("authority", "call_local", "reliable")
func _ping(spots: Dictionary) -> void:
	pings.clear()
	for id in spots:
		pings[id] = {"pos": Vector3(spots[id][0], 0, spots[id][1]), "age": 0.0}
	if my_role() == "hunter":
		_say("PING: %d hider%s on the map" % [spots.size(), "" if spots.size() == 1 else "s"], 4.0)
		game.show_pings(pings)
	elif pings.has(Net.my_id()):
		_say("You've been spotted. Move!", 4.0)


func _physics_process(dt: float) -> void:
	if phase != Phase.HUNT or game == null or game.car == null:
		return
	var me := Net.my_id()
	# bump to tag: contact between a hunter and a hider (either side reports it)
	for b in game.car.get_colliding_bodies():
		if b is ArcadeVehicle and b.has_meta("peer_id"):
			var other: int = b.get_meta("peer_id")
			var a: String = roles.get(me, "")
			var o: String = roles.get(other, "")
			if a != o and a != "" and o != "":
				var hider := me if a == "hider" else other
				var hunter := other if a == "hider" else me
				if Time.get_ticks_msec() - int(_tag_sent.get(hider, 0)) > 800:
					_tag_sent[hider] = Time.get_ticks_msec()
					if Net.is_host():
						_report_tag(hider, hunter)
					else:
						_report_tag.rpc_id(1, hider, hunter)
	# leaving the play zone
	if my_role() == "hider" and zone.kind != "map":
		var p: Vector3 = game.car.global_position
		var d := Vector2(p.x - float(zone.x), p.z - float(zone.z)).length()
		if d > radius():
			var before := int(_outside)
			_outside += dt
			if int(_outside) != before:
				_say("OUTSIDE THE ZONE: back in %d s" % maxi(0, int(OUT_GRACE - _outside)), 1.2, true)
			if _outside > OUT_GRACE and not _out_reported:
				_out_reported = true
				if Net.is_host():
					_out_of_zone(me)
				else:
					_report_out.rpc_id(1)
		else:
			_outside = 0.0


@rpc("any_peer", "reliable")
func _report_tag(hider: int, hunter: int) -> void:
	if not Net.is_host() or phase != Phase.HUNT:
		return
	if roles.get(hider) != "hider" or roles.get(hunter) != "hunter":
		return
	var a: Node3D = game.car_of(hider)
	var b: Node3D = game.car_of(hunter)
	if a and b and a.global_position.distance_to(b.global_position) > TAG_RANGE:
		return
	_caught.rpc(hider, hunter)


@rpc("any_peer", "reliable")
func _report_out() -> void:
	if Net.is_host():
		_out_of_zone(multiplayer.get_remote_sender_id())


func _out_of_zone(id: int) -> void:
	if phase == Phase.HUNT and roles.get(id) == "hider":
		_caught.rpc(id, 0)


@rpc("authority", "call_local", "reliable")
func _caught(hider: int, hunter: int) -> void:
	roles[hider] = "hunter"
	pings.erase(hider)
	game.apply_roles(roles)
	var left := hiders().size()
	if hider == Net.my_id():
		_say("CAUGHT!\nnow you hunt", 5.0, true)
	elif hunter == 0:
		_say("%s left the zone: now a hunter" % player_name(hider), 4.0)
	else:
		_say("%s caught %s" % [player_name(hunter), player_name(hider)], 4.0)
	if left > 0:
		_say("%d hider%s left" % [left, "" if left == 1 else "s"], 3.0)
	if Net.is_host() and left == 0:
		_finish("hunters")


func _finish(winner: String) -> void:
	var names: Array = []
	for id in hiders():
		names.append(player_name(id))
	_ended.rpc(winner, names)


@rpc("authority", "call_local", "reliable")
func _ended(winner: String, survivors: Array) -> void:
	phase = Phase.ENDED
	_end_t = 0.0
	result = {"winner": winner, "survivors": survivors}
	game.hold_local(true)
	if winner == "hunters":
		_say("EVERYONE CAUGHT\nthe hunters win", BACK_TO_LOBBY, true)
	else:
		_say("TIME!\n%s got away" % ", ".join(survivors), BACK_TO_LOBBY, true)


# --- players leaving -----------------------------------------------------------------------
func _on_players_changed() -> void:
	for id in roles.keys():
		if not Net.players.has(id):
			roles.erase(id)
			pings.erase(id)
			game.remove_remote(id)
	if phase == Phase.LOADING and Net.is_host() and _loaded.size() >= Net.players.size() and not _loaded.is_empty():
		_setup()
	if Net.is_host() and phase == Phase.HUNT:
		if hiders().is_empty():
			_finish("hunters")
		elif roles.values().count("hunter") == 0:
			_finish("hiders")

## Multiplayer on the local network (autoload "Net").
##
## One player hosts (ENet server); the others join by picking the game from the
## list (the host announces itself on the Wi-Fi every second) or by typing its
## IP. The host owns the lobby: player list, match settings, roles, timers and
## tags. Every player simulates their own car and sends its state ~30 times a
## second to everyone; other players' cars follow those snapshots.
extends Node

signal players_changed
signal settings_changed
signal hosts_changed
signal connection_ok
signal connection_failed
signal session_ended(reason: String)
signal car_state(peer_id: int, bytes: PackedByteArray)

const PORT := 47777
const DISCOVERY_PORT := 47778
const MAX_PLAYERS := 10
const CFG := "user://player.cfg"
const COLORS := [Color(0.72, 0.16, 0.12), Color(0.15, 0.35, 0.7), Color(0.95, 0.75, 0.15), Color(0.2, 0.55, 0.3),
	Color(0.92, 0.92, 0.88), Color(0.12, 0.12, 0.13), Color(0.55, 0.3, 0.6), Color(0.95, 0.5, 0.15)]
const AREAS := ["map", "zone", "shrink"]
const AREA_NAMES := ["Whole map", "Zone around a comune", "Shrinking zone"]
const TIMES := [[15.0, "Day"], [19.3, "Dusk"], [23.0, "Night"], [6.8, "Foggy dawn"]]

## peer id -> {name, color (html), loadout}
var players := {}
var settings := {
	"mode": "infection",       # the only mode for now
	"area": "zone",            # map | zone | shrink
	"zone_centre": "Spilimbergo",
	"zone_radius": 700.0,      # zone: fixed radius; shrink: starting radius
	"shrink_to": 150.0,
	"headstart": 90,           # seconds
	"round_minutes": 10,
	"hunters": 1,
	"ping_every": 45,          # seconds between hider pings (0 = never)
	"time": 0,                 # index into TIMES
}
var my_name := "Orsetto"
var my_color := 0
## Games heard on the network: ip -> {name, players, seen}
var hosts := {}
var in_match := false
## What the host decided when the match began: {seed}
var match_info := {}

var _announce: PacketPeerUDP
var _listen: PacketPeerUDP
var _announce_t := 0.0


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(func(): _drop(); connection_failed.emit())
	multiplayer.server_disconnected.connect(func(): _drop(); session_ended.emit("The host closed the game."))
	var c := ConfigFile.new()
	if c.load(CFG) == OK:
		my_name = c.get_value("player", "name", my_name)
		my_color = int(c.get_value("player", "color", my_color))


func save_profile() -> void:
	var c := ConfigFile.new()
	c.set_value("player", "name", my_name)
	c.set_value("player", "color", my_color)
	c.save(CFG)


func my_info() -> Dictionary:
	var lo := {}
	var p := PlayerProgress.new()
	if p.load_save():
		lo = p.loadout
	lo.erase("strange")                 # no flying in hide and seek
	return {"name": my_name, "color": COLORS[my_color % COLORS.size()].to_html(false), "loadout": lo}


func is_online() -> bool:
	return multiplayer.multiplayer_peer is ENetMultiplayerPeer \
		and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func is_host() -> bool:
	return is_online() and multiplayer.is_server()


func my_id() -> int:
	return multiplayer.get_unique_id() if is_online() else 1


# --- host / join / leave ------------------------------------------------------------
func host_game() -> Error:
	_drop()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, MAX_PLAYERS)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	players = {1: my_info()}
	_announce = PacketPeerUDP.new()
	_announce.set_broadcast_enabled(true)
	players_changed.emit()
	settings_changed.emit()
	return OK


func join_game(ip: String) -> Error:
	_drop()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip.strip_edges(), PORT)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	return OK


func leave() -> void:
	_drop()
	session_ended.emit("")


func _drop() -> void:
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	players.clear()
	in_match = false
	_announce = null


## The host's addresses on the local network, for typing in by hand.
func local_ips() -> Array[String]:
	var out: Array[String] = []
	for a in IP.get_local_addresses():
		if a.count(".") == 3 and not a.begins_with("127.") and not a.begins_with("169.254"):
			out.append(a)
	return out


# --- finding games on the Wi-Fi ----------------------------------------------------------
func listen_for_hosts(on: bool) -> void:
	if on and _listen == null:
		_listen = PacketPeerUDP.new()
		if _listen.bind(DISCOVERY_PORT) != OK:
			_listen = null
	elif not on and _listen != null:
		_listen.close()
		_listen = null
		hosts.clear()


func _process(dt: float) -> void:
	if _announce != null and is_host():
		_announce_t -= dt
		if _announce_t <= 0.0:
			_announce_t = 1.0
			var msg := ("ORSETTO|%s|%d|%d" % [my_name.replace("|", " "), players.size(), int(in_match)]).to_utf8_buffer()
			for target in ["255.255.255.255", "127.0.0.1"]:
				_announce.set_dest_address(target, DISCOVERY_PORT)
				_announce.put_packet(msg)
	if _listen != null:
		var changed := false
		while _listen.get_available_packet_count() > 0:
			var pkt := _listen.get_packet().get_string_from_utf8()
			var ip := _listen.get_packet_ip()
			var parts := pkt.split("|")
			if parts.size() >= 4 and parts[0] == "ORSETTO":
				if not hosts.has(ip):
					changed = true
				hosts[ip] = {"name": parts[1], "players": int(parts[2]), "playing": parts[3] == "1", "seen": Time.get_ticks_msec()}
		var now := Time.get_ticks_msec()
		for ip in hosts.keys():
			if now - int(hosts[ip].seen) > 4000:
				hosts.erase(ip)
				changed = true
		if changed:
			hosts_changed.emit()


# --- lobby -----------------------------------------------------------------------------
func _on_connected() -> void:
	_register.rpc_id(1, my_info())
	connection_ok.emit()


func _on_peer_connected(_id: int) -> void:
	pass       # the newcomer registers itself


func _on_peer_disconnected(id: int) -> void:
	if is_host():
		players.erase(id)
		_sync_players.rpc(players)


@rpc("any_peer", "reliable")
func _register(info: Dictionary) -> void:
	if not is_host():
		return
	var id := multiplayer.get_remote_sender_id()
	if in_match:
		_rejected.rpc_id(id, "A round is being played. Join when it is over.")
		return
	players[id] = info
	_sync_players.rpc(players)
	_sync_settings.rpc(settings)


@rpc("authority", "reliable")
func _rejected(reason: String) -> void:
	_drop()
	session_ended.emit(reason)


@rpc("authority", "call_local", "reliable")
func _sync_players(p: Dictionary) -> void:
	players = p
	players_changed.emit()


@rpc("authority", "call_local", "reliable")
func _sync_settings(s: Dictionary) -> void:
	settings = s
	settings_changed.emit()


## Host only: change a match setting for everyone.
func set_setting(key: String, value: Variant) -> void:
	if not is_host():
		return
	settings[key] = value
	_sync_settings.rpc(settings)


## Name / colour changed in the lobby.
func update_my_info() -> void:
	save_profile()
	if is_host():
		players[1] = my_info()
		_sync_players.rpc(players)
	elif is_online():
		_register.rpc_id(1, my_info())


# --- match -------------------------------------------------------------------------------
## Host only: everyone loads the map; the match itself (roles, spawns, timers)
## is run by MatchRules once all are in.
func start_match() -> void:
	if not is_host() or players.size() < 2:
		return
	_begin.rpc({"seed": randi()})


@rpc("authority", "call_local", "reliable")
func _begin(info: Dictionary) -> void:
	match_info = info
	in_match = true
	get_tree().change_scene_to_file("res://scenes/slice.tscn")


## Host only: everyone back to the lobby after the results.
func back_to_lobby() -> void:
	if is_host():
		_to_lobby.rpc()


@rpc("authority", "call_local", "reliable")
func _to_lobby() -> void:
	in_match = false
	get_tree().change_scene_to_file("res://scenes/menu.tscn")


## Car snapshots go to everyone (the host relays between players).
func send_car_state(bytes: PackedByteArray) -> void:
	if is_online():
		_car_state.rpc(bytes)


@rpc("any_peer", "unreliable_ordered", "call_remote", 1)
func _car_state(bytes: PackedByteArray) -> void:
	car_state.emit(multiplayer.get_remote_sender_id(), bytes)

## Main menu: Sandbox (drive the map on your own), Host a game, Join a game on
## the same Wi-Fi. Then the lobby: players, and the host's round settings.
extends Control

const GOLD := Color(0.95, 0.82, 0.3)

var _page: Control
var _status: Label
var _hosts_box: VBoxContainer
var _players_box: VBoxContainer
var _settings_box: VBoxContainer
var _start_btn: Button
var _comuni: Array = []


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.09, 0.1, 0.09)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var meta = JSON.parse_string(FileAccess.get_file_as_string(SliceWorld.DIR + "meta.json"))
	if typeof(meta) == TYPE_DICTIONARY:
		_comuni = (meta.get("comuni", []) as Array).map(func(c): return str(c.name))
		_comuni.sort()
	Net.players_changed.connect(_refresh_lobby)
	Net.settings_changed.connect(_refresh_lobby)
	Net.hosts_changed.connect(_refresh_hosts)
	Net.connection_ok.connect(func(): _show_lobby())
	Net.connection_failed.connect(func(): _show_main("Could not reach that game."))
	Net.session_ended.connect(func(reason): _show_main(reason))
	if Net.is_online():
		_show_lobby()        # back from a round
	else:
		_show_main("")


func _clear() -> VBoxContainer:
	if _page:
		_page.queue_free()
	var sc := ScrollContainer.new()
	sc.set_anchors_preset(Control.PRESET_FULL_RECT)
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(sc)
	_page = sc
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL      # the scroll area sizes it
	sc.add_child(center)
	var v := VBoxContainer.new()
	v.custom_minimum_size = Vector2(620, 0)
	v.add_theme_constant_override("separation", 10)
	center.add_child(v)
	return v


func _title(v: VBoxContainer, text: String, size := 44) -> void:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", GOLD)
	v.add_child(l)


func _btn(v: Control, text: String, cb: Callable, h := 58) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, h)
	b.add_theme_font_size_override("font_size", 22)
	b.pressed.connect(cb)
	v.add_child(b)
	return b


func _text(v: Control, text: String, size := 16, col := Color(1, 1, 1, 0.75)) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	v.add_child(l)
	return l


# --- main page ----------------------------------------------------------------------------
func _show_main(message: String) -> void:
	Net.listen_for_hosts(false)
	var v := _clear()
	_title(v, "ORSETTO", 64)
	_text(v, "Hide and seek on the roads of Friuli", 18)
	_profile_row(v)
	_btn(v, "SANDBOX: drive the map on your own", func(): get_tree().change_scene_to_file("res://scenes/slice.tscn"))
	_btn(v, "HOST A GAME", _host)
	_btn(v, "JOIN A GAME", _show_join)
	_status = _text(v, message, 16, Color(1.0, 0.6, 0.5))
	if not OS.has_feature("mobile"):
		_btn(v, "Quit", func(): get_tree().quit(), 44)


func _profile_row(v: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	v.add_child(row)
	var name_edit := LineEdit.new()
	name_edit.text = Net.my_name
	name_edit.max_length = 16
	name_edit.placeholder_text = "Your name"
	name_edit.custom_minimum_size = Vector2(220, 48)
	name_edit.add_theme_font_size_override("font_size", 20)
	name_edit.text_changed.connect(func(t): Net.my_name = t if t.strip_edges() != "" else "Orsetto"; Net.save_profile())
	name_edit.text_submitted.connect(func(_t): Net.update_my_info())
	name_edit.focus_exited.connect(func(): Net.update_my_info())
	row.add_child(name_edit)
	for i in Net.COLORS.size():
		var b := Button.new()
		b.custom_minimum_size = Vector2(38, 48)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Net.COLORS[i]
		sb.set_border_width_all(4 if i == Net.my_color else 0)
		sb.border_color = GOLD
		b.add_theme_stylebox_override("normal", sb)
		b.add_theme_stylebox_override("hover", sb)
		b.add_theme_stylebox_override("pressed", sb)
		b.pressed.connect(func(): Net.my_color = i; Net.update_my_info(); _redraw_profile())
		row.add_child(b)


func _redraw_profile() -> void:
	if Net.is_online():
		_show_lobby()
	else:
		_show_main("")


func _host() -> void:
	var err := Net.host_game()
	if err != OK:
		_status.text = "Could not open a game (port %d busy?)" % Net.PORT
		return
	_show_lobby()


# --- join page ------------------------------------------------------------------------------
func _show_join() -> void:
	var v := _clear()
	_title(v, "JOIN A GAME")
	_text(v, "Games on this Wi-Fi:")
	_hosts_box = VBoxContainer.new()
	v.add_child(_hosts_box)
	var row := HBoxContainer.new()
	v.add_child(row)
	var ip := LineEdit.new()
	ip.placeholder_text = "or the host's address, e.g. 192.168.1.20"
	ip.custom_minimum_size = Vector2(380, 50)
	ip.add_theme_font_size_override("font_size", 18)
	ip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(ip)
	_btn(row, "JOIN", func(): _join(ip.text), 50)
	_status = _text(v, "", 16, Color(1.0, 0.6, 0.5))
	_btn(v, "Back", func(): _show_main(""), 44)
	Net.listen_for_hosts(true)
	_refresh_hosts()


func _refresh_hosts() -> void:
	if _hosts_box == null or not is_instance_valid(_hosts_box):
		return
	for c in _hosts_box.get_children():
		c.queue_free()
	if Net.hosts.is_empty():
		_text(_hosts_box, "(looking…)", 15, Color(1, 1, 1, 0.45))
	for ip in Net.hosts:
		var h: Dictionary = Net.hosts[ip]
		var label := "%s's game   ·   %d player%s%s" % [h.name, h.players, "" if h.players == 1 else "s", "   ·   playing a round" if h.playing else ""]
		_btn(_hosts_box, label, func(): _join(ip), 52)


func _join(ip: String) -> void:
	if ip.strip_edges() == "":
		return
	_status.text = "Connecting to %s…" % ip
	if Net.join_game(ip) != OK:
		_status.text = "Could not connect."


# --- lobby ---------------------------------------------------------------------------------
func _show_lobby() -> void:
	Net.listen_for_hosts(false)
	var v := _clear()
	_title(v, "LOBBY")
	if Net.is_host():
		var ips := Net.local_ips()
		_text(v, "Others on this Wi-Fi will see your game. Address: %s" % (", ".join(ips) if not ips.is_empty() else "?"), 15)
	_profile_row(v)
	_players_box = VBoxContainer.new()
	v.add_child(_players_box)
	_settings_box = VBoxContainer.new()
	_settings_box.add_theme_constant_override("separation", 6)
	v.add_child(_settings_box)
	if Net.is_host():
		_start_btn = _btn(v, "START THE ROUND", func(): Net.start_match())
	else:
		_start_btn = null
		_text(v, "Waiting for the host to start…", 16)
	_btn(v, "Leave", func(): Net.leave(), 44)
	_refresh_lobby()


func _refresh_lobby() -> void:
	if _players_box == null or not is_instance_valid(_players_box):
		return
	for c in _players_box.get_children():
		c.queue_free()
	_text(_players_box, "PLAYERS (%d)" % Net.players.size(), 16, GOLD)
	var ids := Net.players.keys()
	ids.sort()
	for id in ids:
		var p: Dictionary = Net.players[id]
		var l := _text(_players_box, ("★ " if id == 1 else "") + str(p.name) + ("  (you)" if id == Net.my_id() else ""), 20, Color(p.color).lightened(0.3))
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	for c in _settings_box.get_children():
		c.queue_free()
	_text(_settings_box, "THE ROUND", 16, GOLD)
	var s: Dictionary = Net.settings
	var host := Net.is_host()
	_option(_settings_box, "Mode", ["Infection: caught hiders join the hunt"], 0, func(_i): pass, host)
	_option(_settings_box, "Play area", Net.AREA_NAMES, Net.AREAS.find(str(s.area)), func(i): Net.set_setting("area", Net.AREAS[i]), host)
	if str(s.area) != "map" and not _comuni.is_empty():
		var idx := maxi(0, _comuni.find(str(s.zone_centre)))
		_option(_settings_box, "Around", _comuni, idx, func(i): Net.set_setting("zone_centre", _comuni[i]), host)
		_slider(_settings_box, "Zone radius (m)" if str(s.area) == "zone" else "Starting radius (m)", 250, 2000, 50, float(s.zone_radius), func(x): Net.set_setting("zone_radius", x), host)
		if str(s.area) == "shrink":
			_slider(_settings_box, "Shrinks to (m)", 60, 800, 10, float(s.shrink_to), func(x): Net.set_setting("shrink_to", x), host)
	_slider(_settings_box, "Head start (s)", 15, 300, 15, float(s.headstart), func(x): Net.set_setting("headstart", int(x)), host)
	_slider(_settings_box, "Round length (min)", 2, 30, 1, float(s.round_minutes), func(x): Net.set_setting("round_minutes", int(x)), host)
	_slider(_settings_box, "Hunters at the start", 1, 5, 1, float(s.hunters), func(x): Net.set_setting("hunters", int(x)), host)
	_slider(_settings_box, "Ping hiders every (s, 0 = never)", 0, 120, 15, float(s.ping_every), func(x): Net.set_setting("ping_every", int(x)), host)
	_option(_settings_box, "Time of day", Net.TIMES.map(func(t): return t[1]), int(s.time), func(i): Net.set_setting("time", i), host)
	if _start_btn:
		_start_btn.disabled = Net.players.size() < 2
		_start_btn.text = "START THE ROUND" if Net.players.size() >= 2 else "START (waiting for players)"


func _option(v: Control, label: String, items: Array, current: int, cb: Callable, editable: bool) -> void:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.custom_minimum_size = Vector2(200, 0)
	l.add_theme_font_size_override("font_size", 17)
	row.add_child(l)
	var o := OptionButton.new()
	for it in items:
		o.add_item(str(it))
	o.selected = current
	o.disabled = not editable
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.custom_minimum_size = Vector2(0, 42)
	o.add_theme_font_size_override("font_size", 17)
	o.item_selected.connect(cb)
	row.add_child(o)
	v.add_child(row)


func _slider(v: Control, label: String, lo: float, hi: float, step: float, val: float, cb: Callable, editable: bool) -> void:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.custom_minimum_size = Vector2(290, 0)
	l.add_theme_font_size_override("font_size", 17)
	l.text = "%s: %d" % [label, int(val)]
	row.add_child(l)
	var sl := HSlider.new()
	sl.min_value = lo
	sl.max_value = hi
	sl.step = step
	sl.value = val
	sl.editable = editable
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.custom_minimum_size = Vector2(260, 36)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.18)
	track.content_margin_top = 4
	track.content_margin_bottom = 4
	track.set_corner_radius_all(3)
	sl.add_theme_stylebox_override("slider", track)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.95, 0.82, 0.3, 0.8)
	fill.content_margin_top = 4
	fill.content_margin_bottom = 4
	fill.set_corner_radius_all(3)
	sl.add_theme_stylebox_override("grabber_area", fill)
	sl.add_theme_stylebox_override("grabber_area_highlight", fill)
	sl.value_changed.connect(func(x): l.text = "%s: %d" % [label, int(x)])
	sl.drag_ended.connect(func(_c): cb.call(sl.value))
	row.add_child(sl)
	v.add_child(row)

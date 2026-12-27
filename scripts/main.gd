extends Control

const Arena = preload("res://scripts/arena_view.gd")
const Simulation = preload("res://scripts/game_simulation.gd")
const Discovery = preload("res://scripts/lan_discovery.gd")
const WeaponCard = preload("res://scripts/weapon_card.gd")
const INK = Color("1b343a")
const CREAM = Color("f4eddd")
const MUTED = Color("647c7e")
const ORANGE = Color("ffb564")
const NAVY = Color("172d36")
const PANEL = Color("203941")
const CHALK = Color("e8efe5")
const DIM = Color("8fa9aa")
const AMBER = Color("ffc36f")
const WEAPON_IDS = ["shell", "heavy", "scatter", "burrower", "roller", "skipper"]
const WEAPON_NAMES = ["Shell", "Heavy", "Scatter", "Burrower", "Roller", "Skipper"]
const WEAPON_HINTS = ["A dependable blast. Sometimes simple wins.", "A bigger blast. Make a lasting impression.", "Three little surprises, splitting at the apex.", "Goes underground before making its entrance.", "Hugs the ground, then says hello.", "One bounce. A second chance at trouble."]

var screen := ""
var root: Control
var arena: Control
var discovery: Node
var font: Font
var bold: Font
var nickname := "Commander"
var volume := 0.65
var reduced_shake := false
var fullscreen := false
var status: Label
var name_input: LineEdit
var address_input: LineEdit
var host_list: VBoxContainer
var roster_list: VBoxContainer
var ready_button: Button
var start_button: Button
var rematch_button: Button
var lobby_hint: Label
var round_label: Label
var wind_label: Label
var turn_label: Label
var score_row: HBoxContainer
var weapon_buttons: Array[Button] = []
var angle_slider: HSlider
var power_slider: HSlider
var angle_value: Label
var power_value: Label
var fuel_label: Label
var fuel_bar: ProgressBar
var wind_meter: ProgressBar
var next_label: Label
var drive_buttons: Array[Button] = []
var score_signature := ""
var fire_button: Button
var weapon_hint: Label
var selected_weapon := 0
var angle := 45.0
var power := 65.0
var last_turn := -1
var refresh_clock := 0.0
var move_clock := 0.0
var drive_direction := 0
var updating_controls := false
var settings_panel: PanelContainer
var settings_shade: ColorRect
var config := ConfigFile.new()
var sounds: Dictionary = {}
var demo_state: Dictionary = {}
var test_preview := false

func _ready() -> void:
	font = load("res://assets/fonts/OpenSans-Regular.ttf")
	bold = load("res://assets/fonts/OpenSans-Bold.ttf")
	_load_settings()
	_build_theme()
	for effect in ["fire", "explosion", "click", "turn", "win"]:
		sounds[effect] = load("res://assets/audio/%s.wav" % effect)
	discovery = Discovery.new()
	add_child(discovery)
	Session.state_changed.connect(_on_state_changed)
	Session.roster_changed.connect(_refresh_roster)
	Session.status_changed.connect(_on_status)
	Session.shot_started.connect(_on_shot)
	Session.session_ended.connect(_on_session_ended)
	demo_state = Simulation.new().new_match([
		{"id": 1, "name": "YOU", "color": 0},
		{"id": 2, "name": "YOUR NEXT RIVAL", "color": 1}], 4197)
	_show_menu()
	_handle_preview()

func _build_theme() -> void:
	var t := Theme.new()
	t.default_font = font
	t.default_font_size = 18
	t.set_color("font_color", "Label", INK)
	t.set_color("font_color", "Button", INK)
	t.set_color("font_hover_color", "Button", INK)
	t.set_color("font_pressed_color", "Button", INK)
	t.set_color("font_disabled_color", "Button", Color("95a398"))
	t.set_stylebox("normal", "Button", _style(Color("e9eadc"), 12))
	t.set_stylebox("hover", "Button", _style(Color("dde5d0"), 12, Color("b5c3ae")))
	t.set_stylebox("pressed", "Button", _style(Color("cddabf"), 12))
	t.set_stylebox("disabled", "Button", _style(Color("e4e7dc"), 12))
	t.set_stylebox("focus", "Button", _style(Color(0, 0, 0, 0), 12, Color("e49a57"), 2))
	t.set_stylebox("normal", "LineEdit", _style(Color("fffdf3"), 10, Color("d7dfd0")))
	t.set_stylebox("focus", "LineEdit", _style(Color("fffdf3"), 10, Color("92b4a2"), 2))
	t.set_color("font_color", "LineEdit", INK)
	t.set_color("caret_color", "LineEdit", INK)
	t.set_color("font_placeholder_color", "LineEdit", MUTED)
	t.set_stylebox("slider", "HSlider", _style(Color("cbd6c5"), 3))
	t.set_stylebox("grabber_area", "HSlider", _style(ORANGE, 3))
	t.set_constant("minimum_grabber_size", "HSlider", 16)
	t.set_constant("separation", "HBoxContainer", 14)
	t.set_constant("separation", "VBoxContainer", 12)
	t.set_color("font_color", "CheckButton", INK)
	t.set_color("font_hover_color", "CheckButton", INK)
	theme = t

func _style(color: Color, radius: int = 12, border: Color = Color.TRANSPARENT, width: int = 1) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	if border.a > 0:
		style.border_color = border
		style.set_border_width_all(width)
	style.content_margin_left = 16
	style.content_margin_right = 16
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	return style

func _label(text: String, point_size: int = 18, color: Color = INK, heavy: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", point_size)
	label.add_theme_color_override("font_color", color)
	if heavy:
		label.add_theme_font_override("font", bold)
	return label

func _button(text: String, callback: Callable, primary: bool = false) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size.y = 48
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if primary:
		button.add_theme_stylebox_override("normal", _style(ORANGE, 12))
		button.add_theme_stylebox_override("hover", _style(Color("ffb976"), 12))
		button.add_theme_stylebox_override("pressed", _style(Color("df8c48"), 12))
		button.add_theme_font_override("font", bold)
	button.pressed.connect(func() -> void:
		_sound("click")
		callback.call())
	return button

func _field(placeholder: String, value: String = "") -> LineEdit:
	var field := LineEdit.new()
	field.placeholder_text = placeholder
	field.text = value
	field.custom_minimum_size.y = 52
	field.max_length = 48
	return field

func _spacer(height: float) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size.y = height
	return spacer

func _clear_screen(next: String) -> void:
	_close_settings()
	if is_instance_valid(root):
		remove_child(root)
		root.queue_free()
	screen = next
	status = null
	arena = null
	weapon_buttons.clear()
	drive_buttons.clear()
	score_signature = ""
	root = Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	var background := ColorRect.new()
	var in_battle := next == "battle"
	background.color = NAVY if in_battle else CREAM
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(background)
	var header := HBoxContainer.new()
	header.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	header.offset_left = 36
	header.offset_right = -36
	header.offset_top = 15 if in_battle else 22
	header.offset_bottom = 66 if in_battle else 78
	root.add_child(header)
	var logo := TextureRect.new()
	logo.texture = load("res://assets/icon.svg")
	logo.custom_minimum_size = Vector2(48, 48)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	header.add_child(logo)
	var brand := VBoxContainer.new()
	brand.add_theme_constant_override("separation", 0)
	brand.add_child(_label("CRATER CREW", 21, CHALK if in_battle else INK, true))
	brand.add_child(_label("THE LOCAL ARTILLERY CLUB", 10, DIM if in_battle else MUTED, true))
	header.add_child(brand)
	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(fill)
	var network_badge := _label("●  CONNECTED BY LAN" if in_battle else "●  LOCAL PLAY. GOOD COMPANY.", 11, DIM if in_battle else Color("698877"), true)
	network_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(network_badge)
	var settings_button := _button("Settings", _show_settings)
	header.add_child(settings_button)
	if in_battle:
		_dark_button(settings_button)
	if next in ["lobby", "battle", "results"]:
		var leave_button := _button("Leave", _confirm_leave)
		header.add_child(leave_button)
		if in_battle:
			_dark_button(leave_button)

func _menu_layout(title: String, subtitle: String) -> VBoxContainer:
	var body := HBoxContainer.new()
	body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	body.offset_left = 52
	body.offset_right = -40
	body.offset_top = 134
	body.offset_bottom = -58
	body.add_theme_constant_override("separation", 46)
	root.add_child(body)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 430
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 0.78
	body.add_child(left)
	left.add_child(_label("THE HIGHLANDS  /  FIELD NO. 01", 11, Color("ae703e"), true))
	left.add_child(_label(title, 57 if screen == "menu" else 52, INK, true))
	var description := _label(subtitle, 18, MUTED)
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	left.add_child(description)
	left.add_child(_spacer(8))
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 1.22
	body.add_child(right)
	var scene_panel := PanelContainer.new()
	scene_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var frame := _style(Color("e0e2d0"), 20, Color("cdd6c3"))
	frame.shadow_color = Color(0.10, 0.21, 0.19, 0.10)
	frame.shadow_size = 14
	frame.shadow_offset = Vector2(0, 8)
	scene_panel.add_theme_stylebox_override("panel", frame)
	right.add_child(scene_panel)
	arena = Arena.new()
	arena.showcase = true
	arena.reduced_shake = reduced_shake
	arena.custom_minimum_size = Vector2(300, 330)
	scene_panel.add_child(arena)
	arena.set_state(demo_state, 1)
	var caption := HBoxContainer.new()
	right.add_child(caption)
	var caption_left := _label("01 / THE HIGHLANDS", 12, INK, true)
	caption_left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	caption.add_child(caption_left)
	caption.add_child(_label("A GOOD PLACE TO MAKE A MESS.", 11, MUTED, true))
	var footer := _label("2–4 FRIENDS     /     10 SHOTS EACH     /     ONE VERY DIFFERENT LANDSCAPE", 11, MUTED, true)
	footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	footer.offset_left = 52
	footer.offset_top = -32
	root.add_child(footer)
	return left

func _show_menu() -> void:
	discovery.stop_scan()
	_clear_screen("menu")
	var left := _menu_layout("Small tanks.\nBig grudges.", "Round up your friends. Pick your angle.\nLeave your mark on the neighborhood.")
	left.add_child(_label("YOUR CALLSIGN", 11, MUTED, true))
	name_input = _field("What should we call you?", nickname)
	name_input.max_length = 18
	name_input.text_changed.connect(func(value: String) -> void: nickname = value)
	left.add_child(name_input)
	left.add_child(_button("Host a match    →", _host, true))
	left.add_child(_button("Find a LAN match", _show_join))
	status = _label("No accounts. No internet. Just the same network.", 13, MUTED)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	left.add_child(status)
	var rules := _label("DRIVE A LITTLE. AIM CAREFULLY.\nScore hits over ten rounds. Everyone plays to the end.", 13, Color("698877"))
	left.add_child(_spacer(2))
	left.add_child(rules)

func _show_join() -> void:
	_store_name()
	_clear_screen("join")
	var left := _menu_layout("Find your\nnext rival.", "Join a nearby crew, or enter the host’s local IP address. Everyone needs the same game version.")
	left.add_child(_label("NEARBY MATCHES", 11, MUTED, true))
	host_list = VBoxContainer.new()
	host_list.custom_minimum_size.y = 110
	left.add_child(host_list)
	left.add_child(_label("DIRECT CONNECTION", 11, MUTED, true))
	var row := HBoxContainer.new()
	left.add_child(row)
	address_input = _field("192.168.1.10:24570")
	address_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	address_input.text_submitted.connect(func(_value: String) -> void: _join_direct())
	row.add_child(address_input)
	row.add_child(_button("Join →", _join_direct, true))
	status = _label("Looking for hosts on your local network…", 13, MUTED)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	left.add_child(status)
	left.add_child(_button("← Back", _show_menu))
	discovery.start_scan()
	_refresh_hosts()

func _host() -> void:
	_store_name()
	var error: Error = Session.host_game(nickname)
	if error != OK:
		_on_status("Could not host on UDP 24570. Another game may already be hosting.")
	else:
		discovery.start_host(nickname + "’s crew", 24570)
		_show_lobby()

func _join_direct() -> void:
	var raw := address_input.text.strip_edges()
	var address := raw
	var port := 24570
	if raw.contains(":"):
		address = raw.get_slice(":", 0)
		var port_text := raw.get_slice(":", 1)
		if not port_text.is_valid_int():
			_on_status("Enter a local IP address and a port, such as 192.168.1.10:24570.")
			return
		port = int(port_text)
	if address.is_empty() or port < 1024 or port > 65535:
		_on_status("Enter the host’s local IP address and a port between 1024 and 65535.")
		return
	_join(address, port)

func _join(address: String, port: int) -> void:
	var error: Error = Session.join_game(address, nickname, port)
	if error != OK:
		_on_status("Connection could not start. Check the address and try again.")
	else:
		_on_status("Connecting to %s:%d…" % [address, port])

func _show_lobby() -> void:
	discovery.stop_scan()
	_clear_screen("lobby")
	var left := _menu_layout("The crew\nis gathering.", "Pick your rivals. When everyone is ready, the host can send the first shell flying.")
	roster_list = VBoxContainer.new()
	left.add_child(roster_list)
	ready_button = _button("I’m ready", _toggle_ready, true)
	left.add_child(ready_button)
	if Session.is_host:
		start_button = _button("Start the match →", func() -> void: Session.start_match(), true)
		left.add_child(start_button)
		var addresses := PackedStringArray()
		for address in IP.get_local_addresses():
			if address.count(".") == 3 and not address.begins_with("127."):
				addresses.append(address + ":24570")
		var address_text := _label("INVITE YOUR CREW\n" + ", ".join(addresses), 12, MUTED)
		address_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		left.add_child(address_text)
	status = _label(Session.status_message, 13, MUTED)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	left.add_child(status)
	_refresh_roster()

func _refresh_roster() -> void:
	if screen == "lobby" and is_instance_valid(roster_list):
		for child in roster_list.get_children():
			roster_list.remove_child(child)
			child.queue_free()
		var all_ready := Session.roster.size() >= 2
		for i in range(4):
			var row := HBoxContainer.new()
			row.custom_minimum_size.y = 37
			roster_list.add_child(row)
			if i < Session.roster.size():
				var player: Dictionary = Session.roster[i]
				row.add_child(_label("●", 20, Arena.COLORS[int(player.color) % 4]))
				var player_name := _label(str(player.name) + ("  (you)" if int(player.id) == Session.local_player_id else ""), 16, INK, true)
				player_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				row.add_child(player_name)
				var is_ready: bool = player.get("ready", false)
				row.add_child(_label("READY ✓" if is_ready else "GETTING SET", 10, Color("658773") if is_ready else MUTED, true))
				all_ready = all_ready and is_ready
				if int(player.id) == Session.local_player_id:
					ready_button.text = "Ready ✓   ·   Click to undo" if is_ready else "I’m ready"
			else:
				row.add_child(_label("○     Open seat", 16, Color("a5afa2")))
		if Session.is_host and is_instance_valid(start_button):
			start_button.disabled = not all_ready
	if screen == "results" and is_instance_valid(rematch_button):
		var count := 0
		var mine := false
		for player in Session.roster:
			if player.get("ready", false):
				count += 1
				if int(player.id) == Session.local_player_id:
					mine = true
		rematch_button.text = "Ready for another  ·  %d/%d" % [count, Session.roster.size()] if mine else "One more round?  →"
		rematch_button.disabled = mine
	if Session.is_host:
		discovery.update_host(Session.roster.size(), str(Session.state.get("phase", "lobby")))

func _toggle_ready() -> void:
	for player in Session.roster:
		if int(player.id) == Session.local_player_id:
			Session.set_ready(not player.get("ready", false))
			return

func _dark_button(button: Button) -> void:
	button.add_theme_stylebox_override("normal", _style(PANEL, 9, Color("3a5258")))
	button.add_theme_stylebox_override("hover", _style(Color("2b4850"), 9, Color("748e8e")))
	button.add_theme_stylebox_override("pressed", _style(Color("385951"), 9))
	button.add_theme_stylebox_override("disabled", _style(Color("1d333c"), 9))
	for color_name in ["font_color", "font_hover_color", "font_pressed_color"]:
		button.add_theme_color_override(color_name, CHALK)
	button.add_theme_color_override("font_disabled_color", DIM)
	button.add_theme_font_size_override("font_size", 13)

func _meter(width: float, maximum: float, tint: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(width, 5)
	bar.max_value = maximum
	bar.show_percentage = false
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("background", _style(Color("344e54"), 3))
	bar.add_theme_stylebox_override("fill", _style(tint, 3))
	return bar

func _show_battle() -> void:
	_clear_screen("battle")
	last_turn = -1
	arena = Arena.new()
	arena.reduced_shake = reduced_shake
	arena.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	arena.offset_top = 162
	arena.offset_bottom = -224
	root.add_child(arena)
	arena.impact.connect(func() -> void: _sound("explosion"))
	var match_bar := HBoxContainer.new()
	match_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	match_bar.offset_left = 30
	match_bar.offset_right = -30
	match_bar.offset_top = 83
	match_bar.offset_bottom = 151
	match_bar.add_theme_constant_override("separation", 20)
	root.add_child(match_bar)
	var round_group := VBoxContainer.new()
	round_group.custom_minimum_size.x = 107
	round_group.add_theme_constant_override("separation", 0)
	round_group.add_child(_label("ROUND", 10, DIM, true))
	round_label = _label("01 / 10", 29, CHALK, true)
	round_group.add_child(round_label)
	match_bar.add_child(round_group)
	score_row = HBoxContainer.new()
	score_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	score_row.add_theme_constant_override("separation", 10)
	match_bar.add_child(score_row)
	var wind_group := VBoxContainer.new()
	wind_group.custom_minimum_size.x = 112
	wind_group.add_theme_constant_override("separation", 1)
	wind_group.add_child(_label("WIND", 10, DIM, true))
	wind_label = _label("→  12", 25, CHALK, true)
	wind_group.add_child(wind_label)
	wind_meter = _meter(104, 25, Color("9bc7b7"))
	wind_group.add_child(wind_meter)
	match_bar.add_child(wind_group)
	var dock := PanelContainer.new()
	dock.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	dock.offset_top = -224
	var dock_style := _style(NAVY, 0)
	dock_style.border_color = Color("4b6768")
	dock_style.border_width_top = 2
	dock_style.content_margin_left = 24
	dock_style.content_margin_right = 24
	dock_style.content_margin_top = 15
	dock.add_theme_stylebox_override("panel", dock_style)
	root.add_child(dock)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 10)
	dock.add_child(content)
	var heading := HBoxContainer.new()
	content.add_child(heading)
	turn_label = _label("●  YOUR TURN", 14, AMBER, true)
	turn_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(turn_label)
	next_label = _label("", 11, DIM, true)
	heading.add_child(next_label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 20)
	content.add_child(row)
	var armory := VBoxContainer.new()
	armory.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	armory.add_theme_constant_override("separation", 8)
	row.add_child(armory)
	var weapons := HBoxContainer.new()
	weapons.add_theme_constant_override("separation", 7)
	armory.add_child(weapons)
	for i in range(6):
		var index := i
		var button := WeaponCard.new()
		button.slot = i
		button.weapon_name = WEAPON_NAMES[i]
		button.regular_font = font
		button.title_font = bold
		button.illustration = load("res://assets/weapons/%s.svg" % WEAPON_IDS[i])
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.tooltip_text = "%d · %s" % [i + 1, WEAPON_HINTS[i]]
		button.pressed.connect(func() -> void:
			_sound("click")
			_select_weapon(index))
		weapons.add_child(button)
		weapon_buttons.append(button)
	weapon_hint = _label(WEAPON_HINTS[0], 12, DIM)
	weapon_hint.clip_text = true
	armory.add_child(weapon_hint)
	var aim_box := VBoxContainer.new()
	aim_box.custom_minimum_size.x = 206
	aim_box.add_theme_constant_override("separation", 3)
	row.add_child(aim_box)
	angle_slider = _make_slider(aim_box, "ANGLE", 0, 180, angle)
	angle_value = aim_box.get_child(0).get_child(1)
	power_slider = _make_slider(aim_box, "POWER", 5, 100, power)
	power_value = aim_box.get_child(2).get_child(1)
	angle_slider.value_changed.connect(func(value: float) -> void:
		angle = value
		angle_value.text = "%d°" % value
		_update_local_turret())
	power_slider.value_changed.connect(func(value: float) -> void:
		power = value
		power_value.text = "%d%%" % value)
	var actions := VBoxContainer.new()
	actions.custom_minimum_size.x = 172
	actions.add_theme_constant_override("separation", 8)
	row.add_child(actions)
	fire_button = _button("FIRE  ↗", _fire, true)
	fire_button.custom_minimum_size.y = 59
	fire_button.add_theme_font_size_override("font_size", 23)
	fire_button.add_theme_stylebox_override("disabled", _style(Color("32494b"), 12))
	fire_button.add_theme_color_override("font_disabled_color", Color("99b0ab"))
	actions.add_child(fire_button)
	var drive := HBoxContainer.new()
	drive.add_theme_constant_override("separation", 7)
	actions.add_child(drive)
	for direction in [-1, 1]:
		var button := _button("A  ←" if direction == -1 else "→  D", func() -> void: pass)
		button.custom_minimum_size.y = 32
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_dark_button(button)
		button.button_down.connect(func() -> void: drive_direction = direction)
		button.button_up.connect(func() -> void: drive_direction = 0)
		drive.add_child(button)
		drive_buttons.append(button)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 14)
	content.add_child(foot)
	fuel_label = _label("DRIVE  80 / 80", 11, CHALK, true)
	foot.add_child(fuel_label)
	var fuel_center := CenterContainer.new()
	fuel_center.add_child(_spacer(1))
	fuel_bar = _meter(90, 80, Color("a3c88d"))
	fuel_center.add_child(fuel_bar)
	foot.add_child(fuel_center)
	status = _label("", 11, AMBER)
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.clip_text = true
	foot.add_child(status)
	foot.add_child(_label("← →  aim     ↑ ↓  power     1–6  arsenal     SPACE  fire", 11, DIM))
	_refresh_battle()

func _make_slider(parent: VBoxContainer, caption: String, minimum: float, maximum: float, value: float) -> HSlider:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	parent.add_child(row)
	var text := _label(caption, 10, DIM, true)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(text)
	row.add_child(_label("%d%s" % [value, "°" if caption == "ANGLE" else "%"], 23, CHALK, true))
	var slider := HSlider.new()
	slider.min_value = minimum
	slider.max_value = maximum
	slider.value = value
	slider.step = 1
	slider.custom_minimum_size.y = 16
	slider.add_theme_stylebox_override("slider", _style(Color("354f55"), 3))
	slider.add_theme_stylebox_override("grabber_area", _style(AMBER, 3))
	slider.add_theme_stylebox_override("grabber_area_highlight", _style(Color("ffe0a4"), 3))
	parent.add_child(slider)
	return slider

func _refresh_scores(data: Dictionary) -> void:
	var entries: Array = []
	for player in data.get("players", []):
		entries.append([player.id, player.name, player.score, player.ammo, player.get("retired", false)])
	var signature := str([data.get("active_id"), entries])
	if signature == score_signature:
		return
	score_signature = signature
	for child in score_row.get_children():
		score_row.remove_child(child)
		child.queue_free()
	for player in data.get("players", []):
		var current: bool = int(player.id) == int(data.get("active_id", -1))
		var color: Color = Arena.COLORS[int(player.color) % 4]
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var card_style := _style(Color("2b4147") if current else PANEL, 10, color if current else Color("314a52"), 1)
		card_style.border_width_bottom = 3 if current else 1
		card_style.content_margin_top = 7
		card_style.content_margin_bottom = 7
		card_style.content_margin_left = 12
		card_style.content_margin_right = 12
		card.add_theme_stylebox_override("panel", card_style)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 9)
		card.add_child(line)
		line.add_child(_label("●", 14, color))
		var info := VBoxContainer.new()
		info.add_theme_constant_override("separation", 0)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(info)
		var name_tag := _label(str(player.name).left(13), 13, CHALK, true)
		name_tag.clip_text = true
		info.add_child(name_tag)
		var shots := 0
		for count in player.ammo:
			shots += int(count)
		info.add_child(_label(("YOU  ·  " if int(player.id) == Session.local_player_id else "") + ("RETIRED" if player.get("retired", false) else "%d SHOTS LEFT" % shots), 9, DIM, true))
		line.add_child(_label("—" if player.get("retired", false) else str(player.score), 28, CHALK, true))
		score_row.add_child(card)

func _refresh_battle() -> void:
	if screen != "battle" or Session.state.is_empty():
		return
	var data: Dictionary = Session.state
	arena.set_state(data, Session.local_player_id)
	var own := _local_player()
	var active := _can_act()
	round_label.text = "%02d / 10" % mini(int(data.get("round", 1)), 10)
	var wind: float = data.get("wind", 0.0)
	wind_label.text = ("→  " if wind >= 0 else "←  ") + "%02d" % abs(wind)
	wind_meter.value = absf(wind)
	_refresh_scores(data)
	var active_name := "The crew"
	for player in data.get("players", []):
		if int(player.id) == int(data.get("active_id", -1)):
			active_name = str(player.name)
	if Session.paused:
		turn_label.text = "●  MATCH PAUSED  /  RECONNECTING"
	elif own.get("settling", false) and int(data.get("active_id", -1)) == Session.local_player_id:
		turn_label.text = "●  LANDING  /  HOLD YOUR FIRE"
	elif data.get("phase", "") == "resolving":
		turn_label.text = "●  SHOT IN FLIGHT"
	else:
		turn_label.text = "●  YOUR TURN  /  MAKE IT COUNT" if active else "●  " + active_name.to_upper() + " IS AIMING"
	turn_label.add_theme_color_override("font_color", AMBER if active else CHALK)
	var order: Array = data.get("order", [])
	var names := PackedStringArray()
	for id in order:
		for player in data.get("players", []):
			if int(player.id) == int(id) and not player.get("retired", false):
				names.append(str(player.name).left(10))
	next_label.text = "TURN ORDER  ·  " + "  /  ".join(names)
	if not own.is_empty():
		if last_turn != int(data.get("turn_id", 0)):
			last_turn = int(data.get("turn_id", 0))
			angle = float(own.get("angle", 45))
			power = float(own.get("power", 65))
			angle_slider.set_value_no_signal(angle)
			power_slider.set_value_no_signal(power)
			angle_value.text = "%d°" % angle
			power_value.text = "%d%%" % power
			if active:
				_sound("turn")
		var ammo: Array = own.get("ammo", [0, 0, 0, 0, 0, 0])
		if int(ammo[selected_weapon]) <= 0:
			for i in range(6):
				if int(ammo[i]) > 0:
					selected_weapon = i
					break
		for i in range(6):
			weapon_buttons[i].update_inventory(int(ammo[i]), i == selected_weapon, active)
		fuel_label.text = "DRIVE  %02d / 80" % ceil(float(own.get("fuel", 0)))
		fuel_bar.value = float(own.get("fuel", 0))
	weapon_hint.text = WEAPON_HINTS[selected_weapon]
	for button in drive_buttons:
		button.disabled = not active or float(own.get("fuel", 0)) <= 0
	_update_fire_state()
	angle_slider.editable = active
	power_slider.editable = active
	_update_local_turret()

func _update_fire_state() -> void:
	if not is_instance_valid(fire_button) or screen != "battle":
		return
	var driving := drive_direction != 0 or Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_D)
	fire_button.disabled = not _can_act() or driving or move_clock < 0.10

func _select_weapon(index: int) -> void:
	selected_weapon = index
	_refresh_battle()

func _local_player() -> Dictionary:
	for player in Session.state.get("players", []):
		if int(player.id) == Session.local_player_id:
			return player
	return {}

func _can_act() -> bool:
	return Session.state.get("phase", "") == "aiming" and int(Session.state.get("active_id", -1)) == Session.local_player_id and not Session.paused and not _local_player().get("settling", false)

func _update_local_turret() -> void:
	if is_instance_valid(arena) and _can_act():
		for player in arena.state.get("players", []):
			if int(player.id) == Session.local_player_id:
				player.angle = angle

func _fire() -> void:
	if is_instance_valid(settings_panel) or not _can_act() or drive_direction != 0 or Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_D):
		return
	Session.request_fire(selected_weapon, angle, power)

func _on_state_changed() -> void:
	var phase: String = Session.state.get("phase", "")
	if phase == "lobby":
		if screen != "lobby":
			_show_lobby()
		_refresh_roster()
	elif phase in ["aiming", "resolving"]:
		if screen != "battle":
			_show_battle()
		_refresh_battle()
	elif phase == "results":
		if screen != "results":
			_show_results()
		_refresh_roster()
	if Session.is_host:
		discovery.update_host(Session.roster.size(), phase)

func _on_shot(playback: Dictionary) -> void:
	if screen == "battle" and is_instance_valid(arena):
		arena.play_shot(playback)
		_sound("fire")

func _on_status(message: String) -> void:
	if is_instance_valid(status):
		status.text = message
		status.tooltip_text = message

func _on_session_ended(reason: String) -> void:
	discovery.stop_host()
	_show_menu()
	_on_status(reason)

func _show_results() -> void:
	_clear_screen("results")
	arena = Arena.new()
	arena.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	arena.offset_top = 95
	arena.reduced_shake = true
	root.add_child(arena)
	arena.set_state(Session.state, Session.local_player_id)
	var shade := ColorRect.new()
	shade.color = Color(0.09, 0.2, 0.19, 0.25)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.offset_top = 95
	root.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.offset_top = 85
	root.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 570
	panel.add_theme_stylebox_override("panel", _style(CREAM, 24))
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 18)
	panel.add_child(box)
	box.add_child(_spacer(8))
	box.add_child(_label("THE DUST HAS SETTLED", 12, Color("9e764f"), true))
	var winners: Array = Session.state.get("winner_ids", [])
	var winner_names := PackedStringArray()
	for player in Session.state.get("players", []):
		if int(player.id) in winners:
			winner_names.append(str(player.name))
	var headline := "Good shooting."
	if winner_names.size() == 1:
		headline = winner_names[0] + " wins!"
	elif winner_names.size() > 1:
		headline = "A shared victory."
	var headline_label := _label(headline, 39, INK, true)
	headline_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(headline_label)
	var reason: String = Session.state.get("result_reason", "points")
	box.add_child(_label("Match ended by forfeit." if reason.contains("forfeit") else "Ten shots. A few craters. Some new grudges.", 15, MUTED))
	var players: Array = Session.state.get("players", []).duplicate(true)
	players.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.score) > int(b.score))
	for player in players:
		var row := HBoxContainer.new()
		box.add_child(row)
		row.add_child(_label("●", 20, Arena.COLORS[int(player.color) % 4]))
		var name_tag := _label(str(player.name), 20, INK, true)
		name_tag.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_tag)
		row.add_child(_label("DNF" if player.get("retired", false) else "%d pts" % player.score, 20, INK, true))
	rematch_button = _button("One more round?  →", func() -> void: Session.request_rematch(), true)
	box.add_child(rematch_button)
	box.add_child(_button("Back to the main menu", func() -> void: Session.leave_game()))
	box.add_child(_spacer(6))
	_sound("win")
	_refresh_roster()

func _refresh_hosts() -> void:
	if screen != "join" or not is_instance_valid(host_list):
		return
	for child in host_list.get_children():
		host_list.remove_child(child)
		child.queue_free()
	var hosts: Array = discovery.get_hosts()
	if hosts.is_empty():
		var text := _label("No crews found yet.\nAsk a friend to host, or connect below.", 14, MUTED)
		host_list.add_child(text)
	for host in hosts.slice(0, 3):
		var address: String = host.address
		var port: int = host.port
		var button := _button("%s    %d/4   →" % [host.name, host.count], func() -> void: _join(address, port))
		button.add_theme_font_size_override("font_size", 14)
		button.disabled = int(host.count) >= 4 or str(host.status) != "lobby"
		host_list.add_child(button)

func _process(delta: float) -> void:
	refresh_clock += delta
	if refresh_clock >= 1.0:
		refresh_clock = 0
		_refresh_hosts()
	if screen != "battle" or not _can_act() or is_instance_valid(settings_panel):
		return
	var direction := drive_direction
	if Input.is_physical_key_pressed(KEY_A):
		direction -= 1
	if Input.is_physical_key_pressed(KEY_D):
		direction += 1
	move_clock += delta
	if direction != 0 and move_clock >= 0.08:
		Session.request_move(signi(direction) * 4.0)
		move_clock = 0.0
	# The post-drive lock ends with time, not with a state change, so poll it here.
	_update_fire_state()

func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed:
		return
	if event.keycode == KEY_F11:
		_set_fullscreen(not fullscreen)
		get_viewport().set_input_as_handled()
		return
	if event.keycode == KEY_ESCAPE:
		if is_instance_valid(settings_panel):
			_close_settings()
		else:
			_show_settings()
		get_viewport().set_input_as_handled()
		return
	if screen != "battle" or not _can_act() or is_instance_valid(settings_panel):
		return
	match event.keycode:
		KEY_SPACE:
			if not event.echo:
				_fire()
		KEY_LEFT: angle_slider.value += 1
		KEY_RIGHT: angle_slider.value -= 1
		KEY_UP: power_slider.value += 1
		KEY_DOWN: power_slider.value -= 1
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
			var index := int(event.keycode) - KEY_1
			if not weapon_buttons[index].disabled:
				_select_weapon(index)
	get_viewport().set_input_as_handled()

func _show_settings() -> void:
	if is_instance_valid(settings_panel):
		return
	settings_shade = ColorRect.new()
	settings_shade.color = Color(0.1, 0.2, 0.18, 0.35)
	settings_shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(settings_shade)
	settings_panel = PanelContainer.new()
	settings_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	settings_panel.offset_left = -225
	settings_panel.offset_right = 225
	settings_panel.offset_top = -210
	settings_panel.offset_bottom = 210
	settings_panel.add_theme_stylebox_override("panel", _style(CREAM, 20, Color("a6b8a2"), 2))
	add_child(settings_panel)
	var box := VBoxContainer.new()
	settings_panel.add_child(box)
	box.add_child(_label("Make yourself at home.", 23, INK, true))
	box.add_child(_label("SOUND VOLUME", 11, MUTED, true))
	var slider := HSlider.new()
	slider.min_value = 0
	slider.max_value = 1
	slider.step = 0.01
	slider.value = volume
	slider.custom_minimum_size.y = 30
	slider.value_changed.connect(func(value: float) -> void:
		volume = value
		AudioServer.set_bus_volume_db(0, linear_to_db(maxf(volume, 0.0001)))
		_save_settings())
	box.add_child(slider)
	var shake_toggle := CheckButton.new()
	shake_toggle.text = "Reduce screen shake"
	shake_toggle.button_pressed = reduced_shake
	shake_toggle.toggled.connect(func(value: bool) -> void:
		reduced_shake = value
		if is_instance_valid(arena):
			arena.reduced_shake = value
		_save_settings())
	box.add_child(shake_toggle)
	var full_toggle := CheckButton.new()
	full_toggle.text = "Fullscreen  (F11)"
	full_toggle.button_pressed = fullscreen
	full_toggle.toggled.connect(_set_fullscreen)
	box.add_child(full_toggle)
	box.add_child(_label("Settings stay on this computer.\nThe LAN match continues while this is open.", 13, MUTED))
	box.add_child(_button("Done", _close_settings, true))

func _close_settings() -> void:
	if is_instance_valid(settings_panel):
		settings_panel.queue_free()
	if is_instance_valid(settings_shade):
		settings_shade.queue_free()
	settings_panel = null
	settings_shade = null

func _confirm_leave() -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "Leave the crew?"
	dialog.dialog_text = "You are hosting. Leaving will end the session for everyone." if Session.is_host else "Leave this match and return to the main menu?"
	dialog.ok_button_text = "Leave match"
	dialog.confirmed.connect(func() -> void:
		discovery.stop_host()
		Session.leave_game()
		_show_menu()
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered(Vector2i(450, 160))

func _store_name() -> void:
	nickname = nickname.strip_edges().left(18)
	if nickname.is_empty():
		nickname = "Commander"
	_save_settings()

func _load_settings() -> void:
	config.load("user://settings.cfg")
	nickname = str(config.get_value("player", "name", "Commander"))
	volume = float(config.get_value("audio", "volume", 0.65))
	reduced_shake = bool(config.get_value("video", "reduced_shake", false))
	fullscreen = bool(config.get_value("video", "fullscreen", false))
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(volume, 0.0001)))
	if fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)

func _save_settings() -> void:
	config.set_value("player", "name", nickname)
	config.set_value("audio", "volume", volume)
	config.set_value("video", "reduced_shake", reduced_shake)
	config.set_value("video", "fullscreen", fullscreen)
	config.save("user://settings.cfg")

func _set_fullscreen(value: bool) -> void:
	fullscreen = value
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if value else DisplayServer.WINDOW_MODE_WINDOWED)
	_save_settings()

func _sound(effect: String) -> void:
	if not sounds.has(effect) or volume <= 0.0 or DisplayServer.get_name() == "headless":
		return
	var player := AudioStreamPlayer.new()
	player.stream = sounds[effect]
	player.volume_db = -5.0 if effect == "explosion" else -1.0
	add_child(player)
	player.finished.connect(player.queue_free)
	player.play()

func _handle_preview() -> void:
	var preview := ""
	var capture := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--preview="):
			preview = arg.trim_prefix("--preview=")
		if arg.begins_with("--capture="):
			capture = arg.trim_prefix("--capture=")
	if not preview.is_empty():
		test_preview = true
		Session.local_player_id = 1
		Session.is_host = true
		Session.roster = [
			{"id": 1, "name": "Clementine", "color": 0, "ready": true, "connected": true},
			{"id": 2, "name": "Bluebird", "color": 1, "ready": true, "connected": true},
			{"id": 3, "name": "Mochi", "color": 2, "ready": false, "connected": true},
			{"id": 4, "name": "Pickle", "color": 3, "ready": true, "connected": true}]
		Session.state = Simulation.new().new_match(Session.roster, 4197)
		Session.state.active_id = 1
		if preview == "battle":
			_show_battle()
		elif preview == "lobby":
			Session.state.phase = "lobby"
			_show_lobby()
		elif preview == "results":
			Session.state.phase = "results"
			Session.state.winner_ids = [1]
			Session.state.players[0].score = 420
			Session.state.players[1].score = 285
			Session.state.players[2].score = 230
			Session.state.players[3].score = 178
			_show_results()
	if not capture.is_empty():
		for i in range(12):
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var image := get_viewport().get_texture().get_image()
		var error := image.save_png(capture)
		print("Screenshot: ", capture, " (", error, ")")
		for child in get_children():
			if child is AudioStreamPlayer:
				child.stop()
				child.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
		get_tree().quit(error)

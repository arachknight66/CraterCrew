extends SceneTree
## Headless integration smoke test using the real scene, controls and Session.
## On Linux, isolate settings with XDG_DATA_HOME=$(mktemp -d) when launching.

var session: Node
var game: Node
var checks: int = 0
var failures: int = 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	session = root.get_node("Session")
	session.playback_speed = 150.0
	game = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	await _frames()
	_check(game.screen == "menu", "The actual main scene must open on the menu")
	_check(is_instance_valid(game.name_input), "The menu must expose a callsign field")

	_click("Find a LAN match")
	await _frames()
	_check(game.screen == "join" and is_instance_valid(game.address_input), "Find a LAN match must open the connection screen")
	game.address_input.text = "127.0.0.1:99999"
	_click("Join →")
	_check(game.screen == "join" and game.status.text.contains("between 1024 and 65535"), "An invalid direct-connect port must show an actionable error")
	_click("← Back")
	await _frames()
	_check(game.screen == "menu", "Back must return from the connection screen")

	var settings_before: Array = [game.nickname, game.volume, game.reduced_shake, game.fullscreen]
	_click("Settings")
	await _frames()
	_check(is_instance_valid(game.settings_panel), "Settings must open from the menu")
	_click("Done")
	await _frames()
	_check(not is_instance_valid(game.settings_panel), "Done must dismiss the settings panel")
	_check(settings_before == [game.nickname, game.volume, game.reduced_shake, game.fullscreen], "Opening and closing settings must preserve values")
	var saved := ConfigFile.new()
	_check(saved.load("user://settings.cfg") == OK and saved.get_value("player", "name") == game.nickname, "Navigation must save the current callsign through the real settings path")

	_click("Host a match")
	await _frames()
	if not _check(game.screen == "lobby" and session.is_host, "Host a match must start a server and open its lobby (UDP 24570 must be free)"):
		await _cleanup()
		return
	_check(game.start_button.disabled, "The host cannot start alone")
	var initial_ready: bool = session.roster[0].ready
	game.ready_button.pressed.emit()
	_check(session.roster[0].ready != initial_ready, "The ready control must update the authoritative roster")
	game.ready_button.pressed.emit()
	_check(session.roster[0].ready == initial_ready, "The ready control must support undoing a toggle")
	# A second local fixture stands in for the remote seat; network transport has
	# separate multi-process tests. All UI actions below use the real Session.
	session.roster.append({"id": 2, "name": "Test Rival", "color": 1, "ready": true, "connected": true})
	session.roster_changed.emit()
	_check(not game.start_button.disabled, "Two ready players must enable Start")
	game.start_button.pressed.emit()
	await _frames()
	_check(game.screen == "battle" and session.state.phase == "aiming", "Starting the lobby must open the live battlefield")
	_prepare_local_turn()
	# Fire unlocks 0.10 s after the last drive input, however fast frames render.
	await create_timer(0.15).timeout
	await _frames()
	_check(game.weapon_buttons.size() == 6 and not game.fire_button.disabled, "The active local player must receive all six weapon controls and Fire")

	game.weapon_buttons[0].grab_focus()
	var initial_angle: float = game.angle
	await _tap(KEY_RIGHT)
	_check(is_equal_approx(game.angle, initial_angle - 1.0) and is_equal_approx(game.angle_slider.value, game.angle), "Arrow aiming must work while a weapon button owns keyboard focus")
	var initial_power: float = game.power
	await _tap(KEY_UP)
	_check(is_equal_approx(game.power, initial_power + 1.0), "Arrow power adjustment must reach the battle controls")
	await _tap(KEY_3)
	_check(game.selected_weapon == 2 and game.weapon_hint.text.contains("Three"), "Number shortcuts must select the corresponding weapon and update its explanation")
	var initial_x: float = session.state.players[0].x
	_key(KEY_D, true)
	await create_timer(0.23).timeout
	_key(KEY_D, false)
	await _frames()
	_check(session.state.players[0].x > initial_x and session.state.players[0].fuel < 80.0, "Holding D must move the authoritative tank and spend fuel")
	_check(game.fuel_label.text != "DRIVE  80 / 80", "The driving allowance shown in the HUD must update")
	await create_timer(0.15).timeout
	await _frames()
	_check(not game.fire_button.disabled, "Fire must unlock by itself once driving stops")

	game.weapon_buttons[0].grab_focus()
	var ammunition_before: int = session.state.players[0].ammo[2]
	await _tap(KEY_SPACE)
	var deadline: int = Time.get_ticks_msec() + 2000
	while session.state.get("phase") == "resolving" and Time.get_ticks_msec() < deadline:
		await process_frame
	await _frames()
	_check(session.state.get("turn_id") == 2 and session.state.players[0].ammo[2] == ammunition_before - 1, "Space must fire the selected weapon exactly once even when another weapon button has focus")
	_check(session.state.phase == "aiming" and session.state.active_id == 2 and game.fire_button.disabled, "After playback, the opponent's turn must disable local firing")
	_check(game.weapon_buttons[2].text.contains("×1"), "The weapon control must show ammunition consumed by the authoritative shot")
	_check(session.state.get("previous_trails", {}).has(1), "A fired shot must preserve the local player's previous trajectory")

	_show_fixture_results()
	await _frames()
	_check(game.screen == "results" and _has_label(str(session.roster[0].name) + " wins!"), "A results snapshot must render the winner")
	_check(_has_label("120 pts") and _has_label("75 pts"), "Results must display both authoritative scores")
	game.rematch_button.pressed.emit()
	_check(session.state.phase == "results" and game.rematch_button.disabled and game.rematch_button.text.contains("1/2"), "Rematch must display the local vote and wait for the other player")
	session._handle_rematch(2)
	await _frames()
	_check(game.screen == "battle" and session.state.round == 1 and session.state.players[0].ammo == [3, 2, 2, 1, 1, 1], "A unanimous rematch must return to battle with a fresh arsenal")
	# The last holdout leaving must not strand players who already voted.
	session.roster.append({"id": 3, "name": "Holdout", "color": 2, "ready": false, "connected": true})
	session._peer_players[103] = 3
	_show_fixture_results()
	session._handle_rematch(1)
	session._handle_rematch(2)
	_check(session.state.phase == "results", "A rematch must wait for every connected player")
	session._on_peer_disconnected(103)
	_check(session.state.phase == "results", "A dropped player's seat must be held through the reconnect window")
	session._deadlines[3] = 0
	session._expire_players()
	_check(session.state.phase == "aiming" and session.roster.size() == 2, "The rematch must start once the last holdout is gone")
	await _frames()
	_test_damage_squash()
	_show_fixture_results()
	await _frames()
	_click("Back to the main menu")
	await create_timer(0.22).timeout
	_check(game.screen == "menu" and not session.is_host, "Leaving results must close the session and return to the menu")
	await _cleanup()


func _test_damage_squash() -> void:
	var arena: Control = game.arena
	var struck := Vector2(300.0, 520.0)
	arena.playback = {"duration": 3.0, "explosions": [
		{"position": Vector2(280.0, 515.0), "time": 1.0, "radius": 48.0, "points": {1: 60}}]}
	arena.elapsed = 0.99
	_check(is_zero_approx(arena._damage_pose(1, struck).compression), "A tank must not squash before the blast lands")
	arena.elapsed = 1.06
	var pose: Dictionary = arena._damage_pose(1, struck)
	_check(pose.compression > 0.25 and pose.lean > 0.0 and pose.flash > 0.0, "A damaged tank must flatten, flash and lean away from the blast")
	_check(is_zero_approx(arena._damage_pose(2, struck).compression), "An undamaged tank must keep its shape")
	arena.elapsed = 1.21
	_check(arena._damage_pose(1, struck).compression < 0.0, "The hull must rebound taller after flattening")
	arena.elapsed = 1.85
	_check(is_zero_approx(arena._damage_pose(1, struck).compression), "The squash must settle completely")
	_check(is_equal_approx(arena.squash_transform(0.3, 0.2).determinant(), 1.0), "Squashing must preserve the tank's area")
	arena.playback = {}


func _prepare_local_turn() -> void:
	var terrain := PackedFloat32Array()
	terrain.resize(1601)
	terrain.fill(520.0)
	session.state.terrain = terrain
	session.state.wind = 0.0
	session.state.active_id = 1
	session.state.order = [1, 2]
	session.state.turn_index = 0
	for index: int in range(2):
		session.state.players[index].x = 300.0 + index * 700.0
		session.state.players[index].y = 520.0
		session.state.players[index].angle = 45.0
		session.state.players[index].power = 35.0
	game.last_turn = -1
	session.state_changed.emit()


func _show_fixture_results() -> void:
	session.state.phase = "results"
	session.state.active_id = -1
	session.state.winner_ids = [1]
	session.state.result_reason = "completed"
	session.state.players[0].score = 120
	session.state.players[1].score = 75
	for player: Dictionary in session.roster:
		player.ready = false
	session.state_changed.emit()
	session.roster_changed.emit()


func _click(prefix: String) -> bool:
	for node: Node in game.find_children("*", "Button", true, false):
		var button := node as Button
		if button.text.begins_with(prefix) and button.is_visible_in_tree():
			if not _check(not button.disabled, "Button must be enabled: " + prefix):
				return false
			button.pressed.emit()
			return true
	_check(false, "Could not find a visible button: " + prefix)
	return false


func _has_label(text: String) -> bool:
	for node: Node in game.find_children("*", "Label", true, false):
		if (node as Label).text == text:
			return true
	return false


func _key(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)


func _tap(code: Key) -> void:
	_key(code, true)
	await process_frame
	_key(code, false)
	await process_frame


func _frames() -> void:
	await process_frame
	await process_frame


func _check(condition: bool, message: String) -> bool:
	checks += 1
	if not condition:
		failures += 1
		push_error(message)
	return condition


func _cleanup() -> void:
	_key(KEY_D, false)
	session._reset()
	session.playback_speed = 1.0
	if is_instance_valid(game):
		game.queue_free()
	await _frames()
	print("UI smoke: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)

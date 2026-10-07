extends SceneTree

var session: Node
var discovery: Node
var role := "client"
var expected_players := 2
var port := 24570
var index := 0
var output_path := ""
var scenario := "match"
var started_ms := 0
var scheduled_turn := -1
var completed := false
var reconnect_started := false
var original_id := 0
var discovery_found := false
var match_started := false
var first_match_id := ""
var results_seen := 0


func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		var parts := argument.trim_prefix("--").split("=", true, 1)
		if parts.size() != 2:
			continue
		match parts[0]:
			"role": role = parts[1]
			"players": expected_players = int(parts[1])
			"port": port = int(parts[1])
			"index": index = int(parts[1])
			"output": output_path = parts[1]
			"scenario": scenario = parts[1]
	_bootstrap.call_deferred()


func _bootstrap() -> void:
	session = root.get_node("Session")
	session.playback_speed = 150.0
	session.session_ended.connect(_on_session_ended)
	discovery = preload("res://scripts/lan_discovery.gd").new()
	root.add_child(discovery)
	started_ms = Time.get_ticks_msec()
	var error: int
	if role == "host":
		error = session.host_game("Host", port)
		discovery.start_host("Network test", port)
	else:
		discovery.start_scan()
		error = session.join_game("127.0.0.1", "Peer %d" % index, port)
	if error != OK:
		_fail("Connection setup returned %d" % error)


func _process(_delta: float) -> bool:
	if session == null or completed:
		return false
	if Time.get_ticks_msec() - started_ms > 65000:
		_fail("Timed out: %s, %s" % [session.status_message, session.state.get("phase", "menu")])
		return false
	if role != "host":
		for entry in discovery.get_hosts():
			if int(entry.port) == port:
				discovery_found = true
	var state: Dictionary = session.state
	if state.is_empty():
		return false
	if session.local_player_id > 0 and original_id == 0:
		original_id = session.local_player_id
	if original_id > 0 and session.local_player_id > 0 and original_id != session.local_player_id:
		_fail("Reconnect changed the stable player identity")
		return false
	if state.get("phase") == "lobby":
		if not _my_roster().get("ready", false):
			session.set_ready(true)
		if role == "host" and session.roster.size() == expected_players and not match_started:
			var everyone_ready := true
			for player in session.roster:
				everyone_ready = everyone_ready and player.ready
			if everyone_ready and Time.get_ticks_msec() - started_ms > 1200:
				match_started = true
				session.start_match()
		return false
	if first_match_id.is_empty():
		first_match_id = str(state.get("match_id", ""))
	if int(state.get("turn_id", 0)) >= 3 and state.get("phase") == "aiming":
		if scenario == "leave" and role == "client":
			completed = true
			session.leave_game()
			_finish_lifecycle({"ok": true, "role": role, "left": true})
			return false
		if scenario == "host_exit" and role == "host":
			completed = true
			session.leave_game()
			_finish_lifecycle({"ok": true, "role": role, "left": true})
			return false
	if scenario == "reconnect" and role == "client" and index == 1 and not reconnect_started and int(state.get("turn_id", 0)) >= 3 and state.get("phase") == "aiming":
		reconnect_started = true
		scheduled_turn = -1
		session.call("_begin_reconnect")
		return false
	if session.paused:
		return false
	if state.get("phase") == "results":
		if scenario == "leave":
			if state.get("result_reason") != "forfeit" or state.get("winner_ids") != [session.local_player_id]:
				_fail("Remaining player did not win by forfeit")
			else:
				_finish_lifecycle({"ok": true, "role": role, "forfeit": true})
			return false
		if scenario == "rematch" and str(state.get("match_id")) == first_match_id:
			if not _my_roster().get("ready", false):
				session.request_rematch()
			return false
		_complete()
		return false
	if state.get("phase") == "aiming" and int(state.get("active_id", 0)) == session.local_player_id:
		var turn_id := int(state.get("turn_id", 0))
		if scheduled_turn != turn_id:
			scheduled_turn = turn_id
			_take_turn(turn_id)
	elif state.get("phase") == "aiming":
		# A non-active peer must not be able to consume another player's turn.
		session.request_fire(0, 45.0, 50.0)
	return false


func _on_session_ended(reason: String) -> void:
	if completed:
		return
	if scenario == "host_exit" and role == "client" and reason == "The host left the game.":
		_finish_lifecycle({"ok": true, "role": role, "host_exit_notified": true})
	else:
		_fail("Unexpected session end: " + reason)


func _finish_lifecycle(result: Dictionary) -> void:
	completed = true
	_write_result(result)
	print("NETWORK_PASS ", JSON.stringify(result))
	await create_timer(0.4).timeout
	quit(0)


func _take_turn(turn_id: int) -> void:
	# These malformed inputs must not consume ammunition or poison the state.
	session.request_move(INF)
	session.request_fire(-1, 45.0, 50.0)
	session.request_fire(0, NAN, 50.0)
	session.request_fire(0, 45.0, 101.0)
	session.request_move(4.0)
	await create_timer(0.18).timeout
	if completed or session.paused or int(session.state.get("turn_id", -1)) != turn_id:
		scheduled_turn = -1
		return
	var player := _my_tank()
	if player.is_empty():
		return
	var weapon := -1
	for i in range(player.ammo.size()):
		if player.ammo[i] > 0:
			weapon = i
			break
	if weapon == -1:
		_fail("Active player has no ammunition")
		return
	var angle := 55.0 if float(player.x) < 800.0 else 125.0
	session.request_fire(weapon, angle, 58.0)
	# Reliable duplicate commands from the same turn must resolve exactly once.
	session.request_fire(weapon, angle, 58.0)


func _my_roster() -> Dictionary:
	for player in session.roster:
		if player.id == session.local_player_id:
			return player
	return {}


func _my_tank() -> Dictionary:
	for player in session.state.get("players", []):
		if player.id == session.local_player_id:
			return player
	return {}


func _complete() -> void:
	if completed:
		return
	completed = true
	var scores: Array = []
	for player in session.state.players:
		var ammunition := 0
		for amount in player.ammo:
			ammunition += int(amount)
		if ammunition != 0:
			_fail("Match finished before every player's ten shots were consumed")
			return
		scores.append({"id": player.id, "score": player.score, "ammo": ammunition})
	if role != "host" and not discovery_found:
		_fail("LAN discovery did not find the host")
		return
	var result := {"ok": true, "role": role, "player_id": session.local_player_id,
		"scores": scores, "turn_id": session.state.turn_id,
		"terrain_hash": var_to_bytes(session.state.terrain).hex_encode().sha256_text(),
		"winner_ids": session.state.get("winner_ids", []),
		"discovery_found": discovery_found, "reconnected": reconnect_started,
		"rematch_completed": str(session.state.match_id) != first_match_id}
	_write_result(result)
	print("NETWORK_PASS ", JSON.stringify(result))
	await create_timer(0.4).timeout
	quit(0)


func _fail(reason: String) -> void:
	completed = true
	_write_result({"ok": false, "reason": reason, "role": role})
	push_error("NETWORK_FAIL: " + reason)
	quit(1)


func _write_result(result: Dictionary) -> void:
	if not output_path.is_empty():
		var file := FileAccess.open(output_path, FileAccess.WRITE)
		if file != null:
			file.store_string(JSON.stringify(result))

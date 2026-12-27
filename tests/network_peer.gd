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
var grace_verified := false
var frozen_result_hash := ""
var rejection_wait_ms := 0
var playback_digests: Array = []
var expected_terrain := PackedFloat32Array()
var expected_tanks: Array = []
var physics_snapshots_verified := 0
var movement_timelines_verified := 0
var settling_fixture_started := false
var settling_client_started := false
var flat_driving_verified := false
var airborne_lock_verified := false
# Kept referenced but never polled, so the host is not told about the drop.
var abandoned_peer: MultiplayerPeer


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
	session.state_changed.connect(_capture_results)
	session.shot_started.connect(_validate_playback)
	discovery = preload("res://scripts/lan_discovery.gd").new()
	root.add_child(discovery)
	started_ms = Time.get_ticks_msec()
	var error: int
	if role == "host":
		error = session.host_game("Host", port)
		discovery.start_host("Network test", port)
	else:
		discovery.start_scan()
		if scenario in ["full", "running"] and index == expected_players:
			await create_timer(1.5).timeout
		if scenario == "protocol":
			session.multiplayer.connected_to_server.disconnect(Callable(session, "_on_connected"))
			# Version 1 is the previous public physics build, not a made-up version.
			session.multiplayer.connected_to_server.connect(func(): session.rpc_id(1, "_hello", 1, "Previous build", ""))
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
		var matching_hosts := 0
		for entry in discovery.get_hosts():
			if int(entry.port) == port:
				discovery_found = true
				matching_hosts += 1
		if matching_hosts > 1:
			_fail("Discovery listed one host more than once")
			return false
	var state: Dictionary = session.state
	if state.is_empty():
		return false
	if scenario == "protocol" and role == "host" and Time.get_ticks_msec() - started_ms > 2500:
		if session.roster.size() != 1:
			_fail("Wrong-protocol peer was admitted to the lobby")
		else:
			_finish_lifecycle({"ok": true, "role": role, "protocol_rejected": true})
		return false
	if scenario == "expiry" and role == "host" and not grace_verified:
		var deadlines: Dictionary = session.get("_deadlines")
		if not deadlines.is_empty():
			if not session.paused:
				_fail("Disconnected player's match did not pause")
				return false
			for id in deadlines.keys():
				if int(deadlines[id]) - Time.get_ticks_msec() < 29000:
					_fail("Reconnect grace was not initialized to 30 seconds")
					return false
				# Advance this host-only test deadline after checking the real policy.
				deadlines[id] = Time.get_ticks_msec() + 100
			grace_verified = true
	if session.local_player_id > 0 and original_id == 0:
		original_id = session.local_player_id
	if original_id > 0 and session.local_player_id > 0 and original_id != session.local_player_id:
		_fail("Reconnect changed the stable player identity")
		return false
	if state.get("phase") == "lobby":
		if scenario == "full":
			if role == "host" and session.roster.size() == expected_players:
				if rejection_wait_ms == 0:
					rejection_wait_ms = Time.get_ticks_msec() + 5500
				if Time.get_ticks_msec() > rejection_wait_ms:
					state["test_complete"] = true
					session.call("_publish")
			if state.get("test_complete", false):
				_finish_lifecycle({"ok": true, "role": role, "full_preserved": session.roster.size() == expected_players})
			return false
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
	if scenario == "settling":
		if role == "host" and not settling_fixture_started:
			settling_fixture_started = true
			_prepare_settling_fixture()
		if role == "client" and state.get("settling_fixture", false) and not settling_client_started:
			settling_client_started = true
			_test_airborne_lock()
		if int(state.get("turn_id", 0)) > 1 and state.get("phase") == "aiming":
			_finish_lifecycle({"ok": true, "role": role, "flat_driving_verified": flat_driving_verified,
				"airborne_lock_verified": airborne_lock_verified, "physics_snapshots_verified": physics_snapshots_verified,
				"tank_poses_hash": _tank_poses_hash(), "playback_digests": playback_digests})
		return false
	if scenario == "running":
		if role == "host":
			if rejection_wait_ms == 0:
				rejection_wait_ms = Time.get_ticks_msec() + 2500
			if Time.get_ticks_msec() > rejection_wait_ms:
				state["test_complete"] = true
				session.call("_publish")
		if state.get("test_complete", false):
			_finish_lifecycle({"ok": true, "role": role, "running_preserved": session.roster.size() == expected_players})
		return false
	if int(state.get("turn_id", 0)) >= 3 and state.get("phase") == "aiming":
		if scenario == "expiry" and role == "client":
			completed = true
			session.call("_reset")
			_finish_lifecycle({"ok": true, "role": role, "dropped": true})
			return false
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
	if scenario == "takeover" and role == "client" and not reconnect_started and int(state.get("turn_id", 0)) >= 3 and state.get("phase") == "aiming":
		# Vanish without telling the host, as a dead link does, then come back
		# while the host still believes the old connection is alive.
		reconnect_started = true
		scheduled_turn = -1
		abandoned_peer = session.multiplayer.multiplayer_peer
		session.multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
		session.call("_begin_reconnect")
		return false
	if scenario == "reconnect" and role == "client" and index == 1 and not reconnect_started and int(state.get("turn_id", 0)) >= 3 and state.get("phase") == "aiming":
		reconnect_started = true
		scheduled_turn = -1
		session.call("_begin_reconnect")
		return false
	if session.paused:
		return false
	if state.get("phase") == "results":
		if scenario == "results_disconnect":
			if role == "client":
				completed = true
				session.leave_game()
				_finish_lifecycle({"ok": true, "role": role, "left": true})
			elif session.roster.size() == 1:
				if var_to_bytes(state).hex_encode().sha256_text() != frozen_result_hash:
					_fail("Leaving the results screen changed the completed match")
				else:
					_finish_lifecycle({"ok": true, "role": role, "results_frozen": true})
			return false
		if scenario in ["leave", "expiry"]:
			if state.get("result_reason") != "forfeit" or state.get("winner_ids") != [session.local_player_id]:
				_fail("Remaining player did not win by forfeit")
			else:
				_finish_lifecycle({"ok": true, "role": role, "forfeit": true, "grace_verified": grace_verified})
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
	elif scenario == "protocol" and role == "client" and reason == "Game versions do not match.":
		_finish_lifecycle({"ok": true, "role": role, "protocol_rejected": true})
	elif scenario == "full" and index == expected_players and reason == "This game is full.":
		_finish_lifecycle({"ok": true, "role": role, "extra_rejected": true})
	elif scenario == "running" and index == expected_players and reason == "This game is already in progress.":
		_finish_lifecycle({"ok": true, "role": role, "extra_rejected": true})
	else:
		_fail("Unexpected session end: " + reason)


func _capture_results() -> void:
	if session.state.get("phase") in ["aiming", "results"] and not expected_terrain.is_empty():
		if session.state.terrain != expected_terrain:
			_fail("Playback terrain patches differ from the authoritative snapshot")
			return
		for track: Dictionary in expected_tanks:
			var found := false
			for tank: Dictionary in session.state.players:
				if int(tank.id) != int(track.id):
					continue
				found = true
				var final_position: Vector2 = track.points[-1]
				if final_position.distance_to(Vector2(float(tank.x), float(tank.y))) > 0.002 or absf(float(track.angles[-1]) - float(tank.get("body_angle", 0.0))) > 0.002:
					_fail("Playback tank landing differs from the authoritative snapshot")
					return
			if not found:
				_fail("Playback contains an unknown tank")
				return
		physics_snapshots_verified += 1
		expected_terrain.clear()
		expected_tanks.clear()
	if session.state.get("phase") == "results" and frozen_result_hash.is_empty():
		frozen_result_hash = var_to_bytes(session.state).hex_encode().sha256_text()


func _validate_playback(playback: Dictionary) -> void:
	if not playback.has("tank_tracks"):
		_fail("Shot playback is missing tank fall/landing tracks")
		return
	var duration := float(playback.get("duration", 0.0))
	expected_terrain = session.state.terrain.duplicate()
	expected_tanks = playback.tank_tracks.duplicate(true)
	for track: Dictionary in expected_tanks:
		if not _valid_timeline(track, duration):
			_fail("Shot tank timeline has invalid points, angles or timing")
			return
	for explosion: Dictionary in playback.get("explosions", []):
		if not explosion.has("terrain_patch"):
			_fail("An explosion omitted its terrain patch")
			return
		var patch: Dictionary = explosion.terrain_patch
		var start := int(patch.get("start", -1))
		var heights: PackedFloat32Array = patch.get("heights", PackedFloat32Array())
		if start < 0 or start + heights.size() > expected_terrain.size():
			_fail("Explosion terrain patch lies outside the map")
			return
		for i in range(heights.size()):
			if not is_finite(heights[i]):
				_fail("Explosion terrain patch contains a non-finite height")
				return
			expected_terrain[start + i] = heights[i]
	playback_digests.append(var_to_bytes(playback).hex_encode().sha256_text())


func _valid_timeline(track: Dictionary, duration: float) -> bool:
	var points: PackedVector2Array = track.get("points", PackedVector2Array())
	var times: PackedFloat32Array = track.get("times", PackedFloat32Array())
	var angles: PackedFloat32Array = track.get("angles", PackedFloat32Array())
	if points.is_empty() or points.size() != times.size() or points.size() != angles.size():
		return false
	var previous_time := -0.001
	for i in range(points.size()):
		if not points[i].is_finite() or not is_finite(angles[i]) or not is_finite(times[i]):
			return false
		if times[i] < previous_time or times[i] < 0.0 or times[i] > duration + 0.001:
			return false
		previous_time = times[i]
	return true


func _prepare_settling_fixture() -> void:
	var simulation = session.get("_sim")
	var terrain: PackedFloat32Array = session.state.terrain.duplicate()
	terrain.fill(650.0)
	session.state.terrain = terrain
	session.state.active_id = session.local_player_id
	var host_tank: Dictionary = session.state.players[0]
	host_tank.x = 200.0
	host_tank.y = 650.0
	host_tank.body_angle = 0.0
	var other: Dictionary = session.state.players[1]
	other.x = 1050.0
	other.y = 650.0
	other.body_angle = 0.0
	var ammo: Array = host_tank.ammo.duplicate()
	session.request_move(4.0)
	session.request_move(4.0)
	if not is_equal_approx(float(host_tank.x), 204.0) or not is_equal_approx(float(host_tank.fuel), 76.0):
		_fail("Duplicate movement requests bypassed the 80 ms host rate limit")
		return
	await create_timer(0.095).timeout
	session.request_move(4.0)
	session.request_fire(0, 45.0, 50.0)
	if not is_equal_approx(float(host_tank.x), 208.0) or session.state.phase != "aiming" or host_tank.ammo != ammo:
		_fail("Grounded driving cadence or fire-after-movement lock failed")
		return
	flat_driving_verified = true
	await create_timer(0.095).timeout
	# The tank leans over the lip of a high ledge. Driving eight units clears
	# its last support and produces a substantial physical fall.
	for x in range(293):
		terrain[x] = 500.0
	session.state.terrain = terrain
	host_tank.x = 1100.0
	host_tank.y = 650.0
	host_tank.body_angle = 0.0
	other.x = 300.0
	var pose: Dictionary = simulation.ground_pose(terrain, float(other.x))
	other.y = pose.y
	other.body_angle = pose.body_angle
	session.state.active_id = other.id
	session.state["settling_fixture"] = true
	session.call("_publish")


func _test_airborne_lock() -> void:
	var original_ammo: Array = _my_tank().ammo.duplicate()
	session.request_move(8.0)
	var deadline := Time.get_ticks_msec() + 2000
	while not completed and not _my_tank().get("settling", false) and Time.get_ticks_msec() < deadline:
		await create_timer(0.01).timeout
	if not _my_tank().get("settling", false) or not _my_tank().get("move_airborne", false):
		_fail("Driving off a ledge did not publish an airborne settling lock")
		return
	var tank := _my_tank()
	if not _valid_timeline(tank.move_track, float(tank.move_duration)) or float(tank.move_duration) <= 0.12:
		_fail("Ledge fall omitted its physical movement timeline")
		return
	var settled_x := float(tank.x)
	var fuel := float(tank.fuel)
	session.request_move(4.0)
	session.request_fire(0, 60.0, 60.0)
	await create_timer(0.12).timeout
	if session.state.phase != "aiming" or _my_tank().ammo != original_ammo or not is_equal_approx(float(_my_tank().x), settled_x) or not is_equal_approx(float(_my_tank().fuel), fuel):
		_fail("A falling tank moved or fired before the landing completed")
		return
	while not completed and _my_tank().get("settling", false) and Time.get_ticks_msec() < deadline:
		await create_timer(0.01).timeout
	if _my_tank().get("settling", false):
		_fail("Host never published the end of the physical landing")
		return
	airborne_lock_verified = true
	await create_timer(0.02).timeout
	session.request_fire(0, 60.0, 60.0)


func _finish_lifecycle(result: Dictionary) -> void:
	completed = true
	_write_result(result)
	print("NETWORK_PASS ", JSON.stringify(result))
	await create_timer(0.4).timeout
	quit(0)


func _take_turn(turn_id: int) -> void:
	# These malformed inputs must not consume ammunition or poison the state.
	var original_ammo = _my_tank().ammo.duplicate()
	session.request_move(INF)
	session.request_fire(-1, 45.0, 50.0)
	session.request_fire(0, NAN, 50.0)
	session.request_fire(0, 45.0, 101.0)
	for invalid_values in [
		{"match_id": "stale-match", "turn_id": turn_id, "weapon": 0, "angle": 45.0, "power": 50.0},
		{"match_id": session.state.match_id, "turn_id": -999, "weapon": 0, "angle": 45.0, "power": 50.0}]:
		if role == "host":
			session.call("_handle_action", session.local_player_id, "fire", invalid_values)
		else:
			session.rpc_id(1, "_action", "fire", invalid_values)
	await create_timer(0.09).timeout
	if completed:
		return
	if session.paused:
		scheduled_turn = -1
		return
	if session.state.get("phase") != "aiming" or int(session.state.get("turn_id", -1)) != turn_id or _my_tank().ammo != original_ammo:
		_fail("Invalid or stale commands changed the turn or ammunition")
		return
	session.request_move(4.0)
	await create_timer(0.18).timeout
	var moved_tank := _my_tank()
	if moved_tank.has("move_track"):
		if not _valid_timeline(moved_tank.move_track, float(moved_tank.get("move_duration", 0.0))):
			_fail("Movement timeline was not serialized correctly")
			return
		movement_timelines_verified += 1
	while not completed and not session.paused and _my_tank().get("settling", false):
		await create_timer(0.05).timeout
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
		"tank_poses_hash": _tank_poses_hash(),
		"playback_digests": playback_digests,
		"physics_snapshots_verified": physics_snapshots_verified,
		"movement_timelines_verified": movement_timelines_verified,
		"discovery_found": discovery_found, "reconnected": reconnect_started,
		"rematch_completed": str(session.state.match_id) != first_match_id}
	_write_result(result)
	print("NETWORK_PASS ", JSON.stringify(result))
	await create_timer(0.4).timeout
	quit(0)


func _tank_poses_hash() -> String:
	var poses: Array = []
	for tank: Dictionary in session.state.players:
		poses.append([tank.id, tank.x, tank.y, tank.get("body_angle", 0.0)])
	return var_to_bytes(poses).hex_encode().sha256_text()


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

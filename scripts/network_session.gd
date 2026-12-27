extends Node

signal state_changed()
signal roster_changed()
signal status_changed(message: String)
signal shot_started(playback: Dictionary)
signal session_ended(reason: String)

const Simulation = preload("res://scripts/game_simulation.gd")
const PROTOCOL := 2
const GAME_PORT := 24570
const RECONNECT_MS := 30000
const MAX_PLAYERS := 4
# Spare connections let the host explain a rejection and accept a returning player
# whose old connection has not timed out yet.
const MAX_CONNECTIONS := 8
const MOVE_LOCK_MS := 80

var state: Dictionary = {}
var roster: Array = []
var local_player_id := 0
var is_host := false
var status_message := ""
var paused := false
# Used only by the headless network test. Production keeps real-time playback.
var playback_speed := 1.0

var _sim = Simulation.new()
var _peer_players: Dictionary = {}
var _tokens: Dictionary = {}
var _deadlines: Dictionary = {}
var _unauthenticated: Dictionary = {}
var _rematch_votes: Dictionary = {}
var _history: Dictionary = {}
var _next_player_id := 1
var _resume_token := ""
var _saved_name := "Player"
var _address := ""
var _port := GAME_PORT
var _reconnecting := false
var _disconnect_started := 0
var _next_retry := 0
var _connect_deadline := 0
var _last_move_ms := -1000
var _fire_after_move_ms := 0
var _resolution_generation := 0
var _pending_final: Dictionary = {}


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func host_game(player_name: String, port: int = GAME_PORT) -> Error:
	_reset()
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_server(port, MAX_CONNECTIONS)
	if error != OK:
		_set_status("Could not host on UDP port %d. It may already be in use." % port)
		return error
	multiplayer.multiplayer_peer = peer
	is_host = true
	_port = port
	local_player_id = 1
	_next_player_id = 2
	_peer_players[1] = 1
	roster = [_make_player(1, player_name, true)]
	state = {"phase": "lobby"}
	_set_status("Hosting a LAN game")
	_publish()
	return OK


func join_game(address: String, player_name: String, port: int = GAME_PORT) -> Error:
	_reset()
	_address = address.strip_edges()
	_saved_name = _clean_name(player_name)
	_port = port
	if _address.is_empty():
		_set_status("Enter the host's LAN address.")
		return ERR_INVALID_PARAMETER
	_set_status("Connecting to %s…" % _address)
	return _connect_client()


func leave_game() -> void:
	var departing_peer = multiplayer.multiplayer_peer
	if is_host:
		_shutdown.rpc("The host left the game.")
	elif local_player_id > 0 and _connected():
		_leave_request.rpc_id(1)
	_flush_peer()
	_reset(false)
	_close_departing_peer(departing_peer)
	session_ended.emit("You left the game.")


func _close_departing_peer(peer: MultiplayerPeer) -> void:
	# Give the reliable leave/shutdown notice time to arrive before sending ENet's
	# disconnect. Closing immediately can discard the queued reliable command.
	for _i in range(3):
		await get_tree().create_timer(0.05).timeout
		if peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED:
			break
		peer.poll()
		if peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED:
			break
		if peer is ENetMultiplayerPeer and peer.host != null:
			peer.host.flush()
	peer.close()


func set_ready(value: bool) -> void:
	if is_host:
		_handle_ready(local_player_id, value)
	elif _connected():
		_ready_request.rpc_id(1, value)


func start_match() -> void:
	if not is_host or state.get("phase") != "lobby" or roster.size() < 2:
		return
	for player in roster:
		if not player.connected or not player.ready:
			_set_status("Everyone must be connected and ready.")
			return
	_begin_match()


func request_move(distance: float) -> void:
	_submit("move", {"distance": distance})


func request_fire(weapon: int, angle: float, power: float) -> void:
	_submit("fire", {"weapon": weapon, "angle": angle, "power": power})


func request_rematch() -> void:
	if is_host:
		_handle_rematch(local_player_id)
	elif _connected():
		_rematch_request.rpc_id(1)


func _make_player(id: int, player_name: String, ready_value: bool = false) -> Dictionary:
	var used_colors: Array = []
	for player in roster:
		used_colors.append(int(player.color))
	var color_index := 0
	for candidate in range(4):
		if not used_colors.has(candidate):
			color_index = candidate
			break
	return {"id": id, "name": _clean_name(player_name), "color": color_index,
		"ready": ready_value, "connected": true}


func _clean_name(value: String) -> String:
	var cleaned := value.strip_edges().replace("\n", " ").replace("\r", " ").left(20)
	return cleaned if not cleaned.is_empty() else "Player"


func _connect_client() -> Error:
	_close_peer()
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_client(_address, _port)
	if error != OK:
		_next_retry = Time.get_ticks_msec() + 1500
		_set_status("Could not connect to the host.")
		return error
	multiplayer.multiplayer_peer = peer
	_connect_deadline = Time.get_ticks_msec() + 4000
	return OK


func _connected() -> bool:
	return multiplayer.multiplayer_peer != null and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func _on_peer_connected(peer_id: int) -> void:
	if is_host:
		_unauthenticated[peer_id] = Time.get_ticks_msec() + 5000


func _on_connected() -> void:
	_hello.rpc_id(1, PROTOCOL, _saved_name, _resume_token)


@rpc("any_peer", "call_remote", "reliable")
func _hello(protocol: int, player_name: String, token: String) -> void:
	if not is_host:
		return
	var peer_id := multiplayer.get_remote_sender_id()
	if _peer_players.has(peer_id):
		return
	if protocol != PROTOCOL:
		_reject_peer(peer_id, "Game versions do not match.")
		return
	var player_id := 0
	if not token.is_empty() and _tokens.has(token):
		player_id = int(_tokens[token])
		var player := _roster_player(player_id)
		if player.is_empty() or (not player.connected and not _deadlines.has(player_id)):
			_reject_peer(peer_id, "This seat is no longer available.")
			return
		if player.connected:
			# The client noticed the drop first. Its secret token proves the seat is
			# theirs, so replace the stale connection instead of rejecting them.
			_release_stale_peer(player_id)
		elif Time.get_ticks_msec() > int(_deadlines[player_id]):
			_reject_peer(peer_id, "The reconnect window has expired.")
			return
		player.connected = true
		_deadlines.erase(player_id)
	else:
		if not token.is_empty():
			_reject_peer(peer_id, "Your previous game has ended.")
			return
		if state.get("phase") != "lobby":
			_reject_peer(peer_id, "This game is already in progress.")
			return
		if roster.size() >= MAX_PLAYERS:
			_reject_peer(peer_id, "This game is full.")
			return
		player_id = _next_player_id
		_next_player_id += 1
		roster.append(_make_player(player_id, player_name))
		token = Crypto.new().generate_random_bytes(24).hex_encode()
		_tokens[token] = player_id
	_peer_players[peer_id] = player_id
	_unauthenticated.erase(peer_id)
	_identity.rpc_id(peer_id, player_id, token)
	_sync_pause()
	_set_status("%s connected." % _roster_player(player_id).name)
	_publish()
	if state.get("phase") == "resolving" and not _pending_final.is_empty():
		_notice.rpc_id(peer_id, "Reconnected. The current shot is finishing.")


func _release_stale_peer(player_id: int) -> void:
	for old_peer in _peer_players.keys():
		if int(_peer_players[old_peer]) == player_id:
			# Forget the mapping first so the disconnect signal does not pause the match.
			_peer_players.erase(old_peer)
			if multiplayer.get_peers().has(old_peer):
				multiplayer.disconnect_peer(old_peer)


@rpc("authority", "call_remote", "reliable")
func _identity(player_id: int, token: String) -> void:
	local_player_id = player_id
	_resume_token = token
	_reconnecting = false
	_connect_deadline = 0
	_set_status("Connected to the LAN game")


func _reject_peer(peer_id: int, reason: String) -> void:
	_rejected.rpc_id(peer_id, reason)
	_unauthenticated.erase(peer_id)
	var peer = multiplayer.multiplayer_peer
	await get_tree().create_timer(0.15).timeout
	if is_host and multiplayer.multiplayer_peer == peer and multiplayer.get_peers().has(peer_id):
		peer.disconnect_peer(peer_id)


@rpc("authority", "call_remote", "reliable")
func _rejected(reason: String) -> void:
	_reset()
	_set_status(reason)
	session_ended.emit(reason)


@rpc("any_peer", "call_remote", "reliable")
func _ready_request(value: bool) -> void:
	if is_host:
		_handle_ready(int(_peer_players.get(multiplayer.get_remote_sender_id(), 0)), value)


func _handle_ready(id: int, value: bool) -> void:
	if state.get("phase") != "lobby":
		return
	var player := _roster_player(id)
	if not player.is_empty() and player.connected:
		player.ready = value
		_publish()


func _begin_match() -> void:
	_history.clear()
	_rematch_votes.clear()
	_deadlines.clear()
	paused = false
	_last_move_ms = -1000
	_fire_after_move_ms = 0
	state = _sim.new_match(roster.duplicate(true), randi())
	for player in state.get("players", []):
		player["settling"] = false
	state["previous_trails"] = {}
	_set_status("Match started")
	_publish()


func _submit(kind: String, values: Dictionary) -> void:
	values["match_id"] = state.get("match_id", "")
	values["turn_id"] = state.get("turn_id", -1)
	if is_host:
		_handle_action(local_player_id, kind, values)
	elif _connected() and not _reconnecting:
		_action.rpc_id(1, kind, values)


@rpc("any_peer", "call_remote", "reliable")
func _action(kind: String, values: Dictionary) -> void:
	if is_host:
		_handle_action(int(_peer_players.get(multiplayer.get_remote_sender_id(), 0)), kind, values)


func _handle_action(id: int, kind: String, values: Dictionary) -> void:
	if id <= 0 or paused or state.get("phase") != "aiming" or int(state.get("active_id", 0)) != id:
		return
	if values.get("match_id") != state.get("match_id") or values.get("turn_id") != state.get("turn_id"):
		return
	if _tank(id).get("settling", false):
		return
	if kind == "move":
		if Time.get_ticks_msec() - _last_move_ms < MOVE_LOCK_MS:
			return
		var distance = values.get("distance")
		if not _valid_number(distance) or absf(float(distance)) > 8.0 or is_zero_approx(float(distance)):
			return
		if _sim.move_tank(state, id, float(distance)):
			_last_move_ms = Time.get_ticks_msec()
			var tank := _tank(id)
			# The simulation supplies the complete drive/fall/landing timeline.
			# Grounded driving can continue every 80 ms; an airborne tank must
			# finish landing before another move, and every move delays firing.
			var duration := maxf(float(tank.get("move_duration", 0.08)), 0.08)
			_fire_after_move_ms = _last_move_ms + int(ceil(duration * 1000.0))
			if tank.get("move_airborne", false):
				tank["settling"] = true
				_finish_settling(id, duration)
			_publish()
	elif kind == "fire":
		if Time.get_ticks_msec() < _fire_after_move_ms:
			return
		var weapon = values.get("weapon")
		var angle = values.get("angle")
		var power = values.get("power")
		if not weapon is int or not _valid_number(angle) or not _valid_number(power):
			return
		if weapon < 0 or weapon >= 6 or float(angle) < 0.0 or float(angle) > 180.0 or float(power) < 5.0 or float(power) > 100.0:
			return
		var tank := _tank(id)
		var ammo = tank.get("ammo", [])
		if tank.is_empty() or weapon >= ammo.size() or int(ammo[weapon]) <= 0 or tank.get("retired", false):
			return
		_resolve(id, int(weapon), float(angle), float(power))


func _finish_settling(id: int, duration: float) -> void:
	var match_id = state.get("match_id")
	var turn_id = state.get("turn_id")
	await get_tree().create_timer(duration).timeout
	if not is_host or state.get("match_id") != match_id or state.get("turn_id") != turn_id:
		return
	var tank := _tank(id)
	if not tank.is_empty():
		tank["settling"] = false
		# On a busy machine this frame timer can finish a few milliseconds before the
		# wall-clock lock. Release both together, or a shot fired on landing is ignored.
		_fire_after_move_ms = 0
		_publish()


func _valid_number(value) -> bool:
	return (value is int or value is float) and is_finite(float(value))


func _resolve(id: int, weapon: int, angle: float, power: float) -> void:
	var playback: Dictionary = _sim.resolve_shot(state, id, weapon, angle, power)
	if playback.is_empty() or not playback.has("state"):
		return
	_pending_final = playback["state"].duplicate(true)
	playback.erase("state")
	playback["shooter_id"] = id
	playback["weapon"] = weapon
	_history[id] = playback.get("trails", []).duplicate(true)
	_pending_final["previous_trails"] = _history.duplicate(true)
	var shooter := _tank(id)
	shooter["angle"] = angle
	shooter["power"] = power
	shooter["fuel"] = 0.0
	for final_player in _pending_final.get("players", []):
		if int(final_player.id) == id:
			shooter["ammo"] = final_player.ammo.duplicate()
			break
	state["phase"] = "resolving"
	state["last_shooter_id"] = id
	_resolution_generation += 1
	var generation := _resolution_generation
	_publish()
	_playback.rpc(playback)
	shot_started.emit(playback)
	var duration := maxf(0.01, float(playback.get("duration", 1.0)) / maxf(playback_speed, 0.01))
	await get_tree().create_timer(duration).timeout
	if not is_host or generation != _resolution_generation:
		return
	state = _pending_final
	_pending_final = {}
	if state.get("phase") == "results":
		for player in roster:
			player.ready = false
	_last_move_ms = -1000
	_fire_after_move_ms = 0
	_sync_pause()
	_expire_players()
	_publish()


@rpc("authority", "call_remote", "reliable")
func _playback(playback: Dictionary) -> void:
	shot_started.emit(playback)


func _publish() -> void:
	if not is_host:
		return
	_snapshot.rpc(state, roster, paused)
	state_changed.emit()
	roster_changed.emit()


@rpc("authority", "call_remote", "reliable")
func _snapshot(new_state: Dictionary, new_roster: Array, is_paused: bool) -> void:
	state = new_state
	roster = new_roster
	paused = is_paused
	state_changed.emit()
	roster_changed.emit()


@rpc("authority", "call_remote", "reliable")
func _notice(message: String) -> void:
	_set_status(message)


func _on_peer_disconnected(peer_id: int) -> void:
	if not is_host:
		return
	_unauthenticated.erase(peer_id)
	if not _peer_players.has(peer_id):
		return
	var id := int(_peer_players[peer_id])
	_peer_players.erase(peer_id)
	var player := _roster_player(id)
	if player.is_empty():
		return
	player.connected = false
	player.ready = false
	_deadlines[id] = Time.get_ticks_msec() + RECONNECT_MS
	_rematch_votes.erase(id)
	_sync_pause()
	_set_status("%s disconnected. Holding their seat for 30 seconds." % player.name)
	_publish()


func _sync_pause() -> void:
	paused = not _deadlines.is_empty() and state.get("phase") not in ["lobby", "results"]


func _expire_players() -> void:
	if state.get("phase") == "resolving":
		return
	var changed := false
	var previous_phase: String = str(state.get("phase", ""))
	for id in _deadlines.keys():
		if Time.get_ticks_msec() < int(_deadlines[id]):
			continue
		_deadlines.erase(id)
		for token in _tokens.keys():
			if _tokens[token] == id:
				_tokens.erase(token)
		if state.get("phase") in ["lobby", "results"]:
			# A completed match is immutable. Retiring an absent lobby seat must
			# not turn an already-earned points victory into a DNF.
			roster = roster.filter(func(player): return player.id != id)
		else:
			_sim.retire_player(state, int(id))
		changed = true
	if changed:
		if previous_phase != "results" and state.get("phase") == "results":
			for player in roster:
				player.ready = false
		_sync_pause()
		if state.get("phase") == "results":
			_set_status("Match complete. Vote for a rematch.")
		elif state.get("phase") == "lobby":
			_set_status("Lobby updated. Waiting for players to ready up.")
		elif paused:
			_set_status("Waiting for disconnected players to reconnect…")
		else:
			_set_status("Disconnected player retired. Play resumes.")
		# The departed player may have been the only one who had not voted.
		if not _start_agreed_rematch():
			_publish()


@rpc("any_peer", "call_remote", "reliable")
func _leave_request() -> void:
	if not is_host:
		return
	var peer_id := multiplayer.get_remote_sender_id()
	if _peer_players.has(peer_id):
		var id := int(_peer_players[peer_id])
		_on_peer_disconnected(peer_id)
		_deadlines[id] = 0
		_expire_players()


func _on_server_disconnected() -> void:
	if not is_host and local_player_id > 0:
		_begin_reconnect()


func _begin_reconnect() -> void:
	if not _reconnecting:
		_disconnect_started = Time.get_ticks_msec()
	_reconnecting = true
	paused = true
	_connect_deadline = 0
	_close_peer()
	_next_retry = Time.get_ticks_msec() + 750
	_set_status("Connection lost. Reconnecting for up to 30 seconds…")
	state_changed.emit()


func _on_connection_failed() -> void:
	_close_peer()
	_connect_deadline = 0
	if _reconnecting:
		_next_retry = Time.get_ticks_msec() + 1500
	else:
		var reason := "Could not reach the host. Check its LAN address and UDP firewall access."
		_reset()
		_set_status(reason)
		session_ended.emit(reason)


@rpc("authority", "call_remote", "reliable")
func _shutdown(reason: String) -> void:
	_reset()
	_set_status(reason)
	session_ended.emit(reason)


@rpc("any_peer", "call_remote", "reliable")
func _rematch_request() -> void:
	if is_host:
		_handle_rematch(int(_peer_players.get(multiplayer.get_remote_sender_id(), 0)))


func _handle_rematch(id: int) -> void:
	if state.get("phase") != "results" or id <= 0:
		return
	var player := _roster_player(id)
	if player.is_empty() or not player.connected:
		return
	_rematch_votes[id] = true
	player.ready = true
	state["rematch_votes"] = _rematch_votes.keys()
	if not _start_agreed_rematch():
		_publish()


func _start_agreed_rematch() -> bool:
	if state.get("phase") != "results":
		return false
	var eligible: Array = roster.filter(func(entry): return entry.connected)
	if eligible.size() < 2:
		return false
	for entry in eligible:
		if not _rematch_votes.has(entry.id):
			return false
	roster = eligible
	_begin_match()
	return true


func _roster_player(id: int) -> Dictionary:
	for player in roster:
		if int(player.id) == id:
			return player
	return {}


func _tank(id: int) -> Dictionary:
	for player in state.get("players", []):
		if int(player.id) == id:
			return player
	return {}


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if is_host:
		_expire_players()
		for peer_id in _unauthenticated.keys():
			if now > int(_unauthenticated[peer_id]):
				_unauthenticated.erase(peer_id)
				multiplayer.multiplayer_peer.disconnect_peer(int(peer_id))
		return
	if _connect_deadline > 0 and now > _connect_deadline:
		_on_connection_failed()
	if not _reconnecting:
		return
	if now - _disconnect_started >= RECONNECT_MS:
		var reason := "The host could not be reached. The session has ended."
		_reset()
		_set_status(reason)
		session_ended.emit(reason)
	elif _connect_deadline == 0 and now >= _next_retry:
		_connect_client()


func _set_status(message: String) -> void:
	status_message = message
	status_changed.emit(message)
	if is_host:
		_notice.rpc(message)


func _flush_peer() -> void:
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
		if peer.host != null:
			peer.host.flush()


func _close_peer() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func _reset(close_connection: bool = true) -> void:
	_resolution_generation += 1
	if close_connection:
		_close_peer()
	else:
		multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	is_host = false
	state = {}
	roster = []
	local_player_id = 0
	paused = false
	_peer_players.clear()
	_tokens.clear()
	_deadlines.clear()
	_unauthenticated.clear()
	_rematch_votes.clear()
	_history.clear()
	_pending_final.clear()
	_last_move_ms = -1000
	_fire_after_move_ms = 0
	_resume_token = ""
	_reconnecting = false
	_connect_deadline = 0
	state_changed.emit()
	roster_changed.emit()

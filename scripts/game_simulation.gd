class_name GameSimulation
extends RefCounted

const WORLD_WIDTH: int = 1600
const WORLD_HEIGHT: int = 780
const SHELL: int = 0
const HEAVY: int = 1
const SCATTER: int = 2
const BURROWER: int = 3
const ROLLER: int = 4
const SKIPPER: int = 5

var balance = preload("res://resources/balance.tres")


func new_match(roster: Array, seed_value: int) -> Dictionary:
	if roster.size() < 2 or roster.size() > 4:
		return {}
	var ids: Array = []
	for entry: Dictionary in roster:
		if not entry.has("id") or ids.has(int(entry["id"])):
			return {}
		ids.append(int(entry["id"]))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var terrain := PackedFloat32Array()
	terrain.resize(WORLD_WIDTH + 1)
	var phase_a: float = rng.randf_range(0.0, TAU)
	var phase_b: float = rng.randf_range(0.0, TAU)
	var phase_c: float = rng.randf_range(0.0, TAU)
	for x: int in range(WORLD_WIDTH + 1):
		terrain[x] = 530.0 + 48.0 * sin(float(x) / 270.0 + phase_a) + 24.0 * sin(float(x) / 117.0 + phase_b) + 9.0 * sin(float(x) / 57.0 + phase_c)
	var players: Array = []
	for index: int in range(roster.size()):
		var entry: Dictionary = roster[index]
		var x: float = float(index + 1) * float(WORLD_WIDTH) / float(roster.size() + 1)
		players.append({
			"id": int(entry["id"]), "name": str(entry.get("name", "Player %d" % (index + 1))),
			"color": int(entry.get("color", index)), "x": x,
			"y": _support_height(terrain, x), "score": 0,
			"ammo": balance.initial_ammo.duplicate(), "fuel": balance.movement_per_turn,
			"angle": 45.0 if x < WORLD_WIDTH / 2.0 else 135.0,
			"power": 55.0, "retired": false,
		})
	var order: Array = ids.duplicate()
	for index: int in range(order.size() - 1, 0, -1):
		var other: int = rng.randi_range(0, index)
		var previous: int = order[index]
		order[index] = order[other]
		order[other] = previous
	var state: Dictionary = {
		"phase": "aiming", "match_id": "match_%d" % seed_value, "seed": seed_value,
		"round": 1, "turn_id": 1, "active_id": order[0], "players": players,
		"terrain": terrain, "wind": rng.randf_range(-balance.maximum_wind, balance.maximum_wind),
		"order": order, "turn_index": 0, "rng_state": rng.state,
		"winner_ids": [], "result_reason": "",
	}
	return state


func move_tank(state: Dictionary, player_id: int, distance: float) -> bool:
	if not _can_act(state, player_id) or not is_finite(distance) or is_zero_approx(distance):
		return false
	var player: Dictionary = _player(state, player_id)
	var remaining: float = minf(absf(distance), float(player["fuel"]))
	var direction: float = signf(distance)
	var moved: float = 0.0
	var terrain: PackedFloat32Array = state["terrain"]
	var margin: float = balance.tank_half_width + 2.0
	while remaining > 0.0001:
		var step_distance: float = minf(2.0, remaining)
		var next_x: float = clampf(float(player["x"]) + direction * step_distance, margin, WORLD_WIDTH - margin)
		var actual_step: float = absf(next_x - float(player["x"]))
		if actual_step < 0.0001:
			break
		var blocked: bool = false
		for other: Dictionary in state["players"]:
			if other["id"] != player_id and not other["retired"] and absf(next_x - float(other["x"])) < balance.tank_half_width * 2.0 + 8.0:
				blocked = true
				break
		if blocked:
			break
		var next_y: float = _support_height(terrain, next_x)
		var uphill: float = float(player["y"]) - next_y
		if uphill > tan(deg_to_rad(balance.max_climb_degrees)) * actual_step + 0.05:
			break
		player["x"] = next_x
		player["y"] = next_y
		moved += actual_step
		remaining -= actual_step
	player["fuel"] = maxf(0.0, float(player["fuel"]) - moved)
	return moved > 0.0001


func resolve_shot(state: Dictionary, player_id: int, weapon: int, angle: float, power: float) -> Dictionary:
	if not _can_act(state, player_id) or weapon < 0 or weapon >= 6:
		return {}
	if not is_finite(angle) or not is_finite(power) or angle < 0.0 or angle > 180.0 or power < 5.0 or power > 100.0:
		return {}
	var original_player: Dictionary = _player(state, player_id)
	if original_player["ammo"][weapon] <= 0:
		return {}
	var next_state: Dictionary = state.duplicate(true)
	var player: Dictionary = _player(next_state, player_id)
	player["ammo"][weapon] -= 1
	player["angle"] = angle
	player["power"] = power
	player["fuel"] = 0.0
	var direction := Vector2(cos(deg_to_rad(angle)), -sin(deg_to_rad(angle)))
	var position := Vector2(float(player["x"]), float(player["y"]) - 24.0) + direction * 23.0
	var velocity: Vector2 = direction * balance.maximum_launch_speed * power / 100.0
	var trails: Array = []
	var explosions: Array = []
	var projectiles: Array = [_new_projectile(position, velocity, weapon, trails, 0.0)]
	var dt: float = balance.fixed_step
	var tick: int = 0
	var elapsed: float = 0.0
	while not projectiles.is_empty() and elapsed < balance.maximum_shot_duration:
		tick += 1
		elapsed = float(tick) * dt
		var survivors: Array = []
		var spawned: Array = []
		for projectile: Dictionary in projectiles:
			projectile["age"] = float(projectile["age"]) + dt
			var alive: bool = _step_projectile(projectile, next_state, player_id, trails, explosions, spawned, elapsed, dt)
			if tick % 3 == 0 or not alive:
				_record_point(trails, projectile, elapsed)
			if alive:
				survivors.append(projectile)
		survivors.append_array(spawned)
		projectiles = survivors
	# Shots leaving the battlefield or reaching the time limit consume ammunition without damage.
	for projectile: Dictionary in projectiles:
		_record_point(trails, projectile, elapsed)
	_settle_tanks(next_state)
	_advance_turn(next_state)
	return {"duration": maxf(elapsed + 0.45, 0.5), "trails": trails, "explosions": explosions, "state": next_state}


func retire_player(state: Dictionary, player_id: int) -> void:
	var player: Dictionary = _player(state, player_id)
	if player.is_empty() or player["retired"]:
		return
	player["retired"] = true
	if state.get("phase", "") != "aiming":
		return
	var survivors: Array = _remaining_players(state)
	if survivors.size() < 2:
		_finish_match(state, "forfeit", survivors)
	elif state["active_id"] == player_id:
		_advance_turn(state)


func _new_projectile(position: Vector2, velocity: Vector2, weapon: int, trails: Array, time: float) -> Dictionary:
	var trail_index: int = trails.size()
	trails.append({"points": PackedVector2Array([position]), "times": PackedFloat32Array([time])})
	return {"position": position, "velocity": velocity, "weapon": weapon, "trail_index": trail_index,
		"age": 0.0, "mode": "flight", "fragment": false, "bounced": false, "remaining": 0.0}


func _step_projectile(projectile: Dictionary, state: Dictionary, shooter_id: int, trails: Array, explosions: Array, spawned: Array, time: float, dt: float) -> bool:
	var position: Vector2 = projectile["position"]
	var weapon: int = projectile["weapon"]
	if projectile["mode"] == "burrow":
		var travel: float = minf(180.0 * dt, float(projectile["remaining"]))
		projectile["position"] = position + Vector2(projectile["velocity"]).normalized() * travel
		projectile["remaining"] = float(projectile["remaining"]) - travel
		if float(projectile["remaining"]) <= 0.0001:
			_explode(state, shooter_id, projectile["position"], weapon, time, explosions)
			return false
		return true
	if projectile["mode"] == "roll":
		return _step_roller(projectile, state, shooter_id, explosions, time, dt)
	var velocity: Vector2 = projectile["velocity"]
	var next_velocity: Vector2 = velocity + Vector2(float(state["wind"]), balance.gravity) * dt
	if weapon == SCATTER and not projectile["fragment"] and velocity.y <= 0.0 and next_velocity.y > 0.0:
		for spread: float in [-110.0, 0.0, 110.0]:
			var fragment: Dictionary = _new_projectile(position, Vector2(velocity.x * 0.75 + spread, 35.0), SCATTER, trails, time)
			fragment["fragment"] = true
			fragment["age"] = projectile["age"]
			spawned.append(fragment)
		return false
	var next_position: Vector2 = position + next_velocity * dt
	projectile["velocity"] = next_velocity
	var collision: Dictionary = _swept_collision(state, position, next_position, shooter_id, float(projectile["age"]) < 0.12)
	if collision.is_empty():
		projectile["position"] = next_position
		return next_position.x >= -80.0 and next_position.x <= WORLD_WIDTH + 80.0 and next_position.y <= WORLD_HEIGHT + 80.0 and next_position.y >= -3000.0
	projectile["position"] = collision["position"]
	if collision["kind"] == "terrain":
		if weapon == BURROWER:
			projectile["mode"] = "burrow"
			projectile["remaining"] = 45.0
			return true
		if weapon == ROLLER:
			projectile["mode"] = "roll"
			projectile["remaining"] = 90.0
			projectile["roll_direction"] = 1.0 if next_velocity.x >= 0.0 else -1.0
			var contact: Vector2 = projectile["position"]
			contact.y = _terrain_height(state["terrain"], contact.x) - 3.0
			projectile["position"] = contact
			return true
		if weapon == SKIPPER and not projectile["bounced"]:
			var normal: Vector2 = _surface_normal(state["terrain"], Vector2(collision["position"]).x)
			var bounce: Vector2 = next_velocity.bounce(normal) * 0.68
			bounce.y = minf(bounce.y, -65.0)
			projectile["velocity"] = bounce
			projectile["position"] = Vector2(collision["position"]) + normal * 4.0
			projectile["bounced"] = true
			_record_point(trails, projectile, time)
			return true
	_explode(state, shooter_id, projectile["position"], weapon, time, explosions)
	return false


func _step_roller(projectile: Dictionary, state: Dictionary, shooter_id: int, explosions: Array, time: float, dt: float) -> bool:
	var position: Vector2 = projectile["position"]
	var travel: float = minf(180.0 * dt, float(projectile["remaining"]))
	var next_x: float = position.x + float(projectile["roll_direction"]) * travel
	if next_x < 0.0 or next_x > WORLD_WIDTH:
		return false
	var next_y: float = _terrain_height(state["terrain"], next_x) - 3.0
	if position.y - next_y > tan(deg_to_rad(balance.max_climb_degrees)) * travel + 0.1:
		_explode(state, shooter_id, position, ROLLER, time, explosions)
		return false
	projectile["position"] = Vector2(next_x, next_y)
	projectile["remaining"] = float(projectile["remaining"]) - travel
	var hit_tank: bool = false
	for player: Dictionary in state["players"]:
		if not player["retired"] and _tank_rect(player).grow(3.0).has_point(projectile["position"]):
			hit_tank = true
			break
	if hit_tank or float(projectile["remaining"]) <= 0.0001:
		_explode(state, shooter_id, projectile["position"], ROLLER, time, explosions)
		return false
	return true


func _swept_collision(state: Dictionary, from: Vector2, to: Vector2, shooter_id: int, ignore_shooter: bool) -> Dictionary:
	var steps: int = maxi(1, int(ceil(from.distance_to(to) / 1.5)))
	for index: int in range(1, steps + 1):
		var point: Vector2 = from.lerp(to, float(index) / float(steps))
		for player: Dictionary in state["players"]:
			if player["retired"] or (player["id"] == shooter_id and ignore_shooter):
				continue
			if _tank_rect(player).grow(2.0).has_point(point):
				return {"position": point, "kind": "tank", "tank_id": player["id"]}
		if point.x >= 0.0 and point.x <= WORLD_WIDTH and point.y >= _terrain_height(state["terrain"], point.x):
			return {"position": point, "kind": "terrain"}
	return {}


func _explode(state: Dictionary, shooter_id: int, position: Vector2, weapon: int, time: float, explosions: Array) -> void:
	var radius: float = balance.blast_radii[weapon]
	var points: Dictionary = {}
	var shooter: Dictionary = _player(state, shooter_id)
	for player: Dictionary in state["players"]:
		if player["retired"]:
			continue
		var hull: Rect2 = _tank_rect(player)
		var closest := Vector2(clampf(position.x, hull.position.x, hull.end.x), clampf(position.y, hull.position.y, hull.end.y))
		var score: int = int(round(float(balance.maximum_points[weapon]) * maxf(0.0, 1.0 - position.distance_to(closest) / radius)))
		if score > 0:
			var signed_score: int = -score if player["id"] == shooter_id else score
			shooter["score"] = int(shooter["score"]) + signed_score
			points[player["id"]] = signed_score
	var terrain: PackedFloat32Array = state["terrain"]
	var left: int = maxi(0, int(floor(position.x - radius)))
	var right: int = mini(WORLD_WIDTH, int(ceil(position.x + radius)))
	for x: int in range(left, right + 1):
		var squared: float = radius * radius - pow(float(x) - position.x, 2.0)
		if squared >= 0.0:
			terrain[x] = minf(balance.terrain_floor, maxf(terrain[x], position.y + sqrt(squared)))
	state["terrain"] = terrain
	explosions.append({"position": position, "time": time, "radius": radius, "weapon": weapon, "points": points})
	_settle_tanks(state)


func _record_point(trails: Array, projectile: Dictionary, time: float) -> void:
	var trail: Dictionary = trails[projectile["trail_index"]]
	var points: PackedVector2Array = trail["points"]
	var times: PackedFloat32Array = trail["times"]
	if not times.is_empty() and is_equal_approx(times[-1], time):
		points[-1] = projectile["position"]
	else:
		points.append(projectile["position"])
		times.append(time)
	trail["points"] = points
	trail["times"] = times


func _advance_turn(state: Dictionary) -> void:
	if state["phase"] != "aiming":
		return
	state["turn_id"] = int(state["turn_id"]) + 1
	while true:
		state["turn_index"] = int(state["turn_index"]) + 1
		if state["turn_index"] >= state["order"].size():
			if int(state["round"]) >= balance.rounds:
				_finish_match(state, "completed", [])
				return
			state["round"] = int(state["round"]) + 1
			state["order"].reverse()
			state["turn_index"] = 0
			var rng := RandomNumberGenerator.new()
			rng.seed = int(state["seed"])
			rng.state = int(state["rng_state"])
			state["wind"] = rng.randf_range(-balance.maximum_wind, balance.maximum_wind)
			state["rng_state"] = rng.state
		var next_id: int = state["order"][state["turn_index"]]
		var next_player: Dictionary = _player(state, next_id)
		if not next_player["retired"]:
			state["active_id"] = next_id
			next_player["fuel"] = balance.movement_per_turn
			return


func _finish_match(state: Dictionary, reason: String, winners: Array) -> void:
	state["phase"] = "results"
	state["active_id"] = -1
	state["result_reason"] = reason
	if reason == "completed":
		var best_score: int = -2147483648
		for player: Dictionary in state["players"]:
			if player["retired"]:
				continue
			if int(player["score"]) > best_score:
				best_score = int(player["score"])
				winners = [player["id"]]
			elif int(player["score"]) == best_score:
				winners.append(player["id"])
	state["winner_ids"] = winners


func _remaining_players(state: Dictionary) -> Array:
	var result: Array = []
	for player: Dictionary in state["players"]:
		if not player["retired"]:
			result.append(player["id"])
	return result


func _can_act(state: Dictionary, player_id: int) -> bool:
	if state.get("phase", "") != "aiming" or state.get("active_id", -1) != player_id:
		return false
	var player: Dictionary = _player(state, player_id)
	return not player.is_empty() and not player["retired"]


func _player(state: Dictionary, player_id: int) -> Dictionary:
	for player: Dictionary in state.get("players", []):
		if player["id"] == player_id:
			return player
	return {}


func _tank_rect(player: Dictionary) -> Rect2:
	return Rect2(float(player["x"]) - balance.tank_half_width, float(player["y"]) - balance.tank_height,
		balance.tank_half_width * 2.0, balance.tank_height)


func _terrain_height(terrain: PackedFloat32Array, x: float) -> float:
	var safe_x: float = clampf(x, 0.0, WORLD_WIDTH)
	var left: int = int(floor(safe_x))
	var right: int = mini(left + 1, WORLD_WIDTH)
	return lerpf(terrain[left], terrain[right], safe_x - float(left))


func _support_height(terrain: PackedFloat32Array, x: float) -> float:
	var result: float = balance.terrain_floor
	var left: int = maxi(0, int(floor(x - balance.tank_half_width + 2.0)))
	var right: int = mini(WORLD_WIDTH, int(ceil(x + balance.tank_half_width - 2.0)))
	for sample: int in range(left, right + 1):
		result = minf(result, terrain[sample])
	return result


func _surface_normal(terrain: PackedFloat32Array, x: float) -> Vector2:
	var slope: float = (_terrain_height(terrain, x + 3.0) - _terrain_height(terrain, x - 3.0)) / 6.0
	return Vector2(slope, -1.0).normalized()


func _settle_tanks(state: Dictionary) -> void:
	for player: Dictionary in state["players"]:
		player["y"] = _support_height(state["terrain"], float(player["x"]))

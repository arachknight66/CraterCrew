class_name GameSimulation
extends RefCounted

# Fixed by the heightmap format and the arena view, so not part of the tunable balance.
const WORLD_WIDTH: int = 1600
const WORLD_HEIGHT: int = 780
const SHELL: int = 0
const HEAVY: int = 1
const SCATTER: int = 2
const BURROWER: int = 3
const ROLLER: int = 4
const SKIPPER: int = 5
# How far past the leading track the climb check looks for a steep face.
const CLIMB_LOOKAHEAD: float = 4.0
# Largest height change the tracks follow in one step without falling or hopping.
const MAX_TRACK_STEP: float = 1.5
# A drive that is still tipping or falling after this long locks the tank until it lands.
const SETTLE_LOCK_SECONDS: float = 0.05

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
			"y": ground_pose(terrain, x)["y"], "body_angle": ground_pose(terrain, x)["body_angle"], "score": 0,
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
	var elapsed: float = 0.0
	var terrain: PackedFloat32Array = state["terrain"]
	var margin: float = balance.tank_half_width + 2.0
	var initial: Dictionary = {"x": player["x"], "y": player["y"], "body_angle": player.get("body_angle", 0.0)}
	var track: Dictionary = _new_tank_track(player)
	var airborne: bool = false
	var dynamics: Dictionary = {player_id: 0.0}
	while remaining > 0.0001:
		var step_distance: float = minf(balance.tank_drive_speed * balance.fixed_step, remaining)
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
		var old_pose: Dictionary = ground_pose(terrain, float(player["x"]))
		var next_pose: Dictionary = ground_pose(terrain, next_x)
		# The hull's centre also rises when the tank levels out beside a wall behind it.
		# Refuse the step only if the ground ahead is steep too, or the hull would hop.
		var climb: float = tan(deg_to_rad(balance.max_climb_degrees))
		var lift: float = float(old_pose["y"]) - float(next_pose["y"])
		if lift > climb * actual_step + 0.05 and (lift > MAX_TRACK_STEP or _rise_ahead(terrain, next_x, direction) > climb * CLIMB_LOOKAHEAD):
			break
		var dt: float = actual_step / balance.tank_drive_speed
		player["x"] = next_x
		# Track modest slopes directly. A ledge leaves the tank in free fall.
		if absf(float(player["y"]) - float(next_pose["y"])) < MAX_TRACK_STEP and is_zero_approx(float(dynamics[player_id])):
			player["y"] = next_pose["y"]
			player["body_angle"] = next_pose["body_angle"]
		else:
			_step_tank(player, terrain, dynamics, dt)
			airborne = airborne or float(dynamics[player_id]) > 0.0
		moved += actual_step
		remaining -= actual_step
		elapsed += dt
		_record_tank(track, player, elapsed)
	if moved <= 0.0001:
		return false
	var settle_time: float = 0.0
	while not _tank_settled(player, terrain, dynamics) and settle_time < balance.maximum_settle_duration:
		_step_tank(player, terrain, dynamics, balance.fixed_step)
		settle_time += balance.fixed_step
		elapsed += balance.fixed_step
		_record_tank(track, player, elapsed)
	player["fuel"] = maxf(0.0, float(player["fuel"]) - moved)
	player["move_from"] = initial
	player["move_duration"] = elapsed
	player["move_track"] = track
	player["move_airborne"] = airborne or settle_time > SETTLE_LOCK_SECONDS
	return true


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
	var position: Vector2 = muzzle_position(player, angle)
	var velocity: Vector2 = direction * balance.maximum_launch_speed * power / 100.0
	var trails: Array = []
	var explosions: Array = []
	var tank_tracks: Array = []
	var dynamics: Dictionary = {}
	for tank: Dictionary in next_state["players"]:
		tank_tracks.append(_new_tank_track(tank))
		dynamics[tank["id"]] = 0.0
	var projectiles: Array = [_new_projectile(position, velocity, weapon, trails, 0.0)]
	var dt: float = balance.fixed_step
	var tick: int = 0
	var elapsed: float = 0.0
	var settle_time: float = 0.0
	# A settled tank stays put until an explosion changes the ground, so it needs no physics.
	var resting: Dictionary = {}
	for tank: Dictionary in next_state["players"]:
		resting[tank["id"]] = _tank_settled(tank, next_state["terrain"], dynamics)
	while not projectiles.is_empty() or resting.values().has(false):
		if elapsed >= balance.maximum_shot_duration and not projectiles.is_empty():
			for projectile: Dictionary in projectiles:
				_record_point(trails, projectile, elapsed)
			projectiles.clear()
		if projectiles.is_empty():
			settle_time += dt
			if settle_time > balance.maximum_settle_duration:
				break
		tick += 1
		elapsed = float(tick) * dt
		# Tanks move continuously between impacts, so later scatter blasts hit their actual pose.
		for tank: Dictionary in next_state["players"]:
			if not resting[tank["id"]]:
				_step_tank(tank, next_state["terrain"], dynamics, dt)
				resting[tank["id"]] = _tank_settled(tank, next_state["terrain"], dynamics)
		var explosion_count: int = explosions.size()
		var survivors: Array = []
		var spawned: Array = []
		for projectile: Dictionary in projectiles:
			projectile["age"] = float(projectile["age"]) + dt
			var alive: bool = _step_projectile(projectile, next_state, player_id, trails, explosions, spawned, elapsed, dt)
			if tick % 3 == 0 or not alive:
				_record_point(trails, projectile, float(projectile.get("event_time", elapsed)))
			if alive:
				survivors.append(projectile)
		survivors.append_array(spawned)
		projectiles = survivors
		if explosions.size() > explosion_count:
			for tank: Dictionary in next_state["players"]:
				resting[tank["id"]] = _tank_settled(tank, next_state["terrain"], dynamics)
		if tick % 3 == 0:
			for index: int in range(tank_tracks.size()):
				_record_tank(tank_tracks[index], next_state["players"][index], elapsed)
	for index: int in range(tank_tracks.size()):
		_record_tank(tank_tracks[index], next_state["players"][index], elapsed)
	_advance_turn(next_state)
	return {"duration": maxf(elapsed + 0.35, 0.5), "trails": trails, "explosions": explosions,
		"tank_tracks": tank_tracks, "state": next_state}


func muzzle_position(player: Dictionary, angle: float) -> Vector2:
	var pivot := Vector2(float(player["x"]), float(player["y"])) + Vector2(0.0, -balance.muzzle_height).rotated(float(player.get("body_angle", 0.0)))
	return pivot + Vector2(cos(deg_to_rad(angle)), -sin(deg_to_rad(angle))) * balance.barrel_length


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
	projectile.erase("event_time")
	var position: Vector2 = projectile["position"]
	var weapon: int = projectile["weapon"]
	if projectile.has("roll_fuse"):
		projectile["roll_fuse"] = float(projectile["roll_fuse"]) - dt
		if float(projectile["roll_fuse"]) <= 0.0:
			_explode(state, shooter_id, position, weapon, time, explosions)
			return false
	if projectile["mode"] == "burrow":
		var travel: float = minf(balance.burrow_speed * dt, float(projectile["remaining"]))
		var next: Vector2 = position + Vector2(projectile["velocity"]).normalized() * travel
		next.y = minf(next.y, balance.terrain_floor - balance.projectile_radius)
		next.x = clampf(next.x, balance.projectile_radius, WORLD_WIDTH - balance.projectile_radius)
		projectile["position"] = next
		projectile["remaining"] = float(projectile["remaining"]) - travel
		if float(projectile["remaining"]) <= 0.0001 or next.y >= balance.terrain_floor - balance.projectile_radius:
			_explode(state, shooter_id, next, weapon, time, explosions)
			return false
		return true
	if projectile["mode"] == "roll":
		return _step_roller(projectile, state, shooter_id, explosions, time, dt)
	var velocity: Vector2 = projectile["velocity"]
	var acceleration := Vector2(float(state["wind"]), balance.gravity)
	var next_velocity: Vector2 = velocity + acceleration * dt
	var step_dt: float = dt
	var split: bool = weapon == SCATTER and not projectile["fragment"] and velocity.y <= 0.0 and next_velocity.y > 0.0
	if split:
		step_dt = -velocity.y / balance.gravity
	# Exact kinematics for constant acceleration; unlike semi-implicit Euler the arc is tick-rate independent.
	var next_position: Vector2 = position + velocity * step_dt + acceleration * (0.5 * step_dt * step_dt)
	var collision: Dictionary = _swept_collision(state, position, next_position, shooter_id, float(projectile["age"]) < 0.12)
	if collision.is_empty():
		projectile["position"] = next_position
		projectile["velocity"] = velocity + acceleration * step_dt
		if split:
			var apex_time: float = time - dt + step_dt
			projectile["event_time"] = apex_time
			for spread: float in [-balance.scatter_spread_speed, 0.0, balance.scatter_spread_speed]:
				var fragment: Dictionary = _new_projectile(next_position, Vector2(velocity.x + acceleration.x * step_dt + spread, 0.0), SCATTER, trails, apex_time)
				fragment["fragment"] = true
				fragment["age"] = projectile["age"]
				if dt - step_dt <= 0.00001 or _step_projectile(fragment, state, shooter_id, trails, explosions, spawned, time, dt - step_dt):
					spawned.append(fragment)
				else:
					_record_point(trails, fragment, float(fragment.get("event_time", time)))
			return false
		return next_position.x >= -80.0 and next_position.x <= WORLD_WIDTH + 80.0 and next_position.y <= WORLD_HEIGHT + 80.0 and next_position.y >= -3000.0
	var impact_dt: float = step_dt * float(collision["fraction"])
	var impact_time: float = time - dt + impact_dt
	var impact_velocity: Vector2 = velocity + acceleration * impact_dt
	projectile["position"] = collision["position"]
	projectile["velocity"] = impact_velocity
	projectile["event_time"] = impact_time
	if collision["kind"] == "terrain":
		if weapon == BURROWER:
			projectile["mode"] = "burrow"
			projectile["remaining"] = balance.burrow_distance
			return true
		if weapon == ROLLER:
			var normal: Vector2 = collision["normal"]
			var tangent := Vector2(-normal.y, normal.x)
			projectile["mode"] = "roll"
			projectile["roll_speed"] = impact_velocity.dot(tangent) * balance.roller_impact_retention
			if not projectile.has("roll_fuse"):
				projectile["roll_fuse"] = balance.roller_fuse
			projectile["position"] = Vector2(collision["position"]) + normal * 0.02
			_record_point(trails, projectile, impact_time)
			return true
		if weapon == SKIPPER and not projectile["bounced"]:
			var normal: Vector2 = collision["normal"]
			projectile["velocity"] = _bounce_velocity(impact_velocity, normal)
			projectile["position"] = Vector2(collision["position"]) + normal * 0.02
			projectile["bounced"] = true
			_record_point(trails, projectile, impact_time)
			return true
	_explode(state, shooter_id, projectile["position"], weapon, impact_time, explosions)
	return false


func _bounce_velocity(velocity: Vector2, normal: Vector2) -> Vector2:
	var normal_velocity: Vector2 = normal * velocity.dot(normal)
	var tangent_velocity: Vector2 = velocity - normal_velocity
	return tangent_velocity * balance.skipper_tangent_retention - normal_velocity * balance.skipper_restitution


func _step_roller(projectile: Dictionary, state: Dictionary, shooter_id: int, explosions: Array, time: float, dt: float) -> bool:
	var position: Vector2 = projectile["position"]
	var terrain: PackedFloat32Array = state["terrain"]
	var normal: Vector2 = _surface_normal(terrain, position.x)
	var tangent := Vector2(-normal.y, normal.x)
	var speed: float = float(projectile["roll_speed"])
	var tangential_gravity: float = Vector2(float(state["wind"]), balance.gravity).dot(tangent)
	var friction: float = balance.roller_friction * balance.gravity * absf(normal.y)
	var accelerated: float = speed + tangential_gravity * dt
	var next_speed: float = move_toward(accelerated, 0.0, friction * dt)
	var velocity: Vector2 = tangent * ((speed + next_speed) * 0.5)
	var candidate: Vector2 = position + velocity * dt
	if candidate.x < 0.0 or candidate.x > WORLD_WIDTH:
		projectile["position"] = candidate
		return false
	var next_normal: Vector2 = _surface_normal(terrain, candidate.x)
	var surface_y: float = _terrain_height(terrain, candidate.x) - balance.projectile_radius / maxf(0.2, absf(next_normal.y))
	# A rolling projectile has no adhesive force: it leaves sharp drops on its current tangent.
	if surface_y - candidate.y > 0.7:
		projectile["mode"] = "flight"
		projectile["velocity"] = tangent * next_speed
		projectile["position"] = candidate
		return true
	if candidate.y - surface_y > 3.0:
		_explode(state, shooter_id, position, ROLLER, time, explosions)
		return false
	candidate.y = surface_y
	for player: Dictionary in state["players"]:
		if not player["retired"]:
			var hit: Dictionary = _tank_collision(player, position, candidate, balance.projectile_radius)
			if not hit.is_empty():
				projectile["position"] = hit["position"]
				_explode(state, shooter_id, hit["position"], ROLLER, time, explosions)
				return false
	projectile["position"] = candidate
	projectile["velocity"] = Vector2(-next_normal.y, next_normal.x) * next_speed
	projectile["roll_speed"] = next_speed
	return true


func _swept_collision(state: Dictionary, from: Vector2, to: Vector2, shooter_id: int, ignore_shooter: bool) -> Dictionary:
	var closest: Dictionary = {}
	var fraction: float = INF
	var radius: float = balance.projectile_radius
	for player: Dictionary in state["players"]:
		if player["retired"] or (player["id"] == shooter_id and ignore_shooter):
			continue
		var hit: Dictionary = _tank_collision(player, from, to, radius)
		if not hit.is_empty() and float(hit["fraction"]) < fraction:
			fraction = hit["fraction"]
			closest = hit
			closest["kind"] = "tank"
			closest["tank_id"] = player["id"]
	var terrain: PackedFloat32Array = state["terrain"]
	if from.x >= 0.0 and from.x <= WORLD_WIDTH and from.y >= _terrain_height(terrain, from.x):
		return {"fraction": 0.0, "position": from, "kind": "terrain", "normal": _surface_normal(terrain, from.x)}
	var left: int = maxi(0, int(floor(minf(from.x, to.x) - radius)))
	var right: int = mini(WORLD_WIDTH - 1, int(ceil(maxf(from.x, to.x) + radius)))
	for x: int in range(left, right + 1):
		var a := Vector2(float(x), terrain[x])
		var b := Vector2(float(x + 1), terrain[x + 1])
		var hit: Dictionary = _segment_capsule_hit(from, to, a, b, radius)
		if not hit.is_empty() and float(hit["fraction"]) < fraction:
			fraction = hit["fraction"]
			closest = hit
			closest["kind"] = "terrain"
	return closest


# A swept disk against each edge/corner of the rotated hull, rather than a sampled axis-aligned box.
func _tank_collision(player: Dictionary, from: Vector2, to: Vector2, radius: float) -> Dictionary:
	var origin := Vector2(float(player["x"]), float(player["y"]))
	var angle: float = float(player.get("body_angle", 0.0))
	var local_from: Vector2 = (from - origin).rotated(-angle)
	var local_to: Vector2 = (to - origin).rotated(-angle)
	var hull := Rect2(-balance.tank_half_width, -balance.tank_height, balance.tank_half_width * 2.0, balance.tank_height)
	if hull.has_point(local_from):
		return {"fraction": 0.0, "position": from, "normal": (from - to).normalized()}
	var corners: Array[Vector2] = [hull.position, Vector2(hull.end.x, hull.position.y), hull.end, Vector2(hull.position.x, hull.end.y)]
	var best: Dictionary = {}
	for index: int in range(4):
		var hit: Dictionary = _segment_capsule_hit(local_from, local_to, corners[index], corners[(index + 1) % 4], radius)
		if not hit.is_empty() and (best.is_empty() or float(hit["fraction"]) < float(best["fraction"])):
			best = hit
	if not best.is_empty():
		best["position"] = origin + Vector2(best["position"]).rotated(angle)
		best["normal"] = Vector2(best["normal"]).rotated(angle)
	return best


func _segment_capsule_hit(from: Vector2, to: Vector2, a: Vector2, b: Vector2, radius: float) -> Dictionary:
	var direction: Vector2 = to - from
	var edge: Vector2 = b - a
	var length: float = edge.length()
	if length < 0.00001:
		return {}
	var tangent: Vector2 = edge / length
	var normal := Vector2(tangent.y, -tangent.x)
	var best: Dictionary = {}
	var distance: float = (from - a).dot(normal)
	var normal_speed: float = direction.dot(normal)
	for side: float in [-1.0, 1.0]:
		if normal_speed * side >= -0.000001:
			continue
		var t: float = (side * radius - distance) / normal_speed
		if t >= -0.000001 and t <= 1.0:
			var point: Vector2 = from + direction * maxf(t, 0.0)
			var along: float = (point - a).dot(tangent)
			if along >= 0.0 and along <= length and (best.is_empty() or t < float(best["fraction"])):
				best = {"fraction": maxf(t, 0.0), "position": point, "normal": normal * side}
	var speed_squared: float = direction.length_squared()
	if speed_squared <= 0.0000001:
		return best
	for center: Vector2 in [a, b]:
		var relative: Vector2 = from - center
		var dot: float = relative.dot(direction)
		var constant: float = relative.length_squared() - radius * radius
		var discriminant: float = dot * dot - speed_squared * constant
		if discriminant < 0.0:
			continue
		var t: float = (-dot - sqrt(discriminant)) / speed_squared
		if constant < -0.0001 and dot < 0.0:
			t = 0.0
		if t >= 0.0 and t <= 1.0 and (best.is_empty() or t < float(best["fraction"])):
			var point: Vector2 = from + direction * t
			best = {"fraction": t, "position": point, "normal": (point - center).normalized()}
	return best


func _explode(state: Dictionary, shooter_id: int, position: Vector2, weapon: int, time: float, explosions: Array) -> void:
	var radius: float = balance.blast_radii[weapon]
	var points: Dictionary = {}
	var shooter: Dictionary = _player(state, shooter_id)
	for player: Dictionary in state["players"]:
		if player["retired"]:
			continue
		var origin := Vector2(float(player["x"]), float(player["y"]))
		var body_angle: float = float(player.get("body_angle", 0.0))
		var local: Vector2 = (position - origin).rotated(-body_angle)
		var local_closest := Vector2(clampf(local.x, -balance.tank_half_width, balance.tank_half_width), clampf(local.y, -balance.tank_height, 0.0))
		var closest: Vector2 = origin + local_closest.rotated(body_angle)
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
	explosions.append({"position": position, "time": time, "radius": radius, "weapon": weapon, "points": points,
		"terrain_patch": {"start": left, "heights": terrain.slice(left, right + 1)}})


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


func ground_pose(terrain: PackedFloat32Array, x: float) -> Dictionary:
	# Measure slope across the full hull. A narrower span reads flat ground while a hull
	# corner still overlaps a cliff, which lifts the resting pose to the top of that cliff.
	var wheel_span: float = balance.tank_half_width
	var slope: float = (_terrain_height(terrain, x + wheel_span) - _terrain_height(terrain, x - wheel_span)) / (wheel_span * 2.0)
	var angle: float = clampf(atan(slope), -deg_to_rad(balance.tank_max_tilt_degrees), deg_to_rad(balance.tank_max_tilt_degrees))
	return {"y": _support_at_angle(terrain, x, angle), "body_angle": angle}


func _support_at_angle(terrain: PackedFloat32Array, x: float, angle: float) -> float:
	var support: float = balance.terrain_floor
	# Sample the whole lower silhouette, including both side walls on severe slopes.
	for index: int in range(21):
		var u: float = float(index) / 20.0
		var bottom := Vector2(lerpf(-balance.tank_half_width, balance.tank_half_width, u), 0.0).rotated(angle)
		support = minf(support, _terrain_height(terrain, x + bottom.x) - bottom.y)
	for index: int in range(12):
		var height: float = -balance.tank_height * float(index) / 11.0
		for side: float in [-1.0, 1.0]:
			var edge := Vector2(side * balance.tank_half_width, height).rotated(angle)
			support = minf(support, _terrain_height(terrain, x + edge.x) - edge.y)
	return support


func _rise_ahead(terrain: PackedFloat32Array, x: float, direction: float) -> float:
	var lead: float = x + direction * balance.tank_half_width
	return _terrain_height(terrain, lead) - _terrain_height(terrain, lead + direction * CLIMB_LOOKAHEAD)


func _support_height(terrain: PackedFloat32Array, x: float) -> float:
	return float(ground_pose(terrain, x)["y"])


func _surface_normal(terrain: PackedFloat32Array, x: float) -> Vector2:
	var slope: float = (_terrain_height(terrain, x + 1.0) - _terrain_height(terrain, x - 1.0)) / 2.0
	return Vector2(slope, -1.0).normalized()


func _step_tank(player: Dictionary, terrain: PackedFloat32Array, dynamics: Dictionary, dt: float) -> void:
	var id: int = player["id"]
	var pose: Dictionary = ground_pose(terrain, float(player["x"]))
	var angle: float = float(player.get("body_angle", 0.0))
	var support: float = _support_at_angle(terrain, float(player["x"]), angle)
	var velocity: float = float(dynamics.get(id, 0.0))
	var y: float = float(player["y"])
	if y < support - 0.001:
		y += velocity * dt + balance.tank_gravity * 0.5 * dt * dt
		velocity += balance.tank_gravity * dt
	if y >= support - 0.001:
		# Ground contact dissipates vertical energy; rotate onto the wheel supports without bouncing.
		velocity = 0.0
		angle = move_toward(angle, float(pose["body_angle"]), balance.tank_settle_angular_speed * dt)
		support = _support_at_angle(terrain, float(player["x"]), angle)
		y = support
	player["y"] = y
	player["body_angle"] = angle
	dynamics[id] = velocity


func _tank_settled(player: Dictionary, terrain: PackedFloat32Array, dynamics: Dictionary) -> bool:
	var pose: Dictionary = ground_pose(terrain, float(player["x"]))
	return absf(float(player["y"]) - float(pose["y"])) < 0.001 and absf(float(player.get("body_angle", 0.0)) - float(pose["body_angle"])) < 0.001 and is_zero_approx(float(dynamics.get(player["id"], 0.0)))


func _settle_tanks(state: Dictionary) -> void:
	# Utility for level/test setup. Live shots use _step_tank with gravity instead.
	for player: Dictionary in state["players"]:
		var pose: Dictionary = ground_pose(state["terrain"], float(player["x"]))
		player["y"] = pose["y"]
		player["body_angle"] = pose["body_angle"]


func _new_tank_track(player: Dictionary) -> Dictionary:
	return {"id": player["id"], "points": PackedVector2Array([Vector2(float(player["x"]), float(player["y"]))]),
		"times": PackedFloat32Array([0.0]), "angles": PackedFloat32Array([float(player.get("body_angle", 0.0))])}


func _record_tank(track: Dictionary, player: Dictionary, time: float) -> void:
	var points: PackedVector2Array = track["points"]
	var times: PackedFloat32Array = track["times"]
	var angles: PackedFloat32Array = track["angles"]
	var position := Vector2(float(player["x"]), float(player["y"]))
	if not times.is_empty() and is_equal_approx(times[-1], time):
		points[-1] = position
		angles[-1] = float(player.get("body_angle", 0.0))
	else:
		points.append(position)
		times.append(time)
		angles.append(float(player.get("body_angle", 0.0)))
	track["points"] = points
	track["times"] = times
	track["angles"] = angles

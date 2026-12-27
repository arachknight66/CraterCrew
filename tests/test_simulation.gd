extends SceneTree

const Simulation = preload("res://scripts/game_simulation.gd")

var simulation = Simulation.new()
var failures: int = 0
var checks: int = 0


func _initialize() -> void:
	_test_initial_state()
	_test_movement()
	_test_scoring_and_craters()
	_test_swept_collision()
	_test_shots()
	_test_complete_match()
	_test_retirement()
	print("Simulation: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)


func _check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(message)


func _roster(count: int) -> Array:
	var result: Array = []
	for index: int in range(count):
		result.append({"id": index + 1, "name": "Player %d" % (index + 1), "color": index})
	return result


func _flat_match(count: int = 2) -> Dictionary:
	var state: Dictionary = simulation.new_match(_roster(count), 12345)
	var terrain := PackedFloat32Array()
	terrain.resize(1601)
	terrain.fill(520.0)
	state["terrain"] = terrain
	state["wind"] = 0.0
	state["order"] = range(1, count + 1)
	state["active_id"] = 1
	state["turn_index"] = 0
	for index: int in range(count):
		state["players"][index]["x"] = 300.0 + index * 250.0
		state["players"][index]["y"] = 520.0
		state["players"][index]["body_angle"] = 0.0
	return state


func _test_initial_state() -> void:
	var first: Dictionary = simulation.new_match(_roster(4), 777)
	var second: Dictionary = simulation.new_match(_roster(4), 777)
	_check(var_to_bytes(first) == var_to_bytes(second), "Identical seeds and rosters must create identical states")
	_check(first["terrain"].size() == 1601, "Terrain must include both world endpoints")
	_check(first["terrain"] != simulation.new_match(_roster(4), 778)["terrain"], "Different seeds must produce different terrain")
	_check(first["phase"] == "aiming" and first["round"] == 1 and first["turn_id"] == 1, "A new match must begin at the first aiming turn")
	_check(first["order"].size() == 4 and first["order"].has(first["active_id"]), "Every player must appear in the turn order")
	for player: Dictionary in first["players"]:
		_check(player["ammo"] == [3, 2, 2, 1, 1, 1] and player["score"] == 0 and player["fuel"] == 80.0, "All players must start equally equipped")
		_check(is_equal_approx(player["y"], simulation._support_height(first["terrain"], player["x"])), "A new tank must rest on the terrain")
	_check(simulation.new_match(_roster(1), 1).is_empty(), "One player cannot start a match")
	_check(simulation.new_match(_roster(5), 1).is_empty(), "Five players cannot start a match")
	_check(simulation.new_match([{ "id": 1 }, { "id": 1 }], 1).is_empty(), "Duplicate player IDs must be rejected")


func _test_movement() -> void:
	var state: Dictionary = _flat_match()
	_check(not simulation.move_tank(state, 2, 20.0), "An inactive player cannot move")
	_check(not simulation.move_tank(state, 1, NAN), "Movement must reject NaN")
	_check(simulation.move_tank(state, 1, 200.0), "A valid movement should succeed")
	_check(is_equal_approx(state["players"][0]["x"], 380.0) and is_zero_approx(state["players"][0]["fuel"]), "Movement must clamp to the 80-unit allowance")
	_check(not simulation.move_tank(state, 1, -10.0), "A player cannot move with empty fuel")
	state = _flat_match()
	simulation.move_tank(state, 1, 40.0)
	simulation.move_tank(state, 1, -40.0)
	_check(is_equal_approx(state["players"][0]["x"], 300.0) and is_zero_approx(state["players"][0]["fuel"]), "Driving backwards must also consume distance")
	state = _flat_match()
	state["players"][1]["x"] = 380.0
	simulation.move_tank(state, 1, 80.0)
	_check(state["players"][0]["x"] <= 332.001 and state["players"][0]["fuel"] >= 47.99, "Tanks cannot overlap or spend fuel pushing into another tank")
	state = _flat_match()
	state["players"][0]["x"] = 1575.0
	simulation.move_tank(state, 1, 80.0)
	_check(is_equal_approx(state["players"][0]["x"], 1578.0), "A tank must remain inside the world")
	state = _flat_match()
	var terrain: PackedFloat32Array = state["terrain"]
	for x: int in range(340, 1601):
		terrain[x] = 400.0
	state["terrain"] = terrain
	simulation._settle_tanks(state)
	simulation.move_tank(state, 1, 80.0)
	_check(state["players"][0]["x"] < 323.0, "A tank must stop at a steep uphill face")
	state["players"][0]["x"] = 350.0
	state["players"][0]["y"] = 400.0
	state["players"][0]["fuel"] = 80.0
	simulation.move_tank(state, 1, -80.0)
	_check(is_equal_approx(state["players"][0]["x"], 270.0) and is_equal_approx(state["players"][0]["y"], 520.0), "Downhill drops must be allowed and settle without damage")
	_check(state["players"][0]["score"] == 0, "Falling must not change score")
	# Beside a cliff, no position may leave a tank unable to drive away on flat ground.
	for offset: int in range(0, 45):
		state["players"][0]["x"] = 340.0 - offset
		simulation._settle_tanks(state)
		_check(state["players"][0]["y"] <= 520.001, "A tank must never rest below the ground")
		state["players"][0]["fuel"] = 80.0
		simulation.move_tank(state, 1, -80.0)
		_check(is_equal_approx(state["players"][0]["x"], 260.0 - offset) and is_equal_approx(state["players"][0]["y"], 520.0), "A cliff behind a tank must not stop it driving away (offset %d)" % offset)
	# Tipping that starts only after the drive ends must lock the tank like a fall does.
	state = _flat_match()
	state["players"][0]["body_angle"] = 0.6
	state["players"][0]["y"] = simulation._support_at_angle(state["terrain"], 300.0, 0.6)
	simulation.move_tank(state, 1, 4.0)
	_check(state["players"][0]["move_airborne"], "A tank still settling after a drive must report it")
	state = _flat_match()
	simulation.move_tank(state, 1, 4.0)
	_check(not state["players"][0]["move_airborne"], "Driving on flat ground must not lock the tank")
	for x: int in range(1601):
		terrain[x] = 520.0 - maxf(0.0, x - 340.0) * 1.2
	state["terrain"] = terrain
	simulation.move_tank(state, 1, 80.0)
	_check(state["players"][0]["x"] < 355.0, "A slope steeper than the climb limit must stop a tank")


func _test_scoring_and_craters() -> void:
	var state: Dictionary = _flat_match()
	state["players"][1]["x"] = 500.0
	var explosions: Array = []
	simulation._explode(state, 1, Vector2(500.0, 510.0), Simulation.SHELL, 1.0, explosions)
	_check(state["players"][0]["score"] == 60, "A blast centered inside an opponent's hull must award maximum points")
	_check(state["players"][1]["score"] == 0, "Damage must award the shooter rather than subtract from the target")
	_check(state["terrain"][500] > 550.0 and state["terrain"][420] == 520.0, "A crater must remove local terrain only")
	_check(state["players"][1]["y"] == 520.0, "An impact must leave a tank in place for gravity to move it on later ticks")
	var dynamics: Dictionary = {1: 0.0, 2: 0.0}
	for tick: int in range(120):
		simulation._step_tank(state["players"][1], state["terrain"], dynamics, 1.0 / 120.0)
	_check(state["players"][1]["y"] > 540.0, "A tank must fall and settle after ground beneath it disappears")
	_check(explosions[0]["points"].get(2) == 60, "Explosion events must expose score feedback")
	state = _flat_match()
	explosions = []
	simulation._explode(state, 1, Vector2(300.0, 510.0), Simulation.HEAVY, 1.0, explosions)
	_check(state["players"][0]["score"] == -90, "Self-hits must subtract points and permit negative totals")
	simulation._explode(state, 1, Vector2(500.0, 745.0), Simulation.HEAVY, 2.0, explosions)
	_check(state["terrain"][500] == 750.0, "Crater depth must stop at the indestructible floor")
	state = _flat_match()
	state["players"][1]["x"] = 500.0
	explosions = []
	simulation._explode(state, 1, Vector2(456.0, 510.0), Simulation.SHELL, 0.0, explosions)
	_check(state["players"][0]["score"] == 30, "Blast points must fall off linearly from the nearest hull edge")


func _test_swept_collision() -> void:
	var state: Dictionary = _flat_match()
	state["players"][1]["x"] = 500.0
	var collision: Dictionary = simulation._swept_collision(state, Vector2(400.0, 510.0), Vector2(600.0, 510.0), 1, false)
	_check(collision.get("kind") == "tank" and collision.get("tank_id") == 2, "Swept collision must detect a tank crossed between endpoints")
	collision = simulation._swept_collision(state, Vector2(700.0, 400.0), Vector2(700.0, 700.0), 1, false)
	_check(collision.get("kind") == "terrain" and collision["position"].y < 522.0, "Swept collision must catch the terrain surface")


func _test_shots() -> void:
	var state: Dictionary = _flat_match()
	state["players"][1]["x"] = 1200.0
	var original: PackedByteArray = var_to_bytes(state)
	_check(simulation.resolve_shot(state, 2, 0, 45.0, 35.0).is_empty(), "An inactive player cannot fire")
	_check(simulation.resolve_shot(state, 1, 6, 45.0, 35.0).is_empty(), "An unknown weapon must be rejected")
	_check(simulation.resolve_shot(state, 1, 0, NAN, 35.0).is_empty(), "A NaN angle must be rejected")
	_check(simulation.resolve_shot(state, 1, 0, 45.0, INF).is_empty(), "Infinite power must be rejected")
	_check(simulation.resolve_shot(state, 1, 0, 181.0, 35.0).is_empty(), "An angle beyond the controls must be rejected")
	_check(simulation.resolve_shot(state, 1, 0, 45.0, 101.0).is_empty(), "Power beyond the controls must be rejected")
	var shots: Array = []
	for weapon: int in range(6):
		var shot: Dictionary = simulation.resolve_shot(state, 1, weapon, 45.0, 35.0)
		shots.append(shot)
		_check(not shot.is_empty(), "Every starting weapon must be fireable")
		_check(shot["state"]["players"][0]["ammo"][weapon] == state["players"][0]["ammo"][weapon] - 1, "A shot must consume one matching round")
		_check(shot["state"]["active_id"] == 2 and shot["state"]["turn_id"] == 2, "A shot must advance exactly one turn")
		_check(shot["duration"] > 0.0 and shot["duration"] <= 20.5, "Shot duration must be bounded")
		for trail: Dictionary in shot["trails"]:
			_check(trail["points"].size() == trail["times"].size() and trail["points"].size() >= 2, "Every trail point must carry a timestamp")
			var previous_time: float = -1.0
			for time: float in trail["times"]:
				if time < previous_time:
					_check(false, "Trail timestamps must be monotonic")
					break
				previous_time = time
	_check(var_to_bytes(state) == original, "Shot resolution must never mutate the supplied state")
	_check(var_to_bytes(shots[0]) == var_to_bytes(simulation.resolve_shot(state, 1, 0, 45.0, 35.0)), "Identical shot commands must resolve identically")
	_check(shots[Simulation.SCATTER]["trails"].size() == 4 and shots[Simulation.SCATTER]["explosions"].size() == 3, "Scatter must split into three independently simulated fragments")
	for weapon: int in [0, 1, 3, 4, 5]:
		_check(shots[weapon]["explosions"].size() == 1, "A non-scatter weapon must make one explosion on unobstructed terrain")
	var shell_impact: Vector2 = shots[0]["explosions"][0]["position"]
	_check(shots[Simulation.HEAVY]["explosions"][0]["radius"] > shots[0]["explosions"][0]["radius"], "Heavy shells must make larger blasts")
	_check(shots[Simulation.BURROWER]["explosions"][0]["position"].y > shell_impact.y + 20.0, "A burrower must explode underground")
	_check(shots[Simulation.ROLLER]["explosions"][0]["position"].x > shell_impact.x + 85.0, "A roller must travel along the ground before exploding")
	_check(shots[Simulation.SKIPPER]["explosions"][0]["position"].x > shell_impact.x + 40.0, "A skipper must bounce before its final impact")
	var miss: Dictionary = simulation.resolve_shot(state, 1, 0, 175.0, 100.0)
	_check(miss["explosions"].is_empty() and miss["state"]["turn_id"] == 2, "A shot leaving the world must still finish the turn")
	state["players"][0]["ammo"][0] = 0
	_check(simulation.resolve_shot(state, 1, 0, 45.0, 35.0).is_empty(), "Empty weapons cannot fire")


func _test_complete_match() -> void:
	var state: Dictionary = _flat_match(4)
	var counts: Dictionary = {1: 0, 2: 0, 3: 0, 4: 0}
	var turns: Array = []
	var guard: int = 0
	while state["phase"] == "aiming" and guard < 45:
		guard += 1
		var active_id: int = state["active_id"]
		turns.append(active_id)
		counts[active_id] += 1
		var player: Dictionary = simulation._player(state, active_id)
		var weapon: int = -1
		for candidate: int in range(6):
			if player["ammo"][candidate] > 0:
				weapon = candidate
				break
		_check(weapon >= 0, "Every active turn must have ammunition available")
		if weapon < 0:
			break
		var old_wind: float = state["wind"]
		var old_round: int = state["round"]
		var shot: Dictionary = simulation.resolve_shot(state, active_id, weapon, 170.0 if player["x"] < 800.0 else 10.0, 80.0)
		state = shot["state"]
		if state["round"] == old_round:
			_check(state["wind"] == old_wind, "Wind must remain fixed during a round")
	_check(state["phase"] == "results" and state["result_reason"] == "completed", "Ten rounds must finish the match")
	_check(guard == 40 and state["round"] == 10 and state["active_id"] == -1, "A four-player match must have exactly forty turns")
	_check(turns.slice(0, 8) == [1, 2, 3, 4, 4, 3, 2, 1], "Round order must alternate direction for fairness")
	for id: int in counts:
		_check(counts[id] == 10, "Every player must receive ten shots")
	for player: Dictionary in state["players"]:
		_check(player["ammo"] == [0, 0, 0, 0, 0, 0], "A completed player must have consumed the complete arsenal")
	_check(not state["winner_ids"].is_empty(), "A completed match must name its winner or tied winners")
	_check(simulation.resolve_shot(state, 1, 0, 45.0, 35.0).is_empty(), "Completed matches cannot accept shots")
	state = _flat_match()
	state["players"][0]["score"] = -10
	state["players"][1]["score"] = -10
	simulation._finish_match(state, "completed", [])
	_check(state["winner_ids"] == [1, 2], "Tied highest scores must share the win, including negative scores")


func _test_retirement() -> void:
	var state: Dictionary = _flat_match(3)
	simulation.retire_player(state, 1)
	_check(state["players"][0]["retired"] and state["active_id"] == 2 and state["turn_id"] == 2, "Retiring the active player must advance to the next player")
	_check(not simulation.move_tank(state, 1, 10.0), "A retired player cannot move")
	simulation.retire_player(state, 1)
	_check(state["turn_id"] == 2, "Retirement must be idempotent")
	simulation.retire_player(state, 3)
	_check(state["phase"] == "results" and state["result_reason"] == "forfeit" and state["winner_ids"] == [2], "The final connected player must win by forfeit")
	state = _flat_match(4)
	simulation.retire_player(state, 2)
	var shot: Dictionary = simulation.resolve_shot(state, 1, 0, 175.0, 100.0)
	_check(shot["state"]["active_id"] == 3, "Turn advancement must skip a retired player")

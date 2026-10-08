extends SceneTree
## Render at an exact size without depending on the desktop's window limits.
## godot --path . --script tools/capture.gd -- --size=1920x1080 \
##   --preview=battle --capture=/absolute/path/battle.png

func _initialize() -> void:
	_render.call_deferred()

func _render() -> void:
	var target_size := Vector2i(1280, 720)
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--size="):
			var values := argument.trim_prefix("--size=").split("x")
			if values.size() == 2:
				target_size = Vector2i(int(values[0]), int(values[1]))
	var viewport := SubViewport.new()
	viewport.size = target_size
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var game: Control = load("res://scenes/main.tscn").instantiate()
	viewport.add_child(game)
	if "--preview=shot" in OS.get_cmdline_user_args():
		var session := root.get_node("Session")
		var simulator = load("res://scripts/game_simulation.gd").new()
		var shot: Dictionary = simulator.resolve_shot(session.state, 1, 1, 50, 40)
		session.state.phase = "resolving"
		game.call("_show_battle")
		game.call("_on_shot", shot)
		var arena: Control = game.get("arena")
		if not shot.get("explosions", []).is_empty():
			arena.set("elapsed", float(shot.explosions[0].time) + 0.13)
			arena.set_process(false)

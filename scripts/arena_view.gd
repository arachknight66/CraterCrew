extends Control
## World presentation: physics stays in world units and every axis shares one scale.

const INK = Color("17323c")
const COLORS = [Color("f1ae64"), Color("79c9d0"), Color("b9a0d8"), Color("b9ce80")]
var state: Dictionary = {}
var local_id := 1
var showcase := false
var reduced_shake := false
var playback: Dictionary = {}
var elapsed := 0.0
var clock := 0.0
var shake := 0.0
var played_explosions := 0
var visual_positions: Dictionary = {}
var visual_angles: Dictionary = {}
var world_scale := Vector2.ONE
var world_offset := Vector2.ZERO
var font: Font
var bold: Font
var _original_terrain := PackedFloat32Array()
var _match_key := ""
var _camera_top := 0.0
var _camera_initialized := false
var _move_tracks: Dictionary = {}
var _move_signatures: Dictionary = {}
var _committed := false
var _firing_id := -1
signal impact

# Damage squash: the hull rings like an underdamped spring struck by an impulse.
const SQUASH_FREQUENCY := 22.0
const SQUASH_DAMPING := 6.5
const SQUASH_DEPTH := 0.38
const SQUASH_LEAN := 0.30
const SQUASH_SECONDS := 0.8
const HIT_FLASH_SECONDS := 0.16
const FULL_SQUASH_POINTS := 75.0

func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	font = load("res://assets/fonts/OpenSans-Regular.ttf")
	bold = load("res://assets/fonts/OpenSans-Bold.ttf")

func set_state(next: Dictionary, player_id: int) -> void:
	var next_key := str(next.get("match_id", next.get("seed", "preview")))
	if next_key != _match_key or _original_terrain.is_empty():
		_match_key = next_key
		_original_terrain = PackedFloat32Array(next.get("terrain", []))
		visual_positions.clear()
		visual_angles.clear()
		_move_tracks.clear()
		_move_signatures.clear()
		_camera_initialized = false
	state = next.duplicate(true)
	local_id = player_id
	if not playback.is_empty() and state.get("phase", "") != "resolving":
		_committed = true
	for player in state.get("players", []):
		var id: int = int(player.id)
		if not visual_positions.has(id):
			visual_positions[id] = Vector2(player.x, player.y)
			visual_angles[id] = float(player.get("body_angle", 0.0))
		var track: Dictionary = player.get("move_track", {})
		if not track.is_empty() and state.get("phase", "") == "aiming":
			var signature := str(track.get("points", []))
			if _move_signatures.get(id, "") != signature:
				_move_signatures[id] = signature
				_move_tracks[id] = {"track": track, "elapsed": 0.0}
	queue_redraw()

func play_shot(data: Dictionary) -> void:
	playback = data
	elapsed = 0.0
	played_explosions = 0
	_committed = false
	_firing_id = int(state.get("active_id", -1))
	_move_tracks.clear()
	shake = 2.0

func _process(delta: float) -> void:
	clock += delta
	shake = move_toward(shake, 0.0, delta * 19.0)
	if not playback.is_empty():
		elapsed += delta * Session.playback_speed
		_sync_blasts()
		if elapsed > float(playback.get("duration", 0.0)) + 1.5:
			playback = {}
	for player in state.get("players", []):
		var id: int = int(player.id)
		var pose := {"position": Vector2(player.x, player.y), "angle": float(player.get("body_angle", 0.0))}
		if _move_tracks.has(id):
			var movement: Dictionary = _move_tracks[id]
			movement.elapsed = float(movement.elapsed) + delta
			pose = _sample_pose(movement.track, movement.elapsed, pose)
			var times = movement.track.get("times", [])
			if times.is_empty() or float(movement.elapsed) >= float(times[times.size() - 1]):
				_move_tracks.erase(id)
		if not playback.is_empty():
			for track in playback.get("tank_tracks", []):
				if int(track.id) == id:
					pose = _sample_pose(track, elapsed, pose)
					break
		visual_positions[id] = pose.position
		visual_angles[id] = pose.angle
	_update_camera(delta)
	queue_redraw()

func _sync_blasts() -> void:
	var explosions: Array = playback.get("explosions", [])
	while played_explosions < explosions.size() and float(explosions[played_explosions].time) <= elapsed:
		var blast: Dictionary = explosions[played_explosions]
		var patch: Dictionary = blast.get("terrain_patch", {})
		if not _committed and not patch.is_empty() and state.has("terrain"):
			var heights = patch.get("heights", [])
			var start: int = int(patch.get("start", 0))
			for i in range(heights.size()):
				if start + i >= 0 and start + i < state.terrain.size():
					state.terrain[start + i] = heights[i]
		played_explosions += 1
		shake = minf(8.0, float(blast.get("radius", 50.0)) * 0.095)
		impact.emit()

func _sample_pose(track: Dictionary, time: float, fallback: Dictionary) -> Dictionary:
	var points = track.get("points", [])
	var times = track.get("times", [])
	var angles = track.get("angles", [])
	var count := mini(points.size(), times.size())
	if count == 0:
		return fallback
	var index := _time_index(times, time, count)
	var next := mini(index + 1, count - 1)
	var weight := 0.0
	if next != index:
		weight = clampf((time - float(times[index])) / maxf(0.0001, float(times[next]) - float(times[index])), 0.0, 1.0)
	var angle: float = float(fallback.angle)
	if angles.size() > next:
		angle = lerp_angle(float(angles[index]), float(angles[next]), weight)
	return {"position": Vector2(points[index]).lerp(Vector2(points[next]), weight), "angle": angle}

func _time_index(times, time: float, count: int) -> int:
	var low := 0
	var high := count - 1
	while low < high:
		var middle := (low + high + 1) / 2
		if float(times[middle]) <= time:
			low = middle
		else:
			high = middle - 1
	return low

func _update_camera(delta: float) -> void:
	if size.x < 1.0:
		return
	var scale := size.x / 1600.0
	var height := size.y / scale
	var ground_low := 500.0
	var terrain = state.get("terrain", [])
	if not terrain.is_empty():
		ground_low = 0.0
		for x in range(0, terrain.size(), 32):
			ground_low = maxf(ground_low, float(terrain[x]))
	var base_top := ground_low + 128.0 - height
	if showcase:
		base_top = 660.0 - height
	var target := base_top
	for trail in playback.get("trails", []):
		var points = trail.get("points", [])
		var times = trail.get("times", [])
		if points.is_empty() or times.is_empty() or elapsed < float(times[0]) or elapsed > float(times[times.size() - 1]):
			continue
		var i := _time_index(times, elapsed, mini(times.size(), points.size()))
		var projectile: Vector2 = points[i]
		if projectile.x >= 0.0 and projectile.x <= 1600.0:
			target = minf(target, projectile.y - height * 0.19)
	target = maxf(target, base_top - minf(260.0, height * 0.55))
	if not _camera_initialized:
		_camera_top = base_top
		_camera_initialized = true
	else:
		_camera_top = lerpf(_camera_top, target, 1.0 - exp(-delta * (2.2 if reduced_shake else 3.8)))

func _draw() -> void:
	if not font or size.x < 1.0:
		return
	_sync_blasts()
	var scale := size.x / 1600.0
	world_scale = Vector2.ONE * scale
	if not _camera_initialized:
		_update_camera(0.0)
	world_offset = Vector2(0.0, -_camera_top * scale)
	if not reduced_shake and shake > 0.0:
		world_offset += Vector2(sin(clock * 71.0), cos(clock * 89.0)) * shake * scale
	_draw_landscape()
	draw_set_transform(world_offset, 0.0, world_scale)
	if not state.is_empty():
		_draw_terrain()
		_draw_previous()
		for player in state.get("players", []):
			if not player.get("retired", false):
				_draw_tank(player)
	_draw_playback()
	if showcase:
		_draw_demo_arc()
	draw_set_transform(Vector2.ZERO)
	# A subtle light falloff grounds the arena inside the dark interface.
	for i in range(16):
		var alpha := (1.0 - float(i) / 16.0) * 0.035
		draw_rect(Rect2(0, size.y - 16 + i, size.x, 1), Color(0.04, 0.11, 0.15, alpha))

func _draw_landscape() -> void:
	draw_set_transform(Vector2.ZERO)
	var sky_top := Color("718e9c")
	var sky_low := Color("ecdbb1")
	for i in range(48):
		var t := float(i) / 47.0
		draw_rect(Rect2(0, size.y * float(i) / 48.0, size.x, size.y / 48.0 + 1), sky_top.lerp(sky_low, pow(t, 0.7)))
	var scale := world_scale.x
	var background_top := -_camera_top * scale * 0.15
	draw_set_transform(Vector2(0, background_top), 0.0, world_scale)
	var sun_position := Vector2(1240, 132)
	for i in range(6, 0, -1):
		draw_circle(sun_position, 60.0 + i * 20.0, Color(1.0, 0.88, 0.57, 0.022))
	draw_circle(sun_position, 52, Color("f9dc95"))
	draw_circle(sun_position + Vector2(-9, -10), 35, Color(1.0, 0.92, 0.68, 0.22))
	for i in range(6):
		var x := fmod(float(i * 327) + clock * 1.4, 1980.0) - 230.0
		var y := 67.0 + float((i * 29) % 99)
		_draw_cloud(Vector2(x, y), 0.68 + float(i % 3) * 0.24)
	_draw_ridge(Color("a4b3aa"), 300.0, 95.0, 0.8, 1700.0)
	_draw_ridge(Color("809f9a"), 363.0, 91.0, 2.1, 1700.0)
	_draw_ridge(Color("5f8789"), 436.0, 74.0, 4.0, 1700.0)
	# Small stands of conifers give the ridge a recognizable silhouette.
	for i in range(43):
		var x := float(i * 43 - 70)
		var y := _ridge_height(x, 446.0, 65.0, 4.0)
		_draw_pine(Vector2(x, y), 25.0 + float((i * 17) % 30), Color("527b7d"), Color("62898a"))
	_draw_ridge(Color("527b7d"), 479.0, 55.0, 4.0, 1700.0)
	for i in range(4):
		var p := Vector2(711 + i * 48, 134 + (i % 2) * 17)
		draw_polyline(PackedVector2Array([p + Vector2(-7, 0), p + Vector2(0, 3), p + Vector2(7, -1)]), Color("64838a"), 1.5, true)
	draw_set_transform(world_offset, 0.0, world_scale)

func _draw_cloud(position: Vector2, scale: float) -> void:
	var tint := Color(1.0, 0.97, 0.86, 0.26)
	for i in range(4):
		draw_circle(position + Vector2(i * 31, -sin(i * 1.0) * 11) * scale, (18.0 + sin(i * 1.3) * 10) * scale, tint)
	draw_line(position + Vector2(-10, 12) * scale, position + Vector2(128, 12) * scale, Color(1.0, 0.96, 0.85, 0.11), 6 * scale, true)

func _ridge_height(x: float, baseline: float, amplitude: float, phase: float) -> float:
	return baseline + sin(x * 0.005 + phase) * amplitude + sin(x * 0.011 + phase * 1.4) * amplitude * 0.3 + sin(x * 0.031 + phase) * amplitude * 0.07

func _draw_ridge(color: Color, baseline: float, amplitude: float, phase: float, bottom: float) -> void:
	var points := PackedVector2Array([Vector2(-60, bottom)])
	for x in range(-60, 1681, 20):
		points.append(Vector2(x, _ridge_height(x, baseline, amplitude, phase)))
	points.append(Vector2(1680, bottom))
	draw_colored_polygon(points, color)

func _draw_pine(position: Vector2, height: float, dark: Color, light: Color) -> void:
	draw_line(position, position - Vector2(0, height * 0.8), dark, maxf(1.0, height * 0.045))
	for level in range(3):
		var peak := position - Vector2(0, height * (1.0 - float(level) * 0.20))
		var width := height * (0.15 + float(level) * 0.053)
		var base := peak.y + height * 0.49
		draw_colored_polygon(PackedVector2Array([peak, Vector2(position.x + width, base), Vector2(position.x - width, base)]), dark)
		draw_colored_polygon(PackedVector2Array([peak, Vector2(position.x - width, base), Vector2(position.x - width * 0.17, base - height * 0.055)]), light)

func _draw_terrain() -> void:
	var terrain = state.get("terrain", [])
	if terrain.size() < 2:
		return
	# Small foreground trees never obscure a tank or survive a crater beneath them.
	for i in range(19):
		var x := (i * 137 + 53) % 1597
		if _original_terrain.size() <= x or float(terrain[x]) > _original_terrain[x] + 4:
			continue
		var occupied := false
		for player in state.get("players", []):
			if absf(float(player.x) - x) < 68:
				occupied = true
		if not occupied and i % 3 != 0:
			_draw_pine(Vector2(x, terrain[x] + 3), 23 + i % 4 * 7, Color("365f59"), Color("557761"))
	var surface := PackedVector2Array()
	var earth := PackedVector2Array([Vector2(0, 1800)])
	for x in range(0, terrain.size(), 2):
		var point := Vector2(x, terrain[x])
		earth.append(point)
		surface.append(point)
	earth.append(Vector2(1600, terrain[terrain.size() - 1]))
	earth.append(Vector2(1600, 1800))
	draw_colored_polygon(earth, Color("284951"))
	# Sedimentary bands follow the land while the indestructible bedrock stays level.
	var band_colors := [Color("596b58"), Color("485f55"), Color("36545a")]
	for row in range(3):
		var band := PackedVector2Array()
		for x in range(0, terrain.size(), 4):
			band.append(Vector2(x, minf(763, float(terrain[x]) + row * 57 + 14 + sin(x * 0.014 + row) * 5)))
		for x in range(terrain.size() - 1, -1, -4):
			band.append(Vector2(x, minf(764, float(terrain[x]) + (row + 1) * 57 + 14 + sin(x * 0.014 + row + 1) * 5)))
		draw_colored_polygon(band, band_colors[row])
	# Fresh crater cuts show warm exposed soil; untouched ridges keep their turf.
	draw_polyline(surface, Color("c0a56f"), 4.0, true)
	var grass_run := PackedVector2Array()
	for x in range(0, terrain.size(), 2):
		var intact: bool = _original_terrain.size() > x and float(terrain[x]) <= _original_terrain[x] + 3.0
		if intact:
			grass_run.append(Vector2(x, terrain[x] + 2))
		elif not grass_run.is_empty():
			_draw_grass_run(grass_run)
			grass_run.clear()
	_draw_grass_run(grass_run)
	for i in range(91):
		var x := (i * 127 + 31) % 1589
		var y := float(terrain[x]) + 29.0 + float((i * 71) % 213)
		if y < 748.0:
			var rock := PackedVector2Array([Vector2(x, y), Vector2(x + 5, y - 2), Vector2(x + 10, y + 1), Vector2(x + 4, y + 3)])
			draw_colored_polygon(rock, Color("73806b") if i % 3 == 0 else Color("3d5956"))
	for i in range(100):
		var x := (i * 151 + 19) % 1595
		if _original_terrain.size() > x and float(terrain[x]) <= _original_terrain[x] + 3:
			var p := Vector2(x, terrain[x])
			var tint := Color("b5c484") if i % 3 else Color("d0ce90")
			draw_line(p, p + Vector2(-2, -4 - i % 3), tint, 1.0, true)
			draw_line(p, p + Vector2(3, -3), tint, 1.0, true)
	draw_rect(Rect2(0, 765, 1600, 1035), Color("213c47"))
	for i in range(45):
		var x := i * 37.0
		draw_line(Vector2(x, 767 + i % 4 * 3), Vector2(x + 18, 766 + i % 4 * 3), Color("37535b"), 2)

func _draw_grass_run(points: PackedVector2Array) -> void:
	if points.size() < 2:
		return
	draw_polyline(points, Color("728a5b"), 10.0, true)
	var top := points.duplicate()
	for i in range(top.size()):
		top[i].y -= 3.0
	draw_polyline(top, Color("bacb89"), 3.0, true)

## Normalised impulse response: 0 at contact, 1 at full compression, then a decaying rebound.
static func squash_wave(age: float) -> float:
	if age <= 0.0 or age >= SQUASH_SECONDS:
		return 0.0
	var peak_time := atan(SQUASH_FREQUENCY / SQUASH_DAMPING) / SQUASH_FREQUENCY
	var peak := exp(-SQUASH_DAMPING * peak_time) * sin(SQUASH_FREQUENCY * peak_time)
	return exp(-SQUASH_DAMPING * age) * sin(SQUASH_FREQUENCY * age) / peak

## Area-preserving squash and lean about the tank's ground contact, in hull space.
static func squash_transform(compression: float, lean: float) -> Transform2D:
	var height := clampf(1.0 - compression, 0.55, 1.3)
	return Transform2D(Vector2(1.0 / height, 0.0), Vector2(-lean * height, height), Vector2.ZERO)

## Sums every blast that scored on this tank, so each scatter hit adds its own kick.
func _damage_pose(id: int, position: Vector2) -> Dictionary:
	var compression := 0.0
	var lean := 0.0
	var flash := 0.0
	for blast in playback.get("explosions", []):
		var damage := absf(float(blast.get("points", {}).get(id, 0)))
		var age := elapsed - float(blast.time)
		if damage <= 0.0 or age < 0.0 or age >= SQUASH_SECONDS:
			continue
		var strength := lerpf(0.35, 1.0, minf(1.0, damage / FULL_SQUASH_POINTS))
		var wave := squash_wave(age) * strength
		var push := clampf((position.x - float(blast.position.x)) / 30.0, -1.0, 1.0)
		compression += wave * SQUASH_DEPTH
		lean += wave * SQUASH_LEAN * push
		flash = maxf(flash, strength * (1.0 - age / HIT_FLASH_SECONDS))
	return {"compression": compression, "lean": clampf(lean, -0.45, 0.45), "flash": clampf(flash, 0.0, 1.0)}

func _draw_tank(player: Dictionary) -> void:
	var p: Vector2 = visual_positions.get(player.id, Vector2(player.x, player.y))
	var tilt: float = float(visual_angles.get(player.id, player.get("body_angle", 0.0)))
	var color: Color = COLORS[int(player.get("color", 0)) % 4]
	var active: bool = int(state.get("active_id", -1)) == int(player.id)
	var direction := Vector2(cos(deg_to_rad(float(player.angle))), -sin(deg_to_rad(float(player.angle))))
	var recoil := 0.0
	if not playback.is_empty() and _firing_id == int(player.id) and elapsed < 0.27:
		recoil = sin(minf(1.0, elapsed / 0.27) * PI) * 5.0
	var hull_position := p - Vector2(direction.x * recoil * 0.3, 0)
	var damage := _damage_pose(int(player.id), p)
	color = color.lerp(Color("fff1c4"), float(damage.flash) * 0.85)
	# Squash along the hull's own axes, anchored where the tracks meet the ground.
	var view := Transform2D(0.0, world_scale, 0.0, world_offset)
	var body := Transform2D(tilt, hull_position)
	var squash := body * squash_transform(damage.compression, damage.lean) * body.affine_inverse()
	draw_set_transform(world_offset + p * world_scale, 0.0, world_scale)
	_box(Rect2(-29, -2, 58, 7), Color(0.04, 0.10, 0.13, 0.22), 5)
	draw_set_transform_matrix(view * squash * body)
	_box(Rect2(-27, -16, 54, 17), Color("142d36"), 8)
	_box(Rect2(-25, -14, 50, 12), Color("426068"), 6)
	for i in range(6):
		var wheel := Vector2(-19 + i * 7.6, -8)
		draw_circle(wheel, 4.2, Color("9aa897"))
		draw_circle(wheel, 2.5, Color("203f48"))
		var spoke := Vector2(cos(p.x * 0.19), sin(p.x * 0.19)) * 2.0
		draw_line(wheel - spoke, wheel + spoke, Color("748d85"), 1.2, true)
	for i in range(10):
		var tx := float(i) * 4.6 - 21.0
		draw_line(Vector2(tx, -15), Vector2(tx + 1, -12), Color("82928a"), 1.1, true)
		draw_line(Vector2(tx, -2), Vector2(tx + 1, 0), Color("607b7a"), 1.1, true)
	var hull := PackedVector2Array([Vector2(-28, -16), Vector2(-23, -27), Vector2(16, -27), Vector2(27, -18), Vector2(24, -12), Vector2(-24, -12)])
	draw_colored_polygon(hull, INK)
	var armor := PackedVector2Array([Vector2(-25, -17), Vector2(-21, -24), Vector2(15, -24), Vector2(24, -17), Vector2(20, -14), Vector2(-22, -14)])
	draw_colored_polygon(armor, color.darkened(0.12))
	draw_line(Vector2(-21, -24), Vector2(15, -24), color.lightened(0.42), 2.2, true)
	_box(Rect2(-17, -21, 21, 5), color, 2)
	for x in [-20, 17]:
		draw_circle(Vector2(x, -17), 1.3, color.lightened(0.42))
	_box(Rect2(-24, -25, 5, 4), Color("b4c3b3"), 1)
	# Chassis follows the slope; the gun remains at the authoritative world angle.
	var pivot := hull_position + Vector2(0, -24).rotated(tilt)
	draw_set_transform_matrix(view * squash)
	var breech := pivot - direction * recoil
	var tip := pivot + direction * (32.0 - recoil)
	draw_line(breech, tip, INK, 10, true)
	draw_line(breech + Vector2(0, -1), tip + Vector2(0, -1), color.lightened(0.04), 6, true)
	draw_line(tip - direction * 5, tip, INK, 10, true)
	draw_circle(pivot, 11, INK)
	draw_circle(pivot + Vector2(0, -1), 8.5, color)
	draw_arc(pivot + Vector2(0, -1), 6.4, PI * 1.04, PI * 1.78, 12, color.lightened(0.45), 2, true)
	draw_circle(pivot + Vector2(1, 0), 2.5, color.darkened(0.2))
	if not playback.is_empty() and _firing_id == int(player.id) and elapsed < 0.13:
		_draw_muzzle(pivot + direction * 34, direction, 1.0 - elapsed / 0.13)
	# Names stay level, independently of chassis roll.
	draw_set_transform(world_offset + p * world_scale, 0.0, world_scale)
	var name_text: String = str(player.name).left(15)
	var width := maxf(74.0, bold.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 30.0)
	var label_y := -79.0
	_box(Rect2(-width / 2, label_y, width, 26), Color("17323c") if active else Color(0.08, 0.18, 0.22, 0.87), 7)
	draw_circle(Vector2(-width / 2 + 11, label_y + 13), 3, color)
	draw_string(bold, Vector2(-width / 2 + 21, label_y + 18), name_text, HORIZONTAL_ALIGNMENT_LEFT, width - 25, 14, Color("f7efdc"))
	if active:
		draw_line(Vector2(-width / 2 + 8, label_y + 25), Vector2(width / 2 - 8, label_y + 25), color, 2, true)
		if state.get("phase", "") == "aiming":
			var bob := sin(clock * 3) * 1.5
			draw_colored_polygon(PackedVector2Array([Vector2(-4, -47 + bob), Vector2(4, -47 + bob), Vector2(0, -42 + bob)]), color)
	draw_set_transform(world_offset, 0.0, world_scale)

func _draw_muzzle(tip: Vector2, direction: Vector2, fade: float) -> void:
	var side := direction.orthogonal()
	draw_circle(tip, 15 * fade, Color(1, 0.82, 0.44, 0.3 * fade))
	draw_colored_polygon(PackedVector2Array([tip - side * 5 * fade, tip + direction * 26 * fade, tip + side * 5 * fade, tip + direction * 6 * fade]), Color(1, 0.91, 0.63, fade))
	draw_circle(tip, 4 * fade, Color("fff9d7"))

func _draw_previous() -> void:
	if showcase or state.get("phase", "") == "resolving":
		return
	var trails: Dictionary = state.get("previous_trails", {})
	var player_trails: Array = trails.get(local_id, trails.get(str(local_id), []))
	for trail in player_trails:
		var points: PackedVector2Array = trail.get("points", PackedVector2Array())
		for i in range(0, points.size(), 8):
			draw_circle(points[i], 1.6, Color(1.0, 0.96, 0.78, 0.32))

func _draw_playback() -> void:
	if playback.is_empty():
		return
	for trail in playback.get("trails", []):
		_draw_projectile(trail)
	for blast in playback.get("explosions", []):
		_draw_explosion(blast)

func _draw_projectile(trail: Dictionary) -> void:
	var points = trail.get("points", [])
	var times = trail.get("times", [])
	var count := mini(points.size(), times.size())
	if count < 2 or elapsed < float(times[0]):
		return
	var index := _time_index(times, elapsed, count)
	var pose := _sample_pose(trail, elapsed, {"position": points[0], "angle": 0.0})
	var head: Vector2 = pose.position
	var visible := PackedVector2Array()
	var recent := PackedVector2Array()
	for i in range(index + 1):
		visible.append(points[i])
		if elapsed - float(times[i]) < 0.22:
			recent.append(points[i])
	visible.append(head)
	if not recent.is_empty():
		recent.append(head)
	var tail_age := maxf(0.0, elapsed - float(times[count - 1]))
	var tail_fade := clampf(1.0 - tail_age / 1.2, 0.0, 1.0)
	if visible.size() > 1 and tail_fade > 0:
		draw_polyline(visible, Color(1.0, 0.92, 0.71, 0.2 * tail_fade), 1.6, true)
	if elapsed > float(times[count - 1]):
		return
	if recent.size() > 1:
		draw_polyline(recent, Color(1.0, 0.82, 0.44, 0.13), 9.0, true)
		draw_polyline(recent, Color(1.0, 0.92, 0.69, 0.72), 2.2, true)
	var previous := maxi(0, index - 1)
	var next := mini(count - 1, index + 1)
	var direction := (Vector2(points[next]) - Vector2(points[previous])).normalized()
	if direction.length_squared() < 0.1:
		direction = Vector2.RIGHT
	draw_circle(head, 10, Color(1, 0.86, 0.48, 0.10))
	draw_set_transform(world_offset + head * world_scale, direction.angle(), world_scale)
	draw_colored_polygon(PackedVector2Array([Vector2(-7, -3), Vector2(3, -3), Vector2(7, 0), Vector2(3, 3), Vector2(-7, 3)]), INK)
	draw_line(Vector2(-4, -1), Vector2(3, -1), Color("ffe4a3"), 3, true)
	draw_line(Vector2(-6, -3), Vector2(-6, 3), Color("d69b53"), 2)
	draw_set_transform(world_offset, 0.0, world_scale)

func _draw_explosion(blast: Dictionary) -> void:
	var age := elapsed - float(blast.time)
	if age < 0 or age > 1.65:
		return
	var center: Vector2 = blast.position
	var radius: float = float(blast.radius)
	var fade := clampf(1.0 - age / 1.5, 0, 1)
	if age < 0.6:
		var ring_radius := radius * (0.22 + sqrt(age / 0.6) * 1.12)
		draw_arc(center, ring_radius, 0, TAU, 64, Color(1, 0.9, 0.6, (1 - age / 0.6) * 0.7), 3.0 * (1 - age / 0.6) + 0.5, true)
	if age < 0.32:
		var pulse := sin(clampf(age / 0.32, 0.0, 1.0) * PI)
		draw_circle(center, radius * (0.35 + pulse * 0.61), Color(0.98, 0.61, 0.24, 0.5 * (1 - age / 0.32)))
		for i in range(8):
			var direction := Vector2.from_angle(i * 2.399)
			var puff := center + direction * radius * pulse * 0.42
			draw_circle(puff, radius * (0.27 + i % 3 * 0.04) * (1 - age / 0.4), Color("ffc879"))
		draw_circle(center, radius * 0.41 * (1 - age / 0.34), Color("fff1b5"))
	if age < 0.1:
		draw_circle(center, radius * 0.52 * (1 - age / 0.1), Color("fff8de"))
	# Debris uses gravity; smoke rises and spreads instead of falling with it.
	for i in range(18):
		var angle := -PI + float(i) / 17.0 * PI
		var speed := radius * (1.65 + float((i * 7) % 9) * 0.15)
		var velocity := Vector2.from_angle(angle) * speed
		var debris := center + velocity * age + Vector2(0, 190 * age * age)
		var length := 3.0 + float(i % 4)
		if age < 1.2:
			var tint := Color("e4be7b") if i % 3 else Color("ffdc92")
			tint.a = fade
			draw_line(debris, debris - (velocity + Vector2(0, 380 * age)).normalized() * length, tint, maxf(1.0, 3.2 * fade), true)
	for i in range(7):
		var direction := Vector2.from_angle(-PI + float(i) * 0.47)
		var puff := center + direction * radius * age * 0.62 + Vector2(0, -age * 35)
		var smoke_alpha := minf(age * 3.0, 0.20) * fade
		draw_circle(puff, radius * (0.13 + age * 0.24 + i % 3 * 0.035), Color(0.23, 0.29, 0.28, smoke_alpha))
	# Dust spreads along the ground, well below the airborne fireball.
	if age > 0.08:
		for i in range(5):
			var x := float(i - 2) * radius * age * 0.67
			draw_circle(center + Vector2(x, 5 - age * 7), radius * (0.08 + age * 0.08), Color(0.79, 0.7, 0.47, 0.20 * fade))
	var points: Dictionary = blast.get("points", {})
	var total := 0
	for value in points.values():
		total += int(value)
	if total != 0:
		var label := ("+" if total > 0 else "") + str(total)
		var label_position := center + Vector2(-18, -radius - minf(age, 1.2) * 33)
		draw_string(bold, label_position + Vector2(1, 2), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color(0.06, 0.15, 0.2, fade))
		draw_string(bold, label_position, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color(1, 0.93, 0.68, fade))

func _draw_demo_arc() -> void:
	var points := PackedVector2Array()
	for i in range(61):
		var t := float(i) / 60.0
		points.append(Vector2(460 + t * 665, 465 - sin(t * PI) * 300 + t * 45))
	for i in range(0, points.size(), 3):
		draw_circle(points[i], 2, Color(1, 0.95, 0.76, 0.55))
	var p := points[int(fmod(clock * 13, 60.0))]
	draw_circle(p, 10, Color(1, 0.9, 0.5, 0.13))
	draw_circle(p, 4, Color("ffe4a3"))

func _box(rect: Rect2, color: Color, radius: int) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	draw_style_box(style, rect)

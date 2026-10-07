extends Control
## Presentation only: the host's simulation owns every gameplay result.

const INK = Color("203b40")
const COLORS = [Color("f6a35b"), Color("76bcc8"), Color("bd9cce"), Color("b9cc78")]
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
var font: Font
var bold: Font
signal impact

func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	font = load("res://assets/fonts/OpenSans-Regular.ttf")
	bold = load("res://assets/fonts/OpenSans-Bold.ttf")

func set_state(next: Dictionary, player_id: int) -> void:
	state = next.duplicate(true)
	local_id = player_id
	for player in state.get("players", []):
		if not visual_positions.has(player.id):
			visual_positions[player.id] = Vector2(player.x, player.y)
	queue_redraw()

func play_shot(data: Dictionary) -> void:
	playback = data
	elapsed = 0.0
	played_explosions = 0
	shake = 2.0

func _process(delta: float) -> void:
	clock += delta
	shake = move_toward(shake, 0.0, delta * 16.0)
	if not playback.is_empty():
		elapsed += delta * Session.playback_speed
		var explosions: Array = playback.get("explosions", [])
		while played_explosions < explosions.size() and float(explosions[played_explosions].time) <= elapsed:
			played_explosions += 1
			shake = 7.0
			impact.emit()
		if elapsed > float(playback.get("duration", 0.0)) + 1.2:
			playback = {}
	for player in state.get("players", []):
		var target := Vector2(player.x, player.y)
		var from: Vector2 = visual_positions.get(player.id, target)
		visual_positions[player.id] = from.lerp(target, 1.0 - exp(-delta * 13.0))
	queue_redraw()

func _draw() -> void:
	if not font or size.x < 1.0:
		return
	var offset := Vector2.ZERO
	if not reduced_shake and shake > 0.0:
		offset = Vector2(sin(clock * 71.0), cos(clock * 89.0)) * shake
	draw_set_transform(offset, 0.0, size / Vector2(1600.0, 780.0))
	_draw_landscape()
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

func _draw_landscape() -> void:
	draw_rect(Rect2(0, 0, 1600, 780), Color("dceadd"))
	draw_circle(Vector2(1280, 155), 66, Color("f8c775"))
	draw_arc(Vector2(1280, 155), 90, 0, TAU, 64, Color("f5d9a2"), 2.0, true)
	for i in range(5):
		var x := fmod(float(i * 387) + clock * 2.5, 1900.0) - 120.0
		var y := 86.0 + float(i % 3) * 65.0
		var tint := Color("f0f3df")
		draw_circle(Vector2(x, y), 19, tint)
		draw_circle(Vector2(x + 25, y - 8), 30, tint)
		draw_circle(Vector2(x + 56, y), 22, tint)
		draw_rect(Rect2(x, y, 57, 20), tint)
	_draw_mountains(Color("c2d8cb"), 345.0, 115.0, 0.3)
	_draw_mountains(Color("a8c5bb"), 430.0, 88.0, 1.7)
	_draw_mountains(Color("8daeaa"), 510.0, 68.0, 3.9)
	for p in [Vector2(745, 130), Vector2(864, 110), Vector2(912, 141)]:
		draw_line(p + Vector2(-8, 0), p + Vector2(0, 4), Color("87aaa3"), 2, true)
		draw_line(p + Vector2(0, 4), p + Vector2(8, 0), Color("87aaa3"), 2, true)
	if not showcase:
		draw_string(bold, Vector2(38, 42), "THE HIGHLANDS", HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color("597c77"))
		draw_string(font, Vector2(38, 69), "LOCAL AIR. FRIENDLY FIRE.", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("71918a"))

func _draw_mountains(color: Color, baseline: float, amplitude: float, phase: float) -> void:
	var points := PackedVector2Array([Vector2(-30, 810)])
	for x in range(-30, 1660, 35):
		var y := baseline + sin(x * 0.006 + phase) * amplitude + sin(x * 0.014 + phase) * amplitude * 0.2
		points.append(Vector2(x, y))
	points.append(Vector2(1650, 810))
	draw_colored_polygon(points, color)

func _draw_terrain() -> void:
	var terrain = state.get("terrain", PackedFloat32Array())
	if terrain.size() < 2:
		return
	var earth := PackedVector2Array([Vector2(0, 810)])
	var surface := PackedVector2Array()
	for x in range(0, terrain.size(), 2):
		var point := Vector2(x, terrain[x])
		earth.append(point)
		surface.append(point)
	earth.append(Vector2(1600, terrain[terrain.size() - 1]))
	earth.append(Vector2(1600, 810))
	draw_colored_polygon(earth, Color("426762"))
	var grass := surface.duplicate()
	for i in range(surface.size() - 1, -1, -1):
		grass.append(surface[i] + Vector2(0, 17))
	draw_colored_polygon(grass, Color("b6c784"))
	draw_polyline(surface, Color("284c4a"), 3.0, true)
	for row in range(3):
		var layer := PackedVector2Array()
		for x in range(0, terrain.size(), 8):
			layer.append(Vector2(x, minf(792.0, terrain[x] + 69.0 + row * 79.0 + sin(x * 0.012 + row) * 10.0)))
		draw_polyline(layer, Color("517770"), 2.0, true)
	for i in range(65):
		var x := (i * 127 + 31) % 1597
		var y := float(terrain[x]) + 38.0 + float((i * 67) % 180)
		if y < 760.0:
			draw_line(Vector2(x, y), Vector2(x + 7, y - 2), Color("729181"), 2.0, true)
	draw_rect(Rect2(0, 762, 1600, 18), Color("294944"))

func _draw_tank(player: Dictionary) -> void:
	var p: Vector2 = visual_positions.get(player.id, Vector2(player.x, player.y))
	var color: Color = COLORS[int(player.get("color", 0)) % 4]
	var active: bool = int(state.get("active_id", -1)) == int(player.id)
	var direction := Vector2(cos(deg_to_rad(float(player.angle))), -sin(deg_to_rad(float(player.angle))))
	draw_set_transform(p, 0, size / Vector2(1600, 780))
	# p must be scaled along with the world, so restore the world transform below.
	draw_set_transform(Vector2.ZERO, 0, size / Vector2(1600, 780))
	var shadow := Rect2(p + Vector2(-31, -2), Vector2(62, 7))
	_box(shadow, Color(0.08, 0.2, 0.18, 0.18), 4)
	_box(Rect2(p + Vector2(-25, -16), Vector2(50, 16)), INK, 7)
	for i in range(5):
		draw_circle(p + Vector2(-17 + i * 8.5, -8), 4.0, Color("678477"))
		draw_circle(p + Vector2(-17 + i * 8.5, -8), 1.5, INK)
	_box(Rect2(p + Vector2(-27, -28), Vector2(54, 17)), INK, 5)
	_box(Rect2(p + Vector2(-25, -27), Vector2(50, 13)), color, 4)
	draw_line(p + Vector2(-20, -25), p + Vector2(18, -25), color.lightened(0.4), 2.5, true)
	var pivot := p + Vector2(0, -30)
	draw_line(pivot, pivot + direction * 35, INK, 11, true)
	draw_line(pivot, pivot + direction * 34, color, 6, true)
	draw_circle(pivot, 12, INK)
	draw_circle(pivot, 9, color)
	draw_circle(pivot + Vector2(-3, -3), 3, color.lightened(0.35))
	# Tiny pennant makes tank identity readable even without color.
	draw_line(p + Vector2(-18, -25), p + Vector2(-18, -53), INK, 2, true)
	draw_colored_polygon(PackedVector2Array([p + Vector2(-17, -53), p + Vector2(-2, -48), p + Vector2(-17, -43)]), color)
	var name_text: String = str(player.name).left(15)
	var width := maxf(78.0, bold.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x + 24.0)
	_box(Rect2(p.x - width / 2, p.y - 91, width, 29), INK if active else Color("f5f0dd"), 9)
	draw_string(bold, Vector2(p.x - width / 2 + 12, p.y - 70), name_text, HORIZONTAL_ALIGNMENT_LEFT, width - 16, 17, Color("f7f3e6") if active else INK)
	if active and state.get("phase", "") == "aiming":
		var bounce := sin(clock * 4.0) * 3.0
		draw_colored_polygon(PackedVector2Array([p + Vector2(-6, -109 + bounce), p + Vector2(6, -109 + bounce), p + Vector2(0, -100 + bounce)]), INK)

func _draw_previous() -> void:
	if showcase or state.get("phase", "") == "resolving":
		return
	var trails: Dictionary = state.get("previous_trails", {})
	var player_trails: Array = trails.get(local_id, trails.get(str(local_id), []))
	for trail in player_trails:
		var points: PackedVector2Array = trail.get("points", PackedVector2Array())
		for i in range(0, points.size(), 6):
			draw_circle(points[i], 2.2, Color(0.12, 0.27, 0.27, 0.23))

func _draw_playback() -> void:
	if playback.is_empty():
		return
	for trail in playback.get("trails", []):
		var points: PackedVector2Array = trail.get("points", PackedVector2Array())
		var times = trail.get("times", PackedFloat32Array())
		var visible := PackedVector2Array()
		for i in range(mini(points.size(), times.size())):
			if float(times[i]) > elapsed:
				break
			visible.append(points[i])
		if visible.size() >= 2:
			draw_polyline(visible, Color(0.98, 0.94, 0.69, 0.8), 3.0, true)
			if elapsed <= float(times[times.size() - 1]):
				var head := visible[visible.size() - 1]
				draw_circle(head, 7, INK)
				draw_circle(head, 4, Color("fff0b9"))
	for blast in playback.get("explosions", []):
		var age := elapsed - float(blast.time)
		if age < 0 or age > 1.0:
			continue
		var center: Vector2 = blast.position
		var radius: float = float(blast.radius)
		var fade := 1.0 - age
		draw_arc(center, radius * (0.3 + age), 0, TAU, 48, Color(0.99, 0.93, 0.66, fade), 4, true)
		if age < 0.25:
			draw_circle(center, radius * (1.0 - age * 2), Color(1, 0.79, 0.38, fade))
			draw_circle(center, radius * 0.55 * (1.0 - age * 2), Color("fff7cb"))
		for i in range(14):
			var angle := float(i) * 2.399
			var spread := Vector2(cos(angle), sin(angle)) * radius * age * (1.5 + float(i % 3) * 0.3)
			spread.y += age * age * 110
			draw_circle(center + spread, (3.0 + float(i % 4)) * fade, Color(0.97, 0.67, 0.34, fade))

func _draw_demo_arc() -> void:
	var points := PackedVector2Array()
	for i in range(41):
		var t := float(i) / 40.0
		points.append(Vector2(268.0 + t * 850.0, 490.0 - sin(t * PI) * 300.0 + t * 30.0))
	for i in range(0, points.size(), 2):
		draw_circle(points[i], 3, Color("f8f3dc"))
	var p := points[int(fmod(clock * 10.0, 40.0))]
	draw_circle(p, 8, INK)
	draw_circle(p, 4, Color("f8ca77"))
	draw_arc(Vector2(1120, 515), 25, 0, TAU, 32, Color("efbc73"), 2, true)
	for d in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		draw_line(Vector2(1120, 515) + d * 18, Vector2(1120, 515) + d * 32, Color("efbc73"), 2)

func _box(rect: Rect2, color: Color, radius: int) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	draw_style_box(style, rect)

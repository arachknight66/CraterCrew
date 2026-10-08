extends Button
## An accessible Button with a compact illustrated inventory face.

var slot := 0
var weapon_name := "Shell"
var ammunition := 0
var selected := false
var illustration: Texture2D
var regular_font: Font
var title_font: Font

func _ready() -> void:
	custom_minimum_size = Vector2(86, 92)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		add_theme_stylebox_override(state, StyleBoxEmpty.new())
	for color_name in ["font_color", "font_hover_color", "font_pressed_color", "font_disabled_color", "font_focus_color"]:
		add_theme_color_override(color_name, Color.TRANSPARENT)
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)

func update_inventory(amount: int, chosen: bool, available: bool) -> void:
	ammunition = amount
	selected = chosen
	disabled = not available or amount <= 0
	text = "%s ×%d" % [weapon_name, amount]
	queue_redraw()

func _draw() -> void:
	if not title_font:
		return
	var background := StyleBoxFlat.new()
	background.bg_color = Color("29474f") if is_hovered() and not disabled else Color("203941")
	background.border_color = Color("ffc36f") if selected else Color("3a5258")
	background.set_border_width_all(2 if selected or has_focus() else 1)
	background.set_corner_radius_all(12)
	if selected:
		background.bg_color = Color("354743")
	if has_focus() and not selected:
		background.border_color = Color("a4d6d0")
	draw_style_box(background, Rect2(Vector2.ONE, size - Vector2.ONE * 2))
	var muted := Color("839c9f") if ammunition > 0 else Color("657b80")
	draw_string(regular_font, Vector2(11, 21), str(slot + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, muted)
	var count := "×" + str(ammunition)
	var count_width := title_font.get_string_size(count, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	draw_string(title_font, Vector2(size.x - 11 - count_width, 21), count, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("ffd38f") if selected else Color("d5e3dc"))
	if illustration:
		var tint := Color.WHITE if ammunition > 0 else Color(1, 1, 1, 0.25)
		draw_texture_rect(illustration, Rect2(size.x * 0.5 - 23, 25, 46, 36), false, tint)
	var title_width := title_font.get_string_size(weapon_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	draw_string(title_font, Vector2((size.x - title_width) / 2, 80), weapon_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("fff1d7") if selected else Color("d8e4e1"))

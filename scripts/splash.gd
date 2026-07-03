extends Node2D
# Warm sunset splash — Juggle logo with a halo + float, mascot avatar pill +
# "Warming up your arcade…", animated load bar, and four bouncing quad dots
# along the bottom. Auto-advances to the main menu after SPLASH_DURATION,
# or on any input.

const PixelAvatarScene = preload("res://scripts/pixel_avatar.gd")
const JUGGLE_ICON = preload("res://assets/juggle-icon.png")
const MAIN_MENU_PATH := "res://scenes/main_menu.tscn"

const SCREEN_W := 1080.0
const SCREEN_H := 1920.0
const SPLASH_DURATION := 2.6

# Hero stack dimensions (tuned to read tight on 1080×1920, mirroring the
# design's centred flex column).
const LOGO_PX: float = 540.0       # logo render size
const HALO_PX: float = 720.0       # halo box
const MASCOT_PILL_PX: float = 110.0
const LOAD_BAR_W: float = 620.0
const LOAD_BAR_H: float = 28.0


# Eight-point sparkle helper (unused on this screen but kept for parity).
class Sparkle extends Control:
	var color: Color = Color("f4b53c")

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var cx := w * 0.5
		var cy := h * 0.5
		var r1: float = min(w, h) * 0.50
		var r2: float = min(w, h) * 0.18
		var pts := PackedVector2Array()
		for i in 8:
			var a: float = (PI * 2.0) * (float(i) / 8.0) - PI * 0.5
			var rad: float = r1 if i % 2 == 0 else r2
			pts.append(Vector2(cx + cos(a) * rad, cy + sin(a) * rad))
		draw_colored_polygon(pts, color)


# Radial halo behind the logo — concentric circles whose alpha falls off with
# radius, modulated by `pulse` for the breathing animation.
class Halo extends Control:
	var pulse: float = 0.0

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var cx := w * 0.5
		var cy := h * 0.5
		var max_r: float = min(w, h) * 0.5
		var rings := 14
		var base_alpha: float = lerp(0.45, 0.85, pulse)
		for i in rings:
			var t: float = float(i) / float(rings - 1)
			var r: float = max_r * lerp(0.25, 1.0, t)
			var a: float = base_alpha * (1.0 - t) * (1.0 - t)
			draw_circle(Vector2(cx, cy), r, Color(1.0, 1.0, 1.0, a))


# A single bouncing dot in one of the four quad colors.
class BounceDot extends Control:
	var color: Color = Color("ff6f54")
	var phase: float = 0.0
	var t: float = 0.0

	func _process(delta: float) -> void:
		t += delta
		queue_redraw()

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var cx := w * 0.5
		var cy := h * 0.5
		var bob_t: float = (sin((t + phase) * TAU / 1.2) + 1.0) * 0.5
		var bob: float = -lerp(0.0, 20.0, bob_t)
		var a: float = lerp(0.4, 1.0, bob_t)
		var r: float = min(w, h) * 0.5
		draw_circle(Vector2(cx, cy + bob), r, Color(color.r, color.g, color.b, a))


var _logo: TextureRect = null
var _halo: Halo = null
var _bar_fill: TextureRect = null
var _bar_width: float = 0.0
var _t: float = 0.0
var _advanced: bool = false


func _ready() -> void:
	_build_background()
	_build_centered_stack()
	_build_quad_dots()

	get_tree().create_timer(SPLASH_DURATION).timeout.connect(_advance)
	set_process(true)
	set_process_input(true)


func _input(event: InputEvent) -> void:
	var pressed: bool = (
		(event is InputEventScreenTouch and event.pressed)
		or (event is InputEventMouseButton and event.pressed)
		or (event is InputEventKey and event.pressed)
	)
	if pressed:
		_advance()


func _advance() -> void:
	if _advanced:
		return
	_advanced = true
	get_tree().change_scene_to_file(MAIN_MENU_PATH)


# Three layered ColorRect/gradient strips approximate the warm radial-sunset bg.
func _build_background() -> void:
	var top := ColorRect.new()
	top.color = Palette.BG_SUNSET_TOP
	top.position = Vector2.ZERO
	top.size = Vector2(SCREEN_W, SCREEN_H)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(top)
	add_child(_vgradient_rect(Palette.BG_SUNSET_TOP, Palette.BG_SUNSET_MID,
			SCREEN_W, SCREEN_H * 0.55, Vector2(0, SCREEN_H * 0.10)))
	add_child(_vgradient_rect(Palette.BG_SUNSET_MID, Palette.BG_SUNSET_BOT,
			SCREEN_W, SCREEN_H * 0.55, Vector2(0, SCREEN_H * 0.45)))


func _vgradient_rect(top_col: Color, bot_col: Color, w: float, h: float, pos: Vector2) -> TextureRect:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 1.0])
	g.colors = PackedColorArray([top_col, bot_col])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.width = 4
	tex.height = 256
	tex.fill_from = Vector2(0, 0)
	tex.fill_to = Vector2(0, 1)
	var grad_rect := TextureRect.new()
	grad_rect.texture = tex
	grad_rect.stretch_mode = TextureRect.STRETCH_SCALE
	grad_rect.position = pos
	grad_rect.size = Vector2(w, h)
	grad_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return grad_rect


# Single CenterContainer fills the screen and vertically centres the logo +
# mascot pill + load bar group. Spacing inside matches the design's column.
func _build_centered_stack() -> void:
	var center := CenterContainer.new()
	center.position = Vector2.ZERO
	center.size = Vector2(SCREEN_W, SCREEN_H)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 64)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(col)

	col.add_child(_make_logo_stack())
	col.add_child(_make_mascot_row())
	col.add_child(_make_load_bar())


# Halo + logo, sized to HALO_PX so the column lays them out by intrinsic size.
# Both are positioned absolutely inside a fixed-size wrapper because the
# halo sits behind the logo and the logo floats; relying on the parent's
# layout would collapse the wrapper when the logo's anchor shifts.
func _make_logo_stack() -> Control:
	var wrap_ctrl := Control.new()
	wrap_ctrl.custom_minimum_size = Vector2(HALO_PX, HALO_PX)
	wrap_ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap_ctrl.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	wrap_ctrl.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	_halo = Halo.new()
	_halo.size = Vector2(HALO_PX, HALO_PX)
	_halo.position = Vector2.ZERO
	_halo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap_ctrl.add_child(_halo)

	_logo = TextureRect.new()
	_logo.texture = JUGGLE_ICON
	_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_logo.size = Vector2(LOGO_PX, LOGO_PX)
	_logo.position = Vector2((HALO_PX - LOGO_PX) * 0.5, (HALO_PX - LOGO_PX) * 0.5)
	_logo.pivot_offset = Vector2(LOGO_PX * 0.5, LOGO_PX * 0.5)
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap_ctrl.add_child(_logo)
	return wrap_ctrl


func _process(delta: float) -> void:
	_t += delta
	# Float — translate Y between -16 and +16, rotate between -1.5° and +1.5°.
	var float_t: float = sin(_t * TAU / 3.6)
	if is_instance_valid(_logo):
		var base_x: float = (HALO_PX - LOGO_PX) * 0.5
		var base_y: float = (HALO_PX - LOGO_PX) * 0.5
		_logo.position = Vector2(base_x, base_y + float_t * 16.0)
		_logo.rotation = deg_to_rad(float_t * 1.5)
	# Halo pulse drives both opacity (in _draw) and a subtle scale.
	if is_instance_valid(_halo):
		var pulse_t: float = (sin(_t * TAU / 3.0) + 1.0) * 0.5
		_halo.pulse = pulse_t
		var scale_v: float = lerp(1.0, 1.05, pulse_t)
		_halo.pivot_offset = Vector2(HALO_PX * 0.5, HALO_PX * 0.5)
		_halo.scale = Vector2(scale_v, scale_v)
		_halo.queue_redraw()
	# Load bar — ease from 6% to 98% width across the splash duration.
	if is_instance_valid(_bar_fill):
		var p: float = clamp(_t / SPLASH_DURATION, 0.0, 1.0)
		var eased: float = 0.06 + p * 0.92
		_bar_fill.size.x = _bar_width * eased


# Coral-tinted pill with the PixelAvatar inside + caption to its right.
func _make_mascot_row() -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 22)
	row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER

	var pill := PanelContainer.new()
	pill.custom_minimum_size = Vector2(MASCOT_PILL_PX, MASCOT_PILL_PX)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.Q_CORAL_FILL
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 999)
	sb.border_color = Color(Palette.Q_CORAL_INK.r, Palette.Q_CORAL_INK.g,
			Palette.Q_CORAL_INK.b, 0.45)
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		sb.set(side, 3)
	pill.add_theme_stylebox_override("panel", sb)
	pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(pill)

	var av_pad := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		av_pad.add_theme_constant_override(s, 12)
	pill.add_child(av_pad)
	var av: Control = PixelAvatarScene.new()
	av.mouse_filter = Control.MOUSE_FILTER_IGNORE
	av_pad.add_child(av)

	var caption := Label.new()
	caption.text = "Warming up your arcade…"
	caption.add_theme_font_size_override("font_size", 38)
	caption.add_theme_color_override("font_color", Palette.INK_MUTED)
	caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(caption)
	return row


# 620×28 cream track with a clipped gradient fill that grows during the splash.
func _make_load_bar() -> Control:
	var track := PanelContainer.new()
	track.custom_minimum_size = Vector2(LOAD_BAR_W, LOAD_BAR_H)
	track.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.7)
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, int(LOAD_BAR_H * 0.5))
	sb.shadow_color = Color(0.84, 0.51, 0.27, 0.22)
	sb.shadow_size = 4
	sb.shadow_offset = Vector2(0, 2)
	track.add_theme_stylebox_override("panel", sb)

	# Clip wraps the fill in a rounded panel so the rectangular gradient
	# rounds at the pill's edges.
	var clip := Panel.new()
	var clip_sb := StyleBoxFlat.new()
	clip_sb.bg_color = Color(0, 0, 0, 0)
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		clip_sb.set(r, int(LOAD_BAR_H * 0.5))
	clip.add_theme_stylebox_override("panel", clip_sb)
	clip.clip_contents = true
	clip.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_child(clip)

	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 1.0])
	g.colors = PackedColorArray([Palette.A_TOP, Palette.A_BOT])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.width = 256
	tex.height = 4
	tex.fill_from = Vector2(0, 0)
	tex.fill_to = Vector2(1, 0)
	_bar_fill = TextureRect.new()
	_bar_fill.texture = tex
	_bar_fill.stretch_mode = TextureRect.STRETCH_SCALE
	_bar_fill.position = Vector2.ZERO
	_bar_fill.size = Vector2(LOAD_BAR_W * 0.06, LOAD_BAR_H)
	_bar_width = LOAD_BAR_W
	clip.add_child(_bar_fill)
	return track


# Four colored dots running along the lower edge of the splash, bobbing with
# a staggered phase so they sweep left-to-right.
func _build_quad_dots() -> void:
	var quads := [
		Palette.Q_CORAL_INK,
		Palette.Q_AMBER_INK,
		Palette.Q_ROSE_INK,
		Palette.Q_MINT_INK,
	]
	var dot_size := 28.0
	var gap := 26.0
	var total_w := dot_size * quads.size() + gap * (quads.size() - 1)
	var x0 := (SCREEN_W - total_w) * 0.5
	var y0 := SCREEN_H - 160.0
	for i in quads.size():
		var dot := BounceDot.new()
		dot.color = quads[i]
		dot.phase = -0.15 * float(i)
		dot.position = Vector2(x0 + i * (dot_size + gap), y0)
		dot.size = Vector2(dot_size, dot_size)
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(dot)

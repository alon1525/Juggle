extends Node2D

const PixelAvatarScene = preload("res://scripts/pixel_avatar.gd")
const MAIN_SCENE := "res://scenes/main.tscn"
const MARGIN := 32.0
const GAP := 22
const CARD_R := 20
const ROW_H := 92.0
const ROW_R := 14
const ROW_GAP := 10.0
const SCREEN_W := 1080.0
const SCREEN_H := 1920.0

# Index matches main.gd _all_scenes
# = [BALANCE, DODGE, CATCH, TAP, WHACK, MEMORY]
# `ci` = quadrant palette index (4 colors reused across 6 games).
const MG_META := [
	{id=0, name="BALANCE", ci=0},
	{id=1, name="DODGE",   ci=1},
	{id=2, name="CATCH",   ci=2},
	{id=3, name="TAP",     ci=3},
	{id=4, name="WHACK",   ci=2},
	{id=5, name="MEMORY",  ci=3},
]
# Rows 1..NUM_ACTIVE_SLOTS are in play; remaining rows render as "BENCH".
# Slot position drives intensity: positions 1 & 3 = HIGH, 2 & 4 = LOW.
const NUM_ACTIVE_SLOTS := 4
const SLOT_INTENSITY: Array[String] = ["HIGH", "LOW", "HIGH", "LOW"]
const DIFF_LABELS: Array[String] = ["EASY", "NORMAL", "HARD"]
const MODE_LABELS: Array[String] = ["CLASSIC", "CHAOS"]
const MAX_LIVES := 5

var _order: Array[int] = [0, 1, 2, 3, 4, 5]
var _lives := 3
var _difficulty := 1
var _sound := true
var _mode := 0
var _tutorials := true

var _lives_val: Label
var _diff_chips: Array[Button] = []
var _mode_chips: Array[Button] = []
var _sound_switch: ToggleSwitch
var _tutorials_switch: ToggleSwitch
var _rows_vbox: VBoxContainer
var _best_label: Label
var _hearts_hb: HBoxContainer
var _row_nodes: Array = []
var _scroll_container: ScrollContainer = null

# Drag-to-reorder state for the 4 active rows on the main menu.
var _main_drag_active := false
var _main_drag_slot := -1

# Picker modal references — null when modal is closed.
var _modal_root: Control = null
var _modal_grid: Container = null
var _modal_tile_nodes: Array = []


# ═════════════════════════════════════════════════════════════════════════════
# Pixel-art controls — custom-drawn so the menu doesn't lean on emoji glyphs.
# ═════════════════════════════════════════════════════════════════════════════

# Classic 7×6 pixel heart silhouette.
class PixelHeart extends Control:
	var fill: Color = Color("ff4d63")
	const PATTERN := [
		" XX XX ",
		"XXXXXXX",
		"XXXXXXX",
		" XXXXX ",
		"  XXX  ",
		"   X   ",
	]

	func _draw() -> void:
		var cols: int = 7
		var rows: int = 6
		var cell: float = min(size.x / cols, size.y / rows)
		var ox: float = (size.x - cell * cols) * 0.5
		var oy: float = (size.y - cell * rows) * 0.5
		for r in rows:
			for c in cols:
				if PATTERN[r][c] == "X":
					draw_rect(Rect2(ox + c * cell, oy + r * cell, cell + 0.5, cell + 0.5), fill)


# PixelAvatar lives in scripts/pixel_avatar.gd (shared with the in-game header).


# Three ascending bars — used for the DIFFICULTY row.
class BarChartIcon extends Control:
	var ink: Color = Color("4a6db0")
	func _draw() -> void:
		var w := size.x ; var h := size.y
		var bw := w * 0.20
		var gap := w * 0.10
		var x0 := (w - (bw * 3 + gap * 2)) * 0.5
		# heights 40 / 65 / 90% of available
		var heights: Array[float] = [0.40, 0.65, 0.90]
		for i in 3:
			var bh: float = h * heights[i]
			draw_rect(Rect2(x0 + i * (bw + gap), h - bh, bw, bh), ink)


# Four small filled squares in a 2×2 grid — used for the MODE row.
class GridIcon extends Control:
	var ink: Color = Color("4a6db0")
	func _draw() -> void:
		var w := size.x ; var h := size.y
		var sz: float = min(w, h) * 0.36
		var gap: float = min(w, h) * 0.10
		var ox: float = (w - sz * 2 - gap) * 0.5
		var oy: float = (h - sz * 2 - gap) * 0.5
		for r in 2:
			for c in 2:
				draw_rect(Rect2(ox + c * (sz + gap), oy + r * (sz + gap), sz, sz), ink)


# Speaker silhouette + two waves.
class SpeakerIcon extends Control:
	var ink: Color = Color("ffffff")
	func _draw() -> void:
		var w := size.x ; var h := size.y
		# Speaker box
		draw_rect(Rect2(w * 0.10, h * 0.38, w * 0.18, h * 0.24), ink)
		# Cone (triangle via 4-point polygon)
		var pts := PackedVector2Array([
			Vector2(w * 0.28, h * 0.38),
			Vector2(w * 0.50, h * 0.18),
			Vector2(w * 0.50, h * 0.82),
			Vector2(w * 0.28, h * 0.62),
		])
		draw_colored_polygon(pts, ink)
		# Waves (two arcs)
		draw_arc(Vector2(w * 0.52, h * 0.50), w * 0.16, -PI / 4, PI / 4, 16, ink, w * 0.05)
		draw_arc(Vector2(w * 0.52, h * 0.50), w * 0.26, -PI / 4, PI / 4, 18, ink, w * 0.05)


# Six-dot drag grip (2 cols × 3 rows).
class DotsHandle extends Control:
	var ink: Color = Color(0, 0, 0, 0.35)
	func _draw() -> void:
		var w := size.x ; var h := size.y
		var r: float = min(w, h) * 0.08
		var cx0 := w * 0.38 ; var cx1 := w * 0.62
		var ys: Array[float] = [h * 0.22, h * 0.50, h * 0.78]
		for y in ys:
			draw_circle(Vector2(cx0, y), r, ink)
			draw_circle(Vector2(cx1, y), r, ink)


# Detailed pixel-art per minigame. Renders into a square area.
class MgIcon extends Control:
	var mg_id: int = 0
	var ink: Color = Color.BLACK
	var ink_soft: Color = Color(0, 0, 0, 0.35)

	func _draw() -> void:
		var w := size.x ; var h := size.y
		match mg_id:
			0: _draw_balance(w, h)
			1: _draw_dodge(w, h)
			2: _draw_catch(w, h)
			3: _draw_tap(w, h)
			4: _draw_whack(w, h)
			5: _draw_memory(w, h)

	# Purple ball on tilted bar, with squiggle "ground" markings.
	func _draw_balance(w: float, h: float) -> void:
		# Squiggle ground hints
		_draw_squiggles(w * 0.05, h * 0.78, w * 0.18, ink_soft)
		_draw_squiggles(w * 0.75, h * 0.78, w * 0.18, ink_soft)
		# Tilted bar
		var bar_pts := PackedVector2Array([
			Vector2(w * 0.10, h * 0.62),
			Vector2(w * 0.92, h * 0.50),
			Vector2(w * 0.92, h * 0.58),
			Vector2(w * 0.10, h * 0.70),
		])
		draw_colored_polygon(bar_pts, ink)
		# Ball (purple core + darker outline ring)
		var center := Vector2(w * 0.42, h * 0.46)
		draw_circle(center, w * 0.13, Color("8e6e8a"))
		draw_arc(center, w * 0.13, 0, TAU, 40, ink, w * 0.03)

	# Blue plane silhouette + vertical player line.
	func _draw_dodge(w: float, h: float) -> void:
		_draw_clouds(w, h)
		# Vertical player bar on the left
		draw_rect(Rect2(w * 0.18, h * 0.18, w * 0.07, h * 0.64), ink)
		# Plane body (triangle + tail)
		var plane_body := PackedVector2Array([
			Vector2(w * 0.42, h * 0.42),
			Vector2(w * 0.82, h * 0.50),
			Vector2(w * 0.42, h * 0.58),
		])
		draw_colored_polygon(plane_body, ink)
		# Plane wings (cross)
		draw_rect(Rect2(w * 0.50, h * 0.30, w * 0.10, h * 0.40), ink)
		# Cockpit dot
		draw_circle(Vector2(w * 0.70, h * 0.50), w * 0.025, Color("d4dee8"))

	# Two squares (one outline, one filled) — "collect".
	func _draw_catch(w: float, h: float) -> void:
		_draw_clouds(w, h)
		var sz := w * 0.22
		# Outline square (top-left)
		var r1 := Rect2(w * 0.18, h * 0.16, sz, sz)
		draw_rect(r1, ink, false, w * 0.035)
		# Filled square (middle-right)
		draw_rect(Rect2(w * 0.55, h * 0.34, sz, sz), ink)
		# Smaller outline square (bottom-left)
		var s2 := w * 0.16
		draw_rect(Rect2(w * 0.30, h * 0.62, s2, s2), ink, false, w * 0.03)

	# Orange square + scattered dots — "dodge dots".
	func _draw_tap(w: float, h: float) -> void:
		# Player square
		draw_rect(Rect2(w * 0.18, h * 0.40, w * 0.22, w * 0.22), ink)
		# Dots around it
		var dot := w * 0.045
		var dots: Array[Vector2] = [
			Vector2(w * 0.58, h * 0.28),
			Vector2(w * 0.74, h * 0.40),
			Vector2(w * 0.50, h * 0.62),
			Vector2(w * 0.78, h * 0.66),
			Vector2(w * 0.66, h * 0.78),
		]
		for p in dots:
			draw_circle(p, dot, ink)

	# Whack-a-mole — three holes with one mole peeking out.
	func _draw_whack(w: float, h: float) -> void:
		# Two empty holes (back row)
		_draw_hole_ellipse(w * 0.25, h * 0.34, w * 0.13, ink_soft)
		_draw_hole_ellipse(w * 0.75, h * 0.34, w * 0.13, ink_soft)
		# Big hole (front) with mole peeking out
		_draw_hole_ellipse(w * 0.50, h * 0.72, w * 0.18, ink_soft)
		# Mole body — half circle above the hole rim
		var mc := Vector2(w * 0.50, h * 0.66)
		var r := w * 0.14
		var body_pts := PackedVector2Array()
		for i in 18:
			var a: float = lerp(PI, TAU, float(i) / 17.0)
			body_pts.append(mc + Vector2(cos(a) * r, sin(a) * r))
		body_pts.append(mc + Vector2(r, 0))
		body_pts.append(mc + Vector2(-r, 0))
		draw_colored_polygon(body_pts, ink)
		# Eyes
		draw_circle(mc + Vector2(-r * 0.35, -r * 0.30), w * 0.018, Color.WHITE)
		draw_circle(mc + Vector2(r * 0.35, -r * 0.30), w * 0.018, Color.WHITE)

	# Memory — 2×2 colored pads, top-left highlighted as "flashing".
	func _draw_memory(w: float, h: float) -> void:
		var pad_w := w * 0.34
		var pad_h := h * 0.30
		var gap := w * 0.06
		var x0 := w * 0.50 - pad_w - gap * 0.5
		var y0 := h * 0.50 - pad_h - gap * 0.5
		var coral := Color("ff5a6e")
		var blue := Color("4a6db0")
		var green := Color("3fb55c")
		var gold := Color("e2a93b")
		# Top-left is "lit", others dim
		draw_rect(Rect2(x0, y0, pad_w, pad_h), coral)
		draw_rect(Rect2(x0 + pad_w + gap, y0, pad_w, pad_h), _dim(blue))
		draw_rect(Rect2(x0, y0 + pad_h + gap, pad_w, pad_h), _dim(green))
		draw_rect(Rect2(x0 + pad_w + gap, y0 + pad_h + gap, pad_w, pad_h), _dim(gold))

	func _dim(c: Color) -> Color:
		return Color(lerp(c.r, 0.92, 0.55), lerp(c.g, 0.92, 0.55), lerp(c.b, 0.92, 0.55), 1.0)

	func _draw_hole_ellipse(cx: float, cy: float, r: float, col: Color) -> void:
		var pts := PackedVector2Array()
		for i in 24:
			var a: float = TAU * float(i) / 24.0
			pts.append(Vector2(cx + cos(a) * r, cy + sin(a) * r * 0.42))
		draw_colored_polygon(pts, col)

	# Helper — draws a soft zig-zag line as scenery hint.
	func _draw_squiggles(x: float, y: float, w: float, col: Color) -> void:
		var steps := 5
		var step := w / steps
		var amp := step * 0.45
		var prev := Vector2(x, y)
		for i in range(1, steps + 1):
			var nx := x + step * i
			var ny := y + (amp if i % 2 == 1 else -amp)
			draw_line(prev, Vector2(nx, ny), col, 2.0)
			prev = Vector2(nx, ny)

	func _draw_clouds(w: float, h: float) -> void:
		var c := Color(ink.r, ink.g, ink.b, 0.15)
		draw_circle(Vector2(w * 0.85, h * 0.18), w * 0.04, c)
		draw_circle(Vector2(w * 0.90, h * 0.22), w * 0.05, c)
		draw_circle(Vector2(w * 0.12, h * 0.84), w * 0.04, c)


# Pill-shaped sound switch (off=grey, on=green) with a sliding knob that animates.
class ToggleSwitch extends Control:
	var on: bool = true : set = _set_on
	signal toggled(value: bool)
	var _track_on: Color = Color("3fb55c")
	var _track_off: Color = Color("c8c4be")
	var _knob: Color = Color("ffffff")
	# 0.0 = fully off, 1.0 = fully on. Tweened between the two for smooth slide.
	var _progress: float = 1.0
	var _tween: Tween = null

	func _ready() -> void:
		_progress = 1.0 if on else 0.0

	func _set_on(v: bool) -> void:
		if on == v:
			return
		on = v
		_animate_to(1.0 if v else 0.0)

	func _animate_to(target: float) -> void:
		if _tween and _tween.is_running():
			_tween.kill()
		_tween = create_tween()
		_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_tween.tween_method(_set_progress, _progress, target, 0.22)

	func _set_progress(v: float) -> void:
		_progress = v
		queue_redraw()

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		# Track color crossfades between off and on as the knob slides.
		var col: Color = _track_off.lerp(_track_on, _progress)
		var track_sb := StyleBoxFlat.new()
		track_sb.bg_color = col
		var rad: int = int(h * 0.5)
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
			track_sb.set(r, rad)
		track_sb.shadow_color = Color(0, 0, 0, 0.10)
		track_sb.shadow_size  = 2
		track_sb.shadow_offset = Vector2(0, 1)
		draw_style_box(track_sb, Rect2(0, 0, w, h))

		# Knob slides between the left- and right-rest positions via _progress.
		var pad: float = h * 0.14
		var knob_d: float = h - pad * 2.0
		var off_x: float = pad
		var on_x: float = w - pad - knob_d
		var kx: float = lerp(off_x, on_x, _progress)
		var knob_sb := StyleBoxFlat.new()
		knob_sb.bg_color = _knob
		var kr: int = int(knob_d * 0.5)
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
			knob_sb.set(r, kr)
		knob_sb.shadow_color  = Color(0, 0, 0, 0.22)
		knob_sb.shadow_size   = 4
		knob_sb.shadow_offset = Vector2(0, 2)
		draw_style_box(knob_sb, Rect2(kx, pad, knob_d, knob_d))

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			on = not on
			toggled.emit(on)


# ═════════════════════════════════════════════════════════════════════════════
# Lifecycle
# ═════════════════════════════════════════════════════════════════════════════

func _ready() -> void:
	# Merge any stored order with the full set so a saved order from a previous
	# version (4 entries) still works — missing IDs append to the bench.
	if not GameState.menu_spawn_order.is_empty():
		var saved: Array[int] = []
		for x in GameState.menu_spawn_order:
			if x >= 0 and x < MG_META.size() and x not in saved:
				saved.append(x)
		for i in MG_META.size():
			if i not in saved:
				saved.append(i)
		_order.assign(saved)
	_lives = GameState.starting_lives
	_difficulty = GameState.difficulty_preset
	_sound = GameState.sound_enabled
	_mode = GameState.game_mode
	_tutorials = GameState.show_tutorials
	_build_ui()


# ── UI construction ──────────────────────────────────────────────────────────

func _build_ui() -> void:
	# Background — fills the entire viewport so the cream color shows under the
	# scroll content even when the user is scrolled near the top/bottom.
	var bg := ColorRect.new()
	bg.color = Palette.BG_CREAM
	bg.size = Vector2(SCREEN_W, SCREEN_H)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	# ScrollContainer wraps the whole menu so content below the fold is reachable.
	# Sized to the design viewport (1080x1920); stretch_mode = canvas_items in
	# project.godot scales this to whatever the actual window is, so right-edge
	# clipping shouldn't happen as long as the content respects the inner width.
	var scroll := ScrollContainer.new()
	scroll.position = Vector2.ZERO
	scroll.size = Vector2(SCREEN_W, SCREEN_H)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# SHOW_NEVER hides the vertical scrollbar (which would otherwise eat ~16px
	# off the right edge and make the layout feel cut off). Touch-drag and
	# mouse-wheel scrolling still work.
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	add_child(scroll)
	_scroll_container = scroll

	var pad := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		pad.add_theme_constant_override(s, MARGIN)
	pad.custom_minimum_size = Vector2(SCREEN_W, 0)
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(pad)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", GAP)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_child(root)

	_build_header(root)
	_build_minigame_section(root)
	_build_settings_section(root)
	_build_start_button(root)
	_build_star_note(root)


func _make_card_style(radius: int = CARD_R, fill: Color = Color.WHITE) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	s.corner_radius_top_left    = radius
	s.corner_radius_top_right   = radius
	s.corner_radius_bottom_left = radius
	s.corner_radius_bottom_right = radius
	s.shadow_color  = Color(0, 0, 0, 0.06)
	s.shadow_size   = 10
	s.shadow_offset = Vector2(0, 4)
	return s


func _rounded_style(radius: int, fill: Color, border_col: Color = Color(0, 0, 0, 0), border: int = 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
		s.set(r, radius)
	if border > 0:
		for side in ["border_width_left", "border_width_top",
					 "border_width_right", "border_width_bottom"]:
			s.set(side, border)
		s.border_color = border_col
	return s


# Creates a PanelContainer card → MarginContainer → VBoxContainer and returns the VBox.
func _card_vbox(parent: Node, pad: int = 40, sep: int = 16) -> VBoxContainer:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _make_card_style())
	parent.add_child(card)
	var mc := MarginContainer.new()
	for side in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		mc.add_theme_constant_override(side, pad)
	card.add_child(mc)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", sep)
	mc.add_child(vbox)
	return vbox


# ── Header card ──────────────────────────────────────────────────────────────

func _build_header(parent: Node) -> void:
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(0, 176)
	card.add_theme_stylebox_override("panel", _make_card_style())
	parent.add_child(card)

	var mc := MarginContainer.new()
	mc.add_theme_constant_override("margin_left",   22)
	mc.add_theme_constant_override("margin_top",    16)
	mc.add_theme_constant_override("margin_right",  22)
	mc.add_theme_constant_override("margin_bottom", 16)
	card.add_child(mc)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 16)
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	mc.add_child(hbox)

	# ── Settings gear (icon + caption) ──
	var gear_vb := VBoxContainer.new()
	gear_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	gear_vb.add_theme_constant_override("separation", 2)
	hbox.add_child(gear_vb)

	var gear_card := PanelContainer.new()
	gear_card.add_theme_stylebox_override("panel",
			_rounded_style(16, Palette.BG_CREAM, Color(0, 0, 0, 0.05), 2))
	gear_vb.add_child(gear_card)
	var gear_mc := MarginContainer.new()
	gear_mc.add_theme_constant_override("margin_left",   14)
	gear_mc.add_theme_constant_override("margin_right",  14)
	gear_mc.add_theme_constant_override("margin_top",    10)
	gear_mc.add_theme_constant_override("margin_bottom", 4)
	gear_card.add_child(gear_mc)
	var gear_inner := VBoxContainer.new()
	gear_inner.alignment = BoxContainer.ALIGNMENT_CENTER
	gear_inner.add_theme_constant_override("separation", 0)
	gear_mc.add_child(gear_inner)

	var gear_lbl := Label.new()
	gear_lbl.text = "⚙"
	gear_lbl.add_theme_font_size_override("font_size", 44)
	gear_lbl.add_theme_color_override("font_color", Palette.TEXT_DARK)
	gear_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	gear_inner.add_child(gear_lbl)
	var gear_cap := Label.new()
	gear_cap.text = "SETTINGS"
	gear_cap.add_theme_font_size_override("font_size", 18)
	gear_cap.add_theme_color_override("font_color", Palette.TEXT_MUTED)
	gear_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	gear_inner.add_child(gear_cap)

	# Left spacer — balances the right spacer so avatar+hearts sit centred.
	var sp_l := Control.new()
	sp_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hbox.add_child(sp_l)

	# ── Pixel-art avatar ──
	var av: Control = PixelAvatarScene.new()
	av.custom_minimum_size = Vector2(108, 108)
	hbox.add_child(av)

	# ── Hearts (dynamic — count matches _lives) ──
	_hearts_hb = HBoxContainer.new()
	_hearts_hb.add_theme_constant_override("separation", 8)
	_hearts_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_child(_hearts_hb)
	_refresh_header_hearts()

	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hbox.add_child(sp)

	# ── Best score card ──
	var sc_card := PanelContainer.new()
	sc_card.add_theme_stylebox_override("panel",
			_rounded_style(16, Color.WHITE, Color(0, 0, 0, 0.08), 2))
	sc_card.custom_minimum_size = Vector2(176, 0)
	hbox.add_child(sc_card)
	var sc_mc := MarginContainer.new()
	sc_mc.add_theme_constant_override("margin_left",   14)
	sc_mc.add_theme_constant_override("margin_right",  14)
	sc_mc.add_theme_constant_override("margin_top",    10)
	sc_mc.add_theme_constant_override("margin_bottom", 10)
	sc_card.add_child(sc_mc)
	var sc_vb := VBoxContainer.new()
	sc_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	sc_vb.add_theme_constant_override("separation", 2)
	sc_mc.add_child(sc_vb)

	var sc_cap := Label.new()
	sc_cap.text = "BEST SCORE"
	sc_cap.add_theme_color_override("font_color", Palette.TEXT_MUTED)
	sc_cap.add_theme_font_size_override("font_size", 18)
	sc_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sc_vb.add_child(sc_cap)

	_best_label = Label.new()
	_best_label.text = str(GameState.best_score)
	_best_label.add_theme_color_override("font_color", Palette.TEXT_DARK)
	_best_label.add_theme_font_size_override("font_size", 44)
	_best_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sc_vb.add_child(_best_label)


func _refresh_header_hearts() -> void:
	if not is_instance_valid(_hearts_hb):
		return
	for c in _hearts_hb.get_children():
		c.queue_free()
	for i in _lives:
		var heart := PixelHeart.new()
		heart.custom_minimum_size = Vector2(44, 44)
		_hearts_hb.add_child(heart)


# ── Minigame order card ──────────────────────────────────────────────────────

func _build_minigame_section(parent: Node) -> void:
	var vbox := _card_vbox(parent, 40, 10)

	var title := Label.new()
	title.text = "1.  YOUR 4 MINIGAMES"
	title.add_theme_color_override("font_color", Palette.TEXT_DARK)
	title.add_theme_font_size_override("font_size", 38)
	vbox.add_child(title)

	var sub := Label.new()
	sub.text = "DRAG ROWS TO REORDER · TAP CHANGE GAMES TO PICK"
	sub.add_theme_color_override("font_color", Palette.TEXT_MUTED)
	sub.add_theme_font_size_override("font_size", 20)
	vbox.add_child(sub)

	var pad := Control.new()
	pad.custom_minimum_size = Vector2(0, 6)
	vbox.add_child(pad)

	_rows_vbox = VBoxContainer.new()
	_rows_vbox.add_theme_constant_override("separation", int(ROW_GAP))
	vbox.add_child(_rows_vbox)
	_rebuild_rows()

	var bp := Control.new()
	bp.custom_minimum_size = Vector2(0, 6)
	vbox.add_child(bp)

	var change_btn := _make_change_games_button()
	vbox.add_child(change_btn)


func _make_change_games_button() -> Button:
	var btn := Button.new()
	btn.text = "CHANGE GAMES"
	btn.custom_minimum_size = Vector2(0, 74)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 30)
	btn.add_theme_color_override("font_color", Palette.TEXT_DARK)
	var mk := func(fill: Color) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
			s.set(r, 14)
		s.content_margin_top    = 10
		s.content_margin_bottom = 10
		s.border_color = Color(0, 0, 0, 0.08)
		for side in ["border_width_left", "border_width_top",
					 "border_width_right", "border_width_bottom"]:
			s.set(side, 2)
		return s
	btn.add_theme_stylebox_override("normal",  mk.call(Palette.BG_CREAM))
	btn.add_theme_stylebox_override("hover",   mk.call(Color("ece7df")))
	btn.add_theme_stylebox_override("pressed", mk.call(Color("e0dbd2")))
	btn.pressed.connect(_open_picker_modal)
	return btn


func _make_row(slot_num: int, mg: Dictionary, draggable: bool = false) -> PanelContainer:
	var colors := [Palette.QUAD_PINK, Palette.QUAD_BLUE, Palette.QUAD_GREEN, Palette.QUAD_ORANGE]
	var inks   := [Palette.INK_PINK,  Palette.INK_BLUE,  Palette.INK_GREEN,  Palette.INK_ORANGE]
	var bg_color: Color = colors[mg.ci]
	var ink: Color      = inks[mg.ci]

	var row := PanelContainer.new()
	row.custom_minimum_size = Vector2(0, ROW_H)
	row.add_theme_stylebox_override("panel",
			_rounded_style(ROW_R, bg_color, Color(ink.r, ink.g, ink.b, 0.12), 1))

	var mc := MarginContainer.new()
	mc.add_theme_constant_override("margin_left",   14)
	mc.add_theme_constant_override("margin_right",  14)
	mc.add_theme_constant_override("margin_top",    10)
	mc.add_theme_constant_override("margin_bottom", 10)
	row.add_child(mc)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 14)
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	mc.add_child(hbox)

	# Number badge — soft tinted square showing slot order.
	var num_card := PanelContainer.new()
	num_card.add_theme_stylebox_override("panel",
			_rounded_style(10, Color(1, 1, 1, 0.55)))
	num_card.custom_minimum_size = Vector2(52, 52)
	hbox.add_child(num_card)
	var num_lbl := Label.new()
	num_lbl.text = str(slot_num)
	num_lbl.add_theme_color_override("font_color", ink)
	num_lbl.add_theme_font_size_override("font_size", 34)
	num_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	num_lbl.vertical_alignment   = VERTICAL_ALIGNMENT_CENTER
	num_card.add_child(num_lbl)

	# Pixel-art icon
	var icon := MgIcon.new()
	icon.mg_id = mg.id
	icon.ink = ink
	icon.ink_soft = Color(ink.r, ink.g, ink.b, 0.35)
	icon.custom_minimum_size = Vector2(76, 64)
	hbox.add_child(icon)

	# Game name
	var name_lbl := Label.new()
	name_lbl.text = mg.name
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.add_theme_color_override("font_color", ink)
	name_lbl.add_theme_font_size_override("font_size", 36)
	hbox.add_child(name_lbl)

	# HIGH / LOW intensity badge — slot drives intensity (1/3 = HIGH, 2/4 = LOW).
	var badge_card := PanelContainer.new()
	badge_card.add_theme_stylebox_override("panel",
			_rounded_style(12, Color(1, 1, 1, 0.55)))
	hbox.add_child(badge_card)
	var badge_mc := MarginContainer.new()
	badge_mc.add_theme_constant_override("margin_left",  14)
	badge_mc.add_theme_constant_override("margin_right", 14)
	badge_mc.add_theme_constant_override("margin_top",   6)
	badge_mc.add_theme_constant_override("margin_bottom", 6)
	badge_card.add_child(badge_mc)
	var badge_lbl := Label.new()
	badge_lbl.text = SLOT_INTENSITY[(slot_num - 1) % SLOT_INTENSITY.size()]
	badge_lbl.add_theme_color_override("font_color", ink)
	badge_lbl.add_theme_font_size_override("font_size", 22)
	badge_mc.add_child(badge_lbl)

	# Drag handle — six-dot grip. The handle eats touch presses so the parent
	# ScrollContainer doesn't start scrolling on it; once pressed, we capture
	# motion in _input and swap rows.
	if draggable:
		var handle := DotsHandle.new()
		handle.ink = Color(ink.r, ink.g, ink.b, 0.45)
		handle.custom_minimum_size = Vector2(48, 64)
		handle.mouse_filter = Control.MOUSE_FILTER_STOP
		var slot_index: int = slot_num - 1
		# Explicit Callable() avoids a parser quirk where .bind() chained on a
		# forward-referenced method fails name resolution.
		handle.gui_input.connect(Callable(self, "_on_main_handle_input").bind(slot_index))
		hbox.add_child(handle)

	return row


func _rebuild_rows() -> void:
	# Main-menu list: shows the 4 active games with a drag handle per row so the
	# player can drag to reorder. Picking *which* 4 games are active happens in
	# the picker modal.
	for child in _rows_vbox.get_children():
		child.queue_free()
	_row_nodes.clear()
	var visible_count: int = min(NUM_ACTIVE_SLOTS, _order.size())
	for i in visible_count:
		var row := _make_row(i + 1, MG_META[_order[i]], true)
		_rows_vbox.add_child(row)
		_row_nodes.append(row)


# ── Settings section ─────────────────────────────────────────────────────────

func _build_settings_section(parent: Node) -> void:
	var vbox := _card_vbox(parent, 40, 0)

	var title := Label.new()
	title.text = "2.  GAME SETTINGS"
	title.add_theme_color_override("font_color", Palette.TEXT_DARK)
	title.add_theme_font_size_override("font_size", 38)
	vbox.add_child(title)

	var pad := Control.new()
	pad.custom_minimum_size = Vector2(0, 10)
	vbox.add_child(pad)

	_build_mode_row(vbox)
	_add_gap(vbox)
	_build_lives_row(vbox)
	_add_gap(vbox)
	_build_difficulty_row(vbox)
	_add_gap(vbox)
	_build_sound_row(vbox)
	_add_gap(vbox)
	_build_tutorials_row(vbox)


func _add_gap(parent: Node) -> void:
	var pad := Control.new()
	pad.custom_minimum_size = Vector2(0, 14)
	parent.add_child(pad)


# Returns the HBoxContainer so caller can append the widget on the right.
# Icon control is rendered inside a rounded coloured tile.
func _setting_row(parent: Node, icon_ctrl: Control, tile_color: Color,
		lbl: String, desc: String) -> HBoxContainer:
	var hbox := HBoxContainer.new()
	hbox.custom_minimum_size = Vector2(0, 86)
	hbox.add_theme_constant_override("separation", 16)
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	parent.add_child(hbox)

	var ic_card := PanelContainer.new()
	ic_card.add_theme_stylebox_override("panel", _rounded_style(14, tile_color))
	ic_card.custom_minimum_size = Vector2(66, 66)
	hbox.add_child(ic_card)
	var ic_mc := MarginContainer.new()
	for side in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		ic_mc.add_theme_constant_override(side, 10)
	ic_card.add_child(ic_mc)
	icon_ctrl.custom_minimum_size = Vector2(46, 46)
	ic_mc.add_child(icon_ctrl)

	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	tv.add_theme_constant_override("separation", 2)
	hbox.add_child(tv)
	var tl := Label.new()
	tl.text = lbl
	tl.add_theme_color_override("font_color", Palette.TEXT_DARK)
	tl.add_theme_font_size_override("font_size", 30)
	tv.add_child(tl)
	var dl := Label.new()
	dl.text = desc
	dl.add_theme_color_override("font_color", Palette.TEXT_MUTED)
	dl.add_theme_font_size_override("font_size", 20)
	dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tv.add_child(dl)

	return hbox


func _build_lives_row(parent: Node) -> void:
	var heart_icon := PixelHeart.new()
	heart_icon.fill = Color.WHITE
	var hbox := _setting_row(parent, heart_icon, Palette.CORAL,
			"LIVES", "How many lives you have")

	var stepper := HBoxContainer.new()
	stepper.add_theme_constant_override("separation", 0)
	stepper.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_child(stepper)

	stepper.add_child(_make_stepper_button("−", true, false, _on_lives_minus))

	var mid_card := PanelContainer.new()
	var mid_s := StyleBoxFlat.new()
	mid_s.bg_color = Color.WHITE
	mid_s.border_width_top = 2 ; mid_s.border_width_bottom = 2
	mid_s.border_color = Color(0.82, 0.80, 0.76, 1)
	mid_card.add_theme_stylebox_override("panel", mid_s)
	mid_card.custom_minimum_size = Vector2(70, 60)
	stepper.add_child(mid_card)
	_lives_val = Label.new()
	_lives_val.text = str(_lives)
	_lives_val.add_theme_color_override("font_color", Palette.TEXT_DARK)
	_lives_val.add_theme_font_size_override("font_size", 34)
	_lives_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lives_val.vertical_alignment   = VERTICAL_ALIGNMENT_CENTER
	mid_card.add_child(_lives_val)

	stepper.add_child(_make_stepper_button("+", false, true, _on_lives_plus))


func _make_stepper_button(label: String, left_round: bool, right_round: bool,
		cb: Callable) -> Button:
	var s := StyleBoxFlat.new()
	s.bg_color = Palette.BG_CREAM
	if left_round:
		s.corner_radius_top_left = 14 ; s.corner_radius_bottom_left = 14
	if right_round:
		s.corner_radius_top_right = 14 ; s.corner_radius_bottom_right = 14
	for side in ["border_width_left", "border_width_top",
				 "border_width_right", "border_width_bottom"]:
		s.set(side, 2)
	s.border_color = Color(0.82, 0.80, 0.76, 1)

	var btn := Button.new()
	btn.text = label
	btn.custom_minimum_size = Vector2(60, 60)
	btn.focus_mode = Control.FOCUS_NONE
	for st in ["normal", "hover", "pressed"]:
		btn.add_theme_stylebox_override(st, s)
	btn.add_theme_font_size_override("font_size", 34)
	btn.add_theme_color_override("font_color", Palette.TEXT_DARK)
	btn.pressed.connect(cb)
	return btn


func _build_difficulty_row(parent: Node) -> void:
	var bar_icon := BarChartIcon.new()
	bar_icon.ink = Color("4a6db0")
	var hbox := _setting_row(parent, bar_icon, Color("e6ecf6"),
			"DIFFICULTY", "Affects speed and intensity")

	# Segmented control: EASY | NORMAL | HARD — tap directly to select.
	var seg := HBoxContainer.new()
	seg.add_theme_constant_override("separation", 8)
	hbox.add_child(seg)
	_diff_chips.clear()
	for i in 3:
		var chip := Button.new()
		chip.text = DIFF_LABELS[i]
		chip.custom_minimum_size = Vector2(96, 58)
		chip.focus_mode = Control.FOCUS_NONE
		chip.add_theme_font_size_override("font_size", 22)
		chip.pressed.connect(_on_diff_chip.bind(i))
		seg.add_child(chip)
		_diff_chips.append(chip)
	_refresh_diff_chips()


func _refresh_diff_chips() -> void:
	var active_fill := Color("4a6db0")
	var active_text := Color.WHITE
	var idle_fill := Color.WHITE
	var idle_border := Color(0.82, 0.80, 0.76, 1)
	var idle_text := Palette.TEXT_DARK
	for i in _diff_chips.size():
		var chip: Button = _diff_chips[i]
		var sb: StyleBoxFlat
		if i == _difficulty:
			sb = _rounded_style(14, active_fill)
			chip.add_theme_color_override("font_color", active_text)
		else:
			sb = _rounded_style(14, idle_fill, idle_border, 2)
			chip.add_theme_color_override("font_color", idle_text)
		for st in ["normal", "hover", "pressed"]:
			chip.add_theme_stylebox_override(st, sb)


func _build_sound_row(parent: Node) -> void:
	var spk := SpeakerIcon.new()
	spk.ink = Color.WHITE
	var hbox := _setting_row(parent, spk, Color("3fb55c"),
			"SOUND", "Music and sound effects")
	_sound_switch = ToggleSwitch.new()
	_sound_switch.on = _sound
	_sound_switch.custom_minimum_size = Vector2(176, 76)
	_sound_switch.toggled.connect(_on_sound_toggle)
	hbox.add_child(_sound_switch)


func _build_mode_row(parent: Node) -> void:
	var grid := GridIcon.new()
	grid.ink = Color.WHITE
	var hbox := _setting_row(parent, grid, Color("a05cc8"),
			"MODE", "Classic drips minigames in. Chaos starts with all 4")

	# Segmented control: CLASSIC | CHAOS
	var seg := HBoxContainer.new()
	seg.add_theme_constant_override("separation", 8)
	hbox.add_child(seg)
	_mode_chips.clear()
	for i in MODE_LABELS.size():
		var chip := Button.new()
		chip.text = MODE_LABELS[i]
		chip.custom_minimum_size = Vector2(120, 58)
		chip.focus_mode = Control.FOCUS_NONE
		chip.add_theme_font_size_override("font_size", 22)
		chip.pressed.connect(_on_mode_chip.bind(i))
		seg.add_child(chip)
		_mode_chips.append(chip)
	_refresh_mode_chips()


func _refresh_mode_chips() -> void:
	var active_fill := Color("a05cc8")
	var active_text := Color.WHITE
	var idle_fill := Color.WHITE
	var idle_border := Color(0.82, 0.80, 0.76, 1)
	var idle_text := Palette.TEXT_DARK
	for i in _mode_chips.size():
		var chip: Button = _mode_chips[i]
		var sb: StyleBoxFlat
		if i == _mode:
			sb = _rounded_style(14, active_fill)
			chip.add_theme_color_override("font_color", active_text)
		else:
			sb = _rounded_style(14, idle_fill, idle_border, 2)
			chip.add_theme_color_override("font_color", idle_text)
		for st in ["normal", "hover", "pressed"]:
			chip.add_theme_stylebox_override(st, sb)


func _build_tutorials_row(parent: Node) -> void:
	# "?" glyph in a tile — matches the unicode-icon vibe of the gear / play button.
	var q := Label.new()
	q.text = "?"
	q.add_theme_color_override("font_color", Color.WHITE)
	q.add_theme_font_size_override("font_size", 44)
	q.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	q.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var hbox := _setting_row(parent, q, Color("e08a3c"),
			"TUTORIALS", "Show how-to-play card on each new minigame")
	_tutorials_switch = ToggleSwitch.new()
	_tutorials_switch.on = _tutorials
	_tutorials_switch.custom_minimum_size = Vector2(176, 76)
	_tutorials_switch.toggled.connect(_on_tutorials_toggle)
	hbox.add_child(_tutorials_switch)


# ── Start button & footer ────────────────────────────────────────────────────

func _build_start_button(parent: Node) -> void:
	# Outer card wraps button so we can show a darker bottom edge.
	var btn := Button.new()
	btn.text = "▶   START GAME"
	btn.custom_minimum_size = Vector2(0, 112)
	btn.focus_mode = Control.FOCUS_NONE

	var mk := func(fill: Color, shadow: bool) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
			s.set(r, CARD_R)
		s.content_margin_top    = 14
		s.content_margin_bottom = 14
		# Inner darker "lip" along the bottom for that pixel-button look.
		s.border_color = Color(0.20, 0.36, 0.14, 1)
		s.border_width_bottom = 6
		if shadow:
			s.shadow_color  = Color(0.17, 0.34, 0.11, 0.40)
			s.shadow_size   = 5
			s.shadow_offset = Vector2(0, 5)
		return s

	btn.add_theme_stylebox_override("normal",  mk.call(Color("5aa84a"), true))
	btn.add_theme_stylebox_override("hover",   mk.call(Color("4f9942"), false))
	btn.add_theme_stylebox_override("pressed", mk.call(Color("3f8235"), false))
	btn.add_theme_font_size_override("font_size", 48)
	btn.add_theme_color_override("font_color", Color("1d3a14"))
	btn.pressed.connect(_on_start_press)
	parent.add_child(btn)


func _build_star_note(parent: Node) -> void:
	var lbl := Label.new()
	lbl.text = "★  COMPLETE ALL 4 MINIGAMES TO EARN MORE SCORE!"
	lbl.add_theme_color_override("font_color", Palette.TEXT_MUTED)
	lbl.add_theme_font_size_override("font_size", 20)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(lbl)


# ── Drag-to-reorder ───────────────────────────────────────────────────────────

# ── Picker modal ─────────────────────────────────────────────────────────────
# Tap each game to add/remove it from the active 4. The modal does NOT order —
# ordering is done on the main menu via ▲/▼ on the row cards. Confirm with the
# bottom button (enabled only when exactly 4 are selected).

# Local to a single picker session — the IDs the player is selecting, in tap
# order. Committed to _order on Confirm; discarded on Cancel.
var _picker_selected: Array[int] = []
var _picker_done_btn: Button = null
var _picker_count_label: Label = null

func _open_picker_modal() -> void:
	if is_instance_valid(_modal_root):
		return
	AudioManager.play_sfx("tap")

	# Seed selection with the current active 4 so the player sees what's already
	# in play and can deselect to swap.
	_picker_selected.clear()
	for i in min(NUM_ACTIVE_SLOTS, _order.size()):
		_picker_selected.append(_order[i])

	# Modal root is a Control sized to the design viewport — anchors don't apply
	# under a Node2D parent, so we set position/size directly.
	var dim := Control.new()
	dim.position = Vector2.ZERO
	dim.size = Vector2(SCREEN_W, SCREEN_H)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.z_index = 100
	add_child(dim)
	_modal_root = dim

	# Translucent backdrop — tapping it cancels (no changes saved).
	var backdrop := ColorRect.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0, 0, 0, 0.45)
	dim.add_child(backdrop)
	backdrop.gui_input.connect(func(ev: InputEvent) -> void:
		if (ev is InputEventScreenTouch and ev.pressed) \
				or (ev is InputEventMouseButton and ev.pressed):
			_cancel_picker_modal()
	)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left   = MARGIN
	scroll.offset_right  = -MARGIN
	scroll.offset_top    = MARGIN + 32
	scroll.offset_bottom = -(MARGIN + 32)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode   = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	dim.add_child(scroll)

	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _make_card_style())
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(card)

	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		mc.add_theme_constant_override(s, 28)
	card.add_child(mc)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	mc.add_child(vbox)

	var title := Label.new()
	title.text = "PICK YOUR 4 GAMES"
	title.add_theme_color_override("font_color", Palette.TEXT_DARK)
	title.add_theme_font_size_override("font_size", 38)
	vbox.add_child(title)

	_picker_count_label = Label.new()
	_picker_count_label.add_theme_color_override("font_color", Palette.TEXT_MUTED)
	_picker_count_label.add_theme_font_size_override("font_size", 20)
	vbox.add_child(_picker_count_label)

	var pad := Control.new()
	pad.custom_minimum_size = Vector2(0, 6)
	vbox.add_child(pad)

	# Grid of square tiles — far more scalable than one-per-row when the roster
	# grows. Three columns fits 6 games into a tidy 2×3 block on the 1080-wide
	# viewport; adjust if MG_META grows past 9.
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 14)
	vbox.add_child(grid)
	_modal_grid = grid
	_rebuild_modal_tiles()

	var bp := Control.new()
	bp.custom_minimum_size = Vector2(0, 10)
	vbox.add_child(bp)

	_picker_done_btn = _make_picker_confirm_button()
	vbox.add_child(_picker_done_btn)
	_refresh_picker_done_state()


func _rebuild_modal_tiles() -> void:
	if not is_instance_valid(_modal_grid):
		return
	for child in _modal_grid.get_children():
		child.queue_free()
	_modal_tile_nodes.clear()
	# Canonical MG_META order so the layout doesn't reshuffle as the player taps.
	# Selection state shows via the corner badge (tap-order # if selected, "+" if not).
	for meta in MG_META:
		var tile := _make_picker_tile(meta)
		_modal_grid.add_child(tile)
		_modal_tile_nodes.append(tile)
	_refresh_picker_done_state()


# Square tile — icon + name, with a corner badge showing selection state.
# Whole tile is tappable.
func _make_picker_tile(mg: Dictionary) -> PanelContainer:
	var colors := [Palette.QUAD_PINK, Palette.QUAD_BLUE, Palette.QUAD_GREEN, Palette.QUAD_ORANGE]
	var inks   := [Palette.INK_PINK,  Palette.INK_BLUE,  Palette.INK_GREEN,  Palette.INK_ORANGE]
	var bg_color: Color = colors[mg.ci]
	var ink: Color      = inks[mg.ci]

	var selected_idx: int = _picker_selected.find(mg.id)
	var is_selected: bool = selected_idx >= 0

	# Unselected tiles dim so the active set pops.
	if not is_selected:
		bg_color = Color(
			lerp(bg_color.r, 0.92, 0.55),
			lerp(bg_color.g, 0.92, 0.55),
			lerp(bg_color.b, 0.92, 0.55),
			1.0
		)

	var tile := PanelContainer.new()
	tile.custom_minimum_size = Vector2(0, 200)
	tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var border_col: Color = ink if is_selected else Color(ink.r, ink.g, ink.b, 0.12)
	var border_w: int = 4 if is_selected else 1
	tile.add_theme_stylebox_override("panel",
			_rounded_style(ROW_R, bg_color, border_col, border_w))
	if not is_selected:
		tile.modulate.a = 0.72

	# Full-tile tap target.
	var hit_btn := Button.new()
	hit_btn.flat = true
	hit_btn.focus_mode = Control.FOCUS_NONE
	hit_btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for st in ["normal", "hover", "pressed", "focus"]:
		hit_btn.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	hit_btn.pressed.connect(_on_picker_row_tapped.bind(mg.id))
	tile.add_child(hit_btn)

	var mc := MarginContainer.new()
	mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 12)
	tile.add_child(mc)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 4)
	mc.add_child(vb)

	# Top-right selection badge — tap-order # when selected, "+" otherwise.
	var badge_row := HBoxContainer.new()
	badge_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge_row.alignment = BoxContainer.ALIGNMENT_END
	vb.add_child(badge_row)
	var badge_card := PanelContainer.new()
	badge_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge_card.add_theme_stylebox_override("panel",
			_rounded_style(10, Color(1, 1, 1, 0.7)))
	badge_card.custom_minimum_size = Vector2(40, 40)
	badge_row.add_child(badge_card)
	var badge_lbl := Label.new()
	badge_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge_lbl.text = str(selected_idx + 1) if is_selected else "+"
	badge_lbl.add_theme_color_override("font_color", ink)
	badge_lbl.add_theme_font_size_override("font_size", 26)
	badge_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge_lbl.vertical_alignment   = VERTICAL_ALIGNMENT_CENTER
	badge_card.add_child(badge_lbl)

	# Icon area — expands so the icon visually anchors the tile.
	var icon_wrap := CenterContainer.new()
	icon_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(icon_wrap)
	var icon := MgIcon.new()
	icon.mg_id = mg.id
	icon.ink = ink
	icon.ink_soft = Color(ink.r, ink.g, ink.b, 0.35)
	icon.custom_minimum_size = Vector2(100, 82)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_wrap.add_child(icon)

	# Name underneath.
	var name_lbl := Label.new()
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_lbl.text = mg.name
	name_lbl.add_theme_color_override("font_color", ink)
	name_lbl.add_theme_font_size_override("font_size", 26)
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(name_lbl)

	return tile


func _on_picker_row_tapped(mg_id: int) -> void:
	AudioManager.play_sfx("tap")
	var idx: int = _picker_selected.find(mg_id)
	if idx >= 0:
		_picker_selected.remove_at(idx)
	elif _picker_selected.size() < NUM_ACTIVE_SLOTS:
		_picker_selected.append(mg_id)
	# else: 4 already selected — ignore so the player has to deselect first.
	_rebuild_modal_tiles()


func _refresh_picker_done_state() -> void:
	if is_instance_valid(_picker_count_label):
		var remaining: int = NUM_ACTIVE_SLOTS - _picker_selected.size()
		if remaining > 0:
			_picker_count_label.text = "SELECT %d MORE" % remaining
		elif remaining < 0:
			_picker_count_label.text = "DESELECT %d" % -remaining
		else:
			_picker_count_label.text = "READY — TAP CONFIRM"
	if is_instance_valid(_picker_done_btn):
		var ok: bool = _picker_selected.size() == NUM_ACTIVE_SLOTS
		_picker_done_btn.disabled = not ok
		_picker_done_btn.modulate.a = 1.0 if ok else 0.45


func _make_picker_confirm_button() -> Button:
	var btn := Button.new()
	btn.text = "CONFIRM"
	btn.custom_minimum_size = Vector2(0, 92)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 36)
	btn.add_theme_color_override("font_color", Color("1d3a14"))
	var mk := func(fill: Color) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
			s.set(r, CARD_R)
		s.content_margin_top    = 12
		s.content_margin_bottom = 12
		s.border_color = Color(0.20, 0.36, 0.14, 1)
		s.border_width_bottom = 5
		return s
	btn.add_theme_stylebox_override("normal",  mk.call(Color("5aa84a")))
	btn.add_theme_stylebox_override("hover",   mk.call(Color("4f9942")))
	btn.add_theme_stylebox_override("pressed", mk.call(Color("3f8235")))
	btn.add_theme_stylebox_override("disabled", mk.call(Color("9aa896")))
	btn.pressed.connect(_confirm_picker_modal)
	return btn


# Commit the selection to _order. Selected IDs become the first 4 (in tap
# order — the player can rearrange via drag on the main menu). Unselected IDs
# get pushed to positions 5+ in canonical order, so re-opening the picker
# always feels stable.
func _confirm_picker_modal() -> void:
	if _picker_selected.size() != NUM_ACTIVE_SLOTS:
		return
	var new_order: Array[int] = []
	for id in _picker_selected:
		new_order.append(id)
	for i in MG_META.size():
		if i not in new_order:
			new_order.append(i)
	_order = new_order
	_close_picker_modal()


func _cancel_picker_modal() -> void:
	_close_picker_modal()


func _close_picker_modal() -> void:
	if not is_instance_valid(_modal_root):
		return
	AudioManager.play_sfx("tap")
	_modal_root.queue_free()
	_modal_root = null
	_modal_grid = null
	_modal_tile_nodes.clear()
	_picker_done_btn = null
	_picker_count_label = null
	_picker_selected.clear()
	# Refresh the main-menu rows since order may have changed.
	_rebuild_rows()


# ── Main-menu drag-to-reorder ─────────────────────────────────────────────────
# DotsHandle on each active row fires this on press. Once dragging starts we
# temporarily disable the ScrollContainer so the page doesn't scroll under the
# finger, and we use _input to track motion across the whole viewport.

func _on_main_handle_input(event: InputEvent, slot_index: int) -> void:
	if (event is InputEventScreenTouch or event is InputEventMouseButton) and event.pressed:
		_start_main_drag(slot_index)
		get_viewport().set_input_as_handled()


func _start_main_drag(slot_index: int) -> void:
	_main_drag_active = true
	_main_drag_slot = slot_index
	if is_instance_valid(_scroll_container):
		_scroll_container.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	if slot_index >= 0 and slot_index < _row_nodes.size():
		_row_nodes[slot_index].modulate.a = 0.7


func _input(event: InputEvent) -> void:
	if not _main_drag_active:
		return
	if event is InputEventMouseMotion or event is InputEventScreenDrag:
		_update_main_drag(event.position.y)
	elif (event is InputEventMouseButton and not event.pressed) or \
			(event is InputEventScreenTouch and not event.pressed):
		_end_main_drag()


func _update_main_drag(global_y: float) -> void:
	if not is_instance_valid(_rows_vbox):
		return
	var top := _rows_vbox.get_global_rect().position.y
	var target := int((global_y - top) / (ROW_H + ROW_GAP))
	var visible_count: int = min(NUM_ACTIVE_SLOTS, _order.size())
	target = clamp(target, 0, visible_count - 1)
	if target == _main_drag_slot:
		return
	var tmp := _order[_main_drag_slot]
	_order[_main_drag_slot] = _order[target]
	_order[target] = tmp
	_main_drag_slot = target
	_rebuild_rows()
	if _main_drag_slot < _row_nodes.size():
		_row_nodes[_main_drag_slot].modulate.a = 0.7


func _end_main_drag() -> void:
	if not _main_drag_active:
		return
	_main_drag_active = false
	if is_instance_valid(_scroll_container):
		_scroll_container.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	if _main_drag_slot >= 0 and _main_drag_slot < _row_nodes.size():
		_row_nodes[_main_drag_slot].modulate.a = 1.0
	_main_drag_slot = -1


# ── Settings callbacks ────────────────────────────────────────────────────────

func _on_lives_plus() -> void:
	AudioManager.play_sfx("tap")
	_lives = min(_lives + 1, MAX_LIVES)
	_lives_val.text = str(_lives)
	_refresh_header_hearts()


func _on_lives_minus() -> void:
	AudioManager.play_sfx("tap")
	_lives = max(_lives - 1, 1)
	_lives_val.text = str(_lives)
	_refresh_header_hearts()


func _on_diff_chip(idx: int) -> void:
	AudioManager.play_sfx("tap")
	_difficulty = idx
	_refresh_diff_chips()


func _on_sound_toggle(value: bool) -> void:
	_sound = value
	GameState.sound_enabled = value
	# Apply mute first, THEN attempt the click — turning OFF naturally goes silent,
	# turning ON unmutes in time for the click to be audible.
	AudioManager.set_muted(not value)
	AudioManager.play_sfx("tap")


func _on_mode_chip(idx: int) -> void:
	AudioManager.play_sfx("tap")
	_mode = idx
	_refresh_mode_chips()


func _on_tutorials_toggle(value: bool) -> void:
	AudioManager.play_sfx("tap")
	_tutorials = value


func _on_start_press() -> void:
	AudioManager.play_sfx("tap")
	GameState.starting_lives   = _lives
	GameState.difficulty_preset = _difficulty
	GameState.sound_enabled    = _sound
	GameState.game_mode        = _mode
	GameState.show_tutorials   = _tutorials
	GameState.menu_spawn_order.assign(_order)
	get_tree().change_scene_to_file(MAIN_SCENE)

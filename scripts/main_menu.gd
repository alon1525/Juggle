extends Node2D
# ─────────────────────────────────────────────────────────────────────────────
# Cozy Arcade main menu — tabbed shell (Play / Board / Me).
#
# Play tab (the centerpiece): wordmark + gear + BEST chip on top, "Today's
# lineup" 2×2 grid of tappable game tiles, three ConfigDropdowns for mode /
# difficulty / lives, big candy START button at the bottom. Tap a lineup tile
# to open a bottom SlotSheet for swapping the game in that slot. Tap the gear
# for an OptionsSheet (sound + tutorials).
#
# Board / Me tabs: thin landing surfaces that defer to the existing overlay
# scripts (leaderboard_overlay.gd, sign_in_sheet.gd) so the data layer stays
# unchanged while the menu chrome adopts the cozy design.
# ─────────────────────────────────────────────────────────────────────────────

const LeaderboardOverlayScene = preload("res://scripts/leaderboard_overlay.gd")
const SignInSheetScene = preload("res://scripts/sign_in_sheet.gd")
const MAIN_SCENE := "res://scenes/main.tscn"

const SCREEN_W := 1080.0
const SCREEN_H := 1920.0
const SAFE_PAD := 36.0
const TAB_BAR_H := 212.0  # floating dock: 168px bar + breathing room

# Index matches main.gd _all_scenes. `quad` selects the cozy palette tint.
const MG_META := [
	{id = 0, name = "BALANCE", quad = "coral"},
	{id = 1, name = "DODGE",   quad = "amber"},
	{id = 2, name = "CATCH",   quad = "rose"},
	{id = 3, name = "TAP",     quad = "mint"},
	{id = 4, name = "WHACK",   quad = "rose"},
	{id = 5, name = "MEMORY",  quad = "mint"},
	{id = 6, name = "SPIN",    quad = "amber"},
	{id = 7, name = "ODD ONE", quad = "coral"},
	{id = 8, name = "BALLOON", quad = "rose"},
]
const NUM_ACTIVE_SLOTS := 4
const SLOT_INTENSITY: Array[String] = ["HIGH", "LOW", "HIGH", "LOW"]
const DIFF_LABELS: Array[String] = ["EASY", "NORMAL", "HARD"]
const MODE_LABELS: Array[String] = ["CLASSIC", "CHAOS"]
const MAX_LIVES := 5

# Persisted state (mirrored to GameState on START).
var _order: Array[int] = [0, 1, 2, 3, 4, 5, 6, 7, 8]
var _lives := 3
var _difficulty := 1
var _sound := true
var _mode := 0
var _tutorials := true

# Tab + UI references.
var _tab: String = "play"
var _bg_layer: Node = null
var _content_holder: Control = null
var _tab_bar: Control = null
var _active_sheet: Control = null  # currently-open bottom sheet (if any)
var _sheet_body: VBoxContainer = null  # the sheet's body container
var _sheet_builder: Callable = Callable()  # rebuilds the body in place

# Board tab live refs — fetch results land here. Generation guards against
# stale callbacks from a previous (mode, diff) tap.
var _board_rows: VBoxContainer = null
var _board_status: Label = null
var _board_podium: Control = null
var _board_gen: int = 0

# Me tab live refs + auth-state tracker for targeted identity updates.
var _me_name_lbl: Label = null
var _last_signed_in: bool = false


# ═════════════════════════════════════════════════════════════════════════════
# Cozy primitives — inner classes, all procedural so the menu can be rebuilt
# without leaning on .tscn files.
# ═════════════════════════════════════════════════════════════════════════════

# Candy gradient button — solid mid-fill + bottom edge "lip" + inner gloss.
# When pressed, the body slides down onto the lip (the press-down feel).
class CandyButton extends Button:
	var top_color: Color = Color("ff9a5e")
	var bot_color: Color = Color("ff6f3c")
	var edge_color: Color = Color("d8531f")
	var radius: float = 32.0
	var edge_h: float = 14.0
	var press_off: float = 7.0
	var label_text: String = ""
	var label_size: int = 44
	# When true, a bright band sweeps across the button every ~2.5s — the
	# classic mobile-game CTA shine.
	var shine: bool = false
	var _shine_t: float = 0.0

	func _init(text_in: String = "", top := Color("ff9a5e"), bot := Color("ff6f3c"), edge := Color("d8531f")) -> void:
		label_text = text_in
		top_color = top
		bot_color = bot
		edge_color = edge
		text = ""
		flat = true
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(0, 132)

	func _ready() -> void:
		for st in ["normal", "hover", "pressed", "focus", "disabled"]:
			add_theme_stylebox_override(st, StyleBoxEmpty.new())
		button_down.connect(queue_redraw)
		button_up.connect(queue_redraw)
		mouse_entered.connect(queue_redraw)
		mouse_exited.connect(queue_redraw)
		set_process(shine)

	func _process(dt: float) -> void:
		_shine_t += dt
		if _shine_t > 2.5:
			_shine_t = 0.0
		queue_redraw()

	func _make_sb(c: Color, r: float, only_top: bool = false) -> StyleBoxFlat:
		var sb := StyleBoxFlat.new()
		sb.bg_color = c
		sb.corner_radius_top_left = int(r)
		sb.corner_radius_top_right = int(r)
		sb.corner_radius_bottom_left = int(r) if not only_top else 0
		sb.corner_radius_bottom_right = int(r) if not only_top else 0
		return sb

	func _draw() -> void:
		var down: bool = button_pressed
		var off: float = press_off if down else 0.0
		var body_h: float = size.y - edge_h
		# Edge — darker shadow band underneath, visible while idle.
		if not down:
			draw_style_box(_make_sb(edge_color, radius), Rect2(0, edge_h, size.x, body_h))
		# Body — two clean stops: lighter top half over the darker bottom, both
		# full width so the button reads as one solid candy shape.
		draw_style_box(_make_sb(bot_color, radius), Rect2(0, off, size.x, body_h))
		var top_sb := StyleBoxFlat.new()
		top_sb.bg_color = top_color
		top_sb.corner_radius_top_left = int(radius)
		top_sb.corner_radius_top_right = int(radius)
		top_sb.corner_radius_bottom_left = 0
		top_sb.corner_radius_bottom_right = 0
		draw_style_box(top_sb, Rect2(0, off, size.x, body_h * 0.52))
		# Shine sweep — a slanted bright band crossing the body.
		if shine:
			var p: float = clamp(_shine_t / 0.55, 0.0, 1.0)
			if p > 0.0 and p < 1.0:
				var band_w: float = size.x * 0.16
				var x0: float = radius
				var x1: float = size.x - radius - band_w
				var bx: float = lerp(x0 - band_w, x1 + band_w * 0.5, p)
				bx = clamp(bx, x0, x1)
				draw_colored_polygon(PackedVector2Array([
					Vector2(bx + band_w * 0.45, off),
					Vector2(bx + band_w, off),
					Vector2(bx + band_w * 0.55, off + body_h),
					Vector2(bx, off + body_h),
				]), Color(1, 1, 1, 0.30))
		# Label — drawn directly so layout doesn't fight the press offset.
		var font := get_theme_default_font()
		var ts := font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_CENTER, -1, label_size)
		var ty: float = off + body_h * 0.5 + ts.y * 0.30
		# Text shadow for legibility.
		draw_string(font, Vector2((size.x - ts.x) * 0.5, ty + 3), label_text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, label_size, Color(0, 0, 0, 0.18))
		draw_string(font, Vector2((size.x - ts.x) * 0.5, ty), label_text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, label_size, Color.WHITE)


# Soft outlined cream button — secondary actions, sheet dismiss, etc.
class GhostButton extends Button:
	var ink: Color = Color("4a3527")

	func _init(text_in: String = "", ink_col: Color = Color("4a3527")) -> void:
		text = text_in
		ink = ink_col
		flat = false
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(0, 92)

	func _ready() -> void:
		add_theme_font_size_override("font_size", 32)
		add_theme_color_override("font_color", ink)
		var mk := func(fill: Color) -> StyleBoxFlat:
			var s := StyleBoxFlat.new()
			s.bg_color = fill
			for r in ["corner_radius_top_left", "corner_radius_top_right",
					"corner_radius_bottom_left", "corner_radius_bottom_right"]:
				s.set(r, 22)
			s.border_color = Palette.HAIRLINE
			for side in ["border_width_left", "border_width_top",
					"border_width_right"]:
				s.set(side, 3)
			s.border_width_bottom = 6
			s.content_margin_top = 10
			s.content_margin_bottom = 10
			return s
		add_theme_stylebox_override("normal",  mk.call(Palette.CARD))
		add_theme_stylebox_override("hover",   mk.call(Color("fff5e8")))
		add_theme_stylebox_override("pressed", mk.call(Color("f4e5d2")))


# Pixel-art heart (kept from the previous design; still works in the cozy
# palette since the warm coral pops against the peach backdrop).
class PixelHeart extends Control:
	var fill: Color = Color("ff6f6f")
	const PATTERN := [
		" XX XX ",
		"XXXXXXX",
		"XXXXXXX",
		" XXXXX ",
		"  XXX  ",
		"   X   ",
	]

	func _draw() -> void:
		var cols := 7
		var rows := 6
		var cell: float = min(size.x / cols, size.y / rows)
		var ox: float = (size.x - cell * cols) * 0.5
		var oy: float = (size.y - cell * rows) * 0.5
		for r in rows:
			for c in cols:
				if PATTERN[r][c] == "X":
					draw_rect(Rect2(ox + c * cell, oy + r * cell, cell + 0.5, cell + 0.5), fill)


# Eight-point sparkle — the cozy stand-in for the design's gold star glyph.
class Sparkle extends Control:
	var color: Color = Color("f4b53c")

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var cx := w * 0.5
		var cy := h * 0.5
		var r1: float = min(w, h) * 0.50  # tip radius
		var r2: float = min(w, h) * 0.18  # waist radius
		var pts := PackedVector2Array()
		# 4-point pinched diamond — matches the design's pointed sparkle shape.
		for i in 8:
			var a: float = (PI * 2.0) * (float(i) / 8.0) - PI * 0.5
			var rad: float = r1 if i % 2 == 0 else r2
			pts.append(Vector2(cx + cos(a) * rad, cy + sin(a) * rad))
		draw_colored_polygon(pts, color)


# Slowly rotating translucent rays — put behind a hero element (clip the
# parent!) for the classic game-menu spotlight treatment.
class Sunburst extends Control:
	var color: Color = Color(1.0, 0.72, 0.35, 0.16)
	var rays: int = 12
	var center_ratio: Vector2 = Vector2(0.5, 0.5)
	var _t: float = 0.0

	func _process(dt: float) -> void:
		_t += dt
		queue_redraw()

	func _draw() -> void:
		var c := Vector2(size.x * center_ratio.x, size.y * center_ratio.y)
		var r: float = max(size.x, size.y) * 0.9
		var base: float = _t * 0.20
		for i in rays:
			var a0: float = base + TAU * float(i) / float(rays)
			var a1: float = a0 + TAU / float(rays) * 0.55
			draw_colored_polygon(PackedVector2Array([
				c,
				c + Vector2(cos(a0), sin(a0)) * r,
				c + Vector2(cos(a1), sin(a1)) * r,
			]), color)


# GameIcon — mini-snapshots of each real minigame. Each draw recreates the
# distinctive visual language of the game (tilted bar + rolling ball for
# Balance, plane lanes for Dodge, basket + falling items for Catch, target
# reticle + finger for Tap, hole grid + popping mole for Whack, 2×2 Simon
# pads for Memory) so a player can recognise the game from the card alone.
class CozyGameIcon extends Control:
	var game_name: String = "TAP"
	var ink: Color = Color("ff6f54")
	var deep: Color = Color("dd4f37")

	func _draw() -> void:
		var w := size.x
		var h := size.y
		match game_name:
			"BALANCE":
				_balance(w, h)
			"DODGE":
				_dodge(w, h)
			"CATCH":
				_catch(w, h)
			"TAP":
				_tap(w, h)
			"WHACK":
				_whack(w, h)
			"MEMORY":
				_memory(w, h)
			"SPIN":
				_spin(w, h)
			"ODD ONE":
				_odd(w, h)
			"BALLOON":
				_balloon(w, h)
			_:
				_tap(w, h)

	# Helper — pre-derived shades so each scene can pull a lighter/darker tone
	# without re-doing the math inline.
	func _light(c: Color, t: float = 0.55) -> Color:
		return c.lerp(Color.WHITE, t)
	func _dark(c: Color, t: float = 0.30) -> Color:
		return c.lerp(Color.BLACK, t)
	func _alpha(c: Color, a: float) -> Color:
		return Color(c.r, c.g, c.b, a)

	# Rounded rect via a transient StyleBoxFlat. Used wherever a soft-corner
	# fill is needed inside a _draw() pass.
	func _rrect(rect: Rect2, radius: float, fill: Color,
			border: Color = Color(0, 0, 0, 0), border_w: float = 0.0) -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				"corner_radius_bottom_left", "corner_radius_bottom_right"]:
			sb.set(r, int(radius))
		if border_w > 0.0:
			sb.border_color = border
			for side in ["border_width_left", "border_width_top",
					"border_width_right", "border_width_bottom"]:
				sb.set(side, int(border_w))
		draw_style_box(sb, rect)

	# A coloured ball with a soft top-left highlight — used by several scenes.
	func _ball(c: Vector2, r: float, body: Color) -> void:
		draw_circle(c + Vector2(0, r * 0.18), r, _alpha(_dark(body), 0.22))
		draw_circle(c, r, body)
		draw_circle(c + Vector2(-r * 0.28, -r * 0.30), r * 0.45, _alpha(Color.WHITE, 0.55))

	# BALANCE — tilted bar with a ball perched on the high end, support post,
	# faint floor band beneath. Mirrors the actual gameplay (tilt a bar to
	# keep the ball from rolling off).
	func _balance(w: float, h: float) -> void:
		# Soft floor band — a wide ellipse-ish strip for ground.
		_rrect(Rect2(w * 0.10, h * 0.78, w * 0.80, h * 0.10),
				h * 0.05, _alpha(ink, 0.10))
		# Support post.
		_rrect(Rect2(w * 0.46, h * 0.52, w * 0.08, h * 0.30),
				w * 0.02, deep)
		# Tilted bar — drawn as a thick line with a deeper "edge" line offset.
		var a := Vector2(w * 0.16, h * 0.62)
		var b := Vector2(w * 0.84, h * 0.40)
		var thick: float = h * 0.07
		draw_line(a + Vector2(0, thick * 0.45), b + Vector2(0, thick * 0.45),
				_dark(ink, 0.25), thick * 0.55, true)
		draw_line(a, b, ink, thick, true)
		# Highlight along the top of the bar.
		draw_line(a + Vector2(0, -thick * 0.25), b + Vector2(0, -thick * 0.25),
				_alpha(Color.WHITE, 0.35), thick * 0.25, true)
		# Ball on the high (right) end.
		var br: float = min(w, h) * 0.13
		var ball_c := b + Vector2(-br * 0.10, -br - thick * 0.30)
		_ball(ball_c, br, _light(ink, 0.30))

	# DODGE — five faint lanes, a small character on the left and a plane
	# silhouette flying across. Mirrors the lane-switch dodge gameplay.
	func _dodge(w: float, h: float) -> void:
		# Sky tint background panel.
		_rrect(Rect2(w * 0.04, h * 0.10, w * 0.92, h * 0.80),
				h * 0.08, _alpha(ink, 0.10))
		# Five faint lane separators (horizontal — the character moves up/down).
		var lanes := 5
		var top: float = h * 0.18
		var bot: float = h * 0.82
		for i in lanes + 1:
			var ly: float = lerp(top, bot, float(i) / float(lanes))
			draw_line(Vector2(w * 0.10, ly), Vector2(w * 0.90, ly),
					_alpha(ink, 0.18), max(1.0, h * 0.008), true)
		# Character on the left, third lane.
		var ch_y: float = lerp(top, bot, 2.5 / float(lanes))
		_ball(Vector2(w * 0.20, ch_y), h * 0.07, _light(ink, 0.25))
		# Plane silhouette flying right-to-left in lane 1 — a stubby triangle
		# with a tail fin so it reads as a plane, not just a triangle.
		var pcx: float = w * 0.62
		var pcy: float = lerp(top, bot, 0.7 / float(lanes))
		var fuselage := PackedVector2Array([
			Vector2(pcx - w * 0.16, pcy),
			Vector2(pcx + w * 0.08, pcy - h * 0.06),
			Vector2(pcx + w * 0.08, pcy + h * 0.06),
		])
		draw_colored_polygon(fuselage, deep)
		# Wings.
		var wing := PackedVector2Array([
			Vector2(pcx - w * 0.02, pcy - h * 0.02),
			Vector2(pcx + w * 0.04, pcy - h * 0.10),
			Vector2(pcx + w * 0.08, pcy - h * 0.02),
		])
		draw_colored_polygon(wing, deep)
		# A second smaller plane lower right.
		var pcx2: float = w * 0.78
		var pcy2: float = lerp(top, bot, 3.5 / float(lanes))
		var fuselage2 := PackedVector2Array([
			Vector2(pcx2 - w * 0.10, pcy2),
			Vector2(pcx2 + w * 0.04, pcy2 - h * 0.04),
			Vector2(pcx2 + w * 0.04, pcy2 + h * 0.04),
		])
		draw_colored_polygon(fuselage2, ink)

	# CATCH — basket at the bottom with a handle, two items falling above.
	func _catch(w: float, h: float) -> void:
		# Faint sky tint.
		_rrect(Rect2(w * 0.06, h * 0.08, w * 0.88, h * 0.84),
				h * 0.08, _alpha(ink, 0.08))
		# Falling items — one good (light) and one bad (deep ink) — readable
		# at small sizes because they're filled circles.
		_ball(Vector2(w * 0.36, h * 0.30), h * 0.075, _light(ink, 0.35))
		_ball(Vector2(w * 0.62, h * 0.46), h * 0.075, deep)
		# Motion lines above each item (sense of falling).
		for x_frac in [0.36, 0.62]:
			var lx: float = w * x_frac
			var ly: float = (h * 0.30) if x_frac == 0.36 else (h * 0.46)
			draw_line(Vector2(lx, ly - h * 0.14), Vector2(lx, ly - h * 0.20),
					_alpha(ink, 0.45), max(2.0, h * 0.012), true)
		# Basket — rounded trapezoid (wider at top) with a darker lip.
		var bx: float = w * 0.50
		var by: float = h * 0.74
		var bw: float = w * 0.50
		var bh: float = h * 0.16
		var basket_poly := PackedVector2Array([
			Vector2(bx - bw * 0.5, by),
			Vector2(bx + bw * 0.5, by),
			Vector2(bx + bw * 0.40, by + bh),
			Vector2(bx - bw * 0.40, by + bh),
		])
		draw_colored_polygon(basket_poly, ink)
		# Top lip — a thick deeper band sitting on the basket rim.
		_rrect(Rect2(bx - bw * 0.5, by - bh * 0.18, bw, bh * 0.20),
				bh * 0.10, deep)

	# TAP — concentric target reticle with a finger crosshair offset, plus a
	# faint outer "pulse" ring that hints at the countdown timer.
	func _tap(w: float, h: float) -> void:
		var cx: float = w * 0.50
		var cy: float = h * 0.50
		var r: float = min(w, h) * 0.36
		# Outer fading pulse — represents the lifetime timer.
		draw_arc(Vector2(cx, cy), r * 1.18, 0, TAU, 56,
				_alpha(ink, 0.22), max(2.0, r * 0.10), true)
		# Filled outer ring.
		draw_circle(Vector2(cx, cy), r, _light(ink, 0.55))
		draw_circle(Vector2(cx, cy), r * 0.70, ink)
		draw_circle(Vector2(cx, cy), r * 0.40, _light(ink, 0.85))
		draw_circle(Vector2(cx, cy), r * 0.15, deep)
		# Crosshair tick marks N/S/E/W on the outer ring.
		var tick: float = r * 0.18
		var tw: float = max(2.0, r * 0.08)
		draw_line(Vector2(cx, cy - r - tick), Vector2(cx, cy - r * 0.78), deep, tw, true)
		draw_line(Vector2(cx, cy + r + tick), Vector2(cx, cy + r * 0.78), deep, tw, true)
		draw_line(Vector2(cx - r - tick, cy), Vector2(cx - r * 0.78, cy), deep, tw, true)
		draw_line(Vector2(cx + r + tick, cy), Vector2(cx + r * 0.78, cy), deep, tw, true)

	# WHACK — 3×2 mini grid of round holes (deeper ink), one mole popped up
	# (lighter ink with face hint). Closer to a snapshot of the real grid than
	# the old mallet-only glyph.
	func _whack(w: float, h: float) -> void:
		_rrect(Rect2(w * 0.06, h * 0.08, w * 0.88, h * 0.84),
				h * 0.08, _alpha(ink, 0.10))
		var cols := 3
		var rows := 2
		var ox: float = w * 0.16
		var oy: float = h * 0.22
		var cell_w: float = (w - ox * 2.0) / float(cols)
		var cell_h: float = (h - oy - h * 0.14) / float(rows)
		var hole_r: float = min(cell_w, cell_h) * 0.35
		var mole_col := 1
		var mole_row := 0
		for row in rows:
			for col in cols:
				var cx: float = ox + cell_w * (float(col) + 0.5)
				var cy: float = oy + cell_h * (float(row) + 0.5)
				# Hole — dark deep ellipse-ish circle.
				draw_circle(Vector2(cx, cy + hole_r * 0.18), hole_r,
						_alpha(deep, 0.55))
				draw_circle(Vector2(cx, cy), hole_r, _dark(ink, 0.45))
				if col == mole_col and row == mole_row:
					# Mole — light dome popping up out of the hole.
					var mole_r: float = hole_r * 0.95
					_ball(Vector2(cx, cy - hole_r * 0.20),
							mole_r, _light(ink, 0.35))
					# Eyes — two tiny dark dots.
					draw_circle(Vector2(cx - mole_r * 0.30, cy - hole_r * 0.30),
							mole_r * 0.10, deep)
					draw_circle(Vector2(cx + mole_r * 0.30, cy - hole_r * 0.30),
							mole_r * 0.10, deep)

	# SPIN — orbit ring with a gold target arc and a ball approaching it.
	func _spin(w: float, h: float) -> void:
		var c := Vector2(w * 0.5, h * 0.5)
		var r: float = min(w, h) * 0.36
		draw_arc(c, r, 0, TAU, 48, _alpha(ink, 0.25), max(3.0, r * 0.14), true)
		# Gold zone at the upper right.
		draw_arc(c, r, -PI * 0.45, -PI * 0.05, 16, Color("f4b53c"), max(5.0, r * 0.30), true)
		# The orbiting ball, just below the zone.
		_ball(c + Vector2(cos(PI * 0.25), sin(PI * 0.25)) * r, r * 0.28, _light(ink, 0.30))
		draw_circle(c, r * 0.10, _alpha(deep, 0.5))

	# ODD — 3×3 grid of dots, one filled differently.
	func _odd(w: float, h: float) -> void:
		var cell_w: float = w / 3.0
		var cell_h: float = h / 3.0
		var r: float = min(cell_w, cell_h) * 0.30
		for row in 3:
			for col in 3:
				var c := Vector2(cell_w * (col + 0.5), cell_h * (row + 0.5))
				if row == 1 and col == 2:
					_ball(c, r, deep)
				else:
					draw_circle(c, r, _alpha(ink, 0.45))

	# BALLOON — round balloon with a knot and wavy string.
	func _balloon(w: float, h: float) -> void:
		var c := Vector2(w * 0.5, h * 0.38)
		var r: float = min(w, h) * 0.30
		_ball(c, r, _light(ink, 0.25))
		var knot := c + Vector2(0, r)
		draw_colored_polygon(PackedVector2Array([
			knot + Vector2(-r * 0.14, 0),
			knot + Vector2(r * 0.14, 0),
			knot + Vector2(0, r * 0.22),
		]), deep)
		var prev := knot + Vector2(0, r * 0.22)
		for i in 6:
			var t: float = float(i + 1) / 6.0
			var p := knot + Vector2(sin(t * 6.0) * r * 0.18, r * 0.22 + t * h * 0.28)
			draw_line(prev, p, _alpha(deep, 0.7), max(2.0, r * 0.10), true)
			prev = p

	# MEMORY — Simon-style 2×2 pad layout in the real game's pad colours, with
	# one pad lit (a bright halo overlay). Uses the cozy quad palette so the
	# scene reads as the actual game even at icon size.
	func _memory(w: float, h: float) -> void:
		var gap: float = min(w, h) * 0.06
		var pad_w: float = (w - gap * 3.0) / 2.0
		var pad_h: float = (h - gap * 3.0) / 2.0
		var ox: float = gap
		var oy: float = gap
		var pads := [
			Palette.Q_CORAL_INK,
			Palette.Q_AMBER_INK,
			Palette.Q_ROSE_INK,
			Palette.Q_MINT_INK,
		]
		var lit := 1  # top-right pad glows
		for i in 4:
			var col_idx := i % 2
			var row_idx := 0 if i < 2 else 1
			var rect := Rect2(
				ox + (pad_w + gap) * col_idx,
				oy + (pad_h + gap) * row_idx,
				pad_w, pad_h)
			var pad_col: Color = pads[i]
			if i == lit:
				# Lit pad — full vivid colour with white inner glow.
				_rrect(rect, gap * 0.6, pad_col)
				var inset := Rect2(rect.position + Vector2(pad_w * 0.18, pad_h * 0.18),
						Vector2(pad_w * 0.64, pad_h * 0.64))
				_rrect(inset, gap * 0.4, _alpha(Color.WHITE, 0.55))
			else:
				# Dim pad — desaturated tint.
				_rrect(rect, gap * 0.6, _alpha(pad_col, 0.45))


# Pill-shaped sound switch — kept from previous design, recoloured to mint.
class ToggleSwitch extends Control:
	var on: bool = true : set = _set_on
	signal toggled(value: bool)
	var _track_on: Color = Color("3fb985")
	var _track_off: Color = Color("e6d6c2")
	var _knob: Color = Color("ffffff")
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
		var col: Color = _track_off.lerp(_track_on, _progress)
		var sb := StyleBoxFlat.new()
		sb.bg_color = col
		var rad: int = int(h * 0.5)
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				"corner_radius_bottom_left", "corner_radius_bottom_right"]:
			sb.set(r, rad)
		draw_style_box(sb, Rect2(0, 0, w, h))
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
		knob_sb.shadow_color = Color(0, 0, 0, 0.22)
		knob_sb.shadow_size = 4
		knob_sb.shadow_offset = Vector2(0, 2)
		draw_style_box(knob_sb, Rect2(kx, pad, knob_d, knob_d))

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			on = not on
			toggled.emit(on)


# Mascot at the centre, four game-cards orbiting around them. Each card is a
# miniature of the slot-picker tile: quad-tinted rounded panel + ink border,
# inner white plate, and the game's CozyGameIcon glyph in ink on top. The
# orbit spins slowly while the centre mascot bobs up/down. Lineup entries
# provide each card's fill/ink/deep colour and the minigame name.
class JugglingScene extends Control:
	var lineup: Array = []  # [{fill: Color, ink: Color, deep: Color, name: String}, …]
	var _t: float = 0.0
	const ORBIT_R: float = 248.0
	const CARD_SIZE: float = 160.0
	const CARD_CORNER: int = 28
	const CARD_BORDER: int = 4
	const PLATE_RATIO: float = 0.58
	const PLATE_CORNER: int = 18
	const MASCOT_R: float = 152.0
	const SPIN_S: float = 5.5
	const BOB_S: float = 3.0
	const RAYS: int = 14

	func _ready() -> void:
		set_process(true)

	func _process(dt: float) -> void:
		_t += dt
		queue_redraw()

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var cx := w * 0.5
		var cy := h * 0.5
		var bob: float = sin(_t * TAU / BOB_S) * 16.0

		# Sunburst — slowly rotating translucent rays radiating from the mascot.
		# The classic game-menu hero treatment.
		var ray_base: float = _t * 0.22
		var ray_r: float = ORBIT_R * 1.85
		for i in RAYS:
			var a0: float = ray_base + TAU * float(i) / float(RAYS)
			var a1: float = a0 + TAU / float(RAYS) * 0.55
			draw_colored_polygon(PackedVector2Array([
				Vector2(cx, cy),
				Vector2(cx + cos(a0) * ray_r, cy + sin(a0) * ray_r),
				Vector2(cx + cos(a1) * ray_r, cy + sin(a1) * ray_r),
			]), Color(1, 1, 1, 0.10))

		# Orbit ring guide — anchors the scene visually.
		draw_arc(Vector2(cx, cy), ORBIT_R, 0, TAU, 64,
				Color(1, 1, 1, 0.30), 4.0, true)

		# Game-cards orbit clockwise. Each card is the same visual language as
		# the slot-picker tile: quad-tinted rounded panel with an ink border,
		# a white inner plate, and the game glyph drawn in ink on top of the
		# plate. Rendered via draw_style_box so corner radii / shadows match.
		var spin: float = _t * TAU / SPIN_S
		var n: int = max(1, lineup.size())
		for i in n:
			var entry: Dictionary = lineup[i] if i < lineup.size() else {}
			var fill: Color = entry.get("fill", Color("ffe1d4"))
			var ink: Color = entry.get("ink", Color("ff6f54"))
			var deep: Color = entry.get("deep", Color("dd4f37"))
			var game_nm: String = entry.get("name", "TAP")
			var a: float = spin + (TAU * float(i) / float(n)) - PI * 0.5
			var bx: float = cx + cos(a) * ORBIT_R
			var by: float = cy + sin(a) * ORBIT_R
			_draw_card(Vector2(bx, by), fill, ink, deep, game_nm)

		# Mascot in the middle — the player's own BallAvatar, bobbing while the
		# lineup orbits around it. Painted via the shared static painter so the
		# hero mascot is literally the same avatar the player customizes and
		# plays as in-game.
		var my: float = cy + bob
		# Soft ground shadow under the ball.
		draw_circle(Vector2(cx, my + MASCOT_R * 0.14), MASCOT_R * 1.05,
				Color(0.84, 0.51, 0.27, 0.22))
		BallAvatar.paint(self, Vector2(cx, my), MASCOT_R,
				GameState.avatar_face, GameState.avatar_color)

	# Draws one orbiting game-card centred at `c` — same visual language as the
	# slot-picker tile, scaled down: drop shadow, fill panel with ink border,
	# inner white plate, and the game glyph in ink over the plate.
	func _draw_card(c: Vector2, fill: Color, ink: Color, deep: Color, game_nm: String) -> void:
		var s: float = CARD_SIZE
		var tl := c - Vector2(s, s) * 0.5

		# Soft tinted shadow underneath.
		var shadow_sb := StyleBoxFlat.new()
		shadow_sb.bg_color = Color(ink.r, ink.g, ink.b, 0.28)
		shadow_sb.corner_radius_top_left = CARD_CORNER
		shadow_sb.corner_radius_top_right = CARD_CORNER
		shadow_sb.corner_radius_bottom_left = CARD_CORNER
		shadow_sb.corner_radius_bottom_right = CARD_CORNER
		draw_style_box(shadow_sb,
				Rect2(tl + Vector2(0, 12), Vector2(s, s)))

		# Main tinted card with ink border.
		var sb := StyleBoxFlat.new()
		sb.bg_color = fill
		sb.corner_radius_top_left = CARD_CORNER
		sb.corner_radius_top_right = CARD_CORNER
		sb.corner_radius_bottom_left = CARD_CORNER
		sb.corner_radius_bottom_right = CARD_CORNER
		sb.border_color = ink
		sb.border_width_left = CARD_BORDER
		sb.border_width_top = CARD_BORDER
		sb.border_width_right = CARD_BORDER
		sb.border_width_bottom = CARD_BORDER
		draw_style_box(sb, Rect2(tl, Vector2(s, s)))

		# White inner icon plate (matches picker tile's ic_card).
		var ps: float = s * PLATE_RATIO
		var plate_tl := tl + Vector2((s - ps) * 0.5, (s - ps) * 0.5)
		var ic_sb := StyleBoxFlat.new()
		ic_sb.bg_color = Color.WHITE
		ic_sb.corner_radius_top_left = PLATE_CORNER
		ic_sb.corner_radius_top_right = PLATE_CORNER
		ic_sb.corner_radius_bottom_left = PLATE_CORNER
		ic_sb.corner_radius_bottom_right = PLATE_CORNER
		draw_style_box(ic_sb, Rect2(plate_tl, Vector2(ps, ps)))

		# Bottom-edge candy stripe in the deep tone — mirrors the squish-edge
		# treatment on cozy buttons elsewhere in the app.
		var stripe_pad: float = CARD_BORDER + 6.0
		var stripe := StyleBoxFlat.new()
		stripe.bg_color = Color(deep.r, deep.g, deep.b, 0.55)
		stripe.corner_radius_bottom_left = PLATE_CORNER
		stripe.corner_radius_bottom_right = PLATE_CORNER
		draw_style_box(stripe, Rect2(
				tl + Vector2(stripe_pad, s - stripe_pad - 12.0),
				Vector2(s - stripe_pad * 2.0, 6.0)))

		# Game glyph drawn in ink, sized to the plate.
		_draw_glyph(game_nm, c, ps * 0.95, ink)


	# Minimal sticker glyphs that match the CozyGameIcon vocabulary. Drawn
	# without spawning a child Control so they can ride the orbit transform
	# at _draw-time without lag.
	func _draw_glyph(game: String, c: Vector2, size_px: float, col: Color) -> void:
		var sw: float = size_px * 0.10
		match game:
			"BALANCE":
				var a := c + Vector2(-size_px * 0.32, size_px * 0.16)
				var b := c + Vector2(size_px * 0.32, -size_px * 0.14)
				draw_line(a, b, col, sw, true)
				draw_circle(c + Vector2(size_px * 0.32, -size_px * 0.18), sw * 1.2, col)
				draw_line(c + Vector2(0, size_px * 0.18), c + Vector2(0, -size_px * 0.06), col, sw, true)
			"DODGE":
				var r1: float = size_px * 0.32
				var r2: float = r1 * 0.42
				var pts := PackedVector2Array()
				for i in 10:
					var a: float = (TAU * float(i) / 10.0) - PI * 0.5
					var rr: float = r1 if i % 2 == 0 else r2
					pts.append(c + Vector2(cos(a) * rr, sin(a) * rr))
				draw_colored_polygon(pts, col)
			"CATCH":
				draw_circle(c + Vector2(0, -size_px * 0.20), sw * 1.4, col)
				draw_arc(c + Vector2(0, size_px * 0.04), size_px * 0.26, 0, PI, 24, col, sw, true)
				draw_line(c + Vector2(-size_px * 0.26, size_px * 0.04),
						c + Vector2(-size_px * 0.18, size_px * 0.28), col, sw, true)
				draw_line(c + Vector2(size_px * 0.26, size_px * 0.04),
						c + Vector2(size_px * 0.18, size_px * 0.28), col, sw, true)
				draw_line(c + Vector2(-size_px * 0.18, size_px * 0.28),
						c + Vector2(size_px * 0.18, size_px * 0.28), col, sw, true)
			"TAP":
				var rr: float = size_px * 0.28
				draw_arc(c, rr, 0, TAU, 32, col, sw, true)
				draw_arc(c, rr * 0.55, 0, TAU, 24, col, sw, true)
				draw_circle(c, rr * 0.20, col)
			"WHACK":
				var head := Rect2(c + Vector2(-size_px * 0.22, -size_px * 0.22),
						Vector2(size_px * 0.40, size_px * 0.18))
				draw_rect(head, col)
				draw_line(c + Vector2(-size_px * 0.02, -size_px * 0.04),
						c + Vector2(size_px * 0.20, size_px * 0.26), col, sw, true)
			"MEMORY":
				draw_rect(Rect2(c + Vector2(-size_px * 0.28, -size_px * 0.22),
						Vector2(size_px * 0.30, size_px * 0.36)), col)
				draw_rect(Rect2(c + Vector2(0.0, -size_px * 0.10),
						Vector2(size_px * 0.30, size_px * 0.36)), col)
			"SPIN":
				draw_arc(c, size_px * 0.28, 0, TAU, 24, col, sw * 0.8, true)
				draw_arc(c, size_px * 0.28, -PI * 0.5, 0.0, 10, col, sw * 1.6, true)
				draw_circle(c + Vector2(size_px * 0.28, 0), sw * 1.2, col)
			"ODD ONE":
				for i in 3:
					var ox: float = (float(i) - 1.0) * size_px * 0.24
					if i == 2:
						draw_circle(c + Vector2(ox, 0), size_px * 0.11, col)
					else:
						draw_arc(c + Vector2(ox, 0), size_px * 0.10, 0, TAU, 16, col, sw * 0.6, true)
			"BALLOON":
				draw_circle(c + Vector2(0, -size_px * 0.08), size_px * 0.22, col)
				draw_line(c + Vector2(0, size_px * 0.14),
						c + Vector2(size_px * 0.06, size_px * 0.34), col, sw * 0.7, true)
			_:
				draw_circle(c, size_px * 0.18, col)


# ═════════════════════════════════════════════════════════════════════════════
# Lifecycle
# ═════════════════════════════════════════════════════════════════════════════

func _ready() -> void:
	# Pull persisted state through GameState (set on previous START).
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
	_build_shell()


# Builds the persistent background + content holder + bottom tab bar once,
# then defers content to per-tab builders.
func _build_shell() -> void:
	_draw_background()

	# Content holder fills the area above the tab bar. Per-tab builders write
	# into this Control; switching tabs clears + rebuilds.
	_content_holder = Control.new()
	_content_holder.position = Vector2(0, 0)
	_content_holder.size = Vector2(SCREEN_W, SCREEN_H - TAB_BAR_H)
	_content_holder.clip_contents = false
	add_child(_content_holder)

	_build_tab_bar()
	_refresh_tab()

	_last_signed_in = Supabase.is_signed_up()
	Supabase.identity_changed.connect(_on_identity_changed)


# Rename / session bootstrap only updates the name label in place. A real
# auth change (sign-in/sign-out) restructures the Me tab, so only then do we
# rebuild.
func _on_identity_changed() -> void:
	var signed_in: bool = Supabase.is_signed_up()
	if signed_in != _last_signed_in:
		_last_signed_in = signed_in
		_refresh_tab()
		return
	if is_instance_valid(_me_name_lbl):
		_me_name_lbl.text = Supabase.player_name if Supabase.player_name != "" else "Guest"


# Warm peach sunset — a single full-screen three-stop gradient. (The previous
# three stacked rects left visible seam bands where they overlapped.)
# A slow-drifting blob layer floats above the gradient for ambient life.
func _draw_background() -> void:
	_bg_layer = Node2D.new()
	add_child(_bg_layer)
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	g.colors = PackedColorArray([
		Palette.BG_SUNSET_TOP, Palette.BG_SUNSET_MID, Palette.BG_SUNSET_BOT,
	])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.width = 4
	tex.height = 512
	tex.fill_from = Vector2(0, 0)
	tex.fill_to = Vector2(0, 1)
	var bg := TextureRect.new()
	bg.texture = tex
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.size = Vector2(SCREEN_W, SCREEN_H)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_layer.add_child(bg)
	# Ambient blobs.
	var blobs := DriftBlobs.new()
	blobs.size = Vector2(SCREEN_W, SCREEN_H)
	blobs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_layer.add_child(blobs)


# Five soft translucent circles drifting on slow sine paths — gives the
# static sunset a barely-perceptible ambient motion.
class DriftBlobs extends Control:
	var _t: float = 0.0
	const BLOBS := [
		{x = 0.14, y = 0.16, r = 110.0, s = 0.35, p = 0.0, a = 0.09},
		{x = 0.82, y = 0.10, r = 70.0, s = 0.50, p = 1.7, a = 0.11},
		{x = 0.90, y = 0.48, r = 130.0, s = 0.28, p = 3.1, a = 0.08},
		{x = 0.10, y = 0.66, r = 90.0, s = 0.42, p = 4.4, a = 0.10},
		{x = 0.55, y = 0.86, r = 150.0, s = 0.24, p = 5.6, a = 0.07},
	]

	func _process(dt: float) -> void:
		_t += dt
		queue_redraw()

	func _draw() -> void:
		for b in BLOBS:
			var ox: float = sin(_t * b.s + b.p) * 36.0
			var oy: float = cos(_t * b.s * 0.7 + b.p) * 26.0
			draw_circle(Vector2(size.x * b.x + ox, size.y * b.y + oy),
					b.r, Color(1, 1, 1, b.a))


# Returns a TextureRect rendering a vertical gradient texture.
func _vgradient_rect(top_col: Color, bot_col: Color, w: float, h: float) -> TextureRect:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 1.0])
	g.colors = PackedColorArray([top_col, bot_col])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.width = 4
	tex.height = 256
	tex.fill = GradientTexture2D.FILL_LINEAR
	tex.fill_from = Vector2(0, 0)
	tex.fill_to = Vector2(0, 1)
	var grad_rect := TextureRect.new()
	grad_rect.texture = tex
	grad_rect.stretch_mode = TextureRect.STRETCH_SCALE
	grad_rect.size = Vector2(w, h)
	grad_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return grad_rect


# ═════════════════════════════════════════════════════════════════════════════
# Bottom tab bar
# ═════════════════════════════════════════════════════════════════════════════

# Per-tab accents — each destination has its own candy colour, game-style.
const TAB_META := [
	{id = "play", label = "PLAY", ink = Color("ff6f54"), deep = Color("dd4f37")},
	{id = "board", label = "BOARD", ink = Color("f4b53c"), deep = Color("c98916")},
	{id = "me", label = "ME", ink = Color("3fb985"), deep = Color("2a9468")},
]


func _build_tab_bar() -> void:
	# Floating candy dock — inset from the screen edges with a fat bottom lip
	# and a warm shadow, so it reads as a game HUD element, not an app tab bar.
	var bar := Panel.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 46)
	sb.border_color = Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top", "border_width_right"]:
		sb.set(side, 3)
	sb.border_width_bottom = 10
	sb.shadow_color = Color(0.55, 0.22, 0.10, 0.30)
	sb.shadow_size = 26
	sb.shadow_offset = Vector2(0, 12)
	bar.add_theme_stylebox_override("panel", sb)
	bar.position = Vector2(28, SCREEN_H - 196)
	bar.size = Vector2(SCREEN_W - 56, 168)
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(bar)
	_tab_bar = bar

	var hb := HBoxContainer.new()
	hb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hb.offset_left = 20
	hb.offset_right = -20
	hb.offset_top = 10
	hb.offset_bottom = -14
	hb.add_theme_constant_override("separation", 8)
	bar.add_child(hb)

	for tb in TAB_META:
		hb.add_child(_make_tab_button(tb.id, tb.label, tb.ink, tb.deep))


func _make_tab_button(id: String, label: String, ink: Color, deep: Color) -> Button:
	var on: bool = _tab == id

	var btn := Button.new()
	btn.text = ""  # we render the content ourselves
	btn.flat = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for st in ["normal", "hover", "pressed", "focus"]:
		btn.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	btn.pressed.connect(_on_tab_pressed.bind(id))

	var vb := VBoxContainer.new()
	vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 4)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(vb)

	# Active tab: a raised candy bubble in the tab's colour with a white glyph.
	# Inactive: a quiet grey glyph, no bubble.
	var bubble_wrap := CenterContainer.new()
	bubble_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(bubble_wrap)
	var bubble := PanelContainer.new()
	bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bubble.custom_minimum_size = Vector2(96, 96) if on else Vector2(72, 72)
	var b_sb := StyleBoxFlat.new()
	if on:
		b_sb.bg_color = ink
		b_sb.border_color = deep
		b_sb.border_width_bottom = 8
	else:
		b_sb.bg_color = Color(0, 0, 0, 0)
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		b_sb.set(r, 48)
	bubble.add_theme_stylebox_override("panel", b_sb)
	bubble_wrap.add_child(bubble)

	var glyph := _make_tab_glyph(id, Color.WHITE if on else Palette.INK_FAINT)
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glyph.custom_minimum_size = Vector2(52, 52) if on else Vector2(44, 44)
	var g_mc := MarginContainer.new()
	g_mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		g_mc.add_theme_constant_override(s, 18 if on else 12)
	g_mc.add_child(glyph)
	bubble.add_child(g_mc)

	var lbl := Label.new()
	lbl.text = label
	lbl.add_theme_font_size_override("font_size", 26)
	lbl.add_theme_color_override("font_color", deep if on else Palette.INK_FAINT)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(lbl)

	# The freshly-activated bubble bounces in.
	if on:
		bubble.pivot_offset = Vector2(48, 48)
		bubble.scale = Vector2(0.6, 0.6)
		var tw := bubble.create_tween()
		tw.tween_property(bubble, "scale", Vector2.ONE, 0.32) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	return btn


# Rounded glyphs per tab. "me" renders the player's actual ball avatar — the
# dock literally carries your face around.
class TabGlyph extends Control:
	var kind: String = "play"
	var color: Color = Color("ff6f54")

	func _ready() -> void:
		# The "me" glyph is the player's avatar — keep it live.
		GameState.avatar_changed.connect(queue_redraw)

	func _draw() -> void:
		var w := size.x
		var h := size.y
		match kind:
			"play":
				var pts := PackedVector2Array([
					Vector2(w * 0.28, h * 0.14),
					Vector2(w * 0.86, h * 0.50),
					Vector2(w * 0.28, h * 0.86),
				])
				draw_colored_polygon(pts, color)
			"board":
				# Trophy: cup + stem + base.
				var cup := PackedVector2Array([
					Vector2(w * 0.20, h * 0.10),
					Vector2(w * 0.80, h * 0.10),
					Vector2(w * 0.66, h * 0.56),
					Vector2(w * 0.34, h * 0.56),
				])
				draw_colored_polygon(cup, color)
				draw_arc(Vector2(w * 0.16, h * 0.24), h * 0.13, PI * 0.5, PI * 1.5,
						14, color, max(2.0, h * 0.07), true)
				draw_arc(Vector2(w * 0.84, h * 0.24), h * 0.13, PI * 1.5, PI * 2.5,
						14, color, max(2.0, h * 0.07), true)
				draw_rect(Rect2(w * 0.44, h * 0.56, w * 0.12, h * 0.18), color)
				draw_rect(Rect2(w * 0.28, h * 0.74, w * 0.44, h * 0.14), color)
			"me":
				BallAvatar.paint(self, Vector2(w * 0.5, h * 0.56), min(w, h) * 0.42,
						GameState.avatar_face, GameState.avatar_color)


func _make_tab_glyph(id: String, color: Color) -> Control:
	var g := TabGlyph.new()
	g.kind = id
	g.color = color
	return g


func _on_tab_pressed(id: String) -> void:
	if _tab == id:
		return
	AudioManager.play_sfx("tap")
	_tab = id
	# Rebuild both the tab bar (active chip change) and the content area.
	_tab_bar.queue_free()
	_build_tab_bar()
	_refresh_tab()


# ═════════════════════════════════════════════════════════════════════════════
# Tab content dispatch
# ═════════════════════════════════════════════════════════════════════════════

func _refresh_tab() -> void:
	if not is_instance_valid(_content_holder):
		return
	# Wipe previous content. Sheets/overlays added directly to `self` are not
	# nested under _content_holder, so this only clears tab content.
	for child in _content_holder.get_children():
		child.queue_free()
	match _tab:
		"play":
			_build_play_tab()
		"board":
			_build_board_tab()
		"me":
			_build_me_tab()


# Staggered fade-in for a column's direct children — soft entrance whenever a
# tab is (re)built. Safe with containers: only modulate is animated.
func _animate_tab_in(container: Node) -> void:
	var i := 0
	for child in container.get_children():
		if not (child is CanvasItem):
			continue
		child.modulate.a = 0.0
		var tw := child.create_tween()
		tw.tween_interval(0.045 * i)
		tw.tween_property(child, "modulate:a", 1.0, 0.22)
		i += 1


# ─────────────────────────────────────────────────────────────────────────────
# PLAY tab — the cozy hero landing.
# ─────────────────────────────────────────────────────────────────────────────

func _build_play_tab() -> void:
	# Hero lobby (warm) — streak chip + gear, big wordmark/tagline, mascot
	# juggling four game-balls in the centre, lineup strip + Play CTA at the
	# bottom. Whole tab is a fixed VBox sized to the visible content area; no
	# scroll because every section is sized for the viewport.
	var pad := MarginContainer.new()
	pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pad.add_theme_constant_override("margin_left", int(SAFE_PAD))
	pad.add_theme_constant_override("margin_right", int(SAFE_PAD))
	pad.add_theme_constant_override("margin_top", 24)
	pad.add_theme_constant_override("margin_bottom", 12)
	_content_holder.add_child(pad)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 16)
	pad.add_child(col)

	_build_hero_top_bar(col)

	# Hero centre — wordmark, tagline, juggling scene. Expands to fill the
	# middle of the screen between the top bar and the bottom controls.
	var hero := VBoxContainer.new()
	hero.alignment = BoxContainer.ALIGNMENT_CENTER
	hero.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hero.add_theme_constant_override("separation", 8)
	col.add_child(hero)
	_build_hero_wordmark(hero)
	_build_juggling_scene(hero)

	_build_lineup_strip(col)
	_build_mode_toggle(col)
	_build_play_cta(col)
	_animate_tab_in(col)


# Hero-lobby top bar — streak chip (left) and gear button (right).
func _build_hero_top_bar(parent: Node) -> void:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 14)
	parent.add_child(hb)
	hb.add_child(_make_streak_chip())
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(spacer)
	hb.add_child(_make_gear_button())


func _make_streak_chip() -> Control:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 999)
	sb.border_color = Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top",
			"border_width_right"]:
		sb.set(side, 2)
	sb.border_width_bottom = 4
	card.add_theme_stylebox_override("panel", sb)

	var mc := MarginContainer.new()
	mc.add_theme_constant_override("margin_left", 24)
	mc.add_theme_constant_override("margin_right", 28)
	mc.add_theme_constant_override("margin_top", 14)
	mc.add_theme_constant_override("margin_bottom", 14)
	card.add_child(mc)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 14)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	mc.add_child(hb)

	var sp := Sparkle.new()
	sp.color = Palette.Q_AMBER_INK
	sp.custom_minimum_size = Vector2(32, 32)
	sp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(sp)

	var num := Label.new()
	num.text = str(GameState.streak_days)
	num.add_theme_font_size_override("font_size", 36)
	num.add_theme_color_override("font_color", Palette.INK)
	num.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(num)

	var cap := Label.new()
	cap.text = "DAY STREAK"
	cap.add_theme_font_size_override("font_size", 22)
	cap.add_theme_color_override("font_color", Palette.INK_FAINT)
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(cap)
	return card


# Wordmark + "keep all four alive" tagline.
func _build_hero_wordmark(parent: Node) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	parent.add_child(row)
	var sp := Sparkle.new()
	sp.color = Palette.Q_AMBER_INK
	sp.custom_minimum_size = Vector2(48, 48)
	sp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(sp)
	var wm := Label.new()
	wm.text = "Juggle"
	wm.add_theme_font_size_override("font_size", 118)
	wm.add_theme_color_override("font_color", Palette.INK)
	wm.add_theme_color_override("font_outline_color", Color(1, 1, 1, 0.85))
	wm.add_theme_constant_override("outline_size", 16)
	wm.add_theme_color_override("font_shadow_color", Color(0.55, 0.22, 0.10, 0.30))
	wm.add_theme_constant_override("shadow_offset_x", 0)
	wm.add_theme_constant_override("shadow_offset_y", 8)
	row.add_child(wm)

	var sub := Label.new()
	sub.text = "keep all four alive"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 32)
	sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.92))
	sub.add_theme_color_override("font_shadow_color", Color(0.55, 0.22, 0.10, 0.35))
	sub.add_theme_constant_override("shadow_offset_y", 3)
	parent.add_child(sub)


# Mascot in the centre, four game-balls orbiting around them. Rendered by a
# dedicated Node2D that animates rotation in _process. Player is the active
# lineup's first slot's quad tint; balls follow MG_META quads in slot order.
func _build_juggling_scene(parent: Node) -> void:
	var scene := JugglingScene.new()
	scene.custom_minimum_size = Vector2(0, 640)
	scene.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Build the order list of {ink, name} matching the active lineup so the
	# orbiting balls reflect today's lineup colours.
	var lineup: Array = []
	for slot in NUM_ACTIVE_SLOTS:
		if slot >= _order.size():
			continue
		var meta: Dictionary = MG_META[_order[slot]]
		var q: Dictionary = Palette.quad(meta.quad)
		lineup.append({fill = q.fill, ink = q.ink, deep = q.deep, name = meta.name})
	scene.lineup = lineup
	parent.add_child(scene)


# Small horizontal lineup strip (4 tiles, name + tinted icon). Tapping a tile
# opens the SlotSheet for that slot — same as the old 2×2 grid.
func _build_lineup_strip(parent: Node) -> void:
	var heading := HBoxContainer.new()
	heading.add_theme_constant_override("separation", 8)
	parent.add_child(heading)
	var t := Label.new()
	t.text = "Your four"
	t.add_theme_font_size_override("font_size", 34)
	t.add_theme_color_override("font_color", Palette.INK)
	t.add_theme_color_override("font_outline_color", Color(1, 1, 1, 0.7))
	t.add_theme_constant_override("outline_size", 8)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(t)
	var hint := Label.new()
	hint.text = "tap to swap"
	hint.add_theme_font_size_override("font_size", 22)
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	heading.add_child(hint)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	parent.add_child(row)
	for slot in NUM_ACTIVE_SLOTS:
		if slot >= _order.size():
			continue
		var tile := _make_lineup_strip_tile(slot, MG_META[_order[slot]])
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(tile)


func _make_lineup_strip_tile(slot: int, meta: Dictionary) -> Control:
	var q: Dictionary = Palette.quad(meta.quad)
	var ink: Color = q.ink
	var deep: Color = q.deep
	var fill: Color = q.fill

	# Tinted candy tile — the quad's pale fill with an ink border and a fat
	# bottom lip, so the four picks read as colorful game cards.
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(0, 248)
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 28)
	sb.border_color = Color(ink.r, ink.g, ink.b, 0.55)
	for side in ["border_width_left", "border_width_top",
			"border_width_right"]:
		sb.set(side, 3)
	sb.border_width_bottom = 8
	sb.shadow_color = Color(ink.r, ink.g, ink.b, 0.22)
	sb.shadow_size = 12
	sb.shadow_offset = Vector2(0, 6)
	card.add_theme_stylebox_override("panel", sb)

	var hit := Button.new()
	hit.flat = true
	hit.focus_mode = Control.FOCUS_NONE
	hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for st in ["normal", "hover", "pressed", "focus"]:
		hit.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	hit.pressed.connect(_open_slot_sheet.bind(slot))
	card.add_child(hit)

	var mc := MarginContainer.new()
	mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 16)
	card.add_child(mc)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 8)
	mc.add_child(vb)

	# White icon plate — pops against the tinted tile.
	var icon_card := PanelContainer.new()
	icon_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_card.custom_minimum_size = Vector2(128, 128)
	icon_card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var ic_sb := StyleBoxFlat.new()
	ic_sb.bg_color = Color.WHITE
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		ic_sb.set(r, 26)
	ic_sb.shadow_color = Color(ink.r, ink.g, ink.b, 0.18)
	ic_sb.shadow_size = 6
	ic_sb.shadow_offset = Vector2(0, 3)
	icon_card.add_theme_stylebox_override("panel", ic_sb)
	vb.add_child(icon_card)
	var ic_mc := MarginContainer.new()
	ic_mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		ic_mc.add_theme_constant_override(s, 16)
	icon_card.add_child(ic_mc)
	var icon := CozyGameIcon.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.game_name = meta.name
	icon.ink = ink
	icon.deep = deep
	ic_mc.add_child(icon)

	var name_lbl := Label.new()
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_lbl.text = meta.name.capitalize()
	name_lbl.add_theme_font_size_override("font_size", 30)
	name_lbl.add_theme_color_override("font_color", deep)
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(name_lbl)
	return card


# Big segmented Classic/Chaos toggle — the one gameplay decision that matters
# before a run, so it gets prime real estate. Difficulty and lives live in the
# gear options sheet.
func _build_mode_toggle(parent: Node) -> void:
	var track := PanelContainer.new()
	track.custom_minimum_size = Vector2(0, 112)
	var t_sb := StyleBoxFlat.new()
	t_sb.bg_color = Color(1, 1, 1, 0.35)
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		t_sb.set(r, 30)
	track.add_theme_stylebox_override("panel", t_sb)
	parent.add_child(track)

	var tmc := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		tmc.add_theme_constant_override(s, 10)
	track.add_child(tmc)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	tmc.add_child(row)

	var descs := ["one game at a time", "all four at once!"]
	var accents := [Palette.Q_MINT_INK, Palette.Q_ROSE_INK]
	var deeps := [Palette.Q_MINT_DEEP, Palette.Q_ROSE_DEEP]

	# Self-updating: tapping restyles the two chips in place — no tab rebuild.
	var panels: Array[PanelContainer] = []
	var name_labels: Array[Label] = []
	var desc_labels: Array[Label] = []
	var apply := func(active: int) -> void:
		for i in panels.size():
			var on: bool = i == active
			var c_sb := StyleBoxFlat.new()
			c_sb.bg_color = accents[i] if on else Color(0, 0, 0, 0)
			for r in ["corner_radius_top_left", "corner_radius_top_right",
					"corner_radius_bottom_left", "corner_radius_bottom_right"]:
				c_sb.set(r, 22)
			if on:
				c_sb.border_color = deeps[i]
				c_sb.border_width_bottom = 6
			panels[i].add_theme_stylebox_override("panel", c_sb)
			name_labels[i].add_theme_color_override("font_color",
					Color.WHITE if on else Palette.INK_MUTED)
			desc_labels[i].add_theme_color_override("font_color",
					Color(1, 1, 1, 0.85) if on else Palette.INK_FAINT)

	for i in MODE_LABELS.size():
		var chip := Button.new()
		chip.flat = true
		chip.focus_mode = Control.FOCUS_NONE
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for st in ["normal", "hover", "pressed", "focus"]:
			chip.add_theme_stylebox_override(st, StyleBoxEmpty.new())
		var chip_panel := PanelContainer.new()
		chip_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		chip_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(chip_panel)
		var cvb := VBoxContainer.new()
		cvb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cvb.alignment = BoxContainer.ALIGNMENT_CENTER
		cvb.add_theme_constant_override("separation", 0)
		chip_panel.add_child(cvb)
		var name_l := Label.new()
		name_l.text = MODE_LABELS[i].capitalize()
		name_l.add_theme_font_size_override("font_size", 34)
		name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cvb.add_child(name_l)
		var desc_l := Label.new()
		desc_l.text = descs[i]
		desc_l.add_theme_font_size_override("font_size", 20)
		desc_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cvb.add_child(desc_l)
		panels.append(chip_panel)
		name_labels.append(name_l)
		desc_labels.append(desc_l)
		var mode_idx := i
		chip.pressed.connect(func() -> void:
			if _mode == mode_idx:
				return
			AudioManager.play_sfx("tap")
			_mode = mode_idx
			apply.call(mode_idx)
		)
		row.add_child(chip)
	apply.call(_mode)


# Giant candy PLAY button with shine sweep + idle breathing.
func _build_play_cta(parent: Node) -> void:
	var btn := CandyButton.new("▶  PLAY",
			Palette.A_TOP, Palette.A_BOT, Palette.A_EDGE)
	btn.label_size = 68
	btn.shine = true
	btn.radius = 40.0
	btn.custom_minimum_size = Vector2(0, 184)
	btn.pressed.connect(_on_start_press)
	parent.add_child(btn)
	# Idle breathing — a slow, subtle scale pulse that draws the eye to the CTA.
	btn.resized.connect(func() -> void: btn.pivot_offset = btn.size / 2.0)
	var pulse := btn.create_tween().set_loops()
	pulse.tween_property(btn, "scale", Vector2(1.012, 1.012), 0.9) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	pulse.tween_property(btn, "scale", Vector2.ONE, 0.9) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


# Compact two-line config pill — label on top, value below, accent dot left.
func _make_cta_config_pill(label: String, value: String, accent: Color,
		options: Array, current_idx: int, on_pick: Callable) -> Control:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(0, 92)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 22)
	sb.border_color = Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		sb.set(side, 2)
	card.add_theme_stylebox_override("panel", sb)

	var hit := Button.new()
	hit.flat = true
	hit.focus_mode = Control.FOCUS_NONE
	hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for st in ["normal", "hover", "pressed", "focus"]:
		hit.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	hit.pressed.connect(_open_config_popup.bind(card, accent, options, current_idx, on_pick))
	card.add_child(hit)

	var mc := MarginContainer.new()
	mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mc.add_theme_constant_override("margin_left", 16)
	mc.add_theme_constant_override("margin_right", 16)
	mc.add_theme_constant_override("margin_top", 10)
	mc.add_theme_constant_override("margin_bottom", 10)
	card.add_child(mc)

	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 12)
	mc.add_child(hb)

	var dot := ColorRect.new()
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot.color = accent
	dot.custom_minimum_size = Vector2(14, 14)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(dot)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 0)
	hb.add_child(vb)

	var cap := Label.new()
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap.text = label
	cap.add_theme_font_size_override("font_size", 16)
	cap.add_theme_color_override("font_color", Palette.INK_FAINT)
	vb.add_child(cap)
	var val := Label.new()
	val.mouse_filter = Control.MOUSE_FILTER_IGNORE
	val.text = value
	val.add_theme_font_size_override("font_size", 24)
	val.add_theme_color_override("font_color", Palette.INK)
	val.clip_text = true
	vb.add_child(val)
	return card


# Legacy top-bar builder retained for backwards-compat with old callers (none
# in-tree; kept as a stub so any future reference doesn't crash).
func _build_top_bar(parent: Node) -> void:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 14)
	parent.add_child(hb)

	# Sparkle + wordmark.
	var left := HBoxContainer.new()
	left.add_theme_constant_override("separation", 12)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(left)

	var sp := Sparkle.new()
	sp.color = Palette.Q_AMBER_INK
	sp.custom_minimum_size = Vector2(40, 40)
	sp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	left.add_child(sp)

	var wm := Label.new()
	wm.text = "Juggle"
	wm.add_theme_font_size_override("font_size", 64)
	wm.add_theme_color_override("font_color", Palette.INK)
	left.add_child(wm)

	# Gear button — opens the OptionsSheet.
	hb.add_child(_make_gear_button())

	# BEST chip — gold-bordered pill.
	hb.add_child(_make_best_chip())


func _make_gear_button() -> Button:
	var btn := Button.new()
	btn.text = ""
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(98, 98)
	var mk := func(fill: Color) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				"corner_radius_bottom_left", "corner_radius_bottom_right"]:
			s.set(r, 24)
		s.border_color = Palette.HAIRLINE
		for side in ["border_width_left", "border_width_top",
				"border_width_right"]:
			s.set(side, 3)
		s.border_width_bottom = 5
		return s
	btn.add_theme_stylebox_override("normal",  mk.call(Palette.CARD))
	btn.add_theme_stylebox_override("hover",   mk.call(Color("fff5e8")))
	btn.add_theme_stylebox_override("pressed", mk.call(Color("f4e5d2")))
	btn.pressed.connect(_open_options_sheet)
	# Gear glyph overlay.
	var gear := GearGlyph.new()
	gear.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	gear.offset_left = 20
	gear.offset_top = 20
	gear.offset_right = -20
	gear.offset_bottom = -20
	gear.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(gear)
	return btn


class GearGlyph extends Control:
	var color: Color = Color("8a6f5a")

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var cx := w * 0.5
		var cy := h * 0.5
		var sw: float = min(w, h) * 0.12
		# Centre ring.
		draw_arc(Vector2(cx, cy), min(w, h) * 0.22, 0, TAU, 36, color, sw, true)
		# Eight teeth — short radial bars around the rim.
		var r1: float = min(w, h) * 0.34
		var r2: float = min(w, h) * 0.46
		for i in 8:
			var a: float = TAU * (float(i) / 8.0)
			var dir := Vector2(cos(a), sin(a))
			draw_line(Vector2(cx + dir.x * r1, cy + dir.y * r1),
					Vector2(cx + dir.x * r2, cy + dir.y * r2), color, sw, true)


func _make_best_chip() -> Control:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("fff6e2")
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 999)
	sb.border_color = Color(Palette.GOLD.r, Palette.GOLD.g, Palette.GOLD.b, 0.65)
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		sb.set(side, 3)
	card.add_theme_stylebox_override("panel", sb)

	var mc := MarginContainer.new()
	mc.add_theme_constant_override("margin_left", 22)
	mc.add_theme_constant_override("margin_right", 26)
	mc.add_theme_constant_override("margin_top", 14)
	mc.add_theme_constant_override("margin_bottom", 14)
	card.add_child(mc)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	mc.add_child(hb)

	var star := Sparkle.new()
	star.color = Palette.GOLD
	star.custom_minimum_size = Vector2(28, 28)
	star.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(star)

	var cap := Label.new()
	cap.text = "BEST"
	cap.add_theme_font_size_override("font_size", 22)
	cap.add_theme_color_override("font_color", Palette.INK_FAINT)
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(cap)

	var val := Label.new()
	val.text = str(GameState.best_score)
	val.add_theme_font_size_override("font_size", 36)
	val.add_theme_color_override("font_color", Palette.INK)
	val.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(val)

	return card


# ── Lineup section ──────────────────────────────────────────────────────────

func _build_lineup_section(parent: Node) -> void:
	var heading := HBoxContainer.new()
	heading.add_theme_constant_override("separation", 8)
	parent.add_child(heading)
	var t := Label.new()
	t.text = "Today's lineup"
	t.add_theme_font_size_override("font_size", 44)
	t.add_theme_color_override("font_color", Palette.INK)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(t)
	var hint := Label.new()
	hint.text = "tap a tile to swap"
	hint.add_theme_font_size_override("font_size", 26)
	hint.add_theme_color_override("font_color", Palette.INK_FAINT)
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	heading.add_child(hint)

	# 2×2 grid of LineupTile buttons. Active 4 are the first NUM_ACTIVE_SLOTS
	# entries of _order; tapping a tile opens the SlotSheet for that slot.
	# GridContainer columns only expand when the cells themselves carry
	# SIZE_EXPAND_FILL — without it the grid shrinks to content (the bug
	# behind "tiles only fill half the width"). We set the flag on the grid
	# AND each tile so both axes distribute properly.
	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 22)
	grid.add_theme_constant_override("v_separation", 22)
	parent.add_child(grid)
	for slot in NUM_ACTIVE_SLOTS:
		if slot >= _order.size():
			continue
		var tile := _make_lineup_tile(slot, MG_META[_order[slot]])
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(tile)


# Tappable lineup tile — coloured card with the slot #, game icon, name, and
# intensity badge. The full card is the tap target via a transparent Button.
func _make_lineup_tile(slot: int, meta: Dictionary) -> Control:
	var q: Dictionary = Palette.quad(meta.quad)
	var ink: Color = q.ink
	var deep: Color = q.deep
	var fill: Color = q.fill

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(0, 360)
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 28)
	sb.border_color = Color(ink.r, ink.g, ink.b, 0.25)
	for side in ["border_width_left", "border_width_top",
			"border_width_right"]:
		sb.set(side, 2)
	sb.border_width_bottom = 8  # cozy bottom "lip"
	card.add_theme_stylebox_override("panel", sb)

	# Full-tile tap target.
	var hit := Button.new()
	hit.flat = true
	hit.focus_mode = Control.FOCUS_NONE
	hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for st in ["normal", "hover", "pressed", "focus"]:
		hit.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	hit.pressed.connect(_open_slot_sheet.bind(slot))
	card.add_child(hit)

	var mc := MarginContainer.new()
	mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 22)
	card.add_child(mc)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 26)
	mc.add_child(vb)

	# Top row — icon tile + intensity badge.
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_theme_constant_override("separation", 10)
	vb.add_child(top)

	# Icon tile (white square with the sticker glyph inside).
	var icon_card := PanelContainer.new()
	icon_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_card.custom_minimum_size = Vector2(112, 112)
	var ic_sb := StyleBoxFlat.new()
	ic_sb.bg_color = Color.WHITE
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		ic_sb.set(r, 24)
	ic_sb.shadow_color = Color(ink.r, ink.g, ink.b, 0.16)
	ic_sb.shadow_size = 6
	ic_sb.shadow_offset = Vector2(0, 3)
	icon_card.add_theme_stylebox_override("panel", ic_sb)
	top.add_child(icon_card)
	var ic_mc := MarginContainer.new()
	ic_mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		ic_mc.add_theme_constant_override(s, 14)
	icon_card.add_child(ic_mc)
	var icon := CozyGameIcon.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.game_name = meta.name
	icon.ink = ink
	icon.deep = deep
	ic_mc.add_child(icon)

	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)

	# Intensity badge — small solid pill, ink-coloured, white text.
	var badge := _make_intensity_badge(SLOT_INTENSITY[slot], ink)
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(badge)

	# Slot # caption.
	var slot_lbl := Label.new()
	slot_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot_lbl.text = "SLOT %d" % (slot + 1)
	slot_lbl.add_theme_font_size_override("font_size", 22)
	slot_lbl.add_theme_color_override("font_color", Color(ink.r, ink.g, ink.b, 0.75))
	vb.add_child(slot_lbl)

	# Game name — fat display weight in the quad's deep tone.
	var name_lbl := Label.new()
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_lbl.text = meta.name.capitalize()
	name_lbl.add_theme_font_size_override("font_size", 56)
	name_lbl.add_theme_color_override("font_color", deep)
	vb.add_child(name_lbl)

	return card


func _make_intensity_badge(text: String, ink: Color) -> Control:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ink
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 14)
	card.add_theme_stylebox_override("panel", sb)
	var mc := MarginContainer.new()
	mc.add_theme_constant_override("margin_left", 16)
	mc.add_theme_constant_override("margin_right", 16)
	mc.add_theme_constant_override("margin_top", 6)
	mc.add_theme_constant_override("margin_bottom", 6)
	card.add_child(mc)
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 22)
	lbl.add_theme_color_override("font_color", Color.WHITE)
	mc.add_child(lbl)
	return card


# ── Config row — mode / diff / lives quick selectors ─────────────────────────

func _build_config_row(parent: Node) -> void:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 16)
	parent.add_child(hb)

	var mode_labels: Array = []
	for s in MODE_LABELS:
		mode_labels.append(s.capitalize())
	var diff_labels: Array = []
	for s in DIFF_LABELS:
		diff_labels.append(s.capitalize())
	var lives_options: Array = []
	for n in [1, 2, 3, 4, 5]:
		lives_options.append("%d %s" % [n, "life" if n == 1 else "lives"])

	var on_mode := func(idx: int) -> void: _mode = idx; _refresh_tab()
	var on_diff := func(idx: int) -> void: _difficulty = idx; _refresh_tab()
	var on_lives := func(idx: int) -> void: _lives = idx + 1; _refresh_tab()

	hb.add_child(_make_config_card("MODE", MODE_LABELS[_mode].capitalize(),
			Palette.Q_ROSE_INK, mode_labels, _mode, on_mode, "mode"))
	hb.add_child(_make_config_card("DIFF", DIFF_LABELS[_difficulty].capitalize(),
			Palette.Q_CORAL_INK, diff_labels, _difficulty, on_diff, "diff"))
	hb.add_child(_make_config_card("LIVES", str(_lives),
			Palette.HEART, lives_options, _lives - 1, on_lives, "lives"))


# Builds one ConfigDropdown card. Tapping opens a small popup menu just under
# the card with the available options; tapping an option sets it + closes.
func _make_config_card(label: String, value: String, accent: Color,
		options: Array, current_idx: int, on_pick: Callable, glyph: String) -> Control:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(0, 120)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 22)
	sb.border_color = Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		sb.set(side, 2)
	card.add_theme_stylebox_override("panel", sb)

	# Tap target.
	var hit := Button.new()
	hit.flat = true
	hit.focus_mode = Control.FOCUS_NONE
	hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for st in ["normal", "hover", "pressed", "focus"]:
		hit.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	hit.pressed.connect(_open_config_popup.bind(card, accent, options, current_idx, on_pick))
	card.add_child(hit)

	var mc := MarginContainer.new()
	mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 18)
	for s in ["margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 14)
	card.add_child(mc)

	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 14)
	mc.add_child(hb)

	# Coloured glyph tile.
	var glyph_card := PanelContainer.new()
	glyph_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glyph_card.custom_minimum_size = Vector2(60, 60)
	var g_sb := StyleBoxFlat.new()
	g_sb.bg_color = accent
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		g_sb.set(r, 16)
	g_sb.border_color = Palette.shade(accent)
	g_sb.border_width_bottom = 4
	glyph_card.add_theme_stylebox_override("panel", g_sb)
	hb.add_child(glyph_card)
	var g_mc := MarginContainer.new()
	g_mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		g_mc.add_theme_constant_override(s, 10)
	glyph_card.add_child(g_mc)
	var g_node := _make_config_glyph(glyph)
	g_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	g_mc.add_child(g_node)

	# Two-line label stack (CAPS label on top, value below).
	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 2)
	hb.add_child(vb)
	var cap := Label.new()
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap.text = label
	cap.add_theme_font_size_override("font_size", 18)
	cap.add_theme_color_override("font_color", Palette.INK_FAINT)
	vb.add_child(cap)
	var val := Label.new()
	val.mouse_filter = Control.MOUSE_FILTER_IGNORE
	val.text = value
	val.add_theme_font_size_override("font_size", 28)
	val.add_theme_color_override("font_color", Palette.INK)
	val.clip_text = true
	vb.add_child(val)

	# Chevron — small triangle pointing down.
	var chev := ChevronGlyph.new()
	chev.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chev.color = Palette.INK_FAINT
	chev.custom_minimum_size = Vector2(24, 24)
	chev.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(chev)
	return card


class ChevronGlyph extends Control:
	var color: Color = Color("8a6f5a")

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var pts := PackedVector2Array([
			Vector2(w * 0.18, h * 0.36),
			Vector2(w * 0.50, h * 0.66),
			Vector2(w * 0.82, h * 0.36),
		])
		draw_polyline(pts, color, max(2.0, w * 0.10), true)


# Tiny inline glyph for each config card. Pure 2D shapes — readable at 40px.
class ConfigGlyph extends Control:
	var kind: String = "mode"

	func _draw() -> void:
		var w := size.x
		var h := size.y
		match kind:
			"mode":
				# 2×2 white dots.
				var s: float = min(w, h) * 0.18
				for r in 2:
					for c in 2:
						var x: float = w * 0.30 + c * (s + 6)
						var y: float = h * 0.30 + r * (s + 6)
						draw_rect(Rect2(x, y, s, s), Color.WHITE)
			"diff":
				# 3 ascending bars.
				var bw: float = w * 0.16
				var heights: Array[float] = [0.42, 0.62, 0.82]
				for i in 3:
					var bh: float = h * heights[i]
					draw_rect(Rect2(w * 0.20 + i * (bw + 6), h - bh - 2, bw, bh), Color.WHITE)
			"lives":
				# Centred white heart — drawn directly so we don't instantiate
				# an unused PixelHeart node every redraw.
				_draw_heart(w, h)
			_:
				pass

	func _draw_heart(w: float, h: float) -> void:
		var cols := 7
		var rows := 6
		var cell: float = min(w / cols, h / rows)
		var ox: float = (w - cell * cols) * 0.5
		var oy: float = (h - cell * rows) * 0.5
		var pattern := [" XX XX ", "XXXXXXX", "XXXXXXX", " XXXXX ", "  XXX  ", "   X   "]
		for r in rows:
			for c in cols:
				if pattern[r][c] == "X":
					draw_rect(Rect2(ox + c * cell, oy + r * cell, cell + 0.5, cell + 0.5), Color.WHITE)


func _make_config_glyph(kind: String) -> Control:
	var g := ConfigGlyph.new()
	g.kind = kind
	return g


# ── Sign-in chip ────────────────────────────────────────────────────────────

func _build_signin_chip(parent: Node) -> void:
	if Supabase.is_signed_up():
		return
	var btn := Button.new()
	btn.text = "★  Save your scores — tap to sign in"
	btn.custom_minimum_size = Vector2(0, 84)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 26)
	btn.add_theme_color_override("font_color", Palette.Q_AMBER_DEEP)
	var mk := func(fill: Color) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				"corner_radius_bottom_left", "corner_radius_bottom_right"]:
			s.set(r, 18)
		s.border_color = Color(Palette.GOLD.r, Palette.GOLD.g, Palette.GOLD.b, 0.50)
		for side in ["border_width_left", "border_width_top",
				"border_width_right", "border_width_bottom"]:
			s.set(side, 2)
		return s
	btn.add_theme_stylebox_override("normal",  mk.call(Color("fff6e2")))
	btn.add_theme_stylebox_override("hover",   mk.call(Color("ffefcf")))
	btn.add_theme_stylebox_override("pressed", mk.call(Color("ffe5b3")))
	btn.pressed.connect(_open_sign_in_sheet)
	parent.add_child(btn)


# ── START button ───────────────────────────────────────────────────────────

func _build_start_button(parent: Node) -> void:
	var btn := CandyButton.new("▶  START",
			Palette.A_TOP, Palette.A_BOT, Palette.A_EDGE)
	btn.label_size = 56
	btn.pressed.connect(_on_start_press)
	parent.add_child(btn)


func _build_footer_note(parent: Node) -> void:
	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", 10)
	parent.add_child(hb)
	var sp := Sparkle.new()
	sp.color = Palette.Q_AMBER_INK
	sp.custom_minimum_size = Vector2(24, 24)
	sp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(sp)
	var lbl := Label.new()
	lbl.text = "Survive all four to earn more score"
	lbl.add_theme_font_size_override("font_size", 24)
	lbl.add_theme_color_override("font_color", Palette.INK_MUTED)
	hb.add_child(lbl)


# ═════════════════════════════════════════════════════════════════════════════
# Bottom sheets (slot picker, options) + config-card popup
# ═════════════════════════════════════════════════════════════════════════════

# Generic bottom sheet shell — dim backdrop + bottom-anchored card.
func _open_sheet(title: String, body_builder: Callable, height: float = 1200.0) -> Control:
	_close_sheet()
	var root := Control.new()
	root.position = Vector2.ZERO
	root.size = Vector2(SCREEN_W, SCREEN_H)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.z_index = 80
	add_child(root)
	_active_sheet = root

	var dim := ColorRect.new()
	dim.color = Color(0.29, 0.21, 0.15, 0.50)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(dim)
	dim.gui_input.connect(func(ev: InputEvent) -> void:
		if (ev is InputEventMouseButton and ev.pressed) \
				or (ev is InputEventScreenTouch and ev.pressed):
			_close_sheet()
	)

	# Bottom-anchored card.
	var sheet := Panel.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD
	sb.corner_radius_top_left = 48
	sb.corner_radius_top_right = 48
	sb.shadow_color = Color(0.29, 0.21, 0.15, 0.30)
	sb.shadow_size = 32
	sb.shadow_offset = Vector2(0, -16)
	sheet.add_theme_stylebox_override("panel", sb)
	sheet.size = Vector2(SCREEN_W, height)
	sheet.position = Vector2(0, SCREEN_H - sheet.size.y)
	sheet.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(sheet)

	var mc := MarginContainer.new()
	mc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 40)
	mc.add_theme_constant_override("margin_top", 24)
	mc.add_theme_constant_override("margin_bottom", 40)
	sheet.add_child(mc)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 20)
	mc.add_child(vb)

	# Drag handle (decorative).
	var grip := ColorRect.new()
	grip.color = Color("ecd9c2")
	grip.custom_minimum_size = Vector2(96, 10)
	grip.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vb.add_child(grip)

	if title != "":
		var t := Label.new()
		t.text = title
		t.add_theme_font_size_override("font_size", 40)
		t.add_theme_color_override("font_color", Palette.INK)
		t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vb.add_child(t)

	# Body content lives in its own container so selection changes can rebuild
	# it in place (no sheet re-open, no slide animation replay).
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 20)
	vb.add_child(body)
	body_builder.call(body)
	_sheet_body = body
	_sheet_builder = body_builder

	# Tween up from below for a soft sheet feel.
	sheet.position.y = SCREEN_H
	var tw := create_tween()
	tw.tween_property(sheet, "position:y", SCREEN_H - sheet.size.y, 0.22) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	return root


# Instantly rebuild the open sheet's body — used after a selection changes so
# highlights update without the whole sheet re-opening.
func _refresh_sheet() -> void:
	if not is_instance_valid(_sheet_body) or not _sheet_builder.is_valid():
		return
	for c in _sheet_body.get_children():
		_sheet_body.remove_child(c)
		c.queue_free()
	_sheet_builder.call(_sheet_body)


func _close_sheet() -> void:
	if is_instance_valid(_active_sheet):
		_active_sheet.queue_free()
	_active_sheet = null
	_sheet_body = null
	_sheet_builder = Callable()


# ── Slot swap sheet ────────────────────────────────────────────────────────

func _open_slot_sheet(slot: int) -> void:
	AudioManager.play_sfx("tap")
	var builder := func(parent: Node) -> void: _build_slot_sheet_body(parent, slot)
	_open_sheet("Pick a game for slot %d" % (slot + 1), builder, 1560.0)


func _build_slot_sheet_body(parent: Node, slot: int) -> void:
	# Subtitle row: intensity + current-pick chips for context above the grid.
	var sub := HBoxContainer.new()
	sub.alignment = BoxContainer.ALIGNMENT_CENTER
	sub.add_theme_constant_override("separation", 12)
	parent.add_child(sub)
	sub.add_child(_make_meta_chip("Intensity", SLOT_INTENSITY[slot]))
	sub.add_child(_make_meta_chip("Current", MG_META[_order[slot]].name.capitalize()))

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 24)
	parent.add_child(grid)

	var current_id: int = _order[slot]
	for meta in MG_META:
		grid.add_child(_make_slot_tile(meta, slot, current_id))

	var hint := Label.new()
	hint.text = "Picking a game already in your lineup swaps the two slots."
	hint.add_theme_font_size_override("font_size", 26)
	hint.add_theme_color_override("font_color", Palette.INK_MUTED)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(hint)


# Small label/value chip pill used in the slot sheet subtitle row.
func _make_meta_chip(key: String, value: String) -> Control:
	var chip := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD_INSET
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 18)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	chip.add_theme_stylebox_override("panel", sb)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	chip.add_child(hb)
	var k := Label.new()
	k.text = key.to_upper()
	k.add_theme_font_size_override("font_size", 20)
	k.add_theme_color_override("font_color", Palette.INK_FAINT)
	hb.add_child(k)
	var v := Label.new()
	v.text = value
	v.add_theme_font_size_override("font_size", 22)
	v.add_theme_color_override("font_color", Palette.INK)
	hb.add_child(v)
	return chip


func _make_slot_tile(meta: Dictionary, slot: int, current_id: int) -> Control:
	var q: Dictionary = Palette.quad(meta.quad)
	var ink: Color = q.ink
	var deep: Color = q.deep
	var fill: Color = q.fill

	# Selection state — is this the current game in this slot, or one of the
	# other active games (which would swap), or completely off-bench.
	var is_current: bool = current_id == meta.id
	var active_idx: int = _order.find(meta.id)
	var is_other_active: bool = active_idx >= 0 and active_idx < NUM_ACTIVE_SLOTS and not is_current

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(0, 380)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill if is_current else Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 30)
	sb.border_color = ink if is_current else Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		sb.set(side, 4 if is_current else 2)
	# Soft drop shadow — stronger on the current pick so it pops off the sheet.
	sb.shadow_color = Color(ink.r, ink.g, ink.b, 0.22) if is_current \
			else Color(0.29, 0.21, 0.15, 0.08)
	sb.shadow_size = 18 if is_current else 8
	sb.shadow_offset = Vector2(0, 6)
	card.add_theme_stylebox_override("panel", sb)

	var hit := Button.new()
	hit.flat = true
	hit.focus_mode = Control.FOCUS_NONE
	hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for st in ["normal", "hover", "pressed", "focus"]:
		hit.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	hit.pressed.connect(_on_slot_pick.bind(slot, meta.id))
	card.add_child(hit)

	var mc := MarginContainer.new()
	mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 24)
	card.add_child(mc)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 18)
	mc.add_child(vb)

	# White icon tile centred.
	var ic_card := PanelContainer.new()
	ic_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ic_card.custom_minimum_size = Vector2(150, 150)
	ic_card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var ic_sb := StyleBoxFlat.new()
	ic_sb.bg_color = Color.WHITE if not is_current else Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		ic_sb.set(r, 34)
	ic_card.add_theme_stylebox_override("panel", ic_sb)
	vb.add_child(ic_card)
	var ic_mc := MarginContainer.new()
	ic_mc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		ic_mc.add_theme_constant_override(s, 18)
	ic_card.add_child(ic_mc)
	var icon := CozyGameIcon.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.game_name = meta.name
	icon.ink = ink
	icon.deep = deep
	ic_mc.add_child(icon)

	var name_lbl := Label.new()
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_lbl.text = meta.name.capitalize()
	name_lbl.add_theme_font_size_override("font_size", 38)
	name_lbl.add_theme_color_override("font_color", deep if is_current else Palette.INK)
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(name_lbl)

	# State chip pill — CURRENT / SWAP / TAP TO USE.
	var state_text: String
	var chip_fill: Color
	var chip_ink: Color
	if is_current:
		state_text = "CURRENT"
		chip_fill = ink
		chip_ink = Palette.CARD
	elif is_other_active:
		state_text = "SWAP"
		chip_fill = Palette.Q_AMBER_FILL
		chip_ink = Palette.Q_AMBER_DEEP
	else:
		state_text = "TAP TO USE"
		chip_fill = Palette.CARD_INSET
		chip_ink = Palette.INK_MUTED
	var st_chip := PanelContainer.new()
	st_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	st_chip.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var st_sb := StyleBoxFlat.new()
	st_sb.bg_color = chip_fill
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		st_sb.set(r, 20)
	st_sb.content_margin_left = 18
	st_sb.content_margin_right = 18
	st_sb.content_margin_top = 8
	st_sb.content_margin_bottom = 8
	st_chip.add_theme_stylebox_override("panel", st_sb)
	var st_lbl := Label.new()
	st_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	st_lbl.text = state_text
	st_lbl.add_theme_font_size_override("font_size", 22)
	st_lbl.add_theme_color_override("font_color", chip_ink)
	st_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	st_chip.add_child(st_lbl)
	vb.add_child(st_chip)

	return card


func _on_slot_pick(slot: int, picked_id: int) -> void:
	AudioManager.play_sfx("tap")
	if _order[slot] == picked_id:
		_close_sheet()
		return
	var existing: int = _order.find(picked_id)
	# Swap rule: if the picked game is already in the active lineup, swap the
	# two slots. Otherwise move the picked game in and bump the previous one
	# out to the bench (back of the order array).
	if existing >= 0:
		var a: int = _order[slot]
		_order[slot] = _order[existing]
		_order[existing] = a
	else:
		# Remove picked from wherever it is, then insert at slot. The previous
		# occupant gets pushed to the back of the canonical order.
		var prev: int = _order[slot]
		_order.remove_at(_order.find(picked_id))
		_order[slot] = picked_id
		# Ensure prev still exists in the list (it shouldn't be in twice).
		if prev not in _order:
			_order.append(prev)
	_close_sheet()
	_refresh_tab()


# ── Options sheet (sound + tutorials) ──────────────────────────────────────

func _open_options_sheet() -> void:
	AudioManager.play_sfx("tap")
	var builder := func(parent: Node) -> void: _build_options_sheet_body(parent)
	_open_sheet("Options", builder)


func _build_options_sheet_body(parent: Node) -> void:
	var on_sound := func(v: bool) -> void:
		_sound = v
		GameState.sound_enabled = v
		AudioManager.set_muted(not v)
		AudioManager.play_sfx("tap")
	var on_tut := func(v: bool) -> void:
		_tutorials = v
		AudioManager.play_sfx("tap")
	parent.add_child(_make_options_row("Sound", "Music and sound effects",
			Palette.Q_MINT_INK, "sound", _sound, on_sound))
	parent.add_child(_make_options_row("Tutorials", "Show a how-to on each new game",
			Palette.Q_AMBER_INK, "tut", _tutorials, on_tut))

	# Run setup — difficulty + lives segmented pickers (moved here from the
	# Play tab so the landing screen stays clean). The segmented rows restyle
	# themselves; nothing to rebuild.
	var sep := Control.new()
	sep.custom_minimum_size = Vector2(0, 8)
	parent.add_child(sep)
	var on_diff := func(i: int) -> void: _difficulty = i
	var on_lives := func(i: int) -> void: _lives = i + 1
	parent.add_child(_make_segmented("DIFFICULTY", DIFF_LABELS, _difficulty,
			Palette.Q_CORAL_INK, on_diff))
	parent.add_child(_make_segmented("LIVES", ["1", "2", "3", "4", "5"], _lives - 1,
			Palette.HEART, on_lives))


func _make_options_row(title: String, sub: String, accent: Color, glyph: String,
		value: bool, on_change: Callable) -> Control:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 18)
	hb.custom_minimum_size = Vector2(0, 116)

	# Coloured glyph tile.
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(88, 88)
	var sb := StyleBoxFlat.new()
	sb.bg_color = accent
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 22)
	sb.border_color = Palette.shade(accent)
	sb.border_width_bottom = 5
	card.add_theme_stylebox_override("panel", sb)
	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 16)
	card.add_child(mc)
	# Inline glyph.
	if glyph == "sound":
		var spk := SpeakerGlyph.new()
		spk.color = Color.WHITE
		mc.add_child(spk)
	else:
		var q := Label.new()
		q.text = "?"
		q.add_theme_font_size_override("font_size", 56)
		q.add_theme_color_override("font_color", Color.WHITE)
		q.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		q.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		mc.add_child(q)
	hb.add_child(card)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 2)
	hb.add_child(vb)
	var t := Label.new()
	t.text = title
	t.add_theme_font_size_override("font_size", 32)
	t.add_theme_color_override("font_color", Palette.INK)
	vb.add_child(t)
	var s_lbl := Label.new()
	s_lbl.text = sub
	s_lbl.add_theme_font_size_override("font_size", 22)
	s_lbl.add_theme_color_override("font_color", Palette.INK_MUTED)
	vb.add_child(s_lbl)

	var toggle := ToggleSwitch.new()
	toggle.on = value
	toggle.custom_minimum_size = Vector2(140, 64)
	toggle.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	toggle.toggled.connect(on_change)
	hb.add_child(toggle)

	return hb


class SpeakerGlyph extends Control:
	var color: Color = Color.WHITE

	func _draw() -> void:
		var w := size.x
		var h := size.y
		draw_rect(Rect2(w * 0.10, h * 0.38, w * 0.18, h * 0.24), color)
		var pts := PackedVector2Array([
			Vector2(w * 0.28, h * 0.38),
			Vector2(w * 0.50, h * 0.18),
			Vector2(w * 0.50, h * 0.82),
			Vector2(w * 0.28, h * 0.62),
		])
		draw_colored_polygon(pts, color)
		draw_arc(Vector2(w * 0.52, h * 0.50), w * 0.16, -PI / 4, PI / 4, 16, color, w * 0.05, true)
		draw_arc(Vector2(w * 0.52, h * 0.50), w * 0.26, -PI / 4, PI / 4, 18, color, w * 0.05, true)


# ── Config-card popup (mode / diff / lives dropdown) ───────────────────────

func _open_config_popup(anchor: Control, accent: Color, options: Array, current_idx: int,
		on_pick: Callable) -> void:
	AudioManager.play_sfx("tap")
	_close_sheet()

	var root := Control.new()
	root.position = Vector2.ZERO
	root.size = Vector2(SCREEN_W, SCREEN_H)
	root.z_index = 90
	add_child(root)
	_active_sheet = root

	# Invisible dismiss layer behind the popup.
	var dismiss := Control.new()
	dismiss.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dismiss.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(dismiss)
	dismiss.gui_input.connect(func(ev: InputEvent) -> void:
		if (ev is InputEventMouseButton and ev.pressed) \
				or (ev is InputEventScreenTouch and ev.pressed):
			_close_sheet()
	)

	# Popup card positioned just under the anchor.
	var anchor_rect: Rect2 = anchor.get_global_rect()
	var pop := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 20)
	sb.border_color = Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		sb.set(side, 2)
	sb.shadow_color = Color(0.84, 0.51, 0.27, 0.35)
	sb.shadow_size = 24
	sb.shadow_offset = Vector2(0, 8)
	pop.add_theme_stylebox_override("panel", sb)
	pop.position = Vector2(anchor_rect.position.x, anchor_rect.position.y + anchor_rect.size.y + 12)
	pop.custom_minimum_size = Vector2(anchor_rect.size.x, 0)
	root.add_child(pop)

	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 10)
	pop.add_child(mc)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	mc.add_child(vb)

	for i in options.size():
		var on: bool = i == current_idx
		var opt_btn := Button.new()
		opt_btn.text = "  " + options[i]
		opt_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		opt_btn.custom_minimum_size = Vector2(0, 76)
		opt_btn.focus_mode = Control.FOCUS_NONE
		opt_btn.add_theme_font_size_override("font_size", 28)
		opt_btn.add_theme_color_override("font_color", Color.WHITE if on else Palette.INK)
		var mk := func(fill: Color, want_shade: bool) -> StyleBoxFlat:
			var s := StyleBoxFlat.new()
			s.bg_color = fill
			for r in ["corner_radius_top_left", "corner_radius_top_right",
					"corner_radius_bottom_left", "corner_radius_bottom_right"]:
				s.set(r, 16)
			if want_shade:
				s.border_color = Palette.shade(fill)
				s.border_width_bottom = 4
			s.content_margin_left = 14
			s.content_margin_right = 14
			return s
		if on:
			for st in ["normal", "hover", "pressed"]:
				opt_btn.add_theme_stylebox_override(st, mk.call(accent, true))
		else:
			opt_btn.add_theme_stylebox_override("normal",  mk.call(Color(0, 0, 0, 0), false))
			opt_btn.add_theme_stylebox_override("hover",   mk.call(Palette.CARD_INSET, false))
			opt_btn.add_theme_stylebox_override("pressed", mk.call(Color("f4e5d2"), false))
		var on_press := func() -> void:
			_close_sheet()
			on_pick.call(i)
		opt_btn.pressed.connect(on_press)
		vb.add_child(opt_btn)


# ═════════════════════════════════════════════════════════════════════════════
# BOARD tab — leaderboard with a polished hero, segmented mode/difficulty
# filters, a podium for the top 3, and styled rank rows. Data comes from
# Supabase.fetch_top; the player's own row is highlighted with a coral accent.
# ═════════════════════════════════════════════════════════════════════════════

func _build_board_tab() -> void:
	var col := VBoxContainer.new()
	col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	col.offset_left = SAFE_PAD
	col.offset_right = -SAFE_PAD
	col.offset_top = SAFE_PAD
	col.offset_bottom = -SAFE_PAD
	col.add_theme_constant_override("separation", 20)
	_content_holder.add_child(col)

	# Title row — trophy + outlined title directly on the sunset, no wrapper.
	col.add_child(_make_board_hero())

	# Segmented filter pills — single tidy card containing two segmented rows
	# (Mode / Difficulty) instead of two separate full-width chip rows.
	col.add_child(_make_board_filter_card())

	# Podium — ALWAYS present. Ghost pedestals until data arrives, so the tab
	# reads as a stage waiting for champions instead of an empty box.
	_board_podium = VBoxContainer.new()
	col.add_child(_board_podium)
	_board_podium.add_child(_make_podium({}, {}, {}))

	_board_status = Label.new()
	_board_status.text = "Loading scores…"
	_board_status.add_theme_font_size_override("font_size", 26)
	_board_status.add_theme_color_override("font_color", Color(1, 1, 1, 0.9))
	_board_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_board_status)

	# Ranks 4+ — floating row cards in a bare scroll, no wrapper surface.
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	col.add_child(scroll)

	_board_rows = VBoxContainer.new()
	_board_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_board_rows.add_theme_constant_override("separation", 14)
	scroll.add_child(_board_rows)

	_fetch_board()
	_animate_tab_in(col)


# Clear the rows, show the loading state, and (re)fetch — the only thing a
# board filter change needs to do. Generation token blocks stale callbacks
# if the user rapid-taps mode/diff chips.
func _fetch_board() -> void:
	if is_instance_valid(_board_status):
		_board_status.text = "Loading scores…"
		_board_status.visible = true
	if is_instance_valid(_board_rows):
		for c in _board_rows.get_children():
			_board_rows.remove_child(c)
			c.queue_free()
	_board_gen += 1
	var my_gen: int = _board_gen
	Supabase.fetch_top(_mode, _difficulty, 20,
			func(rows: Array) -> void: _on_board_scores(rows, my_gen))


# Title row directly on the sunset — gold trophy disc + big outlined title.
func _make_board_hero() -> Control:
	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", 20)

	var trophy_wrap := PanelContainer.new()
	trophy_wrap.custom_minimum_size = Vector2(92, 92)
	trophy_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var t_sb := StyleBoxFlat.new()
	t_sb.bg_color = Palette.GOLD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		t_sb.set(r, 46)
	t_sb.border_color = Palette.GOLD_DEEP
	t_sb.border_width_bottom = 6
	trophy_wrap.add_theme_stylebox_override("panel", t_sb)
	hb.add_child(trophy_wrap)
	var trophy := TrophyGlyph.new()
	trophy.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	trophy.offset_left = 18
	trophy.offset_right = -18
	trophy.offset_top = 18
	trophy.offset_bottom = -18
	trophy_wrap.add_child(trophy)

	var title := Label.new()
	title.text = "Leaderboard"
	title.add_theme_font_size_override("font_size", 68)
	title.add_theme_color_override("font_color", Palette.INK)
	title.add_theme_color_override("font_outline_color", Color(1, 1, 1, 0.85))
	title.add_theme_constant_override("outline_size", 14)
	title.add_theme_color_override("font_shadow_color", Color(0.55, 0.22, 0.10, 0.30))
	title.add_theme_constant_override("shadow_offset_y", 6)
	hb.add_child(title)
	return hb


# Trophy silhouette — cup with handles and base.
class TrophyGlyph extends Control:
	func _draw() -> void:
		var w := size.x
		var h := size.y
		var c := Color("8a5a0c")
		# Cup body — rounded trapezoid.
		var cup := PackedVector2Array([
			Vector2(w * 0.22, h * 0.10),
			Vector2(w * 0.78, h * 0.10),
			Vector2(w * 0.66, h * 0.62),
			Vector2(w * 0.34, h * 0.62),
		])
		draw_colored_polygon(cup, c)
		# Side handles — small ear shapes.
		draw_arc(Vector2(w * 0.18, h * 0.28), h * 0.12, PI * 0.5, PI * 1.5, 18, c, max(3.0, h * 0.05), true)
		draw_arc(Vector2(w * 0.82, h * 0.28), h * 0.12, PI * 1.5, PI * 2.5, 18, c, max(3.0, h * 0.05), true)
		# Stem.
		draw_rect(Rect2(w * 0.44, h * 0.62, w * 0.12, h * 0.16), c)
		# Base.
		_rrect_block(Rect2(w * 0.28, h * 0.78, w * 0.44, h * 0.14), h * 0.04, c)
		# Highlight on the cup interior.
		var hl := PackedVector2Array([
			Vector2(w * 0.30, h * 0.18),
			Vector2(w * 0.42, h * 0.18),
			Vector2(w * 0.40, h * 0.55),
			Vector2(w * 0.34, h * 0.55),
		])
		draw_colored_polygon(hl, Color(1, 1, 1, 0.30))

	func _rrect_block(rect: Rect2, radius: float, fill: Color) -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				"corner_radius_bottom_left", "corner_radius_bottom_right"]:
			sb.set(r, int(radius))
		draw_style_box(sb, rect)


# Cream card holding two segmented filter rows (Mode + Difficulty). Visually
# tighter than the prior two-row stack — both filters live in one surface.
func _make_board_filter_card() -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _cozy_card_sb(22))
	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 14)
	for s in ["margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 14)
	card.add_child(mc)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	mc.add_child(vb)

	# Segmented rows restyle themselves; a filter change only refetches data.
	var on_board_mode := func(i: int) -> void:
		_mode = i
		_fetch_board()
	var on_board_diff := func(i: int) -> void:
		_difficulty = i
		_fetch_board()
	vb.add_child(_make_segmented("MODE", MODE_LABELS, _mode, Palette.Q_ROSE_INK, on_board_mode))
	vb.add_child(_make_segmented("DIFFICULTY", DIFF_LABELS, _difficulty, Palette.Q_CORAL_INK, on_board_diff))
	return card


# Single segmented control — a small CAPS label followed by an inset row of
# pills. SELF-UPDATING: tapping a pill restyles the row in place and then
# calls on_pick — callers never need to rebuild anything.
func _make_segmented(caption: String, labels: Array, active_idx: int,
		accent: Color, on_pick: Callable) -> Control:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)

	var cap := Label.new()
	cap.text = caption
	cap.add_theme_font_size_override("font_size", 18)
	cap.add_theme_color_override("font_color", Palette.INK_FAINT)
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cap.custom_minimum_size = Vector2(140, 0)
	hb.add_child(cap)

	# Inset track.
	var track := PanelContainer.new()
	track.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var t_sb := StyleBoxFlat.new()
	t_sb.bg_color = Palette.CARD_INSET
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		t_sb.set(r, 22)
	track.add_theme_stylebox_override("panel", t_sb)
	hb.add_child(track)
	var tmc := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		tmc.add_theme_constant_override(s, 6)
	track.add_child(tmc)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	tmc.add_child(row)

	var mk := func(fill: Color, edge: bool) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				"corner_radius_bottom_left", "corner_radius_bottom_right"]:
			s.set(r, 18)
		if edge:
			s.border_color = Palette.shade(fill)
			s.border_width_bottom = 4
		return s

	var chips: Array[Button] = []
	var apply := func(active: int) -> void:
		for i in chips.size():
			var chip: Button = chips[i]
			var on: bool = i == active
			chip.add_theme_color_override("font_color",
					Color.WHITE if on else Palette.INK_MUTED)
			if on:
				for st in ["normal", "hover", "pressed"]:
					chip.add_theme_stylebox_override(st, mk.call(accent, true))
			else:
				chip.add_theme_stylebox_override("normal",  mk.call(Color(0, 0, 0, 0), false))
				chip.add_theme_stylebox_override("hover",   mk.call(Palette.CARD, false))
				chip.add_theme_stylebox_override("pressed", mk.call(Color("f4e5d2"), false))

	var current: Array[int] = [active_idx]
	for i in labels.size():
		var chip := Button.new()
		chip.text = labels[i].capitalize()
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chip.custom_minimum_size = Vector2(0, 62)
		chip.focus_mode = Control.FOCUS_NONE
		chip.add_theme_font_size_override("font_size", 24)
		var idx := i
		chip.pressed.connect(func() -> void:
			if current[0] == idx:
				return
			current[0] = idx
			AudioManager.play_sfx("tap")
			apply.call(idx)
			on_pick.call(idx)
		)
		chips.append(chip)
		row.add_child(chip)
	apply.call(active_idx)
	return hb


func _on_board_scores(rows: Array, gen: int) -> void:
	# Stale-callback guard — gen must still be the latest.
	if gen != _board_gen or not is_instance_valid(_board_rows):
		return
	for c in _board_rows.get_children():
		c.queue_free()

	var typed_rows: Array = []
	for row in rows:
		if row is Dictionary:
			typed_rows.append(row)

	# Podium always shows — real champions fill the pedestals as they exist,
	# ghosts hold the empty spots.
	if is_instance_valid(_board_podium):
		for c in _board_podium.get_children():
			c.queue_free()
		_board_podium.add_child(_make_podium(
			typed_rows[0] if typed_rows.size() > 0 else {},
			typed_rows[1] if typed_rows.size() > 1 else {},
			typed_rows[2] if typed_rows.size() > 2 else {},
		))

	if typed_rows.is_empty():
		_board_status.text = "No scores yet — be the first on the board!"
		_board_status.visible = true
		return
	_board_status.visible = false

	# Ranks 4+ flow as floating row cards.
	var rank := 4
	for row in typed_rows.slice(3):
		_board_rows.add_child(_make_score_row(rank, row))
		rank += 1
	_animate_tab_in(_board_rows)


# Three-column podium — silver (#2 left), gold (#1 centre, tallest), bronze
# (#3 right). Pedestals share a baseline so the podium reads as one block.
func _make_podium(first: Dictionary, second: Dictionary, third: Dictionary) -> Control:
	var wrap_panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	wrap_panel.add_theme_stylebox_override("panel", sb)
	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 4)
	for s in ["margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 6)
	wrap_panel.add_child(mc)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	mc.add_child(hb)
	hb.add_child(_make_podium_col(second, 2, Palette.SILVER, 130, 96))
	hb.add_child(_make_podium_col(first, 1, Palette.GOLD, 180, 120))
	hb.add_child(_make_podium_col(third, 3, Palette.BRONZE, 100, 88))
	return wrap_panel


func _make_podium_col(row: Dictionary, rank: int, color: Color,
		pedestal_h: int, dot_size: int) -> Control:
	var is_ghost: bool = row.is_empty()
	var display_name: String = row.get("player_name", "?")
	var score_val: int = int(row.get("score", 0))
	var is_me: bool = not is_ghost and row.get("user_id", "") == Supabase.user_id
	# Pick a quad colour based on the rank — gives each pedestal a distinct
	# mascot tint without needing per-row metadata.
	var quads := ["coral", "amber", "rose", "mint"]
	var q: Dictionary = Palette.quad(quads[rank % quads.size()])

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.alignment = BoxContainer.ALIGNMENT_END
	vb.add_theme_constant_override("separation", 4)

	# Tiny crown above gold (visible space reserved on the others so all
	# columns vertically align even without a crown). Fixed-size and centered —
	# stretching it across the column smears the shape.
	var crown_slot := CenterContainer.new()
	crown_slot.custom_minimum_size = Vector2(0, 44)
	vb.add_child(crown_slot)
	if rank == 1 and not is_ghost:
		var crown := CrownGlyph.new()
		crown.color = Palette.GOLD_DEEP
		crown.custom_minimum_size = Vector2(64, 40)
		crown_slot.add_child(crown)

	# Mascot dot in a coloured ring matching the medal.
	var dot_wrap := CenterContainer.new()
	vb.add_child(dot_wrap)
	var dot_ring := PanelContainer.new()
	dot_ring.custom_minimum_size = Vector2(dot_size + 16, dot_size + 16)
	var dr_sb := StyleBoxFlat.new()
	dr_sb.bg_color = Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		dr_sb.set(r, dot_size)
	dr_sb.border_color = color
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		dr_sb.set(side, 4)
	dot_ring.add_theme_stylebox_override("panel", dr_sb)
	dot_wrap.add_child(dot_ring)
	var dot := MascotDot.new()
	dot.q_fill = Color(1, 1, 1, 0.45) if is_ghost else q.fill
	dot.q_ink = Color(1, 1, 1, 0.6) if is_ghost else q.ink
	dot.use_player_avatar = is_me
	dot.player_name = "" if is_ghost else display_name
	dot.custom_minimum_size = Vector2(dot_size, dot_size)
	dot_ring.add_child(dot)

	# Name (clipped) + score above the pedestal.
	var name_lbl := Label.new()
	name_lbl.text = "· · ·" if is_ghost else display_name + ("  (you)" if is_me else "")
	name_lbl.add_theme_font_size_override("font_size", 22)
	name_lbl.add_theme_color_override("font_color", Palette.Q_CORAL_DEEP if is_me else Palette.INK)
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_lbl.clip_text = true
	vb.add_child(name_lbl)

	var score_lbl := Label.new()
	score_lbl.text = "—" if is_ghost else str(score_val)
	score_lbl.add_theme_font_size_override("font_size", 30)
	score_lbl.add_theme_color_override("font_color", color.darkened(0.20))
	score_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(score_lbl)

	# Pedestal block — coloured rounded-top rect with the rank numeral. The
	# bottom corners are squared so the three pedestals share a single base.
	var pedestal := PanelContainer.new()
	pedestal.custom_minimum_size = Vector2(0, pedestal_h)
	pedestal.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var p_sb := StyleBoxFlat.new()
	p_sb.bg_color = color
	p_sb.corner_radius_top_left = 22
	p_sb.corner_radius_top_right = 22
	p_sb.border_color = Palette.shade(color)
	p_sb.border_width_bottom = 0
	p_sb.shadow_color = Color(0, 0, 0, 0.10)
	p_sb.shadow_size = 8
	p_sb.shadow_offset = Vector2(0, 4)
	pedestal.add_theme_stylebox_override("panel", p_sb)
	vb.add_child(pedestal)
	var rank_lbl := Label.new()
	rank_lbl.text = str(rank)
	rank_lbl.add_theme_font_size_override("font_size", 64)
	rank_lbl.add_theme_color_override("font_color", Color(1, 1, 1, 0.95))
	rank_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rank_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	pedestal.add_child(rank_lbl)

	if is_ghost:
		vb.modulate = Color(1, 1, 1, 0.55)
	return vb


# Ball-avatar mascot for podium and rank rows. The player's own row shows
# their real avatar; everyone else gets a deterministic avatar hashed from
# their name — so the whole leaderboard is a crowd of distinct little balls.
class MascotDot extends Control:
	var q_fill: Color = Color("ffe1d4")
	var q_ink: Color = Color("ff6f54")
	var use_player_avatar: bool = false
	var player_name: String = ""

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var r: float = min(w, h) * 0.48
		var cx := w * 0.5
		var cy := h * 0.5
		if use_player_avatar:
			BallAvatar.paint(self, Vector2(cx, cy + r * 0.06), r * 0.80,
					GameState.avatar_face, GameState.avatar_color)
			return
		if player_name != "":
			var hsh: int = absi(player_name.hash())
			BallAvatar.paint(self, Vector2(cx, cy + r * 0.06), r * 0.80,
					hsh % BallAvatar.FACE_COUNT,
					int(hsh / float(BallAvatar.FACE_COUNT)) % BallAvatar.COLOR_COUNT)
			return
		# Fallback: soft fill body + ink ring with a simple face.
		draw_circle(Vector2(cx, cy), r, q_fill)
		draw_arc(Vector2(cx, cy), r - 2, 0, TAU, 40, q_ink, 3.0, true)
		var eye_r: float = r * 0.10
		draw_circle(Vector2(cx - r * 0.25, cy - r * 0.05), eye_r, Palette.INK)
		draw_circle(Vector2(cx + r * 0.25, cy - r * 0.05), eye_r, Palette.INK)
		draw_arc(Vector2(cx, cy + r * 0.05), r * 0.22, PI * 0.10, PI * 0.90, 16, Palette.INK, max(2.0, r * 0.07), true)


class CrownGlyph extends Control:
	var color: Color = Color("f4b53c")

	func _draw() -> void:
		var w := size.x
		var h := size.y
		# Crown body — fitted to the slot height.
		var pts := PackedVector2Array([
			Vector2(w * 0.12, h * 0.88),
			Vector2(w * 0.18, h * 0.30),
			Vector2(w * 0.35, h * 0.62),
			Vector2(w * 0.50, h * 0.12),
			Vector2(w * 0.65, h * 0.62),
			Vector2(w * 0.82, h * 0.30),
			Vector2(w * 0.88, h * 0.88),
		])
		draw_colored_polygon(pts, color)
		# Three jewels on the crown points.
		for x_frac in [0.18, 0.50, 0.82]:
			var jy: float = h * 0.16 if x_frac == 0.50 else h * 0.34
			draw_circle(Vector2(w * x_frac, jy), h * 0.10, Color("ffffff"))


# Rank row for ranks 4+ — a cream pill with a tinted rank chip, name, and the
# score on the right. The player's own row gets a coral ring and tint.
func _make_score_row(rank: int, row: Dictionary) -> Control:
	var display_name: String = row.get("player_name", "?")
	var score_val: int = int(row.get("score", 0))
	var is_me: bool = row.get("user_id", "") == Supabase.user_id

	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.Q_CORAL_FILL if is_me else Palette.CARD_INSET
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 22)
	if is_me:
		sb.border_color = Palette.Q_CORAL_INK
		for side in ["border_width_left", "border_width_top",
				"border_width_right", "border_width_bottom"]:
			sb.set(side, 3)
	card.add_theme_stylebox_override("panel", sb)

	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 16)
	for s in ["margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 12)
	card.add_child(mc)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 14)
	mc.add_child(hb)

	# Ball avatar — every player on the board is a little ball.
	var row_dot := MascotDot.new()
	row_dot.use_player_avatar = is_me
	row_dot.player_name = display_name
	row_dot.custom_minimum_size = Vector2(64, 64)
	row_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(row_dot)

	# Rank chip — small round disc with the numeric rank inside.
	var rank_chip := PanelContainer.new()
	rank_chip.custom_minimum_size = Vector2(56, 56)
	rank_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var rc_sb := StyleBoxFlat.new()
	rc_sb.bg_color = Palette.Q_CORAL_INK if is_me else Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		rc_sb.set(r, 28)
	if not is_me:
		rc_sb.border_color = Palette.HAIRLINE
		for side in ["border_width_left", "border_width_top",
				"border_width_right", "border_width_bottom"]:
			rc_sb.set(side, 2)
	rank_chip.add_theme_stylebox_override("panel", rc_sb)
	hb.add_child(rank_chip)
	var rl := Label.new()
	rl.text = str(rank)
	rl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	rl.add_theme_font_size_override("font_size", 24)
	rl.add_theme_color_override("font_color", Color.WHITE if is_me else Palette.INK_MUTED)
	rl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rank_chip.add_child(rl)

	# Name column — name on top, "you" caption underneath when applicable.
	var name_vb := VBoxContainer.new()
	name_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	name_vb.add_theme_constant_override("separation", 0)
	hb.add_child(name_vb)
	var name_lbl := Label.new()
	name_lbl.text = display_name
	name_lbl.clip_text = true
	name_lbl.add_theme_font_size_override("font_size", 28)
	name_lbl.add_theme_color_override("font_color", Palette.INK)
	name_vb.add_child(name_lbl)
	if is_me:
		var you := Label.new()
		you.text = "YOU"
		you.add_theme_font_size_override("font_size", 16)
		you.add_theme_color_override("font_color", Palette.Q_CORAL_DEEP)
		name_vb.add_child(you)

	var score_lbl := Label.new()
	score_lbl.text = str(score_val)
	score_lbl.add_theme_font_size_override("font_size", 32)
	score_lbl.add_theme_color_override("font_color", Palette.Q_CORAL_DEEP if is_me else Palette.INK)
	score_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(score_lbl)

	return card


# ═════════════════════════════════════════════════════════════════════════════
# ME tab — identity surface. Pixel avatar + inline rename + stats card +
# sign-in / sign-out action. Email/password forms still live in the
# sign_in_sheet overlay (heavier flow); the Me tab is the everyday surface.
# ═════════════════════════════════════════════════════════════════════════════

func _build_me_tab() -> void:
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_content_holder.add_child(scroll)

	var pad := MarginContainer.new()
	pad.custom_minimum_size = Vector2(SCREEN_W, 0)
	for s in ["margin_left", "margin_right"]:
		pad.add_theme_constant_override(s, int(SAFE_PAD))
	pad.add_theme_constant_override("margin_top", int(SAFE_PAD))
	pad.add_theme_constant_override("margin_bottom", int(SAFE_PAD))
	scroll.add_child(pad)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 20)
	pad.add_child(col)

	# Four focused cards: identity hero (avatar + name + rename), lifetime
	# stats, the face collection, and the account card.
	col.add_child(_make_me_hero_card_v2())
	col.add_child(_make_me_stat_tiles())
	col.add_child(_make_me_collection_card())
	col.add_child(_make_me_identity_card())

	_animate_tab_in(col)


# ── Me — face collection card ──
# All 8 faces in the player's current ball color. Tapping one wears it
# immediately — a lightweight, playful alternative to the full customizer.
func _make_me_collection_card() -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _cozy_card_sb(24))
	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 22)
	card.add_child(mc)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	mc.add_child(vb)

	var heading := HBoxContainer.new()
	vb.add_child(heading)
	var t := Label.new()
	t.text = "Your faces"
	t.add_theme_font_size_override("font_size", 30)
	t.add_theme_color_override("font_color", Palette.INK)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(t)
	var hint := Label.new()
	hint.text = "tap to wear"
	hint.add_theme_font_size_override("font_size", 20)
	hint.add_theme_color_override("font_color", Palette.INK_FAINT)
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	heading.add_child(hint)

	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 14)
	vb.add_child(grid)

	# Selection rings restyle in place whenever the avatar changes (from here
	# OR from the customizer sheet) — no tab rebuild.
	var panels: Array[PanelContainer] = []
	var apply := func() -> void:
		for i in panels.size():
			if not is_instance_valid(panels[i]):
				return
			var selected: bool = i == GameState.avatar_face
			var p_sb := StyleBoxFlat.new()
			p_sb.bg_color = Color(1, 0.95, 0.85, 1.0) if selected else Palette.CARD_INSET
			for r in ["corner_radius_top_left", "corner_radius_top_right",
					"corner_radius_bottom_left", "corner_radius_bottom_right"]:
				p_sb.set(r, 22)
			p_sb.border_color = Palette.INK if selected else Palette.HAIRLINE
			for side in ["border_width_left", "border_width_top",
					"border_width_right", "border_width_bottom"]:
				p_sb.set(side, 4 if selected else 2)
			panels[i].add_theme_stylebox_override("panel", p_sb)

	for fi in BallAvatar.FACE_COUNT:
		var tile := Button.new()
		tile.flat = true
		tile.focus_mode = Control.FOCUS_NONE
		tile.custom_minimum_size = Vector2(0, 150)
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for st in ["normal", "hover", "pressed", "focus"]:
			tile.add_theme_stylebox_override(st, StyleBoxEmpty.new())
		var pnl := PanelContainer.new()
		pnl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		pnl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile.add_child(pnl)
		panels.append(pnl)
		var av := BallAvatar.new()
		av.use_player_avatar = false
		av.face_id = fi
		av.follow_player_color = true
		av.mouse_filter = Control.MOUSE_FILTER_IGNORE
		av.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		av.offset_left = 18
		av.offset_top = 18
		av.offset_right = -18
		av.offset_bottom = -18
		tile.add_child(av)
		var face_idx := fi
		tile.pressed.connect(func() -> void:
			AudioManager.play_sfx("tap")
			GameState.set_avatar(face_idx, GameState.avatar_color)
		)
		grid.add_child(tile)
	apply.call()

	GameState.avatar_changed.connect(apply)
	card.tree_exited.connect(func() -> void:
		if GameState.avatar_changed.is_connected(apply):
			GameState.avatar_changed.disconnect(apply)
	)
	return card


# ── Me — hero card (v2) ──
# Cream card with a soft coral wash behind the avatar. Avatar sits in a ringed
# circle with a small status badge floating over the bottom-right. Below the
# avatar: name, optional email, and a colour-swatch strip kept as a small
# decorative accent (the design has it; we'll wire taps later).

func _make_me_hero_card_v2() -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _cozy_card_sb(28))
	card.clip_contents = true

	# Sunburst spotlight behind the avatar.
	var burst := Sunburst.new()
	burst.center_ratio = Vector2(0.5, 0.30)
	burst.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(burst)

	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 26)
	for s in ["margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 28)
	card.add_child(mc)

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 14)
	mc.add_child(vb)

	# Avatar — pixel avatar inside a cream disc, ringed in coral, with a
	# floating status dot on the bottom-right.
	var av_row := CenterContainer.new()
	vb.add_child(av_row)
	# The wrap is a Control so we can overlap the status dot at a fixed offset
	# from the avatar's bottom-right.
	var av_root := Control.new()
	av_root.custom_minimum_size = Vector2(220, 220)
	av_row.add_child(av_root)

	# Outer soft halo behind the avatar — adds depth.
	var halo := PanelContainer.new()
	halo.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var h_sb := StyleBoxFlat.new()
	h_sb.bg_color = Palette.Q_CORAL_FILL
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		h_sb.set(r, 120)
	halo.add_theme_stylebox_override("panel", h_sb)
	av_root.add_child(halo)

	# Avatar ring + the player's ball avatar — inset 16px so the halo shows as
	# a ring. Tapping anywhere on the avatar opens the customizer sheet.
	var av_wrap := PanelContainer.new()
	av_wrap.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	av_wrap.offset_left = 14
	av_wrap.offset_top = 14
	av_wrap.offset_right = -14
	av_wrap.offset_bottom = -14
	var av_sb := StyleBoxFlat.new()
	av_sb.bg_color = Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		av_sb.set(r, 100)
	# Neutral ring — stays correct when the avatar color changes live.
	av_sb.border_color = Color(1, 1, 1, 0.9)
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		av_sb.set(side, 5)
	av_wrap.add_theme_stylebox_override("panel", av_sb)
	av_root.add_child(av_wrap)
	var av := BallAvatar.new()
	av.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	av.offset_left = 16
	av.offset_top = 16
	av.offset_right = -16
	av.offset_bottom = -16
	av.mouse_filter = Control.MOUSE_FILTER_IGNORE
	av_wrap.add_child(av)
	var av_hit := Button.new()
	av_hit.flat = true
	av_hit.focus_mode = Control.FOCUS_NONE
	av_hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for st in ["normal", "hover", "pressed", "focus"]:
		av_hit.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	av_hit.pressed.connect(_open_avatar_sheet)
	av_root.add_child(av_hit)

	# Floating status badge — small disc on the bottom-right with a check or
	# guest dot inside. av_root is a plain Control, so position+size are set
	# explicitly (no container auto-layout fights us).
	var is_in: bool = Supabase.is_signed_up()
	var badge_slot := Control.new()
	badge_slot.position = Vector2(220 - 64, 220 - 64)
	badge_slot.size = Vector2(58, 58)
	av_root.add_child(badge_slot)
	var badge := PanelContainer.new()
	badge.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var b_sb := StyleBoxFlat.new()
	b_sb.bg_color = Palette.Q_MINT_INK if is_in else Palette.INK_FAINT
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		b_sb.set(r, 30)
	b_sb.border_color = Palette.CARD
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		b_sb.set(side, 4)
	badge.add_theme_stylebox_override("panel", b_sb)
	badge_slot.add_child(badge)
	var glyph := CheckOrDotGlyph.new()
	glyph.is_check = is_in
	glyph.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glyph.offset_left = 12
	glyph.offset_right = -12
	glyph.offset_top = 12
	glyph.offset_bottom = -12
	badge.add_child(glyph)

	# Player name — big and chunky with a soft outline, pencil button beside it
	# for renaming.
	var name_row := HBoxContainer.new()
	name_row.alignment = BoxContainer.ALIGNMENT_CENTER
	name_row.add_theme_constant_override("separation", 14)
	vb.add_child(name_row)
	var name_lbl := Label.new()
	name_lbl.text = Supabase.player_name if Supabase.player_name != "" else "Guest"
	name_lbl.add_theme_font_size_override("font_size", 54)
	name_lbl.add_theme_color_override("font_color", Palette.INK)
	name_lbl.add_theme_color_override("font_outline_color", Color(1, 1, 1, 0.9))
	name_lbl.add_theme_constant_override("outline_size", 10)
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_row.add_child(name_lbl)
	_me_name_lbl = name_lbl
	var edit_btn := Button.new()
	edit_btn.text = "✎"
	edit_btn.focus_mode = Control.FOCUS_NONE
	edit_btn.custom_minimum_size = Vector2(64, 64)
	edit_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	edit_btn.add_theme_font_size_override("font_size", 34)
	edit_btn.add_theme_color_override("font_color", Palette.INK_MUTED)
	var eb_sb := StyleBoxFlat.new()
	eb_sb.bg_color = Palette.CARD_INSET
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		eb_sb.set(r, 32)
	eb_sb.border_color = Palette.HAIRLINE
	eb_sb.border_width_bottom = 4
	edit_btn.add_theme_stylebox_override("normal", eb_sb)
	edit_btn.add_theme_stylebox_override("hover", eb_sb)
	edit_btn.add_theme_stylebox_override("pressed", eb_sb)
	edit_btn.pressed.connect(_open_rename_sheet)
	name_row.add_child(edit_btn)

	# Status pill — pill with a leading dot, "Signed in" or "Playing as guest".
	var pill_wrap := CenterContainer.new()
	vb.add_child(pill_wrap)
	pill_wrap.add_child(_make_status_pill())

	# Optional email (signed-in only).
	if Supabase.is_signed_up() and Supabase.email != "":
		var email := Label.new()
		email.text = Supabase.email
		email.add_theme_font_size_override("font_size", 22)
		email.add_theme_color_override("font_color", Palette.INK_MUTED)
		email.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vb.add_child(email)

	# Customize hint — the avatar itself is the tap target.
	var hint := Label.new()
	hint.text = "✦  tap your avatar to customize"
	hint.add_theme_font_size_override("font_size", 22)
	hint.add_theme_color_override("font_color", Palette.INK_FAINT)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(hint)
	return card


# ── Avatar customizer sheet — face grid + ball color row ──

func _open_avatar_sheet() -> void:
	AudioManager.play_sfx("tap")
	var builder := func(parent: Node) -> void: _build_avatar_sheet_body(parent)
	_open_sheet("Your avatar", builder, 1360.0)


func _build_avatar_sheet_body(parent: Node) -> void:
	# Fully live sheet: the preview, tiles, and selection rings all restyle in
	# place on avatar_changed — nothing rebuilds while it's open.
	var preview_wrap := CenterContainer.new()
	parent.add_child(preview_wrap)
	var preview := BallAvatar.new()
	preview.custom_minimum_size = Vector2(200, 200)
	preview_wrap.add_child(preview)

	var color_dots: Array[PanelContainer] = []
	var face_panels: Array[PanelContainer] = []
	var face_labels: Array[Label] = []

	var apply := func() -> void:
		for ci in color_dots.size():
			if not is_instance_valid(color_dots[ci]):
				return
			var d_selected: bool = ci == GameState.avatar_color
			var d_sb := StyleBoxFlat.new()
			d_sb.bg_color = BallAvatar.BODY_COLORS[ci]
			for r in ["corner_radius_top_left", "corner_radius_top_right",
					"corner_radius_bottom_left", "corner_radius_bottom_right"]:
				d_sb.set(r, 999)
			d_sb.border_color = Palette.INK if d_selected else BallAvatar.DEEP_COLORS[ci]
			for side in ["border_width_left", "border_width_top",
					"border_width_right"]:
				d_sb.set(side, 5 if d_selected else 0)
			d_sb.border_width_bottom = 6 if d_selected else 5
			color_dots[ci].add_theme_stylebox_override("panel", d_sb)
		for fi in face_panels.size():
			if not is_instance_valid(face_panels[fi]):
				return
			var f_selected: bool = fi == GameState.avatar_face
			var f_sb := StyleBoxFlat.new()
			f_sb.bg_color = Color(1, 0.95, 0.85, 1.0) if f_selected else Palette.CARD_INSET
			for r in ["corner_radius_top_left", "corner_radius_top_right",
					"corner_radius_bottom_left", "corner_radius_bottom_right"]:
				f_sb.set(r, 24)
			f_sb.border_color = Palette.INK if f_selected else Palette.HAIRLINE
			for side in ["border_width_left", "border_width_top",
					"border_width_right", "border_width_bottom"]:
				f_sb.set(side, 4 if f_selected else 2)
			face_panels[fi].add_theme_stylebox_override("panel", f_sb)
			face_labels[fi].add_theme_color_override("font_color",
					Palette.INK if f_selected else Palette.INK_MUTED)

	# Color row — six ball colors, ring on the active one.
	var color_cap := Label.new()
	color_cap.text = "BALL COLOR"
	color_cap.add_theme_font_size_override("font_size", 20)
	color_cap.add_theme_color_override("font_color", Palette.INK_FAINT)
	parent.add_child(color_cap)
	var color_row := HBoxContainer.new()
	color_row.alignment = BoxContainer.ALIGNMENT_CENTER
	color_row.add_theme_constant_override("separation", 18)
	parent.add_child(color_row)
	for ci in BallAvatar.COLOR_COUNT:
		var btn := Button.new()
		btn.flat = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size = Vector2(92, 92)
		for st in ["normal", "hover", "pressed", "focus"]:
			btn.add_theme_stylebox_override(st, StyleBoxEmpty.new())
		var dot := PanelContainer.new()
		dot.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		dot.offset_left = 8
		dot.offset_top = 8
		dot.offset_right = -8
		dot.offset_bottom = -8
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(dot)
		color_dots.append(dot)
		var color_idx := ci
		btn.pressed.connect(func() -> void:
			AudioManager.play_sfx("tap")
			GameState.set_avatar(GameState.avatar_face, color_idx)
		)
		color_row.add_child(btn)

	# Face grid — previews follow the active color automatically.
	var face_cap := Label.new()
	face_cap.text = "FACE"
	face_cap.add_theme_font_size_override("font_size", 20)
	face_cap.add_theme_color_override("font_color", Palette.INK_FAINT)
	parent.add_child(face_cap)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 18)
	parent.add_child(grid)
	for fi in BallAvatar.FACE_COUNT:
		var card := PanelContainer.new()
		card.custom_minimum_size = Vector2(0, 220)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var hit := Button.new()
		hit.flat = true
		hit.focus_mode = Control.FOCUS_NONE
		hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		for st in ["normal", "hover", "pressed", "focus"]:
			hit.add_theme_stylebox_override(st, StyleBoxEmpty.new())
		card.add_child(hit)
		var vb := VBoxContainer.new()
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.alignment = BoxContainer.ALIGNMENT_CENTER
		vb.add_theme_constant_override("separation", 6)
		card.add_child(vb)
		var av := BallAvatar.new()
		av.use_player_avatar = false
		av.face_id = fi
		av.follow_player_color = true
		av.custom_minimum_size = Vector2(120, 130)
		av.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		av.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(av)
		var lbl := Label.new()
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lbl.text = BallAvatar.FACE_NAMES[fi]
		lbl.add_theme_font_size_override("font_size", 24)
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vb.add_child(lbl)
		face_panels.append(card)
		face_labels.append(lbl)
		var face_idx := fi
		hit.pressed.connect(func() -> void:
			AudioManager.play_sfx("tap")
			GameState.set_avatar(face_idx, GameState.avatar_color)
		)
		grid.add_child(card)

	apply.call()
	GameState.avatar_changed.connect(apply)
	parent.tree_exited.connect(func() -> void:
		if GameState.avatar_changed.is_connected(apply):
			GameState.avatar_changed.disconnect(apply)
	)


# Tiny checkmark or dot glyph drawn for the avatar status badge.
class CheckOrDotGlyph extends Control:
	var is_check: bool = true
	var color: Color = Color.WHITE

	func _draw() -> void:
		var w := size.x
		var h := size.y
		if is_check:
			# Checkmark — three points (down-left, bottom, up-right).
			var sw: float = min(w, h) * 0.22
			draw_line(Vector2(w * 0.15, h * 0.55),
					Vector2(w * 0.42, h * 0.80), color, sw, true)
			draw_line(Vector2(w * 0.42, h * 0.80),
					Vector2(w * 0.85, h * 0.25), color, sw, true)
		else:
			# Filled dot — guest indicator.
			draw_circle(Vector2(w * 0.5, h * 0.5), min(w, h) * 0.30, color)


# Solid badge — design uses solid background with white text, not a soft pill.
# Retained for backwards-compatibility; the v2 hero uses _make_status_pill.
func _make_status_badge() -> Control:
	var is_in: bool = Supabase.is_signed_up()
	var fill: Color = Palette.Q_MINT_INK if is_in else Palette.INK_FAINT
	var text: String = "SIGNED IN" if is_in else "GUEST"
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 12)
	card.add_theme_stylebox_override("panel", sb)
	var mc := MarginContainer.new()
	mc.add_theme_constant_override("margin_left", 16)
	mc.add_theme_constant_override("margin_right", 16)
	mc.add_theme_constant_override("margin_top", 6)
	mc.add_theme_constant_override("margin_bottom", 6)
	card.add_child(mc)
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 20)
	lbl.add_theme_color_override("font_color", Color.WHITE)
	mc.add_child(lbl)
	return card


# Round quad-color swatch.
func _make_color_swatch(qname: String) -> Control:
	var q: Dictionary = Palette.quad(qname)
	var sw := MascotDot.new()
	sw.q_fill = q.fill
	sw.q_ink = q.ink
	sw.custom_minimum_size = Vector2(60, 60)
	return sw


func _make_status_pill() -> Control:
	# Mint pill for signed-in, amber for guest. Adds a leading dot and a label.
	var is_in: bool = Supabase.is_signed_up()
	var fill: Color = Palette.Q_MINT_FILL if is_in else Palette.Q_AMBER_FILL
	var ink: Color = Palette.Q_MINT_DEEP if is_in else Palette.Q_AMBER_DEEP
	var text: String = "Signed in" if is_in else "Playing as guest"

	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 999)
	card.add_theme_stylebox_override("panel", sb)

	var mc := MarginContainer.new()
	mc.add_theme_constant_override("margin_left", 18)
	mc.add_theme_constant_override("margin_right", 18)
	mc.add_theme_constant_override("margin_top", 8)
	mc.add_theme_constant_override("margin_bottom", 8)
	card.add_child(mc)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	mc.add_child(hb)

	var dot := ColorRect.new()
	dot.color = ink
	dot.custom_minimum_size = Vector2(14, 14)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(dot)

	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 22)
	lbl.add_theme_color_override("font_color", ink)
	hb.add_child(lbl)
	return card


# ── Me — rename sheet ──

func _open_rename_sheet() -> void:
	AudioManager.play_sfx("tap")
	var builder := func(parent: Node) -> void:
		var le := LineEdit.new()
		le.text = Supabase.player_name
		le.placeholder_text = "Your name"
		le.custom_minimum_size = Vector2(0, 96)
		le.add_theme_font_size_override("font_size", 36)
		le.add_theme_color_override("font_color", Palette.INK)
		var le_sb := StyleBoxFlat.new()
		le_sb.bg_color = Palette.CARD_INSET
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				"corner_radius_bottom_left", "corner_radius_bottom_right"]:
			le_sb.set(r, 20)
		le_sb.content_margin_left = 22
		le_sb.content_margin_right = 22
		le_sb.border_color = Palette.HAIRLINE
		for side in ["border_width_left", "border_width_top",
				"border_width_right", "border_width_bottom"]:
			le_sb.set(side, 2)
		le.add_theme_stylebox_override("normal", le_sb)
		var le_focus := le_sb.duplicate() as StyleBoxFlat
		le_focus.border_color = Palette.Q_CORAL_INK
		le.add_theme_stylebox_override("focus", le_focus)
		parent.add_child(le)

		var save := CandyButton.new("SAVE",
				Palette.A_TOP, Palette.A_BOT, Palette.A_EDGE)
		save.label_size = 40
		save.custom_minimum_size = Vector2(0, 116)
		save.pressed.connect(func() -> void:
			var name_text: String = le.text.strip_edges()
			if name_text != "" and name_text != Supabase.player_name:
				Supabase.set_player_name(name_text)
				AudioManager.play_sfx("tap")
			# identity_changed updates the hero label in place — no rebuild.
			_close_sheet()
		)
		parent.add_child(save)
	_open_sheet("Change your name", builder, 640.0)


# ── Me — rename card (legacy, no longer placed; kept for reference) ──

func _make_me_rename_card() -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _cozy_card_sb(24))

	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 22)
	card.add_child(mc)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	mc.add_child(vb)

	var t := Label.new()
	t.text = "Display name"
	t.add_theme_font_size_override("font_size", 22)
	t.add_theme_color_override("font_color", Palette.INK_FAINT)
	vb.add_child(t)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)
	vb.add_child(hb)

	var le := LineEdit.new()
	le.text = Supabase.player_name
	le.placeholder_text = "Your name"
	le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	le.custom_minimum_size = Vector2(0, 80)
	le.add_theme_font_size_override("font_size", 30)
	le.add_theme_color_override("font_color", Palette.INK)
	var le_sb := StyleBoxFlat.new()
	le_sb.bg_color = Palette.CARD_INSET
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		le_sb.set(r, 16)
	le_sb.content_margin_left = 18
	le_sb.content_margin_right = 18
	le_sb.border_color = Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		le_sb.set(side, 2)
	le.add_theme_stylebox_override("normal", le_sb)
	var le_focus := le_sb.duplicate() as StyleBoxFlat
	le_focus.border_color = Palette.Q_CORAL_INK
	le.add_theme_stylebox_override("focus", le_focus)
	hb.add_child(le)

	var save := GhostButton.new("Save", Palette.Q_CORAL_DEEP)
	save.custom_minimum_size = Vector2(160, 80)
	var on_save := func() -> void:
		var name_text: String = le.text.strip_edges()
		if name_text == "" or name_text == Supabase.player_name:
			return
		Supabase.set_player_name(name_text)
		AudioManager.play_sfx("tap")
		_refresh_tab()
	save.pressed.connect(on_save)
	hb.add_child(save)

	return card


# ── Me — three stat tiles across ──
# Each tile has a small tinted icon badge on top, a big number, and a caption.
# The "Best score" tile is highlighted with a gold gradient since it's the
# only number we actually persist today.

func _make_me_stat_tiles() -> Control:
	var minutes: int = int(GameState.time_played_sec / 60.0)
	var time_text: String = "%dm" % minutes if minutes < 90 \
			else "%.1fh" % (minutes / 60.0)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)
	hb.add_child(_make_stat_tile("Total runs", str(GameState.total_runs),
			Palette.Q_ROSE_INK, Palette.Q_ROSE_FILL, "runs"))
	hb.add_child(_make_stat_tile("Best score", str(GameState.best_score),
			Palette.GOLD_DEEP, Color("fff2c4"), "star"))
	hb.add_child(_make_stat_tile("Time played", time_text,
			Palette.Q_MINT_DEEP, Palette.Q_MINT_FILL, "clears"))
	return hb


# `icon_kind` selects a small glyph drawn inside a tinted circular badge:
#   "star"   → gold sparkle (best score)
#   "runs"   → arrow loop (number of runs)
#   "clears" → checkmark (full clears)
func _make_stat_tile(label: String, value: String, accent: Color,
		fill: Color, icon_kind: String) -> Control:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 22)
	sb.border_color = Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top",
			"border_width_right"]:
		sb.set(side, 2)
	sb.border_width_bottom = 5
	sb.shadow_color = Color(0.84, 0.51, 0.27, 0.12)
	sb.shadow_size = 12
	sb.shadow_offset = Vector2(0, 4)
	card.add_theme_stylebox_override("panel", sb)

	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 14)
	for s in ["margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 20)
	card.add_child(mc)

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 10)
	mc.add_child(vb)

	# Tinted icon badge — circular fill in the accent's pale tint.
	var badge_wrap := CenterContainer.new()
	vb.add_child(badge_wrap)
	var badge := PanelContainer.new()
	badge.custom_minimum_size = Vector2(54, 54)
	var b_sb := StyleBoxFlat.new()
	b_sb.bg_color = fill
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		b_sb.set(r, 27)
	badge.add_theme_stylebox_override("panel", b_sb)
	badge_wrap.add_child(badge)
	var glyph := StatGlyph.new()
	glyph.kind = icon_kind
	glyph.color = accent
	glyph.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glyph.offset_left = 12
	glyph.offset_right = -12
	glyph.offset_top = 12
	glyph.offset_bottom = -12
	badge.add_child(glyph)

	var v := Label.new()
	v.text = value
	v.add_theme_font_size_override("font_size", 44)
	v.add_theme_color_override("font_color", accent)
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(v)

	var l := Label.new()
	l.text = label.to_upper()
	l.add_theme_font_size_override("font_size", 16)
	l.add_theme_color_override("font_color", Palette.INK_FAINT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(l)
	return card


# Glyph used inside the small stat-tile badges.
class StatGlyph extends Control:
	var kind: String = "star"
	var color: Color = Color("f4b53c")

	func _draw() -> void:
		var w := size.x
		var h := size.y
		match kind:
			"star":
				var cx := w * 0.5
				var cy := h * 0.5
				var r1: float = min(w, h) * 0.48
				var r2: float = r1 * 0.20
				var pts := PackedVector2Array()
				for i in 8:
					var a: float = (TAU * float(i) / 8.0) - PI * 0.5
					var rad: float = r1 if i % 2 == 0 else r2
					pts.append(Vector2(cx + cos(a) * rad, cy + sin(a) * rad))
				draw_colored_polygon(pts, color)
			"runs":
				# Arrow loop — a circular arrow suggesting "play count".
				var cx := w * 0.5
				var cy := h * 0.5
				var rad: float = min(w, h) * 0.38
				var sw: float = max(3.0, min(w, h) * 0.13)
				draw_arc(Vector2(cx, cy), rad, PI * 0.6, PI * 2.2, 32, color, sw, true)
				# Arrowhead triangle at the end of the arc.
				var head_a: float = PI * 2.2
				var tip := Vector2(cx + cos(head_a) * rad, cy + sin(head_a) * rad)
				var back: float = head_a - PI * 0.5
				var head_pts := PackedVector2Array([
					tip,
					tip + Vector2(cos(back) * sw * 1.4, sin(back) * sw * 1.4),
					tip + Vector2(cos(head_a + PI) * sw * 1.6, sin(head_a + PI) * sw * 1.6),
				])
				draw_colored_polygon(head_pts, color)
			"clears":
				# Checkmark.
				var sw: float = max(3.0, min(w, h) * 0.15)
				draw_line(Vector2(w * 0.18, h * 0.55),
						Vector2(w * 0.42, h * 0.78), color, sw, true)
				draw_line(Vector2(w * 0.42, h * 0.78),
						Vector2(w * 0.84, h * 0.26), color, sw, true)
			_:
				draw_circle(Vector2(w * 0.5, h * 0.5), min(w, h) * 0.30, color)


# ── Me — favorite minigame card ──
# Per the design: small icon tile + "Favorite minigame" caption + game name +
# right-aligned secondary stat. We surface the first slot's game as the
# "favorite" since we don't yet track play counts per minigame.

func _make_me_favorite_card() -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _cozy_card_sb(24))
	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 22)
	for s in ["margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 20)
	card.add_child(mc)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 18)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	mc.add_child(hb)

	var fav_meta: Dictionary = MG_META[_order[0]]
	var fq: Dictionary = Palette.quad(fav_meta.quad)

	# Icon tile — larger so the new mini-scene art reads. The tile uses the
	# game's pale fill colour so the card has a subtle accent.
	var icon_card := PanelContainer.new()
	icon_card.custom_minimum_size = Vector2(96, 96)
	var ic_sb := StyleBoxFlat.new()
	ic_sb.bg_color = fq.fill
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		ic_sb.set(r, 22)
	ic_sb.shadow_color = Color(fq.ink.r, fq.ink.g, fq.ink.b, 0.20)
	ic_sb.shadow_size = 6
	ic_sb.shadow_offset = Vector2(0, 3)
	icon_card.add_theme_stylebox_override("panel", ic_sb)
	hb.add_child(icon_card)
	var ic_mc := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		ic_mc.add_theme_constant_override(s, 12)
	icon_card.add_child(ic_mc)
	var icon := CozyGameIcon.new()
	icon.game_name = fav_meta.name
	icon.ink = fq.ink
	icon.deep = fq.deep
	ic_mc.add_child(icon)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 2)
	hb.add_child(vb)
	var cap := Label.new()
	cap.text = "FAVORITE MINIGAME"
	cap.add_theme_font_size_override("font_size", 16)
	cap.add_theme_color_override("font_color", Palette.INK_FAINT)
	vb.add_child(cap)
	var name_lbl := Label.new()
	name_lbl.text = fav_meta.name.capitalize()
	name_lbl.add_theme_font_size_override("font_size", 36)
	name_lbl.add_theme_color_override("font_color", fq.deep)
	vb.add_child(name_lbl)

	var rvb := VBoxContainer.new()
	rvb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_child(rvb)
	var lr_val := Label.new()
	lr_val.text = "#1"
	lr_val.add_theme_font_size_override("font_size", 32)
	lr_val.add_theme_color_override("font_color", fq.ink)
	lr_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	rvb.add_child(lr_val)
	var lr_cap := Label.new()
	lr_cap.text = "LINEUP SLOT"
	lr_cap.add_theme_font_size_override("font_size", 14)
	lr_cap.add_theme_color_override("font_color", Palette.INK_FAINT)
	lr_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	rvb.add_child(lr_cap)
	return card


# ── Me — best scores grid (Classic/Chaos × Easy/Normal/Hard) ──
# Mirrors the design's BestGrid. We only know the overall best, so the cell
# matching the player's current (mode, diff) shows it with a gold star; every
# other cell shows "—". When per-mode-diff bests are added later, this grid
# becomes the surface for them.

func _make_me_best_grid() -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _cozy_card_sb(24))
	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 22)
	for s in ["margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 22)
	card.add_child(mc)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	mc.add_child(vb)

	# Title row — title on the left, small gold star + best-score on the right.
	var head_row := HBoxContainer.new()
	head_row.add_theme_constant_override("separation", 12)
	vb.add_child(head_row)
	var title := Label.new()
	title.text = "Best scores"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", Palette.INK)
	head_row.add_child(title)
	var sp := Sparkle.new()
	sp.color = Palette.GOLD
	sp.custom_minimum_size = Vector2(24, 24)
	sp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head_row.add_child(sp)
	var best_lbl := Label.new()
	best_lbl.text = str(GameState.best_score)
	best_lbl.add_theme_font_size_override("font_size", 28)
	best_lbl.add_theme_color_override("font_color", Palette.GOLD_DEEP)
	head_row.add_child(best_lbl)

	# Header row — diff labels.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	vb.add_child(header)
	var blank := Label.new()
	blank.custom_minimum_size = Vector2(110, 0)
	header.add_child(blank)
	for d in DIFF_LABELS:
		var l := Label.new()
		l.text = d.capitalize()
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_font_size_override("font_size", 18)
		l.add_theme_color_override("font_color", Palette.INK_FAINT)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		header.add_child(l)

	# One row per mode — small coloured pill for the mode label, then a cell
	# per difficulty. Active (current mode, diff) cell shows the best score
	# with a gold star; every other cell shows an em-dash.
	for m in MODE_LABELS.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		vb.add_child(row)
		var mode_color: Color = Palette.Q_ROSE_INK if m == 0 else Palette.Q_CORAL_INK
		var mode_fill: Color = Palette.Q_ROSE_FILL if m == 0 else Palette.Q_CORAL_FILL
		row.add_child(_make_best_mode_pill(MODE_LABELS[m].capitalize(),
				mode_color, mode_fill))
		for d in DIFF_LABELS.size():
			row.add_child(_make_best_cell(m == _mode and d == _difficulty))
	return card


# Mode pill for the leftmost column of the best-scores grid — small rounded
# chip with the mode's accent ink colour.
func _make_best_mode_pill(text: String, ink: Color, fill: Color) -> Control:
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(110, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 14)
	card.add_theme_stylebox_override("panel", sb)
	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 12)
	for s in ["margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 10)
	card.add_child(mc)
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 22)
	lbl.add_theme_color_override("font_color", ink)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mc.add_child(lbl)
	return card


func _make_best_cell(is_best: bool) -> Control:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(0, 68)
	var sb := StyleBoxFlat.new()
	if is_best:
		sb.bg_color = Color("fff2c4")
		sb.border_color = Palette.GOLD
		for side in ["border_width_left", "border_width_top",
				"border_width_right"]:
			sb.set(side, 2)
		sb.border_width_bottom = 4
	else:
		sb.bg_color = Palette.CARD_INSET
		sb.border_color = Palette.HAIRLINE
		for side in ["border_width_left", "border_width_top",
				"border_width_right", "border_width_bottom"]:
			sb.set(side, 1)
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 14)
	card.add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", 6)
	card.add_child(hb)
	if is_best:
		var star := Sparkle.new()
		star.color = Palette.GOLD
		star.custom_minimum_size = Vector2(16, 16)
		star.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hb.add_child(star)
	var v := Label.new()
	v.text = str(GameState.best_score) if is_best else "—"
	v.add_theme_font_size_override("font_size", 26)
	v.add_theme_color_override("font_color", Palette.GOLD_DEEP if is_best else Palette.INK_FAINT)
	hb.add_child(v)
	return card


# ── Me — identity actions card ──

func _make_me_identity_card() -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _cozy_card_sb(24))

	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 22)
	card.add_child(mc)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	mc.add_child(vb)

	if Supabase.is_signed_up():
		var t := Label.new()
		t.text = "Your scores save automatically to this account."
		t.add_theme_font_size_override("font_size", 24)
		t.add_theme_color_override("font_color", Palette.INK_MUTED)
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		vb.add_child(t)
		var out := GhostButton.new("Sign out", Palette.Q_CORAL_DEEP)
		var on_signout := func() -> void:
			AudioManager.play_sfx("tap")
			Supabase.sign_out()
		out.pressed.connect(on_signout)
		vb.add_child(out)
	else:
		var t := Label.new()
		t.text = "Create an account so your scores survive deleting the app or switching devices."
		t.add_theme_font_size_override("font_size", 24)
		t.add_theme_color_override("font_color", Palette.INK_MUTED)
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		vb.add_child(t)
		var cta := CandyButton.new("CREATE ACCOUNT",
				Palette.A_TOP, Palette.A_BOT, Palette.A_EDGE)
		cta.label_size = 40
		cta.custom_minimum_size = Vector2(0, 116)
		cta.pressed.connect(_open_sign_in_sheet)
		vb.add_child(cta)

	return card


# Shared cream-card StyleBox — chunky game-card look: fat bottom lip and a
# deep warm shadow so cards pop off the vivid sunset.
func _cozy_card_sb(radius: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, radius + 4)
	sb.border_color = Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top", "border_width_right"]:
		sb.set(side, 3)
	sb.border_width_bottom = 8
	sb.shadow_color = Color(0.55, 0.22, 0.10, 0.22)
	sb.shadow_size = 20
	sb.shadow_offset = Vector2(0, 8)
	return sb


# ═════════════════════════════════════════════════════════════════════════════
# Overlay launchers + START
# ═════════════════════════════════════════════════════════════════════════════

func _open_leaderboard() -> void:
	if has_node("LeaderboardOverlay"):
		return
	AudioManager.play_sfx("tap")
	var ov := LeaderboardOverlayScene.new()
	ov.name = "LeaderboardOverlay"
	add_child(ov)


func _open_sign_in_sheet() -> void:
	if has_node("SignInSheet"):
		return
	AudioManager.play_sfx("tap")
	var sheet := SignInSheetScene.new()
	sheet.name = "SignInSheet"
	add_child(sheet)


func _on_start_press() -> void:
	AudioManager.play_sfx("tap")
	GameState.starting_lives = _lives
	GameState.difficulty_preset = _difficulty
	GameState.sound_enabled = _sound
	GameState.game_mode = _mode
	GameState.show_tutorials = _tutorials
	GameState.menu_spawn_order.assign(_order)
	GameState.save_persistent()
	get_tree().change_scene_to_file(MAIN_SCENE)

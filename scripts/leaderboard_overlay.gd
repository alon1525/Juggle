extends CanvasLayer
# ─────────────────────────────────────────────────────────────────────────────
# Leaderboard overlay — shown from main menu's top-left button.
#
# Filters by (game_mode, difficulty), defaulting to whatever the player has
# selected in the menu. Tapping a chip re-fetches and re-renders. Pagination
# is intentionally absent — top N is plenty for v1.
#
# Built procedurally (no .tscn) to match the rest of the project's style.
# Instantiate via `preload("res://scripts/leaderboard_overlay.gd").new()`
# and add as a child of the main menu node.
# ─────────────────────────────────────────────────────────────────────────────

const SignInSheetScene = preload("res://scripts/sign_in_sheet.gd")

const SCREEN_W := 1080.0
const SCREEN_H := 1920.0
const MARGIN := 32.0
const CARD_R := 20
const ROW_R := 14
const TOP_N := 20

const MODE_LABELS: Array[String] = ["CLASSIC", "CHAOS"]
const DIFF_LABELS: Array[String] = ["EASY", "NORMAL", "HARD"]

var _mode: int = 0
var _difficulty: int = 1
var _mode_chips: Array[Button] = []
var _diff_chips: Array[Button] = []
var _rows_container: VBoxContainer = null
var _status_label: Label = null

# Generation counter — every refresh increments. Stale callbacks (from a
# previous fetch that finished after the user already tapped a new chip)
# compare against this and bail out before touching the UI.
var _gen: int = 0


func _ready() -> void:
	layer = 50  # over the menu
	_mode = GameState.game_mode
	_difficulty = GameState.difficulty_preset
	_build_ui()
	_refresh()
	# Refresh on any identity change — rename, sign-up (drops the CLAIM badge),
	# sign-out, etc. The leaderboard stays in sync without manual intervention.
	Supabase.identity_changed.connect(_refresh)


# ── UI construction ─────────────────────────────────────────────────────────

func _build_ui() -> void:
	# Tappable backdrop — taps outside the card close the overlay.
	var backdrop := ColorRect.new()
	backdrop.color = Color(0, 0, 0, 0.45)
	backdrop.position = Vector2.ZERO
	backdrop.size = Vector2(SCREEN_W, SCREEN_H)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(backdrop)
	backdrop.gui_input.connect(func(ev: InputEvent) -> void:
		if (ev is InputEventMouseButton and ev.pressed) \
				or (ev is InputEventScreenTouch and ev.pressed):
			_close()
	)

	# Centered card.
	var card := PanelContainer.new()
	card.position = Vector2(MARGIN, MARGIN + 32.0)
	card.size = Vector2(SCREEN_W - MARGIN * 2.0, SCREEN_H - (MARGIN + 32.0) * 2.0)
	card.add_theme_stylebox_override("panel", _card_style())
	# Eat taps so they don't pass through to the backdrop.
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(card)

	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 28)
	card.add_child(mc)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	mc.add_child(vb)

	# Title row: title text + close button.
	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 10)
	vb.add_child(title_row)

	var title := Label.new()
	title.text = "LEADERBOARD"
	title.add_theme_color_override("font_color", Palette.TEXT_DARK)
	title.add_theme_font_size_override("font_size", 44)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)

	title_row.add_child(_make_close_button())

	# Mode chips (CLASSIC / CHAOS).
	var mode_row := _make_chip_row(MODE_LABELS, _mode, _set_mode)
	_mode_chips = mode_row.chips
	vb.add_child(mode_row.container)

	# Difficulty chips (EASY / NORMAL / HARD).
	var diff_row := _make_chip_row(DIFF_LABELS, _difficulty, _set_difficulty)
	_diff_chips = diff_row.chips
	vb.add_child(diff_row.container)

	var pad := Control.new()
	pad.custom_minimum_size = Vector2(0, 4)
	vb.add_child(pad)

	# Status label (LOADING / NO SCORES YET / error text). Hidden once rows show.
	_status_label = Label.new()
	_status_label.add_theme_color_override("font_color", Palette.TEXT_MUTED)
	_status_label.add_theme_font_size_override("font_size", 24)
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.visible = false
	vb.add_child(_status_label)

	# Scrollable row list.
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	vb.add_child(scroll)

	_rows_container = VBoxContainer.new()
	_rows_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_container.add_theme_constant_override("separation", 8)
	scroll.add_child(_rows_container)


# ── Style helpers (mirror main_menu.gd so visuals match) ────────────────────

func _card_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color.WHITE
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
		s.set(r, CARD_R)
	s.shadow_color = Color(0, 0, 0, 0.06)
	s.shadow_size = 10
	s.shadow_offset = Vector2(0, 4)
	return s


func _rounded(radius: int, fill: Color, border_col: Color = Color(0, 0, 0, 0), bw: int = 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	for k in ["corner_radius_top_left", "corner_radius_top_right",
			  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
		s.set(k, radius)
	if bw > 0:
		for k in ["border_width_left", "border_width_top",
				  "border_width_right", "border_width_bottom"]:
			s.set(k, bw)
		s.border_color = border_col
	return s


func _make_close_button() -> Button:
	var btn := Button.new()
	btn.text = "✕"
	btn.custom_minimum_size = Vector2(60, 60)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 32)
	btn.add_theme_color_override("font_color", Palette.TEXT_DARK)
	var sb := _rounded(14, Palette.BG_CREAM, Color(0, 0, 0, 0.08), 2)
	for st in ["normal", "hover", "pressed"]:
		btn.add_theme_stylebox_override(st, sb)
	btn.pressed.connect(_close)
	return btn


# Returns {container: HBoxContainer, chips: Array[Button]} so the caller can
# keep a reference to the chip Array for later restyling on selection change.
func _make_chip_row(labels: Array, active_idx: int, on_pick: Callable) -> Dictionary:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	var chips: Array[Button] = []
	for i in labels.size():
		var chip := Button.new()
		chip.text = labels[i]
		chip.custom_minimum_size = Vector2(0, 58)
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chip.focus_mode = Control.FOCUS_NONE
		chip.add_theme_font_size_override("font_size", 22)
		chip.pressed.connect(on_pick.bind(i))
		hb.add_child(chip)
		chips.append(chip)
	_style_chips(chips, active_idx)
	return {"container": hb, "chips": chips}


func _style_chips(chips: Array, active_idx: int) -> void:
	var active_fill := Palette.Q_CORAL_INK
	var idle_border := Color(0.82, 0.80, 0.76, 1)
	for i in chips.size():
		var chip: Button = chips[i]
		var sb: StyleBoxFlat
		if i == active_idx:
			sb = _rounded(14, active_fill)
			chip.add_theme_color_override("font_color", Color.WHITE)
		else:
			sb = _rounded(14, Color.WHITE, idle_border, 2)
			chip.add_theme_color_override("font_color", Palette.TEXT_DARK)
		for st in ["normal", "hover", "pressed"]:
			chip.add_theme_stylebox_override(st, sb)


# ── Filter changes ──────────────────────────────────────────────────────────

func _set_mode(i: int) -> void:
	if i == _mode:
		return
	_mode = i
	_style_chips(_mode_chips, _mode)
	_refresh()


func _set_difficulty(i: int) -> void:
	if i == _difficulty:
		return
	_difficulty = i
	_style_chips(_diff_chips, _difficulty)
	_refresh()


# ── Data load ───────────────────────────────────────────────────────────────

func _refresh() -> void:
	_gen += 1
	var my_gen: int = _gen
	for c in _rows_container.get_children():
		c.queue_free()
	_status_label.text = "LOADING..."
	_status_label.visible = true
	Supabase.fetch_top(_mode, _difficulty, TOP_N,
			func(rows: Array) -> void: _on_scores(rows, my_gen))


func _on_scores(rows: Array, gen: int) -> void:
	# Drop responses that arrived after the user already moved on to a different
	# (mode, difficulty) — _gen has advanced past `gen` in that case.
	if gen != _gen:
		return
	for c in _rows_container.get_children():
		c.queue_free()
	if rows.is_empty():
		_status_label.text = "NO SCORES YET. BE THE FIRST!"
		_status_label.visible = true
		return
	_status_label.visible = false
	var rank: int = 1
	for row in rows:
		if row is Dictionary:
			_rows_container.add_child(_make_row(rank, row))
			rank += 1


func _make_row(rank: int, row: Dictionary) -> PanelContainer:
	var display_name: String = row.get("player_name", "?")
	var score_val: int = int(row.get("score", 0))
	# Match by user_id (post-auth refactor) — names can collide, IDs can't.
	var is_me: bool = row.get("user_id", "") == Supabase.user_id

	# Top 3 get medal palettes; the rest are neutral cream, except the player's
	# own row which gets the menu's pink accent so it's easy to spot.
	var bg: Color
	var ink: Color
	match rank:
		1:
			bg = Color("fff2c4")  # gold
			ink = Color("8a6a14")
		2:
			bg = Color("e8e8ea")  # silver
			ink = Color("5a5a5e")
		3:
			bg = Color("f3d9bf")  # bronze
			ink = Color("7a4a1e")
		_:
			if is_me:
				bg = Palette.QUAD_PINK
				ink = Palette.INK_PINK
			else:
				bg = Palette.BG_CREAM
				ink = Palette.TEXT_DARK

	var row_panel := PanelContainer.new()
	row_panel.custom_minimum_size = Vector2(0, 76)
	row_panel.add_theme_stylebox_override("panel",
			_rounded(ROW_R, bg, Color(ink.r, ink.g, ink.b, 0.12), 1))

	var mc := MarginContainer.new()
	mc.add_theme_constant_override("margin_left", 18)
	mc.add_theme_constant_override("margin_right", 18)
	mc.add_theme_constant_override("margin_top", 8)
	mc.add_theme_constant_override("margin_bottom", 8)
	row_panel.add_child(mc)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 16)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	mc.add_child(hb)

	var rank_lbl := Label.new()
	rank_lbl.text = "#%d" % rank
	rank_lbl.add_theme_color_override("font_color", ink)
	rank_lbl.add_theme_font_size_override("font_size", 28)
	rank_lbl.custom_minimum_size = Vector2(80, 0)
	hb.add_child(rank_lbl)

	var name_lbl := Label.new()
	name_lbl.text = display_name + ("  (YOU)" if is_me else "")
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.add_theme_color_override("font_color", ink)
	name_lbl.add_theme_font_size_override("font_size", 28)
	hb.add_child(name_lbl)

	var score_lbl := Label.new()
	score_lbl.text = str(score_val)
	score_lbl.add_theme_color_override("font_color", ink)
	score_lbl.add_theme_font_size_override("font_size", 32)
	hb.add_child(score_lbl)

	# Guest's own row gets a CLAIM badge — taps open the sign-in sheet. Once
	# they sign up, the row re-renders (via identity_changed) and the badge
	# disappears automatically.
	if is_me and not Supabase.is_signed_up():
		hb.add_child(_make_claim_button())

	return row_panel


func _make_claim_button() -> Button:
	var btn := Button.new()
	btn.text = "CLAIM"
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 18)
	btn.add_theme_color_override("font_color", Color.WHITE)
	var mk := func(fill: Color) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
			s.set(r, 12)
		s.content_margin_left = 14
		s.content_margin_right = 14
		s.content_margin_top = 6
		s.content_margin_bottom = 6
		return s
	btn.add_theme_stylebox_override("normal",  mk.call(Palette.Q_CORAL_INK))
	btn.add_theme_stylebox_override("hover",   mk.call(Palette.Q_CORAL_DEEP))
	btn.add_theme_stylebox_override("pressed", mk.call(Palette.shade(Palette.Q_CORAL_DEEP)))
	btn.pressed.connect(_open_sign_in_sheet)
	return btn


func _open_sign_in_sheet() -> void:
	# Add the sheet as a sibling overlay on the main menu node, not a child of
	# us — so it lives independently and can close on its own.
	var parent := get_parent()
	if not is_instance_valid(parent):
		return
	if parent.has_node("SignInSheet"):
		return
	AudioManager.play_sfx("tap")
	var sheet := SignInSheetScene.new()
	sheet.name = "SignInSheet"
	parent.add_child(sheet)


func _close() -> void:
	queue_free()

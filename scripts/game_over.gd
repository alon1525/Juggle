extends CanvasLayer

const SignInSheetScene = preload("res://scripts/sign_in_sheet.gd")

# Show a celebratory rank card if the player lands in the top N.
const TOP_N_CUTOFF := 10

signal restart_requested
signal menu_requested

@onready var content: Control = $Content
@onready var panel: Panel = $Content/Panel
@onready var score_label: Label = $Content/Panel/VBox/ScoreLabel
@onready var restart_button: Button = $Content/Panel/VBox/RestartButton
@onready var menu_button: Button = $Content/Panel/VBox/MenuButton

# Set by main.gd before add_child — whether this run beat the previous best.
var is_new_best: bool = false

var _rank_card: Control = null


func _ready() -> void:
	restart_button.pressed.connect(_on_restart_pressed)
	menu_button.pressed.connect(_on_menu_pressed)

	# Submit, then look up our rank when the round-trip completes. ONE_SHOT so
	# replays don't pile up listeners on the global signal.
	Supabase.score_submitted.connect(_on_score_submitted, CONNECT_ONE_SHOT)
	Supabase.submit_score(GameState.score, GameState.game_mode,
			GameState.difficulty_preset)

	# Staggered entrance: backdrop fades while the panel scale-pops in.
	content.modulate.a = 0.0
	panel.pivot_offset = panel.size * 0.5
	panel.scale = Vector2(0.85, 0.85)
	var tween := create_tween().set_parallel(true)
	tween.tween_property(content, "modulate:a", 1.0, 0.3)
	tween.tween_property(panel, "scale", Vector2.ONE, 0.45) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	# Score counts up from zero — a beat of anticipation before the number lands.
	score_label.text = "0"
	var count_time: float = clamp(0.4 + GameState.score * 0.01, 0.5, 1.2)
	var ct := create_tween()
	ct.tween_method(_set_score_text, 0, GameState.score, count_time) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	ct.tween_callback(_on_count_finished)


func _set_score_text(v: int) -> void:
	score_label.text = str(v)


func _on_count_finished() -> void:
	# Punch the final number.
	score_label.pivot_offset = score_label.size * 0.5
	var tween := create_tween()
	tween.tween_property(score_label, "scale", Vector2(1.2, 1.2), 0.08) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(score_label, "scale", Vector2.ONE, 0.2) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if is_new_best and GameState.score > 0:
		_show_new_best()
		_spawn_confetti()


# Gold "NEW BEST!" chip slotted in right under the score.
func _show_new_best() -> void:
	var chip := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("fff2c4")
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 999)
	sb.border_color = Color("f4b53c")
	for side in ["border_width_left", "border_width_top",
				 "border_width_right", "border_width_bottom"]:
		sb.set(side, 3)
	sb.content_margin_left = 36
	sb.content_margin_right = 36
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	chip.add_theme_stylebox_override("panel", sb)
	chip.size_flags_horizontal = Control.SIZE_SHRINK_CENTER

	var lbl := Label.new()
	lbl.text = "★  NEW BEST!"
	lbl.add_theme_font_size_override("font_size", 40)
	lbl.add_theme_color_override("font_color", Color("8a6a14"))
	chip.add_child(lbl)

	var vbox := score_label.get_parent()
	vbox.add_child(chip)
	vbox.move_child(chip, score_label.get_index() + 1)

	chip.scale = Vector2(0.3, 0.3)
	chip.modulate.a = 0.0
	await get_tree().process_frame
	chip.pivot_offset = chip.size * 0.5
	var tween := create_tween().set_parallel(true)
	tween.tween_property(chip, "modulate:a", 1.0, 0.2)
	tween.tween_property(chip, "scale", Vector2.ONE, 0.4) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# Cozy-palette confetti raining over the whole screen.
func _spawn_confetti() -> void:
	var colors := [
		Color("ff6f54"), Color("f1a017"), Color("ff70a6"),
		Color("3fb985"), Color("f4b53c"),
	]
	for i in 40:
		var piece := ColorRect.new()
		piece.size = Vector2(randf_range(14.0, 26.0), randf_range(10.0, 18.0))
		piece.color = colors[i % colors.size()]
		piece.rotation = randf() * TAU
		piece.position = Vector2(randf_range(0.0, 1080.0), randf_range(-400.0, -40.0))
		piece.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(piece)
		var fall_time: float = randf_range(1.4, 2.6)
		var tween := create_tween().set_parallel(true)
		tween.tween_property(piece, "position:y", 2050.0, fall_time) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tween.tween_property(piece, "position:x",
				piece.position.x + randf_range(-180.0, 180.0), fall_time)
		tween.tween_property(piece, "rotation",
				piece.rotation + randf_range(-6.0, 6.0), fall_time)
		tween.finished.connect(piece.queue_free)


func _on_score_submitted(ok: bool) -> void:
	if not ok:
		return
	Supabase.fetch_player_rank(
		GameState.game_mode, GameState.difficulty_preset,
		func(rank: int) -> void:
			if rank > 0 and rank <= TOP_N_CUTOFF:
				_show_rank_card(rank)
	)


# Build a celebratory card and slot it into the VBox between the score and the
# restart button. Top 3 get medal colors; ranks 4-10 get blue accent.
func _show_rank_card(rank: int) -> void:
	if is_instance_valid(_rank_card):
		return  # double-call guard

	var medal_bg: Color
	var medal_ink: Color
	match rank:
		1:
			medal_bg = Color("fff2c4"); medal_ink = Color("8a6a14")
		2:
			medal_bg = Color("e8e8ea"); medal_ink = Color("5a5a5e")
		3:
			medal_bg = Color("f3d9bf"); medal_ink = Color("7a4a1e")
		_:
			# Ranks 4-10 — warm peach + amber ink, in line with the cozy palette.
			medal_bg = Color("fff3e4"); medal_ink = Color("cd7f0e")

	var card := PanelContainer.new()
	var card_sb := StyleBoxFlat.new()
	card_sb.bg_color = medal_bg
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
		card_sb.set(r, 24)
	card_sb.border_color = Color(medal_ink.r, medal_ink.g, medal_ink.b, 0.25)
	for side in ["border_width_left", "border_width_top",
				 "border_width_right", "border_width_bottom"]:
		card_sb.set(side, 3)
	card.add_theme_stylebox_override("panel", card_sb)
	card.custom_minimum_size = Vector2(0, 0)

	var mc := MarginContainer.new()
	for s in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(s, 28)
	card.add_child(mc)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	mc.add_child(vb)

	var rank_lbl := Label.new()
	rank_lbl.text = "#%d" % rank
	rank_lbl.add_theme_color_override("font_color", medal_ink)
	rank_lbl.add_theme_font_size_override("font_size", 96)
	rank_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(rank_lbl)

	var caption := Label.new()
	caption.text = "ON THE LEADERBOARD!"
	caption.add_theme_color_override("font_color", medal_ink)
	caption.add_theme_font_size_override("font_size", 32)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(caption)

	# Anonymous players see a soft CTA — this is the highest-intent moment to
	# prompt sign-up. Signed-in users see no CTA (they've already committed).
	if not Supabase.is_signed_up():
		var pad := Control.new()
		pad.custom_minimum_size = Vector2(0, 12)
		vb.add_child(pad)
		vb.add_child(_make_save_score_button())

	# Insert just before the restart button.
	var vbox := restart_button.get_parent()
	vbox.add_child(card)
	vbox.move_child(card, restart_button.get_index())
	_rank_card = card

	# Pop-in animation — feels celebratory rather than a static reveal.
	card.modulate.a = 0.0
	card.scale = Vector2(0.85, 0.85)
	# pivot_offset must be set AFTER the layout pass — otherwise card.size is
	# still (0, 0) and the scale-pop happens from the top-left corner.
	await get_tree().process_frame
	card.pivot_offset = card.size * 0.5
	var tw := create_tween().set_parallel(true)
	tw.tween_property(card, "modulate:a", 1.0, 0.35).set_trans(Tween.TRANS_CUBIC)
	tw.tween_property(card, "scale", Vector2.ONE, 0.45).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# Coral candy CTA matching the app's PLAY button — an inviting "tap me" inside
# the medal card, rather than a muddy monochrome bar.
func _make_save_score_button() -> Button:
	var btn := Button.new()
	btn.text = "♛  SAVE MY SCORE"
	btn.custom_minimum_size = Vector2(0, 88)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 28)
	btn.add_theme_color_override("font_color", Color.WHITE)
	var mk := func(fill: Color, lip: int) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
			s.set(r, 20)
		s.border_color = Palette.A_EDGE
		s.border_width_bottom = lip
		s.content_margin_top = 10
		s.content_margin_bottom = 10
		return s
	btn.add_theme_stylebox_override("normal",  mk.call(Palette.A_BOT, 7))
	btn.add_theme_stylebox_override("hover",   mk.call(Palette.A_TOP, 7))
	btn.add_theme_stylebox_override("pressed", mk.call(Palette.A_EDGE, 2))
	btn.pressed.connect(_open_sign_in_sheet)
	return btn


func _open_sign_in_sheet() -> void:
	if has_node("SignInSheet"):
		return
	AudioManager.play_sfx("tap")
	var sheet := SignInSheetScene.new()
	sheet.name = "SignInSheet"
	add_child(sheet)


func _on_restart_pressed() -> void:
	GameState.reset()
	restart_requested.emit()
	queue_free()


func _on_menu_pressed() -> void:
	menu_requested.emit()
	queue_free()

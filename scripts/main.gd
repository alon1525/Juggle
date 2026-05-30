extends Node2D
class_name Main

enum Intensity { HIGH, LOW }

const SPAWN_DELAYS: Array[float] = [13.0, 13.0, 18.0]
const RESIZE_DURATION := 0.5
const MAX_SLOTS := 4

const PixelAvatarScene = preload("res://scripts/pixel_avatar.gd")
const PLACEHOLDER_SCENE: PackedScene = preload("res://scenes/minigames/Placeholder.tscn")
const BALANCE_SCENE: PackedScene = preload("res://scenes/minigames/balance.tscn")
const DODGE_SCENE: PackedScene = preload("res://scenes/minigames/dodge.tscn")
const CATCH_SCENE: PackedScene = preload("res://scenes/minigames/catch.tscn")
const TAP_SCENE: PackedScene = preload("res://scenes/minigames/tap.tscn")
const WHACK_SCENE: PackedScene = preload("res://scenes/minigames/whack.tscn")
const MEMORY_SCENE: PackedScene = preload("res://scenes/minigames/memory.tscn")
const GAME_OVER_SCENE: PackedScene = preload("res://scenes/game_over.tscn")
const REVIVE_PROMPT_SCENE: PackedScene = preload("res://scenes/revive_prompt.tscn")
const MAIN_MENU_PATH := "res://scenes/main_menu.tscn"

# Intensity tuning per slot — set as mg.intensity_factor before setup().
# Slots 1 & 3 (indices 0, 2) are HIGH pacing; 2 & 4 (indices 1, 3) are LOW.
# Each game multiplies its spawn/speed tunables by this.
const SLOT_INTENSITY_FACTOR: Array[float] = [1.0, 0.65, 1.0, 0.65]

# Pastel slot colors: pink, blue, green, orange — match Palette quadrant order.
var SLOT_COLORS: Array[Color] = [
	Palette.QUAD_PINK,
	Palette.QUAD_BLUE,
	Palette.QUAD_GREEN,
	Palette.QUAD_ORANGE,
]

@onready var minigame_container: Node2D = $MinigameContainer
@onready var spawn_timer: Timer = $SpawnTimer
@onready var difficulty_timer: Timer = $DifficultyTimer
@onready var score_label: Label = $UI/HeaderCard/ScoreBox/ScoreLabel
@onready var tutorial_overlay = $UI/TutorialOverlay
@onready var pause_button: Button = $UI/HeaderCard/PauseButton
@onready var heart1: Label = $UI/HeaderCard/LivesContainer/Heart1
@onready var heart2: Label = $UI/HeaderCard/LivesContainer/Heart2
@onready var heart3: Label = $UI/HeaderCard/LivesContainer/Heart3
@onready var ui_layer: CanvasLayer = $UI
@onready var avatar_panel: Panel = $UI/HeaderCard/Avatar

signal pause_requested

var _is_paused: bool = false
var _pause_overlay: Control = null
var _hearts: Array[Label]
var _spawn_order: Array[PackedScene] = []
# Untyped: minigames may be Panel (Balance) or Node2D (Placeholder). Both expose
# `position` (CanvasItem), `setup(rect)`, `pause_game()`, `resume_game()`, and
# `failed`/`scored` signals via the §9.3 contract.
var _active_minigames: Array = []
var _active_rects: Array[Rect2] = []
var _spawn_index: int = 0
# Flat ordered array matching MG_META indices in main_menu.gd:
# [BALANCE, DODGE, CATCH, TAP, WHACK, MEMORY]
var _all_scenes: Array[PackedScene] = []


func _ready() -> void:
	_all_scenes = [
		BALANCE_SCENE,
		DODGE_SCENE,
		CATCH_SCENE,
		TAP_SCENE,
		WHACK_SCENE,
		MEMORY_SCENE,
	]
	_hearts = [heart1, heart2, heart3]

	_swap_avatar()

	GameState.score_changed.connect(_on_score_changed)
	GameState.lives_changed.connect(_on_lives_changed)
	GameState.game_over.connect(_on_game_over)
	difficulty_timer.timeout.connect(_on_difficulty_timer_timeout)
	spawn_timer.timeout.connect(_on_spawn_timer_timeout)
	spawn_timer.one_shot = true
	pause_button.pressed.connect(_on_pause_pressed)

	_build_pause_overlay()

	start_game()


# Dim wash + giant "PAUSED" label + pulsing hint. Sits in ui_layer so it draws
# above the minigames; tapping anywhere on it resumes the run.
func _build_pause_overlay() -> void:
	_pause_overlay = Control.new()
	_pause_overlay.name = "PauseOverlay"
	_pause_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_pause_overlay.visible = false
	_pause_overlay.gui_input.connect(_on_pause_overlay_input)

	var backdrop := ColorRect.new()
	backdrop.color = Color(0, 0, 0, 0.55)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pause_overlay.add_child(backdrop)

	var title := Label.new()
	title.text = "PAUSED"
	title.set_anchors_preset(Control.PRESET_CENTER)
	title.offset_left = -540
	title.offset_right = 540
	title.offset_top = -180
	title.offset_bottom = 20
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_color", Color.WHITE)
	title.add_theme_font_size_override("font_size", 180)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pause_overlay.add_child(title)

	var hint := Label.new()
	hint.text = "TAP TO RESUME"
	hint.set_anchors_preset(Control.PRESET_CENTER)
	hint.offset_left = -540
	hint.offset_right = 540
	hint.offset_top = 60
	hint.offset_bottom = 160
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hint.add_theme_color_override("font_color", Palette.CORAL)
	hint.add_theme_font_size_override("font_size", 56)
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pause_overlay.add_child(hint)

	var tween: Tween = create_tween().set_loops().set_trans(Tween.TRANS_SINE)
	tween.tween_property(hint, "modulate:a", 0.4, 0.5)
	tween.tween_property(hint, "modulate:a", 1.0, 0.5)

	# EXIT button — its own click is captured before backdrop's tap-to-resume.
	var exit_btn := Button.new()
	exit_btn.text = "EXIT TO MENU"
	exit_btn.set_anchors_preset(Control.PRESET_CENTER)
	exit_btn.offset_left = -240
	exit_btn.offset_right = 240
	exit_btn.offset_top = 240
	exit_btn.offset_bottom = 360
	exit_btn.focus_mode = Control.FOCUS_NONE
	exit_btn.add_theme_font_size_override("font_size", 42)
	exit_btn.add_theme_color_override("font_color", Color.WHITE)
	var exit_sb := StyleBoxFlat.new()
	exit_sb.bg_color = Color(0, 0, 0, 0)
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			  "corner_radius_bottom_left", "corner_radius_bottom_right"]:
		exit_sb.set(r, 24)
	for side in ["border_width_left", "border_width_top",
				 "border_width_right", "border_width_bottom"]:
		exit_sb.set(side, 3)
	exit_sb.border_color = Color(1, 1, 1, 0.85)
	var exit_hover := exit_sb.duplicate()
	exit_hover.bg_color = Color(1, 1, 1, 0.12)
	for st in ["normal", "pressed", "focus"]:
		exit_btn.add_theme_stylebox_override(st, exit_sb)
	exit_btn.add_theme_stylebox_override("hover", exit_hover)
	exit_btn.pressed.connect(_on_pause_exit_pressed)
	_pause_overlay.add_child(exit_btn)

	ui_layer.add_child(_pause_overlay)


func _on_pause_exit_pressed() -> void:
	AudioManager.play_sfx("tap")
	_is_paused = false
	if is_instance_valid(_pause_overlay):
		_pause_overlay.visible = false
	_return_to_menu()


func _on_pause_overlay_input(event: InputEvent) -> void:
	var pressed: bool = (
		(event is InputEventScreenTouch and event.pressed)
		or (event is InputEventMouseButton and event.pressed)
	)
	if pressed and _is_paused:
		_resume_run()
		get_viewport().set_input_as_handled()


# Replace the legacy coral-circle-with-monkey-emoji avatar with our PixelAvatar.
func _swap_avatar() -> void:
	for c in avatar_panel.get_children():
		c.queue_free()
	# Drop the coral background — pixel art reads better on the white card.
	var transparent := StyleBoxFlat.new()
	transparent.bg_color = Color(0, 0, 0, 0)
	avatar_panel.add_theme_stylebox_override("panel", transparent)

	var av: Control = PixelAvatarScene.new()
	av.set_anchors_preset(Control.PRESET_FULL_RECT)
	av.mouse_filter = Control.MOUSE_FILTER_IGNORE
	avatar_panel.add_child(av)


func start_game() -> void:
	GameState.reset()
	start_run()


func start_run() -> void:
	for mg in _active_minigames:
		if is_instance_valid(mg):
			mg.queue_free()
	_active_minigames.clear()
	_active_rects.clear()
	_spawn_index = 0
	_build_spawn_order()

	if _spawn_order.is_empty():
		# Pools empty — debug mode. Use SPACEBAR to spawn placeholders manually.
		return

	difficulty_timer.start()
	if GameState.game_mode == 1:
		_spawn_all_at_once()
	else:
		_spawn_next_from_order()


func _unhandled_input(event: InputEvent) -> void:
	if GameState.paused_for_tutorial:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_SPACE:
			debug_spawn_placeholder()
		elif event.keycode == KEY_N:
			debug_skip_to_next_minigame()


func debug_spawn_placeholder() -> void:
	if _active_minigames.size() >= MAX_SLOTS:
		return
	await _spawn_minigame(PLACEHOLDER_SCENE)


# DEBUG: cancel the SPAWN_DELAYS wait and immediately spawn the next minigame
# from the spawn order. Lets you test slot 3 / slot 4 without playing through
# the full 13s + 13s + 18s wait between spawns.
func debug_skip_to_next_minigame() -> void:
	if _spawn_index >= _spawn_order.size():
		return
	spawn_timer.stop()
	_spawn_next_from_order()


# --- Rect computation (§9.4 slot layout table) -------------------------------

func _compute_rects(count: int) -> Array[Rect2]:
	# PRD §9.4 — play area is below the 180px header. Total play area 1080×1740.
	match count:
		1:
			return [Rect2(0, 180, 1080, 1740)]
		2:
			return [Rect2(0, 180, 1080, 870), Rect2(0, 1050, 1080, 870)]
		3:
			return [Rect2(0, 180, 540, 870), Rect2(540, 180, 540, 870), Rect2(0, 1050, 1080, 870)]
		4:
			return [Rect2(0, 180, 540, 870), Rect2(540, 180, 540, 870), Rect2(0, 1050, 540, 870), Rect2(540, 1050, 540, 870)]
		_:
			return []


# --- Spawn flow -------------------------------------------------------------

func _build_spawn_order() -> void:
	_spawn_order.clear()
	# When the player came through the main menu, use their chosen order — the
	# first MAX_SLOTS entries of menu_spawn_order are the in-play picks.
	if not GameState.menu_spawn_order.is_empty():
		for idx in GameState.menu_spawn_order:
			if idx < _all_scenes.size():
				_spawn_order.append(_all_scenes[idx])
			if _spawn_order.size() >= MAX_SLOTS:
				return
		return

	# Fallback (direct scene launch / debug): pick MAX_SLOTS scenes at random
	# from _all_scenes. Slot position drives HIGH/LOW intensity.
	var pool: Array[PackedScene] = _all_scenes.duplicate()
	pool.shuffle()
	for i in min(MAX_SLOTS, pool.size()):
		_spawn_order.append(pool[i])


func _spawn_next_from_order() -> void:
	if _spawn_index >= _spawn_order.size():
		return
	var scene := _spawn_order[_spawn_index]
	_spawn_index += 1
	await _spawn_minigame(scene)

	# Queue the next pool-driven spawn.
	difficulty_timer.start()
	if _spawn_index < _spawn_order.size():
		spawn_timer.wait_time = SPAWN_DELAYS[_spawn_index - 1]
		spawn_timer.start()


# Chaos mode: drop every minigame in the spawn order at once into the 4-slot
# layout, no tutorial overlays, no spawn delays. Used when GameState.game_mode == 1.
func _spawn_all_at_once() -> void:
	var count: int = min(_spawn_order.size(), MAX_SLOTS)
	var rects: Array[Rect2] = _compute_rects(count)
	for i in count:
		var scene: PackedScene = _spawn_order[i]
		var mg = scene.instantiate()
		if "slot_color" in mg:
			mg.slot_color = SLOT_COLORS[i]
		if "intensity_factor" in mg:
			mg.intensity_factor = SLOT_INTENSITY_FACTOR[i % SLOT_INTENSITY_FACTOR.size()]
		mg.position = rects[i].position
		minigame_container.add_child(mg)
		mg.setup(rects[i])
		if mg.has_signal("failed"):
			mg.failed.connect(_flash_minigame_failure.bind(mg))
			mg.failed.connect(GameState.lose_life)
		if mg.has_signal("scored"):
			mg.scored.connect(GameState.add_score)
		_active_minigames.append(mg)
		_active_rects.append(rects[i])
	_spawn_index = count

	# Chaos mode skips the tutorial flow, so we have to kick the minigames out
	# of their default _paused = true state ourselves.
	GameState.set_tutorial_pause(false)
	for mg in _active_minigames:
		mg.resume_game()


func _spawn_minigame(scene: PackedScene) -> void:
	var new_count: int = _active_minigames.size() + 1
	var new_rects: Array[Rect2] = _compute_rects(new_count)

	# Shrink existing minigames into their new positions before the newcomer appears.
	if not _active_minigames.is_empty():
		await _resize_all(new_rects)

	# Instantiate the new minigame at its target rect.
	# Untyped — could be Panel (Balance) or Node2D (Placeholder). Both expose `position`.
	var mg = scene.instantiate()
	if "slot_color" in mg:
		mg.slot_color = SLOT_COLORS[new_count - 1]
	# Set intensity_factor from the slot before setup() so the game can read it.
	if "intensity_factor" in mg:
		mg.intensity_factor = SLOT_INTENSITY_FACTOR[(new_count - 1) % SLOT_INTENSITY_FACTOR.size()]
	var target_rect: Rect2 = new_rects[new_count - 1]
	mg.position = target_rect.position
	minigame_container.add_child(mg)
	mg.setup(target_rect)
	if mg.has_signal("failed"):
		# Flash must connect before lose_life: on the killing blow, _on_game_over
		# clears _active_minigames synchronously before this handler runs.
		mg.failed.connect(_flash_minigame_failure.bind(mg))
		mg.failed.connect(GameState.lose_life)
	if mg.has_signal("scored"):
		mg.scored.connect(GameState.add_score)
	_active_minigames.append(mg)
	_active_rects.append(target_rect)

	GameState.decrease_difficulty(2)

	# Show tutorial overlay; wait for the player to tap through.
	if GameState.show_tutorials:
		tutorial_overlay.show_tutorial(mg.display_name, mg.tutorial_text)
		await tutorial_overlay.tutorial_dismissed

	GameState.set_tutorial_pause(false)
	for m in _active_minigames:
		m.resume_game()


# Tween every active minigame's position to its new rect over RESIZE_DURATION,
# then snap-resize its internals via setup(). Pauses everything during the move.
func _resize_all(new_rects: Array[Rect2]) -> void:
	GameState.set_tutorial_pause(true)
	for mg in _active_minigames:
		mg.pause_game()
	spawn_timer.stop()
	difficulty_timer.stop()

	var tween: Tween = create_tween().set_parallel(true)
	for i in _active_minigames.size():
		tween.tween_property(
			_active_minigames[i], "position", new_rects[i].position, RESIZE_DURATION
		).set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_SINE)
	await tween.finished

	for i in _active_minigames.size():
		_active_minigames[i].setup(new_rects[i])
		_active_rects[i] = new_rects[i]


# --- Coral flash on minigame failure ----------------------------------------

func _flash_minigame_failure(mg) -> void:
	var idx := _active_minigames.find(mg)
	if idx < 0 or idx >= _active_rects.size():
		return
	_flash_coral_at(_active_rects[idx])


func _flash_coral_at(rect: Rect2) -> void:
	var flash := ColorRect.new()
	flash.position = rect.position
	flash.size = rect.size
	flash.color = Color(Palette.CORAL.r, Palette.CORAL.g, Palette.CORAL.b, 0.0)
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	minigame_container.add_child(flash)
	var tween := create_tween()
	tween.tween_property(flash, "color:a", 0.3, 0.4)
	tween.tween_property(flash, "color:a", 0.0, 1.1)
	tween.finished.connect(flash.queue_free)


# --- Signal handlers --------------------------------------------------------

func _on_spawn_timer_timeout() -> void:
	_spawn_next_from_order()


func _on_difficulty_timer_timeout() -> void:
	GameState.increase_difficulty()


func _on_score_changed(new_score: int) -> void:
	score_label.text = str(new_score)


func _on_lives_changed(new_lives: int) -> void:
	for i in _hearts.size():
		_hearts[i].modulate.a = 1.0 if i < new_lives else 0.2


func _on_game_over() -> void:
	# Pause (don't stop) so we can resume cleanly if the player revives.
	spawn_timer.paused = true
	difficulty_timer.paused = true
	for mg in _active_minigames:
		mg.pause_game()

	# Offer one revive per run before showing the final game-over screen.
	if not GameState.revive_used:
		var prompt := REVIVE_PROMPT_SCENE.instantiate()
		ui_layer.add_child(prompt)
		var result: Array = await _await_revive_choice(prompt)
		if result[0] == "accepted":
			GameState.use_revive()
			spawn_timer.paused = false
			difficulty_timer.paused = false
			for mg in _active_minigames:
				if is_instance_valid(mg):
					mg.resume_game()
			return

	_show_game_over_screen()


func _await_revive_choice(prompt) -> Array:
	# Wrap the two signals so we can await whichever fires first.
	var accepted := [false]
	prompt.revive_accepted.connect(func(): accepted[0] = true)
	# Wait for the prompt to free itself (either path queue_frees it).
	await prompt.tree_exited
	return ["accepted" if accepted[0] else "declined"]


func _show_game_over_screen() -> void:
	GameState.update_best_score(GameState.score)
	spawn_timer.stop()
	difficulty_timer.stop()

	var go := GAME_OVER_SCENE.instantiate()
	ui_layer.add_child(go)
	go.restart_requested.connect(start_run)
	go.menu_requested.connect(_return_to_menu)

	# Capture current list and clear immediately so start_run() is safe to call
	# before the free delay fires (e.g. if user taps restart within 0.5 s).
	var to_free := _active_minigames.duplicate()
	_active_minigames.clear()
	_active_rects.clear()

	await get_tree().create_timer(0.5).timeout
	for mg in to_free:
		if is_instance_valid(mg):
			mg.queue_free()


func _return_to_menu() -> void:
	get_tree().change_scene_to_file(MAIN_MENU_PATH)


func _on_pause_pressed() -> void:
	# Tutorial overlay drives its own pause; don't fight it.
	if GameState.paused_for_tutorial:
		return
	if _is_paused:
		_resume_run()
	else:
		_pause_run()
	pause_requested.emit()


func _pause_run() -> void:
	_is_paused = true
	spawn_timer.paused = true
	difficulty_timer.paused = true
	for mg in _active_minigames:
		if is_instance_valid(mg):
			mg.pause_game()
	pause_button.text = "▶"
	if is_instance_valid(_pause_overlay):
		_pause_overlay.visible = true


func _resume_run() -> void:
	_is_paused = false
	spawn_timer.paused = false
	difficulty_timer.paused = false
	for mg in _active_minigames:
		if is_instance_valid(mg):
			mg.resume_game()
	pause_button.text = "II"
	if is_instance_valid(_pause_overlay):
		_pause_overlay.visible = false

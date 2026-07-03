extends Panel

signal failed
signal scored(points: int)

@export var display_name: String = "Odd One"
@export_multiline var tutorial_text: String = "One ball doesn't match — tap it before time runs out"
@export var intensity: int = 1  # Main.Intensity.LOW

# 1.0 = HIGH pacing (slots 1/3). ~0.65 = LOW (slots 2/4). Set by main.gd
# before setup(); shortens the round timer when higher.
@export var intensity_factor: float = 1.0

# --- Reference design (one full slot is 1080x1740) -------------------------
const REF_W := 1080.0
const REF_H := 1740.0

# --- Tunables ---------------------------------------------------------------
const GRID := 3                     # 3×3 crowd
const ROUND_TIME_BASE := 4.5        # sec at multiplier 1.0
const BALL_RADIUS_RATIO := 0.30     # of grid cell min dimension
const POINTS_PER_FIND := 3
const POST_HIT_INVULN := 0.6
const TIMER_BAR_H_REF := 16.0

# --- Derived (set per setup()) ----------------------------------------------
var _scale: float = 1.0
var _cell_centers: Array[Vector2] = []
var _ball_radius: float = 60.0

# --- State --------------------------------------------------------------------
var _base_face: int = 0
var _base_color: int = 0
var _odd_face: int = 1
var _odd_color: int = 0
var _odd_index: int = 0
var _wobble_seeds: Array[float] = []
var _round_time: float = ROUND_TIME_BASE
var _time_left: float = ROUND_TIME_BASE
var _time: float = 0.0
var _invuln_time: float = 0.0
var _paused: bool = true


func _ready() -> void:
	set_process(false)
	set_process_input(false)


# --- §9.3 contract -------------------------------------------------------------

func setup(rect: Rect2) -> void:
	size = rect.size
	_recompute_scale(rect.size)
	_layout_cells()
	_new_round()


func _recompute_scale(rect_size: Vector2) -> void:
	var sx: float = rect_size.x / REF_W
	var sy: float = rect_size.y / REF_H
	_scale = lerp(0.7, 1.0, clamp(min(sx, sy), 0.0, 1.0))


func _layout_cells() -> void:
	_cell_centers.clear()
	var top_pad: float = 60.0 * _scale   # room for the timer bar
	var cell_w: float = size.x / GRID
	var cell_h: float = (size.y - top_pad) / GRID
	for r in GRID:
		for c in GRID:
			_cell_centers.append(Vector2(
				cell_w * (float(c) + 0.5),
				top_pad + cell_h * (float(r) + 0.5)
			))
	_ball_radius = min(cell_w, cell_h) * BALL_RADIUS_RATIO


func pause_game() -> void:
	_paused = true
	set_process(false)
	set_process_input(false)


func resume_game() -> void:
	_paused = false
	set_process(true)
	set_process_input(true)


# --- Round lifecycle -----------------------------------------------------------

func _new_round() -> void:
	var speed_mul: float = GameState.get_speed_multiplier() * intensity_factor
	_round_time = ROUND_TIME_BASE / max(0.5, speed_mul)
	_time_left = _round_time

	_base_face = randi() % BallAvatar.FACE_COUNT
	_base_color = randi() % BallAvatar.COLOR_COUNT
	_odd_index = randi() % (GRID * GRID)
	# Early game: the odd ball is a different color (easy to spot). As speed
	# ramps, it becomes the same color with only a different face — sneaky.
	if speed_mul < 1.4:
		_odd_face = _base_face
		_odd_color = (_base_color + 1 + randi() % (BallAvatar.COLOR_COUNT - 1)) % BallAvatar.COLOR_COUNT
	else:
		_odd_color = _base_color
		_odd_face = (_base_face + 1 + randi() % (BallAvatar.FACE_COUNT - 1)) % BallAvatar.FACE_COUNT

	_wobble_seeds.clear()
	for i in GRID * GRID:
		_wobble_seeds.append(randf() * TAU)
	queue_redraw()


# --- Update loop ----------------------------------------------------------------

func _process(delta: float) -> void:
	if _paused:
		return
	_time += delta
	if _invuln_time > 0.0:
		_invuln_time -= delta

	_time_left -= delta
	if _time_left <= 0.0:
		if _invuln_time <= 0.0:
			failed.emit()
			_invuln_time = POST_HIT_INVULN
		_new_round()
	queue_redraw()


# --- Input -----------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if _paused:
		return
	# ScreenTouch ONLY — the duplicate mouse event from touch emulation was
	# hit-testing against the NEXT round and failing the player (see spin.gd).
	if not (event is InputEventScreenTouch and event.pressed):
		return
	var click_pos: Vector2 = event.position

	# Nearest ball within a forgiving radius.
	var hit: int = -1
	var best: float = INF
	var max_d: float = _ball_radius * 1.45
	for i in _cell_centers.size():
		var d: float = click_pos.distance_to(_cell_centers[i])
		if d <= max_d and d < best:
			best = d
			hit = i
	if hit < 0:
		return

	if hit == _odd_index:
		scored.emit(POINTS_PER_FIND)
		AudioManager.play_sfx("tap")
		_spawn_found_burst(_cell_centers[hit])
		_new_round()
	else:
		if _invuln_time <= 0.0:
			failed.emit()
			_invuln_time = POST_HIT_INVULN
		_new_round()


# --- Visuals -----------------------------------------------------------------------

func _draw() -> void:
	# Timer bar across the top — drains left to right.
	var bar_h: float = TIMER_BAR_H_REF * _scale
	var pad: float = 24.0 * _scale
	var frac: float = clamp(_time_left / max(0.001, _round_time), 0.0, 1.0)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.35)
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		track.set(r, int(bar_h * 0.5))
	draw_style_box(track, Rect2(pad, pad, size.x - pad * 2.0, bar_h))
	if frac > 0.02:
		var fill := StyleBoxFlat.new()
		fill.bg_color = Palette.INK_PINK if frac > 0.35 else Palette.CORAL
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				"corner_radius_bottom_left", "corner_radius_bottom_right"]:
			fill.set(r, int(bar_h * 0.5))
		draw_style_box(fill, Rect2(pad, pad, (size.x - pad * 2.0) * frac, bar_h))

	# The crowd — everyone bobs gently on their own phase.
	for i in _cell_centers.size():
		var bob: float = sin(_time * 2.2 + _wobble_seeds[i]) * 3.0 * _scale
		var c := _cell_centers[i] + Vector2(0, bob)
		if i == _odd_index:
			BallAvatar.paint(self, c, _ball_radius, _odd_face, _odd_color)
		else:
			BallAvatar.paint(self, c, _ball_radius, _base_face, _base_color)


func _spawn_found_burst(at_pos: Vector2) -> void:
	var burst := Node2D.new()
	burst.position = at_pos
	add_child(burst)
	var tween := create_tween().set_parallel(true)
	for i in 8:
		var spark := Polygon2D.new()
		var s: float = _ball_radius * 0.18
		spark.polygon = PackedVector2Array([
			Vector2(0, -s), Vector2(s, 0), Vector2(0, s), Vector2(-s, 0),
		])
		spark.color = Color(1, 1, 1, 0.95)
		burst.add_child(spark)
		var angle: float = TAU * float(i) / 8.0 + randf_range(-0.2, 0.2)
		var dist: float = _ball_radius * randf_range(1.3, 2.2)
		tween.tween_property(spark, "position",
				Vector2(cos(angle), sin(angle)) * dist, 0.38) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(spark, "scale", Vector2(0.2, 0.2), 0.38)
	tween.tween_property(burst, "modulate:a", 0.0, 0.38)
	tween.finished.connect(burst.queue_free)

extends Panel

signal failed
signal scored(points: int)

@export var display_name: String = "Balance"
@export_multiline var tutorial_text: String = "Press a side to push that side down"
@export var intensity: int = 0  # Main.Intensity.HIGH

# 1.0 = HIGH pacing (slots 1/3). ~0.65 = LOW (slots 2/4). Set by main.gd
# before setup(); affects drift speed but not visual size.
@export var intensity_factor: float = 1.0

enum BallState { ON_BAR, FALLING }

# --- Reference design (one full slot is 1080x1740) -------------------------
const REF_W := 1080.0
const REF_H := 1740.0

# --- Tunables --------------------------------------------------------------
const BASE_DRIFT_SPEED := 0.07      # rad/sec at difficulty 0 — gentler, less attention demanding
const BASE_INPUT_RESPONSE := 2.5    # rad/sec at touch_offset = ±1.0
const MAX_TILT := 0.5               # rad — angle is clamped here, not failed
const SCORE_INTERVAL := 1.0
const FLIP_INTERVAL := 4.5          # sec — less frequent direction changes
const FLIP_CHANCE := 0.35
const BAR_WIDTH_RATIO := 0.7
const BAR_HEIGHT_REF := 14.0        # at full size
const BALL_SIZE_REF := 58.0         # at full size — big enough to read the avatar's face

# Ball-on-bar physics. Offset/velocity are normalized: ±1 = bar half-length.
# This keeps difficulty constant across screen sizes — the same tilt rolls the
# ball off in the same wall-clock time regardless of how many slots are active.
const BALL_GRAVITY := 1.85          # bar-lengths/s² at sin(angle)=1 — TODO: tune
const BALL_FRICTION := 0.6          # velocity damping per sec — TODO: tune

# Ball-falling physics (real gravity, vertical) — px/s², scaled to slot height
const FALL_GRAVITY_REF := 1800.0
const FALL_DURATION := 0.55         # sec of visible fall before life loss + reset

# --- Derived (set per setup()) ---------------------------------------------
var _scale: float = 1.0
var _scale_y: float = 1.0
var _bar_height: float = BAR_HEIGHT_REF
var _ball_size: float = BALL_SIZE_REF
var _fall_gravity: float = FALL_GRAVITY_REF

# Warning flash
const WARN_THRESHOLD := 0.75
const WARN_INTENSITY := 2.5

# --- State ------------------------------------------------------------------
var _bar_angle: float = 0.0
var _drift_direction: int = 1
var _drift_timer: float = 0.0
var _bar_half_length: float = 0.0
var _time_since_score: float = 0.0
var _paused: bool = true

# Push-and-hold input
var _is_pressing: bool = false
var _touch_offset: float = 0.0
var _touch_local_x: float = 0.0

# Ball physics
var _ball_state: int = BallState.ON_BAR
var _ball_offset: float = 0.0       # normalized: ±1 = end of bar
var _ball_velocity: float = 0.0     # bar-lengths/s along the bar
var _fall_pos: Vector2 = Vector2.ZERO  # panel-local pixel position during fall
var _fall_velocity: float = 0.0     # vertical
var _fall_time: float = 0.0

@onready var bar_pivot: Node2D = $BarPivot
@onready var bar: Panel = $BarPivot/Bar
@onready var ball: Panel = $Ball
@onready var pressure_indicator: Panel = $PressureIndicator
@onready var border_flash: Panel = $BorderFlash


func _ready() -> void:
	set_process(false)
	set_process_input(false)
	_drift_direction = 1 if randf() < 0.5 else -1
	pressure_indicator.visible = false
	border_flash.modulate.a = 0.0
	# The rolling ball IS the player's avatar. Hide the plain cream ball
	# stylebox + highlight and let the BallAvatar fill the panel; the tumble
	# rotation during falls carries over since it rotates the panel.
	ball.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	if ball.has_node("Highlight"):
		ball.get_node("Highlight").visible = false
	var av := BallAvatar.new()
	av.set_anchors_preset(Control.PRESET_FULL_RECT)
	av.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ball.add_child(av)


# --- §9.3 contract ---------------------------------------------------------

func setup(rect: Rect2) -> void:
	size = rect.size
	_recompute_scale(rect.size)

	var bar_width: float = rect.size.x * BAR_WIDTH_RATIO
	_bar_half_length = bar_width / 2.0

	bar_pivot.position = rect.size / 2.0
	bar_pivot.rotation = _bar_angle

	bar.size = Vector2(bar_width, _bar_height)
	bar.position = Vector2(-_bar_half_length, -_bar_height / 2.0)
	# Bar color comes from the StyleBoxFlat in balance.tscn (INK_PINK + top highlight border).

	ball.size = Vector2(_ball_size, _ball_size)
	ball.pivot_offset = ball.size / 2.0
	_ball_offset = clamp(_ball_offset, -1.0, 1.0)
	_apply_ball_visual()


func _recompute_scale(rect_size: Vector2) -> void:
	var sx: float = rect_size.x / REF_W
	var sy: float = rect_size.y / REF_H
	# Visual-size scale is lifted toward 1.0 via a floor (0.7) so the ball/bar
	# stay readable in small slots. Motion uses the raw linear scale so the
	# physics feel doesn't change with layout.
	_scale = lerp(0.7, 1.0, clamp(min(sx, sy), 0.0, 1.0))
	_scale_y = sy
	_bar_height = BAR_HEIGHT_REF * _scale
	_ball_size = BALL_SIZE_REF * _scale
	_fall_gravity = FALL_GRAVITY_REF * _scale_y


func pause_game() -> void:
	_paused = true
	_is_pressing = false
	pressure_indicator.visible = false
	set_process(false)
	set_process_input(false)


func resume_game() -> void:
	_paused = false
	set_process(true)
	set_process_input(true)


# --- Update loop -----------------------------------------------------------

func _process(delta: float) -> void:
	if _paused:
		return

	_update_bar(delta)
	_update_drift_flip(delta)

	if _ball_state == BallState.ON_BAR:
		_update_ball_on_bar(delta)
	else:
		_update_ball_falling(delta)

	bar_pivot.rotation = _bar_angle
	_apply_ball_visual()
	_update_pressure_indicator()
	_update_warning_flash()

	# Scoring only while balancing — no points while the ball is in mid-air.
	if _ball_state == BallState.ON_BAR:
		_time_since_score += delta
		if _time_since_score >= SCORE_INTERVAL:
			_time_since_score -= SCORE_INTERVAL
			scored.emit(1)


func _update_bar(delta: float) -> void:
	var speed_mul: float = GameState.get_speed_multiplier() * intensity_factor
	_bar_angle += float(_drift_direction) * BASE_DRIFT_SPEED * speed_mul * delta
	if _is_pressing:
		_bar_angle += _touch_offset * BASE_INPUT_RESPONSE * delta
	_bar_angle = clamp(_bar_angle, -MAX_TILT, MAX_TILT)


func _update_drift_flip(delta: float) -> void:
	_drift_timer += delta
	if _drift_timer >= FLIP_INTERVAL:
		_drift_timer = 0.0
		if randf() < FLIP_CHANCE:
			_drift_direction = -_drift_direction


func _update_ball_on_bar(delta: float) -> void:
	# Real rolling: gravity along the surface, mild friction so it settles when level.
	# Physics run in normalized bar-length units (see BALL_GRAVITY note).
	_ball_velocity += sin(_bar_angle) * BALL_GRAVITY * delta
	_ball_velocity -= _ball_velocity * BALL_FRICTION * delta
	_ball_offset += _ball_velocity * delta

	# Rolled past the edge → start falling.
	if abs(_ball_offset) > 1.0:
		_start_fall()


func _update_ball_falling(delta: float) -> void:
	_fall_velocity += _fall_gravity * delta
	_fall_pos.y += _fall_velocity * delta
	# Drift horizontal motion a little so it looks like it tumbled off, not teleported.
	_fall_pos.x += _ball_velocity * _bar_half_length * delta * 0.5
	# Tumble in the direction it rolled off.
	ball.rotation += signf(_ball_velocity) * 9.0 * delta
	_fall_time += delta

	if _fall_time >= FALL_DURATION:
		_spawn_fall_poof(_fall_pos)
		failed.emit()
		_reset_after_fall()


func _start_fall() -> void:
	_ball_state = BallState.FALLING
	_fall_velocity = 0.0
	_fall_time = 0.0
	# Capture the ball's panel-local position at the moment it left the bar.
	var pivot_local := Vector2(_ball_offset * _bar_half_length, -_bar_height / 2.0 - _ball_size / 2.0)
	_fall_pos = bar_pivot.position + pivot_local.rotated(_bar_angle)


func _reset_after_fall() -> void:
	_ball_state = BallState.ON_BAR
	_ball_offset = 0.0
	_ball_velocity = 0.0
	_bar_angle = 0.0
	_drift_timer = 0.0
	_fall_velocity = 0.0
	_fall_time = 0.0
	bar_pivot.rotation = 0.0
	# Ball pops back onto the bar with a bounce instead of teleporting.
	ball.rotation = 0.0
	ball.scale = Vector2(0.2, 0.2)
	var tween := create_tween()
	tween.tween_property(ball, "scale", Vector2.ONE, 0.35) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# Soft dust puff where the ball hit the bottom of its fall.
func _spawn_fall_poof(at_pos: Vector2) -> void:
	var poof := Node2D.new()
	poof.position = at_pos
	add_child(poof)
	var tween := create_tween().set_parallel(true)
	for i in 5:
		var puff := Polygon2D.new()
		var r: float = _ball_size * randf_range(0.25, 0.45)
		var pts := PackedVector2Array()
		for j in 10:
			var a: float = TAU * float(j) / 10.0
			pts.append(Vector2(cos(a) * r, sin(a) * r))
		puff.polygon = pts
		puff.color = Color(1, 1, 1, 0.7)
		poof.add_child(puff)
		var angle: float = TAU * float(i) / 5.0 + randf_range(-0.4, 0.4)
		var dist: float = _ball_size * randf_range(0.8, 1.6)
		tween.tween_property(puff, "position",
				Vector2(cos(angle), sin(angle) * 0.5) * dist, 0.4) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(puff, "scale", Vector2(0.3, 0.3), 0.4)
	tween.tween_property(poof, "modulate:a", 0.0, 0.4)
	tween.finished.connect(poof.queue_free)


# --- Input ----------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if _paused:
		return

	if event is InputEventScreenTouch:
		if event.pressed:
			_is_pressing = true
			_update_offset(event.position.x)
		else:
			_is_pressing = false
		return

	if event is InputEventScreenDrag:
		_update_offset(event.position.x)
		return

	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_is_pressing = event.pressed
		if event.pressed:
			_update_offset(event.position.x)
		return

	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		_update_offset(event.position.x)
		return


func _update_offset(local_x: float) -> void:
	if size.x <= 0.0:
		_touch_offset = 0.0
		_touch_local_x = 0.0
		return
	_touch_local_x = local_x
	var normalized: float = (local_x / size.x) * 2.0 - 1.0
	_touch_offset = clamp(normalized, -1.0, 1.0)


# --- Visuals ---------------------------------------------------------------

func _apply_ball_visual() -> void:
	var center: Vector2
	if _ball_state == BallState.ON_BAR:
		# In pivot-local space, ball sits on top of the bar at _ball_offset * bar half-length.
		var pivot_local := Vector2(_ball_offset * _bar_half_length, -_bar_height / 2.0 - _ball_size / 2.0)
		center = bar_pivot.position + pivot_local.rotated(_bar_angle)
	else:
		center = _fall_pos
	ball.position = center - Vector2(_ball_size / 2.0, _ball_size / 2.0)


func _update_pressure_indicator() -> void:
	if not _is_pressing or _ball_state != BallState.ON_BAR:
		pressure_indicator.visible = false
		return
	pressure_indicator.visible = true
	var half_w: float = pressure_indicator.size.x / 2.0
	var half_h: float = pressure_indicator.size.y / 2.0
	pressure_indicator.position = Vector2(
		_touch_local_x - half_w,
		bar_pivot.position.y + 60.0 * _scale - half_h
	)


func _update_warning_flash() -> void:
	# Warn on whichever is worse: angle near max or ball near edge.
	var angle_ratio: float = abs(_bar_angle) / MAX_TILT
	var ball_ratio: float = 0.0
	if _ball_state == BallState.ON_BAR:
		ball_ratio = abs(_ball_offset)
	var ratio: float = max(angle_ratio, ball_ratio)
	border_flash.modulate.a = max(0.0, (ratio - WARN_THRESHOLD) * WARN_INTENSITY)

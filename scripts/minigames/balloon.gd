extends Panel

signal failed
signal scored(points: int)

@export var display_name: String = "Balloon"
@export_multiline var tutorial_text: String = "Air keeps pumping in — tap to vent before you pop!"
@export var intensity: int = 0  # Main.Intensity.HIGH

# 1.0 = HIGH pacing (slots 1/3). ~0.65 = LOW (slots 2/4). Set by main.gd
# before setup(); scales the inflation rate.
@export var intensity_factor: float = 1.0

# --- Reference design (one full slot is 1080x1740) -------------------------
const REF_W := 1080.0
const REF_H := 1740.0

# --- Tunables ---------------------------------------------------------------
const BASE_INFLATE_RATE := 0.075    # inflation/s at multiplier 1.0
const VENT_AMOUNT := 0.17           # inflation removed per tap
const START_INFLATION := 0.32
const MIN_INFLATION := 0.10
const SCORE_INTERVAL := 1.0         # +1/sec while the balloon survives
const POST_POP_INVULN := 0.8
const WARN_THRESHOLD := 0.76
const BURST_PIECES := 10

# --- Derived (set per setup()) ----------------------------------------------
var _scale: float = 1.0
var _center: Vector2 = Vector2.ZERO
var _min_r: float = 40.0
var _max_r: float = 200.0

# --- State ---------------------------------------------------------------------
var _inflation: float = START_INFLATION
var _time_since_score: float = 0.0
var _squash_t: float = 1.0          # 0 = just vented (squashed), 1 = settled
var _time: float = 0.0
var _invuln_time: float = 0.0
var _paused: bool = true


func _ready() -> void:
	set_process(false)
	set_process_input(false)


# --- §9.3 contract ---------------------------------------------------------------

func setup(rect: Rect2) -> void:
	size = rect.size
	_recompute_scale(rect.size)
	_center = Vector2(rect.size.x / 2.0, rect.size.y * 0.46)
	_min_r = min(rect.size.x, rect.size.y) * 0.10
	_max_r = min(rect.size.x, rect.size.y) * 0.36
	queue_redraw()


func _recompute_scale(rect_size: Vector2) -> void:
	var sx: float = rect_size.x / REF_W
	var sy: float = rect_size.y / REF_H
	_scale = lerp(0.7, 1.0, clamp(min(sx, sy), 0.0, 1.0))


func pause_game() -> void:
	_paused = true
	set_process(false)
	set_process_input(false)


func resume_game() -> void:
	_paused = false
	set_process(true)
	set_process_input(true)


# --- Update loop ------------------------------------------------------------------

func _process(delta: float) -> void:
	if _paused:
		return
	_time += delta
	if _invuln_time > 0.0:
		_invuln_time -= delta
	_squash_t = min(1.0, _squash_t + delta * 4.0)

	var speed_mul: float = GameState.get_speed_multiplier() * intensity_factor
	_inflation += BASE_INFLATE_RATE * speed_mul * delta

	if _inflation >= 1.0:
		_pop()
	else:
		_time_since_score += delta
		if _time_since_score >= SCORE_INTERVAL:
			_time_since_score -= SCORE_INTERVAL
			scored.emit(1)
	queue_redraw()


func _pop() -> void:
	_spawn_pop_burst()
	if _invuln_time <= 0.0:
		failed.emit()
		_invuln_time = POST_POP_INVULN
	_inflation = START_INFLATION
	_squash_t = 0.0


# --- Input ---------------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if _paused:
		return
	# ScreenTouch ONLY — the duplicate mouse event from touch emulation made
	# every tap vent twice.
	if not (event is InputEventScreenTouch and event.pressed):
		return
	_inflation = max(MIN_INFLATION, _inflation - VENT_AMOUNT)
	_squash_t = 0.0
	AudioManager.play_sfx("tap")
	_spawn_vent_puff()


# --- Visuals --------------------------------------------------------------------------

func _balloon_radius() -> float:
	return lerp(_min_r, _max_r, _inflation)


func _draw() -> void:
	var r: float = _balloon_radius()
	# Vent squash: briefly wider than tall right after a tap.
	var k: float = (1.0 - _squash_t) * 0.18
	var bob: float = sin(_time * 2.4) * 5.0 * _scale
	var c := _center + Vector2(0, bob)

	# String — a lazy S-curve below the knot.
	var ink: Color = Palette.INK_PINK
	var knot := c + Vector2(0, r * (1.0 - k))
	var prev := knot
	for i in 13:
		var t: float = float(i + 1) / 13.0
		var p := knot + Vector2(sin(t * 5.0 + _time * 1.6) * 14.0 * _scale, t * r * 1.1)
		draw_line(prev, p, Color(ink.r, ink.g, ink.b, 0.55), max(2.0, 4.0 * _scale), true)
		prev = p
	# Knot triangle.
	draw_colored_polygon(PackedVector2Array([
		knot + Vector2(-10.0 * _scale, 0),
		knot + Vector2(10.0 * _scale, 0),
		knot + Vector2(0, 14.0 * _scale),
	]), ink)

	# Danger ring pulses as the balloon nears popping.
	if _inflation > WARN_THRESHOLD:
		var danger: float = (_inflation - WARN_THRESHOLD) / (1.0 - WARN_THRESHOLD)
		var pulse: float = 0.5 + 0.5 * sin(_time * 14.0)
		draw_arc(c, r * 1.18, 0, TAU, 48,
				Color(Palette.HEART.r, Palette.HEART.g, Palette.HEART.b,
						danger * (0.35 + 0.35 * pulse)),
				max(4.0, 10.0 * _scale), true)

	# The balloon IS the player's avatar, drawn squashed via a scale trick:
	# paint into a transform. draw_set_transform scales around the origin, so
	# translate the center in first.
	draw_set_transform(c, 0.0, Vector2(1.0 + k, 1.0 - k))
	BallAvatar.paint(self, Vector2.ZERO, r, GameState.avatar_face, GameState.avatar_color)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _spawn_vent_puff() -> void:
	var r: float = _balloon_radius()
	var puff := Node2D.new()
	puff.position = _center + Vector2(r * 0.7, r * 0.5)
	add_child(puff)
	var tween := create_tween().set_parallel(true)
	for i in 4:
		var cloud := Polygon2D.new()
		var s: float = randf_range(8.0, 16.0) * _scale
		var pts := PackedVector2Array()
		for j in 8:
			var a: float = TAU * float(j) / 8.0
			pts.append(Vector2(cos(a) * s, sin(a) * s))
		cloud.polygon = pts
		cloud.color = Color(1, 1, 1, 0.7)
		puff.add_child(cloud)
		var dir := Vector2(1, randf_range(-0.4, 0.6)).normalized()
		tween.tween_property(cloud, "position", dir * randf_range(50.0, 110.0) * _scale, 0.35) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(cloud, "scale", Vector2(0.3, 0.3), 0.35)
	tween.tween_property(puff, "modulate:a", 0.0, 0.35)
	tween.finished.connect(puff.queue_free)


func _spawn_pop_burst() -> void:
	var r: float = _balloon_radius()
	var body: Color = BallAvatar.BODY_COLORS[GameState.avatar_color % BallAvatar.COLOR_COUNT]
	var burst := Node2D.new()
	burst.position = _center
	add_child(burst)
	var tween := create_tween().set_parallel(true)
	for i in BURST_PIECES:
		var piece := Polygon2D.new()
		var s: float = r * randf_range(0.10, 0.22)
		piece.polygon = PackedVector2Array([
			Vector2(0, -s), Vector2(s * 0.8, s * 0.6), Vector2(-s * 0.8, s * 0.6),
		])
		piece.color = body
		piece.rotation = randf() * TAU
		burst.add_child(piece)
		var angle: float = TAU * float(i) / float(BURST_PIECES) + randf_range(-0.3, 0.3)
		var dist: float = r * randf_range(1.2, 2.4)
		tween.tween_property(piece, "position",
				Vector2(cos(angle), sin(angle)) * dist, 0.5) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(piece, "rotation", piece.rotation + randf_range(-4.0, 4.0), 0.5)
	tween.tween_property(burst, "modulate:a", 0.0, 0.5)
	tween.finished.connect(burst.queue_free)

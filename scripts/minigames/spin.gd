extends Panel

signal failed
signal scored(points: int)

@export var display_name: String = "Spin"
@export_multiline var tutorial_text: String = "Tap when your ball crosses the gold zone"
@export var intensity: int = 0  # Main.Intensity.HIGH

# 1.0 = HIGH pacing (slots 1/3). ~0.65 = LOW (slots 2/4). Set by main.gd
# before setup(); scales orbit speed.
@export var intensity_factor: float = 1.0

# --- Reference design (one full slot is 1080x1740) -------------------------
const REF_W := 1080.0
const REF_H := 1740.0

# --- Tunables ---------------------------------------------------------------
const BASE_ORBIT_SPEED := 1.5       # rad/s at difficulty multiplier 1.0
const ARC_HALF_MAX := 0.48          # rad — half-width of the gold zone, easy
const ARC_HALF_MIN := 0.20          # rad — at max difficulty
const DOT_RADIUS_REF := 30.0
const RING_RADIUS_RATIO := 0.34     # of min(slot size)
const POINTS_PER_HIT := 2
const POST_HIT_INVULN := 0.7
const FLIP_CHANCE := 0.35           # chance the orbit reverses after a hit

# --- Derived (set per setup()) ----------------------------------------------
var _scale: float = 1.0
var _ring_radius: float = 200.0
var _dot_radius: float = DOT_RADIUS_REF
var _center: Vector2 = Vector2.ZERO

# --- State -------------------------------------------------------------------
var _angle: float = 0.0
var _dir: int = 1
var _arc_center: float = PI
var _arc_half: float = ARC_HALF_MAX
var _in_arc: bool = false
var _tapped_this_pass: bool = false
var _invuln_time: float = 0.0
var _paused: bool = true


func _ready() -> void:
	set_process(false)
	set_process_input(false)
	_dir = 1 if randf() < 0.5 else -1


# --- §9.3 contract -----------------------------------------------------------

func setup(rect: Rect2) -> void:
	size = rect.size
	_recompute_scale(rect.size)
	_center = rect.size / 2.0
	_ring_radius = min(rect.size.x, rect.size.y) * RING_RADIUS_RATIO
	_relocate_arc()
	queue_redraw()


func _recompute_scale(rect_size: Vector2) -> void:
	var sx: float = rect_size.x / REF_W
	var sy: float = rect_size.y / REF_H
	# Visual-size floor keeps the orbiting ball readable in small slots.
	_scale = lerp(0.7, 1.0, clamp(min(sx, sy), 0.0, 1.0))
	_dot_radius = DOT_RADIUS_REF * _scale


func pause_game() -> void:
	_paused = true
	set_process(false)
	set_process_input(false)


func resume_game() -> void:
	_paused = false
	set_process(true)
	set_process_input(true)


# --- Update loop -------------------------------------------------------------

func _process(delta: float) -> void:
	if _paused:
		return

	if _invuln_time > 0.0:
		_invuln_time -= delta

	var speed_mul: float = GameState.get_speed_multiplier() * intensity_factor
	_angle = wrapf(_angle + float(_dir) * BASE_ORBIT_SPEED * speed_mul * delta, 0.0, TAU)

	# Zone width tightens as the run speeds up.
	var t: float = clamp((speed_mul - 0.7) / 1.8, 0.0, 1.0)
	_arc_half = lerp(ARC_HALF_MAX, ARC_HALF_MIN, t)

	var inside: bool = _angle_in_arc(_angle)
	if inside and not _in_arc:
		_in_arc = true
		_tapped_this_pass = false
	elif not inside and _in_arc:
		_in_arc = false
		# Sailed straight through the zone — that's a miss.
		if not _tapped_this_pass:
			if _invuln_time <= 0.0:
				failed.emit()
				_invuln_time = POST_HIT_INVULN
			_relocate_arc()
	queue_redraw()


func _angle_in_arc(a: float) -> bool:
	return absf(angle_difference(a, _arc_center)) <= _arc_half


# New zone at least a quarter-turn away from the ball so there's always a
# beat of anticipation before the next crossing.
func _relocate_arc() -> void:
	var offset: float = randf_range(PI * 0.5, PI * 1.5)
	_arc_center = wrapf(_angle + float(_dir) * offset, 0.0, TAU)
	_in_arc = false
	_tapped_this_pass = false


# --- Input --------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if _paused:
		return
	# ScreenTouch ONLY. With touch emulation, every physical tap arrives as
	# BOTH a touch and a mouse event — handling both fired the miss-penalty on
	# the duplicate event right after a successful hit.
	if not (event is InputEventScreenTouch and event.pressed):
		return

	# Slightly lenient window on taps (20% past the visual edge) — a hit that
	# FEELS on-time should count.
	if absf(angle_difference(_angle, _arc_center)) <= _arc_half * 1.2:
		_tapped_this_pass = true
		scored.emit(POINTS_PER_HIT)
		AudioManager.play_sfx("tap")
		_spawn_hit_ring()
		if randf() < FLIP_CHANCE:
			_dir = -_dir
		_relocate_arc()
	elif _invuln_time <= 0.0:
		failed.emit()
		_invuln_time = POST_HIT_INVULN


# --- Visuals -------------------------------------------------------------------

func _dot_pos() -> Vector2:
	return _center + Vector2(cos(_angle), sin(_angle)) * _ring_radius


func _draw() -> void:
	var ink: Color = Palette.INK_ORANGE
	# Track ring.
	draw_arc(_center, _ring_radius, 0, TAU, 72,
			Color(ink.r, ink.g, ink.b, 0.22), max(4.0, 10.0 * _scale), true)
	# Gold target zone — thick band with soft end caps.
	draw_arc(_center, _ring_radius, _arc_center - _arc_half, _arc_center + _arc_half,
			24, Palette.GOLD, max(10.0, 26.0 * _scale), true)
	draw_arc(_center, _ring_radius, _arc_center - _arc_half, _arc_center + _arc_half,
			24, Color(1, 1, 1, 0.35), max(4.0, 9.0 * _scale), true)
	# Hub dot.
	draw_circle(_center, 8.0 * _scale, Color(ink.r, ink.g, ink.b, 0.35))
	# The orbiting ball is the player's avatar.
	BallAvatar.paint(self, _dot_pos(), _dot_radius,
			GameState.avatar_face, GameState.avatar_color)


# Expanding gold ring burst at the hit point.
func _spawn_hit_ring() -> void:
	var ring := Node2D.new()
	ring.position = _dot_pos()
	add_child(ring)
	var pts := PackedVector2Array()
	var r: float = _dot_radius * 1.2
	var inner: float = r * 0.82
	for i in 25:
		var a: float = TAU * float(i) / 24.0
		pts.append(Vector2(cos(a) * r, sin(a) * r))
	for i in 25:
		var a: float = TAU * float(24 - i) / 24.0
		pts.append(Vector2(cos(a) * inner, sin(a) * inner))
	var poly := Polygon2D.new()
	poly.polygon = pts
	poly.color = Palette.GOLD
	ring.add_child(poly)
	var tween := create_tween().set_parallel(true)
	tween.tween_property(ring, "scale", Vector2(2.2, 2.2), 0.4) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(ring, "modulate:a", 0.0, 0.4)
	tween.finished.connect(ring.queue_free)

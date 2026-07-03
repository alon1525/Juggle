extends Panel

signal failed
signal scored(points: int)

@export var display_name: String = "Tap"
@export_multiline var tutorial_text: String = "Tap each square before its timer runs out"
@export var intensity: int = 1  # Main.Intensity.LOW

# 1.0 = HIGH pacing (slots 1/3). ~0.65 = LOW (slots 2/4). Set by main.gd
# before setup(); shortens target lifetime when higher.
@export var intensity_factor: float = 1.0

# --- Reference design (one full slot is 1080x1740) -------------------------
const REF_W := 1080.0
const REF_H := 1740.0

# --- Tunables (reference values at full size) ------------------------------
const TARGET_BASE_LIFETIME := 5.0
const TARGET_SIZE_REF := 140.0
const OUTLINE_THICKNESS_REF := 6.0
const INNER_INSET_REF := 14.0
const SPAWN_DELAY_AFTER_HIT := 0.4
const SPAWN_DELAY_AFTER_MISS := 0.6
const TARGET_EDGE_MARGIN_REF := 110.0
const POINTS_PER_TAP := 2
const POST_HIT_INVULN := 0.6
const HIT_FORGIVENESS_REF := 8.0

# Burst (hit feedback)
const BURST_SPARK_COUNT := 8
const BURST_DURATION := 0.36

# --- Derived (set per setup()) ---------------------------------------------
var _scale: float = 1.0
var _target_size: float = TARGET_SIZE_REF
var _outline_thickness: float = OUTLINE_THICKNESS_REF
var _inner_inset: float = INNER_INSET_REF
var _edge_margin: float = TARGET_EDGE_MARGIN_REF
var _hit_forgive: float = HIT_FORGIVENESS_REF

# --- State -----------------------------------------------------------------
var _target_active: bool = false
var _target_position: Vector2 = Vector2.ZERO
var _target_lifetime: float = TARGET_BASE_LIFETIME
var _target_elapsed: float = 0.0
var _spawn_cooldown: float = 0.0
var _invuln_time: float = 0.0
var _paused: bool = true

var _inner_fill: Polygon2D = null

@onready var target_container: Node2D = $TargetContainer


func _ready() -> void:
	set_process(false)
	set_process_input(false)


# --- §9.3 contract ---------------------------------------------------------

func setup(rect: Rect2) -> void:
	size = rect.size
	_recompute_scale(rect.size)
	_despawn_target()
	_spawn_cooldown = SPAWN_DELAY_AFTER_HIT


func _recompute_scale(rect_size: Vector2) -> void:
	var sx: float = rect_size.x / REF_W
	var sy: float = rect_size.y / REF_H
	# Visual-size scale is floored at 0.7 so the tap target stays comfortably
	# tappable in small slots.
	_scale = lerp(0.7, 1.0, clamp(min(sx, sy), 0.0, 1.0))
	_target_size = TARGET_SIZE_REF * _scale
	_outline_thickness = max(2.0, OUTLINE_THICKNESS_REF * _scale)
	_inner_inset = INNER_INSET_REF * _scale
	_edge_margin = TARGET_EDGE_MARGIN_REF * _scale
	_hit_forgive = HIT_FORGIVENESS_REF * _scale


func pause_game() -> void:
	_paused = true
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

	if _invuln_time > 0.0:
		_invuln_time -= delta

	if _target_active:
		_target_elapsed += delta
		_update_target_visual()

		if _target_elapsed >= _target_lifetime:
			_despawn_target()
			if _invuln_time <= 0.0:
				failed.emit()
				_invuln_time = POST_HIT_INVULN
			_spawn_cooldown = SPAWN_DELAY_AFTER_MISS
	else:
		_spawn_cooldown -= delta
		if _spawn_cooldown <= 0.0:
			_spawn_target()


# --- Target lifecycle ------------------------------------------------------

func _spawn_target() -> void:
	var speed_mul: float = GameState.get_speed_multiplier() * intensity_factor
	_target_lifetime = TARGET_BASE_LIFETIME / max(0.5, speed_mul)
	_target_elapsed = 0.0

	var margin: float = min(_edge_margin, min(size.x, size.y) * 0.35)
	_target_position = Vector2(
		randf_range(margin, max(margin, size.x - margin)),
		randf_range(margin, max(margin, size.y - margin))
	)

	_build_target()
	target_container.position = _target_position
	target_container.visible = true
	_target_active = true

	# Pop in with overshoot + an expanding ring so the eye is pulled to the new
	# target even when three other games are fighting for attention.
	target_container.scale = Vector2(0.2, 0.2)
	var tween := create_tween()
	tween.tween_property(target_container, "scale", Vector2.ONE, 0.3) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_spawn_pulse_ring(_target_position)


# Expanding, fading ring at the spawn point.
func _spawn_pulse_ring(at_pos: Vector2) -> void:
	var ring := Node2D.new()
	ring.position = at_pos
	add_child(ring)
	var r: float = _target_size * 0.5
	var pts := PackedVector2Array()
	var inner: float = r * 0.88
	for i in 33:
		var a: float = TAU * float(i) / 32.0
		pts.append(Vector2(cos(a) * r, sin(a) * r))
	for i in 33:
		var a: float = TAU * float(32 - i) / 32.0
		pts.append(Vector2(cos(a) * inner, sin(a) * inner))
	var poly := Polygon2D.new()
	poly.polygon = pts
	poly.color = Palette.INK_ORANGE
	ring.add_child(poly)
	var tween := create_tween().set_parallel(true)
	tween.tween_property(ring, "scale", Vector2(1.8, 1.8), 0.45) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(ring, "modulate:a", 0.0, 0.45)
	tween.finished.connect(ring.queue_free)


func _build_target() -> void:
	for child in target_container.get_children():
		child.queue_free()

	var outline := Panel.new()
	outline.size = Vector2(_target_size, _target_size)
	outline.position = Vector2(-_target_size / 2.0, -_target_size / 2.0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = Palette.INK_ORANGE
	var bw: int = int(round(_outline_thickness))
	sb.border_width_left = bw
	sb.border_width_right = bw
	sb.border_width_top = bw
	sb.border_width_bottom = bw
	var cr: int = max(4, int(round(8.0 * _scale)))
	sb.corner_radius_top_left = cr
	sb.corner_radius_top_right = cr
	sb.corner_radius_bottom_left = cr
	sb.corner_radius_bottom_right = cr
	outline.add_theme_stylebox_override("panel", sb)
	outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	target_container.add_child(outline)

	var inner := Polygon2D.new()
	var s: float = _target_size / 2.0 - _inner_inset
	inner.polygon = PackedVector2Array([
		Vector2(-s, -s),
		Vector2(s, -s),
		Vector2(s, s),
		Vector2(-s, s),
	])
	inner.color = Palette.INK_ORANGE
	target_container.add_child(inner)
	_inner_fill = inner


func _update_target_visual() -> void:
	if _inner_fill == null:
		return
	var t: float = _target_elapsed / _target_lifetime
	var fill_scale: float = clamp(1.0 - t, 0.0, 1.0)
	_inner_fill.scale = Vector2(fill_scale, fill_scale)
	# Urgency: the fill warms from orange to coral as the timer drains, with a
	# nervous pulse in the final third.
	_inner_fill.color = Palette.INK_ORANGE.lerp(Palette.CORAL, clamp((t - 0.5) * 2.0, 0.0, 1.0))
	if t > 0.66:
		var pulse: float = 1.0 + sin(_target_elapsed * 18.0) * 0.06
		_inner_fill.scale *= pulse


func _despawn_target() -> void:
	_target_active = false
	target_container.visible = false
	for child in target_container.get_children():
		child.queue_free()
	_inner_fill = null


# --- Hit feedback (spark burst) -------------------------------------------

func _spawn_hit_feedback(at_pos: Vector2) -> void:
	var burst := Node2D.new()
	burst.position = at_pos
	burst.scale = Vector2(_scale, _scale)
	add_child(burst)

	var flash := Polygon2D.new()
	var fs: float = 24.0
	flash.polygon = PackedVector2Array([
		Vector2(-fs, -fs),
		Vector2(fs, -fs),
		Vector2(fs, fs),
		Vector2(-fs, fs),
	])
	flash.color = Color(1, 1, 1, 0.95)
	burst.add_child(flash)

	for i in BURST_SPARK_COUNT:
		var spark := Polygon2D.new()
		spark.polygon = PackedVector2Array([
			Vector2(22, -3),
			Vector2(50, -1.5),
			Vector2(50, 1.5),
			Vector2(22, 3),
		])
		spark.color = Palette.INK_ORANGE
		spark.rotation = TAU * float(i) / float(BURST_SPARK_COUNT) + randf() * 0.18
		burst.add_child(spark)

	var tween := create_tween().set_parallel(true)
	tween.tween_property(burst, "scale", Vector2(_scale * 1.9, _scale * 1.9), BURST_DURATION) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(burst, "modulate:a", 0.0, BURST_DURATION)
	tween.finished.connect(burst.queue_free)


# --- Input -----------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if _paused or not _target_active:
		return

	var click_pos: Vector2 = Vector2.ZERO
	var clicked: bool = false
	if event is InputEventScreenTouch and event.pressed:
		clicked = true
		click_pos = event.position
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		clicked = true
		click_pos = event.position

	if not clicked:
		return

	var half: float = _target_size / 2.0 + _hit_forgive
	if (click_pos.x >= _target_position.x - half
		and click_pos.x <= _target_position.x + half
		and click_pos.y >= _target_position.y - half
		and click_pos.y <= _target_position.y + half):
		scored.emit(POINTS_PER_TAP)
		AudioManager.play_sfx("tap")
		_spawn_hit_feedback(_target_position)
		_despawn_target()
		_spawn_cooldown = SPAWN_DELAY_AFTER_HIT

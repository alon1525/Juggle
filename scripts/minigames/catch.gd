extends Panel

signal failed
signal scored(points: int)

@export var display_name: String = "Catch"
@export_multiline var tutorial_text: String = "Catch the white ones — dodge the spikes"
@export var intensity: int = 0  # Main.Intensity.HIGH

# 1.0 = HIGH pacing (slots 1/3). ~0.65 = LOW (slots 2/4). Set by main.gd
# before setup(); affects spawn rate + fall speed but not visual size.
@export var intensity_factor: float = 1.0

# --- Reference design (one full slot is 1080x1740) -------------------------
const REF_W := 1080.0
const REF_H := 1740.0

# --- Tunables (reference values at full size) ------------------------------
const BASKET_WIDTH_REF := 180.0
const BASKET_HEIGHT_REF := 44.0
const BASKET_BOTTOM_MARGIN_REF := 80.0
const BASKET_LERP_SPEED := 22.0

const ITEM_BASE_FALL_SPEED_REF := 290.0  # px/s at full height, intensity 1.0
const ITEM_BASE_SPAWN_INTERVAL := 1.4    # sec at intensity 1.0
const ITEM_SIZE_REF := 36.0
const ITEM_RADIUS_REF := 18.0
const GOOD_ITEM_CHANCE := 0.78

const POINTS_PER_CATCH := 3
const POST_HIT_INVULN := 0.7

# --- Derived (set per setup() from rect.size) ------------------------------
var _scale: float = 1.0      # uniform scale, used for sizes
var _scale_y: float = 1.0    # vertical scale, used for fall speed
var _basket_w: float = BASKET_WIDTH_REF
var _basket_h: float = BASKET_HEIGHT_REF
var _basket_margin: float = BASKET_BOTTOM_MARGIN_REF
var _item_size: float = ITEM_SIZE_REF
var _item_radius: float = ITEM_RADIUS_REF

# --- State -----------------------------------------------------------------
var _basket_x: float = 0.0
var _basket_target_x: float = 0.0
var _item_timer: float = 0.0
var _items: Array = []
var _invuln_time: float = 0.0
var _paused: bool = true

@onready var item_container: Node2D = $ItemContainer
@onready var basket: Panel = $Basket


func _ready() -> void:
	set_process(false)
	set_process_input(false)


# --- §9.3 contract ---------------------------------------------------------

func setup(rect: Rect2) -> void:
	size = rect.size
	_recompute_scale(rect.size)
	basket.size = Vector2(_basket_w, _basket_h)
	basket.pivot_offset = basket.size / 2.0
	_basket_target_x = size.x / 2.0
	_basket_x = _basket_target_x
	_apply_basket_position()
	_rescale_existing_items()
	_item_timer = ITEM_BASE_SPAWN_INTERVAL / max(0.001, intensity_factor)


func _recompute_scale(rect_size: Vector2) -> void:
	var sx: float = rect_size.x / REF_W
	var sy: float = rect_size.y / REF_H
	# Visual-size scale is floored at 0.7 so the basket and items stay
	# readable in small slots. Fall speed uses the raw linear vertical scale
	# so items take the same wall-clock time to reach the basket regardless
	# of slot height.
	_scale = lerp(0.7, 1.0, clamp(min(sx, sy), 0.0, 1.0))
	_scale_y = sy
	_basket_w = BASKET_WIDTH_REF * _scale
	_basket_h = BASKET_HEIGHT_REF * _scale
	_basket_margin = BASKET_BOTTOM_MARGIN_REF * _scale
	_item_size = ITEM_SIZE_REF * _scale
	_item_radius = ITEM_RADIUS_REF * _scale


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

	var speed_mul: float = GameState.get_speed_multiplier() * intensity_factor

	# Basket glide toward finger
	var t: float = min(1.0, delta * BASKET_LERP_SPEED)
	_basket_x = lerp(_basket_x, _basket_target_x, t)
	_apply_basket_position()

	if _invuln_time > 0.0:
		_invuln_time -= delta

	# Spawn items — interval is wall-clock (not multiplied by speed_mul) so the
	# spawn cadence stays sane; difficulty rides on fall speed.
	_item_timer -= delta * (0.7 + 0.3 * speed_mul)
	if _item_timer <= 0.0:
		_item_timer = ITEM_BASE_SPAWN_INTERVAL / max(0.5, intensity_factor)
		_spawn_item()

	_update_items(delta, speed_mul)


func _update_items(delta: float, speed_mul: float) -> void:
	# Fall speed scales with vertical size so the player has the same reaction
	# window in a half-height slot as in a full-height slot.
	var fall_speed: float = ITEM_BASE_FALL_SPEED_REF * _scale_y * speed_mul
	var basket_top: float = size.y - _basket_margin - _basket_h
	var basket_rect := Rect2(
		Vector2(_basket_x - _basket_w / 2.0, basket_top),
		Vector2(_basket_w, _basket_h)
	)

	for i in range(_items.size() - 1, -1, -1):
		var it = _items[i]
		it.y += fall_speed * delta
		it.node.position.y = it.y
		it.node.rotation += it.spin * delta

		var item_rect := Rect2(
			Vector2(it.x - _item_radius, it.y - _item_radius),
			Vector2(_item_size, _item_size)
		)

		# Caught by basket?
		if not it.handled and basket_rect.intersects(item_rect):
			it.handled = true
			if it.is_good:
				scored.emit(POINTS_PER_CATCH)
				_spawn_catch_burst(Vector2(it.x, basket_top))
				_squash_basket()
				it.node.queue_free()
				_items.remove_at(i)
				continue
			else:
				if _invuln_time <= 0.0:
					failed.emit()
					_invuln_time = POST_HIT_INVULN
					_clear_items()
					return
				else:
					it.node.queue_free()
					_items.remove_at(i)
					continue

		# Off-screen below — missed item, no penalty either way.
		if it.y - _item_radius > size.y:
			it.node.queue_free()
			_items.remove_at(i)


# --- Spawning --------------------------------------------------------------

func _spawn_item() -> void:
	var is_good: bool = randf() < GOOD_ITEM_CHANCE
	var pad: float = _item_radius + 20.0 * _scale
	var x_pos: float = randf_range(pad, max(pad, size.x - pad))
	var y_pos: float = -_item_radius

	var node := Polygon2D.new()
	_apply_item_shape(node, is_good)
	node.position = Vector2(x_pos, y_pos)
	item_container.add_child(node)
	# Good stars twirl as they fall; spikes only wobble slightly so they still
	# read as pointing down.
	var spin: float = randf_range(-2.6, 2.6) if is_good else randf_range(-0.5, 0.5)
	_items.append({"node": node, "x": x_pos, "y": y_pos, "is_good": is_good, "handled": false, "spin": spin})


func _apply_item_shape(node: Polygon2D, is_good: bool) -> void:
	var r: float = _item_radius
	if is_good:
		# 8-point star — pulls the diagonals inward so it reads as a collectible
		# sparkle rather than a plain octagon.
		var d: float = r * 0.45
		node.polygon = PackedVector2Array([
			Vector2(r, 0),
			Vector2(d, d),
			Vector2(0, r),
			Vector2(-d, d),
			Vector2(-r, 0),
			Vector2(-d, -d),
			Vector2(0, -r),
			Vector2(d, -d),
		])
		node.color = Color.WHITE
	else:
		node.polygon = PackedVector2Array([
			Vector2(-r, -r * 0.6),
			Vector2(r, -r * 0.6),
			Vector2(0, r),
		])
		node.color = Palette.INK_GREEN


# Re-shape in-flight items when the slot resizes so existing items stay visually
# in sync with the new scale. Their x positions are kept where they were.
func _rescale_existing_items() -> void:
	for it in _items:
		_apply_item_shape(it.node, it.is_good)


func _clear_items() -> void:
	for it in _items:
		if is_instance_valid(it.node):
			it.node.queue_free()
	_items.clear()


# --- Catch feedback ----------------------------------------------------------

# Little white sparks fly up out of the basket at the catch point.
func _spawn_catch_burst(at_pos: Vector2) -> void:
	var burst := Node2D.new()
	burst.position = at_pos
	add_child(burst)
	var tween := create_tween().set_parallel(true)
	for i in 6:
		var spark := Polygon2D.new()
		var s: float = _item_radius * 0.3
		spark.polygon = PackedVector2Array([
			Vector2(0, -s), Vector2(s, 0), Vector2(0, s), Vector2(-s, 0),
		])
		spark.color = Color(1, 1, 1, 0.95)
		burst.add_child(spark)
		# Fan upward out of the basket.
		var angle: float = -PI / 2.0 + randf_range(-0.9, 0.9)
		var dist: float = randf_range(40.0, 90.0) * _scale
		tween.tween_property(spark, "position",
				Vector2(cos(angle), sin(angle)) * dist, 0.4) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(spark, "rotation", randf_range(-2.0, 2.0), 0.4)
	tween.tween_property(burst, "modulate:a", 0.0, 0.4)
	tween.finished.connect(burst.queue_free)


# Squash-and-stretch: the basket flattens for a beat when it swallows a star.
func _squash_basket() -> void:
	var tween := create_tween()
	tween.tween_property(basket, "scale", Vector2(1.25, 0.7), 0.07) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(basket, "scale", Vector2.ONE, 0.22) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# --- Layout helpers --------------------------------------------------------

func _apply_basket_position() -> void:
	var half: float = _basket_w / 2.0
	var clamped_x: float = clamp(_basket_x, half, max(half, size.x - half))
	basket.position = Vector2(
		clamped_x - half,
		size.y - _basket_margin - _basket_h
	)


func _clamp_target_x(x: float) -> float:
	var half: float = _basket_w / 2.0
	return clamp(x, half, max(half, size.x - half))


# --- Input -----------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if _paused:
		return

	if event is InputEventScreenTouch:
		if event.pressed:
			_basket_target_x = _clamp_target_x(event.position.x)
		return

	if event is InputEventScreenDrag:
		_basket_target_x = _clamp_target_x(event.position.x)
		return

	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_basket_target_x = _clamp_target_x(event.position.x)
		return

	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		_basket_target_x = _clamp_target_x(event.position.x)
		return

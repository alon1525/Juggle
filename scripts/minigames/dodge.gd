extends Panel

signal failed
signal scored(points: int)

@export var display_name: String = "Avoid Planes"
@export_multiline var tutorial_text: String = "Tap a lane to move there — avoid the planes"
@export var intensity: int = 1  # Main.Intensity.LOW

# 1.0 = HIGH pacing (slots 1/3). ~0.65 = LOW (slots 2/4). Set by main.gd
# before setup(); affects plane speed + spawn cadence.
@export var intensity_factor: float = 1.0

# --- Reference design (one full slot is 1080x1740) -------------------------
const REF_W := 1080.0
const REF_H := 1740.0

# --- Tunables (reference values at full size) ------------------------------
const NUM_LANES := 5
const CHARACTER_SIZE_REF := 58.0    # big enough to read the avatar's face
const CHARACTER_X_RATIO := 0.13
const CHARACTER_LERP_SPEED := 16.0
const LANE_PADDING_RATIO := 0.13

const PLANE_BASE_SPEED_REF := 290.0
const PLANE_BASE_SPAWN_INTERVAL := 2.2
const PLANE_WIDTH_REF := 76.0
const PLANE_HEIGHT_REF := 60.0

const CRASH_DEBRIS_COUNT := 8
const CRASH_DURATION := 0.55

const CLOUD_BASE_SPEED_REF := 60.0
const CLOUD_SPAWN_INTERVAL := 3.5
const CLOUD_INITIAL_COUNT := 3

const POINTS_PER_DODGE := 5
const POST_HIT_INVULN := 0.8

# --- Derived (set per setup()) ---------------------------------------------
var _scale: float = 1.0
var _scale_x: float = 1.0
var _character_size: float = CHARACTER_SIZE_REF
var _plane_width: float = PLANE_WIDTH_REF
var _plane_height: float = PLANE_HEIGHT_REF
var _plane_speed_base: float = PLANE_BASE_SPEED_REF
var _cloud_speed: float = CLOUD_BASE_SPEED_REF

# --- State -----------------------------------------------------------------
var _character_lane: int = 2
var _character_y: float = 0.0
var _target_y: float = 0.0
var _plane_timer: float = 0.0
var _cloud_timer: float = 0.0
var _planes: Array = []
var _clouds: Array = []
var _lane_indicators: Array = []
var _invuln_time: float = 0.0
var _paused: bool = true

@onready var cloud_container: Node2D = $CloudContainer
@onready var lane_indicators_root: Node2D = $LaneIndicators
@onready var plane_container: Node2D = $SpikeContainer
@onready var character: Panel = $Character

var _time: float = 0.0


func _ready() -> void:
	set_process(false)
	set_process_input(false)
	# The character IS the player's avatar — hide the panel's blue box and let
	# the BallAvatar fill it. Rotation/banking still applies to the panel.
	character.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var av := BallAvatar.new()
	av.set_anchors_preset(Control.PRESET_FULL_RECT)
	av.mouse_filter = Control.MOUSE_FILTER_IGNORE
	character.add_child(av)


# --- §9.3 contract ---------------------------------------------------------

func setup(rect: Rect2) -> void:
	size = rect.size
	_recompute_scale(rect.size)
	character.size = Vector2(_character_size, _character_size)
	character.pivot_offset = character.size / 2.0
	_target_y = _lane_y(_character_lane)
	_character_y = _target_y
	_apply_character_position()

	_rebuild_lane_indicators()
	_clear_planes()
	_clear_clouds()

	_plane_timer = PLANE_BASE_SPAWN_INTERVAL / max(0.5, intensity_factor)
	_cloud_timer = CLOUD_SPAWN_INTERVAL

	for i in range(CLOUD_INITIAL_COUNT):
		_spawn_cloud(true)


func _recompute_scale(rect_size: Vector2) -> void:
	var sx: float = rect_size.x / REF_W
	var sy: float = rect_size.y / REF_H
	# Visual-size scale is floored at 0.7 so the character and planes stay
	# readable in 3- and 4-slot layouts. Motion (plane horizontal speed,
	# cloud drift) stays on the raw linear scale so reaction windows stay
	# proportional to the slot width.
	_scale = lerp(0.7, 1.0, clamp(min(sx, sy), 0.0, 1.0))
	_scale_x = sx
	_character_size = CHARACTER_SIZE_REF * _scale
	_plane_width = PLANE_WIDTH_REF * _scale
	_plane_height = PLANE_HEIGHT_REF * _scale
	_plane_speed_base = PLANE_BASE_SPEED_REF * _scale_x
	_cloud_speed = CLOUD_BASE_SPEED_REF * _scale_x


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

	_time += delta
	var t: float = min(1.0, delta * CHARACTER_LERP_SPEED)
	_character_y = lerp(_character_y, _target_y, t)
	_apply_character_position()
	# Bank into lane changes; level out when settled.
	character.rotation = clamp((_target_y - _character_y) * 0.006, -0.4, 0.4)

	if _invuln_time > 0.0:
		_invuln_time -= delta

	_plane_timer -= delta * (0.7 + 0.3 * speed_mul)
	if _plane_timer <= 0.0:
		_plane_timer = PLANE_BASE_SPAWN_INTERVAL / max(0.5, intensity_factor)
		_spawn_plane()

	_update_planes(delta, speed_mul)

	_cloud_timer -= delta
	if _cloud_timer <= 0.0:
		_cloud_timer = CLOUD_SPAWN_INTERVAL
		_spawn_cloud(false)
	_update_clouds(delta)


func _update_planes(delta: float, speed_mul: float) -> void:
	var plane_speed: float = _plane_speed_base * speed_mul
	var char_x: float = size.x * CHARACTER_X_RATIO
	var char_rect := Rect2(
		Vector2(char_x - _character_size / 2.0, _character_y - _character_size / 2.0),
		Vector2(_character_size, _character_size)
	)

	for i in range(_planes.size() - 1, -1, -1):
		var pl = _planes[i]
		pl.x -= plane_speed * delta
		pl.node.position.x = pl.x

		if _invuln_time <= 0.0 and pl.lane == _character_lane:
			var pl_rect := Rect2(
				Vector2(pl.x - _plane_width / 2.0, _lane_y(pl.lane) - _plane_height / 2.0),
				Vector2(_plane_width, _plane_height)
			)
			if char_rect.intersects(pl_rect):
				_spawn_crash(Vector2(pl.x, _lane_y(pl.lane)))
				_flash_character()
				failed.emit()
				_invuln_time = POST_HIT_INVULN
				_clear_planes()
				return

		if not pl.scored and pl.x + _plane_width / 2.0 < char_x - _character_size / 2.0:
			pl.scored = true
			scored.emit(POINTS_PER_DODGE)

		if pl.x < -_plane_width:
			pl.node.queue_free()
			_planes.remove_at(i)


func _update_clouds(delta: float) -> void:
	for i in range(_clouds.size() - 1, -1, -1):
		var c = _clouds[i]
		c.x -= _cloud_speed * delta
		c.node.position.x = c.x
		if c.x < -200.0 * _scale:
			c.node.queue_free()
			_clouds.remove_at(i)


# --- Planes ---------------------------------------------------------------

func _spawn_plane() -> void:
	var lane: int = randi() % NUM_LANES
	var plane := _create_plane_node()
	var x_pos: float = size.x + _plane_width
	plane.position = Vector2(x_pos, _lane_y(lane))
	plane_container.add_child(plane)
	_planes.append({"node": plane, "x": x_pos, "lane": lane, "scored": false})


func _create_plane_node() -> Node2D:
	# Top-down silhouette: fuselage + delta wings + tail stabilizers.
	# Drawn at reference scale, then uniformly scaled to match the slot.
	var plane := Node2D.new()
	plane.scale = Vector2(_scale, _scale)
	var ink: Color = Palette.INK_BLUE

	var body := Polygon2D.new()
	body.polygon = PackedVector2Array([
		Vector2(-35, 0),
		Vector2(-30, -5),
		Vector2(20, -5),
		Vector2(30, 0),
		Vector2(20, 5),
		Vector2(-30, 5),
	])
	body.color = ink
	plane.add_child(body)

	var wing_top := Polygon2D.new()
	wing_top.polygon = PackedVector2Array([
		Vector2(-8, -5),
		Vector2(5, -5),
		Vector2(0, -30),
		Vector2(-11, -30),
	])
	wing_top.color = ink
	plane.add_child(wing_top)

	var wing_bot := Polygon2D.new()
	wing_bot.polygon = PackedVector2Array([
		Vector2(-8, 5),
		Vector2(5, 5),
		Vector2(0, 30),
		Vector2(-11, 30),
	])
	wing_bot.color = ink
	plane.add_child(wing_bot)

	var tail_top := Polygon2D.new()
	tail_top.polygon = PackedVector2Array([
		Vector2(16, -5),
		Vector2(27, -5),
		Vector2(23, -18),
		Vector2(18, -18),
	])
	tail_top.color = ink
	plane.add_child(tail_top)

	var tail_bot := Polygon2D.new()
	tail_bot.polygon = PackedVector2Array([
		Vector2(16, 5),
		Vector2(27, 5),
		Vector2(23, 18),
		Vector2(18, 18),
	])
	tail_bot.color = ink
	plane.add_child(tail_bot)

	return plane


func _clear_planes() -> void:
	for pl in _planes:
		if is_instance_valid(pl.node):
			pl.node.queue_free()
	_planes.clear()


# --- Crash feedback --------------------------------------------------------

func _spawn_crash(at_pos: Vector2) -> void:
	var burst := Node2D.new()
	burst.position = at_pos
	burst.scale = Vector2(_scale, _scale)
	add_child(burst)

	var flash := Polygon2D.new()
	var fs: float = 28.0
	flash.polygon = PackedVector2Array([
		Vector2(-fs, -fs),
		Vector2(fs, -fs),
		Vector2(fs, fs),
		Vector2(-fs, fs),
	])
	flash.color = Color(1.0, 0.78, 0.78, 1.0)
	burst.add_child(flash)

	var tween := create_tween().set_parallel(true)

	for i in CRASH_DEBRIS_COUNT:
		var debris := Polygon2D.new()
		var ds: float = 9.0
		debris.polygon = PackedVector2Array([
			Vector2(0, -ds),
			Vector2(ds * 0.85, ds * 0.7),
			Vector2(-ds * 0.85, ds * 0.7),
		])
		debris.color = Palette.INK_BLUE
		debris.rotation = randf() * TAU
		burst.add_child(debris)

		var angle: float = TAU * float(i) / float(CRASH_DEBRIS_COUNT) + randf_range(-0.3, 0.3)
		var distance: float = randf_range(70.0, 130.0)
		var target_pos := Vector2(cos(angle) * distance, sin(angle) * distance)
		var rot_delta: float = randf_range(-3.0, 3.0)

		tween.tween_property(debris, "position", target_pos, CRASH_DURATION) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(debris, "rotation", debris.rotation + rot_delta, CRASH_DURATION)

	tween.tween_property(burst, "modulate:a", 0.0, CRASH_DURATION - 0.1).set_delay(0.1)
	tween.finished.connect(burst.queue_free)


func _flash_character() -> void:
	var coral: Color = Palette.CORAL
	var tween := create_tween()
	tween.tween_property(character, "modulate", coral, 0.08)
	tween.tween_property(character, "modulate", Color.WHITE, 0.32)


# --- Clouds ---------------------------------------------------------------

# random_x = true → place anywhere on screen (for initial population).
# random_x = false → spawn at the right edge so it drifts across.
func _spawn_cloud(random_x: bool) -> void:
	var cloud := _create_cloud_node()
	var x_pos: float = randf_range(0.0, size.x) if random_x else size.x + 140.0 * _scale
	var y_pos: float = randf_range(size.y * 0.05, size.y * 0.55)
	cloud.position = Vector2(x_pos, y_pos)
	cloud_container.add_child(cloud)
	_clouds.append({"node": cloud, "x": x_pos})


func _create_cloud_node() -> Node2D:
	var cloud := Node2D.new()
	var scale_factor: float = randf_range(0.75, 1.3) * _scale
	var poly := Polygon2D.new()
	poly.polygon = PackedVector2Array([
		Vector2(-55, 14),
		Vector2(-58, 2),
		Vector2(-48, -10),
		Vector2(-30, -18),
		Vector2(-15, -22),
		Vector2(0, -25),
		Vector2(18, -22),
		Vector2(35, -16),
		Vector2(50, -6),
		Vector2(55, 8),
		Vector2(48, 16),
		Vector2(20, 18),
		Vector2(-10, 18),
		Vector2(-35, 17),
	])
	poly.color = Color(1, 1, 1, 0.85)
	poly.scale = Vector2(scale_factor, scale_factor)
	cloud.add_child(poly)
	return cloud


func _clear_clouds() -> void:
	for c in _clouds:
		if is_instance_valid(c.node):
			c.node.queue_free()
	_clouds.clear()


# --- Lane indicators -------------------------------------------------------

func _rebuild_lane_indicators() -> void:
	for ind in _lane_indicators:
		if is_instance_valid(ind):
			ind.queue_free()
	_lane_indicators.clear()
	var ink: Color = Palette.INK_BLUE
	var line_color := Color(ink.r, ink.g, ink.b, 0.16)
	var inset: float = 40.0 * _scale
	for i in range(NUM_LANES):
		var line := ColorRect.new()
		line.size = Vector2(max(size.x - 2.0 * inset, 0.0), max(1.0, 2.0 * _scale))
		line.position = Vector2(inset, _lane_y(i) - 1.0 * _scale)
		line.color = line_color
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lane_indicators_root.add_child(line)
		_lane_indicators.append(line)


# --- Layout helpers --------------------------------------------------------

func _lane_y(lane: int) -> float:
	if NUM_LANES <= 1:
		return size.y / 2.0
	var pad: float = size.y * LANE_PADDING_RATIO
	var usable: float = size.y - 2.0 * pad
	return pad + usable * float(lane) / float(NUM_LANES - 1)


func _apply_character_position() -> void:
	var char_x: float = size.x * CHARACTER_X_RATIO
	# Idle hover bob keeps the character feeling alive between lane changes.
	var bob: float = sin(_time * 4.5) * 3.0 * _scale
	character.position = Vector2(
		char_x - _character_size / 2.0,
		_character_y - _character_size / 2.0 + bob
	)


# --- Input -----------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if _paused:
		return

	var tapped_y: float = -1.0
	if event is InputEventScreenTouch and event.pressed:
		tapped_y = event.position.y
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			tapped_y = event.position.y

	if tapped_y < 0.0:
		return

	var best_lane: int = 0
	var best_dist: float = INF
	for lane in range(NUM_LANES):
		var d: float = abs(tapped_y - _lane_y(lane))
		if d < best_dist:
			best_dist = d
			best_lane = lane
	_character_lane = best_lane
	_target_y = _lane_y(_character_lane)

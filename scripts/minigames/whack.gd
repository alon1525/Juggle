extends Panel

signal failed
signal scored(points: int)

@export var display_name: String = "Whack"
@export_multiline var tutorial_text: String = "Tap moles before they pop back down"
@export var intensity: int = 0  # Main.Intensity.HIGH

# 1.0 = HIGH pacing (slots 1/3). ~0.65 = LOW (slots 2/4). Lower means moles
# stay up longer and spawn less often.
@export var intensity_factor: float = 1.0

# --- Reference design (one full slot is 1080x1740) -------------------------
const REF_W := 1080.0
const REF_H := 1740.0

# --- Tunables (reference values at full size) ------------------------------
const GRID_COLS := 3
const GRID_ROWS := 4               # 12 holes — plenty of variety
const HOLE_RADIUS_REF := 90.0
const MOLE_RADIUS_REF := 76.0

const MOLE_LIFETIME_BASE := 1.7    # sec a mole stays up at intensity 1.0
const SPAWN_INTERVAL_BASE := 0.85  # sec between mole pop-ups at intensity 1.0
const MAX_ACTIVE_MOLES := 2

const RISE_TIME := 0.18            # sec to rise out of the hole
const FALL_TIME := 0.14            # sec to retract back down (after tap or miss)

const POINTS_PER_HIT := 3
const POST_HIT_INVULN := 0.5

# --- Derived (set per setup()) ---------------------------------------------
var _scale: float = 1.0
var _hole_radius: float = HOLE_RADIUS_REF
var _mole_radius: float = MOLE_RADIUS_REF
var _hole_positions: Array[Vector2] = []

# --- State -----------------------------------------------------------------
# Per-hole: {state: "empty"|"rising"|"up"|"falling", node: Node2D, life: float, lifetime: float}
var _holes: Array = []
var _spawn_timer: float = 0.0
var _invuln_time: float = 0.0
var _paused: bool = true

@onready var hole_container: Node2D = $HoleContainer
@onready var mole_container: Node2D = $MoleContainer


func _ready() -> void:
	set_process(false)
	set_process_input(false)


# --- §9.3 contract ---------------------------------------------------------

func setup(rect: Rect2) -> void:
	size = rect.size
	_recompute_scale(rect.size)
	_rebuild_holes()
	_clear_moles()
	_spawn_timer = SPAWN_INTERVAL_BASE / max(0.5, intensity_factor)
	_invuln_time = 0.0


func _recompute_scale(rect_size: Vector2) -> void:
	var sx: float = rect_size.x / REF_W
	var sy: float = rect_size.y / REF_H
	# Visual-size scale is floored at 0.7 so moles stay easy to tap in small
	# slots. Grid-cell caps still prevent overlap.
	_scale = lerp(0.7, 1.0, clamp(min(sx, sy), 0.0, 1.0))
	var max_r_x: float = (rect_size.x / GRID_COLS) * 0.45
	var max_r_y: float = (rect_size.y / GRID_ROWS) * 0.45
	_hole_radius = min(HOLE_RADIUS_REF * _scale, min(max_r_x, max_r_y))
	_mole_radius = _hole_radius * (MOLE_RADIUS_REF / HOLE_RADIUS_REF)


func pause_game() -> void:
	_paused = true
	set_process(false)
	set_process_input(false)


func resume_game() -> void:
	_paused = false
	set_process(true)
	set_process_input(true)


# --- Hole layout -----------------------------------------------------------

func _rebuild_holes() -> void:
	for child in hole_container.get_children():
		child.queue_free()
	for child in mole_container.get_children():
		child.queue_free()
	_holes.clear()
	_hole_positions.clear()

	var cell_w: float = size.x / GRID_COLS
	var cell_h: float = size.y / GRID_ROWS
	for r in GRID_ROWS:
		for c in GRID_COLS:
			var center := Vector2(cell_w * (c + 0.5), cell_h * (r + 0.5))
			_hole_positions.append(center)
			_draw_hole(center)
			_holes.append({
				"state": "empty",
				"node": null,
				"life": 0.0,
				"lifetime": 0.0,
				"rise_t": 0.0,
			})


func _draw_hole(at: Vector2) -> void:
	# Flat dark ellipse — implied 3D hole.
	var ink: Color = Palette.INK_GREEN
	var dark := Color(ink.r * 0.45, ink.g * 0.45, ink.b * 0.45, 0.55)
	var hole := Polygon2D.new()
	var rx: float = _hole_radius
	var ry: float = _hole_radius * 0.42
	var pts := PackedVector2Array()
	for i in 24:
		var a: float = TAU * float(i) / 24.0
		pts.append(at + Vector2(cos(a) * rx, sin(a) * ry))
	hole.polygon = pts
	hole.color = dark
	hole_container.add_child(hole)


# --- Update loop -----------------------------------------------------------

func _process(delta: float) -> void:
	if _paused:
		return

	if _invuln_time > 0.0:
		_invuln_time -= delta

	var speed_mul: float = GameState.get_speed_multiplier() * intensity_factor

	# Spawn cadence
	_spawn_timer -= delta * (0.7 + 0.3 * speed_mul)
	if _spawn_timer <= 0.0:
		_spawn_timer = SPAWN_INTERVAL_BASE / max(0.5, intensity_factor)
		_try_spawn_mole(speed_mul)

	# Per-hole tick
	for i in _holes.size():
		var h = _holes[i]
		match h.state:
			"rising":
				h.rise_t += delta
				_apply_mole_visual(i, clamp(h.rise_t / RISE_TIME, 0.0, 1.0), true)
				if h.rise_t >= RISE_TIME:
					h.state = "up"
					h.life = 0.0
			"up":
				h.life += delta
				if h.life >= h.lifetime:
					# Missed — penalty (respect invuln so two misses don't double-tap).
					_begin_fall(i)
					if _invuln_time <= 0.0:
						failed.emit()
						_invuln_time = POST_HIT_INVULN
			"falling":
				h.rise_t -= delta
				_apply_mole_visual(i, clamp(h.rise_t / FALL_TIME, 0.0, 1.0))
				if h.rise_t <= 0.0:
					_clear_hole(i)


func _try_spawn_mole(speed_mul: float) -> void:
	# Count actives (not in "empty")
	var actives: int = 0
	var empty_indices: Array[int] = []
	for i in _holes.size():
		if _holes[i].state == "empty":
			empty_indices.append(i)
		else:
			actives += 1

	if actives >= MAX_ACTIVE_MOLES or empty_indices.is_empty():
		return

	var pick: int = empty_indices[randi() % empty_indices.size()]
	_spawn_mole_at(pick, speed_mul)


func _spawn_mole_at(idx: int, speed_mul: float) -> void:
	var center: Vector2 = _hole_positions[idx]
	var mole := _create_mole_node()
	mole.position = center
	mole_container.add_child(mole)

	var h = _holes[idx]
	h.node = mole
	h.state = "rising"
	h.rise_t = 0.0
	h.lifetime = MOLE_LIFETIME_BASE / max(0.4, speed_mul)
	h.life = 0.0
	_apply_mole_visual(idx, 0.0)


func _begin_fall(idx: int) -> void:
	var h = _holes[idx]
	if h.state == "empty" or h.state == "falling":
		return
	h.state = "falling"
	# Carry visual height into the fall (so a hit at full-height starts from there).
	h.rise_t = FALL_TIME


func _clear_hole(idx: int) -> void:
	var h = _holes[idx]
	if is_instance_valid(h.node):
		h.node.queue_free()
	h.node = null
	h.state = "empty"
	h.life = 0.0
	h.rise_t = 0.0


func _clear_moles() -> void:
	for i in _holes.size():
		_clear_hole(i)


# --- Visuals ---------------------------------------------------------------

func _create_mole_node() -> Node2D:
	# Simple ink-green body with a pale "muzzle" oval + eyes. Drawn at unit
	# scale; _apply_mole_visual() handles scale + clip via Node2D scale.
	var mole := Node2D.new()
	mole.scale = Vector2(0.001, 0.001)  # Start invisibly small until first tick

	var ink: Color = Palette.INK_GREEN
	var body := Polygon2D.new()
	var r: float = _mole_radius
	var pts := PackedVector2Array()
	for i in 20:
		var a: float = TAU * float(i) / 20.0
		pts.append(Vector2(cos(a) * r, sin(a) * r * 0.95 - r * 0.05))
	body.polygon = pts
	body.color = ink
	mole.add_child(body)

	# Belly / muzzle highlight
	var muzzle := Polygon2D.new()
	var mr: float = _mole_radius * 0.55
	var muzzle_pts := PackedVector2Array()
	for i in 18:
		var a: float = TAU * float(i) / 18.0
		muzzle_pts.append(Vector2(cos(a) * mr, sin(a) * mr * 0.7 + _mole_radius * 0.15))
	muzzle.polygon = muzzle_pts
	muzzle.color = Color(1, 1, 1, 0.55)
	mole.add_child(muzzle)

	# Eyes
	for ex in [-1, 1]:
		var eye := Polygon2D.new()
		var er: float = _mole_radius * 0.10
		var eye_pts := PackedVector2Array()
		for i in 12:
			var a: float = TAU * float(i) / 12.0
			eye_pts.append(Vector2(cos(a) * er + ex * _mole_radius * 0.28, sin(a) * er - _mole_radius * 0.18))
		eye.polygon = eye_pts
		eye.color = Color.BLACK
		mole.add_child(eye)

	return mole


# t ∈ [0,1]: how far out of the hole the mole is. 0 = down, 1 = full height.
# overshoot=true (rising) applies a back-ease so the mole pops past full height
# and settles — much bouncier than a linear rise.
func _apply_mole_visual(idx: int, t: float, overshoot: bool = false) -> void:
	var h = _holes[idx]
	if h.node == null or not is_instance_valid(h.node):
		return
	var te: float = t
	if overshoot:
		var u: float = t - 1.0
		te = 1.0 + 2.70158 * u * u * u + 1.70158 * u * u
	# Scale Y from 0.0 → 1.0 (clipping by drawing partial body via scale).
	# X scale tweens too so it doesn't look like it's stretched out vertically.
	var y_scale: float = max(0.001, te)
	var x_scale: float = lerp(0.7, 1.0, t)
	h.node.scale = Vector2(x_scale, y_scale)


# Star burst at the whack point — the "bonk" readout.
func _spawn_bonk(at_pos: Vector2) -> void:
	var burst := Node2D.new()
	burst.position = at_pos - Vector2(0, _mole_radius * 0.5)
	add_child(burst)
	var tween := create_tween().set_parallel(true)
	for i in 6:
		var star := Polygon2D.new()
		var r: float = _mole_radius * 0.28
		var pts := PackedVector2Array()
		for j in 10:
			var a: float = TAU * float(j) / 10.0 - PI * 0.5
			var rad: float = r if j % 2 == 0 else r * 0.45
			pts.append(Vector2(cos(a) * rad, sin(a) * rad))
		star.polygon = pts
		star.color = Color(1, 0.85, 0.4, 1)
		burst.add_child(star)
		var angle: float = TAU * float(i) / 6.0 + randf_range(-0.3, 0.3)
		var dist: float = _mole_radius * randf_range(1.2, 2.0)
		tween.tween_property(star, "position",
				Vector2(cos(angle), sin(angle)) * dist, 0.38) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(star, "rotation", randf_range(-2.5, 2.5), 0.38)
		tween.tween_property(star, "scale", Vector2(0.2, 0.2), 0.38)
	tween.tween_property(burst, "modulate:a", 0.0, 0.38)
	tween.finished.connect(burst.queue_free)


# --- Input -----------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if _paused:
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

	# Hit-test against active "up" or "rising" moles (within mole radius).
	var hit_idx: int = -1
	var hit_dist: float = INF
	var radius_sq: float = _mole_radius * _mole_radius
	for i in _holes.size():
		var h = _holes[i]
		if h.state != "up" and h.state != "rising":
			continue
		var d_sq: float = (click_pos - _hole_positions[i]).length_squared()
		if d_sq <= radius_sq and d_sq < hit_dist:
			hit_dist = d_sq
			hit_idx = i

	if hit_idx < 0:
		return

	scored.emit(POINTS_PER_HIT)
	AudioManager.play_sfx("tap")
	_spawn_bonk(_hole_positions[hit_idx])
	_begin_fall(hit_idx)

extends Panel

signal failed
signal scored(points: int)

@export var display_name: String = "Memory"
@export_multiline var tutorial_text: String = "Watch the sequence, then tap the colors in order"
@export var intensity: int = 1  # Main.Intensity.LOW

# 1.0 = HIGH pacing (slots 1/3). ~0.65 = LOW (slots 2/4). Higher = faster flashes
# and longer starting sequences.
@export var intensity_factor: float = 1.0

# --- Reference design (one full slot is 1080x1740) -------------------------
const REF_W := 1080.0
const REF_H := 1740.0

# --- Tunables -------------------------------------------------------------
const NUM_PADS := 4                    # 2x2 grid
const PAD_GAP_REF := 24.0
const PAD_INSET_REF := 60.0            # padding from panel edges

const FLASH_ON_TIME_BASE := 0.7        # sec a pad stays lit during playback
const FLASH_GAP_BASE := 0.28           # sec between flashes
const POST_PLAYBACK_DELAY := 0.5       # sec pause before input window opens
const PAD_PRESS_FLASH := 0.18          # sec pad flashes when player taps it
const INITIAL_DELAY := 1.0             # sec before the first single-color flash

const POINTS_PER_STEP := 2             # scored per correctly-tapped pad
const POST_FAIL_DELAY := 0.6           # pause before restarting the sequence

enum Phase { IDLE, PLAYBACK, AWAIT_INPUT, RESOLVING }

# --- Derived ---------------------------------------------------------------
var _scale: float = 1.0
var _pad_rects: Array[Rect2] = []      # global within-panel rects
var _pad_panels: Array[Panel] = []
var _pad_overlays: Array[Panel] = []   # white fade overlay used for flashing
var _pad_colors: Array[Color] = [
	Palette.CORAL,
	Color("4a6db0"),                   # blue
	Color("3fb55c"),                   # green
	Color("e2a93b"),                   # warm gold
]

# --- State -----------------------------------------------------------------
var _phase: int = Phase.IDLE
var _sequence: Array[int] = []
var _input_idx: int = 0
var _phase_timer: float = 0.0
var _playback_step: int = 0
var _playback_on: bool = false
var _paused: bool = true


func _ready() -> void:
	set_process(false)
	set_process_input(false)


# --- §9.3 contract ---------------------------------------------------------

func setup(rect: Rect2) -> void:
	size = rect.size
	_recompute_scale(rect.size)
	_build_pads()
	_sequence.clear()
	_input_idx = 0
	_phase = Phase.IDLE
	_phase_timer = INITIAL_DELAY


func _recompute_scale(rect_size: Vector2) -> void:
	var sx: float = rect_size.x / REF_W
	var sy: float = rect_size.y / REF_H
	# Visual-size scale is floored at 0.7 so the 2×2 pads aren't cramped
	# in small slots.
	_scale = lerp(0.7, 1.0, clamp(min(sx, sy), 0.0, 1.0))


func pause_game() -> void:
	_paused = true
	set_process(false)
	set_process_input(false)


func resume_game() -> void:
	_paused = false
	set_process(true)
	set_process_input(true)


# --- Pad layout ------------------------------------------------------------

func _build_pads() -> void:
	# Tear down any previous pads.
	for p in _pad_panels:
		if is_instance_valid(p):
			p.queue_free()
	_pad_panels.clear()
	_pad_overlays.clear()
	_pad_rects.clear()

	var inset: float = PAD_INSET_REF * _scale
	var gap: float = PAD_GAP_REF * _scale
	var avail_w: float = size.x - inset * 2.0 - gap
	var avail_h: float = size.y - inset * 2.0 - gap
	var pad_w: float = avail_w / 2.0
	var pad_h: float = avail_h / 2.0

	for i in NUM_PADS:
		var col: int = i % 2
		var row: int = 0 if i < 2 else 1
		var pos := Vector2(
			inset + col * (pad_w + gap),
			inset + row * (pad_h + gap)
		)
		var rect := Rect2(pos, Vector2(pad_w, pad_h))
		_pad_rects.append(rect)

		var pad := Panel.new()
		pad.position = pos
		pad.size = Vector2(pad_w, pad_h)
		pad.pivot_offset = pad.size / 2.0
		pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sb := StyleBoxFlat.new()
		sb.bg_color = _dim_color(_pad_colors[i])
		var cr: int = max(8, int(round(28.0 * _scale)))
		sb.corner_radius_top_left = cr
		sb.corner_radius_top_right = cr
		sb.corner_radius_bottom_left = cr
		sb.corner_radius_bottom_right = cr
		pad.add_theme_stylebox_override("panel", sb)
		add_child(pad)
		_pad_panels.append(pad)

		# Overlay layer for flashing — same shape, modulate alpha to "light up".
		var overlay := Panel.new()
		overlay.size = pad.size
		overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var osb := StyleBoxFlat.new()
		osb.bg_color = _pad_colors[i]
		osb.corner_radius_top_left = cr
		osb.corner_radius_top_right = cr
		osb.corner_radius_bottom_left = cr
		osb.corner_radius_bottom_right = cr
		overlay.add_theme_stylebox_override("panel", osb)
		overlay.modulate.a = 0.0
		pad.add_child(overlay)
		_pad_overlays.append(overlay)


func _dim_color(c: Color) -> Color:
	# Desaturated/dimmed version of the pad color for the idle state.
	return Color(
		lerp(c.r, 0.92, 0.55),
		lerp(c.g, 0.92, 0.55),
		lerp(c.b, 0.92, 0.55),
		1.0
	)


# --- Phase loop ------------------------------------------------------------

func _process(delta: float) -> void:
	if _paused:
		return

	_phase_timer -= delta
	if _phase_timer > 0.0:
		return

	match _phase:
		Phase.IDLE:
			# Add a new step and begin playback.
			_sequence.append(randi() % NUM_PADS)
			_playback_step = 0
			_playback_on = false
			_phase = Phase.PLAYBACK
			_phase_timer = 0.3
		Phase.PLAYBACK:
			_advance_playback()
		Phase.RESOLVING:
			# Loop back into IDLE to grow the sequence.
			_phase = Phase.IDLE
			_phase_timer = 0.2


func _advance_playback() -> void:
	var on_time: float = FLASH_ON_TIME_BASE / max(0.5, intensity_factor)
	var gap_time: float = FLASH_GAP_BASE / max(0.5, intensity_factor)

	if _playback_on:
		# Turn current pad off, advance.
		_set_pad_lit(_sequence[_playback_step], false)
		_playback_step += 1
		if _playback_step >= _sequence.size():
			_phase = Phase.AWAIT_INPUT
			_phase_timer = POST_PLAYBACK_DELAY
			_input_idx = 0
			return
		_playback_on = false
		_phase_timer = gap_time
	else:
		_set_pad_lit(_sequence[_playback_step], true)
		_playback_on = true
		_phase_timer = on_time


func _set_pad_lit(idx: int, lit: bool) -> void:
	if idx < 0 or idx >= _pad_overlays.size():
		return
	var overlay: Panel = _pad_overlays[idx]
	if not is_instance_valid(overlay):
		return
	var tween := overlay.create_tween()
	tween.tween_property(overlay, "modulate:a", 1.0 if lit else 0.0, 0.08)
	# The whole pad breathes with the flash — reads far better than color alone.
	var pad: Panel = _pad_panels[idx]
	if is_instance_valid(pad):
		var pt := pad.create_tween()
		pt.tween_property(pad, "scale", Vector2(1.06, 1.06) if lit else Vector2.ONE, 0.1) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


# --- Input -----------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if _paused or _phase != Phase.AWAIT_INPUT:
		return

	# ScreenTouch ONLY — with touch emulation every tap arrives as both a touch
	# and a mouse event; the duplicate could re-tap the same pad and fail an
	# otherwise-correct sequence.
	if not (event is InputEventScreenTouch and event.pressed):
		return
	var click_pos: Vector2 = event.position

	var hit_idx: int = -1
	for i in _pad_rects.size():
		if _pad_rects[i].has_point(click_pos):
			hit_idx = i
			break
	if hit_idx < 0:
		return

	_flash_pad_press(hit_idx)

	if hit_idx == _sequence[_input_idx]:
		scored.emit(POINTS_PER_STEP)
		AudioManager.play_sfx("tap")
		_input_idx += 1
		if _input_idx >= _sequence.size():
			# Sequence complete — pause briefly, then grow.
			_celebrate_sequence()
			_phase = Phase.RESOLVING
			_phase_timer = 0.55
	else:
		# Wrong pad — fail and restart (sequence regrown from scratch).
		failed.emit()
		_sequence.clear()
		_input_idx = 0
		_phase = Phase.RESOLVING
		_phase_timer = POST_FAIL_DELAY


func _flash_pad_press(idx: int) -> void:
	if idx < 0 or idx >= _pad_overlays.size():
		return
	var overlay: Panel = _pad_overlays[idx]
	if not is_instance_valid(overlay):
		return
	var tween := overlay.create_tween()
	tween.tween_property(overlay, "modulate:a", 1.0, 0.04)
	tween.tween_property(overlay, "modulate:a", 0.0, PAD_PRESS_FLASH)
	# Physical press-down, then spring back.
	var pad: Panel = _pad_panels[idx]
	if is_instance_valid(pad):
		pad.scale = Vector2(0.92, 0.92)
		var pt := pad.create_tween()
		pt.tween_property(pad, "scale", Vector2.ONE, 0.2) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# Quick wave across all four pads when the player nails the whole sequence.
func _celebrate_sequence() -> void:
	for i in _pad_overlays.size():
		var overlay: Panel = _pad_overlays[i]
		if not is_instance_valid(overlay):
			continue
		var tween := overlay.create_tween()
		tween.tween_interval(0.06 * i)
		tween.tween_property(overlay, "modulate:a", 0.85, 0.08)
		tween.tween_property(overlay, "modulate:a", 0.0, 0.2)

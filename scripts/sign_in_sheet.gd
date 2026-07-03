extends CanvasLayer
# ─────────────────────────────────────────────────────────────────────────────
# Sign-in / sign-up sheet — the identity surface, cozy-arcade edition.
#
# A bottom sheet (matching the menu's sheet language) with the player's ball
# avatar on top, a friendly pitch, email+password form, and a candy CTA.
#
# Modes:
#   • SIGN_UP — default for anonymous users. Email + password creates an account
#     that inherits the current anonymous user's scores.
#   • SIGN_IN — for returning players on a new device. Replaces the current
#     (anonymous) session; guest scores on this device are lost by design.
#   • SIGNED_IN_INFO — already signed in: email chip, sign-out, delete-account.
#
# Instantiate via:
#   var sheet = preload("res://scripts/sign_in_sheet.gd").new()
#   add_child(sheet)
# ─────────────────────────────────────────────────────────────────────────────

const SCREEN_W := 1080.0
const SCREEN_H := 1920.0
const SHEET_H := 1010.0

# If the server doesn't answer in this long (e.g. paused project, dead wifi),
# un-busy the button and tell the player instead of spinning forever.
const REQUEST_WATCHDOG_SEC := 12.0

enum Mode { SIGN_UP, SIGN_IN, SIGNED_IN_INFO }

var _mode: int = Mode.SIGN_UP

# Two-tap confirmation state for the destructive delete-account action.
var _delete_confirm_armed: bool = false
var _delete_btn: Button = null

# Widget refs.
var _sheet: Panel = null
var _backdrop: ColorRect = null
var _title_lbl: Label = null
var _subtitle_lbl: Label = null
var _email_input: LineEdit = null
var _password_input: LineEdit = null
var _submit_btn: Button = null
var _submit_label: String = ""
var _status_wrap: PanelContainer = null
var _status_lbl: Label = null
var _form_container: VBoxContainer = null
var _busy_generation: int = 0


func _ready() -> void:
	layer = 60  # above the leaderboard overlay (50)
	_mode = Mode.SIGNED_IN_INFO if Supabase.is_signed_up() else Mode.SIGN_UP
	_build_ui()
	Supabase.identity_changed.connect(_on_identity_changed)


# ── Construction ────────────────────────────────────────────────────────────

func _build_ui() -> void:
	_backdrop = ColorRect.new()
	_backdrop.color = Color(0.29, 0.21, 0.15, 0.55)
	_backdrop.position = Vector2.ZERO
	_backdrop.size = Vector2(SCREEN_W, SCREEN_H)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_backdrop)
	_backdrop.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventScreenTouch and ev.pressed:
			_close()
	)

	# Bottom sheet card.
	_sheet = Panel.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD
	sb.corner_radius_top_left = 48
	sb.corner_radius_top_right = 48
	sb.shadow_color = Color(0.29, 0.21, 0.15, 0.30)
	sb.shadow_size = 32
	sb.shadow_offset = Vector2(0, -16)
	_sheet.add_theme_stylebox_override("panel", sb)
	_sheet.size = Vector2(SCREEN_W, SHEET_H)
	_sheet.position = Vector2(0, SCREEN_H)
	_sheet.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_sheet)

	var mc := MarginContainer.new()
	mc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for s in ["margin_left", "margin_right"]:
		mc.add_theme_constant_override(s, 56)
	mc.add_theme_constant_override("margin_top", 20)
	mc.add_theme_constant_override("margin_bottom", 40)
	_sheet.add_child(mc)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 16)
	mc.add_child(vb)

	# Grip.
	var grip := ColorRect.new()
	grip.color = Color("ecd9c2")
	grip.custom_minimum_size = Vector2(96, 10)
	grip.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vb.add_child(grip)

	# The player's avatar looks at you while you decide.
	var av_wrap := CenterContainer.new()
	vb.add_child(av_wrap)
	var av := BallAvatar.new()
	av.custom_minimum_size = Vector2(150, 150)
	av_wrap.add_child(av)

	_title_lbl = Label.new()
	_title_lbl.add_theme_color_override("font_color", Palette.INK)
	_title_lbl.add_theme_font_size_override("font_size", 46)
	_title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_title_lbl)

	_subtitle_lbl = Label.new()
	_subtitle_lbl.add_theme_color_override("font_color", Palette.INK_MUTED)
	_subtitle_lbl.add_theme_font_size_override("font_size", 24)
	_subtitle_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_subtitle_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_subtitle_lbl)

	# Dynamic form area — rebuilt when mode changes.
	_form_container = VBoxContainer.new()
	_form_container.add_theme_constant_override("separation", 14)
	vb.add_child(_form_container)

	# Status pill (errors / success) — hidden until needed.
	_status_wrap = PanelContainer.new()
	_status_wrap.visible = false
	_status_wrap.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_status_lbl = Label.new()
	_status_lbl.add_theme_font_size_override("font_size", 24)
	_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_wrap.add_child(_status_lbl)
	vb.add_child(_status_wrap)

	_render_form()

	# Entrance: backdrop fades while the sheet slides up.
	_backdrop.modulate.a = 0.0
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_backdrop, "modulate:a", 1.0, 0.2)
	tw.tween_property(_sheet, "position:y", SCREEN_H - SHEET_H, 0.26) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


# Render the auth form section based on _mode.
func _render_form() -> void:
	for c in _form_container.get_children():
		_form_container.remove_child(c)
		c.queue_free()
	if is_instance_valid(_status_wrap):
		_status_wrap.visible = false

	match _mode:
		Mode.SIGN_UP:
			_title_lbl.text = "Keep your scores forever"
			_subtitle_lbl.text = "Your progress stays as a guest — an account makes it survive new phones and puts your name on the board."
			_build_email_password_form("CREATE MY ACCOUNT", _on_sign_up_pressed)
			_form_container.add_child(_make_switch_link(
					"Already have an account?  Sign in",
					func() -> void: _set_mode(Mode.SIGN_IN)))
		Mode.SIGN_IN:
			_title_lbl.text = "Welcome back!"
			_subtitle_lbl.text = "Sign in with your account email. Guest progress on this device will be replaced."
			_build_email_password_form("SIGN IN", _on_sign_in_pressed)
			_form_container.add_child(_make_switch_link(
					"New here?  Create an account",
					func() -> void: _set_mode(Mode.SIGN_UP)))
		Mode.SIGNED_IN_INFO:
			_title_lbl.text = "You're all set!"
			_subtitle_lbl.text = "Scores save to your account automatically."
			var chip := PanelContainer.new()
			chip.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			var chip_sb := StyleBoxFlat.new()
			chip_sb.bg_color = Palette.Q_MINT_FILL
			for r in ["corner_radius_top_left", "corner_radius_top_right",
					"corner_radius_bottom_left", "corner_radius_bottom_right"]:
				chip_sb.set(r, 999)
			chip_sb.content_margin_left = 28
			chip_sb.content_margin_right = 28
			chip_sb.content_margin_top = 12
			chip_sb.content_margin_bottom = 12
			chip.add_theme_stylebox_override("panel", chip_sb)
			var email_lbl := Label.new()
			email_lbl.text = "✓  " + Supabase.email
			email_lbl.add_theme_color_override("font_color", Palette.Q_MINT_DEEP)
			email_lbl.add_theme_font_size_override("font_size", 26)
			chip.add_child(email_lbl)
			var chip_center := CenterContainer.new()
			chip_center.add_child(chip)
			_form_container.add_child(chip_center)
			var sep := Control.new()
			sep.custom_minimum_size = Vector2(0, 8)
			_form_container.add_child(sep)
			_form_container.add_child(_make_secondary_button("SIGN OUT",
					_on_sign_out_pressed))
			_delete_confirm_armed = false
			_delete_btn = _make_danger_button("Delete my account",
					_on_delete_account_pressed)
			_form_container.add_child(_delete_btn)

	# Close affordance at the bottom of every mode.
	var close_btn := _make_switch_link("Not now", _close)
	close_btn.add_theme_color_override("font_color", Palette.INK_FAINT)
	_form_container.add_child(close_btn)


func _build_email_password_form(submit_label: String, on_submit: Callable) -> void:
	_email_input = _make_text_input("you@example.com")
	_email_input.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS
	_form_container.add_child(_email_input)

	_password_input = _make_text_input("Password (6+ characters)")
	_password_input.secret = true
	_password_input.text_submitted.connect(func(_t: String) -> void: on_submit.call())
	_form_container.add_child(_password_input)

	_submit_label = submit_label
	_submit_btn = _make_primary_button(submit_label, on_submit)
	_form_container.add_child(_submit_btn)


# ── Widget helpers ───────────────────────────────────────────────────────────

func _make_text_input(placeholder: String) -> LineEdit:
	var le := LineEdit.new()
	le.placeholder_text = placeholder
	le.custom_minimum_size = Vector2(0, 96)
	le.add_theme_font_size_override("font_size", 30)
	le.add_theme_color_override("font_color", Palette.INK)
	le.add_theme_color_override("font_placeholder_color",
			Color(Palette.INK_FAINT.r, Palette.INK_FAINT.g, Palette.INK_FAINT.b, 0.8))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD_INSET
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 24)
	sb.border_color = Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		sb.set(side, 2)
	sb.content_margin_left = 26
	sb.content_margin_right = 26
	le.add_theme_stylebox_override("normal", sb)
	var focus := sb.duplicate() as StyleBoxFlat
	focus.border_color = Palette.Q_CORAL_INK
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		focus.set(side, 3)
	le.add_theme_stylebox_override("focus", focus)
	return le


# Candy CTA — coral fill with a fat bottom lip, matching the menu's PLAY.
func _make_primary_button(text: String, on_press: Callable) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, 116)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 36)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.7))
	var mk := func(fill: Color, lip: int) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = fill
		for r in ["corner_radius_top_left", "corner_radius_top_right",
				"corner_radius_bottom_left", "corner_radius_bottom_right"]:
			s.set(r, 28)
		s.border_color = Palette.A_EDGE
		s.border_width_bottom = lip
		return s
	btn.add_theme_stylebox_override("normal", mk.call(Palette.A_BOT, 10))
	btn.add_theme_stylebox_override("hover", mk.call(Palette.A_TOP, 10))
	btn.add_theme_stylebox_override("pressed", mk.call(Palette.A_EDGE, 3))
	btn.add_theme_stylebox_override("disabled", mk.call(Color("e8b49b"), 10))
	btn.pressed.connect(on_press)
	return btn


func _make_secondary_button(text: String, on_press: Callable) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, 92)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 30)
	btn.add_theme_color_override("font_color", Palette.INK)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 24)
	sb.border_color = Palette.HAIRLINE
	for side in ["border_width_left", "border_width_top", "border_width_right"]:
		sb.set(side, 3)
	sb.border_width_bottom = 6
	btn.add_theme_stylebox_override("normal", sb)
	btn.add_theme_stylebox_override("hover", sb)
	btn.add_theme_stylebox_override("pressed", sb)
	btn.pressed.connect(on_press)
	return btn


func _make_switch_link(text: String, on_press: Callable) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.flat = true
	btn.custom_minimum_size = Vector2(0, 60)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 26)
	btn.add_theme_color_override("font_color", Palette.Q_CORAL_INK)
	for st in ["normal", "hover", "pressed", "focus"]:
		btn.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	btn.pressed.connect(on_press)
	return btn


func _make_danger_button(text: String, on_press: Callable) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, 72)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 24)
	btn.add_theme_color_override("font_color", Palette.HEART_DEEP)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 20)
	sb.border_color = Color(Palette.HEART.r, Palette.HEART.g, Palette.HEART.b, 0.45)
	for side in ["border_width_left", "border_width_top",
			"border_width_right", "border_width_bottom"]:
		sb.set(side, 2)
	for st in ["normal", "hover", "pressed"]:
		btn.add_theme_stylebox_override(st, sb)
	btn.pressed.connect(on_press)
	return btn


# ── Actions ────────────────────────────────────────────────────────────────

func _set_mode(m: int) -> void:
	_mode = m
	_render_form()


func _on_sign_up_pressed() -> void:
	var email := _email_input.text.strip_edges()
	var password := _password_input.text
	if not _validate_email_password(email, password):
		return
	_set_submit_busy(true)
	var gen := _busy_generation
	Supabase.sign_up_email(email, password, func(ok: bool, err: String) -> void:
		if gen != _busy_generation:
			return  # watchdog already handled this attempt
		_set_submit_busy(false)
		if ok:
			_mode = Mode.SIGNED_IN_INFO
			_render_form()
			_show_status("Account created — welcome!", false)
		else:
			_show_status(err if not err.is_empty() else "Sign up failed — please try again.", true)
	)
	_start_watchdog(gen)


func _on_sign_in_pressed() -> void:
	var email := _email_input.text.strip_edges()
	var password := _password_input.text
	if not _validate_email_password(email, password):
		return
	_set_submit_busy(true)
	var gen := _busy_generation
	Supabase.sign_in_email(email, password, func(ok: bool, err: String) -> void:
		if gen != _busy_generation:
			return
		_set_submit_busy(false)
		if ok:
			_mode = Mode.SIGNED_IN_INFO
			_render_form()
			_show_status("Signed in!", false)
		else:
			_show_status(err if not err.is_empty() else "Sign in failed — check your details.", true)
	)
	_start_watchdog(gen)


# If the server never answers (paused backend, no network), unstick the form.
func _start_watchdog(gen: int) -> void:
	get_tree().create_timer(REQUEST_WATCHDOG_SEC).timeout.connect(func() -> void:
		if not is_instance_valid(self) or gen != _busy_generation:
			return
		if is_instance_valid(_submit_btn) and _submit_btn.disabled:
			_busy_generation += 1  # invalidate the in-flight callback
			_set_submit_busy(false)
			_show_status("Can't reach the server — check your connection and try again.", true)
	)


func _on_sign_out_pressed() -> void:
	Supabase.sign_out()
	_mode = Mode.SIGN_UP
	_render_form()
	_show_status("Signed out — playing as guest again.", false)


# First tap arms the button (4s window); second tap actually deletes.
# Required by store policy: in-app account deletion must be possible.
func _on_delete_account_pressed() -> void:
	if not _delete_confirm_armed:
		_delete_confirm_armed = true
		if is_instance_valid(_delete_btn):
			_delete_btn.text = "Tap again to permanently delete"
		get_tree().create_timer(4.0).timeout.connect(_disarm_delete)
		return
	_delete_confirm_armed = false
	if is_instance_valid(_delete_btn):
		_delete_btn.disabled = true
		_delete_btn.text = "Deleting…"
	Supabase.delete_account(func(ok: bool, err: String) -> void:
		if ok:
			_mode = Mode.SIGN_UP
			_render_form()
			_show_status("Account deleted.", false)
		else:
			if is_instance_valid(_delete_btn):
				_delete_btn.disabled = false
				_delete_btn.text = "Delete my account"
			_show_status(err if not err.is_empty() else "Delete failed — please try again.", true)
	)


func _disarm_delete() -> void:
	_delete_confirm_armed = false
	if is_instance_valid(_delete_btn) and _mode == Mode.SIGNED_IN_INFO:
		_delete_btn.text = "Delete my account"


func _validate_email_password(email: String, password: String) -> bool:
	if not email.contains("@") or not email.contains("."):
		_show_status("That doesn't look like an email address.", true)
		return false
	if password.length() < 6:
		_show_status("Password needs at least 6 characters.", true)
		return false
	return true


func _set_submit_busy(busy: bool) -> void:
	if busy:
		_busy_generation += 1
	if is_instance_valid(_submit_btn):
		_submit_btn.disabled = busy
		_submit_btn.text = "Working…" if busy else _submit_label


func _show_status(text: String, is_error: bool) -> void:
	if not is_instance_valid(_status_wrap):
		return
	_status_lbl.text = text
	_status_lbl.add_theme_color_override("font_color",
			Palette.HEART_DEEP if is_error else Palette.Q_MINT_DEEP)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("ffe3e3") if is_error else Palette.Q_MINT_FILL
	for r in ["corner_radius_top_left", "corner_radius_top_right",
			"corner_radius_bottom_left", "corner_radius_bottom_right"]:
		sb.set(r, 18)
	sb.content_margin_left = 24
	sb.content_margin_right = 24
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	_status_wrap.add_theme_stylebox_override("panel", sb)
	_status_wrap.visible = true
	# Pop the pill so state changes are impossible to miss.
	_status_wrap.pivot_offset = _status_wrap.size * 0.5
	_status_wrap.scale = Vector2(0.8, 0.8)
	var tw := create_tween()
	tw.tween_property(_status_wrap, "scale", Vector2.ONE, 0.25) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _on_identity_changed() -> void:
	# If the mode no longer matches reality (signed in elsewhere), re-render.
	if _mode == Mode.SIGNED_IN_INFO and not Supabase.is_signed_up():
		_set_mode(Mode.SIGN_UP)


func _close() -> void:
	# Slide down + fade, then free.
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_sheet, "position:y", SCREEN_H, 0.2) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.tween_property(_backdrop, "modulate:a", 0.0, 0.2)
	tw.chain().tween_callback(queue_free)

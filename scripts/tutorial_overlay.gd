extends Control

signal tutorial_dismissed
signal dismissed

@onready var title_label: Label = $Card/Content/TitleLabel
@onready var text_label: Label = $Card/Content/TextLabel
@onready var tap_prompt: Label = $Card/Content/TapPrompt


func _ready() -> void:
	visible = false
	# Dim the gameplay rather than hiding it — the player should still see what
	# they're about to play while reading the instructions on the card above.
	$Backdrop.color = Color(0, 0, 0, 0.55)
	$Backdrop.modulate.a = 1.0
	title_label.add_theme_color_override("font_color", Palette.TEXT_DARK)
	text_label.add_theme_color_override("font_color", Palette.TEXT_DARK)
	tap_prompt.add_theme_color_override("font_color", Palette.CORAL)
	# Pulse TapPrompt: 1.0 → 0.4 → 1.0 over 1.0s, looping forever
	# Note: set_loops() with no argument = infinite; set_loops(0) = run once
	var tween: Tween = create_tween().set_loops().set_trans(Tween.TRANS_SINE)
	tween.tween_property(tap_prompt, "modulate:a", 0.4, 0.5)
	tween.tween_property(tap_prompt, "modulate:a", 1.0, 0.5)


func show_tutorial(display_name: String, text: String) -> void:
	title_label.text = display_name.to_upper()
	text_label.text = text
	visible = true


func _input(event: InputEvent) -> void:
	if not visible:
		return
	var pressed: bool = (
		(event is InputEventScreenTouch and event.pressed)
		or (event is InputEventMouseButton and event.pressed)
		or (event is InputEventKey and event.pressed and not event.echo)
	)
	if pressed:
		_dismiss()
		get_viewport().set_input_as_handled()


func _dismiss() -> void:
	visible = false
	tutorial_dismissed.emit()
	dismissed.emit()

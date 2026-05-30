extends CanvasLayer

signal restart_requested
signal menu_requested

@onready var content: Control = $Content
@onready var score_label: Label = $Content/Panel/VBox/ScoreLabel
@onready var restart_button: Button = $Content/Panel/VBox/RestartButton
@onready var menu_button: Button = $Content/Panel/VBox/MenuButton


func _ready() -> void:
	score_label.text = str(GameState.score)
	restart_button.pressed.connect(_on_restart_pressed)
	menu_button.pressed.connect(_on_menu_pressed)
	content.modulate.a = 0.0
	var tween := create_tween()
	tween.tween_property(content, "modulate:a", 1.0, 0.3)


func _on_restart_pressed() -> void:
	GameState.reset()
	restart_requested.emit()
	queue_free()


func _on_menu_pressed() -> void:
	menu_requested.emit()
	queue_free()

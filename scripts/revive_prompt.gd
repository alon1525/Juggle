extends CanvasLayer

signal revive_accepted
signal revive_declined

@onready var content: Control = $Content
@onready var watch_button: Button = $Content/Panel/VBox/WatchButton
@onready var decline_button: Button = $Content/Panel/VBox/DeclineButton


func _ready() -> void:
	watch_button.pressed.connect(_on_watch_pressed)
	decline_button.pressed.connect(_on_decline_pressed)
	content.modulate.a = 0.0
	var tween := create_tween()
	tween.tween_property(content, "modulate:a", 1.0, 0.3)


func _on_watch_pressed() -> void:
	# Placeholder: ad SDK not integrated yet. Grant the revive immediately.
	revive_accepted.emit()
	queue_free()


func _on_decline_pressed() -> void:
	revive_declined.emit()
	queue_free()

extends Node2D

# Debug-only slot filler. `failed`/`scored` are part of the §9.3 minigame
# contract main.gd connects to; the placeholder never emits them itself.
@warning_ignore("unused_signal")
signal failed
@warning_ignore("unused_signal")
signal scored(points: int)

@export var display_name: String = "PLACEHOLDER"
@export var tutorial_text: String = "Debug slot — does nothing yet"
# Real minigames will add: @export var intensity: Main.Intensity

# Set by Main before setup() so the placeholder shows the correct pastel.
var slot_color: Color = Color.WHITE

@onready var bg: ColorRect = $Bg

var _paused: bool = false


func setup(rect: Rect2) -> void:
	bg.position = Vector2.ZERO
	bg.size = rect.size
	bg.color = slot_color


func pause_game() -> void:
	_paused = true


func resume_game() -> void:
	_paused = false

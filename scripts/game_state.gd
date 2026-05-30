extends Node

signal lives_changed(new_lives)
signal score_changed(new_score)
signal difficulty_changed(new_level)
signal game_over
signal paused_changed(is_paused: bool)

const MAX_DIFFICULTY = 10

# Gameplay state — reset each run
var lives: int = 3
var score: int = 0
var difficulty_level: int = 0
var game_running: bool = false
var revive_used: bool = false
var paused_for_tutorial: bool = false

# Persistent across runs — set by main menu
var starting_lives: int = 3
var difficulty_preset: int = 1       # 0=Easy  1=Normal  2=Hard
var sound_enabled: bool = true
var show_tutorials: bool = true
var game_mode: int = 0               # 0=Classic (drip-feed)  1=Chaos (all 4 at once)
var best_score: int = 0
var menu_spawn_order: Array[int] = [] # empty = use main.gd default algorithm

# Starting difficulty offset per preset (Easy=0, Normal=0, Hard=3)
const _DIFF_START := [0, 0, 3]


func update_best_score(s: int) -> void:
	if s > best_score:
		best_score = s


func reset():
	lives = starting_lives
	score = 0
	difficulty_level = _DIFF_START[difficulty_preset]
	revive_used = false
	game_running = true
	lives_changed.emit(lives)
	score_changed.emit(score)
	difficulty_changed.emit(difficulty_level)

func lose_life():
	if not game_running: return
	lives -= 1
	lives_changed.emit(lives)
	if lives <= 0:
		game_running = false
		game_over.emit()

func add_score(points: int):
	score += points
	score_changed.emit(score)

func increase_difficulty():
	difficulty_level = min(difficulty_level + 1, MAX_DIFFICULTY)
	difficulty_changed.emit(difficulty_level)

func decrease_difficulty(amount: int) -> void:
	difficulty_level = max(0, difficulty_level - amount)
	difficulty_changed.emit(difficulty_level)

func get_speed_multiplier() -> float:
	# Starts at 0.7 (easier intro), ramps to 2.5 at MAX_DIFFICULTY=10.
	return 0.7 + (difficulty_level * 0.18)

func set_tutorial_pause(paused: bool) -> void:
	paused_for_tutorial = paused
	paused_changed.emit(paused)

func use_revive() -> bool:
	if revive_used: return false
	revive_used = true
	lives = 1
	game_running = true
	lives_changed.emit(lives)
	return true

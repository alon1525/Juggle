extends Node

signal lives_changed(new_lives)
signal score_changed(new_score)
signal difficulty_changed(new_level)
signal game_over
signal paused_changed(is_paused: bool)
signal avatar_changed

const MAX_DIFFICULTY = 10
const SAVE_PATH := "user://juggle.cfg"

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

# Player avatar — face + ball color indices into BallAvatar's tables.
var avatar_face: int = 0
var avatar_color: int = 0

# Lifetime stats (persisted).
var total_runs: int = 0
var time_played_sec: float = 0.0

# Daily streak (persisted) — consecutive calendar days with at least one run.
var streak_days: int = 0
var last_play_date: String = ""

# Starting difficulty offset per preset (Easy=0, Normal=0, Hard=3)
const _DIFF_START := [0, 0, 3]


func _ready() -> void:
	load_persistent()


func _process(delta: float) -> void:
	if game_running and not paused_for_tutorial:
		time_played_sec += delta


func update_best_score(s: int) -> void:
	if s > best_score:
		best_score = s
		save_persistent()


# Bump the daily streak: same day = no change, consecutive day = +1,
# gap (or first ever run) = reset to 1.
func _update_streak() -> void:
	var today: String = Time.get_date_string_from_system()
	if last_play_date == today:
		return
	if last_play_date != "":
		var today_u: int = Time.get_unix_time_from_datetime_string(today + "T00:00:00")
		var last_u: int = Time.get_unix_time_from_datetime_string(last_play_date + "T00:00:00")
		var day_gap: int = int(round(float(today_u - last_u) / 86400.0))
		streak_days = streak_days + 1 if day_gap == 1 else 1
	else:
		streak_days = 1
	last_play_date = today
	save_persistent()


func set_avatar(face: int, color: int) -> void:
	avatar_face = face
	avatar_color = color
	save_persistent()
	avatar_changed.emit()


# --- Disk persistence (user://juggle.cfg) -----------------------------------

func save_persistent() -> void:
	var cf := ConfigFile.new()
	cf.set_value("profile", "best_score", best_score)
	cf.set_value("profile", "avatar_face", avatar_face)
	cf.set_value("profile", "avatar_color", avatar_color)
	cf.set_value("profile", "total_runs", total_runs)
	cf.set_value("profile", "time_played_sec", time_played_sec)
	cf.set_value("profile", "streak_days", streak_days)
	cf.set_value("profile", "last_play_date", last_play_date)
	cf.set_value("settings", "lives", starting_lives)
	cf.set_value("settings", "difficulty", difficulty_preset)
	cf.set_value("settings", "sound", sound_enabled)
	cf.set_value("settings", "tutorials", show_tutorials)
	cf.set_value("settings", "mode", game_mode)
	cf.set_value("settings", "order", Array(menu_spawn_order))
	cf.save(SAVE_PATH)


func load_persistent() -> void:
	var cf := ConfigFile.new()
	if cf.load(SAVE_PATH) != OK:
		return
	best_score = cf.get_value("profile", "best_score", 0)
	avatar_face = cf.get_value("profile", "avatar_face", 0)
	avatar_color = cf.get_value("profile", "avatar_color", 0)
	total_runs = cf.get_value("profile", "total_runs", 0)
	time_played_sec = cf.get_value("profile", "time_played_sec", 0.0)
	streak_days = cf.get_value("profile", "streak_days", 0)
	last_play_date = cf.get_value("profile", "last_play_date", "")
	starting_lives = cf.get_value("settings", "lives", 3)
	difficulty_preset = cf.get_value("settings", "difficulty", 1)
	sound_enabled = cf.get_value("settings", "sound", true)
	show_tutorials = cf.get_value("settings", "tutorials", true)
	game_mode = cf.get_value("settings", "mode", 0)
	var order: Array = cf.get_value("settings", "order", [])
	menu_spawn_order.clear()
	for x in order:
		if x is int or x is float:
			menu_spawn_order.append(int(x))


func reset():
	lives = starting_lives
	score = 0
	difficulty_level = _DIFF_START[difficulty_preset]
	revive_used = false
	game_running = true
	total_runs += 1
	_update_streak()
	lives_changed.emit(lives)
	score_changed.emit(score)
	difficulty_changed.emit(difficulty_level)

func lose_life():
	if not game_running: return
	lives -= 1
	lives_changed.emit(lives)
	if lives <= 0:
		game_running = false
		save_persistent()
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

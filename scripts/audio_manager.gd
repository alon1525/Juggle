extends Node

# AudioManager — autoload singleton for game audio.
#
# API:
#   play_sfx(name)   — fire-and-forget short sound by short name
#   play_music(name) — start (or restart) a looping background track
#   stop_music()     — stop the current music
#
# Auto-wiring (via GameState — all minigame scored/failed events flow through it):
#   GameState.score_changed → "score" on increase
#   GameState.lives_changed → "fail"  on a non-fatal drop
#   GameState.game_over     → "game_over"
#
# Missing files log a warning instead of failing — the game runs silently.

const SFX_PATHS := {
	"tap":       "res://assets/tap.mp3",
	"fail":      "res://assets/fail.wav",
	"game_over": "res://assets/gameover.wav",
}

const MUSIC_PATHS := {
	"background": "res://assets/background.mp3",
}

# Per-SFX voice count so rapid plays of the same sound can overlap cleanly.
const SFX_POLYPHONY := 3
const SFX_VOLUME_DB := 4.0          # gentle boost so SFX cut through the music
const MUSIC_VOLUME_DB := -14.0      # background music sits well below SFX
const MUSIC_FADE_OUT := 0.4

var _sfx_players: Dictionary = {}        # name → Array[AudioStreamPlayer]
var _sfx_next_voice: Dictionary = {}     # name → next round-robin index
var _music_player: AudioStreamPlayer = null

var _last_lives: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

	_setup_sfx()
	_setup_music_player()
	_connect_game_state_signals()

	# Honor the persisted preference from a previous session.
	if has_node("/root/GameState"):
		set_muted(not get_node("/root/GameState").sound_enabled)

	play_music("background")


# Mute or unmute ALL game audio by toggling the Master bus.
# Called by the main-menu sound switch.
func set_muted(value: bool) -> void:
	var idx := AudioServer.get_bus_index("Master")
	if idx >= 0:
		AudioServer.set_bus_mute(idx, value)


# --- Public API -----------------------------------------------------------

func play_sfx(key: String) -> void:
	if not _sfx_players.has(key):
		push_warning("AudioManager: no SFX registered as '%s'" % key)
		return
	var voices: Array = _sfx_players[key]
	if voices.is_empty():
		return
	var idx: int = _sfx_next_voice.get(key, 0)
	voices[idx].play()
	_sfx_next_voice[key] = (idx + 1) % voices.size()


func play_music(key: String) -> void:
	if _music_player == null:
		return
	if not MUSIC_PATHS.has(key):
		push_warning("AudioManager: no music registered as '%s'" % key)
		return
	var stream: AudioStream = _try_load_stream(MUSIC_PATHS[key])
	if stream == null:
		return
	_set_loop(stream, true)
	_music_player.stream = stream
	_music_player.play()


func stop_music() -> void:
	if _music_player != null and _music_player.playing:
		_music_player.stop()


# --- Setup ----------------------------------------------------------------

func _setup_sfx() -> void:
	for key in SFX_PATHS:
		var base_stream: AudioStream = _try_load_stream(SFX_PATHS[key])
		if base_stream == null:
			continue
		_set_loop(base_stream, false)
		var voices: Array = []
		for i in range(SFX_POLYPHONY):
			var player := AudioStreamPlayer.new()
			# Each voice gets its OWN stream instance — sharing a single MP3 stream
			# across multiple players can leave one silent on rapid retriggers.
			player.stream = base_stream.duplicate()
			player.volume_db = SFX_VOLUME_DB
			add_child(player)
			voices.append(player)
		_sfx_players[key] = voices
		_sfx_next_voice[key] = 0


func _setup_music_player() -> void:
	_music_player = AudioStreamPlayer.new()
	_music_player.volume_db = MUSIC_VOLUME_DB
	add_child(_music_player)


func _connect_game_state_signals() -> void:
	if not has_node("/root/GameState"):
		push_warning("AudioManager: GameState autoload not found — SFX auto-wiring skipped")
		return
	var gs := get_node("/root/GameState")
	_last_lives = gs.lives
	gs.lives_changed.connect(_on_lives_changed)
	gs.game_over.connect(_on_game_over)


# --- Signal handlers ------------------------------------------------------

func _on_lives_changed(new_lives: int) -> void:
	# Only play "fail" on a non-fatal drop — game_over has its own sound for the
	# killing blow, and reset() emitting lives_changed(3) shouldn't trigger it.
	if new_lives < _last_lives and new_lives > 0:
		play_sfx("fail")
	# Lives jumping up means a new run is starting — bring back the music.
	if new_lives > _last_lives and _music_player != null and not _music_player.playing:
		play_music("background")
	_last_lives = new_lives


func _on_game_over() -> void:
	play_sfx("game_over")
	_fade_out_music(MUSIC_FADE_OUT)


func _fade_out_music(duration: float) -> void:
	if _music_player == null or not _music_player.playing:
		return
	var start_db: float = _music_player.volume_db
	var tween := create_tween()
	tween.tween_property(_music_player, "volume_db", -40.0, duration)
	tween.tween_callback(func() -> void:
		_music_player.stop()
		_music_player.volume_db = start_db
	)


# --- Helpers --------------------------------------------------------------

func _try_load_stream(path: String) -> AudioStream:
	if not ResourceLoader.exists(path):
		push_warning("AudioManager: missing audio file at '%s'" % path)
		return null
	var res: Resource = load(path)
	if res == null or not (res is AudioStream):
		push_warning("AudioManager: failed to load AudioStream at '%s'" % path)
		return null
	return res


func _set_loop(stream: AudioStream, value: bool) -> void:
	# AudioStreamMP3 / AudioStreamOggVorbis expose `loop` (bool).
	# AudioStreamWAV uses `loop_mode` (enum). We tolerate either or neither.
	if "loop" in stream:
		stream.loop = value
	elif "loop_mode" in stream:
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD if value else AudioStreamWAV.LOOP_DISABLED

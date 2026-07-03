extends Node
# ─────────────────────────────────────────────────────────────────────────────
# Supabase client — autoload singleton.
#
# Identity model (post-auth refactor):
#   On first launch we call /auth/v1/signup with no email/password — that
#   creates a real Supabase auth user with is_anonymous=true and hands back a
#   JWT. The session is persisted to user://session.cfg; on next launch we
#   reuse it (refreshing if expired). Scores are tagged with auth.uid().
#
#   When the player taps "Create account", we call updateUser with email +
#   password. The SAME auth user gets the email attached, is_anonymous flips
#   to false, and every existing score row (already keyed to that user_id)
#   carries over with zero migration logic on our side.
#
#   When an existing user signs in on a new device, we call sign_in_email,
#   which replaces the local anonymous session with their permanent one. Any
#   guest scores on the device are lost — that's intentional, since the
#   player explicitly chose to switch to their existing account.
#
# Public API:
#   submit_score(score, mode, difficulty)            → fire-and-forget
#   fetch_top(mode, difficulty, limit, on_done)      → on_done.call(rows)
#   fetch_player_rank(mode, difficulty, on_done)     → on_done.call(rank_or_-1)
#   sign_up_email(email, password, on_done)          → on_done.call(ok, err)
#   sign_in_email(email, password, on_done)          → on_done.call(ok, err)
#   sign_out()                                       → starts fresh anonymous
#   set_player_name(name)                            → local rename
#
# Signals:
#   session_ready    — fires when we have a valid JWT (anonymous or real)
#   identity_changed — fires on any identity update (sign-in, sign-out, rename)
#   score_submitted  — fires after each submit_score
# ─────────────────────────────────────────────────────────────────────────────

const SUPABASE_URL := "https://crcaglhfauesewfkujzt.supabase.co"
const SUPABASE_ANON_KEY := "sb_publishable_PVt5QUS34S1KIRsT7Z_2WQ_YUA0YIrj"

const _SESSION_PATH := "user://session.cfg"
const _NAME_PATH := "user://identity.cfg"

# ── Session state ───────────────────────────────────────────────────────────
var user_id: String = ""
var access_token: String = ""
var refresh_token: String = ""
var is_anonymous: bool = true
var email: String = ""

# ── Local-only display name (independent of the auth identity) ──────────────
var player_name: String = ""

var _session_ready: bool = false

signal session_ready
signal identity_changed
signal score_submitted(success: bool)


func _ready() -> void:
	_load_local_name()
	_bootstrap_session()


# ── Identity bootstrap ──────────────────────────────────────────────────────

func _bootstrap_session() -> void:
	if not _is_configured():
		push_warning("[Supabase] URL/key not configured — no session.")
		return
	if _load_saved_session():
		# Try the saved token; on 401 we'll refresh; on refresh fail we re-anon.
		_verify_session()
	else:
		_signup_anonymous()


func _load_saved_session() -> bool:
	var cfg := ConfigFile.new()
	if cfg.load(_SESSION_PATH) != OK:
		return false
	user_id = cfg.get_value("session", "user_id", "")
	access_token = cfg.get_value("session", "access_token", "")
	refresh_token = cfg.get_value("session", "refresh_token", "")
	is_anonymous = cfg.get_value("session", "is_anonymous", true)
	email = cfg.get_value("session", "email", "")
	return not access_token.is_empty()


func _save_session() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("session", "user_id", user_id)
	cfg.set_value("session", "access_token", access_token)
	cfg.set_value("session", "refresh_token", refresh_token)
	cfg.set_value("session", "is_anonymous", is_anonymous)
	cfg.set_value("session", "email", email)
	cfg.save(_SESSION_PATH)


func _clear_session_file() -> void:
	if FileAccess.file_exists(_SESSION_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_SESSION_PATH))


func _apply_session_response(body: PackedByteArray) -> bool:
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not (data is Dictionary):
		return false
	access_token = data.get("access_token", "")
	refresh_token = data.get("refresh_token", refresh_token)
	var user: Variant = data.get("user", null)
	if user is Dictionary:
		user_id = user.get("id", user_id)
		is_anonymous = user.get("is_anonymous", false)
		email = user.get("email", "")
	if access_token.is_empty():
		return false
	_save_session()
	_mark_ready()
	return true


func _mark_ready() -> void:
	if not _session_ready:
		_session_ready = true
		session_ready.emit()
	identity_changed.emit()


# Anonymous signup — empty `data` body, returns a JWT for is_anonymous=true.
# Body matches what supabase-js sends for signInAnonymously().
func _signup_anonymous() -> void:
	var req := _new_request()
	req.request_completed.connect(
		func(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
			if code >= 200 and code < 300 and _apply_session_response(body):
				pass  # session_ready emitted via _apply_session_response
			else:
				# Surface the actual server error so the user can act on it
				# (e.g. "Anonymous sign-ins are disabled" → toggle the
				# dashboard setting). Plain HTTP code alone is useless here.
				var detail := _parse_error(body, code)
				push_warning("[Supabase] anonymous signup failed: %s" % detail)
			req.queue_free()
	)
	var url := SUPABASE_URL + "/auth/v1/signup"
	req.request(url, _key_headers(), HTTPClient.METHOD_POST, '{"data":{}}')


# Verify the saved access token is still valid. On 401, refresh.
func _verify_session() -> void:
	var req := _new_request()
	req.request_completed.connect(
		func(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
			if code == 200:
				var data: Variant = JSON.parse_string(body.get_string_from_utf8())
				if data is Dictionary:
					user_id = data.get("id", user_id)
					is_anonymous = data.get("is_anonymous", is_anonymous)
					email = data.get("email", email)
					_save_session()
				_mark_ready()
			elif code == 401 or code == 403:
				_refresh_session()
			else:
				push_warning("[Supabase] session verify HTTP %d — re-anon" % code)
				_signup_anonymous()
			req.queue_free()
	)
	req.request(SUPABASE_URL + "/auth/v1/user", _bearer_headers(),
			HTTPClient.METHOD_GET)


func _refresh_session() -> void:
	if refresh_token.is_empty():
		_signup_anonymous()
		return
	var req := _new_request()
	req.request_completed.connect(
		func(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
			if code >= 200 and code < 300 and _apply_session_response(body):
				pass
			else:
				# Refresh token rejected — start over.
				_clear_session_file()
				_signup_anonymous()
			req.queue_free()
	)
	var url := SUPABASE_URL + "/auth/v1/token?grant_type=refresh_token"
	var payload := JSON.stringify({"refresh_token": refresh_token})
	req.request(url, _key_headers(), HTTPClient.METHOD_POST, payload)


# ── Public auth methods ────────────────────────────────────────────────────

func is_logged_in() -> bool:
	return _session_ready and not access_token.is_empty()


func is_signed_up() -> bool:
	# i.e. has a real email, not just an anonymous JWT.
	return is_logged_in() and not is_anonymous


# Upgrade an anonymous user to email+password. Same user_id, scores preserved.
func sign_up_email(new_email: String, password: String, on_done: Callable) -> void:
	if not is_logged_in():
		on_done.call(false, "Not connected — try again in a moment.")
		return
	var req := _new_request()
	req.request_completed.connect(
		func(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
			if code >= 200 and code < 300:
				# Refresh the local user state from the response.
				var data: Variant = JSON.parse_string(body.get_string_from_utf8())
				if data is Dictionary:
					is_anonymous = data.get("is_anonymous", false)
					email = data.get("email", new_email)
					user_id = data.get("id", user_id)
				_save_session()
				identity_changed.emit()
				on_done.call(true, "")
			else:
				on_done.call(false, _parse_error(body, code))
			req.queue_free()
	)
	var payload := JSON.stringify({"email": new_email, "password": password})
	req.request(SUPABASE_URL + "/auth/v1/user", _bearer_headers(),
			HTTPClient.METHOD_PUT, payload)


# Sign in to an existing email account — discards current anonymous session.
func sign_in_email(login_email: String, password: String, on_done: Callable) -> void:
	var req := _new_request()
	req.request_completed.connect(
		func(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
			if code >= 200 and code < 300 and _apply_session_response(body):
				on_done.call(true, "")
			else:
				on_done.call(false, _parse_error(body, code))
			req.queue_free()
	)
	var url := SUPABASE_URL + "/auth/v1/token?grant_type=password"
	var payload := JSON.stringify({"email": login_email, "password": password})
	req.request(url, _key_headers(), HTTPClient.METHOD_POST, payload)


# Permanently delete the current user's auth record and all their scores.
# Calls the `delete-user` edge function, which uses the service role key
# server-side to remove the auth row and the score rows in one transaction.
# On success we drop the local session and bootstrap a fresh anonymous guest
# so the player can keep using the app.
func delete_account(on_done: Callable) -> void:
	if not is_logged_in():
		on_done.call(false, "Not connected — try again in a moment.")
		return
	var req := _new_request()
	req.request_completed.connect(
		func(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
			if code >= 200 and code < 300:
				user_id = ""
				access_token = ""
				refresh_token = ""
				email = ""
				is_anonymous = true
				_session_ready = false
				_clear_session_file()
				identity_changed.emit()
				_signup_anonymous()
				on_done.call(true, "")
			else:
				on_done.call(false, _parse_error(body, code))
			req.queue_free()
	)
	var url := SUPABASE_URL + "/functions/v1/delete-account"
	req.request(url, _bearer_headers(), HTTPClient.METHOD_POST, "{}")


# Sign out — invalidate the token server-side (fire-and-forget) and start a
# fresh anonymous session locally so the player can keep playing immediately.
func sign_out() -> void:
	if not access_token.is_empty():
		var req := _new_request()
		req.request_completed.connect(
			func(_r: int, _c: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
				req.queue_free()
		)
		req.request(SUPABASE_URL + "/auth/v1/logout", _bearer_headers(),
				HTTPClient.METHOD_POST)
	user_id = ""
	access_token = ""
	refresh_token = ""
	email = ""
	is_anonymous = true
	_session_ready = false
	_clear_session_file()
	identity_changed.emit()
	_signup_anonymous()


# ── Display name (local) ───────────────────────────────────────────────────

func _load_local_name() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(_NAME_PATH) == OK:
		player_name = cfg.get_value("id", "name", "")
	if player_name.is_empty():
		player_name = _random_name()
		_save_local_name()


func _save_local_name() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("id", "name", player_name)
	cfg.save(_NAME_PATH)


const _NAME_ADJ := ["Swift", "Lucky", "Pixel", "Wild", "Brave", "Cosmic", "Funky", "Mighty", "Sneaky", "Witty"]
const _NAME_NOUN := ["Fox", "Cat", "Bird", "Wolf", "Bee", "Otter", "Tiger", "Panda", "Frog", "Crab"]

func _random_name() -> String:
	return "%s%s%d" % [_NAME_ADJ.pick_random(), _NAME_NOUN.pick_random(), randi() % 100]


func set_player_name(new_name: String) -> void:
	var trimmed := new_name.strip_edges()
	if trimmed.length() > 20:
		trimmed = trimmed.substr(0, 20)
	if trimmed.is_empty():
		return
	player_name = trimmed
	_save_local_name()
	identity_changed.emit()


# ── Scores ─────────────────────────────────────────────────────────────────

func submit_score(score: int, mode: int, difficulty: int) -> void:
	if not _is_configured():
		return
	if score <= 0:
		return
	# Submissions can happen on game-over, which on first launch might fire
	# before the anonymous signup round-trip completes. Await the session.
	if not _session_ready:
		await session_ready

	var req := _new_request()
	req.request_completed.connect(
		func(_r: int, code: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
			var ok := code >= 200 and code < 300
			if not ok:
				push_warning("[Supabase] submit_score failed: HTTP %d" % code)
			score_submitted.emit(ok)
			req.queue_free()
	)
	var payload := JSON.stringify({
		"player_name": player_name,
		"score": score,
		"game_mode": mode,
		"difficulty": difficulty,
		"user_id": user_id,
	})
	var headers := _bearer_headers(PackedStringArray(["Prefer: return=minimal"]))
	req.request(SUPABASE_URL + "/rest/v1/scores", headers,
			HTTPClient.METHOD_POST, payload)


func fetch_top(mode: int, difficulty: int, limit: int = 20, on_done: Callable = Callable()) -> void:
	if not _is_configured():
		if on_done.is_valid():
			on_done.call([])
		return
	if not _session_ready:
		await session_ready

	var req := _new_request()
	req.request_completed.connect(
		func(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
			var rows: Array = []
			if code >= 200 and code < 300:
				var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
				if parsed is Array:
					rows = _dedupe_top(parsed, limit)
			else:
				push_warning("[Supabase] fetch_top failed: HTTP %d" % code)
			if on_done.is_valid():
				on_done.call(rows)
			req.queue_free()
	)
	# Over-fetch so client-side dedupe still has room to fill `limit` rows.
	var fetch_n: int = limit * 4
	var url := "%s/rest/v1/scores?select=player_name,score,user_id,created_at&game_mode=eq.%d&difficulty=eq.%d&order=score.desc&limit=%d" % [
		SUPABASE_URL, mode, difficulty, fetch_n,
	]
	req.request(url, _bearer_headers(), HTTPClient.METHOD_GET)


# Where does the current player fall in the (mode, difficulty) leaderboard?
# Returns -1 if not on the board (or if not yet submitted any score).
func fetch_player_rank(mode: int, difficulty: int, on_done: Callable) -> void:
	# Fetch a generous slice and walk it client-side. Cheap for top-50.
	fetch_top(mode, difficulty, 50, func(rows: Array) -> void:
		var rank: int = -1
		for i in rows.size():
			var row: Dictionary = rows[i]
			if row.get("user_id", "") == user_id:
				rank = i + 1
				break
		on_done.call(rank)
	)


func _dedupe_top(rows: Array, limit: int) -> Array:
	# One row per user_id (their best). Falls back to player_name for any rows
	# that somehow lack user_id (shouldn't happen post-refactor, but defensive).
	var seen := {}
	var out: Array = []
	for row in rows:
		if not (row is Dictionary):
			continue
		var key: String = row.get("user_id", "") if row.has("user_id") else row.get("player_name", "")
		if key.is_empty() or key in seen:
			continue
		seen[key] = true
		out.append(row)
		if out.size() >= limit:
			break
	return out


# ── HTTP helpers ───────────────────────────────────────────────────────────

func _is_configured() -> bool:
	return not SUPABASE_URL.begins_with("https://YOUR-") \
		and not SUPABASE_ANON_KEY.begins_with("YOUR-")


# Headers for unauthenticated calls (signup, refresh, sign-in token exchange).
func _key_headers() -> PackedStringArray:
	return PackedStringArray([
		"apikey: " + SUPABASE_ANON_KEY,
		"Content-Type: application/json",
	])


# Headers for authenticated calls — uses the user's bearer token. Optional
# `extra` lets callers append PostgREST prefs without rebuilding from scratch.
func _bearer_headers(extra: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	var token := access_token if not access_token.is_empty() else SUPABASE_ANON_KEY
	var h := PackedStringArray([
		"apikey: " + SUPABASE_ANON_KEY,
		"Authorization: Bearer " + token,
		"Content-Type: application/json",
	])
	for e in extra:
		h.append(e)
	return h


func _new_request() -> HTTPRequest:
	var req := HTTPRequest.new()
	add_child(req)
	return req


# Extract a human-readable error from a Supabase error body.
func _parse_error(body: PackedByteArray, code: int) -> String:
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if parsed is Dictionary:
		for k in ["msg", "message", "error_description", "error"]:
			var v: Variant = parsed.get(k, "")
			if v is String and not v.is_empty():
				return v
	return "HTTP %d" % code

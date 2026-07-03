class_name BallAvatar
extends Control
# ─────────────────────────────────────────────────────────────────────────────
# BallAvatar — the player's identity everywhere in Juggle.
#
# A glossy candy-colored ball with a face. 8 face styles × 6 ball colors.
# Instantiate as a Control for UI (menu hero, in-game header), or call the
# static `paint()` from any CanvasItem's _draw to render the same avatar
# inline (juggling mascot, leaderboard podium, minigame characters).
#
# The player's pick lives in GameState.avatar_face / avatar_color and is
# persisted by GameState.save_persistent().
# ─────────────────────────────────────────────────────────────────────────────

const FACE_NAMES: Array[String] = [
	"Happy", "Cat", "Dog", "Cool", "Wink", "Starry", "Sleepy", "Robot",
]
const FACE_COUNT := 8

# Ball body colors (mid tone) with a matching deep shade for the rim/ears.
const BODY_COLORS: Array[Color] = [
	Color("ff6f54"),  # coral
	Color("f1a017"),  # amber
	Color("ff70a6"),  # rose
	Color("3fb985"),  # mint
	Color("58a7e8"),  # sky
	Color("9a6fe8"),  # grape
]
const DEEP_COLORS: Array[Color] = [
	Color("dd4f37"),
	Color("cd7f0e"),
	Color("df4e85"),
	Color("2a9468"),
	Color("3d7fc0"),
	Color("7a4fc8"),
]
const COLOR_COUNT := 6

const INK := Color("3a2a20")          # facial features
const BLUSH := Color(1.0, 1.0, 1.0, 0.35)

# When true, this instance mirrors the player's saved avatar and ignores
# face_id/color_id. Set false for pickers that preview specific combos.
@export var use_player_avatar: bool = true
@export var face_id: int = 0
@export var color_id: int = 0
# Face pickers: show a fixed face but always in the player's current color.
@export var follow_player_color: bool = false


func _ready() -> void:
	# Live-update whenever the player's avatar changes — no rebuilds needed.
	GameState.avatar_changed.connect(queue_redraw)


func _draw() -> void:
	var f := face_id
	var c := color_id
	if use_player_avatar:
		f = GameState.avatar_face
		c = GameState.avatar_color
	elif follow_player_color:
		c = GameState.avatar_color
	var r: float = min(size.x, size.y) * 0.5
	# Leave headroom for ears/antenna, which poke above the ball.
	paint(self, size * 0.5 + Vector2(0, r * 0.06), r * 0.82, f, c)


# Draws the avatar onto any CanvasItem at `center` with ball radius `r`.
# Ears/antenna extend ~0.35*r above the ball — leave that margin.
static func paint(ci: CanvasItem, center: Vector2, r: float, face: int, color: int) -> void:
	face = ((face % FACE_COUNT) + FACE_COUNT) % FACE_COUNT
	color = ((color % COLOR_COUNT) + COLOR_COUNT) % COLOR_COUNT
	var body: Color = BODY_COLORS[color]
	var deep: Color = DEEP_COLORS[color]

	# Ears sit behind the ball body.
	match face:
		1:  # Cat — two pointed ears with inner tint.
			for side in [-1.0, 1.0]:
				var bx: float = center.x + side * r * 0.52
				var outer := PackedVector2Array([
					Vector2(bx - side * r * 0.28, center.y - r * 0.72),
					Vector2(bx + side * r * 0.16, center.y - r * 1.22),
					Vector2(bx + side * r * 0.30, center.y - r * 0.58),
				])
				ci.draw_colored_polygon(outer, deep)
				var inner := PackedVector2Array([
					Vector2(bx - side * r * 0.14, center.y - r * 0.74),
					Vector2(bx + side * r * 0.12, center.y - r * 1.06),
					Vector2(bx + side * r * 0.20, center.y - r * 0.64),
				])
				ci.draw_colored_polygon(inner, body.lightened(0.35))
		2:  # Dog — floppy round ears drooping at the sides.
			for side in [-1.0, 1.0]:
				ci.draw_circle(center + Vector2(side * r * 0.78, -r * 0.28), r * 0.34, deep)
				ci.draw_circle(center + Vector2(side * r * 0.74, -r * 0.34), r * 0.24, deep.lightened(0.12))
		7:  # Robot — antenna with a little bulb.
			ci.draw_line(center + Vector2(0, -r * 0.9), center + Vector2(0, -r * 1.28),
					deep, max(2.0, r * 0.09), true)
			ci.draw_circle(center + Vector2(0, -r * 1.34), r * 0.13, deep)
			ci.draw_circle(center + Vector2(0, -r * 1.34), r * 0.07, Color(1, 1, 1, 0.85))

	# Ball body: deep under-rim, main fill, glossy highlights.
	ci.draw_circle(center + Vector2(0, r * 0.07), r, deep)
	ci.draw_circle(center, r * 0.985, body)
	ci.draw_circle(center + Vector2(-r * 0.30, -r * 0.34), r * 0.30, Color(1, 1, 1, 0.28))
	ci.draw_circle(center + Vector2(-r * 0.12, -r * 0.52), r * 0.11, Color(1, 1, 1, 0.55))

	_paint_face(ci, center, r, face, deep)


static func _paint_face(ci: CanvasItem, c: Vector2, r: float, face: int, deep: Color) -> void:
	var eye_y: float = c.y - r * 0.10
	var eye_dx: float = r * 0.32
	var eye_r: float = r * 0.115
	var stroke: float = max(2.0, r * 0.09)

	match face:
		0:  # Happy — round eyes, big smile, blush.
			_round_eyes(ci, c, eye_dx, eye_y, eye_r)
			ci.draw_arc(c + Vector2(0, r * 0.10), r * 0.30,
					deg_to_rad(25), deg_to_rad(155), 20, INK, stroke, true)
			_blush(ci, c, r)
		1:  # Cat — round eyes with big pupils, nose + whiskers.
			_round_eyes(ci, c, eye_dx, eye_y, eye_r)
			var nose := PackedVector2Array([
				c + Vector2(-r * 0.09, r * 0.10),
				c + Vector2(r * 0.09, r * 0.10),
				c + Vector2(0, r * 0.22),
			])
			ci.draw_colored_polygon(nose, deep)
			for side in [-1.0, 1.0]:
				for i in 2:
					var wy: float = c.y + r * (0.06 + 0.14 * i)
					ci.draw_line(Vector2(c.x + side * r * 0.42, wy),
							Vector2(c.x + side * r * 0.82, wy - r * 0.05 + r * 0.10 * i),
							INK, max(1.5, r * 0.045), true)
		2:  # Dog — round eyes, muzzle with nose and tongue-ish smile.
			ci.draw_circle(c + Vector2(0, r * 0.22), r * 0.34, Color(1, 1, 1, 0.75))
			_round_eyes(ci, c, eye_dx, eye_y - r * 0.04, eye_r)
			ci.draw_circle(c + Vector2(0, r * 0.10), r * 0.10, INK)
			ci.draw_arc(c + Vector2(0, r * 0.22), r * 0.16,
					deg_to_rad(30), deg_to_rad(150), 14, INK, max(1.5, r * 0.055), true)
		3:  # Cool — sunglasses band + smirk.
			var lens_r: float = r * 0.20
			ci.draw_rect(Rect2(c.x - eye_dx - lens_r, eye_y - r * 0.06,
					eye_dx * 2.0 + lens_r * 2.0, r * 0.10), INK)
			ci.draw_circle(Vector2(c.x - eye_dx, eye_y), lens_r, INK)
			ci.draw_circle(Vector2(c.x + eye_dx, eye_y), lens_r, INK)
			ci.draw_circle(Vector2(c.x - eye_dx - lens_r * 0.30, eye_y - lens_r * 0.30),
					lens_r * 0.22, Color(1, 1, 1, 0.45))
			ci.draw_arc(c + Vector2(r * 0.06, r * 0.16), r * 0.22,
					deg_to_rad(35), deg_to_rad(120), 14, INK, stroke, true)
		4:  # Wink — one open eye, one closed, cheeky smile.
			ci.draw_circle(Vector2(c.x - eye_dx, eye_y), eye_r, INK)
			ci.draw_circle(Vector2(c.x - eye_dx + eye_r * 0.3, eye_y - eye_r * 0.3),
					eye_r * 0.35, Color.WHITE)
			ci.draw_arc(Vector2(c.x + eye_dx, eye_y), eye_r * 1.1,
					deg_to_rad(200), deg_to_rad(340), 12, INK, max(1.5, r * 0.06), true)
			ci.draw_arc(c + Vector2(0, r * 0.08), r * 0.28,
					deg_to_rad(30), deg_to_rad(150), 18, INK, stroke, true)
			_blush(ci, c, r)
		5:  # Starry — star eyes + open-mouth delight.
			for side in [-1.0, 1.0]:
				_star(ci, Vector2(c.x + side * eye_dx, eye_y), r * 0.19, Color("ffdf6e"))
			ci.draw_circle(c + Vector2(0, r * 0.24), r * 0.14, INK)
			ci.draw_circle(c + Vector2(0, r * 0.27), r * 0.08, Color("ff8f7a"))
		6:  # Sleepy — closed-arc eyes and a tiny "o" mouth.
			for side in [-1.0, 1.0]:
				ci.draw_arc(Vector2(c.x + side * eye_dx, eye_y), eye_r * 1.1,
						deg_to_rad(20), deg_to_rad(160), 12, INK, max(1.5, r * 0.06), true)
			ci.draw_circle(c + Vector2(0, r * 0.20), r * 0.07, INK)
		7:  # Robot — square eyes + dotted mouth.
			for side in [-1.0, 1.0]:
				var es: float = r * 0.20
				ci.draw_rect(Rect2(c.x + side * eye_dx - es * 0.5, eye_y - es * 0.5, es, es), INK)
				ci.draw_rect(Rect2(c.x + side * eye_dx - es * 0.20, eye_y - es * 0.20,
						es * 0.4, es * 0.4), Color("9ff2ff"))
			for i in 3:
				ci.draw_rect(Rect2(c.x - r * 0.26 + i * r * 0.20, c.y + r * 0.16,
						r * 0.12, r * 0.09), INK)


static func _round_eyes(ci: CanvasItem, c: Vector2, dx: float, y: float, er: float) -> void:
	for side in [-1.0, 1.0]:
		ci.draw_circle(Vector2(c.x + side * dx, y), er, INK)
		ci.draw_circle(Vector2(c.x + side * dx + er * 0.3, y - er * 0.3),
				er * 0.35, Color.WHITE)


static func _blush(ci: CanvasItem, c: Vector2, r: float) -> void:
	for side in [-1.0, 1.0]:
		ci.draw_circle(c + Vector2(side * r * 0.55, r * 0.14), r * 0.11, BLUSH)


static func _star(ci: CanvasItem, at: Vector2, r: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in 8:
		var a: float = TAU * float(i) / 8.0 - PI * 0.5
		var rad: float = r if i % 2 == 0 else r * 0.42
		pts.append(at + Vector2(cos(a) * rad, sin(a) * rad))
	ci.draw_colored_polygon(pts, col)

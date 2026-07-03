extends Node
# ─────────────────────────────────────────────────────────────────────────────
# Cozy Arcade palette — warm peach sunset, cocoa text, candy-cute accents.
# Replaces the older flat-cream/pixel-art palette. Old constant names are
# preserved so existing scenes that already reference them stay valid; the
# values are remapped to their cozy equivalents.
# ─────────────────────────────────────────────────────────────────────────────

# ── Backgrounds ─────────────────────────────────────────────────────────────
# Top, mid, and bottom stops of the peach sunset gradient. Anywhere a single
# flat fill is needed, use BG_PEACH (the mid stop) — it reads as the dominant
# tone of the gradient.
const BG_SUNSET_TOP := Color("ffd98f")
const BG_SUNSET_MID := Color("ffb36b")
const BG_SUNSET_BOT := Color("ff8a68")
const BG_PEACH := Color("ffb36b")

# Legacy alias — older scenes still reference BG_CREAM. Now points at the
# warm peach mid-stop so the cozy palette cascades through the whole app.
const BG_CREAM := Color("ffb36b")
const HEADER_WHITE := Color("fffaf2")

# ── Surfaces ────────────────────────────────────────────────────────────────
const CARD := Color("fffaf2")             # warm cream-white card
const CARD_INSET := Color("fff3e4")       # deeper inset
const HAIRLINE := Color("f0dcc4")         # hairline border

# ── Text / Ink ──────────────────────────────────────────────────────────────
const INK := Color("4a3527")              # warm cocoa, primary text
const INK_MUTED := Color("8a6f5a")
const INK_FAINT := Color("b89a80")
const TEXT_DARK := Color("4a3527")        # legacy alias
const TEXT_MUTED := Color("8a6f5a")       # legacy alias

# ── Accents ─────────────────────────────────────────────────────────────────
const GOLD := Color("f4b53c")
const GOLD_DEEP := Color("c98916")
const SILVER := Color("c2b3a0")
const BRONZE := Color("d08a52")
const HEART := Color("ff6f6f")
const HEART_DEEP := Color("e85a5a")

# Legacy aliases that other scripts reference.
const CORAL := Color("ff6f54")
const CORAL_DIM := Color("ff6f54", 0.3)

# ── Primary action gradient (coral → tangerine candy) ───────────────────────
const A_TOP := Color("ff9a5e")
const A_BOT := Color("ff6f3c")
const A_EDGE := Color("d8531f")

# ── Quad palette (coral / amber / rose / mint) ──────────────────────────────
# fill = pale card-fill tint, soft = even lighter inset, ink = saturated
# accent, deep = darker tone for high-contrast text on tinted backgrounds.
const Q_CORAL_FILL := Color("ffe1d4")
const Q_CORAL_SOFT := Color("fff1ea")
const Q_CORAL_INK  := Color("ff6f54")
const Q_CORAL_DEEP := Color("dd4f37")

const Q_AMBER_FILL := Color("ffeec0")
const Q_AMBER_SOFT := Color("fff7e0")
const Q_AMBER_INK  := Color("f1a017")
const Q_AMBER_DEEP := Color("cd7f0e")

const Q_ROSE_FILL := Color("ffdfeb")
const Q_ROSE_SOFT := Color("fff0f5")
const Q_ROSE_INK  := Color("ff70a6")
const Q_ROSE_DEEP := Color("df4e85")

const Q_MINT_FILL := Color("d6f0db")
const Q_MINT_SOFT := Color("edf8ef")
const Q_MINT_INK  := Color("3fb985")
const Q_MINT_DEEP := Color("2a9468")

# In-game quad palette — used by the gameplay loop (main.gd quadrant cards
# and the minigames' ink colors). Kept at their original muted-pastel values
# so the four quadrants stay visually distinct in-game. The cozy Q_*_FILL/INK
# palette above is for menu/splash/leaderboard surfaces, not gameplay.
const QUAD_PINK   := Color("ead4dc")   # slot 1 — HIGH
const QUAD_BLUE   := Color("d4dee8")   # slot 2 — LOW
const QUAD_GREEN  := Color("d8e4d4")   # slot 3 — HIGH
const QUAD_ORANGE := Color("f5e0c8")   # slot 4 — LOW
const INK_PINK    := Color("8e6e8a")
const INK_BLUE    := Color("3d6b9e")
const INK_GREEN   := Color("4a7548")
const INK_ORANGE  := Color("b06b3a")

# ── Card styling defaults ───────────────────────────────────────────────────
const CARD_CORNER_RADIUS := 24
const CARD_SHADOW_COLOR := Color(0.84, 0.51, 0.27, 0.16)  # warm peachy shadow
const CARD_SHADOW_SIZE := 12

# ── Layout ──────────────────────────────────────────────────────────────────
const SCREEN_SIZE := Vector2(1080, 1920)
const HEADER_HEIGHT := 180
const QUADRANT_MARGIN := 12
const HEADER_MARGIN := 24


# These are instance methods (not static) because they're always reached via
# the `Palette` autoload singleton; calling a static func on an instance emits
# a warning, so plain instance methods keep the console clean.

# Returns the in-game card fill for a given slot index (0-based).
func get_quadrant_bg(slot: int) -> Color:
	var colors := [QUAD_PINK, QUAD_BLUE, QUAD_GREEN, QUAD_ORANGE]
	return colors[slot % 4]


# Returns the in-game ink color for a given slot index (0-based).
func get_quadrant_ink(slot: int) -> Color:
	var inks := [INK_PINK, INK_BLUE, INK_GREEN, INK_ORANGE]
	return inks[slot % 4]


# Quad name → fill/soft/ink/deep dictionary. Mirrors the design's Pal.QUAD
# structure so layout code can pick a palette by semantic name.
func quad(qname: String) -> Dictionary:
	match qname:
		"coral":
			return {fill = Q_CORAL_FILL, soft = Q_CORAL_SOFT, ink = Q_CORAL_INK, deep = Q_CORAL_DEEP}
		"amber":
			return {fill = Q_AMBER_FILL, soft = Q_AMBER_SOFT, ink = Q_AMBER_INK, deep = Q_AMBER_DEEP}
		"rose":
			return {fill = Q_ROSE_FILL, soft = Q_ROSE_SOFT, ink = Q_ROSE_INK, deep = Q_ROSE_DEEP}
		"mint":
			return {fill = Q_MINT_FILL, soft = Q_MINT_SOFT, ink = Q_MINT_INK, deep = Q_MINT_DEEP}
		_:
			return {fill = Q_CORAL_FILL, soft = Q_CORAL_SOFT, ink = Q_CORAL_INK, deep = Q_CORAL_DEEP}


# Darken a colour by ~22% — used for the "squish edge" shadow under cozy
# candy buttons so the bottom-edge color reads as a deeper shade of the fill.
func shade(c: Color) -> Color:
	return Color(c.r * 0.78, c.g * 0.78, c.b * 0.78, c.a)

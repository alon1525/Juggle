extends Node

# Background
const BG_CREAM := Color("f5f0e8")
const HEADER_WHITE := Color("ffffff")

# Hearts and warnings
const CORAL := Color("ff5a6e")
const CORAL_DIM := Color("ff5a6e", 0.3)

# Score/text
const TEXT_DARK := Color("2a2a2a")
const TEXT_MUTED := Color("8a8a8a")

# Quadrant cards (HIGH = slots 1 & 3, LOW = slots 2 & 4)
const QUAD_PINK   := Color("ead4dc")   # slot 1 — HIGH
const QUAD_BLUE   := Color("d4dee8")   # slot 2 — LOW
const QUAD_GREEN  := Color("d8e4d4")   # slot 3 — HIGH
const QUAD_ORANGE := Color("f5e0c8")   # slot 4 — LOW

# "Ink" colors for game elements within each quadrant
const INK_PINK   := Color("8e6e8a")
const INK_BLUE   := Color("3d6b9e")
const INK_GREEN  := Color("4a7548")
const INK_ORANGE := Color("b06b3a")

# Card styling
const CARD_CORNER_RADIUS := 24
const CARD_SHADOW_COLOR := Color(0, 0, 0, 0.08)
const CARD_SHADOW_SIZE := 6

# Layout
const SCREEN_SIZE := Vector2(1080, 1920)
const HEADER_HEIGHT := 180
const QUADRANT_MARGIN := 12
const HEADER_MARGIN := 24


# Returns the background color for a given slot index (0-based)
static func get_quadrant_bg(slot: int) -> Color:
	var colors := [QUAD_PINK, QUAD_BLUE, QUAD_GREEN, QUAD_ORANGE]
	return colors[slot % 4]


# Returns the ink color for a given slot index (0-based)
static func get_quadrant_ink(slot: int) -> Color:
	var inks := [INK_PINK, INK_BLUE, INK_GREEN, INK_ORANGE]
	return inks[slot % 4]

extends Control
class_name PixelAvatar

# Stylised 12×12 pixel girl: red ponytail, peach face, two eyes, white shirt.
const HAIR := Color("c8344a")
const HAIR_HI := Color("e04a60")
const SKIN := Color("ffd1b3")
const SKIN_SHADOW := Color("e8b89a")
const EYE := Color("2a2a2a")
const MOUTH := Color("b35a5a")
const SHIRT := Color("ffffff")
const SHIRT_SHADOW := Color("eaeaea")

# 12×12 grid. Symbols: H=hair, h=hair highlight, S=skin, s=skin shadow,
# E=eye, M=mouth, W=shirt, w=shirt shadow, .=transparent
const ART := [
	"..HHHHH.....",
	".HhhhhhH....",
	".HhhhhhHH...",
	".HSSSSShH...",
	".HSEsSESH...",
	".HSSSSSSH...",
	"..SSMMSSH...",
	"...SSSSh....",
	"..WWWWWW....",
	".WWWWWWWW...",
	".WWwwwwWW...",
	".WWWWWWWW...",
]


func _draw() -> void:
	var n: int = 12
	var cell: float = min(size.x, size.y) / n
	var ox: float = (size.x - cell * n) * 0.5
	var oy: float = (size.y - cell * n) * 0.5
	for r in n:
		for c in n:
			var ch: String = ART[r][c]
			var col: Color = Color(0, 0, 0, 0)
			match ch:
				"H": col = HAIR
				"h": col = HAIR_HI
				"S": col = SKIN
				"s": col = SKIN_SHADOW
				"E": col = EYE
				"M": col = MOUTH
				"W": col = SHIRT
				"w": col = SHIRT_SHADOW
			if col.a > 0:
				draw_rect(Rect2(ox + c * cell, oy + r * cell, cell + 0.5, cell + 0.5), col)

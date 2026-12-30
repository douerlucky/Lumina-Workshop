@tool
extends Node2D

## 坐标原点在花拱门的吊环上。钟身在下方，灯灵敲击点仍由父节点 Bell 定位。
const COLORS := {
	"#": Color("#281f39"), "b": Color("#633744"), "c": Color("#ad582b"),
	"o": Color("#ed933a"), "g": Color("#ffcb56"), "h": Color("#fff39c"),
	"w": Color("#fffce4"), "s": Color("#619bdd"), "a": Color("#acfcff"),
}
const PIXELS := [
	".......#####.......",
	".......#hgc#.......",
	"........#o#........",
	".......##g##.......",
	".......#g#b#.......",
	".......#c#g#.......",
	"........#g#........",
	".......##o##.......",
	"......#hggoc#......",
	".....##ccccb##.....",
	"....#ghhhgggoc#....",
	"...#ghwgggggooc#...",
	"...#hwggoooogoc#...",
	"..#ghwgooobooocb#..",
	"..#ghgggobabgocb#..",
	"..#gggobbasbbocb#..",
	"..#ggobbaaasbocb#..",
	"..#ggoobbsbboccb#..",
	"..#ogoocoboooccb#..",
	".#ggggooooooocccb#.",
	".#occccccccccbbcb#.",
	"#ghhhhhgggggggoooc#",
	"#ogggooooooooocccb#",
	".##bb#########bb##.",
	"...####ogocb####...",
	".......#goc#.......",
	"........###........",
]


func _draw() -> void:
	for y in PIXELS.size():
		var row: String = PIXELS[y]
		for x in row.length():
			if row[x] != ".":
				draw_rect(Rect2(x - 9, y, 1, 1), COLORS[row[x]])

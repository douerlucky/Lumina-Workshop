@tool
extends Node2D
## 北岸地表只绘制一次，长椅、石灯等可碰撞的物件由场景负责排序。

const FERN := preload("res://assets/props/outdoor_shrine/fern.png")
const GRASS := preload("res://assets/props/outdoor_shrine/grass_tuft.png")
const FLOWERS := preload("res://assets/props/outdoor_shrine/blue_flowers.png")
const REEDS := preload("res://assets/props/moonlit_swan_lake/sliced/cattails_a.png")
const RUSHES := preload("res://assets/props/moonlit_swan_lake/sliced/cattails_b.png")
const LILY := preload("res://assets/props/moonlit_swan_lake/sliced/lily_pad_b.png")


func _draw() -> void:
	# 树荫、花床与石碑底部，留出桥头到石门的视线。
	for spot in [Vector3(41,-64,52), Vector3(116,-61,52), Vector3(183,-54,23),
			Vector3(309,-55,30), Vector3(380,-59,65), Vector3(465,-47,39),
			Vector3(241,-44,34), Vector3(114,-18,26), Vector3(380,-15,34),
			Vector3(54,-6,23), Vector3(205,1,16), Vector3(281,1,16)]:
		_shade(spot.x, spot.y, spot.z)

	# 旧石板间有断口，细碎卵石分向两侧。
	for slab in [Rect2(221,-43,18,6), Rect2(240,-43,19,6), Rect2(225,-36,27,6),
			Rect2(233,-28,21,6), Rect2(224,-27,8,5), Rect2(228,-19,17,5),
			Rect2(247,-19,9,4), Rect2(231,9,20,6), Rect2(238,17,17,6),
			Rect2(226,18,10,5), Rect2(231,26,14,6), Rect2(246,26,7,4),
			Rect2(229,35,21,6), Rect2(225,43,12,5), Rect2(238,43,15,6),
			Rect2(232,51,17,5), Rect2(111,-11,11,4), Rect2(121,-7,7,4),
			Rect2(137,0,8,4), Rect2(149,6,6,3), Rect2(168,13,8,4),
			Rect2(190,18,6,3), Rect2(214,20,7,4), Rect2(265,21,7,4),
			Rect2(292,18,5,3), Rect2(312,12,9,4), Rect2(335,7,6,3),
			Rect2(351,2,10,4), Rect2(367,-5,7,3)]:
		_paver(slab)

	_scatter(FERN, [Vector2(11,-56), Vector2(64,-62), Vector2(125,-52),
		Vector2(173,-53), Vector2(308,-53), Vector2(356,-52), Vector2(412,-53),
		Vector2(459,-36), Vector2(31,-8), Vector2(68,0), Vector2(92,-16),
		Vector2(178,0), Vector2(314,-6), Vector2(402,-13), Vector2(448,13)])
	_scatter(FLOWERS, [Vector2(47,-54), Vector2(102,-50), Vector2(145,-52),
		Vector2(184,-44), Vector2(330,-52), Vector2(425,-47), Vector2(42,-2),
		Vector2(80,2), Vector2(131,-14), Vector2(330,-10), Vector2(414,-10),
		Vector2(434,10)], Color("#b6daeb"))
	_scatter(GRASS, [Vector2(25,-33), Vector2(70,-40), Vector2(157,-32),
		Vector2(202,-31), Vector2(274,-30), Vector2(323,-30), Vector2(391,-39),
		Vector2(438,-25), Vector2(24,20), Vector2(87,26), Vector2(125,16),
		Vector2(147,30), Vector2(191,2), Vector2(218,31), Vector2(260,38),
		Vector2(299,3), Vector2(321,30), Vector2(376,14), Vector2(463,27)])
	_scatter(REEDS, [Vector2(12,53), Vector2(58,39), Vector2(115,51),
		Vector2(171,38), Vector2(198,53), Vector2(285,53), Vector2(363,38),
		Vector2(411,23), Vector2(461,53)])
	_scatter(RUSHES, [Vector2(45,40), Vector2(128,53), Vector2(185,39),
		Vector2(273,52), Vector2(343,51), Vector2(425,23), Vector2(448,40)])
	_scatter(LILY, [Vector2(53,69), Vector2(158,65), Vector2(335,77), Vector2(428,53)])


func _scatter(texture: Texture2D, positions: Array, tint := Color.WHITE) -> void:
	for point: Vector2 in positions:
		draw_texture(texture, point - texture.get_size() * 0.5, tint)


func _shade(x: int, y: int, radius: int) -> void:
	var tint := Color("#27432f38")
	draw_rect(Rect2(x - radius, y - 3, radius * 2, 6), tint)
	for side in [-1, 1]:
		draw_rect(Rect2(x - radius + 5, y + side * 4 - 1, radius * 2 - 10, 2), tint)
		draw_rect(Rect2(x - radius + 10, y + side * 6 - 1, radius * 2 - 20, 2), tint)


func _paver(slab: Rect2) -> void:
	var at := slab.position
	var size := slab.size
	var face := Color("#b9b397") if int(at.x) % 2 else Color("#aaa88e")
	var rim := Color("#626e50")
	draw_rect(Rect2(at + Vector2.DOWN, size - Vector2(0, 2)), rim)
	draw_rect(Rect2(at + Vector2(2, size.y - 1), Vector2(size.x - 4, 1)), rim)
	draw_rect(Rect2(at + Vector2.ONE, size - Vector2(2, 2)), face)
	draw_rect(Rect2(at + Vector2(2, 0), Vector2(size.x - 4, 1)), Color("#d4caaa"))
	if size.x >= 10:
		draw_rect(Rect2(slab.end - Vector2(5, 2), Vector2(4, 1)), Color("#858c6c"))
		var chip := 3 + absi(int(at.y)) % (int(size.x) - 7)
		draw_rect(Rect2(at + Vector2(chip, 0), Vector2(2, 1)), face)
		draw_rect(Rect2(at + Vector2(chip + 1, 1), Vector2(1, 1)), Color("#888772"))
		if int(at.y) % 2 == 0:
			draw_rect(Rect2(at + Vector2(1, size.y - 2), Vector2(3, 1)), Color("#849849"))

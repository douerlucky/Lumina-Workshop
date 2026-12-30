extends Node2D

enum Mishap { NONE, FROZEN, BOILING, HAUNTED, STICKY }

const SPILL_COLORS := {
	Mishap.FROZEN: Color("#8ed5ec"),
	Mishap.BOILING: Color("#ec7960"),
	Mishap.HAUNTED: Color("#b49cdb"),
	Mishap.STICKY: Color("#e5a84d"),
}

# 以锅身图集的像素为单位，沿内壁从后往前描出水面，前沿留给铜边。
const SURFACE_HALF_WIDTHS := [7, 12, 15, 17, 17, 16, 15, 13, 10]

var mishap: Mishap = Mishap.NONE
var _liquid := Color("#58badb")
var _smoke_tint := Color("#9c566d")
var _smoke := false
var _reaction := 0.0
var _heat := 0.0
var _time := 0.0
var _bubble_phase := 0.0
var _stirring := 0.0
var _sparkles := 0.0


func react(color: Color, smoke: bool = false) -> void:
	if smoke:
		_smoke_tint = color
	else:
		_liquid = color
	_smoke = smoke
	_reaction = 1.0


func stoke(color: Color) -> void:
	react(color)
	_heat = 1.0


func spill(effect: Mishap) -> void:
	mishap = effect
	_time = 0.0
	_heat = 0.0
	_stirring = 0.0
	_sparkles = 0.0
	_smoke = false
	_reaction = 1.0


func recover() -> void:
	mishap = Mishap.NONE
	_sparkles = 1.0
	_reaction = 0.6


func stir() -> void:
	_stirring = 1.0


func _process(delta: float) -> void:
	_time += delta
	_bubble_phase = fposmod(_bubble_phase + delta * (0.8 + _reaction), 1.0)
	_reaction = maxf(_reaction - delta * 0.48, 0.0)
	_heat = maxf(_heat - delta * 1.8, 0.0)
	_stirring = maxf(_stirring - delta * 1.5, 0.0)
	_sparkles = maxf(_sparkles - delta * 1.3, 0.0)
	queue_redraw()


func _draw() -> void:
	# 事故只覆盖液面颜色，补救后露出原先配好的药液。
	var liquid := _liquid.lerp(_smoke_tint, _reaction) if _smoke else _liquid
	if mishap != Mishap.NONE:
		liquid = SPILL_COLORS[mishap]
	_draw_surface(liquid)
	if mishap not in [Mishap.FROZEN, Mishap.BOILING]:
		_draw_bubbles(liquid)
	match mishap:
		Mishap.FROZEN: _draw_ice(liquid)
		Mishap.BOILING: _draw_eruption(liquid)
		Mishap.HAUNTED: _draw_ghost(liquid)
		Mishap.STICKY: _draw_honey(liquid)
	if _stirring > 0.0:
		_draw_spoon()
	if _sparkles > 0.0:
		for index in 5:
			var x := (index - 2) * 8
			var y := roundf(-5 - (1.0 - _sparkles) * (31 - abs(x)))
			_draw_glint(Vector2(x, y), Color(0.84, 1, 0.88, _sparkles))


func _draw_surface(liquid: Color) -> void:
	# 锅身缩放 0.7，特效层缩放 1.1。只在画液面时对齐锅身像素。
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * 0.7 / scale)
	var shadow := liquid.lerp(Color("#1b153a"), 0.56)
	var shade := liquid.lerp(shadow, 0.47)
	var light := liquid.lightened(0.36)
	for row in SURFACE_HALF_WIDTHS.size():
		var half: int = SURFACE_HALF_WIDTHS[row]
		var y := row - 6
		draw_rect(Rect2(-half, y, half * 2, 1), shadow)
		if row == 0 or row == SURFACE_HALF_WIDTHS.size() - 1:
			continue
		var inset := 3 if row < 3 else 2
		var fill := shade if row < 3 or row == 7 else liquid
		draw_rect(Rect2(-half + inset, y, (half - inset) * 2, 1), fill)
	# 两侧反光错开，搅拌时水纹摆幅加大。
	var drift := roundf(sin(_time * 2.6) * (1.0 + _stirring * 3.0))
	draw_rect(Rect2(-12, -3, 3, 1), light)
	draw_rect(Rect2(-10, -4, 5, 1), liquid.lightened(0.68))
	draw_rect(Rect2(-4 + drift, -2, 7, 1), light)
	draw_rect(Rect2(6 - drift, -1, 4, 1), light)
	draw_rect(Rect2(10, -2, 2, 1), liquid.lightened(0.75))
	draw_rect(Rect2(-6, 0, 4, 1), shade)
	draw_set_transform(Vector2.ZERO)


func _draw_bubbles(liquid: Color) -> void:
	var highlight := liquid.lightened(0.35)
	for index in 4:
		var phase := fposmod(_bubble_phase + index * 0.32, 1.0)
		var x := roundf(-7.0 + index * 5.0 + 2.0 * sin(_time + index))
		var y := roundf(-2.0 - phase * (4.0 + _reaction * 16.0))
		var tint := highlight.lerp(Color("#a89aae"), _reaction) if _smoke else highlight
		tint.a = (1.0 - phase) * (0.4 + _reaction * 0.6)
		if _reaction > 0.1 and index % 2 == 0:
			draw_rect(Rect2(x - 1, y, 3, 1), tint)
			draw_rect(Rect2(x, y - 1, 1, 3), tint)
		else:
			draw_rect(Rect2(x, y, 1, 1), tint)
	if _heat > 0.0:
		for index in 5:
			var side := 1.0 if index % 2 == 0 else -1.0
			var x := side * (8.0 + (1.0 - _heat) * (4.0 + index))
			var y := 8.0 - (1.0 - _heat) * (5.0 + index * 3.0)
			draw_rect(Rect2(roundf(x), roundf(y), 2, 2), Color(1, 0.65, 0.24, _heat))


func _draw_glint(center: Vector2, tint: Color) -> void:
	draw_rect(Rect2(center.x - 2, center.y, 5, 1), tint)
	draw_rect(Rect2(center.x, center.y - 2, 1, 5), tint)


func _draw_ice(ice: Color) -> void:
	var growth := minf(1.0, _time * 4.0)
	for shard in [Vector2(-7, 16), Vector2(0, 25), Vector2(7, 12)]:
		var height := roundf(shard.y * growth)
		var x: float = shard.x
		draw_rect(Rect2(x - 4, -height, 8, height), ice.darkened(0.24))
		draw_rect(Rect2(x - 4, -height, 4, height), ice)
		draw_rect(Rect2(x - 3, -height - 2, 6, 2), ice)
		draw_rect(Rect2(x - 1, -height - 4, 2, 4), Color("#e8ffff"))
		draw_rect(Rect2(x - 2, 0, 3, roundf(height * 0.35)), ice)
	var shine := Color(0.91, 1, 1, 0.65 + 0.35 * sin(_time * 4.0))
	_draw_glint(Vector2(-2, -roundf(19 * growth)), shine)
	_draw_glint(Vector2(9, -roundf(9 * growth)), shine)


func _draw_eruption(fire: Color) -> void:
	for x in range(-10, 10, 2):
		var height := roundf(15.0 - abs(x) * 0.7 + 5.0 * sin(x * 0.7 + _time * 6.0))
		draw_rect(Rect2(x, -height, 2, height), fire)
		draw_rect(Rect2(x, -roundf(height * 0.6), 2, roundf(height * 0.6)), Color("#ffd18e"))
	for index in 6:
		var phase := fposmod(_time * 1.4 + index / 6.0, 1.0)
		var side := -1 if index % 2 == 0 else 1
		var x := roundf(side * phase * 20.0)
		var y := roundf(-8 - (22 + index * 2) * sin(PI * phase))
		draw_rect(Rect2(x, y, 3, 4), fire)
		draw_rect(Rect2(x, y, 2, 2), Color("#ffebb7"))


func _draw_ghost(violet: Color) -> void:
	var rise := minf(_time * 4, 1.0)
	var x := roundf(4 * sin(_time * 2.0))
	var y := roundf(-10 - 14 * rise + 2 * sin(_time * 4.0))
	var veil := violet.lightened(0.54)
	draw_rect(Rect2(x - 7, y + 3, 14, 10), violet)
	draw_rect(Rect2(x - 5, y + 1, 10, 11), veil)
	draw_rect(Rect2(x - 3, y, 6, 3), veil)
	for side in [-1, 1]:
		draw_rect(Rect2(x - 2 + side * 8, y + 7, 4, 3), veil)
		draw_rect(Rect2(x - 1 + side * 3, y + 4, 2, 3), Color("#443654"))
		draw_rect(Rect2(x - 1 + side * 4, y + 8, 2, 1), Color("#ef96b4"))
	draw_rect(Rect2(x - 1, y + 8, 2, 2), Color("#664875"))
	for index in 3:
		var fringe := roundf(3 + sin(_time * 6 + index * 2))
		draw_rect(Rect2(x - 7 + index * 5, y + 12, 4, fringe), violet)


func _draw_honey(honey: Color) -> void:
	var shadow := honey.darkened(0.4)
	for index in 3:
		var x := -7 + index * 7
		var phase := fposmod(_time * 0.7 + index * 0.4, 1.0)
		var drip := roundf(4 + 9 * phase)
		draw_rect(Rect2(x - 1, 0, 3, drip + 2), shadow)
		draw_rect(Rect2(x - 1, -1, 2, drip + 2), honey)
		draw_rect(Rect2(x - 2, -1, 4, 2), honey)
		draw_rect(Rect2(x - 2, drip - 1, 4, 2), honey)
		draw_rect(Rect2(x - 1, 0, 1, 2), Color("#fff1ae"))
		draw_rect(Rect2(x - 1, drip - 1, 1, 1), Color("#fff1ae"))


func _draw_spoon() -> void:
	var angle := TAU * 2 * _stirring
	var tip := Vector2(7 * cos(angle), -2 + sin(angle)).round()
	var handle := tip + Vector2(6, -17)
	draw_line(tip, handle, Color("#78452e"), 3)
	draw_line(tip, handle, Color("#ffda98"), 1)
	draw_rect(Rect2(handle.x - 2, handle.y - 2, 4, 4), Color("#edb66e"))
	draw_rect(Rect2(tip.x - 2, tip.y, 4, 1), Color("#fff6d4"))

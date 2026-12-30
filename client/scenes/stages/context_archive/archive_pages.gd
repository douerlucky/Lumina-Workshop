extends "res://scenes/stages/context_archive/archive_draw.gd"

## 悬浮卷页层：位于家具（Props）之上、角色（Objects）之下。
## 负责在架 / 已挂载卷页的像素图标、柔光、符文垫、光柱与名称标签，以及当前交互目标的强调环。
## 卷页状态全部由 context_archive.gd 写入，这里只负责画面。
## 贴图与通用绘制图元（glow/椭圆/菱形）来自基类 archive_draw.gd。

const ArchiveMemory = preload("res://scenes/stages/context_archive/archive_memory.gd")

const LABEL_FONT_SIZE := 7

var mounted: Array[String] = []
var carried := ""
var phase := 0
var highlight := ""

var _pulse := 0.0
var _label_style: StyleBoxFlat


func _ready() -> void:
	_label_style = StyleBoxFlat.new()
	_label_style.bg_color = Color(0.035, 0.035, 0.08, 0.88)
	_label_style.border_color = Color(1, 1, 1, 0.5)
	_label_style.set_border_width_all(1)
	_label_style.set_corner_radius_all(3)
	queue_redraw()


func _process(delta: float) -> void:
	_pulse += delta
	queue_redraw()


func _draw() -> void:
	var done := phase >= ArchiveMemory.PHASES.size()
	for i in ArchiveMemory.PAGE_KEYS.size():
		var key: String = ArchiveMemory.PAGE_KEYS[i]
		var page: Dictionary = ArchiveMemory.PAGES[key]
		var ink: Color = page["color"]
		var bob := sin(_pulse * 2.2 + i * 1.15) * 2.0
		if key in mounted:
			var slot: Vector2 = page["slot"]
			var vis: Vector2 = page["slot_visual"] + Vector2(0, bob)
			_draw_beam(slot, vis, ink, 0.9)
			_draw_glow(vis, 30.0 + 2.0 * sin(_pulse * 2.6 + i), Color(ink, 0.34 + 0.08 * sin(_pulse * 2.4 + i)))
			_draw_page(vis, PAGE_TEX[key], ink, true, 0.06 * sin(_pulse * 1.8 + i * 0.8))
			if not done:
				_draw_label(str(page["short"]), vis.x, vis.y - 23.0, ink.lightened(0.5), LABEL_FONT_SIZE, ink, true)
			if highlight == key:
				_draw_highlight(vis, ink)
		elif key == carried:
			# 卷页在手中：原位只留一个很淡的符文垫/微光，不画文字标签（避免与相邻卷页标签打架）
			var stand: Vector2 = page["stand"]
			if page.get("pad", true):
				_draw_pad(stand, 0.32 + 0.08 * sin(_pulse * 3.0))
			else:
				_draw_glow(stand, 14.0, Color(ink, 0.18 + 0.05 * sin(_pulse * 3.0)))
		else:
			var stand: Vector2 = page["stand"]
			var vis: Vector2 = page["stand_visual"] + Vector2(0, bob)
			if page.get("pad", true):
				_draw_glow(stand, 22.0, Color("#ffd98a", 0.14 + 0.04 * sin(_pulse * 2.0 + i)))
				_draw_pad(stand, 0.82 + 0.18 * sin(_pulse * 2.0 + i))
				_draw_beam(stand, vis, ink, 0.55)
			else:
				_draw_glow(stand, 20.0, Color(ink, 0.2 + 0.05 * sin(_pulse * 2.0 + i)))
				_draw_beam(stand, vis, ink, 0.4)
			_draw_glow(vis, 27.0 + 2.0 * sin(_pulse * 2.6 + i), Color(ink, 0.3 + 0.09 * sin(_pulse * 2.4 + i)))
			_draw_page(vis, PAGE_TEX[key], ink, false, 0.05 * sin(_pulse * 1.7 + i * 0.9))
			if not done:
				_draw_label("%s %d" % [page["short"], page["cost"]], vis.x, vis.y - 23.0, ink.lightened(0.38), LABEL_FONT_SIZE, ink)
			if highlight == key:
				_draw_highlight(vis, ink)


func _draw_page(center: Vector2, texture: Texture2D, ink: Color, mounted_page: bool, rot: float) -> void:
	# 落地/悬浮阴影
	draw_colored_polygon(PackedVector2Array([
		center + Vector2(-11, 17), center + Vector2(11, 17),
		center + Vector2(8, 21), center + Vector2(-8, 21),
	]), Color(0.02, 0.02, 0.06, 0.35))
	draw_set_transform(center, rot, Vector2.ONE)
	var size := 28.0 if not mounted_page else 29.0
	draw_texture_rect(texture, Rect2(-size * 0.5, -size * 0.5, size, size), false, Color(1, 1, 1, 1))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_pad(at: Vector2, strength: float) -> void:
	draw_texture_rect(PAD_TEX, Rect2(at - Vector2(18, 9), Vector2(36, 18)), false, Color(1, 1, 1, clampf(strength, 0.0, 1.0)))


func _draw_beam(from: Vector2, to: Vector2, ink: Color, alpha: float) -> void:
	draw_line(from + Vector2(0, -4), to + Vector2(0, 12), Color(ink, 0.16 * alpha), 2.0)
	var steps := 5
	for i in range(1, steps):
		var t := float(i) / float(steps)
		var p := from.lerp(to, t)
		var a := (0.22 + 0.5 * (1.0 - t)) * alpha * (0.7 + 0.3 * sin(_pulse * 3.0 + i * 1.3))
		_draw_diamond(p, 1.7 - t * 0.7, Color(ink.lightened(0.35), a))


func _draw_highlight(center: Vector2, ink: Color) -> void:
	var a := 0.6 + 0.35 * sin(_pulse * 5.0)
	var ring := Color("#fff2c4", a)
	_draw_ellipse_outline(center + Vector2(0, 15), 19, 7, ring, 1.0)
	for d: Vector2 in [Vector2(-20, 0), Vector2(20, 0), Vector2(0, -19), Vector2(0, 19)]:
		_draw_diamond(center + d, 2.0, Color(ink.lightened(0.6), a))


func _draw_label(text: String, center_x: float, center_y: float, color: Color, font_size: int, ink: Color, mounted_flag: bool = false) -> void:
	var font := ThemeDB.fallback_font
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var asc := font.get_ascent(font_size)
	var desc := font.get_descent(font_size)
	var extra := 9.0 if mounted_flag else 0.0
	var w := tw + 9.0 + extra
	var h := asc + desc + 4.0
	var rect := Rect2(center_x - w * 0.5, center_y - h * 0.5, w, h)
	if mounted_flag:
		_label_style.bg_color = Color(ink.r * 0.34, ink.g * 0.34, ink.b * 0.4, 0.93)
		_label_style.border_color = Color(ink.r, ink.g, ink.b, 0.95)
	else:
		_label_style.bg_color = Color(0.035, 0.035, 0.08, 0.9)
		_label_style.border_color = Color(ink.r, ink.g, ink.b, 0.72)
	draw_style_box(_label_style, rect)
	if mounted_flag:
		_draw_diamond(Vector2(rect.position.x + 6.5, center_y), 2.4, color)
	draw_string(font, Vector2(rect.position.x + 4.5 + extra, rect.position.y + 2.0 + asc), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)

extends Node2D

## 第 5 关共享绘制工具 + 卷页贴图常量（archive_room.gd / archive_pages.gd 继承本脚本）。
## 只放 `_draw` 通用图元与美术资源常量，不放规则、状态或演出流程。

const GLOW_TEX: Texture2D = preload("res://assets/props/context_archive/glow_soft.png")
const PAD_TEX: Texture2D = preload("res://assets/props/context_archive/rune_pad.png")
const PAGE_TEX := {
	"graph": preload("res://assets/props/context_archive/page_graph.png"),
	"sensor": preload("res://assets/props/context_archive/page_sensor.png"),
	"tea": preload("res://assets/props/context_archive/page_tea.png"),
	"old": preload("res://assets/props/context_archive/page_old.png"),
	"imp": preload("res://assets/props/context_archive/page_imp.png"),
}


func _draw_glow(center: Vector2, radius: float, color: Color) -> void:
	draw_texture_rect(GLOW_TEX, Rect2(center - Vector2(radius, radius), Vector2(radius * 2.0, radius * 2.0)), false, color)


func _draw_glow_ellipse(center: Vector2, rx: float, ry: float, color: Color) -> void:
	draw_texture_rect(GLOW_TEX, Rect2(center - Vector2(rx, ry), Vector2(rx * 2.0, ry * 2.0)), false, color)


# 按游戏的 480×270 像素格逐行填充，放大后仍与贴图同样清晰。
func _half_span(rx: float, ry: float, y: float) -> int:
	var v := y / ry
	return roundi(rx * sqrt(1.0 - v * v))


func _draw_ellipse_outline(center: Vector2, rx: float, ry: float, color: Color, width: float = 1.0) -> void:
	var origin := center.round()
	var h := roundi(ry)
	var stroke := roundi(width)
	for y in range(-h, h):
		var v := absf(y + 0.5)
		var outer := _half_span(rx, h, v)
		var inner := _half_span(rx - stroke, h - stroke, v) if v < h - stroke else 0
		draw_rect(Rect2(origin.x - outer, origin.y + y, outer - inner, 1), color)
		draw_rect(Rect2(origin.x + inner, origin.y + y, outer - inner, 1), color)


func _draw_ellipse_fill(center: Vector2, rx: float, ry: float, color: Color) -> void:
	var origin := center.round()
	var h := roundi(ry)
	for y in range(-h, h):
		var half := _half_span(rx, h, y + 0.5)
		draw_rect(Rect2(origin.x - half, origin.y + y, 2 * half, 1), color)


func _draw_diamond(at: Vector2, radius: float, color: Color) -> void:
	var center := at.round()
	var r := maxi(0, roundi(radius) - 1)
	for y in range(-r, r + 1):
		var half := r - absi(y)
		draw_rect(Rect2(center.x - half, center.y + y, 2 * half + 1, 1), color)

extends "res://scenes/stages/context_archive/archive_draw.gd"

## 星灯藏书阁的环境层：墙面/边框/地毯、记忆阵法阵、5 个固定记忆槽的符文标记、
## 星炉本体（含 6 格能量槽与结冰/暗裂/超载/小妖鬼火/结冰/过载/成功等动态演出）。
## 卷页与文字标签在 archive_pages.gd（位于家具之上、角色之下），角色在 Objects 层。
## 贴图与通用绘制图元（glow/椭圆/菱形）来自基类 archive_draw.gd。

const ArchiveMemory = preload("res://scenes/stages/context_archive/archive_memory.gd")

const FURNACE_TEX: Texture2D = preload("res://assets/props/context_archive/star_furnace.png")
const CIRCLE_TEX: Texture2D = preload("res://assets/props/context_archive/ritual_circle.png")

## 星炉贴图左上角：由 ArchiveMemory 的底部锚点与贴图尺寸反推（= 198, 84）
const FURNACE_TOP_LEFT := ArchiveMemory.FURNACE_ANCHOR - ArchiveMemory.FURNACE_TEXTURE_SIZE * Vector2(0.5, 1.0)
## 6 格能量槽在贴图内的位置：x=22+i*7, y=80, 5x3
const PIP_ORIGIN := FURNACE_TOP_LEFT + Vector2(22, 80)
const PIP_STEP := 7.0
const PIP_COUNT := 6
## 法阵贴图左上角：由 ArchiveMemory.CIRCLE_CENTER 与贴图尺寸反推（= 162, 148）
const CIRCLE_TOP_LEFT := ArchiveMemory.CIRCLE_CENTER - ArchiveMemory.CIRCLE_TEXTURE_SIZE * 0.5
## 星炉核心光晕中心（炉底锚点上方 35px，= 240, 135）
const CORE_CENTER := ArchiveMemory.FURNACE_ANCHOR + Vector2(0, -35)

const PHASE_GLOW: Array[Color] = [Color("#8be0da"), Color("#ffb066"), Color("#ffd87e")]
const EFFECT_COLORS := {
	ArchiveMemory.EFFECT_OVERLOAD: Color("#ff5a4c"),
	ArchiveMemory.EFFECT_IMP: Color("#9d6bff"),
	ArchiveMemory.EFFECT_FREEZE: Color("#b9efff"),
	ArchiveMemory.EFFECT_OVERHEAT: Color("#ff7a3c"),
	ArchiveMemory.EFFECT_SUCCESS: Color("#ffe6a0"),
}

# 每个字符为一个原画像素，按暗边、阴影、主色、高光、亮芯排列。
const ICE_CRYSTALS := [
	"......11........",
	".....1541.......",
	".....15421......",
	".11.154321..11..",
	".141153321.141..",
	".1541433211541..",
	"..143432125431..",
	"..1542321543211.",
	".14543214322431.",
	".13222543323321.",
	"..111122222111..",
	"......11111.....",
]
const FLAME_FRAMES := [
	[
		".....2.....",
		"....23.....",
		"....231....",
		"....2321...",
		"....2341...",
		".2.123421..",
		".21234321..",
		".223443212.",
		"1234454321.",
		"1234554432.",
		".234555431.",
		".12344432..",
		"..122221...",
	], [
		"...........",
		"......2....",
		".....23....",
		"..2.2331...",
		"...1232....",
		"...23421.2.",
		"..23443212.",
		".123453232.",
		".2344543321",
		".2345544321",
		".134555432.",
		"..23444321.",
		"...122221..",
	], [
		"...2.......",
		"...32......",
		"....32.....",
		"....232....",
		"....2331.2.",
		"...123321..",
		".2.123432..",
		".212344321.",
		".223454432.",
		"1234455432.",
		".134555431.",
		".12344432..",
		"..122221...",
	], [
		"...........",
		"....2......",
		".....2.....",
		".....23....",
		"..2.1231...",
		"..212332...",
		"..2234321..",
		".12344321.2",
		".234453212.",
		".234554332.",
		".134555431.",
		"..23444321.",
		"...122221..",
	],
]
const ICE_PALETTE := [Color("#273357"), Color("#3964a0"), Color("#5bb3db"), Color("#a6edfa"), Color("#f0ffff")]
const FIRE_PALETTE := [Color("#792e43"), Color("#d04a33"), Color("#ff8e31"), Color("#ffd159"), Color("#fff8cf")]
const GHOST_PALETTE := [Color("#402575"), Color("#7852cc"), Color("#b498ff"), Color("#7dfddd"), Color("#eeffff")]

var _ice: Texture2D
var _fire: Array[Texture2D] = []
var _ghost: Array[Texture2D] = []

var phase := 0
var charge := 0.0
var mounted: Array[String] = []
var carried := ""

var effect_name := ""
var effect_t := 0.0
var effect_duration := 0.0
var effect_active := false

var _pulse := 0.0
var _charge_tween: Tween


func _ready() -> void:
	_ice = _pixel_texture(ICE_CRYSTALS, ICE_PALETTE)
	for frame: Array in FLAME_FRAMES:
		_fire.append(_pixel_texture(frame, FIRE_PALETTE))
		_ghost.append(_pixel_texture(frame, GHOST_PALETTE))
	queue_redraw()


# 进场时生成一次，播放时只切换帧。
func _pixel_texture(rows: Array, palette: Array) -> Texture2D:
	var image := Image.create(rows[0].length(), rows.size(), false, Image.FORMAT_RGBA8)
	for y in rows.size():
		for x in rows[y].length():
			if rows[y][x] != ".":
				image.set_pixel(x, y, palette[int(rows[y][x]) - 1])
	return ImageTexture.create_from_image(image)


func _process(delta: float) -> void:
	_pulse += delta
	if effect_active:
		effect_t = minf(1.0, effect_t + delta / maxf(effect_duration, 0.01))
		if effect_t >= 1.0:
			effect_active = false
			effect_name = ""
	queue_redraw()


## 把充能值平滑过渡到 target（供关卡脚本 await）
func animate_charge(target: float, duration: float) -> void:
	if _charge_tween and _charge_tween.is_valid():
		_charge_tween.kill()
	target = clampf(target, 0.0, float(PIP_COUNT))
	if duration <= 0.01:
		charge = target
		queue_redraw()
		return
	_charge_tween = create_tween()
	_charge_tween.tween_method(_set_charge, charge, target, duration).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await _charge_tween.finished


## 播放一次性演出效果（duration 秒，自动衰减），供关卡脚本 await
func play_effect(kind: String, duration: float) -> void:
	effect_name = kind
	effect_t = 0.0
	effect_duration = maxf(duration, 0.01)
	effect_active = true
	queue_redraw()
	if duration <= 0.0:
		effect_active = false
		effect_name = ""
		return
	await get_tree().create_timer(duration, false).timeout
	if effect_name == kind and effect_t >= 0.999:
		effect_active = false
		effect_name = ""
	queue_redraw()


func _set_charge(value: float) -> void:
	charge = clampf(value, 0.0, float(PIP_COUNT))
	queue_redraw()


func _effect_strength() -> float:
	if not effect_active:
		return 0.0
	return clampf(sin(effect_t * PI) * 1.35, 0.0, 1.0)


# ---------------------------------------------------------------------------
# 绘制
# ---------------------------------------------------------------------------
func _draw() -> void:
	_draw_wall()
	_draw_frame()
	_draw_ritual_ground()
	_draw_slots()
	_draw_ambient_glows()
	_draw_furnace()
	_draw_effect_overlay()


func _draw_wall() -> void:
	# 后墙：y=20..56，深靛紫木饰墙面 + 金色踢脚线
	draw_rect(Rect2(16, 20, 448, 37), Color("#262244"))
	draw_rect(Rect2(16, 20, 448, 3), Color("#161330"))
	draw_rect(Rect2(16, 22, 448, 1), Color("#6f5f9d"))
	draw_rect(Rect2(16, 23, 448, 1), Color("#3b3563"))
	for i in 14:
		var x := 20.0 + i * 32.0
		draw_rect(Rect2(x + 2, 27, 28, 18), Color("#2f2a52"))
		draw_rect(Rect2(x + 2, 27, 28, 1), Color("#433c70"))
		draw_rect(Rect2(x + 2, 44, 28, 1), Color("#1c1935"))
		draw_rect(Rect2(x + 2, 27, 1, 18), Color("#433c70"))
		draw_rect(Rect2(x + 29, 27, 1, 18), Color("#1c1935"))
		_draw_diamond(Vector2(x + 16, 36), 2.0, Color("#4f477e"))
		if i % 3 == 1:
			draw_rect(Rect2(x + 10, 31, 12, 9), Color("#37315f"))
			draw_rect(Rect2(x + 12, 33, 8, 5), Color("#463f77"))
			draw_rect(Rect2(x + 13, 34, 6, 1), Color("#5b5296"))
	# 踢脚线
	draw_rect(Rect2(16, 46, 448, 4), Color("#1a1732"))
	draw_rect(Rect2(16, 46, 448, 1), Color("#51457c"))
	draw_rect(Rect2(16, 48, 448, 1), Color("#8a6a45"))
	draw_rect(Rect2(16, 49, 448, 1), Color("#2a2548"))
	draw_rect(Rect2(16, 50, 448, 6), Color("#141126"))
	# 墙脚落影
	draw_rect(Rect2(26, 56, 428, 5), Color(0.02, 0.02, 0.06, 0.34))
	draw_rect(Rect2(26, 61, 428, 3), Color(0.02, 0.02, 0.06, 0.16))


func _draw_frame() -> void:
	# 左右墙边框
	draw_rect(Rect2(14, 20, 13, 238), Color("#17142e"))
	draw_rect(Rect2(25, 56, 2, 190), Color("#37315f"))
	draw_rect(Rect2(27, 56, 1, 190), Color("#4d457c"))
	draw_rect(Rect2(453, 20, 13, 238), Color("#17142e"))
	draw_rect(Rect2(452, 56, 2, 190), Color("#37315f"))
	draw_rect(Rect2(452, 56, 1, 190), Color("#4d457c"))
	# 底部墙裙
	draw_rect(Rect2(14, 243, 452, 15), Color("#17142e"))
	draw_rect(Rect2(26, 243, 428, 2), Color("#3d3668"))
	draw_rect(Rect2(26, 245, 428, 1), Color("#8a6a45"))
	draw_rect(Rect2(26, 246, 428, 9), Color("#141126"))
	# 四角星钉
	for p: Vector2 in [Vector2(35, 238), Vector2(445, 238), Vector2(35, 63), Vector2(445, 63)]:
		_draw_diamond(p, 3.0, Color("#6f5f9d"))
		_draw_diamond(p, 1.5, Color("#c9b3e8"))


func _draw_ritual_ground() -> void:
	var phase_idx := clampi(phase, 0, 2)
	var base_glow: Color = PHASE_GLOW[phase_idx]
	# 椭圆星纹地毯
	_draw_ellipse_fill(Vector2(240, 199), 78, 46, Color("#1c1837"))
	_draw_ellipse_fill(Vector2(240, 199), 75, 43, Color("#262149"))
	_draw_ellipse_outline(Vector2(240, 199), 75, 43, Color("#4a3f80"), 2.0)
	_draw_ellipse_outline(Vector2(240, 199), 70, 39, Color("#3a3266"), 1.0)
	# 地毯中心微光（随炉况变色）
	_draw_glow_ellipse(Vector2(240, 198), 92, 54, Color(base_glow, 0.12 + 0.03 * sin(_pulse * 1.6)))
	# 法阵贴图
	var alpha := 0.86 + 0.08 * sin(_pulse * 1.5)
	var tint := Color(1.0, 1.0, 1.0, alpha)
	match phase_idx:
		0:
			tint = Color(0.86, 0.95, 1.0, alpha)
		1:
			tint = Color(1.0, 0.92, 0.84, alpha)
		2:
			tint = Color(1.0, 0.98, 0.82, alpha)
	var s := _effect_strength()
	if s > 0.0 and effect_name == ArchiveMemory.EFFECT_IMP:
		tint = tint.lerp(Color(0.66, 0.46, 1.0, alpha), s * 0.85)
	elif s > 0.0 and effect_name == ArchiveMemory.EFFECT_OVERLOAD:
		tint = tint.lerp(Color(1.0, 0.72, 0.66, alpha), s * 0.7)
	draw_texture_rect(CIRCLE_TEX, Rect2(CIRCLE_TOP_LEFT, ArchiveMemory.CIRCLE_TEXTURE_SIZE), false, tint)


func _draw_slots() -> void:
	for key in ArchiveMemory.PAGE_KEYS:
		var page: Dictionary = ArchiveMemory.PAGES[key]
		var slot: Vector2 = page["slot"]
		var color: Color = page["color"]
		var idx := float(ArchiveMemory.PAGE_KEYS.find(key))
		if key in mounted:
			var a := 0.78 + 0.22 * sin(_pulse * 3.0 + idx)
			_draw_ellipse_fill(slot, 14, 6, Color(color, 0.14 + 0.07 * a))
			_draw_ellipse_outline(slot, 14, 6, Color(color, 0.75 * a), 1.5)
			_draw_ellipse_outline(slot, 9, 3.8, Color(color.lightened(0.35), 0.9), 1.0)
			_draw_diamond(slot + Vector2(0, -1), 2.6, Color(color.lightened(0.55), 0.95))
		elif key == carried:
			var a2 := 0.5 + 0.5 * sin(_pulse * 5.0)
			_draw_ellipse_outline(slot, 12, 5.2, Color("#ffd27a", 0.55 + 0.4 * a2), 1.5)
			_draw_diamond(slot + Vector2(0, -1), 2.4, Color("#ffe9b0", 0.85))
		else:
			_draw_ellipse_fill(slot, 11, 4.6, Color("#0e0c1e", 0.55))
			_draw_ellipse_outline(slot, 11, 4.6, Color("#a58a5c", 0.55), 1.0)
			_draw_diamond(slot + Vector2(0, -1), 1.8, Color("#c9a86a", 0.7))


func _draw_ambient_glows() -> void:
	# 壁灯 / 落地灯笼的暖光
	var flicker := 0.88 + 0.12 * sin(_pulse * 5.3)
	for p: Vector2 in [Vector2(196, 35), Vector2(284, 35)]:
		_draw_glow(p, 27, Color(1.0, 0.72, 0.42, 0.26 * flicker))
	for p: Vector2 in [Vector2(168, 74), Vector2(312, 74)]:
		_draw_glow(p, 30, Color(1.0, 0.75, 0.45, 0.22 * flicker))
	# 地板上的星点
	for p: Vector2 in [Vector2(58, 232), Vector2(150, 240), Vector2(334, 242), Vector2(430, 228), Vector2(58, 128), Vector2(424, 128)]:
		var tw := 0.35 + 0.35 * sin(_pulse * 1.8 + p.x * 0.07)
		_draw_diamond(p, 1.6, Color(0.86, 0.8, 0.62, tw))


func _draw_furnace() -> void:
	var phase_idx := clampi(phase, 0, 2)
	var s := _effect_strength()
	var glow: Color = PHASE_GLOW[phase_idx]
	var pip_on: Color = PHASE_GLOW[phase_idx]
	var body_tint := Color(1, 1, 1, 1)
	var halo_boost := 0.0
	match effect_name if effect_active else "":
		ArchiveMemory.EFFECT_IMP:
			glow = glow.lerp(EFFECT_COLORS[ArchiveMemory.EFFECT_IMP], s)
			body_tint = Color(1, 1, 1, 1).lerp(Color(0.6, 0.46, 0.86, 1.0), s * 0.9)
			pip_on = Color("#b07cff")
			halo_boost = -0.16 * s
		ArchiveMemory.EFFECT_OVERLOAD:
			glow = EFFECT_COLORS[ArchiveMemory.EFFECT_OVERLOAD]
			pip_on = Color("#ff5a4c").lerp(Color("#ffe0d0"), 0.5 + 0.5 * sin(_pulse * 22.0))
			halo_boost = 0.1 * s
		ArchiveMemory.EFFECT_FREEZE:
			glow = glow.lerp(Color("#c4f2ff"), s)
			pip_on = Color("#c4f2ff")
			halo_boost = 0.08 * s
		ArchiveMemory.EFFECT_OVERHEAT:
			glow = glow.lerp(EFFECT_COLORS[ArchiveMemory.EFFECT_OVERHEAT], s)
			pip_on = Color("#ff9a4c")
			halo_boost = 0.12 * s
		ArchiveMemory.EFFECT_SUCCESS:
			glow = glow.lerp(EFFECT_COLORS[ArchiveMemory.EFFECT_SUCCESS], s)
			pip_on = EFFECT_COLORS[ArchiveMemory.EFFECT_SUCCESS]
			halo_boost = 0.16 * s

	# 炉心光晕（随炉况明暗/闪烁）
	var halo_alpha := 0.30 + 0.06 * sin(_pulse * 2.1) + halo_boost
	if effect_active and effect_name == ArchiveMemory.EFFECT_OVERLOAD:
		halo_alpha = 0.34 + 0.28 * (0.5 + 0.5 * sin(_pulse * 24.0))
	if effect_active and effect_name == ArchiveMemory.EFFECT_IMP:
		halo_alpha = maxf(0.06, halo_alpha)
	_draw_glow(CORE_CENTER, 70.0 + 5.0 * sin(_pulse * 1.7), Color(glow, clampf(halo_alpha, 0.0, 0.75)))
	# 炉脚地面暖光
	_draw_glow_ellipse(Vector2(240, 168), 58, 22, Color(glow, 0.2))

	# 星炉本体
	draw_texture_rect(FURNACE_TEX, Rect2(FURNACE_TOP_LEFT, ArchiveMemory.FURNACE_TEXTURE_SIZE), false, body_tint)

	# 6 格能量槽
	for i in PIP_COUNT:
		var rect := Rect2(PIP_ORIGIN + Vector2(i * PIP_STEP, 0), Vector2(5, 3))
		var filled := clampf(charge - float(i), 0.0, 1.0)
		var off := Color("#221e3c")
		var col := off.lerp(pip_on, filled)
		draw_rect(rect, col)
		if filled >= 0.5:
			draw_rect(Rect2(rect.position.x, rect.position.y, 5, 1), pip_on.lightened(0.6))
		if effect_active and effect_name == ArchiveMemory.EFFECT_IMP and filled > 0.05:
			# 小妖鬼火压过能量槽的紫色描边
			draw_rect(Rect2(rect.position - Vector2(1, 1), Vector2(7, 5)), Color("#c79bff"), false, 1.0)

	# 炉况底纹：极寒结霜 / 暗裂火星 / 校准完成的金星
	var flames := effect_name == ArchiveMemory.EFFECT_IMP or effect_name == ArchiveMemory.EFFECT_OVERHEAT
	var freezing := effect_name == ArchiveMemory.EFFECT_FREEZE
	if not flames and (phase_idx == 0 or freezing):
		_draw_frost(s if freezing else 0.0)
	if phase_idx == 1:
		_draw_cracks(s if effect_name == ArchiveMemory.EFFECT_OVERHEAT else 0.0)
	if phase_idx == 2 and not effect_active:
		_draw_calibrated_sparkles()
	if effect_active:
		match effect_name:
			ArchiveMemory.EFFECT_IMP:
				_draw_flames(s, true)
			ArchiveMemory.EFFECT_OVERLOAD:
				_draw_overload_sparks(s)
			ArchiveMemory.EFFECT_OVERHEAT:
				_draw_flames(s, false)
			ArchiveMemory.EFFECT_SUCCESS:
				_draw_success_burst(s)


func _draw_frost(extra: float) -> void:
	if extra > 0.05:
		_draw_ellipse_outline(Vector2(240, 168), 44 + 6 * extra, 12 + 3 * extra, Color("#c4f2ff", 0.7 * extra))
		_draw_glow(CORE_CENTER, 56, Color(0.62, 0.9, 1.0, 0.32 * extra))
	# 冰晶固定在炉脚，不随呼吸伸缩。中间留给六格充能槽。
	draw_texture(_ice, Vector2(202, 159))
	draw_texture_rect(_ice, Rect2(262, 159, -16, 12), false)
	for p: Vector2 in [Vector2(207, 122), Vector2(273, 122), Vector2(208, 161), Vector2(271, 161)]:
		var tw := 0.5 + 0.5 * sin(_pulse * 3.0 + p.x * 0.14 + p.y * 0.08)
		_draw_diamond(p, 1.0 + 1.6 * tw, Color("#e8fbff", tw))
	# 飘落冰晶
	if extra > 0.1:
		for i in 7:
			var t := fmod(_pulse * 0.6 + i * 0.17, 1.0)
			var p := Vector2(204 + i * 11 + sin(_pulse * 2.0 + i) * 4.0, 96.0 + t * 58.0)
			_draw_diamond(p, 1.8 * (1.0 - t * 0.4), Color("#d8f7ff", (1.0 - t) * 0.8 * extra))
	# 顶部冷雾
	_draw_glow(Vector2(240, 150), 52, Color(0.62, 0.88, 1.0, 0.13 + 0.1 * extra))


func _draw_cracks(extra: float) -> void:
	var alpha := clampf(0.6 + 0.2 * sin(_pulse * 3.4) + 0.35 * extra, 0.0, 1.0)
	var hot := Color("#ff973c", alpha)
	var core := Color("#fff2b5", alpha)
	# 在整格像素上折转，裂纹边缘点亮一格余烬。
	for path: Array in [
		[Vector2(259, 121), Vector2(264, 130), Vector2(260, 138), Vector2(267, 145), Vector2(263, 153)],
		[Vector2(264, 130), Vector2(270, 134), Vector2(273, 141)],
		[Vector2(223, 148), Vector2(228, 155), Vector2(226, 161)],
	]:
		for i in range(1, path.size()):
			var start: Vector2 = path[i - 1]
			var end: Vector2 = path[i]
			var delta := (end - start).abs()
			var steps := int(maxf(delta.x, delta.y))
			for j in steps:
				var pos := start.lerp(end, float(j) / steps).round()
				draw_rect(Rect2(pos, Vector2.ONE), hot)
				if i % 2 == 1:
					draw_rect(Rect2(pos + Vector2.RIGHT, Vector2.ONE), core)
	for i in 5:
		var t := fmod(_pulse * 0.9 + i * 0.23, 1.0)
		var p := Vector2(234 + i * 3 + sin(_pulse * 5.0 + i) * 3.0, 95 - t * 18.0)
		_draw_ember(p, t, FIRE_PALETTE, 0.9)


func _draw_calibrated_sparkles() -> void:
	for i in 6:
		var a := _pulse * 1.4 + i * 1.05
		var p := CORE_CENTER + Vector2(cos(a) * 27.0, sin(a) * 21.0 - 6.0)
		var tw := 0.45 + 0.45 * sin(_pulse * 3.0 + i * 1.7)
		_draw_diamond(p, 2.2 * tw + 0.8, Color("#fff0bd", tw))


func _draw_ember(p: Vector2, age: float, palette: Array, strength: float) -> void:
	var point := p.round()
	var alpha := (1.0 - age * age) * strength
	if age < 0.55:
		draw_rect(Rect2(point + Vector2.DOWN, Vector2.ONE), Color(palette[1], alpha))
	draw_rect(Rect2(point, Vector2.ONE), Color(palette[4 if age < 0.35 else 3], alpha))


func _draw_flames(strength: float, ghost: bool) -> void:
	var frames := _ghost if ghost else _fire
	var palette := GHOST_PALETTE if ghost else FIRE_PALETTE
	var tick := int(_pulse * 10.0)
	for side in 2:
		var x := 210 if side == 0 else 270
		_draw_glow(Vector2(x, 160), 22, Color(palette[2], 0.48 * strength))
		var frame := frames[(tick + 2 * side) % frames.size()]
		draw_texture(frame, Vector2(x - 5, 157), Color(Color.WHITE, strength))
		# 火星自两侧炉脚升起，避开炉心与充能槽。
		for i in 5:
			var age := fmod(_pulse * 1.25 + i * 0.2 + side * 0.13, 1.0)
			var sway := sin(i * 4.0 + _pulse * 5.0) * (3 + 6 * age)
			_draw_ember(Vector2(x + sway, 159 - age * 32), age, palette, strength)


func _draw_overload_sparks(strength: float) -> void:
	var s := maxf(strength, 0.2)
	# 红色警示环
	var ring_a := 0.45 + 0.35 * sin(_pulse * 20.0)
	_draw_ellipse_outline(Vector2(240, 152), 48 + 4 * sin(_pulse * 18.0), 14, Color("#ff6a5c", ring_a * s), 1.8)
	# 迸射火星
	for i in 10:
		var a := float(i) * 1.13 + _pulse * 2.2
		var age := fmod(_pulse * 1.6 + i * 0.17, 1.0)
		var r := 30.0 + 14.0 * age
		var p := CORE_CENTER + Vector2(cos(a) * r * 1.2, sin(a) * r * 0.85)
		_draw_ember(p, age, FIRE_PALETTE, s)
	# 炉顶红光柱
	_draw_glow(Vector2(240, 120), 58, Color(1.0, 0.28, 0.22, 0.3 * s))


func _draw_success_burst(strength: float) -> void:
	var s := maxf(strength, 0.15)
	# 扩散金环
	for k in 2:
		var phase_t := clampf(effect_t * 1.25 - k * 0.22, 0.0, 1.0)
		if phase_t <= 0.0 or phase_t >= 1.0:
			continue
		var r := 22.0 + 44.0 * phase_t
		_draw_ellipse_outline(Vector2(240, 150), r, r * 0.52, Color("#ffe6a0", (1.0 - phase_t) * 0.85), 2.0)
	# 金色星屑
	for i in 10:
		var a := float(i) * TAU / 10.0 + 0.3
		var r := 26.0 + 30.0 * effect_t
		var p := Vector2(240, 148) + Vector2(cos(a) * r, sin(a) * r * 0.6)
		_draw_diamond(p, 2.6 * (1.0 - effect_t * 0.55), Color("#fff2c4", (1.0 - effect_t * 0.7) * s))
	_draw_glow(CORE_CENTER, 74, Color(1.0, 0.92, 0.62, 0.42 * s))


func _draw_effect_overlay() -> void:
	if not effect_active:
		return
	var s := _effect_strength()
	match effect_name:
		ArchiveMemory.EFFECT_OVERLOAD:
			# 全屏泛红（在角色/家具之下，HUD 另有 Flash 补强）
			draw_rect(Rect2(14, 0, 452, 270), Color(1.0, 0.16, 0.12, 0.12 * s))
		ArchiveMemory.EFFECT_IMP:
			draw_rect(Rect2(14, 0, 452, 270), Color(0.5, 0.2, 0.85, 0.14 * s))
		ArchiveMemory.EFFECT_FREEZE:
			draw_rect(Rect2(14, 0, 452, 270), Color(0.55, 0.85, 1.0, 0.1 * s))
		ArchiveMemory.EFFECT_OVERHEAT:
			draw_rect(Rect2(14, 0, 452, 270), Color(1.0, 0.48, 0.2, 0.1 * s))
		ArchiveMemory.EFFECT_SUCCESS:
			draw_rect(Rect2(14, 0, 452, 270), Color(1.0, 0.92, 0.66, 0.08 * s))

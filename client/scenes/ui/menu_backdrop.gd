extends Control

## 主菜单背景 —— 月夜天鹅湖 / 星灯工坊 / 露米娜主视觉（480×270 逻辑画布，程序化绘制）。
##
## 设计约定
##   * 纯绘制节点：不处理输入、不访问 ApiClient / TaskBook / 后端，也不创建子节点；
##     由 main_menu.gd 动态 new() 后铺满视口，标题与按钮由主菜单叠加在它之上。
##   * 图层顺序：夜空 → 星月 → 云与远山 → 湖面 → 远岸松林 / 灯灵工坊 → 倒影与波纹
##     → 天鹅 / 河灯 → 木栈道 → 灯灵与露米娜 → 流萤 → UI 暗幕 → 前景芦苇。
##   * 随机数据（星位、波纹相位、木纹等）只在 _ready 里用固定 seed 生成一次；
##     _draw 中不调用随机函数，画面完全可复现。
##   * 左侧 x < 250（眉题/标题/按钮/提示）与底部 y > 240（状态条）是 UI 安全区：
##     通过「自然偏暗 + 暗幕压暗 + 克制细节」保证叠加暖白文字时有足够对比度。
##   * 微动画默认 30fps 重绘（星星闪烁、月晕呼吸、河灯浮动、碎光、流萤、炊烟、偶发流星）。
##     `animate = false` 可停止重绘；配合 `set_time(t)` 可定格到任意时刻便于截图。
##   * 立绘 / 灯灵 / 天鹅 / 芦苇 / 睡莲贴图缺失时自动跳过对应图层，仅保留程序化画面。
##   * 绘制热路径只使用 draw_rect / draw_line / draw_primitive / draw_texture_rect，
##     避免 draw_circle / draw_polygon 等逐次三角化 API（详见「通用绘制辅助」注释）。
##
## 坐标：全部按 480×270 设计稿书写，_draw 开头用 draw_set_transform 等比映射到实际尺寸，
## 因此即使视口尺寸变化也能整幅铺满。

const DESIGN_SIZE := Vector2(480.0, 270.0)
const ANIMATION_FPS := 30.0
const RNG_SEED := 20261221

# 复用游玩时的正面待机帧，保留帽檐、眼睛、发梢的原始像素簇。
const PORTRAIT_PATH := "res://assets/characters/lumina/lumina_idle_down_64x96.png"
const LAMP_SPIRIT_PATH := "res://assets/props/outdoor_shrine/lamp_spirit.png"
const SWAN_PATH := "res://assets/props/moonlit_swan_lake/sliced/swan_glide.png"
const CATTAILS_A_PATH := "res://assets/props/moonlit_swan_lake/sliced/cattails_a.png"
const CATTAILS_B_PATH := "res://assets/props/moonlit_swan_lake/sliced/cattails_b.png"
const LILY_A_PATH := "res://assets/props/moonlit_swan_lake/sliced/lily_pad_a.png"
const LILY_B_PATH := "res://assets/props/moonlit_swan_lake/sliced/lily_pad_b.png"

# 64×96 整数放大三倍。原图脚底在第 88 行，底下透明留白可以超出画布。
const PORTRAIT_RECT := Rect2(294.0, 3.0, 192.0, 288.0)

const MOON_CENTER := Vector2(449.0, 37.0)
const MOON_RADIUS := 16.5

# 调色板（与 menu_style.gd 的暖金 / 深蓝玻璃语言一致）。
const C_MOON := Color("#fff2c9")
const C_MOON_CORE := Color("#fff9e3")
const C_MOON_SHADE := Color("#f0dcaa")
const C_GOLD := Color("#ffcf7a")
const C_GOLD_DEEP := Color("#ffb45c")
const C_GOLD_PALE := Color("#ffe0a0")
const C_STAR_COOL := Color("#dbe6ff")
const C_STAR_WARM := Color("#ffefcd")
const C_STAR_BLUE := Color("#b9d4ff")
const C_VEIL := Color(0.012, 0.024, 0.062)

# 夜空纵向渐变：#070d22 起，向地平线过渡到暖紫蓝。
const SKY_STOPS := [
	[0.0, Color("#040817")],
	[24.0, Color("#070d22")],
	[52.0, Color("#0a1431")],
	[80.0, Color("#0f1d42")],
	[106.0, Color("#182755")],
	[128.0, Color("#243367")],
	[146.0, Color("#333c77")],
	[157.0, Color("#463f7e")],
	[164.0, Color("#3b3872")],
]

# 湖水纵向渐变：地平线偏紫蓝，越近前景越深。
const LAKE_STOPS := [
	[161.0, Color("#353d73")],
	[166.0, Color("#2b376e")],
	[176.0, Color("#222f61")],
	[192.0, Color("#192651")],
	[212.0, Color("#121d42")],
	[234.0, Color("#0c1634")],
	[252.0, Color("#081127")],
	[270.0, Color("#050a1a")],
]

# 远山两层（x 与 y 均按设计稿给出，最后闭合到 165）。
const FAR_RIDGE := [
	Vector2(0.0, 147.0), Vector2(16.0, 143.0), Vector2(34.0, 146.0), Vector2(54.0, 136.0),
	Vector2(72.0, 141.0), Vector2(92.0, 134.0), Vector2(112.0, 143.0), Vector2(132.0, 140.0),
	Vector2(154.0, 147.0), Vector2(174.0, 137.0), Vector2(192.0, 129.0), Vector2(210.0, 139.0),
	Vector2(230.0, 146.0), Vector2(246.0, 143.0), Vector2(264.0, 148.0), Vector2(282.0, 143.0),
	Vector2(300.0, 131.0), Vector2(318.0, 138.0), Vector2(338.0, 143.0), Vector2(356.0, 132.0),
	Vector2(374.0, 138.0), Vector2(394.0, 128.0), Vector2(414.0, 136.0), Vector2(434.0, 125.0),
	Vector2(452.0, 132.0), Vector2(470.0, 127.0), Vector2(480.0, 133.0),
]
const MID_RIDGE := [
	Vector2(0.0, 153.0), Vector2(20.0, 150.0), Vector2(40.0, 155.0), Vector2(62.0, 148.0),
	Vector2(84.0, 154.0), Vector2(106.0, 150.0), Vector2(128.0, 156.0), Vector2(150.0, 151.0),
	Vector2(172.0, 157.0), Vector2(194.0, 149.0), Vector2(216.0, 155.0), Vector2(238.0, 152.0),
	Vector2(258.0, 157.0), Vector2(280.0, 152.0), Vector2(302.0, 156.0), Vector2(324.0, 150.0),
	Vector2(346.0, 155.0), Vector2(368.0, 148.0), Vector2(390.0, 154.0), Vector2(412.0, 147.0),
	Vector2(436.0, 151.0), Vector2(458.0, 144.0), Vector2(474.0, 148.0), Vector2(480.0, 146.0),
]
# 山脊上零星的月光 / 残雪亮点（x, y）。
const RIDGE_GLINTS := [
	Vector2(300.0, 132.0), Vector2(435.0, 126.0), Vector2(468.0, 128.0),
	Vector2(191.0, 131.0), Vector2(355.0, 134.0), Vector2(399.0, 130.0),
]

# 十字星：x, y, 半臂长, 颜色(0冷白/1暖金/2淡蓝), 脉动相位。
const CROSS_STAR_SPECS := [
	[263.0, 20.0, 2, 0, 0.3],
	[304.0, 46.0, 3, 1, 1.9],
	[284.0, 84.0, 2, 0, 3.1],
	[462.0, 100.0, 3, 2, 4.2],
	[349.0, 13.0, 2, 1, 5.0],
]

# 薄云：x, y, 宽, 高, 透明度, 相位, 漂移幅度, 漂移速度, 是否画在月亮之前(front), 暖/冷。
const CLOUD_SPECS := [
	[340.0, 116.0, 136.0, 7.0, 0.100, 1.9, 14.0, 0.045, false, false],
	[84.0, 128.0, 128.0, 6.0, 0.070, 3.0, 12.0, 0.040, false, false],
	[462.0, 91.0, 70.0, 4.5, 0.110, 2.6, 9.0, 0.050, false, false],
	[282.0, 142.0, 92.0, 5.0, 0.085, 0.8, 10.0, 0.038, false, false],
	[380.0, 58.0, 110.0, 5.5, 0.065, 4.5, 12.0, 0.042, false, false],
	[428.0, 49.0, 96.0, 4.2, 0.170, 0.2, 10.0, 0.060, true, true],
	[464.0, 55.0, 56.0, 3.2, 0.110, 2.0, 7.0, 0.050, true, true],
]

# 地平线薄雾：x, y, 半宽, 半高, 透明度, 相位, 漂移幅度, 漂移速度。
const MIST_SPECS := [
	[108.0, 159.5, 112.0, 3.2, 0.075, 0.4, 14.0, 0.050],
	[224.0, 162.8, 86.0, 2.6, 0.060, 2.3, 11.0, 0.040],
	[382.0, 160.0, 104.0, 3.0, 0.085, 1.1, 14.0, 0.045],
	[464.0, 156.5, 52.0, 2.4, 0.075, 3.6, 9.0, 0.050],
	[302.0, 165.0, 70.0, 2.2, 0.050, 5.0, 10.0, 0.036],
	[62.0, 148.0, 70.0, 2.4, 0.040, 0.9, 12.0, 0.032],
]

# 六盏漂浮河灯：水面中心 (x, y)，缩放，色系(0 琥珀 / 1 暖橙 / 2 淡金)，相位，漂移幅度。
const LANTERN_SPECS := [
	[Vector2(317.0, 210.0), 0.80, 2, 0.4, 3.2],
	[Vector2(447.0, 172.0), 0.80, 0, 2.1, 3.4],
	[Vector2(458.0, 199.0), 0.94, 1, 4.0, 4.4],
	[Vector2(286.0, 224.0), 1.02, 0, 1.2, 5.0],
	[Vector2(342.0, 230.0), 1.22, 2, 3.3, 5.6],
	[Vector2(424.0, 238.0), 0.90, 1, 5.2, 4.0],
]

# 工坊暖光光源（倒影用）：x，扩散，强度。
const WORKSHOP_LIGHTS := [
	[267.5, 4.0, 0.55],
	[281.0, 7.0, 1.00],
	[294.0, 4.0, 0.72],
	[307.0, 3.5, 0.90],
	[251.0, 3.0, 0.55],
	[320.0, 3.0, 0.65],
]

# 天鹅：位置、缩放、透明度、相位、漂移幅度、漂移速度。
const SWAN_SPECS := [
	[Vector2(232.0, 170.0), 1.50, 0.95, 0.2, 3.5, 0.110],
	[Vector2(192.0, 162.0), 1.10, 0.68, 2.4, 2.5, 0.085],
]

# 人物四周的星屑（位置、相位、颜色 idx）。
const LUMINA_SPARKLES := [
	[Vector2(337.0, 121.0), 0.4, 0],
	[Vector2(451.0, 133.0), 1.7, 1],
	[Vector2(329.0, 181.0), 2.9, 0],
	[Vector2(458.0, 170.0), 4.1, 1],
	[Vector2(443.0, 80.0), 5.3, 0],
	[Vector2(335.0, 152.0), 3.5, 2],
]

# 前景芦苇茎（x0, y0, x1, y1, 明暗权重）。
const REED_STEMS := [
	[4.0, 270.0, 10.0, 214.0, 0.85],
	[11.0, 270.0, 6.0, 225.0, 0.65],
	[18.0, 270.0, 22.0, 237.0, 0.55],
	[0.0, 270.0, 0.0, 229.0, 0.70],
]

## 是否播放微动画。设为 false 会停止重绘（画面定格在当前时刻）。
var animate := true:
	set(value):
		animate = value
		_accum = 0.0
		_refresh_processing()
		queue_redraw()

var _time := 0.0
var _accum := 0.0

# 贴图（缺失时为 null，对应图层安全跳过）。
var _portrait: Texture2D
var _lamp_spirit: Texture2D
var _swan: Texture2D
var _cattails_a: Texture2D
var _cattails_b: Texture2D
var _lily_a: Texture2D
var _lily_b: Texture2D

# 预生成场景数据（_ready 中一次性生成）。
var _stars: Array[Dictionary] = []
var _star_dust: Array[Dictionary] = []
var _cross_stars: Array[Dictionary] = []
var _ripples: Array[Dictionary] = []
var _moon_bars: Array[Dictionary] = []
var _moon_sparkles: Array[Dictionary] = []
var _warm_bars: Array[Dictionary] = []
var _lanterns: Array[Dictionary] = []
var _motes: Array[Dictionary] = []
var _clouds: Array[Dictionary] = []
var _mists: Array[Dictionary] = []
var _trees: Array[Dictionary] = []
var _swans: Array[Dictionary] = []


# ========== 1. 生命周期 ==========

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	clip_contents = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_load_textures()
	_build_scene_data()
	if not resized.is_connected(_on_resized):
		resized.connect(_on_resized)
	if not visibility_changed.is_connected(_on_visibility_changed):
		visibility_changed.connect(_on_visibility_changed)
	_refresh_processing()
	queue_redraw()


func _process(delta: float) -> void:
	if not animate:
		return
	_accum += delta
	var step := 1.0 / ANIMATION_FPS
	if _accum < step:
		return
	# 卡顿/拖动窗口时不让时间跳变过大；按固定 30fps 步进重绘。
	_time += minf(_accum, 0.1)
	_accum = 0.0
	queue_redraw()


## 定格到指定时间（秒），便于截图复现某一帧；之后仍会继续播放（除非 animate = false）。
func set_time(value: float) -> void:
	_time = maxf(value, 0.0)
	_accum = 0.0
	queue_redraw()


func _on_resized() -> void:
	queue_redraw()


func _on_visibility_changed() -> void:
	_refresh_processing()
	queue_redraw()


func _refresh_processing() -> void:
	set_process(animate and is_visible_in_tree())


func _load_textures() -> void:
	_portrait = _load_texture(PORTRAIT_PATH)
	_lamp_spirit = _load_texture(LAMP_SPIRIT_PATH)
	_swan = _load_texture(SWAN_PATH)
	_cattails_a = _load_texture(CATTAILS_A_PATH)
	_cattails_b = _load_texture(CATTAILS_B_PATH)
	_lily_a = _load_texture(LILY_A_PATH)
	_lily_b = _load_texture(LILY_B_PATH)


func _load_texture(path: String) -> Texture2D:
	if not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D


# ========== 2. 预生成场景数据（固定 seed，可复现） ==========

func _build_scene_data() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = RNG_SEED
	_build_stars(rng)
	_build_cross_stars()
	_build_clouds()
	_build_mists()
	_build_trees(rng)
	_build_ripples(rng)
	_build_moon_bars(rng)
	_build_moon_sparkles(rng)
	_build_warm_bars(rng)
	_build_lanterns(rng)
	_build_motes(rng)
	_build_swans()


func _build_stars(rng: RandomNumberGenerator) -> void:
	# 78 颗闪烁星：越靠近地平线越稀疏；左侧 UI 区压暗且不放大，避免抢字。
	var attempts := 0
	while _stars.size() < 78 and attempts < 900:
		attempts += 1
		var x := rng.randf_range(3.0, 477.0)
		var y := rng.randf_range(3.0, 152.0)
		if y > 112.0 and rng.randf() < (y - 112.0) / 44.0:
			continue
		if Vector2(x, y).distance_to(MOON_CENTER) < MOON_RADIUS + 7.0:
			continue
		var ui_zone := x < 246.0 or (y > 236.0 and x < 342.0)
		var big := (not ui_zone) and rng.randf() < 0.17
		var warm := rng.randf() < 0.22
		var col := C_STAR_WARM if warm else (C_STAR_BLUE if rng.randf() < 0.28 else C_STAR_COOL)
		_stars.append({
			"pos": Vector2(roundf(x), roundf(y)),
			"size": 2.0 if big else 1.0,
			"color": col,
			"alpha": rng.randf_range(0.40, 0.96) * (0.52 if ui_zone else 1.0),
			"speed": rng.randf_range(0.5, 2.2),
			"phase": rng.randf_range(0.0, TAU),
			"twinkle": rng.randf_range(0.24, 0.60),
		})
	# 淡星尘：一道斜向月亮的银河尘带（只在天空、不压标题）。
	for i in 30:
		var u := float(i) / 29.0
		var cx := 260.0 + u * 120.0
		var cy := 5.0 + u * 80.0 + sin(u * 8.0) * 5.0
		var px := roundf(cx + rng.randf_range(-12.0, 12.0))
		var py := roundf(cy + rng.randf_range(-6.0, 6.0))
		if Vector2(px, py).distance_to(MOON_CENTER) < MOON_RADIUS + 4.0:
			continue
		_star_dust.append({
			"pos": Vector2(px, py),
			"alpha": rng.randf_range(0.10, 0.30),
			"phase": rng.randf_range(0.0, TAU),
			"speed": rng.randf_range(0.3, 0.9),
		})


func _build_cross_stars() -> void:
	for spec in CROSS_STAR_SPECS:
		var palette := [C_STAR_COOL, C_STAR_WARM, C_STAR_BLUE]
		_cross_stars.append({
			"pos": Vector2(spec[0], spec[1]),
			"half": int(spec[2]),
			"color": palette[int(spec[3])],
			"phase": float(spec[4]),
			"speed": 1.05 + float(spec[4]) * 0.11,
		})


func _build_clouds() -> void:
	for spec in CLOUD_SPECS:
		_clouds.append({
			"x": float(spec[0]), "y": float(spec[1]),
			"w": float(spec[2]), "h": float(spec[3]),
			"alpha": float(spec[4]), "phase": float(spec[5]),
			"drift": float(spec[6]), "speed": float(spec[7]),
			"front": bool(spec[8]), "warm": bool(spec[9]),
		})


func _build_mists() -> void:
	for spec in MIST_SPECS:
		_mists.append({
			"x": float(spec[0]), "y": float(spec[1]),
			"rx": float(spec[2]), "ry": float(spec[3]),
			"alpha": float(spec[4]), "phase": float(spec[5]),
			"drift": float(spec[6]), "speed": float(spec[7]),
		})


func _build_trees(rng: RandomNumberGenerator) -> void:
	# 远岸松林：工坊两侧稍矮，留出屋顶、烟囱与塔尖的轮廓。
	var x := -4.0
	while x < 484.0:
		var h := rng.randf_range(8.0, 15.0)
		if x > 243.0 and x < 326.0:
			h = rng.randf_range(5.0, 9.0)
		elif x >= 326.0:
			h = rng.randf_range(9.0, 19.0)
		_trees.append({
			"x": x,
			"base": 164.0 + rng.randf_range(-0.5, 0.5),
			"h": h,
			"w": h * rng.randf_range(0.42, 0.58),
			"shade": rng.randf(),
		})
		x += rng.randf_range(6.0, 11.0)


func _build_ripples(rng: RandomNumberGenerator) -> void:
	# 右侧/中部亮波纹。
	for i in 40:
		var y := rng.randf_range(168.0, 265.0)
		var depth := (y - 166.0) / 100.0
		var length := roundf(rng.randf_range(3.0, 5.0 + 12.0 * depth))
		var tone := rng.randf()
		var col := Color("#b9c8f4").lerp(Color("#7f99db"), tone)
		if rng.randf() < 0.28:
			col = Color("#ffdca6").lerp(Color("#b9c8f4"), rng.randf_range(0.35, 0.8))
		_ripples.append({
			"x": roundf(rng.randf_range(252.0, 474.0)), "y": roundf(y),
			"len": maxf(2.0, length), "height": 2.0 if (depth > 0.55 and rng.randf() < 0.16) else 1.0,
			"color": col, "alpha": rng.randf_range(0.16, 0.42),
			"phase": rng.randf_range(0.0, TAU), "speed": rng.randf_range(0.6, 1.8),
			"sway": rng.randf_range(1.4, 3.6),
		})
	# 地平线附近的细碎冷光。
	for i in 14:
		_ripples.append({
			"x": roundf(rng.randf_range(258.0, 476.0)), "y": roundf(rng.randf_range(165.0, 176.0)),
			"len": roundf(rng.randf_range(2.0, 5.0)), "height": 1.0,
			"color": Color("#cdd9ff"), "alpha": rng.randf_range(0.22, 0.46),
			"phase": rng.randf_range(0.0, TAU), "speed": rng.randf_range(0.8, 2.0),
			"sway": rng.randf_range(1.0, 2.4),
		})
	# 左侧极淡的细波纹（被左侧暗幕压暗，只留一点水面质感）。
	for i in 17:
		_ripples.append({
			"x": roundf(rng.randf_range(20.0, 246.0)), "y": roundf(rng.randf_range(170.0, 263.0)),
			"len": roundf(rng.randf_range(3.0, 10.0)), "height": 1.0,
			"color": Color("#7f97d4"), "alpha": rng.randf_range(0.15, 0.28),
			"phase": rng.randf_range(0.0, TAU), "speed": rng.randf_range(0.5, 1.4),
			"sway": rng.randf_range(1.2, 2.6),
		})
	# 深色水纹：打破亮波纹的均匀感，让湖面有层次。
	for i in 22:
		_ripples.append({
			"x": roundf(rng.randf_range(252.0, 476.0)), "y": roundf(rng.randf_range(170.0, 267.0)),
			"len": roundf(rng.randf_range(8.0, 26.0)), "height": 2.0 if rng.randf() < 0.3 else 1.0,
			"color": Color("#04091a"), "alpha": rng.randf_range(0.24, 0.46),
			"phase": rng.randf_range(0.0, TAU), "speed": rng.randf_range(0.4, 1.1),
			"sway": rng.randf_range(1.8, 4.2),
		})


func _build_moon_bars(rng: RandomNumberGenerator) -> void:
	# 月光倒影柱：一列被水波切碎的水平光条，越近越宽、越散。
	var y := 166.0
	var i := 0
	while y < 266.0:
		var depth := (y - 166.0) / 100.0
		var w := lerpf(7.0, 22.0, depth) * (0.55 + 0.55 * absf(sin(float(i) * 1.37 + 0.6)))
		w = clampf(w + rng.randf_range(-2.0, 3.0), 4.0, 30.0)
		_moon_bars.append({
			"y": roundf(y + rng.randf_range(-0.8, 0.8)),
			"width": roundf(w),
			"height": 2.0 if (depth > 0.45 and rng.randf() < 0.35) else 1.0,
			"offset": rng.randf_range(-7.0, 7.0) + sin(float(i) * 0.7) * 3.0,
			"phase": rng.randf_range(0.0, TAU),
			"speed": rng.randf_range(0.8, 2.0),
			"alpha": rng.randf_range(0.34, 0.72) * lerpf(1.0, 0.82, depth),
			"tone": rng.randf_range(0.0, 1.0),
		})
		y += rng.randf_range(2.6, 4.6)
		i += 1


func _build_moon_sparkles(rng: RandomNumberGenerator) -> void:
	for i in 14:
		_moon_sparkles.append({
			"x": rng.randf_range(-15.0, 15.0),
			"y": roundf(rng.randf_range(166.0, 260.0)),
			"phase": rng.randf_range(0.0, TAU),
			"speed": rng.randf_range(1.0, 2.6),
		})


func _build_warm_bars(rng: RandomNumberGenerator) -> void:
	# 工坊窗灯在水面的暖色倒影。
	for src in WORKSHOP_LIGHTS:
		var sx: float = src[0]
		var spread: float = src[1]
		var strength: float = src[2]
		var y := 166.0 + rng.randf_range(0.0, 1.5)
		for j in 5:
			var length := maxf(2.0, roundf((4.5 + spread * 1.5 + float(j) * 1.8) * strength + rng.randf_range(-1.0, 1.5)))
			_warm_bars.append({
				"x": roundf(sx + rng.randf_range(-spread * 0.55, spread * 0.55)),
				"y": roundf(y),
				"len": length,
				"phase": rng.randf_range(0.0, TAU),
				"speed": rng.randf_range(1.0, 2.2),
				"alpha": strength * (0.36 - float(j) * 0.058) * rng.randf_range(0.8, 1.15),
			})
			y += rng.randf_range(3.2, 4.8)


func _build_lanterns(rng: RandomNumberGenerator) -> void:
	for spec in LANTERN_SPECS:
		_lanterns.append({
			"base": spec[0],
			"scale": float(spec[1]),
			"hue": int(spec[2]),
			"phase": float(spec[3]),
			"drift": float(spec[4]),
			"drift_speed": rng.randf_range(0.14, 0.24),
			"bob_speed": rng.randf_range(0.82, 1.12),
			"bob_amp": rng.randf_range(0.9, 1.35),
		})


func _build_motes(rng: RandomNumberGenerator) -> void:
	# 流萤：围着河灯、工坊窗灯与灯灵生长，与 UI 区保持距离。
	var anchors := [
		[Vector2(342.0, 221.0), 5, 0],
		[Vector2(288.0, 213.0), 3, 0],
		[Vector2(318.0, 167.0), 2, 1],
		[Vector2(456.0, 190.0), 2, 0],
		[Vector2(282.0, 144.0), 2, 0],
		[Vector2(305.0, 171.0), 3, 2],
		[Vector2(458.0, 122.0), 1, 1],
		[Vector2(334.0, 132.0), 1, 1],
	]
	var palette := [Color("#ffd88f"), Color("#ffe8b8"), Color("#a8e6ff")]
	for a in anchors:
		for _k in int(a[1]):
			var pos: Vector2 = a[0] + Vector2(rng.randf_range(-15.0, 15.0), rng.randf_range(-10.0, 10.0))
			pos.x = maxf(pos.x, 252.0)
			pos.y = clampf(pos.y, 96.0, 242.0)
			_motes.append({
				"pos": pos,
				"rx": rng.randf_range(3.5, 11.0),
				"ry": rng.randf_range(2.5, 7.0),
				"speed": rng.randf_range(0.22, 0.6),
				"phase": rng.randf_range(0.0, TAU),
				"alpha": rng.randf_range(0.42, 0.9),
				"color": palette[int(a[2])],
			})


func _build_swans() -> void:
	for spec in SWAN_SPECS:
		_swans.append({
			"pos": spec[0],
			"scale": float(spec[1]),
			"alpha": float(spec[2]),
			"phase": float(spec[3]),
			"drift": float(spec[4]),
			"speed": float(spec[5]),
		})


# ========== 3. 绘制入口 ==========

func _draw() -> void:
	var view := size
	if view.x <= 0.0 or view.y <= 0.0:
		view = DESIGN_SIZE
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(view.x / DESIGN_SIZE.x, view.y / DESIGN_SIZE.y))

	_draw_sky()
	_draw_stars()
	_draw_clouds(false)
	_draw_moon()
	_draw_clouds(true)
	_draw_far_ridges()
	_draw_lake()
	_draw_distant_shore()
	_draw_workshop()
	_draw_horizon_mist()
	_draw_water_reflections()
	_draw_ripples()
	_draw_swans()
	_draw_lanterns()
	_draw_pier()
	_draw_lamp_spirit()
	_draw_lumina()
	_draw_motes()
	_draw_veils()
	_draw_foreground()


# ========== 4. 通用绘制辅助 ==========
#
# 性能说明：本场景每帧要画上千个图元。Godot 4.8 在 GDScript 里调用 draw_circle /
# draw_polygon / draw_colored_polygon / draw_polyline / draw_arc 每次都要走多边形三角化，
# 单次成本约 40–170µs；而 draw_rect / draw_line / draw_primitive / draw_texture_rect
# 只要 0.2–1µs。因此这里统一用「顶点色四边形 draw_primitive」「draw_rect」「draw_line」
# 与预分片三角形来画渐变、柔光、椭圆和多边形：本机 960×540 实测每帧 _draw 约 4ms、
# 30fps 重绘时整场保持 60fps（优化前约 20ms / 50fps）。

## 顶点色四边形（a=左上, b=右上, c=右下, d=左下）；渐变暗幕 / 光柱 / 灯光池都用它。
func _grad_quad(a: Vector2, b: Vector2, c: Vector2, d: Vector2, ca: Color, cb: Color, cc: Color, cd: Color) -> void:
	draw_primitive(
		PackedVector2Array([a, b, c, d]),
		PackedColorArray([ca, cb, cc, cd]),
		PackedVector2Array()
	)


## 天空和湖水分色带绘制，保留夜色层次，避免出现平滑的矢量渐变。
func _draw_vertical_gradient(stops: Array, x0: float = 0.0, x1: float = DESIGN_SIZE.x) -> void:
	for i in range(stops.size() - 1):
		var y0: float = stops[i][0]
		var c0: Color = stops[i][1]
		var y1: float = stops[i + 1][0]
		var c1: Color = stops[i + 1][1]
		if y1 <= y0:
			continue
		for y in range(int(y0), int(y1), 8):
			var height := minf(8.0, y1 - y)
			var color := c0.lerp(c1, (y + height * 0.5 - y0) / (y1 - y0))
			draw_rect(Rect2(x0, y, x1 - x0, height), color)


## 柔光：把柔和径向衰减采样到 4×4–6×6 的顶点色网格上（16–36 个四边形）。
## 顶点色双线性插值天然平滑：没有同心圆环，也没有 draw_circle 的三角化开销。
## 亮度约定：中心累计不透明度 ≈ peak_alpha × 5.8，到 radius 处衰减为 0。
func _soft_glow(center: Vector2, radius: float, color: Color, peak_alpha: float, layers: int = 5) -> void:
	if radius <= 0.0 or peak_alpha <= 0.0:
		return
	var cells := 4
	if radius >= 60.0:
		cells = 6
	elif radius >= 24.0 or layers >= 5:
		cells = 5
	var step := radius * 2.0 / float(cells)
	var inv_r := 1.0 / radius
	var strength := peak_alpha * 5.8
	var cr := color.r
	var cg := color.g
	var cb := color.b
	var side := cells + 1
	var alphas := PackedFloat32Array()
	alphas.resize(side * side)
	for iy in side:
		var dy := -radius + float(iy) * step
		for ix in side:
			var dx := -radius + float(ix) * step
			var f := maxf(0.0, 1.0 - sqrt(dx * dx + dy * dy) * inv_r)
			alphas[iy * side + ix] = strength * f * f
	for iy in cells:
		var y0 := center.y - radius + float(iy) * step
		var y1 := y0 + step
		var row := iy * side
		for ix in cells:
			var x0 := center.x - radius + float(ix) * step
			var x1 := x0 + step
			var a00 := alphas[row + ix]
			var a10 := alphas[row + ix + 1]
			var a01 := alphas[row + side + ix]
			var a11 := alphas[row + side + ix + 1]
			if a00 + a10 + a01 + a11 <= 0.0004:
				continue
			draw_primitive(
				PackedVector2Array([Vector2(x0, y0), Vector2(x1, y0), Vector2(x1, y1), Vector2(x0, y1)]),
				PackedColorArray([
					Color(cr, cg, cb, a00), Color(cr, cg, cb, a10),
					Color(cr, cg, cb, a11), Color(cr, cg, cb, a01),
				]),
				PackedVector2Array()
			)


## 椭圆（三角扇近似；默认 14 段），用于薄云、薄雾、倒影与水面阴影。
func _draw_ellipse(center: Vector2, rx: float, ry: float, color: Color, segments: int = 14) -> void:
	if rx <= 0.0 or ry <= 0.0 or color.a <= 0.0:
		return
	var n := maxi(segments, 6)
	var col3 := PackedColorArray([color, color, color])
	var prev := center + Vector2(rx, 0.0)
	for i in range(1, n + 1):
		var ang := TAU * float(i) / float(n)
		var cur := center + Vector2(cos(ang) * rx, sin(ang) * ry)
		draw_primitive(PackedVector2Array([center, prev, cur]), col3, PackedVector2Array())
		prev = cur


## 折线（逐段 draw_line；避免 draw_polyline 的三角化开销，1px 线条视觉一致）。
func _polyline(points: PackedVector2Array, color: Color, width: float = 1.0) -> void:
	for i in range(points.size() - 1):
		draw_line(points[i], points[i + 1], color, width)


## 圆环（逐段 draw_line 近似；用于月晕环）。
func _draw_ring(center: Vector2, radius: float, color: Color, segments: int = 48) -> void:
	if color.a <= 0.0 or radius <= 0.0:
		return
	var prev := center + Vector2(radius, 0.0)
	for i in range(1, segments + 1):
		var ang := TAU * float(i) / float(segments)
		var cur := center + Vector2(cos(ang) * radius, sin(ang) * radius)
		draw_line(prev, cur, color, 1.0)
		prev = cur


## 任意简单多边形填充：先三角化一次，再逐三角形 draw_primitive（比 draw_colored_polygon 快一个数量级）。
func _fill_complex_polygon(points: PackedVector2Array, color: Color) -> void:
	if points.size() < 3 or color.a <= 0.0:
		return
	var indices := Geometry2D.triangulate_polygon(points)
	var col3 := PackedColorArray([color, color, color])
	var i := 0
	var count := indices.size()
	while i + 2 < count:
		draw_primitive(
			PackedVector2Array([points[indices[i]], points[indices[i + 1]], points[indices[i + 2]]]),
			col3, PackedVector2Array()
		)
		i += 3


## 像素风圆盘：逐行用整数矩形拼出圆（边缘保留阶梯像素感），用于月亮与圆窗。
func _fill_pixel_disc(c: Vector2, r: float, color: Color) -> void:
	if r <= 0.0:
		return
	for yy in range(int(floor(c.y - r)), int(ceil(c.y + r))):
		var dy := (float(yy) + 0.5) - c.y
		var sq := r * r - dy * dy
		if sq <= 0.0:
			continue
		var half := sqrt(sq)
		var x0 := int(roundf(c.x - half))
		var x1 := int(roundf(c.x + half))
		if x1 > x0:
			draw_rect(Rect2(x0, yy, x1 - x0, 1), color)


## 同上，但裁切到另一个圆内（用于月海、环形山、月面高光）。
func _fill_pixel_disc_clipped(c: Vector2, r: float, clip_c: Vector2, clip_r: float, color: Color) -> void:
	if r <= 0.0 or clip_r <= 0.0:
		return
	var y_start := int(floor(maxf(c.y - r, clip_c.y - clip_r)))
	var y_end := int(ceil(minf(c.y + r, clip_c.y + clip_r)))
	for yy in range(y_start, y_end):
		var dy := (float(yy) + 0.5) - c.y
		var sq := r * r - dy * dy
		if sq <= 0.0:
			continue
		var half := sqrt(sq)
		var x0 := int(roundf(c.x - half))
		var x1 := int(roundf(c.x + half))
		var dcy := (float(yy) + 0.5) - clip_c.y
		var csq := clip_r * clip_r - dcy * dcy
		if csq <= 0.0:
			continue
		var chalf := sqrt(csq)
		x0 = maxi(x0, int(roundf(clip_c.x - chalf)))
		x1 = mini(x1, int(roundf(clip_c.x + chalf)))
		if x1 > x0:
			draw_rect(Rect2(x0, yy, x1 - x0, 1), color)


## 由山脊折线闭合成填充多边形（底边 y = bottom）。
func _closed_ridge(ridge: Array, bottom: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for p in ridge:
		pts.append(p)
	pts.append(Vector2(DESIGN_SIZE.x, bottom))
	pts.append(Vector2(0.0, bottom))
	return pts


# ========== 5. 天空：渐变 / 星 / 月 / 云 ==========

func _draw_sky() -> void:
	_draw_vertical_gradient(SKY_STOPS)
	# 高空星云：极淡的蓝紫层次，让大面积夜空不显平板。
	_soft_glow(Vector2(352.0, 78.0), 150.0, Color("#4d68c4"), 0.030, 4)
	_soft_glow(Vector2(438.0, 56.0), 92.0, Color("#8ca4ff"), 0.036, 4)
	# 地平线：工坊一侧暖紫 / 暖橙，月亮一侧冷蓝。
	_soft_glow(Vector2(286.0, 160.0), 98.0, Color("#b36a8a"), 0.055, 5)
	_soft_glow(Vector2(282.0, 158.0), 48.0, Color("#ffb47a"), 0.055, 4)
	_soft_glow(Vector2(444.0, 160.0), 78.0, Color("#7c8fe0"), 0.060, 4)
	_soft_glow(Vector2(386.0, 152.0), 120.0, Color("#6b5fa8"), 0.032, 4)


func _draw_stars() -> void:
	var t := _time
	for dust in _star_dust:
		var a: float = dust.alpha * (0.65 + 0.35 * sin(t * dust.speed + dust.phase))
		draw_rect(Rect2(dust.pos.x, dust.pos.y, 1.0, 1.0), Color(0.76, 0.84, 1.0, a))
	for star in _stars:
		var twinkle: float = 0.62 + star.twinkle * sin(t * star.speed + star.phase)
		var a: float = clampf(star.alpha * twinkle, 0.0, 1.0)
		var c: Color = star.color
		if star.size > 1.0:
			# 2px 星点用像素十字光晕（不用昂贵的 draw_circle，也更像素风）。
			var ix: float = star.pos.x
			var iy: float = star.pos.y
			draw_rect(Rect2(ix - 1.0, iy - 1.0, 4.0, 4.0), Color(c.r, c.g, c.b, 0.08 * a))
			draw_rect(Rect2(ix - 2.0, iy + 1.0, 6.0, 1.0), Color(c.r, c.g, c.b, 0.16 * a))
			draw_rect(Rect2(ix + 1.0, iy - 2.0, 1.0, 6.0), Color(c.r, c.g, c.b, 0.16 * a))
		draw_rect(Rect2(star.pos.x, star.pos.y, star.size, star.size), Color(c.r, c.g, c.b, a))
	for cs in _cross_stars:
		_draw_cross_star(cs)
	_draw_shooting_star()


func _draw_cross_star(cs: Dictionary) -> void:
	var p: Vector2 = cs.pos
	var x := int(p.x)
	var y := int(p.y)
	var half: int = cs.half
	var col: Color = cs.color
	var tw := 0.70 + 0.30 * sin(_time * cs.speed + cs.phase)
	_soft_glow(Vector2(x + 0.5, y + 0.5), float(half) * 1.5 + 4.0, col, 0.032 * tw, 4)
	draw_rect(Rect2(x - half, y, half * 2 + 1, 1), Color(col.r, col.g, col.b, 0.82 * tw))
	draw_rect(Rect2(x, y - half, 1, half * 2 + 1), Color(col.r, col.g, col.b, 0.82 * tw))
	# 中心亮芯 + 斜向小芒。
	draw_rect(Rect2(x - 1, y, 3, 1), Color(1.0, 0.99, 0.93, 0.92 * tw))
	draw_rect(Rect2(x, y - 1, 1, 3), Color(1.0, 0.99, 0.93, 0.92 * tw))
	draw_rect(Rect2(x - 1, y - 1, 1, 1), Color(col.r, col.g, col.b, 0.36 * tw))
	draw_rect(Rect2(x + 1, y - 1, 1, 1), Color(col.r, col.g, col.b, 0.36 * tw))
	draw_rect(Rect2(x - 1, y + 1, 1, 1), Color(col.r, col.g, col.b, 0.36 * tw))
	draw_rect(Rect2(x + 1, y + 1, 1, 1), Color(col.r, col.g, col.b, 0.36 * tw))


## 偶发流星：每 12 秒划过一次，位置避让标题区（只在 x 280..332 的高空）。
func _draw_shooting_star() -> void:
	var cycle := fposmod(_time + 2.6, 12.0)
	if cycle > 0.85:
		return
	var u := cycle / 0.85
	var start := Vector2(280.0, 8.0)
	var finish := Vector2(334.0, 29.0)
	var head := start.lerp(finish, u)
	var tail := start.lerp(finish, maxf(u - 0.30, 0.0))
	var fade := sin(u * PI)
	for k in 5:
		var q0 := tail.lerp(head, float(k) / 5.0)
		var q1 := tail.lerp(head, float(k + 1) / 5.0)
		draw_line(q0, q1, Color(0.84, 0.90, 1.0, fade * (0.10 + 0.22 * float(k) / 5.0)), 1.0)
	draw_rect(Rect2(roundf(head.x) - 2.0, roundf(head.y) - 2.0, 5.0, 5.0), Color(1.0, 0.96, 0.82, 0.10 * fade))
	draw_rect(Rect2(roundf(head.x) - 1.0, roundf(head.y) - 1.0, 3.0, 3.0), Color(1.0, 0.96, 0.82, 0.28 * fade))
	draw_rect(Rect2(roundf(head.x), roundf(head.y), 2.0, 2.0), Color(1.0, 0.98, 0.90, 0.90 * fade))


func _draw_clouds(front: bool) -> void:
	for cl in _clouds:
		if bool(cl.front) != front:
			continue
		var off: float = sin(_time * cl.speed + cl.phase) * cl.drift
		var cx: float = cl.x + off
		var cy: float = cl.y
		var col := Color("#ffe9c9") if bool(cl.warm) else Color("#b8c2fa")
		var alpha: float = cl.alpha
		_draw_ellipse(Vector2(cx, cy), cl.w * 0.5, cl.h * 0.5, Color(col.r, col.g, col.b, alpha))
		_draw_ellipse(Vector2(cx + cl.w * 0.10, cy - cl.h * 0.22), cl.w * 0.34, cl.h * 0.42, Color(col.r, col.g, col.b, alpha * 0.9))
		_draw_ellipse(Vector2(cx - cl.w * 0.22, cy + cl.h * 0.12), cl.w * 0.30, cl.h * 0.32, Color(col.r, col.g, col.b, alpha * 0.75))


func _draw_moon() -> void:
	var t := _time
	var breathe := 0.86 + 0.14 * sin(t * 0.55)
	var c := MOON_CENTER
	# 多层柔光晕（呼吸）：冷蓝外圈 → 暖白内圈；层数多、步进小，不会出现同心圆环感。
	_soft_glow(c, 112.0, Color("#4964d2"), 0.058 * breathe, 6)
	_soft_glow(c, 58.0, Color("#ffe7b2"), 0.080 * breathe, 5)
	_soft_glow(c, 25.0, Color("#fff2cc"), 0.120 * breathe, 3)
	# 两道极淡的月晕环。
	_draw_ring(c, 29.0, Color(1.0, 0.94, 0.78, 0.052 * breathe), 56)
	_draw_ring(c, 37.0, Color(0.90, 0.86, 0.98, 0.022 * breathe), 64)
	# 月面：像素阶梯圆 + 月海阴影 + 高光 + 环形山。
	_fill_pixel_disc(c, MOON_RADIUS + 1.1, Color(1.0, 0.89, 0.64, 0.26))
	_fill_pixel_disc(c, MOON_RADIUS, C_MOON)
	_fill_pixel_disc_clipped(c + Vector2(2.6, 2.2), MOON_RADIUS - 0.8, c, MOON_RADIUS - 0.2, C_MOON_SHADE)
	_fill_pixel_disc_clipped(c + Vector2(-4.2, -4.8), 10.5, c, MOON_RADIUS - 0.8, C_MOON_CORE)
	# 环形山：偏左上的亮斑 + 偏右下的暗斑。
	_fill_pixel_disc_clipped(c + Vector2(-5.2, -2.6), 3.0, c, MOON_RADIUS - 1.0, Color(0.93, 0.86, 0.68, 0.92))
	_fill_pixel_disc_clipped(c + Vector2(3.8, 3.2), 4.0, c, MOON_RADIUS - 1.0, Color(0.92, 0.84, 0.65, 0.95))
	_fill_pixel_disc_clipped(c + Vector2(-1.6, 7.2), 2.2, c, MOON_RADIUS - 1.0, Color(0.93, 0.85, 0.67, 0.9))
	_fill_pixel_disc_clipped(c + Vector2(6.6, -5.0), 2.0, c, MOON_RADIUS - 1.0, Color(0.94, 0.87, 0.69, 0.9))
	_fill_pixel_disc_clipped(c + Vector2(-8.0, 4.2), 1.8, c, MOON_RADIUS - 1.0, Color(0.94, 0.87, 0.69, 0.9))
	_fill_pixel_disc_clipped(c + Vector2(0.2, -1.4), 1.3, c, MOON_RADIUS - 1.0, Color(0.95, 0.88, 0.71, 0.85))
	# 环形山受光边（右下缘的暗影线 / 左上缘的亮线）。
	_fill_pixel_disc_clipped(c + Vector2(2.6, 2.0), 5.0, c, MOON_RADIUS - 2.0, Color(1.0, 0.95, 0.82, 0.42))


# ========== 6. 远山 / 湖面 / 远岸 ==========

func _draw_far_ridges() -> void:
	_fill_complex_polygon(_closed_ridge(FAR_RIDGE, 166.0), Color("#1c2a55"))
	_fill_complex_polygon(_closed_ridge(MID_RIDGE, 166.0), Color("#111d40"))
	# 山脊上的月光与残雪亮点。
	for spot in RIDGE_GLINTS:
		draw_rect(Rect2(spot.x, spot.y, 2.0, 1.0), Color(0.66, 0.75, 0.98, 0.34))


func _draw_lake() -> void:
	_draw_vertical_gradient(LAKE_STOPS)
	# 湖面大范围明暗：月下冷亮、工坊下暖亮、左下自然偏暗。
	_soft_glow(Vector2(448.0, 172.0), 70.0, Color("#b9c8ff"), 0.055, 4)
	_soft_glow(Vector2(362.0, 212.0), 100.0, Color("#5574c8"), 0.030, 4)
	_soft_glow(Vector2(282.0, 176.0), 56.0, Color("#ffad5e"), 0.060, 4)
	# 左侧湖面自然压暗（与暗幕叠加，保证按钮/状态条底色足够深）。
	_grad_quad(
		Vector2(0.0, 161.0), Vector2(268.0, 161.0), Vector2(268.0, 270.0), Vector2(0.0, 270.0),
		Color(0.02, 0.04, 0.10, 0.15), Color(0.02, 0.04, 0.10, 0.0),
		Color(0.02, 0.04, 0.10, 0.0), Color(0.02, 0.04, 0.10, 0.24)
	)
	# 水天交界：一线冷光。
	draw_rect(Rect2(0.0, 162.0, 480.0, 1.0), Color(0.72, 0.78, 1.0, 0.15))
	draw_rect(Rect2(300.0, 162.0, 180.0, 1.0), Color(0.82, 0.86, 1.0, 0.22))


func _draw_distant_shore() -> void:
	# 远岸松林剪影：每棵松树用 3 个叠放的三角（draw_primitive）+ 树干矩形，
	# 比 15 顶点凹多边形快约 40 倍；工坊两侧的树稍矮，留出屋顶/烟囱/塔尖轮廓。
	for tree in _trees:
		var x: float = tree.x
		var base: float = tree.base
		var h: float = tree.h
		var w: float = tree.w
		var shade: float = tree.shade
		var tree_col := Color("#09122a").lerp(Color("#0c1732"), shade)
		var col3 := PackedColorArray([tree_col, tree_col, tree_col])
		# 上 / 中 / 下三层树冠，彼此重叠。
		draw_primitive(PackedVector2Array([
			Vector2(x, base - h), Vector2(x - w * 0.30, base - h * 0.42), Vector2(x + w * 0.30, base - h * 0.42),
		]), col3, PackedVector2Array())
		draw_primitive(PackedVector2Array([
			Vector2(x, base - h * 0.74), Vector2(x - w * 0.43, base - h * 0.20), Vector2(x + w * 0.43, base - h * 0.20),
		]), col3, PackedVector2Array())
		draw_primitive(PackedVector2Array([
			Vector2(x, base - h * 0.44), Vector2(x - w * 0.54, base - h * 0.02), Vector2(x + w * 0.54, base - h * 0.02),
		]), col3, PackedVector2Array())
		draw_rect(Rect2(x - 0.7, base - h * 0.16, 1.4, h * 0.16 + 1.0), Color("#070e22"))
		# 朝向月亮的树梢受光（右侧）。
		if x > 330.0:
			draw_line(Vector2(x, base - h), Vector2(x + w * 0.30, base - h * 0.42), Color(0.38, 0.49, 0.80, 0.42), 1.0)
	# 岸线暗带。
	draw_rect(Rect2(0.0, 161.0, 480.0, 4.0), Color("#081027"))
	draw_rect(Rect2(330.0, 161.0, 150.0, 1.0), Color(0.48, 0.58, 0.90, 0.36))
	draw_rect(Rect2(256.0, 161.0, 74.0, 1.0), Color(0.48, 0.58, 0.90, 0.20))


func _draw_horizon_mist() -> void:
	var t := _time
	for m in _mists:
		var ox: float = sin(t * m.speed + m.phase) * m.drift
		_draw_ellipse(Vector2(m.x + ox, m.y), m.rx, m.ry, Color(0.66, 0.72, 0.96, m.alpha))
		_draw_ellipse(Vector2(m.x + ox * 0.6 + 26.0, m.y + 1.4), m.rx * 0.62, m.ry * 0.7, Color(0.72, 0.76, 0.98, m.alpha * 0.8))


# ========== 7. 远岸灯灵工坊 ==========

func _draw_workshop() -> void:
	var t := _time
	# 暖雾：大范围柔光在剪影之下，让工坊像远岸的一盏灯。
	_soft_glow(Vector2(284.0, 152.0), 64.0, Color("#ff9d5c"), 0.042, 5)
	_soft_glow(Vector2(287.0, 151.0), 32.0, Color("#ffc27a"), 0.070, 4)

	# 岸台。
	draw_rect(Rect2(244.0, 160.5, 82.0, 3.0), Color("#09122a"))
	draw_rect(Rect2(244.0, 160.5, 82.0, 1.0), Color(0.34, 0.42, 0.68, 0.36))

	# ---- 主屋墙体与木筋 ----
	draw_rect(Rect2(262.0, 143.0, 38.0, 20.0), Color("#16223f"))
	draw_rect(Rect2(262.0, 143.0, 8.0, 20.0), Color("#0e1733"))
	draw_rect(Rect2(262.0, 150.5, 38.0, 1.0), Color("#0a1228"))
	draw_rect(Rect2(271.0, 147.0, 1.0, 16.0), Color("#0a1228"))
	draw_rect(Rect2(288.5, 147.0, 1.0, 16.0), Color("#0a1228"))
	# 烟囱（先画，屋顶会盖住底端）。
	draw_rect(Rect2(288.5, 122.5, 6.0, 19.0), Color("#0e1734"))
	draw_rect(Rect2(287.5, 120.5, 8.0, 3.0), Color("#1b294e"))
	draw_rect(Rect2(287.5, 120.5, 8.0, 1.0), Color("#5b70a7"))
	# 烟：4 缕缓慢上浮的像素烟团。
	for i in 4:
		var life := fposmod(t * 0.13 + float(i) * 0.25, 1.0)
		var smoke_x := 292.0 + life * 5.0 + sin(t * 0.5 + float(i) * 1.6) * 1.8
		var smoke_y := 119.0 - life * 16.0
		var smoke_a := sin(life * PI) * 0.15
		var puff := 2.0 + life * 3.0
		var puff_col := Color(0.70, 0.75, 0.93, smoke_a)
		draw_rect(Rect2(roundf(smoke_x - puff * 0.5), roundf(smoke_y - puff * 0.5), roundf(puff), roundf(puff)), puff_col)
		draw_rect(
			Rect2(roundf(smoke_x - puff * 0.2) + 1.0, roundf(smoke_y - puff * 0.8), roundf(puff * 0.7), roundf(puff * 0.7)),
			Color(0.70, 0.75, 0.93, smoke_a * 0.8)
		)
	# 主屋尖顶（略歪的童话屋顶）。
	_fill_complex_polygon(PackedVector2Array([
		Vector2(254.0, 146.5), Vector2(277.0, 127.5), Vector2(281.0, 127.5), Vector2(307.0, 146.5),
		Vector2(303.0, 149.5), Vector2(257.5, 149.5),
	]), Color("#0a1229"))
	_polyline(PackedVector2Array([Vector2(280.0, 127.5), Vector2(306.0, 145.5)]), Color(0.52, 0.62, 0.92, 0.60), 1.0)
	_polyline(PackedVector2Array([Vector2(276.0, 127.5), Vector2(273.5, 130.0)]), Color(0.42, 0.50, 0.76, 0.40), 1.0)
	for i in 4:
		draw_rect(Rect2(270.0 + float(i) * 7.0, 138.5 + float(i % 2) * 2.0, 4.0, 1.0), Color(0.17, 0.23, 0.42, 0.70))

	# ---- 侧塔 ----
	draw_rect(Rect2(301.0, 134.0, 13.0, 29.0), Color("#131d3d"))
	draw_rect(Rect2(301.0, 134.0, 3.0, 29.0), Color("#0d1530"))
	_fill_complex_polygon(PackedVector2Array([
		Vector2(297.0, 135.5), Vector2(307.5, 119.5), Vector2(318.0, 135.5),
		Vector2(314.0, 137.5), Vector2(301.0, 137.5),
	]), Color("#0a1229"))
	_polyline(PackedVector2Array([Vector2(307.5, 119.5), Vector2(317.0, 134.8)]), Color(0.52, 0.62, 0.92, 0.55), 1.0)

	# ---- 塔尖星灯（会闪）----
	var star_tw := 0.72 + 0.28 * sin(t * 1.4 + 0.7)
	_soft_glow(Vector2(307.5, 114.5), 11.0, Color("#ffe7a8"), 0.16 * star_tw, 4)
	draw_rect(Rect2(307.0, 110.5, 1.0, 9.0), Color(1.0, 0.92, 0.68, 0.85 * star_tw))
	draw_rect(Rect2(303.0, 114.5, 9.0, 1.0), Color(1.0, 0.92, 0.68, 0.85 * star_tw))
	draw_rect(Rect2(306.5, 114.0, 2.0, 2.0), Color(1.0, 0.98, 0.86, star_tw))

	# ---- 窗灯（先光晕，后窗框/窗玻璃）----
	# 主窗：圆窗。
	_soft_glow(Vector2(281.0, 153.5), 17.0, Color("#ffc06c"), 0.085, 4)
	_fill_pixel_disc(Vector2(281.0, 153.5), 5.2, Color("#241f36"))
	_fill_pixel_disc(Vector2(281.0, 153.5), 4.2, Color("#ffdd96"))
	_fill_pixel_disc(Vector2(280.5, 153.0), 2.4, Color("#fff0bd"))
	draw_rect(Rect2(280.5, 149.5, 1.0, 8.5), Color("#3a2b38"))
	draw_rect(Rect2(277.0, 153.0, 8.5, 1.0), Color("#3a2b38"))
	# 右侧小方窗。
	_soft_glow(Vector2(294.0, 153.0), 10.0, Color("#ffb25c"), 0.075, 3)
	draw_rect(Rect2(291.0, 150.5, 6.0, 6.0), Color("#241f36"))
	draw_rect(Rect2(292.0, 151.5, 4.0, 4.0), Color("#ffc97c"))
	draw_rect(Rect2(293.5, 151.5, 1.0, 4.0), Color("#52362f"))
	draw_rect(Rect2(292.0, 153.0, 4.0, 1.0), Color("#52362f"))
	# 塔上的小窗。
	_soft_glow(Vector2(307.0, 145.5), 9.0, Color("#ffcf7a"), 0.080, 3)
	draw_rect(Rect2(304.5, 142.5, 5.0, 6.0), Color("#241f36"))
	draw_rect(Rect2(305.5, 143.5, 3.0, 4.0), Color("#ffe3a2"))
	# 半开的门（门缝里漏出暖光）。
	_soft_glow(Vector2(267.5, 157.0), 10.0, Color("#ffbd68"), 0.080, 3)
	draw_rect(Rect2(264.5, 151.5, 6.0, 11.5), Color("#3a2a26"))
	draw_rect(Rect2(265.5, 152.5, 4.0, 10.5), Color("#ffc97c"))
	draw_rect(Rect2(265.5, 152.5, 4.0, 1.0), Color("#ffe6a8"))
	draw_rect(Rect2(265.5, 156.5, 1.0, 6.5), Color("#e5a35a"))

	# ---- 檐下星灯串（左端小灯柱 → 屋檐）----
	draw_rect(Rect2(246.0, 147.0, 2.0, 16.0), Color("#0c1530"))
	draw_rect(Rect2(246.0, 147.0, 1.0, 16.0), Color("#33456e"))
	_polyline(PackedVector2Array([
		Vector2(247.5, 148.0), Vector2(251.0, 150.5), Vector2(255.0, 150.0), Vector2(258.0, 147.0),
	]), Color(0.42, 0.43, 0.58, 0.70), 1.0)
	var lamp_spots := [Vector2(250.5, 152.0), Vector2(254.0, 153.5), Vector2(257.5, 151.5)]
	for i in lamp_spots.size():
		var lp: Vector2 = lamp_spots[i]
		var tw := 0.75 + 0.25 * sin(t * 1.5 + float(i) * 1.3)
		_soft_glow(lp, 8.0, Color("#ffc877"), 0.12 * tw, 3)
		draw_rect(Rect2(lp.x - 1.0, lp.y - 0.5, 2.0, 2.0), Color("#ffe6a8"))
		draw_rect(Rect2(lp.x - 0.5, lp.y + 1.5, 1.0, 2.0), Color("#c67b4a"))

	# ---- 右岸小灯柱 ----
	draw_rect(Rect2(319.0, 149.0, 2.0, 14.0), Color("#0c1530"))
	draw_rect(Rect2(319.0, 149.0, 1.0, 14.0), Color("#33456e"))
	var post_tw := 0.75 + 0.25 * sin(t * 1.3 + 2.2)
	_soft_glow(Vector2(320.0, 147.0), 11.0, Color("#ffc877"), 0.14 * post_tw, 3)
	draw_rect(Rect2(318.0, 145.0, 4.0, 4.0), Color("#ffe3a0"))
	draw_rect(Rect2(319.0, 143.5, 2.0, 2.0), Color("#2c2a44"))
	draw_rect(Rect2(317.5, 148.8, 5.0, 1.0), Color("#2c2a44"))


# ========== 8. 湖面倒影 / 波纹 / 天鹅 / 河灯 ==========

func _draw_water_reflections() -> void:
	var t := _time
	# ---- 月光倒影柱 ----
	_soft_glow(Vector2(447.0, 176.0), 46.0, Color("#fff0c4"), 0.075, 5)
	_grad_quad(
		Vector2(428.0, 163.0), Vector2(470.0, 163.0), Vector2(482.0, 270.0), Vector2(414.0, 270.0),
		Color(0.72, 0.81, 1.0, 0.13), Color(0.72, 0.81, 1.0, 0.13),
		Color(0.72, 0.81, 1.0, 0.0), Color(0.72, 0.81, 1.0, 0.0)
	)
	for bar in _moon_bars:
		var depth: float = clampf((bar.y - 164.0) / 106.0, 0.0, 1.0)
		var cx: float = lerpf(449.0, 438.0, depth) + bar.offset + sin(t * bar.speed + bar.phase) * 2.4
		var w: float = bar.width * (0.72 + 0.28 * sin(t * bar.speed * 0.8 + bar.phase * 1.7))
		var a: float = bar.alpha * (0.55 + 0.45 * sin(t * bar.speed * 1.4 + bar.phase * 2.1))
		var col := Color("#fff0c4").lerp(Color("#ffe1a1"), bar.tone)
		col.a = clampf(a, 0.04, 0.72)
		draw_rect(Rect2(roundf(cx - w * 0.5), bar.y, maxf(2.0, roundf(w)), bar.height), col)
	for sp in _moon_sparkles:
		var sx: float = 449.0 - (sp.y - 166.0) * 0.10 + sp.x
		var sa: float = 0.34 + 0.56 * (0.5 + 0.5 * sin(t * sp.speed + sp.phase))
		draw_rect(Rect2(roundf(sx), sp.y, 1.0, 1.0), Color(1.0, 0.96, 0.82, sa))

	# ---- 工坊暖灯倒影 ----
	_soft_glow(Vector2(283.0, 174.0), 40.0, Color("#ffb25e"), 0.075, 5)
	for bar in _warm_bars:
		var bx: float = bar.x + sin(t * bar.speed * 0.7 + bar.phase) * 1.8
		var ba: float = clampf(bar.alpha * (0.55 + 0.45 * sin(t * bar.speed + bar.phase)), 0.03, 0.6)
		draw_rect(Rect2(roundf(bx - bar.len * 0.5), bar.y, bar.len, 1.0), Color(1.0, 0.76, 0.42, ba))


func _draw_ripples() -> void:
	var t := _time
	for r in _ripples:
		var sway: float = sin(t * r.speed + r.phase) * r.sway
		var pulse: float = 0.60 + 0.40 * sin(t * r.speed * 1.6 + r.phase * 1.9)
		var col: Color = r.color
		col.a = clampf(r.alpha * pulse, 0.0, 1.0)
		draw_rect(Rect2(roundf(r.x + sway - r.len * 0.5), r.y, r.len, r.height), col)


func _draw_swans() -> void:
	if _swan == null:
		return
	var t := _time
	for sw in _swans:
		var x: float = sw.pos.x + sin(t * sw.speed + sw.phase) * sw.drift
		var y: float = sw.pos.y + sin(t * 0.85 + sw.phase * 1.7) * 0.7
		var s: float = sw.scale
		var w := 32.0 * s
		var contact_y := y + 26.0 * s
		# 水面接触阴影 + 身后尾波。
		_draw_ellipse(Vector2(x + w * 0.47, contact_y + 1.0), w * 0.46, 2.4 * s, Color(0.02, 0.04, 0.09, 0.42))
		for k in 3:
			var rl := w * (0.34 - float(k) * 0.08)
			var rx := roundf(x + w * 0.10 - float(k) * 5.0 * s + sin(t * 1.5 + sw.phase + float(k) * 1.2) * 2.0)
			var wake_col := Color(0.78, 0.86, 1.0, 0.22 - float(k) * 0.05)
			draw_rect(Rect2(rx, roundf(contact_y + 1.0 + float(k) * 1.6), maxf(2.0, roundf(rl)), 1.0), wake_col)
		draw_texture_rect(_swan, Rect2(x, y, w, w), false, Color(0.88, 0.93, 1.0, sw.alpha))


func _draw_lanterns() -> void:
	for lantern in _lanterns:
		_draw_river_lantern(lantern)


func _draw_river_lantern(lantern: Dictionary) -> void:
	var t := _time
	var sc: float = lantern.scale
	var ph: float = lantern.phase
	var bob: float = sin(t * lantern.bob_speed + ph) * lantern.bob_amp
	var sway: float = sin(t * lantern.drift_speed + ph * 0.8) * lantern.drift
	var p := Vector2(lantern.base.x + sway, lantern.base.y + bob)
	var hue: int = lantern.hue
	var warm := C_GOLD if hue == 0 else (C_GOLD_DEEP if hue == 1 else C_GOLD_PALE)
	var glow_col := Color("#ffb75e") if hue != 2 else Color("#ffd07e")

	# 1) 水面上的扁圆暖光。
	_soft_glow(Vector2(p.x, p.y + 3.0), 22.0 * sc, glow_col, 0.050, 4)
	# 2) 倒影碎光条（逐条错开、呼吸）。
	for j in 5:
		var k := float(j)
		var ry := roundf(p.y + 3.2 * sc + k * 2.2 * sc + sin(t * 1.6 + ph + k * 1.1) * 0.5)
		var rw := maxf(2.0, roundf((6.5 + k * 2.6 + sin(t * 1.1 + ph + k * 1.7) * 1.8) * sc))
		var rx := roundf(p.x - rw * 0.5 + sin(t * 0.9 + ph * 1.3 + k * 0.8) * 1.8 * sc)
		var ra := (0.38 - k * 0.062) * (0.72 + 0.28 * sin(t * 2.0 + ph + k * 1.4))
		draw_rect(Rect2(rx, ry, rw, 1.0), Color(warm.r, warm.g, warm.b, maxf(ra, 0.03)))
	# 3) 灯体光晕（呼吸）。
	var breathe := 0.86 + 0.14 * sin(t * 0.85 + ph * 1.7)
	_soft_glow(p + Vector2(0.0, -1.5), 25.0 * sc, glow_col, 0.060 * breathe, 5)
	# 4) 莲灯灯体：由下至上由橙到亮。
	draw_rect(Rect2(roundf(p.x - 5.5 * sc), roundf(p.y + 2.0 * sc), roundf(11.0 * sc), maxf(1.0, roundf(1.6 * sc))), Color(0.15, 0.12, 0.22, 0.92))
	draw_rect(Rect2(roundf(p.x - 6.0 * sc), roundf(p.y + 2.7 * sc), roundf(12.0 * sc), 1.0), Color("#3b2c43"))
	draw_rect(Rect2(roundf(p.x - 4.5 * sc), roundf(p.y + 1.0 * sc), roundf(9.0 * sc), maxf(1.0, roundf(1.4 * sc))), warm.darkened(0.18))
	draw_rect(Rect2(roundf(p.x - 3.5 * sc), roundf(p.y), roundf(7.0 * sc), maxf(1.0, roundf(1.5 * sc))), warm)
	draw_rect(Rect2(roundf(p.x - 2.5 * sc), roundf(p.y - 1.0 * sc), roundf(5.0 * sc), maxf(1.0, roundf(1.5 * sc))), warm.lightened(0.12))
	draw_rect(Rect2(roundf(p.x - 1.5 * sc), roundf(p.y - 2.0 * sc), roundf(3.0 * sc), maxf(1.0, roundf(1.5 * sc))), Color("#ffe7a6"))
	draw_rect(Rect2(roundf(p.x - 1.0 * sc), roundf(p.y - 3.2 * sc), maxf(1.0, roundf(2.0 * sc)), maxf(1.0, roundf(1.5 * sc))), Color("#fff7df"))
	# 两侧翘起的莲瓣尖。
	draw_rect(Rect2(roundf(p.x - 5.2 * sc), roundf(p.y + 0.2 * sc), maxf(1.0, roundf(1.3 * sc)), maxf(1.0, roundf(1.8 * sc))), warm.lightened(0.10))
	draw_rect(Rect2(roundf(p.x + 3.9 * sc), roundf(p.y + 0.2 * sc), maxf(1.0, roundf(1.3 * sc)), maxf(1.0, roundf(1.8 * sc))), warm.lightened(0.10))
	# 水面一圈暗痕，把灯托住。
	draw_rect(Rect2(roundf(p.x - 8.0 * sc), roundf(p.y + 3.8 * sc), roundf(16.0 * sc), 1.0), Color(0.02, 0.04, 0.10, 0.45))
	# 5) 灯旁跃动的火星。
	for k in 2:
		var spark_t := 0.5 + 0.5 * sin(t * 1.9 + ph * 2.3 + float(k) * 2.1)
		var spx := p.x + (7.0 + float(k) * 2.6 + 2.0 * sin(t * 0.4 + ph + float(k))) * sc
		var spy := p.y - (9.5 + float(k) * 3.0 + 2.5 * sin(t * 0.6 + ph * 1.2 + float(k) * 1.7)) * sc
		var sca := Color(1.0, 0.90, 0.66, 0.25 + 0.55 * spark_t)
		_soft_glow(Vector2(spx, spy), 3.6 * sc + 1.2, Color("#ffdc90"), 0.028 * spark_t, 2)
		draw_rect(Rect2(roundf(spx), roundf(spy), 1.0, 1.0), sca)
	# 6) 主灯的小十字星芒（仅前景两盏大灯）。
	if sc >= 1.15:
		var gl := 0.55 + 0.45 * sin(t * 1.25 + ph)
		draw_rect(Rect2(roundf(p.x - 7.0), roundf(p.y - 6.0), 15.0, 1.0), Color(1.0, 0.94, 0.76, 0.26 * gl))
		draw_rect(Rect2(roundf(p.x), roundf(p.y - 13.0), 1.0, 15.0), Color(1.0, 0.94, 0.76, 0.26 * gl))


# ========== 9. 木栈道与栈道灯 ==========

func _pier_edge_y(x: float) -> float:
	if x <= 316.0:
		return 269.0
	if x >= 480.0:
		return 253.0
	var xs := [316.0, 350.0, 394.0, 440.0, 480.0]
	var ys := [269.0, 264.5, 260.5, 256.5, 253.0]
	for i in range(xs.size() - 1):
		if x <= xs[i + 1]:
			var u: float = (x - xs[i]) / (xs[i + 1] - xs[i])
			return lerpf(ys[i], ys[i + 1], u)
	return 253.0


func _draw_pier() -> void:
	var t := _time
	# 木栈道：自右下角斜向伸入湖面，露米娜站在栈道靠岸一侧。
	var edge := PackedVector2Array([
		Vector2(316.0, 269.0), Vector2(350.0, 264.5), Vector2(394.0, 260.5), Vector2(440.0, 256.5), Vector2(480.0, 253.0),
	])
	# 栈道在水面上的接触阴影（贴着远缘上方一点）。
	_polyline(PackedVector2Array([
		Vector2(330.0, 267.2), Vector2(350.0, 262.8), Vector2(394.0, 258.8), Vector2(440.0, 254.8), Vector2(480.0, 251.2),
	]), Color(0.01, 0.02, 0.05, 0.55), 2.0)
	_fill_complex_polygon(PackedVector2Array([
		Vector2(316.0, 269.0), Vector2(350.0, 264.5), Vector2(394.0, 260.5), Vector2(440.0, 256.5),
		Vector2(480.0, 253.0), Vector2(480.0, 270.0), Vector2(316.0, 270.0),
	]), Color("#152242"))
	# 近处压暗。
	_fill_complex_polygon(PackedVector2Array([
		Vector2(316.0, 270.0), Vector2(480.0, 270.0), Vector2(480.0, 264.5), Vector2(410.0, 266.0), Vector2(340.0, 270.0),
	]), Color(0.02, 0.035, 0.08, 0.35))
	# 远缘月光亮边 + 靠灯一侧的暖边。
	_polyline(edge, Color(0.62, 0.70, 0.96, 0.72), 1.0)
	_polyline(PackedVector2Array([Vector2(438.0, 256.8), Vector2(480.0, 253.2)]), Color(1.0, 0.84, 0.60, 0.62), 1.0)
	_polyline(PackedVector2Array([Vector2(394.0, 261.6), Vector2(440.0, 257.6), Vector2(480.0, 254.2)]), Color(0.80, 0.74, 0.80, 0.26), 1.0)
	# 木板分缝与木纹。
	var seam_xs := [340.0, 364.0, 390.0, 418.0, 448.0, 472.0]
	for sx in seam_xs:
		var ty: float = _pier_edge_y(sx)
		draw_line(Vector2(sx + 7.0, ty + 1.0), Vector2(sx - 1.0, 270.0), Color(0.02, 0.035, 0.08, 0.82), 1.0)
		draw_line(Vector2(sx + 8.5, ty + 1.0), Vector2(sx + 1.0, 270.0), Color(0.38, 0.44, 0.70, 0.26), 1.0)
	for i in 8:
		var gx := 346.0 + float(i) * 16.0
		var gy: float = _pier_edge_y(gx) + 3.5 + float(i % 3) * 2.4
		draw_rect(Rect2(gx, gy, 7.0 + float(i % 2) * 5.0, 1.0), Color(0.34, 0.40, 0.66, 0.36))
	# 水线反光：贴着栈道远缘的几点冷光。
	for i in 5:
		var wx := 370.0 + float(i) * 21.0
		draw_rect(Rect2(wx, roundf(_pier_edge_y(wx) - 1.0), 3.0 + float(i % 2) * 2.0, 1.0), Color(0.80, 0.86, 1.0, 0.30))
	# 系船柱（左端）。
	var post_x := 338.0
	draw_rect(Rect2(post_x - 2.5, 246.0, 5.0, 23.0), Color("#0a1228"))
	draw_rect(Rect2(post_x - 2.0, 246.0, 1.5, 23.0), Color("#3d4a78"))
	draw_rect(Rect2(post_x - 3.5, 244.5, 7.0, 2.5), Color("#131e3f"))
	draw_rect(Rect2(post_x - 3.5, 244.5, 7.0, 1.0), Color("#7883b5"))
	# 缆绳：从柱子向右侧垂下的一小段。
	for i in 10:
		var u := float(i) / 9.0
		var px := post_x + 3.0 + u * 23.0
		var py := 250.5 + sin(u * PI) * 3.2 + u * 2.4
		draw_rect(Rect2(roundf(px), roundf(py), 2.0, 1.0), Color(0.46, 0.43, 0.58, 0.68))

	# ---- 栈道灯（落地的小纸灯 + 洒在木板上的暖光）----
	var lx := 466.0
	var tw := 0.84 + 0.16 * sin(t * 1.1 + 0.4)
	_soft_glow(Vector2(lx, 249.0), 32.0, Color("#ffc06a"), 0.070 * tw, 4)
	_draw_ellipse(Vector2(lx - 10.0, 262.0), 32.0, 5.5, Color(1.0, 0.72, 0.40, 0.10 * tw))
	_draw_ellipse(Vector2(lx - 7.0, 259.0), 18.0, 3.6, Color(1.0, 0.78, 0.46, 0.12 * tw))
	# 暖光漫在栈道木板上（自灯下向左侧渐隐的暖色带）。
	_grad_quad(
		Vector2(436.0, 258.0), Vector2(480.0, 254.2), Vector2(480.0, 270.0), Vector2(424.0, 270.0),
		Color(1.0, 0.76, 0.42, 0.0), Color(1.0, 0.80, 0.48, 0.14 * tw),
		Color(1.0, 0.74, 0.42, 0.24 * tw), Color(1.0, 0.76, 0.42, 0.0)
	)
	draw_rect(Rect2(lx - 5.0, 255.0, 10.0, 2.0), Color("#3a2b3e"))
	draw_rect(Rect2(lx - 6.0, 257.0, 12.0, 1.5), Color("#221e33"))
	draw_rect(Rect2(lx - 3.5, 248.5, 7.0, 6.5), Color("#ffd486"))
	draw_rect(Rect2(lx - 2.2, 249.5, 4.4, 4.4), Color("#fff4d0"))
	draw_rect(Rect2(lx - 4.0, 247.0, 8.0, 2.0), Color("#1a1a2e"))
	draw_rect(Rect2(lx - 4.0, 247.0, 8.0, 1.0), Color("#59608f"))
	draw_rect(Rect2(lx - 0.5, 244.5, 1.0, 3.0), Color("#2b2a46"))
	# 灯前的一小片暖色水面反光（栈道左缘）。
	for j in 3:
		var wlen := 9.0 + float(j) * 4.0
		var wa := 0.15 - float(j) * 0.035
		draw_rect(Rect2(roundf(445.0 - float(j) * 3.0), 240.0 + float(j) * 3.4, wlen, 1.0), Color(1.0, 0.76, 0.44, wa * tw))


# ========== 10. 灯灵与露米娜 ==========

func _draw_lamp_spirit() -> void:
	if _lamp_spirit == null:
		return
	var t := _time
	var cx := 305.0 + sin(t * 0.55 + 0.8) * 2.4
	var cy := 171.0 + sin(t * 0.9 + 0.3) * 2.6
	var breathe := 0.82 + 0.18 * sin(t * 0.8 + 0.6)
	_soft_glow(Vector2(cx, cy + 1.0), 27.0, Color("#8fdcff"), 0.050 * breathe, 5)
	_soft_glow(Vector2(cx, cy + 1.0), 15.0, Color("#9fe4ff"), 0.016 * breathe, 3)
	draw_texture_rect(_lamp_spirit, Rect2(roundf(cx - 24.0), roundf(cy - 24.0), 48.0, 48.0), false, Color(0.96, 0.99, 1.0, 0.96))
	# 环绕灯灵的三颗小光点。
	for i in 3:
		var ang := t * (0.5 + float(i) * 0.13) + float(i) * 2.1
		var rx := 17.0 + float(i) * 4.0
		var ry := 12.0 + float(i) * 3.0
		var px := cx + cos(ang) * rx
		var py := cy - 4.0 + sin(ang) * ry
		var a := 0.35 + 0.45 * (0.5 + 0.5 * sin(t * 1.8 + float(i) * 1.7))
		_soft_glow(Vector2(px, py), 4.5, Color("#a9e8ff"), 0.038 * a, 2)
		draw_rect(Rect2(roundf(px), roundf(py), 1.0, 1.0), Color(0.90, 0.98, 1.0, a))


func _draw_lumina() -> void:
	var t := _time
	# 1) 人物背后的柔光：把深紫描边从夜色里托出来（袖口、裙摆、帽檐都不糊）。
	_soft_glow(Vector2(386.0, 136.0), 104.0, Color("#7f95ee"), 0.030, 5)
	_soft_glow(Vector2(392.0, 104.0), 66.0, Color("#ffe8b4"), 0.035, 5)
	# 2) 脚下投影（落在栈道木板上）。
	_draw_ellipse(Vector2(389.0, 267.5), 31.0, 4.0, Color(0.01, 0.02, 0.05, 0.50))
	_draw_ellipse(Vector2(389.0, 268.2), 17.0, 2.2, Color(0.01, 0.02, 0.05, 0.45))
	# 3) 单次最近邻采样，避免多层偏移描边造成重影。
	if _portrait != null:
		draw_texture_rect(_portrait, PORTRAIT_RECT, false)
	else:
		# 空纹理安全降级：只保留一团星尘柔光，不画生硬占位块，不崩溃。
		_soft_glow(Vector2(386.0, 152.0), 74.0, Color("#8ea4ee"), 0.075, 4)
		_soft_glow(Vector2(388.0, 112.0), 36.0, Color("#ffe8b4"), 0.060, 3)
	# 4) 人物四周的星屑（暖金为主，呼应河灯）。
	var sparkle_palette := [C_STAR_WARM, C_GOLD, C_STAR_BLUE]
	for sp in LUMINA_SPARKLES:
		var p: Vector2 = sp[0]
		var a := 0.30 + 0.55 * (0.5 + 0.5 * sin(t * 1.35 + float(sp[1])))
		var col: Color = sparkle_palette[int(sp[2])]
		_soft_glow(p + Vector2(0.5, 0.5), 5.5, col, 0.024 * a, 2)
		draw_rect(Rect2(roundf(p.x), roundf(p.y), 1.0, 1.0), Color(col.r, col.g, col.b, a))
		if a > 0.62:
			draw_rect(Rect2(roundf(p.x) - 1.0, roundf(p.y), 3.0, 1.0), Color(col.r, col.g, col.b, a * 0.55))
			draw_rect(Rect2(roundf(p.x), roundf(p.y) - 1.0, 1.0, 3.0), Color(col.r, col.g, col.b, a * 0.55))


# ========== 11. 流萤 / 暗幕 / 前景 ==========

func _draw_motes() -> void:
	var t := _time
	for m in _motes:
		var x: float = m.pos.x + sin(t * m.speed + m.phase) * m.rx + sin(t * m.speed * 2.3 + m.phase * 1.4) * 2.0
		var y: float = m.pos.y + cos(t * m.speed * 0.8 + m.phase * 0.6) * m.ry
		var a: float = m.alpha * (0.30 + 0.70 * (0.5 + 0.5 * sin(t * (0.7 + m.speed) + m.phase * 2.4)))
		var c: Color = m.color
		# 像素流萤：3×3 柔光底 + 1×1 亮芯，亮起时加十字星芒（比 draw_circle 便宜得多，也更像素风）。
		var mxi := roundf(x)
		var myi := roundf(y)
		draw_rect(Rect2(mxi - 1.0, myi - 1.0, 3.0, 3.0), Color(c.r, c.g, c.b, a * 0.20))
		draw_rect(Rect2(mxi - 2.0, myi - 2.0, 5.0, 5.0), Color(c.r, c.g, c.b, a * 0.055))
		draw_rect(Rect2(mxi, myi, 1.0, 1.0), Color(minf(c.r + 0.08, 1.0), minf(c.g + 0.08, 1.0), minf(c.b + 0.05, 1.0), a))
		if a > 0.55:
			draw_rect(Rect2(mxi - 2.0, myi, 5.0, 1.0), Color(c.r, c.g, c.b, a * 0.26))
			draw_rect(Rect2(mxi, myi - 2.0, 1.0, 5.0), Color(c.r, c.g, c.b, a * 0.26))


func _draw_veils() -> void:
	# 1) 左侧暗幕：顺着 UI 区从 0.63 平滑收束到 0（x 305 之后完全透明，把舞台留给右侧）。
	var left_stops := [
		[0.0, 0.63], [110.0, 0.57], [175.0, 0.47], [220.0, 0.36], [255.0, 0.20], [282.0, 0.07], [305.0, 0.0],
	]
	for i in range(left_stops.size() - 1):
		var xa: float = left_stops[i][0]
		var xb: float = left_stops[i + 1][0]
		var ca := Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, left_stops[i][1])
		var cb := Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, left_stops[i + 1][1])
		_grad_quad(
			Vector2(xa, 0.0), Vector2(xb, 0.0), Vector2(xb, DESIGN_SIZE.y), Vector2(xa, DESIGN_SIZE.y),
			ca, cb, cb, ca
		)
	# 2) 顶部压暗：全宽竖向渐隐（只做竖向，避免出现横向/纵向硬边）。
	_grad_quad(
		Vector2(0.0, 0.0), Vector2(480.0, 0.0), Vector2(480.0, 36.0), Vector2(0.0, 36.0),
		Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.26), Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.26),
		Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.0), Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.0)
	)
	# 3) 底部暗幕：全宽 y 234..270（0 → 0.30）。
	_grad_quad(
		Vector2(0.0, 234.0), Vector2(480.0, 234.0), Vector2(480.0, 270.0), Vector2(0.0, 270.0),
		Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.0), Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.0),
		Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.30), Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.30)
	)
	# 4) 状态条所在左侧 y 236..270 再加强一档（x 0..270 满强度，270..352 平滑收束）。
	_grad_quad(
		Vector2(0.0, 236.0), Vector2(270.0, 236.0), Vector2(270.0, 270.0), Vector2(0.0, 270.0),
		Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.0), Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.0),
		Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.36), Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.36)
	)
	_grad_quad(
		Vector2(270.0, 236.0), Vector2(352.0, 236.0), Vector2(352.0, 270.0), Vector2(270.0, 270.0),
		Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.0), Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.0),
		Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.0), Color(C_VEIL.r, C_VEIL.g, C_VEIL.b, 0.36)
	)
	# 5) 最右缘一条极细的冷色压边，收住构图。
	_grad_quad(
		Vector2(470.0, 0.0), Vector2(480.0, 0.0), Vector2(480.0, 270.0), Vector2(470.0, 270.0),
		Color(0.02, 0.03, 0.08, 0.0), Color(0.02, 0.03, 0.08, 0.26),
		Color(0.02, 0.03, 0.08, 0.26), Color(0.02, 0.03, 0.08, 0.0)
	)


func _draw_foreground() -> void:
	# 前景压在暗幕之上：颜色直接取很深的冷蓝，保证左下角有层次但不抢 UI。
	# 1) 左下芦苇（复用月夜天鹅湖的蒲草素材，压成深色剪影）。
	if _cattails_a != null:
		draw_texture_rect(_cattails_a, Rect2(-5.0, 219.0, 32.0, 48.0), false, Color(0.30, 0.40, 0.60, 0.92))
		draw_texture_rect(_cattails_a, Rect2(-9.0, 243.0, 24.0, 36.0), false, Color(0.22, 0.30, 0.48, 0.95))
	if _cattails_b != null:
		draw_texture_rect(_cattails_b, Rect2(-7.0, 228.0, 24.0, 36.0), false, Color(0.26, 0.36, 0.55, 0.90))
	# 2) 手绘细苇：自左下角伸入，制造前景深度。
	for s in REED_STEMS:
		var p0 := Vector2(s[0], s[1])
		var p1 := Vector2(s[2], s[3])
		var w: float = s[4]
		draw_line(p0, p1, Color(0.055, 0.09, 0.17, 0.95), 1.0)
		draw_line(p1 + Vector2(7.0, 16.0), p1, Color(0.19 * w + 0.04, 0.27 * w + 0.06, 0.44 * w + 0.08, 0.55), 1.0)
	draw_rect(Rect2(8.5, 217.0, 3.0, 9.0), Color(0.09, 0.12, 0.21, 0.98))
	draw_rect(Rect2(9.0, 217.0, 1.0, 9.0), Color(0.24, 0.28, 0.42, 0.50))
	draw_rect(Rect2(20.0, 238.0, 3.0, 8.0), Color(0.08, 0.11, 0.20, 0.95))
	# 2b) 左缘高苇（x 0..26，远在按钮区 x>=29 之外）：给左侧收边一点前景层次。
	_draw_tall_reeds()
	# 3) 左下角岸边暗影。
	_fill_complex_polygon(PackedVector2Array([
		Vector2(0.0, 258.0), Vector2(22.0, 260.0), Vector2(48.0, 266.0), Vector2(88.0, 270.0), Vector2(0.0, 270.0),
	]), Color(0.015, 0.03, 0.07, 0.95))
	# 4) 栈道左缘的睡莲（深冷色，只做点缀）。
	if _lily_a != null:
		_draw_ellipse(Vector2(310.0, 263.0), 16.0, 3.6, Color(0.02, 0.04, 0.08, 0.48))
		draw_texture_rect(_lily_a, Rect2(302.0, 252.0, 24.0, 24.0), false, Color(0.30, 0.42, 0.48, 0.90))
	if _lily_b != null:
		draw_texture_rect(_lily_b, Rect2(321.0, 258.0, 20.0, 20.0), false, Color(0.26, 0.37, 0.44, 0.85))


## 左缘高苇剪影：细长苇秆 + 香蒲穗 + 一两片垂叶，全部限制在 x 0..27 以内。
func _draw_tall_reeds() -> void:
	var t := _time
	# 苇秆：(x0, y0) → (x1, y1)，随风极轻微摆动。
	var stems := [
		[2.0, 270.0, 9.0, 190.0],
		[15.0, 270.0, 12.0, 206.0],
		[7.0, 270.0, 21.0, 226.0],
	]
	for i in stems.size():
		var s = stems[i]
		var sway_x: float = sin(t * 0.55 + float(i) * 1.9) * 1.1
		var top := Vector2(s[2] + sway_x, s[3])
		draw_line(Vector2(s[0], s[1]), top, Color(0.035, 0.06, 0.12, 0.98), 1.0)
		draw_line(Vector2(s[0] + 1.0, s[1]), top + Vector2(1.0, 2.0), Color(0.17, 0.24, 0.40, 0.42), 1.0)
	# 香蒲穗（最高那根）。
	var sway_a := sin(t * 0.55) * 1.1
	draw_rect(Rect2(8.5 + sway_a, 183.0, 3.0, 11.0), Color(0.06, 0.085, 0.155, 0.98))
	draw_rect(Rect2(9.0 + sway_a, 183.0, 1.0, 11.0), Color(0.24, 0.28, 0.44, 0.48))
	draw_rect(Rect2(9.0 + sway_a, 178.5, 1.5, 5.0), Color(0.05, 0.075, 0.14, 0.95))
	# 第二根穗。
	draw_rect(Rect2(11.0 + sway_a * 0.6, 199.0, 2.6, 8.5), Color(0.06, 0.10, 0.18, 0.95))
	# 垂叶：几段轻弯的细线。
	_polyline(PackedVector2Array([
		Vector2(10.0, 218.0), Vector2(17.0, 206.0), Vector2(24.0, 203.0),
	]), Color(0.05, 0.085, 0.16, 0.95), 1.0)
	_polyline(PackedVector2Array([
		Vector2(14.0, 236.0), Vector2(21.0, 226.0), Vector2(27.0, 225.0),
	]), Color(0.045, 0.075, 0.145, 0.9), 1.0)
	_polyline(PackedVector2Array([
		Vector2(3.0, 244.0), Vector2(0.0, 226.0), Vector2(1.0, 214.0),
	]), Color(0.05, 0.085, 0.16, 0.9), 1.0)

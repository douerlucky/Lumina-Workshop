extends Sprite2D

## 所有关卡共用一只灯灵。取药、充能和庆典演出可暂时接管同一节点的移动。
enum State { HIDDEN, SUMMONING, IDLE, ACTING, RECALLING }

const SUMMON_TIME := 0.46
const RECALL_TIME := 0.36

@export var player: Node2D
@export var panel: Control
@onready var _aura: Sprite2D = $Aura
@onready var _sparks: Node2D = $Sparks

var state := State.HIDDEN
var _age := 0.0
var _elapsed := 0.0
var _side := -1.0
var _origin: Vector2
var _start_scale: float


func _ready() -> void:
	hide()
	set_process(false)
	_sparks.draw.connect(_draw_sparks)
	if panel and player:
		panel.connect(&"summon_changed", _on_summon_changed)


func _on_summon_changed(active: bool) -> void:
	if active:
		summon()
	elif state != State.ACTING:
		recall()


func _wand_position() -> Vector2:
	var facing: StringName = player.get_node("AnimatedSprite2D").animation
	var right := facing == &"walk_right" or facing == &"walk_up"
	return player.global_position + Vector2(9 if right else -9, -20)


func _shoulder() -> Vector2:
	return player.global_position + Vector2(_side * 26.0, -24.0)


func summon() -> void:
	# 面板在左时停在右肩，反之亦然。下方的排序面板默认让灯灵靠近法杖。
	var anchor := player.get_global_transform_with_canvas().origin
	_side = 1.0 if panel.get_global_rect().get_center().x < anchor.x - 12.0 else -1.0
	_origin = global_position if visible else _wand_position()
	_start_scale = scale.x if visible else 0.05
	_elapsed = 0.0
	_age = 0.0
	state = State.SUMMONING
	global_position = _origin
	scale = Vector2.ONE * _start_scale
	show()
	set_process(true)


func recall() -> void:
	if state == State.HIDDEN or state == State.RECALLING:
		return
	_origin = global_position
	_start_scale = scale.x
	_elapsed = 0.0
	state = State.RECALLING


func begin_action() -> void:
	# 快速提交时也从当前飞行位置出发，避免在两段动画之间瞬移。
	if not visible:
		summon()
	state = State.ACTING
	scale = Vector2.ONE


func resume_hover() -> void:
	if state != State.ACTING:
		return
	if panel.visible:
		summon()
	else:
		recall()


func _process(delta: float) -> void:
	_age += delta
	_elapsed += delta
	var pulse := sin(_age * 3.6)
	(material as ShaderMaterial).set_shader_parameter(&"age", _age)
	_aura.scale = Vector2.ONE * (1.0 + pulse * 0.09)
	_aura.modulate.a = 0.78 + pulse * 0.16
	match state:
		State.SUMMONING:
			var t := minf(_elapsed / SUMMON_TIME, 1.0)
			var arc := sin(PI * t)
			global_position = _origin.lerp(_shoulder(), 1.0 - pow(1.0 - t, 3.0)) + Vector2(_side * 3.0, -9.0) * arc
			scale = Vector2.ONE * (lerpf(_start_scale, 1.0, smoothstep(0.0, 0.76, t)) + 0.11 * arc)
			if t >= 1.0:
				state = State.IDLE
				_elapsed = 0.0
		State.IDLE:
			var drift := Vector2(1.5 * sin(_elapsed * 1.9), -3.0 * sin(_elapsed * 3.6))
			global_position = (_shoulder() + drift).round()
		State.RECALLING:
			var t := minf(_elapsed / RECALL_TIME, 1.0)
			var travel := minf(t / 0.88, 1.0)
			global_position = _origin.lerp(_wand_position(), travel * travel) + Vector2(_side * 4.0, -5.0) * sin(PI * travel)
			scale = Vector2.ONE * maxf(0.01, _start_scale * (1.0 - smoothstep(0.12, 0.9, t)))
			if t >= 1.0:
				state = State.HIDDEN
				hide()
				set_process(false)
				return
	# 保持星点的像素宽度，收回末尾仍能看到杖尖最后一闪。
	_sparks.scale = Vector2.ONE / maxf(scale.x, 0.01)
	_sparks.queue_redraw()


func _draw_sparks() -> void:
	# 向外散开的星屑在收回时反向聚拢，待机只保留两颗交替闪烁的微光。
	var idle := state == State.IDLE or state == State.ACTING
	var count := 2 if idle else 6
	var t := clampf(_elapsed / (RECALL_TIME if state == State.RECALLING else SUMMON_TIME), 0.0, 1.0)
	var radius := 14.0 if idle else 18.0 * (1.0 - t if state == State.RECALLING else t)
	if state == State.RECALLING and t > 0.75:
		var flash := Color(0.9, 1.0, 1.0, sin((t - 0.75) * 4.0 * PI))
		_sparks.draw_rect(Rect2(-3, 0, 7, 1), flash)
		_sparks.draw_rect(Rect2(0, -4, 1, 9), flash)
	for i in count:
		var angle := TAU * i / count + (0.55 if idle else t * 1.7)
		var strength := maxf(0.0, sin(_age * 4.0 + PI * i)) if idle else sin(t * PI)
		var p := (Vector2.from_angle(angle) * radius).round()
		var color := Color(0.78, 1.0, 1.0, strength)
		if strength > 0.58:
			_sparks.draw_rect(Rect2(p - Vector2(1, 0), Vector2(3, 1)), color)
			_sparks.draw_rect(Rect2(p - Vector2(0, 2), Vector2(1, 5)), color)
		else:
			_sparks.draw_rect(Rect2(p, Vector2.ONE), color)

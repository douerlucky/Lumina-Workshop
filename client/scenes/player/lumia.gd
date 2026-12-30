extends CharacterBody2D

var direction: Vector2 = Vector2(1,1)
var speed: int = 90
var speed_up:int =60
## 移动锁的持有原因集合（reason: StringName -> true）。任一原因存在时玩家不可移动/冲刺。
##   - &"stage"：关卡脚本通过 `movement_enabled = false` 写入的过场/演出锁（兼容旧写法）。
##   - &"task_book"：魔女手账打开期间由 TaskBook 持有的锁。
## 锁按原因独立：TaskBook 关闭只释放自己的锁，不会覆盖关卡在此期间写入的意图。
var _locks: Dictionary = {}

## 兼容旧写法的移动开关：读 = 当前无任何锁；写 false = 加 &"stage" 锁，写 true = 清 &"stage" 锁。
var movement_enabled: bool:
	get:
		return _locks.is_empty()
	set(value):
		if value:
			_locks.erase(&"stage")
		else:
			_locks[&"stage"] = true

@onready var key_prompt: PanelContainer = $KeyPrompt
var _prompt_tween: Tween

func _ready() -> void:
	# 供全局系统（如 TaskBook 手账）通过 group 定位玩家并申请移动锁。
	add_to_group("lumina")


# ========== 移动锁（按原因） ==========
## 申请一个移动锁；同一原因重复申请幂等。
func acquire_lock(reason: StringName = &"stage") -> void:
	_locks[reason] = true


## 释放指定原因的移动锁；未持有时无操作。
func release_lock(reason: StringName = &"stage") -> void:
	_locks.erase(reason)


func has_lock(reason: StringName) -> bool:
	return _locks.has(reason)


## 当前是否被任意原因锁定移动。
func is_movement_locked() -> bool:
	return not _locks.is_empty()


## 调试/测试用：返回当前持有的锁原因列表（拷贝）。
func get_lock_reasons() -> Array[StringName]:
	var reasons: Array[StringName] = []
	for reason: Variant in _locks.keys():
		reasons.append(StringName(reason))
	return reasons

func show_prompt(text: String = "按 E 交互") -> void:
	var label: Label = key_prompt.get_node("Label")
	label.text = text
	key_prompt.reset_size()

	# 根据最新文字宽度自动水平居中在露米娜头顶
	var target_pos := Vector2(-key_prompt.size.x * 0.5, -52.0)
	key_prompt.position = target_pos + Vector2(0, 3.0)
	key_prompt.modulate.a = 0.0
	key_prompt.show()

	if _prompt_tween and _prompt_tween.is_valid():
		_prompt_tween.kill()
	_prompt_tween = create_tween().set_parallel(true)
	_prompt_tween.tween_property(key_prompt, "modulate:a", 1.0, 0.16)
	_prompt_tween.tween_property(key_prompt, "position:y", target_pos.y, 0.16)\
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

func hide_prompt() -> void:
	if _prompt_tween and _prompt_tween.is_valid():
		_prompt_tween.kill()
	key_prompt.hide()

func _physics_process(_delta: float) -> void:
	# 任一原因持有移动锁（关卡演出 / 手账等）都保持原地不动；各原因互不覆盖。
	var can_move: bool = not is_movement_locked()
	direction = Input.get_vector("left", "right", "up", "down") if can_move else Vector2.ZERO
	var is_sprinting: bool = Input.is_action_pressed("speed_up") and can_move #按住不放就每帧返回

	if is_sprinting:
		velocity = direction * (speed + speed_up)
		$AnimatedSprite2D.speed_scale = 1.5 # 跑步时迈腿动画也加快 1.5 倍！
	else:
		velocity = direction * speed
		$AnimatedSprite2D.speed_scale = 1.0

	animation()
	move_and_slide()
	
func animation() -> void:
	if direction.x < 0:
		$AnimatedSprite2D.play("walk_left")
	elif direction.x > 0:
		$AnimatedSprite2D.play("walk_right")
	elif direction.y < 0:
		$AnimatedSprite2D.play("walk_up")
	elif direction.y > 0:
		$AnimatedSprite2D.play("walk_down")
	else:
		$AnimatedSprite2D.stop()
		$AnimatedSprite2D.frame = 0

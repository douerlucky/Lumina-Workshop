extends Node2D

@onready var trail: CPUParticles2D = $Trail
@onready var burst: CPUParticles2D = $Burst

# 飞到目标点并触发爆裂（upward=true 是星光上飘，false 是碎叶下落）
func cast(from_pos: Vector2, to_pos: Vector2, color: Color, upward: bool = false) -> void:
	position = from_pos
	trail.color = color
	burst.color = color
	burst.gravity = Vector2(0, -40) if upward else Vector2(0, 90)

	# 飞向目标格子
	trail.emitting = true
	var tween := create_tween()
	tween.tween_property(self, "position", to_pos, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	await tween.finished

	# 命中瞬间停掉拖尾，触发爆裂
	trail.emitting = false
	burst.emitting = true

	# 等爆裂粒子播完后自我销毁
	await get_tree().create_timer(burst.lifetime, false).timeout
	queue_free()

extends Node2D

# 当有物体走进星门出口区域时转发给当前关卡
signal exit_entered(body: Node2D)


# 一键开启星门（撤空气墙 + 切换暖金星门）
func open() -> void:
	AudioManager.play_star_gate()
	$Blocker/CollisionShape2D.set_deferred(&"disabled", true)
	$GateClosed.hide()
	$GateOpened.show()


func _on_exit_area_body_entered(body: Node2D) -> void:
	exit_entered.emit(body)

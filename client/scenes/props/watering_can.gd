extends Node2D

@onready var water_drop: CPUParticles2D = $WaterDrop

# 记录水壶的「待机停靠点」
var home_position: Vector2

func _ready() -> void:
	home_position = position
	water_drop.emitting = false
	
func water_at(cell_pos: Vector2) -> void:
	# 飞到目标格子的右上方一点，让壶嘴正好对准泥土中心
	var target_pos := cell_pos + Vector2(-10, -14)
	var fly_tween := create_tween()
	fly_tween.tween_property(self, "position", target_pos, 0.25)
	await fly_tween.finished

	# 水壶倾斜
	var tilt_tween := create_tween()
	tilt_tween.tween_property(self, "rotation_degrees", 35.0, 0.12)
	await tilt_tween.finished

	# 打开水滴粒子
	water_drop.emitting = true
	await get_tree().create_timer(0.35, false).timeout
	water_drop.emitting = false

	# 水壶摆正
	var reset_tween := create_tween()
	reset_tween.tween_property(self, "rotation_degrees", 0.0, 0.12)
	await reset_tween.finished
	
# 全部浇完后飞回待机位
func return_home() -> void:
	var back_tween := create_tween()
	back_tween.tween_property(self, "position", home_position, 0.3)
	await back_tween.finished

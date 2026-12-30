extends SceneTree

func _initialize() -> void:
	call_deferred("_capture")

func _capture() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: --scene <res://...> --out <abs path>")
		quit(2)
		return
	var scene_path := args[0]
	var out_path := args[1]
	var packed: PackedScene = load(scene_path)
	if packed == null:
		printerr("failed to load scene: ", scene_path)
		quit(2)
		return
	var instance := packed.instantiate()
	root.add_child(instance)
	await create_timer(1.6).timeout
	await process_frame
	await process_frame
	var image := root.get_texture().get_image()
	if image == null:
		printerr("no image from viewport")
		quit(3)
		return
	image.save_png(out_path)
	print("saved ", out_path, " ", image.get_size())
	quit(0)

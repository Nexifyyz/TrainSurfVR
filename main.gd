extends Node3D
## Train Surf VR — compact standalone Quest prototype.
## All geometry is generated at runtime; no external assets are required.

const TRACK_LENGTH := 180.0
const TRAIN_SPACING := 19.0
const TRAIN_COUNT := 8

var xr_interface: XRInterface
var xr_origin: XROrigin3D
var camera: XRCamera3D
var left_hand: XRController3D
var right_hand: XRController3D
var world: Node3D
var train_cars: Array[Node3D] = []
var hazards: Array[Node3D] = []
var score := 0.0
var coins := 0
var speed := 7.0
var game_over := false
var move_velocity := Vector3.ZERO
var vertical_velocity := 0.0
var grounded := true
var jump_lock := false
var grab_hand: XRController3D
var previous_grab_position := Vector3.ZERO
var hud_label: Label3D
var status_label: Label3D
var rng := RandomNumberGenerator.new()

func _ready() -> void:
	rng.randomize()
	_setup_xr()
	_build_world()
	_build_player()
	_build_hud()
	_spawn_course()
	_show_message("TRAIN SURF VR\nGrab the rails • Jump between cars\nPress A / right controller button to jump")

func _setup_xr() -> void:
	xr_interface = XRServer.find_interface("OpenXR")
	if xr_interface and xr_interface.is_initialized():
		get_viewport().use_xr = true
	else:
		# Desktop preview is useful for testing the project before exporting to Quest.
		push_warning("OpenXR not initialized. Running desktop preview.")
		DisplayServer.window_set_title("Train Surf VR — Desktop Preview")

func _build_world() -> void:
	world = Node3D.new()
	world.name = "World"
	add_child(world)

	var env := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = Sky.new()
	environment.sky.sky_material = ProceduralSkyMaterial.new()
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.55, 0.62, 0.72)
	environment.ambient_light_energy = 0.65
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = environment
	add_child(env)

	_make_box(world, Vector3(0, -2.8, 0), Vector3(20, 0.3, TRACK_LENGTH), Color(0.12, 0.16, 0.19), false, "TrackBed")
	for x in [-2.4, 2.4]:
		_make_box(world, Vector3(x, -2.55, 0), Vector3(0.16, 0.16, TRACK_LENGTH), Color(0.45, 0.48, 0.5), false, "Rail")
	for z in range(-90, 91, 3):
		_make_box(world, Vector3(0, -2.68, z), Vector3(6.4, 0.12, 0.32), Color(0.28, 0.19, 0.13), false, "Sleeper")

	# Distant city blocks and simple overhead gantries create a sense of speed.
	for i in range(34):
		var z := -85.0 + float(i) * 5.2
		for side in [-1.0, 1.0]:
			var h := rng.randf_range(5.0, 18.0)
			var b := _make_box(world, Vector3(side * rng.randf_range(12, 24), h * 0.5 - 2.7, z), Vector3(rng.randf_range(3, 6), h, rng.randf_range(3, 6)), Color(0.12 + rng.randf() * 0.12, 0.18 + rng.randf() * 0.12, 0.24 + rng.randf() * 0.12), false, "CityBlock")
			b.rotation.y = rng.randf_range(-0.2, 0.2)
	for z in range(-80, 81, 24):
		_make_box(world, Vector3(-5.3, 2.4, z), Vector3(0.18, 10.0, 0.18), Color(0.24, 0.27, 0.3), false, "OverheadPost")
		_make_box(world, Vector3(5.3, 2.4, z), Vector3(0.18, 10.0, 0.18), Color(0.24, 0.27, 0.3), false, "OverheadPost")
		_make_box(world, Vector3(0, 7.3, z), Vector3(10.8, 0.18, 0.18), Color(0.28, 0.3, 0.32), false, "OverheadBeam")

func _build_player() -> void:
	xr_origin = XROrigin3D.new()
	xr_origin.name = "XROrigin3D"
	add_child(xr_origin)
	camera = XRCamera3D.new()
	camera.name = "XRCamera3D"
	xr_origin.add_child(camera)
	left_hand = _make_controller("LeftHand", "left_hand", xr_origin)
	right_hand = _make_controller("RightHand", "right_hand", xr_origin)

	# Desktop fallback camera and keyboard controls.
	if not (xr_interface and xr_interface.is_initialized()):
		camera.position = Vector3(0, 1.65, 0)
		camera.current = true

func _make_controller(node_name: String, tracker: String, parent: Node) -> XRController3D:
	var controller := XRController3D.new()
	controller.name = node_name
	controller.tracker = StringName(tracker)
	parent.add_child(controller)
	var hand_mesh := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.075
	sphere.height = 0.15
	hand_mesh.mesh = sphere
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.95, 0.65, 0.35)
	mat.metallic = 0.05
	hand_mesh.material_override = mat
	controller.add_child(hand_mesh)
	return controller

func _spawn_course() -> void:
	# Several connected train roofs, each with visible grab rails.
	for i in range(TRAIN_COUNT):
		var z := -float(i) * TRAIN_SPACING
		var car := _make_train_car(z, i)
		train_cars.append(car)
	# Obstacles and coin lines sit on the roof; collisions are checked in _physics_process.
	for i in range(1, TRAIN_COUNT - 1):
		var z := -float(i) * TRAIN_SPACING - 7.0
		if i % 2 == 0:
			var barrier := _make_box(world, Vector3(rng.randf_range(-0.7, 0.7), 0.95, z), Vector3(1.3, 1.9, 0.7), Color(0.85, 0.24, 0.12), false, "RoofBarrier")
			hazards.append(barrier)
		else:
			for j in range(4):
				var coin := MeshInstance3D.new()
				var mesh := CylinderMesh.new()
				mesh.top_radius = 0.22
				mesh.bottom_radius = 0.22
				mesh.height = 0.07
				coin.mesh = mesh
				coin.position = Vector3(0, 1.2, z - float(j) * 1.5)
				coin.rotation.x = PI * 0.5
				var m := StandardMaterial3D.new()
				m.albedo_color = Color(1.0, 0.72, 0.12)
				m.metallic = 0.7
				m.roughness = 0.2
				coin.material_override = m
				world.add_child(coin)
				hazards.append(coin)

func _make_train_car(z: float, index: int) -> Node3D:
	var car := Node3D.new()
	car.name = "TrainCar_%02d" % index
	car.position.z = z
	world.add_child(car)
	var body_color := Color(0.68, 0.12, 0.09) if index % 2 == 0 else Color(0.08, 0.28, 0.43)
	_make_box(car, Vector3(0, -0.75, 0), Vector3(5.0, 1.5, 17.0), body_color, false, "CarBody")
	_make_box(car, Vector3(0, 0.04, 0), Vector3(4.7, 0.18, 16.7), Color(0.23, 0.25, 0.28), true, "Roof")
	for x in [-2.25, 2.25]:
		_make_box(car, Vector3(x, 0.38, 0), Vector3(0.13, 0.65, 16.4), Color(0.72, 0.74, 0.77), false, "GrabRail")
		for zoff in [-7.2, 7.2]:
			_make_box(car, Vector3(x, 0.2, zoff), Vector3(0.16, 0.45, 0.16), Color(0.68, 0.7, 0.72), false, "RailPost")
	# Roof seams.
	for zoff in range(-7, 8, 2):
		_make_box(car, Vector3(0, 0.14, zoff), Vector3(4.5, 0.025, 0.035), Color(0.1, 0.12, 0.14), false, "RoofSeam")
	return car

func _make_box(parent: Node3D, pos: Vector3, size: Vector3, color: Color, collision: bool, node_name: String) -> Node3D:
	var body: Node3D
	if collision:
		var static_body := StaticBody3D.new()
		body = static_body
		var shape_node := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		shape_node.shape = shape
		static_body.add_child(shape_node)
	else:
		body = Node3D.new()
	var mesh_instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh_instance.mesh = box
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.82
	mesh_instance.material_override = material
	body.add_child(mesh_instance)
	body.position = pos
	body.name = node_name
	parent.add_child(body)
	return body

func _build_hud() -> void:
	hud_label = Label3D.new()
	hud_label.text = "DISTANCE 0m  |  COINS 0"
	hud_label.font_size = 48
	hud_label.pixel_size = 0.003
	hud_label.position = Vector3(-1.3, 2.3, -2.0)
	hud_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	camera.add_child(hud_label)
	status_label = Label3D.new()
	status_label.font_size = 34
	status_label.pixel_size = 0.003
	status_label.position = Vector3(-1.3, 1.8, -2.0)
	status_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	camera.add_child(status_label)

func _show_message(message: String) -> void:
	status_label.text = message

func _physics_process(delta: float) -> void:
	if game_over:
		return
	score += speed * delta
	hud_label.text = "DISTANCE %dm  |  COINS %d" % [int(score), coins]
	_handle_desktop_input(delta)
	_handle_vr_grab()
	_handle_movement(delta)
	_check_pickups_and_falls()
	# Moving ambient scenery gives the sensation of surfing a fast train.
	for child in world.get_children():
		if child.name == "Sleeper" or child.name == "CityBlock" or child.name == "OverheadPost" or child.name == "OverheadBeam":
			child.position.z += speed * delta
			if child.position.z > 12:
				child.position.z -= TRACK_LENGTH
	for hazard in hazards:
		if not is_instance_valid(hazard):
			continue
		if hazard is MeshInstance3D and hazard.mesh is CylinderMesh:
			hazard.rotate_y(delta * 2.5)
	# Recycle roof cars ahead of the player to create an endless route.
	for car in train_cars:
		if car.position.z > 28:
			car.position.z -= TRAIN_SPACING * TRAIN_COUNT
	for hazard in hazards:
		if is_instance_valid(hazard):
			hazard.position.z += speed * delta
			if hazard.position.z > 15:
				hazard.position.z -= TRAIN_SPACING * TRAIN_COUNT
				if hazard is MeshInstance3D and hazard.mesh is CylinderMesh:
					hazard.position.x = rng.randf_range(-1.4, 1.4)

func _handle_desktop_input(delta: float) -> void:
	if xr_interface and xr_interface.is_initialized():
		return
	var direction := Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		direction.x -= 1
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		direction.x += 1
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		direction.y -= 1
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		direction.y += 1
	xr_origin.position.x = move_toward(xr_origin.position.x, clamp(xr_origin.position.x + direction.x * delta * 4.0, -1.8, 1.8), delta * 8.0)
	if Input.is_key_just_pressed(KEY_SPACE) and grounded:
		vertical_velocity = 5.5
		grounded = false

func _handle_vr_grab() -> void:
	if not (xr_interface and xr_interface.is_initialized()):
		return
	var candidate: XRController3D
	for hand in [left_hand, right_hand]:
		if hand.is_button_pressed("grip"):
			if grab_hand == null:
				grab_hand = hand
				previous_grab_position = hand.global_position
			else:
				var delta_hand := previous_grab_position - hand.global_position
				xr_origin.global_position += delta_hand
				previous_grab_position = hand.global_position
		elif grab_hand == hand:
			grab_hand = null

func _handle_movement(delta: float) -> void:
	if not (xr_interface and xr_interface.is_initialized()):
		xr_origin.position.y += vertical_velocity * delta
		vertical_velocity -= 12.0 * delta
		if xr_origin.position.y <= 0.0:
			xr_origin.position.y = 0.0
			vertical_velocity = 0.0
			grounded = true
		return
	# Right-hand primary button (A) jumps; left thumbstick provides gentle strafe.
	if right_hand.is_button_pressed("ax_button") and grounded:
		vertical_velocity = 4.8
		grounded = false
	xr_origin.position.y += vertical_velocity * delta
	vertical_velocity -= 12.0 * delta
	if xr_origin.position.y <= 0.0:
		xr_origin.position.y = 0.0
		vertical_velocity = 0.0
		grounded = true
	var stick := left_hand.get_vector2("primary")
	xr_origin.translate(Vector3(stick.x, 0, -stick.y) * delta * 2.2)

func _check_pickups_and_falls() -> void:
	var head := camera.global_position
	if head.y < -1.0:
		_end_run("You fell off the train!")
	for hazard in hazards:
		if not is_instance_valid(hazard):
			continue
		var distance := head.distance_to(hazard.global_position)
		if hazard is MeshInstance3D and hazard.mesh is CylinderMesh:
			if distance < 1.0:
				coins += 1
				hazard.position.z = -TRAIN_SPACING * TRAIN_COUNT - rng.randf_range(0, 20)
		elif distance < 1.15:
			_end_run("You hit an obstacle!")

func _end_run(message: String) -> void:
	game_over = true
	_show_message("RUN OVER\n" + message + "\nRestart the app to play again.")

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R and game_over:
			get_tree().reload_current_scene()

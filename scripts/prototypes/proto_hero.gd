extends CharacterBody3D
## Personagem do protótipo visual: o modelo anime do jogo (KnightLook + KnightAnim) com a mesma cápsula,
## velocidades, gravidade e câmera do player.gd, mas sem rede, combate nem inventário. Serve só para medir
## escala, colisão, câmera e desempenho andando pelo cenário novo; não substitui o jogador do jogo.

const WALK_SPEED := 5.2
const SPRINT_SPEED := 8.6
const JUMP_VELOCITY := 7.0
const GRAVITY := 20.0
const CAM_SIDE := 0.45
const CAM_DIST_MIN := 2.4
const CAM_DIST_MAX := 9.0
const EYE := 1.55
## Camada visual 17: a que a câmera do SimpleGrassTextured enxerga para dobrar a grama.
const GRASS_LAYER := 1 << 16

var model: Node3D
var camera: Camera3D
var cam_yaw: Node3D
var cam_pitch: Node3D
var spring: SpringArm3D
## Andar sozinho por estes pontos (x, z), em volta (benchmark). Vazio = controle do teclado.
var autopilot: Array[Vector2] = []
var _auto_i := 0
var _cam_dist := 4.0
var _parts := {}
var _look := {}
var _anim_t := 0.0
var _idle_t := 0.0
var _amp := 0.0
var _run := 0.0
var _mouse_look := false


func _ready() -> void:
	collision_layer = 2
	collision_mask = 1
	floor_snap_length = 0.4
	floor_max_angle = deg_to_rad(46.0)
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.8
	col.shape = cap
	col.position.y = 0.9
	add_child(col)
	model = KnightLook.instance("f")
	add_child(model)
	var eq := {}
	for s in ItemDB.SLOTS:
		eq[s] = ""
	eq["weapon"] = "azure_edge"   # arma inicial do Guerreiro (data/balance/classes.json)
	_look = KnightLook.apply(model, eq)
	ToonLook.apply(model)
	_parts = KnightAnim.rig(model)
	# corpo que empurra a grama: só a câmera da grama (camada visual 17) o vê; a câmera do jogo não
	var pusher := MeshInstance3D.new()
	pusher.name = "EmpurraGrama"
	var cap_mesh := CapsuleMesh.new()
	cap_mesh.radius = 0.5
	cap_mesh.height = 1.4
	pusher.mesh = cap_mesh
	pusher.position.y = 0.5
	pusher.layers = GRASS_LAYER
	pusher.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(pusher)
	cam_yaw = Node3D.new()
	cam_yaw.top_level = true
	cam_yaw.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(cam_yaw)
	cam_pitch = Node3D.new()
	cam_pitch.rotation.x = -0.25
	cam_yaw.add_child(cam_pitch)
	spring = SpringArm3D.new()
	spring.spring_length = _cam_dist
	spring.collision_mask = 1
	spring.margin = 0.2
	spring.position.x = CAM_SIDE
	var sphere := SphereShape3D.new()
	sphere.radius = 0.25
	spring.shape = sphere
	spring.add_excluded_object(get_rid())
	cam_pitch.add_child(spring)
	camera = Camera3D.new()
	camera.fov = 70.0
	camera.far = 650.0
	camera.cull_mask &= ~GRASS_LAYER
	spring.add_child(camera)
	camera.current = true


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_mouse_look = mb.pressed
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if mb.pressed else Input.MOUSE_MODE_VISIBLE
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_cam_dist = maxf(CAM_DIST_MIN, _cam_dist - 0.4)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_cam_dist = minf(CAM_DIST_MAX, _cam_dist + 0.4)
	elif event is InputEventMouseMotion and _mouse_look:
		var mm := event as InputEventMouseMotion
		cam_yaw.rotation.y -= mm.relative.x * 0.004
		cam_pitch.rotation.x = clampf(cam_pitch.rotation.x - mm.relative.y * 0.004, -1.2, 0.5)


func _physics_process(delta: float) -> void:
	var dir := Vector3.ZERO
	var sprint := Input.is_key_pressed(KEY_SHIFT)
	if autopilot.is_empty():
		var v := Vector2(float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A)),
				float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_W)))
		if v.length() > 0.0:
			var b := Basis(Vector3.UP, cam_yaw.rotation.y)
			dir = (b * Vector3(v.x, 0, v.y)).normalized()
	else:
		var target: Vector2 = autopilot[_auto_i]
		var to := target - Vector2(global_position.x, global_position.z)
		if to.length() < 2.0:
			_auto_i = (_auto_i + 1) % autopilot.size()
		dir = Vector3(to.x, 0, to.y).normalized()
		sprint = true
		cam_yaw.rotation.y = lerp_angle(cam_yaw.rotation.y, atan2(-dir.x, -dir.z), 1.0 - exp(-2.0 * delta))
	var speed := SPRINT_SPEED if sprint else WALK_SPEED
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	if is_on_floor():
		if Input.is_key_pressed(KEY_SPACE) and autopilot.is_empty():
			velocity.y = JUMP_VELOCITY
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()
	if dir.length() > 0.0:
		model.rotation.y = lerp_angle(model.rotation.y, atan2(dir.x, dir.z), 1.0 - exp(-12.0 * delta))


func _process(delta: float) -> void:
	cam_yaw.global_position = global_position + Vector3.UP * EYE
	spring.spring_length = lerpf(spring.spring_length, _cam_dist, 1.0 - exp(-10.0 * delta))
	var hspeed := Vector2(velocity.x, velocity.z).length()
	var on_floor := is_on_floor()
	var move_t := clampf(hspeed / WALK_SPEED, 0.0, 1.0) if on_floor else 0.0
	var run_t := clampf((hspeed - WALK_SPEED) / (SPRINT_SPEED - WALK_SPEED), 0.0, 1.0)
	_amp = lerpf(_amp, move_t, 1.0 - exp(-(10.0 if move_t > _amp else 6.0) * delta))
	_run = lerpf(_run, run_t, 1.0 - exp(-6.0 * delta))
	_idle_t += delta
	_anim_t += delta * KnightAnim.cadence(_parts, hspeed, _amp, _run)
	var p := KnightAnim.blend(KnightAnim.idle_pose(_idle_t), KnightAnim.locomotion_pose(_parts, _anim_t, _amp, _run), _amp)
	KnightAnim.weapon_carry(p, _look.get("class", "sword"), _amp, _run)
	KnightAnim.apply(_parts, p, 1.0 - exp(-14.0 * delta))
	KnightAnim.sway_ponytail(_parts, delta)
	# capim que se dobra (SimpleGrassTextured): posição do personagem para o shader da grama
	var sg := get_node_or_null(^"/root/SimpleGrass")
	if sg:
		sg.set("player_position", global_position)

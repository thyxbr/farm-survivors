extends Node3D
## Laboratório do Orbe Astral (cajado, tecla 5; AstralOrbAbilities). Usa as mesmas constantes da habilidade. O mago ergue o cajado, o orbe
## cresce na ponta, é arremessado em arco e estoura no alvo a 9 m. Cenário de nível de teste (chão cinza com grade
## clara), o mesmo pedido na arte conceitual, para o overlay de revisão bater.
##   godot --path . res://tools/astral_lab.tscn -- --view=concept   câmera da arte conceitual (~35° acima, de lado)
##   --view=behind   atrás do jogador (câmera do jogo)     --view=side   rente ao chão, de lado
##   --view=top      de cima                                --view=impact perto do estouro
##   --view=icon     retrato do orbe cheio (para o ícone da habilidade)
## `--seq=<pasta>` grava os quadros de um lançamento e fecha (rode com `--fixed-fps 60 --resolution 1280x720`).
## `--frames=N` quantos quadros gravar (padrão 170).  Espaço lança de novo · L câmera lenta.
## `--bench=N` mede o custo: sem vsync nem limite de FPS, 3 s sem efeito (base) e N lançamentos; imprime por fase
## (carga, voo, estouro) a média e o pior quadro de CPU, GPU, chamadas de desenho, triângulos e objetos, e fecha.

const KNIGHT := preload("res://assets/models/knight.glb")
const TARGET := Vector3(0.0, 0.0, -9.0)
## Linha do tempo (s): carga até T_CHARGE, solta em T_RELEASE, voo de T_FLIGHT; volta à pose normal até T_END.
const T_CHARGE := AstralOrbAbilities.T_CHARGE
const T_RELEASE := AstralOrbAbilities.T_RELEASE
const T_FLIGHT := AstralOrbAbilities.T_FLIGHT
const T_END := 1.7
const ORB_RADIUS := AstralOrbAbilities.ORB_RADIUS
## Arremesso: o cajado desce do alto da cabeça e aponta para o alvo, o tronco vai junto.
const THROW := AstralOrbAbilities.THROW

var _view := "concept"
var _env: Environment
var _pivot: Node3D
var _rig: Dictionary
var _look: Dictionary
var _t := 0.0
var _cast_t := -1.0
var _orb: AstralOrbFX.OrbNode
var _charge: AstralOrbFX.ChargeNode
var _released := false
var _slow := false
var _bench_n := 0
var _cam: Camera3D


func _ready() -> void:
	var seq := ""
	var frames := 170
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--view="):
			_view = a.substr(7)
		elif a.begins_with("--seq="):
			seq = a.substr(6)
		elif a.begins_with("--frames="):
			frames = int(a.substr(9))
		elif a.begins_with("--bench="):
			_bench_n = int(a.substr(8))
	_world()
	_knight()
	_camera()
	AstralOrbFX.impact_frame_hook = _impact_frame
	if _bench_n > 0:
		_bench()
	elif seq != "":
		_record(seq, frames)
	else:
		_cast()


func _world() -> void:
	var we := WorldEnvironment.new()
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0.2, 0.21, 0.24)
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(0.55, 0.58, 0.66)
	_env.ambient_light_energy = 0.7
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_env.glow_enabled = true
	_env.glow_intensity = 0.6
	_env.glow_bloom = 0.05
	_env.adjustment_enabled = true
	we.environment = _env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.95, 0.6, 0.0)
	sun.light_energy = 0.55
	sun.shadow_enabled = true
	add_child(sun)
	# chão cinza escuro com grade clara de quadrados grandes (nível de teste de engine)
	var img := Image.create(128, 128, false, Image.FORMAT_RGB8)
	img.fill(Color(0.24, 0.245, 0.26))
	for i in 128:
		for w in 2:
			img.set_pixel(i, w, Color(0.42, 0.43, 0.46))
			img.set_pixel(w, i, Color(0.42, 0.43, 0.46))
	var gm := StandardMaterial3D.new()
	gm.albedo_texture = ImageTexture.create_from_image(img)
	gm.uv1_scale = Vector3(60, 60, 1)
	gm.roughness = 0.95
	var pm := PlaneMesh.new()
	pm.size = Vector2(120, 120)
	pm.material = gm
	var ground := MeshInstance3D.new()
	ground.mesh = pm
	add_child(ground)


func _knight() -> void:
	_pivot = Node3D.new()
	_pivot.rotation.y = PI     # o modelo olha para +Z; o alvo fica em -Z
	add_child(_pivot)
	var m := KNIGHT.instantiate() as Node3D
	_pivot.add_child(m)
	_look = KnightLook.apply(m, {"armor": "chain_mail", "head": "iron_helm", "hands": "iron_gauntlets",
		"feet": "leather_boots", "weapon": "apprentice_staff"})
	_rig = KnightAnim.rig(m)


func _camera() -> void:
	var cam := Camera3D.new()
	_cam = cam
	cam.fov = 45.0
	add_child(cam)
	match _view:
		"icon":   # retrato do orbe para o ícone da habilidade (a câmera segue o orbe em _process)
			cam.fov = 30.0
			_env.background_color = Color(0.04, 0.07, 0.2)
		"behind":
			cam.position = Vector3(0.6, 2.7, 4.8)
			cam.look_at(Vector3(0.0, 1.3, -4.5))
		"side":
			cam.position = Vector3(10.5, 1.4, -4.5)
			cam.look_at(Vector3(0.0, 1.4, -4.5))
		"top":
			cam.position = Vector3(0.0, 17.0, -4.6)
			cam.look_at(Vector3(0.0, 0.0, -4.61))
		"impact":
			cam.position = Vector3(5.5, 4.0, -4.0)
			cam.look_at(TARGET + Vector3(0.0, 0.9, 0.0))
		_:   # concept: ~35° acima, de lado, o mago e o alvo enchendo o quadro
			cam.position = Vector3(9.0, 7.0, -1.5)
			cam.look_at(Vector3(0.0, 1.0, -4.8))


func _cast() -> void:
	_cast_t = 0.0
	_released = false
	_orb = AstralOrbFX.orb(self, ORB_RADIUS)
	_orb.grow = 0.0
	_orb.global_position = _orb_point()
	AstralOrbFX.motes(self, _orb, T_CHARGE - 0.1)
	_charge = AstralOrbFX.charge(self, _rig_root(), _orb)
	AstralOrbFX.ground_glow(self, _orb)


func _rig_root() -> Node3D:
	return _pivot


func _orb_point() -> Vector3:
	var tip: Vector3 = (_look.tip as Node3D).global_position
	return tip + Vector3.UP * ORB_RADIUS * clampf(_orb.grow, 0.0, 1.0) * 0.9


func _process(delta: float) -> void:
	_t += delta
	if _view == "icon" and is_instance_valid(_orb):
		var c := _orb.global_position
		_cam.global_position = c + Vector3(1.4, -1.6, 6.4)
		_cam.look_at(c)
	var p := KnightAnim.idle_pose(_t)
	if _cast_t >= 0.0:
		_cast_t += delta
		var lt := _cast_t
		if lt < T_RELEASE:
			KnightAnim.meteor_pose(p, clampf(lt / 0.4, 0.0, 1.0), clampf((lt - 0.3) / 0.5, 0.0, 1.0) * 0.5)
		else:
			KnightAnim.meteor_pose(p, 1.0, 0.0)
			var go := KnightAnim.ease_curve((lt - T_RELEASE + 0.06) / 0.16, "out")
			var back := KnightAnim.ease_curve((lt - 1.25) / (T_END - 1.25), "io")
			var w := go * (1.0 - back)
			for j in THROW:
				p[j] = lerp(p[j], THROW[j], w)
			if lt > 1.25:   # volta à pose normal
				var idle := KnightAnim.idle_pose(_t)
				for j in KnightMoves.METEOR_RAISE:
					p[j] = lerp(p[j], idle[j], back)
				p["two_hand"] = lerpf(float(p.get("two_hand", 0.0)), 0.0, back)
		KnightAnim.hips_follow(p)
	KnightAnim.apply(_rig, p, 1.0 - exp(-14.0 * delta))
	KnightAnim.hold_weapon_upright(_look, _rig)
	if _cast_t >= 0.0 and is_instance_valid(_orb) and not _released:
		_orb.grow = smoothstep(0.08, T_CHARGE, _cast_t)
		_orb.global_position = _orb_point()
		if _cast_t >= T_RELEASE:
			_released = true
			if is_instance_valid(_charge):
				_charge.stop()
			AstralOrbFX.bolt(self, _orb, TARGET + Vector3.UP * 0.3, T_FLIGHT, AstralOrbAbilities.ARC_HEIGHT,
				func(at: Vector3) -> void: AstralOrbFX.impact(self, Vector3(at.x, 0.0, at.z), 1.0, 0.9))
	if _cast_t > 3.4 and _cast_t >= 0.0 and _bench_n == 0 and "--seq" not in str(OS.get_cmdline_user_args()):
		_cast()


func _impact_frame(k: int) -> void:
	_env.adjustment_brightness = 0.35 if k < 0 else (1.5 if k > 0 else 1.0)


func _record(dir: String, frames: int) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	# aquece os shaders: um orbe e um impacto fora do quadro, antes de gravar
	AstralOrbFX.prewarm()
	var warm := AstralOrbFX.orb(self, 0.5)
	warm.position = Vector3(0, -40, 0)
	AstralOrbFX.impact(self, Vector3(0, -40, 0))
	for i in 40:
		await get_tree().process_frame
	warm.queue_free()
	_env.adjustment_brightness = 1.0
	seed(7)
	for i in frames:
		if i == 6:
			_cast()
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("%s/%03d.png" % [dir, i])
	get_tree().quit()


func _unhandled_input(ev: InputEvent) -> void:
	if ev is InputEventKey and ev.pressed and not ev.echo:
		match ev.keycode:
			KEY_SPACE:
				_cast()
			KEY_L:
				_slow = not _slow
				Engine.time_scale = 0.2 if _slow else 1.0


## Fases do lançamento pelo tempo desde o início da carga (s).
func _phase(t: float) -> String:
	if t < 0.0:
		return "base"
	if t < T_RELEASE:
		return "carga"
	if t < T_RELEASE + T_FLIGHT:
		return "voo"
	if t < 4.0:
		return "estouro"
	return ""


func _bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	# monta as malhas e aquece os shaders fora do quadro
	AstralOrbFX.prewarm()
	var warm := AstralOrbFX.orb(self, 0.5)
	warm.position = Vector3(0, -40, 0)
	AstralOrbFX.impact(self, Vector3(0, -40, 0))
	for i in 120:
		await get_tree().process_frame
	warm.queue_free()
	for i in 240:
		await get_tree().process_frame
	var stats := {}   # fase -> {"n", campo: [soma, pior]}
	var keys := ["quadro_ms", "cpu_render_ms", "gpu_ms", "draw_calls", "triangulos", "objetos", "nos"]
	var last := [Time.get_ticks_usec()]
	var run := func(phase: String) -> void:
		var now := Time.get_ticks_usec()
		var frame_ms := (now - int(last[0])) / 1000.0
		last[0] = now
		var vals := [
			frame_ms,
			RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu(),
			RenderingServer.viewport_get_measured_render_time_gpu(vp),
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
			Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		]
		if not stats.has(phase):
			stats[phase] = {"n": 0}
			for k in keys:
				stats[phase][k] = [0.0, 0.0]
		var st: Dictionary = stats[phase]
		st.n += 1
		for i in keys.size():
			var a: Array = st[keys[i]]
			a[0] += float(vals[i])
			a[1] = maxf(a[1], float(vals[i]))
	# base: 3 s sem efeito
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3000:
		await get_tree().process_frame
		run.call("base")
	for k in _bench_n:
		last[0] = Time.get_ticks_usec()
		_cast()
		while _cast_t < 4.0:
			await get_tree().process_frame
			var ph := _phase(_cast_t)
			if ph != "":
				run.call(ph)
		_cast_t = -1.0
		for i in 30:
			await get_tree().process_frame
	var res := get_viewport().get_visible_rect().size
	print("BENCH resolucao=%dx%d lancamentos=%d gpu=%s" % [res.x, res.y, _bench_n, RenderingServer.get_video_adapter_name()])
	print("BENCH fase      quadros  " + "  ".join(keys.map(func(k): return "%s(med/pior)" % k)))
	for ph in ["base", "carga", "voo", "estouro"]:
		if not stats.has(ph):
			continue
		var st: Dictionary = stats[ph]
		var cols := []
		for k in keys:
			var a: Array = st[k]
			cols.append("%.2f/%.2f" % [a[0] / st.n, a[1]])
		print("BENCH %-8s %6d  %s" % [ph, st.n, "  ".join(cols)])
	get_tree().quit()

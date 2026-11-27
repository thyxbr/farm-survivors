extends Node3D
## Protótipo isolado da nova direção visual (anime semi-realista) num recorte do Vale de Valdoria:
## Terrain3D (relevo e chão), Proton Scatter (árvores, pedras, arbustos) e SimpleGrassTextured (grama).
## Não usa world.gd, rede nem gameplay: só a luz do jogo (WorldLighting), o modelo do personagem e um
## controle simples para andar, medir escala, colisão, câmera e desempenho.
##
## Teclas: WASD anda, Shift corre, Espaço pula, botão direito + mouse gira a câmera, roda = zoom.
## F1 ajuda | F2 grama | F3 vegetação do Proton | F4 luz (jogo / suave) | F5 referências antigas
## | F6 cores do terreno (autoshader) | F7 volta ao ponto de partida.
## Benchmark: -- --proto-bench=40 [--proto-shots=<pasta>] anda sozinho por um circuito, mede e fecha.

const HERO := preload("res://scripts/prototypes/proto_hero.gd")
## Modelos antigos do jogo postos ao lado do ponto de partida, para comparar escala e estilo.
const REFERENCE := [["res://assets/models/tree_oak.glb", Vector2(9, 4)], ["res://assets/models/tree_pine.glb", Vector2(12, 9)],
		["res://assets/models/rock.glb", Vector2(7, 9)], ["res://assets/models/tree_birch.glb", Vector2(14, 3)]]
## Circuito do benchmark (x, z): trilha, campina, bosque, encosta do morro e a mata da borda.
const BENCH_ROUTE: Array[Vector2] = [Vector2(0, 0), Vector2(-4, 40), Vector2(4, 80), Vector2(-40, 70),
		Vector2(-60, 20), Vector2(-50, -40), Vector2(0, -60), Vector2(30, -40), Vector2(60, 10), Vector2(30, 40)]

@onready var terrain: Node = $Terrain3D
@onready var grass: Node3D = $Grama
@onready var scatter_root: Node3D = $Vegetacao

var hero: CharacterBody3D
var _hud: Label
var _help := true
var _soft_light := true   # aprovada no teste: a luz suave é o padrão (F4 volta à do jogo)
var _light_nodes: Array[Node] = []
var _refs: Node3D
var _scatters_done := 0
var _scatters_total := 0
var _t := 0.0
# benchmark
var _bench_len := 0.0
var _shots_dir := ""
var _frames: PackedFloat32Array = []
var _shot_i := 0
# vistas fixas (-- --proto-views=<pasta>): câmera em pontos escolhidos, uma captura em cada, e fecha
var _views_dir := ""
var _view_i := 0
var _view_cam: Camera3D
var _view_wait := 0
## [posição da câmera, para onde olha, posição do personagem (x, z) ou null, nome]
const VIEWS := [
	[Vector3(-30, 34, 70), Vector3(20, 4, -10), null, "visao_geral"],
	[Vector3(4.5, 2.6, -6.5), Vector3(11, 2.2, 6), Vector2(6.5, 1.5), "escala_referencias"],
	[Vector3(-30, 3.2, 52), Vector3(-50, 4, 22), Vector2(-36, 44), "bosque"],
	[Vector3(30, 9, -14), Vector3(55, 8, -60), Vector2(34, -30), "morro_rochoso"],
	[Vector3(2, 2.4, 30), Vector3(-2, 1.5, 70), Vector2(1, 36), "trilha"],
]


func _enter_tree() -> void:
	# A cena guarda a colisão do Terrain3D em FULL_EDITOR (o Proton projeta as árvores também no editor), mas
	# esse modo é descartado em jogo uns quadros depois e o personagem cai pelo chão: no jogo, FULL_GAME.
	# Trocar aqui, antes de o terreno entrar na árvore, já monta a colisão certa da primeira vez.
	var t := get_node_or_null(^"Terrain3D")
	if t:
		t.set("collision_mode", 3)   # Terrain3DCollision.FULL_GAME


func _ready() -> void:
	if OS.get_cmdline_user_args().has("--proto-novsync") or _bench_requested():
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--proto-bench="):
			_bench_len = float(a.get_slice("=", 1))
		elif a.begins_with("--proto-shots="):
			_shots_dir = a.get_slice("=", 1)
		elif a == "--proto-luz-jogo":
			_soft_light = false
		elif a.begins_with("--proto-views="):
			_views_dir = a.get_slice("=", 1)
		elif a.begins_with("--proto-hide="):
			# medir o custo de cada sistema: --proto-hide=grama,vegetacao
			var hide := a.get_slice("=", 1).split(",")
			if hide.has("grama"):
				grass.set("layers", [])   # a grama monta adiada, depois deste _ready: sai sem camadas
			if hide.has("vegetacao"):
				for s in scatter_root.get_children():
					scatter_root.remove_child(s)
					s.queue_free()
	_build_light()
	for s in scatter_root.get_children():
		if s.has_signal(&"build_completed"):
			_scatters_total += 1
			s.build_completed.connect(func(): _scatters_done += 1, CONNECT_ONE_SHOT)
	hero = HERO.new()
	hero.name = "Heroi"
	add_child(hero)
	# grama que se dobra ao passar: o SimpleGrassTextured só reage com o modo interativo ligado e com o que
	# estiver na camada visual 17 (o personagem leva um corpo invisível nela; ver proto_hero.gd)
	var sg := get_node_or_null(^"/root/SimpleGrass")
	if sg and bool(grass.get("interactive")):
		sg.call("set_interactive", true)
		if OS.get_cmdline_user_args().has("--proto-sgt-debug"):
			sg.call("set_debugger_visible", true)   # mapas internos da grama interativa, para conferir
	_respawn()
	_build_refs()
	_build_hud()
	if _bench_len > 0.0:
		_help = false
		hero.autopilot = BENCH_ROUTE


static func _bench_requested() -> bool:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--proto-bench="):
			return true
	return false


func _ground_y(x: float, z: float) -> float:
	var h: float = terrain.data.get_height(Vector3(x, 0, z))
	return 0.0 if is_nan(h) else h


func _respawn() -> void:
	var sp: Vector3 = $Inicio.global_position
	hero.global_position = Vector3(sp.x, _ground_y(sp.x, sp.z) + 0.2, sp.z)
	hero.velocity = Vector3.ZERO
	hero.cam_yaw.rotation.y = PI


## A luz do jogo (WorldLighting, com o ajuste toon se ligado) e, no modo suave, uma variação para o cenário
## semi-realista: sombra de borda mais macia, névoa com profundidade, contato (SSAO leve) e mais ambiente.
func _build_light() -> void:
	for n in _light_nodes:
		n.queue_free()
	_light_nodes.clear()
	var before := get_child_count()
	WorldLighting.build(self)
	for i in range(before, get_child_count()):
		_light_nodes.append(get_child(i))
	if not _soft_light:
		return
	for n in _light_nodes:
		if n is WorldEnvironment:
			var env: Environment = (n as WorldEnvironment).environment
			env.ssao_enabled = true
			env.ssao_radius = 1.2
			env.ssao_intensity = 1.1
			env.ssao_light_affect = 0.1
			env.fog_density = 0.0022
			env.fog_aerial_perspective = 0.45
			env.fog_light_color = Color(0.68, 0.78, 0.92)
			env.ambient_light_energy = 0.72
			env.adjustment_saturation = 1.1
			env.glow_intensity = 0.55
		elif n is DirectionalLight3D and (n as DirectionalLight3D).shadow_enabled:
			var sun := n as DirectionalLight3D
			sun.shadow_blur = 2.4
			sun.light_energy = 1.45
			sun.directional_shadow_max_distance = 90.0


func _build_refs() -> void:
	_refs = Node3D.new()
	_refs.name = "ReferenciasAntigas"
	add_child(_refs)
	var sp: Vector3 = $Inicio.global_position
	for r in REFERENCE:
		var n := (load(r[0]) as PackedScene).instantiate() as Node3D
		var p: Vector2 = r[1]
		n.position = Vector3(sp.x + p.x, _ground_y(sp.x + p.x, sp.z + p.y), sp.z + p.y)
		_refs.add_child(n)
		ToonLook.apply(n, false)
		var l := Label3D.new()
		l.text = "antigo: " + String(r[0]).get_file().get_basename()
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.pixel_size = 0.006
		l.position = n.position + Vector3.UP * 0.6
		l.modulate = Color(1, 0.95, 0.7)
		_refs.add_child(l)


func _build_hud() -> void:
	var cl := CanvasLayer.new()
	add_child(cl)
	_hud = Label.new()
	_hud.position = Vector2(14, 10)
	_hud.add_theme_font_size_override("font_size", 15)
	_hud.add_theme_color_override("font_outline_color", Color.BLACK)
	_hud.add_theme_constant_override("outline_size", 5)
	cl.add_child(_hud)


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_F1:
			_help = not _help
		KEY_F2:
			grass.visible = not grass.visible
		KEY_F3:
			scatter_root.visible = not scatter_root.visible
		KEY_F4:
			_soft_light = not _soft_light
			_build_light()
		KEY_F5:
			_refs.visible = not _refs.visible
		KEY_F6:
			terrain.set("show_autoshader", not bool(terrain.get("show_autoshader")))
		KEY_F7:
			_respawn()


func _process(delta: float) -> void:
	_t += delta
	if hero.global_position.y < -50.0:
		_respawn()
	if _bench_len > 0.0:
		_bench_tick(delta)
	if _views_dir != "":
		_help = false
		_views_tick()
	var fps := Engine.get_frames_per_second()
	var txt := "Protótipo visual — Vale (anime semi-realista)\n"
	txt += "FPS %d  (%.1f ms)   draw calls %d   objetos %d   triângulos %.2f M   VRAM %d MB\n" % [fps,
			1000.0 / maxf(fps, 1), Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1e6,
			Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0]
	var gs: Dictionary = grass.get("stats")
	txt += "grama %d tufos em %d blocos   Proton %d/%d prontos   luz: %s\n" % [gs.instances, gs.chunks,
			_scatters_done, _scatters_total, "suave" if _soft_light else "jogo"]
	var p := hero.global_position
	txt += "posição %.0f, %.1f, %.0f\n" % [p.x, p.y, p.z]
	if _help:
		txt += "\nWASD anda · Shift corre · Espaço pula · botão direito gira a câmera · roda = zoom\n"
		txt += "F2 grama · F3 árvores/pedras · F4 luz jogo/suave · F5 modelos antigos · F6 autoshader · F7 recomeçar · F1 esconde"
	_hud.text = txt


func _views_tick() -> void:
	if _t < 6.0:
		return
	if _view_i >= VIEWS.size():
		get_tree().quit()
		return
	var v: Array = VIEWS[_view_i]
	if _view_wait == 0:
		if _view_cam == null:
			_view_cam = Camera3D.new()
			_view_cam.fov = 60.0
			_view_cam.far = 650.0
			_view_cam.cull_mask &= ~hero.GRASS_LAYER
			add_child(_view_cam)
		_view_cam.global_transform = Transform3D(Basis(), v[0]).looking_at(v[1])
		_view_cam.current = true
		if v[2] != null:
			var p: Vector2 = v[2]
			hero.global_position = Vector3(p.x, _ground_y(p.x, p.y) + 0.05, p.y)
			hero.model.rotation.y = atan2(v[0].x - p.x, v[0].z - p.y)
	_view_wait += 1
	if _view_wait == 12:
		var img := get_viewport().get_texture().get_image()
		img.save_png(_views_dir.path_join("vista_%d_%s%s.png" % [_view_i, v[3], "_suave" if _soft_light else ""]))
		_view_i += 1
		_view_wait = 0


func _bench_tick(delta: float) -> void:
	# 5 s para o Proton e a grama terminarem; depois mede quadro a quadro
	if _t > 5.0:
		_frames.append(delta * 1000.0)
	if _shots_dir != "" and _t > 6.0 + _shot_i * (_bench_len / 4.0) and _shot_i < 4:
		var img := get_viewport().get_texture().get_image()
		img.save_png(_shots_dir.path_join("proto_%d%s.png" % [_shot_i, "_suave" if _soft_light else ""]))
		_shot_i += 1
	if _t < 5.0 + _bench_len:
		return
	var sorted := _frames.duplicate()
	sorted.sort()
	var avg := 0.0
	for f in _frames:
		avg += f
	avg /= maxf(_frames.size(), 1)
	var p99: float = sorted[int(sorted.size() * 0.99)] if sorted.size() > 0 else 0.0
	var worst: float = sorted[sorted.size() - 1] if sorted.size() > 0 else 0.0
	var gs: Dictionary = grass.get("stats")
	print("PROTO_BENCH quadros=%d media=%.2fms (%.0f fps) p99=%.2fms pior=%.2fms grama=%d tufos/%dms proton=%d/%d" % [
			_frames.size(), avg, 1000.0 / avg, p99, worst, gs.instances, gs.ms, _scatters_done, _scatters_total])
	var counts := []
	for s in scatter_root.get_children():
		var n := 0
		for mmi in s.find_children("*", "MultiMeshInstance3D", true, false):
			n += (mmi as MultiMeshInstance3D).multimesh.instance_count
		counts.append("%s=%d" % [s.name, n])
	print("PROTO_BENCH gpu=%s | %s" % [RenderingServer.get_video_adapter_name(), " ".join(counts)])
	print("PROTO_BENCH draw_calls=%d objetos=%d tris=%.2fM vram=%dMB" % [
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1e6,
			Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0])
	get_tree().quit()

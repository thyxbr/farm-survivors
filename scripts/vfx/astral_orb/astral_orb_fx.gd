class_name AstralOrbFX
extends RefCounted
## Efeitos do Orbe Astral (cajado, tecla 5; a habilidade em si é AstralOrbAbilities).
## O mago ergue o cajado, um orbe cresce na ponta, é arremessado em arco e estoura no chão.
## Tudo o que fica em pé ou voa é malha 3D pintada como desenho (três tons chapados + traço por casco invertido,
## shaders/astral_orb/astral_toon + astral_ink); só o que é chão é pintura deitada (astral_ground).
##   orb          o orbe em camadas: miolo branco, casca com manchas e buracos (orb_shell), casca interna girando ao
##                contrário, fios de água correndo na superfície (WaterRibbon), halo, cristas em arco, brilhos em
##                estrela, luz azul. `grow` 0..1 controla o tamanho
##   motes        lascas de luz puxadas para o orbe durante a carga
##   charge       fios de água subindo em espiral em volta do mago e entrando no orbe; pedrinhas levitando
##   bolt         o voo em arco até o alvo: leque de água no arranque, rastro de fios torcidos com linhas
##                tracejadas, anéis de vento, respingos e pedaços que se soltam no caminho
##   impact       o estouro: 1 quadro escuro + 2 claros; cúpula de energia em caroços (SmokeCluster) que nasce
##                branca/azul, esfria em fumaça subindo e se divide em fiapos; uma segunda nuvem que continua
##                subindo; riscos curtos; anel de choque deitado; rachaduras acesas; tufos de poeira rasteira em
##                caroços (duram mais que a luz) e 30 lascas de pedra
## Relógio de desenho: tudo que "ferve" muda em passos de 1/12 s (BOIL_FPS), como animação 2D.

const TOON := preload("res://shaders/astral_orb/astral_toon.gdshader")
const INK := preload("res://shaders/astral_orb/astral_ink.gdshader")
const SHELL := preload("res://shaders/astral_orb/orb_shell.gdshader")
const GROUND := preload("res://shaders/astral_orb/astral_ground.gdshader")
const HALO := preload("res://shaders/astral_orb/orb_halo.gdshader")
## fios de água: [miolo, corpo, borda]
const WATER := [Color(0.92, 0.99, 1.0), Color(0.3, 0.75, 1.0), Color(0.05, 0.2, 0.62)]
const WATER_DEEP := [Color(0.6, 0.88, 1.0), Color(0.12, 0.45, 0.95), Color(0.03, 0.08, 0.4)]
const CRACKS := preload("res://assets/vfx/worm/chao_rachado.png")

const BOIL_FPS := 12.0
## Paletas como se vê na tela (sRGB): [claro, cor, sombra]. Três tons, como pede a arte: branco, azul saturado,
## azul-escuro.
const ASTRAL := [Color(0.93, 0.98, 1.0), Color(0.18, 0.62, 1.0), Color(0.04, 0.1, 0.42)]
const DEEP := [Color(0.45, 0.78, 1.0), Color(0.1, 0.36, 0.9), Color(0.02, 0.05, 0.28)]
## poeira: cinza do chão puxado para o azul do orbe, mais escura que as bolhas de energia (não vira algodão)
const DUST := [Color(0.7, 0.68, 0.68), Color(0.45, 0.44, 0.5), Color(0.22, 0.21, 0.28)]
## cauda e pedaços do voo: só os tons claros (o azul-escuro fica no traço)
const TRAIL := [Color(0.95, 0.99, 1.0), Color(0.45, 0.8, 1.0), Color(0.12, 0.5, 1.0)]
const ROCK := [Color(0.82, 0.79, 0.74), Color(0.6, 0.57, 0.55), Color(0.34, 0.32, 0.34)]
## fumaça da energia que esfriou: azul-acinzentado, mais escura embaixo
const SMOKE := [Color(0.62, 0.67, 0.78), Color(0.36, 0.4, 0.52), Color(0.14, 0.15, 0.25)]
const LIGHT := Color(0.35, 0.65, 1.0)

## Chamado no quadro escuro e nos claros do impacto (o laboratório escurece/clareia a cena; no jogo seria o
## ambiente). Recebe -1 (escuro), +1 (claro) ou 0 (normal).
static var impact_frame_hook: Callable

static var _toon_mat: ShaderMaterial
static var _shell_mat: ShaderMaterial
static var _ground_mat: ShaderMaterial
static var _ball: SphereMesh
static var _rock: ArrayMesh
static var _shard: ArrayMesh
static var _quad: PlaneMesh


static func v(c: Color) -> Vector3:
	var l := c.srgb_to_linear()
	return Vector3(l.r, l.g, l.b)


static func _shared() -> void:
	if _toon_mat != null:
		return
	var ink := ShaderMaterial.new()
	ink.shader = INK
	ink.set_shader_parameter("width", 0.045)
	_toon_mat = ShaderMaterial.new()
	_toon_mat.shader = TOON
	_toon_mat.next_pass = ink
	_shell_mat = ShaderMaterial.new()
	_shell_mat.shader = SHELL
	_core_mat = StandardMaterial3D.new()
	_core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_core_mat.albedo_color = Color(1.0, 1.0, 1.0) * 1.6
	_halo_mat = ShaderMaterial.new()
	_halo_mat.shader = HALO
	_ground_mat = ShaderMaterial.new()
	_ground_mat.shader = GROUND
	_ground_mat.set_shader_parameter("cracks", CRACKS)
	_ball = SphereMesh.new()
	_ball.radius = 1.0
	_ball.height = 2.0
	_ball.radial_segments = 24
	_ball.rings = 12
	_quad = PlaneMesh.new()
	_quad.size = Vector2(2, 2)
	_rock = _rock_mesh()
	_shard = _shard_mesh()


## Malha com o material de desenho e a paleta `pal`.
static func toon(mesh: Mesh, pal: Array, seed := 0.0) -> MeshInstance3D:
	_shared()
	var n := MeshInstance3D.new()
	n.mesh = mesh
	n.material_override = _toon_mat
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.set_instance_shader_parameter("core", v(pal[0]))
	n.set_instance_shader_parameter("mid", v(pal[1]))
	n.set_instance_shader_parameter("shade", v(pal[2]))
	n.set_instance_shader_parameter("seed", seed if seed != 0.0 else randf() * 10.0)
	return n


static func ground_quad(mode: int, tint: Color, hot: Color) -> MeshInstance3D:
	_shared()
	var n := MeshInstance3D.new()
	n.mesh = _quad
	n.material_override = _ground_mat
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.set_instance_shader_parameter("mode", float(mode))
	n.set_instance_shader_parameter("tint", v(tint))
	n.set_instance_shader_parameter("hot", v(hot))
	n.set_instance_shader_parameter("seed", randf() * 10.0)
	return n


static func boil_at(t: float) -> float:
	return floor(t * BOIL_FPS)


# ------------------------------------------------------------------ malhas

## Pedra facetada: icosfera torta com normais chapadas.
static func _rock_mesh() -> ArrayMesh:
	var src := SphereMesh.new()
	src.radius = 1.0
	src.height = 2.0
	src.radial_segments = 6
	src.rings = 3
	var arr := src.get_mesh_arrays()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var bent := {}
	for i in verts.size():
		var key := verts[i].snapped(Vector3.ONE * 0.001)
		if not bent.has(key):
			bent[key] = verts[i] * Vector3(1.0, 0.7, 0.85) * rng.randf_range(0.8, 1.15)
	for i in idx:
		st.add_vertex(bent[verts[i].snapped(Vector3.ONE * 0.001)])
	st.generate_normals(true)
	st.index()
	return st.commit()


## Lasca de luz: losango alongado no eixo -Z (a ponta vai na frente).
static func _shard_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tip := Vector3(0, 0, -1)
	var tail := Vector3(0, 0, 0.6)
	var ring := [Vector3(0.18, 0, 0), Vector3(0, 0.18, 0), Vector3(-0.18, 0, 0), Vector3(0, -0.18, 0)]
	for i in 4:
		var a: Vector3 = ring[i]
		var b: Vector3 = ring[(i + 1) % 4]
		st.add_vertex(tip)
		st.add_vertex(b)
		st.add_vertex(a)
		st.add_vertex(tail)
		st.add_vertex(a)
		st.add_vertex(b)
	st.generate_normals()
	return st.commit()


## Crista em arco: tubo num pedaço de círculo de raio 1 no plano XZ, grosso no meio e afinando nas pontas.
static func arc_mesh(arc: float, thick: float, segs := 20) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := 6
	var rings: Array = []
	for i in segs + 1:
		var u := float(i) / segs
		var ang := (u - 0.5) * arc
		var c := Vector3(cos(ang), 0.0, sin(ang))
		var tang := Vector3(-sin(ang), 0.0, cos(ang))
		var r := thick * pow(sin(u * PI), 0.7) * (1.0 - 0.35 * u)   # a ponta da frente mais gorda
		var ring: Array = []
		for k in sides:
			var a := TAU * k / sides
			var off := (c * cos(a) + Vector3.UP * sin(a) * 0.55) * r
			ring.append(c + off)
		rings.append(ring)
	for i in segs:
		for k in sides:
			var a: Vector3 = rings[i][k]
			var b: Vector3 = rings[i][(k + 1) % sides]
			var c2: Vector3 = rings[i + 1][k]
			var d: Vector3 = rings[i + 1][(k + 1) % sides]
			st.add_vertex(a)
			st.add_vertex(c2)
			st.add_vertex(b)
			st.add_vertex(b)
			st.add_vertex(c2)
			st.add_vertex(d)
	st.generate_normals()
	return st.commit()


## Cauda: cone deitado no eixo +Z (base no orbe, ponta para trás), com a boca um pouco ondulada.
static func tail_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := 12
	var segs := 10
	for i in segs:
		for k in sides:
			var pts: Array = []
			for dd in [[0, 0], [1, 0], [0, 1], [1, 1]]:
				var u := float(i + dd[0]) / segs
				var a := TAU * (k + float(dd[1])) / sides
				var r := pow(1.0 - u, 1.4) * (1.0 + 0.12 * sin(a * 3.0 + u * 6.0))
				pts.append(Vector3(cos(a) * r, sin(a) * r, u * 1.0))
			st.add_vertex(pts[0])
			st.add_vertex(pts[2])
			st.add_vertex(pts[1])
			st.add_vertex(pts[1])
			st.add_vertex(pts[2])
			st.add_vertex(pts[3])
	st.generate_normals()
	return st.commit()


# ------------------------------------------------------------------ o orbe

class OrbNode extends Node3D:
	## Raio do orbe cheio (m) e quanto já cresceu (0..1).
	var radius := 0.55
	var grow := 1.0
	var spin_speed := 2.4
	var _t := 0.0
	var _core: MeshInstance3D
	var _shell: MeshInstance3D
	var _ink: MeshInstance3D
	var _crests: Array = []   # [{"node", "axis", "speed", "r"}]
	var _light: OmniLight3D
	var _inner: MeshInstance3D
	var _halo: MeshInstance3D
	var _wrap_acc := 0.0
	var _spark_acc := 0.0
	var _sparks: Array = []   # brilhos em estrela: [{"node", "t", "life", "s"}]
	## riscos de água correndo na superfície por segundo (com o orbe cheio)
	var wrap_rate := 70.0

	func _ready() -> void:
		AstralOrbFX._shared()
		_core = MeshInstance3D.new()
		_core.mesh = AstralOrbFX._ball
		_core.material_override = AstralOrbFX._core_mat
		_core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_core)
		_shell = MeshInstance3D.new()
		_shell.mesh = AstralOrbFX._ball
		_shell.material_override = AstralOrbFX._shell_mat
		_shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_shell.set_instance_shader_parameter("crest", AstralOrbFX.v(AstralOrbFX.ASTRAL[0]))
		_shell.set_instance_shader_parameter("mid", AstralOrbFX.v(AstralOrbFX.ASTRAL[1]))
		_shell.set_instance_shader_parameter("shade", AstralOrbFX.v(AstralOrbFX.ASTRAL[2]))
		_shell.set_instance_shader_parameter("seed", randf() * 10.0)
		add_child(_shell)
		# segunda casca por dentro, girando ao contrário e com mais buracos: dá profundidade (camadas de água)
		_inner = MeshInstance3D.new()
		_inner.mesh = AstralOrbFX._ball
		_inner.material_override = AstralOrbFX._shell_mat
		_inner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_inner.set_instance_shader_parameter("crest", AstralOrbFX.v(Color(1, 1, 1)))
		_inner.set_instance_shader_parameter("mid", AstralOrbFX.v(Color(0.55, 0.86, 1.0)))
		_inner.set_instance_shader_parameter("shade", AstralOrbFX.v(AstralOrbFX.ASTRAL[1]))
		_inner.set_instance_shader_parameter("seed", randf() * 10.0)
		_inner.set_instance_shader_parameter("gap", 0.55)
		_inner.set_instance_shader_parameter("dark_amt", 0.2)
		add_child(_inner)
		# halo de luz em faixas na borda
		_halo = MeshInstance3D.new()
		_halo.mesh = AstralOrbFX._ball
		_halo.material_override = AstralOrbFX._halo_mat
		_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_halo)
		# o traço de fora da casca: esfera um pouco maior, só as costas, azul-escuro
		_ink = AstralOrbFX.toon(AstralOrbFX._ball, AstralOrbFX.ASTRAL)
		_ink.material_override = AstralOrbFX._toon_mat.next_pass
		add_child(_ink)
		# cristas: arcos de tamanhos diferentes, em eixos tortos, girando em velocidades e sentidos diferentes
		var specs := AstralOrbFX.CREST_SPECS
		for i in specs.size():
			var s: Array = specs[i]
			var arc := AstralOrbFX.toon(AstralOrbFX.crest_arc(i, s[1], s[2]), AstralOrbFX.ASTRAL if i % 2 == 0 else AstralOrbFX.DEEP)
			var holder := Node3D.new()
			holder.basis = Basis(Vector3(randf() - 0.5, 0.6, randf() - 0.5).normalized().cross(Vector3.FORWARD).normalized(),
				randf_range(0.4, 1.2))
			add_child(holder)
			holder.add_child(arc)
			_crests.append({"node": arc, "holder": holder, "speed": float(s[3]), "r": float(s[0]), "phase": randf() * TAU})
		_light = OmniLight3D.new()
		_light.light_color = AstralOrbFX.LIGHT
		_light.omni_range = 5.0
		_light.shadow_enabled = false
		add_child(_light)
		_apply()

	func _process(delta: float) -> void:
		_t += delta
		_apply()
		var r := radius * clampf(grow, 0.0, 1.0)
		if r < 0.05:
			return
		# riscos de água correndo em volta da superfície, em todas as direções, dentro e um pouco fora da casca
		_wrap_acc += delta * wrap_rate * clampf(grow, 0.2, 1.0)
		while _wrap_acc >= 1.0:
			_wrap_acc -= 1.0
			# arco pronto (esfera de raio 1) girado para um lado qualquer e escalado no raio do orbe
			var rr := r * randf_range(1.03, 1.3)
			var bs := Basis.from_euler(Vector3(randf() * TAU, randf() * TAU, randf() * TAU)).scaled(Vector3.ONE * rr)
			var pal: Array = AstralOrbFX.WATER if randf() < 0.8 else AstralOrbFX.WATER_DEEP
			WaterRibbon.spawn(self, WaterRibbon.wrap_mesh(), Transform3D(bs, Vector3.ZERO), randf_range(0.22, 0.38),
				randf_range(0.5, 0.85), pal, randf_range(0.75, 1.3))
		# brilhos em estrela pipocando em volta
		_spark_acc += delta * 14.0 * grow
		while _spark_acc >= 1.0:
			_spark_acc -= 1.0
			var star := Node3D.new()
			for k in 2:
				var sh := AstralOrbFX.toon(AstralOrbFX._shard, [Color(1, 1, 1), Color(0.75, 0.93, 1.0), Color(0.3, 0.65, 1.0)])
				sh.set_instance_shader_parameter("glow", 0.8)
				sh.rotation = Vector3(0.0, 0.0, PI * 0.5 * k)
				sh.scale = Vector3(0.12, 0.12, 1.0)
				star.add_child(sh)
			add_child(star)
			star.position = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).normalized() * r * randf_range(1.3, 2.3)
			_sparks.append({"node": star, "t": 0.0, "life": randf_range(0.12, 0.22), "s": r * randf_range(0.18, 0.32)})
		var cam := get_viewport().get_camera_3d()
		for sp in _sparks.duplicate():
			sp.t += delta
			var n: Node3D = sp.node
			var u: float = sp.t / float(sp.life)
			if u >= 1.0:
				n.queue_free()
				_sparks.erase(sp)
				continue
			if cam:   # a estrela sempre de frente para a câmera
				n.look_at(cam.global_position, Vector3.UP)
			n.scale = Vector3.ONE * float(sp.s) * sin(u * PI)

	func _apply() -> void:
		var b := AstralOrbFX.boil_at(_t)
		var r := radius * clampf(grow, 0.0, 1.0)
		visible = r > 0.01
		_core.scale = Vector3.ONE * r * 0.62
		_shell.scale = Vector3.ONE * r
		_ink.scale = Vector3.ONE * r * 1.02
		_inner.scale = Vector3.ONE * r * 0.82
		_inner.set_instance_shader_parameter("spin", -b / AstralOrbFX.BOIL_FPS * spin_speed * 1.6)
		_inner.set_instance_shader_parameter("boil", b + 5.0)
		_halo.scale = Vector3.ONE * r * 1.3
		_halo.set_instance_shader_parameter("boil", b)
		_halo.set_instance_shader_parameter("amount", clampf(grow, 0.0, 1.0))
		# o desenho gira em passos (12 por segundo), não liso: parece animação desenhada
		_shell.set_instance_shader_parameter("spin", b / AstralOrbFX.BOIL_FPS * spin_speed)
		_shell.set_instance_shader_parameter("boil", b)
		for c in _crests:
			var n: MeshInstance3D = c.node
			n.scale = Vector3.ONE * r * float(c.r)
			n.rotation.y = float(c.phase) + b / AstralOrbFX.BOIL_FPS * float(c.speed)
			n.set_instance_shader_parameter("boil", b)
			# as cristas só aparecem com o orbe meio cheio, as de fora por último
			n.visible = grow > 0.25 + 0.12 * (float(c.r) - 1.2) * 3.0
		_light.light_energy = 2.5 * clampf(grow, 0.0, 1.0)


static var _ring_arcs: Array = []
static var _core_mat: StandardMaterial3D
static var _halo_mat: ShaderMaterial
## Cristas do orbe: [raio (x orbe), arco (rad), grossura, giro (rad/s)]
const CREST_SPECS := [[1.35, 2.3, 0.16, 3.4], [1.6, 1.7, 0.12, -2.6], [1.2, 1.4, 0.1, 4.6], [1.85, 1.1, 0.09, -1.9]]
static var _crest_arcs := {}


## Arco pronto de uma crista do orbe (feito uma vez por crista).
static func crest_arc(i: int, arc: float, thick: float) -> ArrayMesh:
	if not _crest_arcs.has(i):
		_crest_arcs[i] = arc_mesh(arc, thick)
	return _crest_arcs[i]


## Arcos prontos dos anéis de vento (feitos uma vez).
static func ring_arc() -> ArrayMesh:
	if _ring_arcs.is_empty():
		for i in 5:
			_ring_arcs.append(arc_mesh(2.0 + 0.35 * i, 0.05))
	return _ring_arcs.pick_random()


## Monta antes tudo o que o efeito usa (no jogo: ao carregar o mapa), para nada ser montado no meio da luta.
static func prewarm() -> void:
	_shared()
	ring_arc()
	for i in CREST_SPECS.size():
		crest_arc(i, CREST_SPECS[i][1], CREST_SPECS[i][2])
	WaterRibbon.prewarm()
	SmokeCluster.prewarm()


static func orb(parent: Node, radius := 0.55) -> OrbNode:
	var o := OrbNode.new()
	o.radius = radius
	parent.add_child(o)
	return o


# ------------------------------------------------------------------ carga: lascas puxadas

class MotesNode extends Node3D:
	var target: Node3D
	var life := 0.8
	var rate := 26.0
	var _t := 0.0
	var _acc := 0.0
	var _motes: Array = []   # [{"node", "from", "t", "dur"}]

	func _process(delta: float) -> void:
		_t += delta
		if _t < life:
			_acc += delta * rate
			while _acc >= 1.0:
				_acc -= 1.0
				_spawn()
		elif _motes.is_empty():
			queue_free()
			return
		if not is_instance_valid(target):   # o orbe sumiu (habilidade cancelada): as lascas somem junto
			for m in _motes:
				if is_instance_valid(m.node):
					m.node.queue_free()
			queue_free()
			return
		var c := target.global_position
		for m in _motes.duplicate():
			m.t += delta
			var u := clampf(m.t / m.dur, 0.0, 1.0)
			var n: MeshInstance3D = m.node
			var p: Vector3 = (m.from as Vector3).lerp(c, u * u)
			n.global_position = p
			var to := c - p
			if to.length() > 0.01:
				n.look_at(c, Vector3.UP if absf(to.normalized().y) < 0.95 else Vector3.RIGHT)
			n.scale = Vector3(0.07, 0.07, 0.07 + 0.35 * u)
			if u >= 1.0:
				n.queue_free()
				_motes.erase(m)

	func _spawn() -> void:
		var n := AstralOrbFX.toon(AstralOrbFX._shard, AstralOrbFX.ASTRAL)
		n.set_instance_shader_parameter("glow", 0.4)
		add_child(n)
		var d := Vector3(randf_range(-1, 1), randf_range(-0.6, 0.9), randf_range(-1, 1)).normalized()
		var from := target.global_position + d * randf_range(1.2, 2.1)
		_motes.append({"node": n, "from": from, "t": 0.0, "dur": randf_range(0.22, 0.34)})


static func motes(parent: Node, target: Node3D, life := 0.8) -> MotesNode:
	_shared()
	var m := MotesNode.new()
	m.target = target
	m.life = life
	parent.add_child(m)
	return m


# ------------------------------------------------------------------ carga: fios de água enchendo o orbe

## Enquanto carrega: fios de água sobem em espiral em volta do mago (`base`) e entram no orbe, cada vez mais e mais
## grossos conforme ele enche; pedrinhas do chão levitam girando em volta. `stop()` no arremesso: os fios param de
## nascer e as pedras caem.
class ChargeNode extends Node3D:
	var base: Node3D
	var orb_node: AstralOrbFX.OrbNode
	var rate := 34.0
	var _acc := 0.0
	var _stopped := false
	var _rocks: Array = []   # [{"node", "home", "lift", "t0", "spin", "vy", "fall"}]
	var _t := 0.0

	func _ready() -> void:
		for i in 14:
			var ang := randf() * TAU
			var d := randf_range(0.8, 1.9)
			var r := AstralOrbFX.toon(AstralOrbFX._rock, AstralOrbFX.ROCK)
			var sz := randf_range(0.1, 0.2)
			r.scale = Vector3.ONE * sz
			add_child(r)
			var home := base.global_position + Vector3(cos(ang) * d, sz * 0.5, sin(ang) * d)
			r.global_position = home
			_rocks.append({"node": r, "home": home, "lift": randf_range(0.3, 1.3), "t0": randf_range(0.0, 0.35),
				"spin": Vector3(randf(), randf(), randf()) * 3.0, "vy": 0.0, "fall": false, "rest": home.y})

	func stop() -> void:
		_stopped = true
		for rk in _rocks:
			rk.fall = true

	func _process(delta: float) -> void:
		_t += delta
		var g: float = orb_node.grow if is_instance_valid(orb_node) else 0.0
		if not _stopped and is_instance_valid(orb_node) and is_instance_valid(base):
			_acc += delta * rate * (0.4 + 0.6 * g)
			while _acc >= 1.0:
				_acc -= 1.0
				# espiral pronta (origem -> (0,1,0)) levada do pé do mago até o orbe, girada num ângulo qualquer
				var xf := WaterRibbon.spiral_xform(base.global_position, orb_node.global_position, randf() * TAU)
				var pal: Array = AstralOrbFX.WATER if randf() < 0.7 else AstralOrbFX.WATER_DEEP
				WaterRibbon.spawn(self, WaterRibbon.spiral_mesh(), global_transform.affine_inverse() * xf, randf_range(0.3, 0.45),
					randf_range(0.35, 0.6), pal, randf_range(0.8, 1.6) * (0.6 + 0.8 * g))
		var all_down := true
		for rk in _rocks:
			var n: MeshInstance3D = rk.node
			n.rotation += (rk.spin as Vector3) * delta
			if rk.fall:
				rk.vy -= 14.0 * delta
				n.global_position.y = maxf(n.global_position.y + float(rk.vy) * delta, float(rk.rest))
				if n.global_position.y > float(rk.rest) + 0.01:
					all_down = false
			else:
				all_down = false
				var u := clampf((_t - float(rk.t0)) / 0.6, 0.0, 1.0)
				var home: Vector3 = rk.home
				# sobe devagar, oscila e é puxada um pouco para o mago
				var pull := (base.global_position - home) * 0.15 * u if is_instance_valid(base) else Vector3.ZERO
				n.global_position = home + pull + Vector3.UP * (float(rk.lift) * u * u * (3.0 - 2.0 * u) + 0.05 * sin(_t * 6.0 + float(rk.lift) * 9.0))
		if _stopped and all_down and _t > 0.0:
			# deixa as pedras no chão mais um pouco e some
			_rocks_linger(delta)

	var _linger := 0.0

	func _rocks_linger(delta: float) -> void:
		_linger += delta
		if _linger > 0.8 and get_child_count() <= _rocks.size():
			queue_free()


static func charge(parent: Node, base: Node3D, orb_node: OrbNode) -> ChargeNode:
	var c := ChargeNode.new()
	c.base = base
	c.orb_node = orb_node
	parent.add_child(c)
	return c


# ------------------------------------------------------------------ chão aceso embaixo do orbe

class GlowNode extends Node3D:
	var follow: Node3D
	var amount := 1.0
	var _q: MeshInstance3D
	var _t := 0.0

	func _ready() -> void:
		_q = AstralOrbFX.ground_quad(0, AstralOrbFX.ASTRAL[1], AstralOrbFX.ASTRAL[0])
		add_child(_q)

	func _process(delta: float) -> void:
		_t += delta
		if is_instance_valid(follow):
			var p := follow.global_position
			global_position = Vector3(p.x, 0.02, p.z)
			var h := maxf(p.y, 0.3)
			var s: float = clampf(2.6 / h, 0.6, 2.2) * (follow as Node3D).scale.x
			if follow is AstralOrbFX.OrbNode:
				s *= (follow as AstralOrbFX.OrbNode).grow
			_q.scale = Vector3.ONE * maxf(s, 0.01) * 1.4
			_q.set_instance_shader_parameter("amount", amount * clampf(3.2 / h, 0.2, 1.0))
		else:   # o orbe estourou: o chão aceso apaga em 0,1 s e vai embora
			amount -= get_process_delta_time() * 10.0
			_q.set_instance_shader_parameter("amount", maxf(amount, 0.0) * 0.3)
			if amount <= 0.0:
				queue_free()
		_q.set_instance_shader_parameter("boil", AstralOrbFX.boil_at(_t))


static func ground_glow(parent: Node, follow: Node3D) -> GlowNode:
	var g := GlowNode.new()
	g.follow = follow
	parent.add_child(g)
	return g


# ------------------------------------------------------------------ voo

class BoltNode extends Node3D:
	var from := Vector3.ZERO
	var to := Vector3.ZERO
	var arc_h := 2.0
	var dur := 0.55
	var orb_node: AstralOrbFX.OrbNode
	var on_land: Callable
	var _t := 0.0
	var _landed := false
	var _bits: Array = []   # pedaços que se soltam: [{"node", "t", "vel"}]
	var _drop_acc := 0.0
	var _last := Vector3.ZERO
	var _strands: Array[MeshInstance3D] = []
	const TRAIL_SPAN := 0.45   ## quanto do caminho o rastro cobre atrás do orbe (0..1)
	var _ring_acc := 0.0
	var _rings: Array = []   # anéis de vento: [{"node", "t", "life", "s"}]
	var _stream_acc := 0.0

	func _ready() -> void:
		_last = from
		# arranque: um leque de fios de água espirra para trás e para os lados de onde o orbe sai
		var dir := (to - from)
		dir.y = 0.0
		dir = dir.normalized() if dir.length() > 0.01 else Vector3.FORWARD
		var rr0: float = orb_node.radius if is_instance_valid(orb_node) else 0.5
		for i in 12:
			var side := dir.cross(Vector3.UP).normalized().rotated(dir, TAU * i / 12.0 + randf_range(-0.2, 0.2))
			WaterRibbon.spawn(get_parent(), WaterRibbon.splash_mesh(), _splash_xform(from, side, -dir, rr0 * randf_range(1.0, 1.5)),
				randf_range(0.2, 0.3), 0.7, AstralOrbFX.WATER if i % 3 else AstralOrbFX.WATER_DEEP, randf_range(0.9, 1.3))
		# rastro: um fio grosso no centro, três fios de água torcidos em volta (hélice que abre no rabo) e duas
		# linhas tracejadas paralelas, como riscos de velocidade
		var r: float = orb_node.radius if is_instance_valid(orb_node) else 0.5
		# o caminho todo é conhecido: os fios são feitos uma vez ao longo dele e o shader mostra só o trecho atrás
		var pts := PackedVector3Array()
		var us := PackedFloat32Array()
		for k in 49:
			var uu := float(k) / 48.0
			pts.append(point(uu))
			us.append(uu)
		_strands = WaterRibbon.path_strands(get_parent(), pts, us, [
			{"radius": r * 0.42, "pal": AstralOrbFX.WATER, "glow": 0.35},
			{"radius": r * 0.12, "pal": AstralOrbFX.WATER, "twist": 3.5, "offset": r * 1.1, "phase": 0.0},
			{"radius": r * 0.1, "pal": AstralOrbFX.WATER_DEEP, "twist": 3.5, "offset": r * 1.1, "phase": TAU / 3.0},
			{"radius": r * 0.09, "pal": AstralOrbFX.WATER, "twist": -2.6, "offset": r * 1.4, "phase": 2.0 * TAU / 3.0},
			{"radius": r * 0.07, "pal": AstralOrbFX.WATER, "offset": r * 1.9, "side": Vector2(0.8, 0.6), "dash": 20.0, "glow": 0.6},
			{"radius": r * 0.06, "pal": AstralOrbFX.WATER_DEEP, "offset": r * 2.1, "side": Vector2(-0.9, -0.3), "dash": 16.0, "glow": 0.6},
		], TRAIL_SPAN)

	## Respingo pronto posto em `at`: sai para `side`, curva para `back`, no tamanho `sz`.
	func _splash_xform(at: Vector3, side: Vector3, back: Vector3, sz: float) -> Transform3D:
		var x := side.normalized()
		var z := (back - x * back.dot(x)).normalized()
		var y := z.cross(x)
		return Transform3D(Basis(x, y, z).scaled(Vector3.ONE * sz), at)

	func point(u: float) -> Vector3:
		return from.lerp(to, u) + Vector3.UP * arc_h * 4.0 * u * (1.0 - u)

	func _process(delta: float) -> void:
		_t += delta
		var u := clampf(_t / dur, 0.0, 1.0)
		var p := point(u)
		if is_instance_valid(orb_node):
			orb_node.global_position = p
		var vel := (p - _last) / maxf(delta, 0.0001)
		_last = p
		# o trecho visível do rastro acompanha o orbe; depois do impacto ele escorrega para o fim e some
		var head := u if not _landed else 1.0 + (_t - dur) / 0.2 * TRAIL_SPAN
		for st in _strands:
			if is_instance_valid(st):
				st.set_instance_shader_parameter("head", head)
		if _landed and head > 1.0 + TRAIL_SPAN:
			for st in _strands:
				if is_instance_valid(st):
					st.queue_free()
			_strands.clear()
		# anéis de vento: meio-anel em pé, perpendicular ao voo, nasce no orbe, abre e fica para trás se desfazendo
		var rad: float = orb_node.radius if is_instance_valid(orb_node) else 0.5
		_ring_acc += delta * 11.0
		while _ring_acc >= 1.0 and u < 1.0 and vel.length() > 0.1:
			_ring_acc -= 1.0
			var ring := AstralOrbFX.toon(AstralOrbFX.ring_arc(), AstralOrbFX.TRAIL)
			ring.set_instance_shader_parameter("glow", 0.4)
			ring.set_instance_shader_parameter("hole_scale", 2.5)
			var holder := Node3D.new()
			get_parent().add_child(holder)
			holder.global_position = p - vel.normalized() * rad * 0.6
			holder.look_at(holder.global_position + vel, Vector3.UP)
			holder.add_child(ring)
			ring.rotation = Vector3(PI * 0.5, 0.0, randf() * TAU)   # arco (plano XZ) em pé, de frente para o voo
			_rings.append({"node": holder, "ring": ring, "t": 0.0, "life": randf_range(0.18, 0.28), "s": rad * randf_range(0.8, 1.1)})
		for rg in _rings.duplicate():
			rg.t += delta
			var h: Node3D = rg.node
			var ru: float = rg.t / float(rg.life)
			if ru >= 1.0 or not is_instance_valid(h):
				if is_instance_valid(h):
					h.queue_free()
				_rings.erase(rg)
				continue
			h.scale = Vector3.ONE * float(rg.s) * (1.0 + 0.9 * ru)
			(rg.ring as MeshInstance3D).set_instance_shader_parameter("erode", clampf((ru - 0.3) / 0.7, 0.0, 1.0))
		# respingos: fios curtos de água que saem para os lados e para trás da cabeça do orbe
		_stream_acc += delta * 40.0
		while _stream_acc >= 1.0 and u < 1.0 and vel.length() > 0.1:
			_stream_acc -= 1.0
			var back := -vel.normalized()
			var side := back.cross(Vector3.UP).normalized().rotated(back, randf() * TAU)
			WaterRibbon.spawn(get_parent(), WaterRibbon.splash_mesh(), _splash_xform(p, side, back, rad), randf_range(0.14, 0.22), 0.6,
				AstralOrbFX.WATER if randf() < 0.6 else AstralOrbFX.WATER_DEEP, randf_range(0.7, 1.15))
		# pedaços soltando da cauda, cada um somindo no seu tempo
		_drop_acc += delta * 30.0
		while _drop_acc >= 1.0 and u < 1.0:
			_drop_acc -= 1.0
			# fiapo de caroços: nasce quente (claro) e esfria em azul, se desfaz sozinho
			var life := randf_range(0.3, 0.5)
			var b := SmokeCluster.cloud(get_parent(), "wisp", 18, randi() % 6, AstralOrbFX.TRAIL, AstralOrbFX.SMOKE, life,
				{"cool_at": 0.35, "rise": 0.4, "spread": 0.3, "detach_at": 0.15, "grow_time": 0.15})
			b.global_position = p - vel.normalized() * randf_range(0.3, 1.4) + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 0.35
			b.scale = Vector3.ONE * randf_range(0.14, 0.26)
			_bits.append({"node": b, "vel": vel * 0.08 + Vector3(randf() - 0.5, randf() * 0.6, randf() - 0.5)})
		for b in _bits.duplicate():
			if not is_instance_valid(b.node):
				_bits.erase(b)
				continue
			(b.node as Node3D).global_position += (b.vel as Vector3) * delta
		if u >= 1.0 and not _landed:
			_landed = true
			if on_land.is_valid():
				on_land.call(to)
			if is_instance_valid(orb_node):
				orb_node.queue_free()
		if _landed and _bits.is_empty() and _rings.is_empty() and _strands.is_empty():
			queue_free()


static func bolt(parent: Node, orb_node: OrbNode, to: Vector3, dur := 0.55, arc_h := 1.6, on_land := Callable()) -> BoltNode:
	var b := BoltNode.new()
	b.from = orb_node.global_position
	b.to = to
	b.dur = dur
	b.arc_h = arc_h
	b.orb_node = orb_node
	b.on_land = on_land
	parent.add_child(b)
	return b


# ------------------------------------------------------------------ impacto

class ImpactNode extends Node3D:
	var size := 1.0
	var side := 0.0           ## lado (rad, no chão) onde a poeira sai mais grossa
	var _t := 0.0
	var _frame := 0
	var _dark: MeshInstance3D
	var _flash: MeshInstance3D
	var _dome: SmokeCluster.CloudNode
	var _column: SmokeCluster.CloudNode
	var _dust: Array = []     # tufos de poeira rasteira: [{"node", "dir", "dist", "t0"}]
	var _rocks: Array = []
	var _streaks: Array = []
	var _ring: MeshInstance3D
	var _glow: MeshInstance3D
	var _mark: MeshInstance3D
	var _light: OmniLight3D

	func _ready() -> void:
		AstralOrbFX._shared()
		var s := size
		# quadro escuro: silhueta azul-escura cheia
		_dark = AstralOrbFX.toon(AstralOrbFX._ball, [AstralOrbFX.ASTRAL[2], AstralOrbFX.ASTRAL[2], AstralOrbFX.ASTRAL[2]])
		_dark.scale = Vector3(1.6, 1.25, 1.6) * s
		_dark.position.y = 0.6 * s
		add_child(_dark)
		# quadros claros: bola branca
		_flash = MeshInstance3D.new()
		_flash.mesh = AstralOrbFX._ball
		var fm := StandardMaterial3D.new()
		fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fm.albedo_color = Color(1.25, 1.35, 1.45)
		_flash.material_override = fm
		_flash.scale = Vector3(1.7, 1.35, 1.7) * s
		_flash.position.y = 0.7 * s
		_flash.visible = false
		add_child(_flash)
		# cúpula de energia em caroços: nasce quente (branco/azul), esfria em fumaça azul-acinzentada subindo, os
		# caroços de fora se soltam primeiro
		_dome = SmokeCluster.cloud(self, "dome", 150, randi() % 4, AstralOrbFX.ASTRAL, AstralOrbFX.SMOKE, 1.7,
			{"cool_at": 0.2, "rise": 0.85, "spread": 0.35, "detach_at": 0.28, "grow_time": 0.06})
		_dome.scale = Vector3(2.1, 1.6, 2.1) * s
		_dome.position.y = 0.95 * s
		_dome.visible = false
		# riscos curtos: direção do golpe, somem primeiro
		for i in 14:
			var ang := randf() * TAU
			var dir := Vector3(cos(ang), randf_range(0.05, 0.7), sin(ang)).normalized()
			var st := AstralOrbFX.toon(AstralOrbFX._shard, AstralOrbFX.ASTRAL)
			st.set_instance_shader_parameter("glow", 0.5)
			add_child(st)
			_streaks.append({"node": st, "dir": dir, "speed": randf_range(9.0, 15.0) * s, "life": randf_range(0.12, 0.2)})
		# poeira rasteira: tufos de caroços, mais grossos do lado `side`, rolam para fora e ficam mais que a luz
		for i in 10:
			var ang := TAU * i / 10.0 + randf_range(-0.25, 0.25)
			var bias := 0.5 + 0.5 * cos(ang - side)
			var c := SmokeCluster.cloud(self, "puff", 75, 10 + (i % 5), AstralOrbFX.DUST, AstralOrbFX.DUST,
				randf_range(1.3, 1.7), {"cool_at": -1.0, "rise": 0.7, "spread": 0.8, "detach_at": 0.3, "grow_time": 0.1})
			var sc := randf_range(0.45, 0.65) * s * (0.75 + 0.6 * bias)
			c.scale = Vector3(sc * 1.2, sc * 0.8, sc * 1.2)
			c.rotation.y = randf() * TAU
			c.visible = false
			_dust.append({"node": c, "dir": Vector3(cos(ang), 0.0, sin(ang)), "t0": randf_range(0.04, 0.12),
				"dist": randf_range(1.8, 2.9) * s * (0.8 + 0.4 * bias), "h": sc * 0.55})
		# destroços: muitas lascas pequenas, a maioria sobe reta, algumas voam para os lados
		for i in 30:
			var ang := randf() * TAU
			var node := AstralOrbFX.toon(AstralOrbFX._rock, AstralOrbFX.ROCK)
			node.scale = Vector3.ONE * randf_range(0.035, 0.11) * s
			add_child(node)
			var out := randf_range(0.4, 1.2) if i < 20 else randf_range(2.5, 4.5)
			node.position = Vector3(cos(ang), 0.15, sin(ang)) * randf_range(0.1, 0.8) * s
			_rocks.append({"node": node, "vel": Vector3(cos(ang) * out, randf_range(4.5, 9.0), sin(ang) * out) * sqrt(s),
				"spin": Vector3(randf(), randf(), randf()) * 11.0, "t0": randf_range(0.03, 0.12), "landed": false})
		# chão: anel de choque, chão aceso e marca do impacto
		_ring = AstralOrbFX.ground_quad(1, AstralOrbFX.ASTRAL[1], AstralOrbFX.ASTRAL[0])
		_ring.set_instance_shader_parameter("seed", side / TAU)
		_ring.position.y = 0.03
		_ring.scale = Vector3.ONE * 4.2 * s
		add_child(_ring)
		_glow = AstralOrbFX.ground_quad(0, AstralOrbFX.ASTRAL[1], AstralOrbFX.ASTRAL[0])
		_glow.position.y = 0.02
		_glow.scale = Vector3.ONE * 3.0 * s
		add_child(_glow)
		_mark = AstralOrbFX.ground_quad(2, AstralOrbFX.ASTRAL[1], AstralOrbFX.ASTRAL[0])
		_mark.position.y = 0.025
		_mark.rotation.y = randf() * TAU
		_mark.scale = Vector3.ONE * 2.1 * s
		add_child(_mark)
		_light = OmniLight3D.new()
		_light.light_color = AstralOrbFX.LIGHT
		_light.omni_range = 9.0 * s
		_light.position.y = 1.2 * s
		add_child(_light)
		_step(0.0)

	func _process(delta: float) -> void:
		_frame += 1
		_t += delta
		_step(delta)

	func _step(delta: float) -> void:
		var t := _t
		var b := AstralOrbFX.boil_at(t)
		# impacto em quadros (não em tempo): 1 escuro, 2 claros
		_dark.visible = _frame == 0
		_flash.visible = _frame == 1 or _frame == 2
		if AstralOrbFX.impact_frame_hook.is_valid():
			AstralOrbFX.impact_frame_hook.call(-1 if _frame == 0 else (1 if _frame <= 2 else 0))
		if _frame <= 2 and is_instance_valid(_dome):
			_dome.visible = _frame >= 1
		# a coluna: um segundo cúmulo menor que sobe do topo um pouco depois (a fumaça que continua subindo)
		if _column == null and t > 0.12:
			_column = SmokeCluster.cloud(self, "dome", 110, 7 + randi() % 3, AstralOrbFX.DEEP, AstralOrbFX.SMOKE, 1.9,
				{"cool_at": 0.12, "rise": 1.6, "spread": 0.25, "detach_at": 0.3, "grow_time": 0.1})
			_column.scale = Vector3(1.3, 0.95, 1.3) * size
			_column.position = Vector3(0.45 * cos(side + 2.0), 1.5 * size, 0.45 * sin(side + 2.0))
		for s in _streaks:
			var n: MeshInstance3D = s.node
			var u: float = t / float(s.life)
			n.visible = u < 1.0 and _frame > 0
			if not n.visible:
				continue
			var dir: Vector3 = s.dir
			n.position = Vector3.UP * 0.4 * size + dir * float(s.speed) * t
			n.look_at(n.global_position + dir, Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT)
			n.scale = Vector3(0.06, 0.06, 0.6 * (1.0 - u) + 0.1) * size
		for d in _dust:
			if not is_instance_valid(d.node):
				continue
			var n: Node3D = d.node
			var lt: float = t - float(d.t0)
			n.visible = lt > 0.0
			var go := 1.0 - pow(1.0 - clampf(lt / 0.9, 0.0, 1.0), 2.5)   # rola rápido e freia
			var dir: Vector3 = d.dir
			n.position = dir * (0.7 * size + float(d.dist) * go) + Vector3.UP * float(d.h)
		for r in _rocks:
			var n: MeshInstance3D = r.node
			var lt: float = t - float(r.t0)
			n.visible = lt > 0.0 and t < 1.9
			if lt <= 0.0 or r.landed:
				continue
			r.vel += Vector3.DOWN * 16.0 * delta
			n.position += (r.vel as Vector3) * delta
			n.rotation += (r.spin as Vector3) * delta
			if n.position.y < 0.04 and r.vel.y < 0.0:
				n.position.y = 0.04
				r.landed = true
		var ru := clampf(t / 0.35, 0.0, 1.0)
		_ring.visible = _frame > 0 and ru < 1.0
		_ring.set_instance_shader_parameter("radius", 0.08 + 0.85 * (1.0 - pow(1.0 - ru, 2.0)))
		_ring.set_instance_shader_parameter("thick", 0.16 * (1.0 - ru) + 0.03)
		_ring.set_instance_shader_parameter("amount", 1.0 - ru * ru)
		_ring.set_instance_shader_parameter("boil", b)
		_glow.set_instance_shader_parameter("amount", clampf(1.0 - t / 0.3, 0.0, 1.0) * 1.6)
		_glow.set_instance_shader_parameter("boil", b)
		_mark.visible = t > 0.04
		_mark.set_instance_shader_parameter("amount", clampf(1.0 - (t - 0.8) / 1.2, 0.0, 1.0) * 0.8)
		_light.light_energy = 9.0 * clampf(1.0 - t / 0.3, 0.0, 1.0) if _frame > 0 else 0.0
		if t > 2.6:
			if AstralOrbFX.impact_frame_hook.is_valid():
				AstralOrbFX.impact_frame_hook.call(0)
			queue_free()


static func impact(parent: Node, pos: Vector3, size := 1.0, side := 0.0) -> ImpactNode:
	var n := ImpactNode.new()
	n.size = size
	n.side = side
	parent.add_child(n)
	n.global_position = pos
	return n

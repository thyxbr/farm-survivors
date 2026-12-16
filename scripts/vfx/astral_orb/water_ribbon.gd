class_name WaterRibbon
extends RefCounted
## Orbe Astral: fios de água/energia como tubos finos ao longo de curvas 3D
## (shaders/astral_orb/water_ribbon.gdshader). Um trecho corre pela curva e afina nas pontas.
## Custo: nenhuma malha é feita durante o efeito. Cada família de fio tem algumas variações feitas uma vez numa
## forma padrão (prewarm) e cada fio novo só gira/escala a sua; o rastro do voo é feito uma vez ao longo do arco
## inteiro e o shader mostra só o trecho atrás do orbe.
##   tube         malha do tubo para uma lista de pontos (UV.x = posição ao longo, CUSTOM0 = centro)
##   wrap_mesh    variação de arco em volta de uma esfera de raio 1 (os riscos correndo no orbe)
##   spiral_mesh  variação de espiral da origem até (0, 1, 0) (os fios subindo em volta do mago até o orbe)
##   splash_mesh  variação de respingo: sai em +X e se curva para +Z (para trás), caindo um pouco
##   spawn        põe um fio com uma malha pronta e uma transformação e o toca uma vez
##   path_strands fios do rastro ao longo de um caminho inteiro (centro, hélices, tracejados)

const SHADER := preload("res://shaders/astral_orb/water_ribbon.gdshader")
const VARIANTS := 10

static var _mat: ShaderMaterial
static var _cache := {}   # família -> Array[ArrayMesh]


static func material() -> ShaderMaterial:
	if _mat == null:
		_mat = ShaderMaterial.new()
		_mat.shader = SHADER
	return _mat


## Tubo de raio `radius` pelos `points`. `us` (opcional) dá a posição de cada ponto ao longo (0..1); sem ela,
## proporcional ao comprimento.
static func tube(points: PackedVector3Array, radius: float, sides := 6, us := PackedFloat32Array()) -> ArrayMesh:
	var n := points.size()
	if n < 2:
		return null
	if us.size() != n:
		us = PackedFloat32Array()
		us.resize(n)
		var acc := 0.0
		for i in range(1, n):
			acc += points[i].distance_to(points[i - 1])
			us[i] = acc
		for i in n:
			us[i] /= maxf(acc, 0.0001)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cust := PackedFloat32Array()
	verts.resize(n * sides)
	norms.resize(n * sides)
	uvs.resize(n * sides)
	cust.resize(n * sides * 4)
	# referencial transportado ao longo da curva (sem torção brusca)
	var t0 := (points[1] - points[0]).normalized()
	var nrm := t0.cross(Vector3.UP if absf(t0.y) < 0.9 else Vector3.RIGHT).normalized()
	for i in n:
		var tang := (points[mini(i + 1, n - 1)] - points[maxi(i - 1, 0)]).normalized()
		nrm = (nrm - tang * nrm.dot(tang)).normalized()
		var bin := tang.cross(nrm)
		var c := points[i]
		for k in sides:
			var a := TAU * k / sides
			var d := nrm * cos(a) + bin * sin(a)
			var vi := i * sides + k
			verts[vi] = c + d * radius
			norms[vi] = d
			uvs[vi] = Vector2(us[i], float(k) / sides)
			cust[vi * 4] = c.x
			cust[vi * 4 + 1] = c.y
			cust[vi * 4 + 2] = c.z
	var idx := PackedInt32Array()
	idx.resize((n - 1) * sides * 6)
	var w := 0
	for i in n - 1:
		for k in sides:
			var a0 := i * sides + k
			var a1 := i * sides + (k + 1) % sides
			var b0 := a0 + sides
			var b1 := a1 + sides
			for q in [a0, b0, a1, a1, b0, b1]:
				idx[w] = q
				w += 1
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_CUSTOM0] = cust
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
		Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return m


## Arco em volta da esfera de centro `c` e raio `r`, no plano perpendicular a `axis`, do ângulo `a0` por `arc` rad.
## Uma leve espiral (`climb`) tira o arco do círculo perfeito.
static func sphere_arc(c: Vector3, r: float, axis: Vector3, a0: float, arc: float, climb := 0.15, steps := 18) -> PackedVector3Array:
	var ax := axis.normalized()
	var u := ax.cross(Vector3.UP if absf(ax.y) < 0.9 else Vector3.RIGHT).normalized()
	var v := ax.cross(u)
	var pts := PackedVector3Array()
	for i in steps + 1:
		var t := float(i) / steps
		var a := a0 + arc * t
		var p := (u * cos(a) + v * sin(a)) * cos(climb * (t - 0.5)) + ax * sin(climb * (t - 0.5))
		pts.append(c + p.normalized() * r)
	return pts


## Sobe em espiral em volta de `base` e entra em `target`. `turns` voltas, começando no raio `r0` e na altura `h0`
## acima da base, no ângulo `a0`.
static func spiral_in(base: Vector3, target: Vector3, r0: float, h0: float, a0: float, turns: float, steps := 28) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var start := base + Vector3.UP * h0
	for i in steps + 1:
		var t := float(i) / steps
		var e := t * t * (3.0 - 2.0 * t)
		var c := start.lerp(target, e)
		var a := a0 + turns * TAU * t
		var r := r0 * pow(1.0 - t, 1.15)
		pts.append(c + Vector3(cos(a), 0.0, sin(a)) * r + Vector3.UP * sin(t * PI) * 0.12)
	return pts


static func _family(key: String) -> Array:
	if _cache.has(key):
		return _cache[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var out: Array = []
	for i in VARIANTS:
		match key:
			"wrap":
				out.append(tube(sphere_arc(Vector3.ZERO, 1.0, Vector3.UP, 0.0, rng.randf_range(2.2, 4.2), rng.randf_range(-0.7, 0.7), 26), 0.085))
			"spiral":
				var turns := rng.randf_range(0.7, 1.5) * (1.0 if i % 2 == 0 else -1.0)
				out.append(tube(spiral_in(Vector3.ZERO, Vector3.UP, rng.randf_range(0.45, 0.8), rng.randf_range(0.0, 0.45), 0.0, turns), 0.017))
			"splash":
				var pts := PackedVector3Array()
				var bend := rng.randf_range(0.4, 0.8)
				var drop := rng.randf_range(0.0, 0.5)
				for k in 10:
					var kk := float(k) / 9.0
					pts.append(Vector3(0.9 + bend * kk + 0.5 * kk * kk, -drop * kk * kk, 3.0 * kk))
				out.append(tube(pts, 0.085))
	_cache[key] = out
	return out


static func wrap_mesh() -> ArrayMesh:
	return _family("wrap").pick_random()


static func spiral_mesh() -> ArrayMesh:
	return _family("spiral").pick_random()


static func splash_mesh() -> ArrayMesh:
	return _family("splash").pick_random()


## Faz todas as variações agora (no jogo: ao carregar o mapa), para nada ser montado durante o efeito.
static func prewarm() -> void:
	for k in ["wrap", "spiral", "splash"]:
		_family(k)


## Transformação que leva a espiral padrão (origem -> (0,1,0)) de `base` até `target`, girada `spin` rad no eixo.
static func spiral_xform(base: Vector3, target: Vector3, spin: float) -> Transform3D:
	var d := target - base
	var l := maxf(d.length(), 0.01)
	var y := d / l
	var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	var z := x.cross(y)
	var b := Basis(x, y, z).rotated(y, spin)
	return Transform3D(b.scaled(Vector3.ONE * l), base)


static func paint(n: GeometryInstance3D, core: Color, body: Color, edge: Color) -> void:
	n.set_instance_shader_parameter("core", AstralOrbFX.v(core))
	n.set_instance_shader_parameter("body", AstralOrbFX.v(body))
	n.set_instance_shader_parameter("edge", AstralOrbFX.v(edge))


## Trecho que corre pela curva uma vez em `life` segundos e se solta.
class StreamNode extends MeshInstance3D:
	var life := 0.4
	var span := 0.45
	var _t := 0.0

	func _ready() -> void:
		material_override = WaterRibbon.material()
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		extra_cull_margin = 3.0
		set_instance_shader_parameter("len", span)
		set_instance_shader_parameter("head", 0.0)

	func _process(delta: float) -> void:
		_t += delta
		var u := _t / life
		# a cabeça corre de 0 até passar do fim, levando o rabo junto; desacelera um pouco no fim
		var e := 1.0 - pow(1.0 - clampf(u, 0.0, 1.0), 1.6)
		set_instance_shader_parameter("head", e * (1.0 + span))
		if u >= 1.0:
			queue_free()


## Toca um fio com a malha pronta `mesh` posta em `xform` (no espaço de `parent`).
static func spawn(parent: Node, mesh: ArrayMesh, xform: Transform3D, life: float, span: float, pal: Array, width := 1.0) -> StreamNode:
	var s := StreamNode.new()
	s.mesh = mesh
	s.life = life
	s.span = span
	s.transform = xform
	parent.add_child(s)
	s.set_instance_shader_parameter("width", width)
	paint(s, pal[0], pal[1], pal[2])
	return s


## Fios do rastro ao longo do caminho `pts` (no mundo; posição ao longo em `us`). Cada fio é feito uma vez; quem
## usa move o trecho visível com o parâmetro "head". strands: [{"radius", "pal", "offset", "twist" (voltas no
## caminho todo), "phase", "side" (Vector2 fixo no plano normal), "dash", "glow"}].
static func path_strands(parent: Node, pts: PackedVector3Array, us: PackedFloat32Array, strands: Array, span: float) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var n := pts.size()
	for s in strands:
		var p2 := PackedVector3Array()
		var off := float(s.get("offset", 0.0))
		var twist := float(s.get("twist", 0.0))
		var phase := float(s.get("phase", 0.0))
		var side: Vector2 = s.get("side", Vector2.ZERO)
		for k in n:
			var p := pts[k]
			if off > 0.0:
				var tang := (pts[mini(k + 1, n - 1)] - pts[maxi(k - 1, 0)]).normalized()
				var nr := tang.cross(Vector3.UP).normalized()
				var bn := tang.cross(nr)
				if side != Vector2.ZERO:
					p += (nr * side.x + bn * side.y) * off
				else:
					var a := phase + twist * TAU * us[k]
					p += (nr * cos(a) + bn * sin(a)) * off
			p2.append(p)
		var m := MeshInstance3D.new()
		m.mesh = tube(p2, float(s.radius), 6, us)
		m.material_override = material()
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.extra_cull_margin = 4.0
		parent.add_child(m)
		m.set_instance_shader_parameter("head", 0.0)
		m.set_instance_shader_parameter("len", span)
		m.set_instance_shader_parameter("dash", float(s.get("dash", 0.0)))
		m.set_instance_shader_parameter("glow", float(s.get("glow", 0.3)))
		var pal: Array = s.pal
		paint(m, pal[0], pal[1], pal[2])
		out.append(m)
	return out

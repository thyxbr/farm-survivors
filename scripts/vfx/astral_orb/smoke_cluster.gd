class_name SmokeCluster
extends RefCounted
## Orbe Astral: nuvem feita de dezenas de caroços numa malha só, no lugar de poucas bolas lisas.
## Como a fumaça 3D do vídeo de referência: volume em cúmulo, topo claro e base escura, sem contorno, que se
## divide em pedaços menores que se soltam e somem cada um no seu tempo. A animação toda é do shader
## (shaders/astral_orb/smoke_cluster.gdshader); aqui só se monta a forma e os dados de cada caroço:
##   CUSTOM0 = centro do caroço (xyz) + sorteio (w)      COLOR.r = oclusão (0 escuro .. 1 aberto)
##   COLOR.g = quanto o caroço está para fora (0 miolo .. 1 casca)
## A forma é montada com raio 1 (a nuvem cabe numa esfera de raio ~1); o nó escala.

const SHADER := preload("res://shaders/astral_orb/smoke_cluster.gdshader")

static var _lumps: Array = []       # variações de caroço: [vértices únicos, índices]
static var _cache := {}             # forma -> ArrayMesh
static var _mat: ShaderMaterial


static func material() -> ShaderMaterial:
	if _mat == null:
		_mat = ShaderMaterial.new()
		_mat.shader = SHADER
	return _mat


## Caroço: icosfera grosseira torta (80 faces), cada variação com outro sorteio.
static func _lump_variants() -> Array:
	if not _lumps.is_empty():
		return _lumps
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var t := (1.0 + sqrt(5.0)) / 2.0
	var base_v := [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]
	var faces := [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2],
		[10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11],
		[6, 2, 10], [8, 6, 7], [9, 8, 1]]
	for variant in 6:
		# duas subdivisões: 320 triângulos (a faixa de luz toon precisa de superfície redonda, senão vira faceta)
		var tris: Array = []
		for f in faces:
			tris.append([base_v[f[0]].normalized(), base_v[f[1]].normalized(), base_v[f[2]].normalized()])
		for level in 2:
			var nxt: Array = []
			for tri in tris:
				var a: Vector3 = tri[0]
				var b: Vector3 = tri[1]
				var c: Vector3 = tri[2]
				var ab := ((a + b) * 0.5).normalized()
				var bc := ((b + c) * 0.5).normalized()
				var ca := ((c + a) * 0.5).normalized()
				nxt.append_array([[a, ab, ca], [b, bc, ab], [c, ca, bc], [ab, bc, ca]])
			tris = nxt
		var bent := {}
		var squash := Vector3(rng.randf_range(0.9, 1.1), rng.randf_range(0.82, 1.0), rng.randf_range(0.9, 1.1))
		for tri in tris:
			for p in tri:
				var key: Vector3 = (p as Vector3).snapped(Vector3.ONE * 0.0001)
				if not bent.has(key):
					# bossa suave em vez de ruído por vértice: o caroço fica redondo e torto, não amassado
					bent[key] = (p as Vector3) * squash * (1.0 + 0.09 * sin((p as Vector3).x * 3.1 + variant) * cos((p as Vector3).z * 2.7 - variant * 0.5))
		# indexada: vértices únicos + triângulos já no sentido que o Godot quer na frente (horário visto de fora)
		var verts := PackedVector3Array()
		var at := {}
		var idx := PackedInt32Array()
		for tri in tris:
			var q: Array = []
			for p in tri:
				var key: Vector3 = (p as Vector3).snapped(Vector3.ONE * 0.0001)
				if not at.has(key):
					at[key] = verts.size()
					verts.append(bent[key])
				q.append(at[key])
			var v0 := verts[q[0]]
			var nrm := (verts[q[1]] - v0).cross(verts[q[2]] - v0)
			if nrm.dot(v0 + verts[q[1]] + verts[q[2]]) > 0.0:
				idx.append_array([q[0], q[2], q[1]])
			else:
				idx.append_array([q[0], q[1], q[2]])
		_lumps.append([verts, idx])
	return _lumps


## Monta a nuvem. `shape`:
##   "dome"  cúmulo largo de estouro (um bloco grande no meio, outros em volta e por cima)
##   "puff"  tufo de poeira: achatado, mais largo que alto
##   "wisp"  pedaço pequeno e torto (cauda, fiapos)
## `n` caroços; `seed_i` sorteia a forma (cada forma+semente fica guardada).
## Faz agora todas as nuvens que o Orbe Astral usa (as mesmas formas, quantidades e sementes).
static func prewarm() -> void:
	for i in 4:
		build("dome", 150, i)
	for i in range(7, 10):
		build("dome", 110, i)
	for i in range(10, 15):
		build("puff", 75, i)
	for i in 6:
		build("wisp", 18, i)


static func build(shape := "dome", n := 70, seed_i := 1) -> ArrayMesh:
	var key := "%s_%d_%d" % [shape, n, seed_i]
	if _cache.has(key):
		return _cache[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var variants := _lump_variants()
	# blocos do cúmulo: [centro, raio]
	var blobs: Array = []
	match shape:
		"puff":
			blobs.append([Vector3(0, 0.0, 0), 0.75])
			for i in 3:
				var a := rng.randf() * TAU
				blobs.append([Vector3(cos(a) * 0.45, rng.randf_range(-0.1, 0.15), sin(a) * 0.45), rng.randf_range(0.4, 0.55)])
		"wisp":
			blobs.append([Vector3(0, 0, 0), 0.7])
			blobs.append([Vector3(rng.randf_range(-0.4, 0.4), 0.3, rng.randf_range(-0.4, 0.4)), 0.45])
		_:
			blobs.append([Vector3(0, -0.05, 0), 0.62])
			for i in 5:
				var a := TAU * i / 5.0 + rng.randf_range(-0.4, 0.4)
				blobs.append([Vector3(cos(a) * 0.5, rng.randf_range(-0.25, 0.05), sin(a) * 0.5), rng.randf_range(0.36, 0.5)])
			for i in 4:
				var a := TAU * i / 4.0 + rng.randf_range(-0.5, 0.5)
				blobs.append([Vector3(cos(a) * 0.32, rng.randf_range(0.25, 0.4), sin(a) * 0.32), rng.randf_range(0.34, 0.44)])
	var top := -10.0
	var bottom := 10.0
	for bl in blobs:
		top = maxf(top, (bl[0] as Vector3).y + float(bl[1]))
		bottom = minf(bottom, (bl[0] as Vector3).y - float(bl[1]))
	var bc_arr := PackedVector3Array()
	var br_arr := PackedFloat32Array()
	for bl in blobs:
		bc_arr.append(bl[0])
		br_arr.append(bl[1])
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	var col := PackedColorArray()
	var cust := PackedFloat32Array()
	var ind := PackedInt32Array()
	for i in n:
		var bl: Array = blobs[rng.randi() % blobs.size()]
		var bc: Vector3 = bl[0]
		var br: float = bl[1]
		var dir := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		# mais caroços perto da casca (é o que se vê), alguns por dentro para não abrir buraco
		var depth := pow(rng.randf(), 0.35)
		var c := bc + dir * br * depth * 0.85
		if shape == "puff":
			c.y = maxf(c.y, bottom + 0.15)
		var size := br * lerpf(0.6, 0.34, depth) * rng.randf_range(0.7, 1.3)
		var outer := clampf(c.length() / 0.95, 0.0, 1.0)
		var vy := clampf((c.y - bottom) / maxf(top - bottom, 0.01), 0.0, 1.0)
		var lump: Array = variants[rng.randi() % variants.size()]
		var rot := Basis(Vector3(rng.randf(), rng.randf(), rng.randf()).normalized(), rng.randf() * TAU)
		var rnd := rng.randf()
		var base := pos.size()
		for lv in (lump[0] as PackedVector3Array):
			var lp := rot * (lv * size)
			var p := c + lp
			var ln := lp.normalized()
			# oclusão: a base da nuvem é mais escura (pouco por caroço, senão cada um ganha sombra própria)
			var ao := clampf(0.2 + 0.75 * vy + 0.1 * outer + 0.06 * ln.y, 0.0, 1.0)
			# luz da nuvem inteira: a normal é quase toda a da superfície do cúmulo (união suave dos blocos),
			# com um pouco do caroço só para dar relevo. Sem isso cada caroço acende sozinho e vira "bolas".
			pos.append(p)
			nor.append((_envelope_normal(bc_arr, br_arr, p) * 0.8 + ln * 0.2).normalized())
			col.append(Color(ao, outer, 0.0, 1.0))
			cust.append_array([c.x, c.y, c.z, rnd])
		for k in (lump[1] as PackedInt32Array):
			ind.append(base + k)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pos
	arr[Mesh.ARRAY_NORMAL] = nor
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_CUSTOM0] = cust
	arr[Mesh.ARRAY_INDEX] = ind
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
		Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	_cache[key] = mesh
	return mesh


## Normal da superfície do cúmulo: gradiente da distância suave até a união dos blocos,
## f(p) = -k·log Σ exp(-(|p - c_i| - r_i)/k), k = 0,35. Em conta fechada: média das direções a partir de cada
## centro, pesada por exp(...) (uma passada pelos blocos, em vez de 6 amostras por diferenças finitas).
static func _envelope_normal(cs: PackedVector3Array, rs: PackedFloat32Array, p: Vector3) -> Vector3:
	var g := Vector3.ZERO
	for i in cs.size():
		var d := p - cs[i]
		var l := d.length()
		if l > 1e-5:
			g += d / l * exp(-(l - rs[i]) / 0.35)
	return g.normalized() if g.length() > 1e-9 else Vector3.UP


## Nó com a nuvem: toca a vida dela em `life` segundos e se solta. Paleta: `hot` (3 tons da energia) e `smoke`
## (3 tons da fumaça), sRGB. `params`: cool_at, rise, spread, detach_at, grow_time (ver o shader).
class CloudNode extends MeshInstance3D:
	var life := 1.2
	var params := {}
	var _t := 0.0

	func setup(shape: String, n: int, seed_i: int, hot_pal: Array, smoke_pal: Array) -> void:
		mesh = SmokeCluster.build(shape, n, seed_i)
		material_override = SmokeCluster.material()
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		extra_cull_margin = 4.0
		var names := ["hot", "hot_mid", "hot_dark"]
		for i in 3:
			set_instance_shader_parameter(names[i], AstralOrbFX.v(hot_pal[i]))
		names = ["lit", "mid", "shade"]
		for i in 3:
			set_instance_shader_parameter(names[i], AstralOrbFX.v(smoke_pal[i]))
		set_instance_shader_parameter("seed", randf() * 10.0)
		for k in params:
			set_instance_shader_parameter(k, params[k])
		set_instance_shader_parameter("age", 0.0)

	func _process(delta: float) -> void:
		_t += delta
		var a := _t / life
		set_instance_shader_parameter("age", minf(a, 1.0))
		set_instance_shader_parameter("boil", AstralOrbFX.boil_at(_t))
		if a >= 1.0:
			queue_free()


static func cloud(parent: Node, shape: String, n: int, seed_i: int, hot_pal: Array, smoke_pal: Array,
		life: float, params := {}) -> CloudNode:
	var c := CloudNode.new()
	c.life = life
	c.params = params
	c.setup(shape, n, seed_i, hot_pal, smoke_pal)
	parent.add_child(c)
	return c

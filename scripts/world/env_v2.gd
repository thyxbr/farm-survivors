class_name EnvV2
extends RefCounted
## Cenário novo (anime semi-realista, aprovado no protótipo scenes/prototypes/vale_visual): árvores naturais com
## copa volumosa, grama do SimpleGrassTextured que se dobra quando o jogador passa, arbustos novos e a luz suave.
## Só visual e só no cliente: posições, colisões, coleta de madeira e tudo do servidor ficam iguais.
## As árvores novas valem em todos os mapas (também na serra); grama e arbustos ligam por mapa (MAPS).
## `-- --visual-antigo` volta ao cenário de antes, para comparar.
## Sem autoload aqui: o chão (ground.gd) e o MapLoader usam esta classe e também rodam fora do jogo.

## Mapas com o cenário novo (um por vez; o Vale primeiro).
const MAPS := ["vila"]
const TREES := "res://assets/env_v2/trees/"
## Árvore antiga -> árvore nova, em todos os mapas (o estilo das árvores fica um só). Cada variante parte de uma
## malha nova (base) e pode trocar as cores da copa (miolo, meio, pontas, variação), o tom do tronco, pôr frutas
## na copa (frutíferas) ou tirar a copa (árvore seca: só os galhos).
const TREE_VARIANTS := {
	"tree_oak": {"base": "arvore_folhosa_a"},
	"tree_birch": {"base": "arvore_folhosa_b", "bark": Color(1.0, 0.97, 0.92)},
	"tree_maple": {"base": "arvore_dourada"},
	"tree_pine": {"base": "pinheiro"},
	"tree_fir": {"base": "pinheiro", "leaves": [Color(0.03, 0.12, 0.12), Color(0.1, 0.3, 0.24), Color(0.32, 0.52, 0.3),
			Color(0.16, 0.34, 0.28)]},
	"tree_apple": {"base": "arvore_folhosa_a", "fruit": Color(0.86, 0.12, 0.1)},
	"tree_orange": {"base": "arvore_folhosa_b", "fruit": Color(1.0, 0.55, 0.08)},
	"tree_pear": {"base": "arvore_folhosa_a", "fruit": Color(0.8, 0.84, 0.28)},
	"tree_cherry": {"base": "arvore_folhosa_a", "leaves": [Color(0.42, 0.18, 0.28), Color(0.93, 0.56, 0.73),
			Color(1.0, 0.85, 0.91), Color(0.98, 0.7, 0.82)], "autumn": 0.0},
	"tree_frost": {"base": "pinheiro", "leaves": [Color(0.2, 0.3, 0.4), Color(0.55, 0.7, 0.82), Color(0.92, 0.96, 1.0),
			Color(0.7, 0.82, 0.92)], "bark": Color(0.62, 0.64, 0.72), "autumn": 0.0},
	"tree_swamp": {"base": "arvore_folhosa_b", "leaves": [Color(0.04, 0.09, 0.06), Color(0.17, 0.27, 0.13),
			Color(0.38, 0.46, 0.22), Color(0.3, 0.33, 0.15)], "bark": Color(0.45, 0.4, 0.33), "autumn": 0.3},
	"tree_dead": {"base": "arvore_folhosa_a", "bare": true, "bark": Color(0.42, 0.36, 0.32)},
}
## Nome da malha da árvore nova: não começa com "Tree", então o WeatherFX não troca o material dela (o shader
## de folhagem já lê vento, neve, chuva e outono).
const TREE_NODE := "ArvoreV2"
const GRASS_SCRIPT := "res://addons/simplegrasstextured/grass.gd"
## Camada visual que a câmera da grama interativa enxerga (o "empurrador" do jogador fica nela).
const GRASS_LAYER := 1 << 16
## Grama: textura, cor, altura, largura, variação e força do vento (calibrados no protótipo).
const GRASS := {"texture": "res://assets/env_v2/grass/grassbushcc008.png", "albedo": Color(0.6, 0.78, 0.46),
		"h": 0.42, "w": 0.85, "var": -0.3, "strength": 0.5}
const GRASS_TALL := {"texture": "res://assets/env_v2/grass/t_grass_2.png", "albedo": Color(0.62, 0.8, 0.44),
		"h": 0.72, "w": 0.8, "var": -0.35, "strength": 0.7}
## Até onde a grama aparece (m): longe, sem rarear com a distância, para não "brotar" na frente do jogador.
const GRASS_FAR := 140.0
## Dobra da grama ao passar (aprovado: suave).
const PUSH_XZ := 1.8
const PUSH_Y := 0.2

static var _enabled := -1
static var _heights := {}   # caminho do modelo -> altura da malha (m), para a árvore nova ter o porte da antiga


## Cenário novo ligado? Não no servidor dedicado (sem tela), não no editor e não com `--visual-antigo`.
static func enabled() -> bool:
	if _enabled < 0:
		var off := DisplayServer.get_name() == "headless" or Engine.is_editor_hint() \
				or OS.get_cmdline_user_args().has("--visual-antigo") \
				or not ResourceLoader.exists(GRASS_SCRIPT)
		_enabled = 0 if off else 1
	return _enabled == 1


## O mapa `map_id` usa o cenário novo?
static func active(map_id: String) -> bool:
	return enabled() and MAPS.has(map_id)


## Árvores novas ligadas? Em todos os mapas (a grama, os arbustos e a serra seguem por mapa, em MAPS).
static func trees_enabled() -> bool:
	return enabled()


static func swaps_tree(model: String) -> bool:
	return TREE_VARIANTS.has(model)


static var _variant_meshes := {}   # "modelo|tinta" -> ArrayMesh pronta (materiais e frutas da variante)
static var _bare: ShaderMaterial


## Malha nova que entra no lugar do modelo antigo, já com as cores da variante (null = não troca).
## `tint` (alfa > 0) é o `tint` do MapProp ou do nó de coleta: pinta copa e tronco naquele tom.
static func tree_mesh(model: String, tint := Color(0, 0, 0, 0)) -> Mesh:
	if not TREE_VARIANTS.has(model):
		return null
	var key := "%s|%s" % [model, tint.to_html() if tint.a > 0.0 else ""]
	if _variant_meshes.has(key):
		return _variant_meshes[key]
	var v: Dictionary = TREE_VARIANTS[model]
	var base := load(TREES + String(v.base) + ".res") as ArrayMesh
	var plain := not (v.has("leaves") or v.has("bark") or v.has("fruit") or v.has("bare") or v.has("autumn")) and tint.a <= 0.0
	if plain:
		_variant_meshes[key] = base
		return base
	var mesh := base.duplicate() as ArrayMesh
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i)
		if m is ShaderMaterial:   # copa (foliage_v2)
			if v.get("bare", false):
				mesh.surface_set_material(i, _bare_material())
				continue
			var sm := (m as ShaderMaterial).duplicate() as ShaderMaterial
			var cols: Array = v.get("leaves", [])
			if tint.a > 0.0:
				var t := Color(tint, 1.0)
				cols = [t * 0.3, t * 0.75, t.lightened(0.25), t * 0.6]
			if not cols.is_empty():
				for k in 4:
					sm.set_shader_parameter(["color_core", "color_mid", "color_tip", "color_variant"][k], cols[k])
			if v.has("autumn"):
				sm.set_shader_parameter("autumn_leaf", float(v.autumn))
			mesh.surface_set_material(i, sm)
		elif m is BaseMaterial3D and (v.has("bark") or tint.a > 0.0):   # tronco
			var bm := (m as BaseMaterial3D).duplicate() as BaseMaterial3D
			var bark: Color = v.get("bark", bm.albedo_color)
			bm.albedo_color = bark * Color(tint, 1.0) if tint.a > 0.0 else bark
			mesh.surface_set_material(i, bm)
	if v.has("fruit"):
		_add_fruit(mesh, v.fruit, hash(model))
	_variant_meshes[key] = mesh
	return mesh


## Copa invisível (árvore seca): descarta os cartões de folha, ficam o tronco e os galhos.
static func _bare_material() -> ShaderMaterial:
	if _bare == null:
		var sh := Shader.new()
		sh.code = "shader_type spatial;\nrender_mode unshaded, cull_disabled, shadows_disabled;\nvoid fragment() { discard; }\n"
		_bare = ShaderMaterial.new()
		_bare.shader = sh
	return _bare


## Frutas na copa (macieira, laranjeira, pereira): bolinhas numa superfície a mais da malha, presas a pontos
## sorteados dos próprios cartões de folha (a copa não é uma esfera; assim nenhuma fruta fica no ar).
static func _add_fruit(mesh: ArrayMesh, col: Color, seed_value: int) -> void:
	var leaf_pts := PackedVector3Array()
	for i in mesh.get_surface_count():
		if mesh.surface_get_material(i) is ShaderMaterial:
			leaf_pts = mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
			break
	if leaf_pts.is_empty():
		return
	var sphere := SphereMesh.new()
	sphere.radius = 0.13
	sphere.height = 0.26
	sphere.radial_segments = 8
	sphere.rings = 4
	var one := ArrayMesh.new()
	one.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sphere.get_mesh_arrays())
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := 0.0
	for p in leaf_pts:
		top = maxf(top, p.y)
	var placed := 0
	for i in 400:
		if placed >= 34:
			break
		var p := leaf_pts[rng.randi() % leaf_pts.size()]
		if p.y > top * 0.9:
			continue   # nada no topo: fruta pende na parte de baixo e do meio da copa
		placed += 1
		st.append_from(one, 0, Transform3D(Basis().scaled(Vector3.ONE * rng.randf_range(0.85, 1.2)), p))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.45
	st.set_material(mat)
	st.commit(mesh)


## Árvore nova com o porte do modelo antigo `model` (mesma altura; a escala do nó do mapa continua valendo).
## Fica no mesmo lugar do modelo antigo na árvore de nós: a coleta de madeira usa esse filho como o visual.
## O recipiente fica em escala 1 e sem giro, porque a coleta (WorldResourceNode) mexe direto na escala e no giro do
## visual ao cortar, balançar e renascer; o porte e o giro da árvore nova ficam na malha de dentro.
static func make_tree(model: String, seed_pos: Vector3, tint := Color(0, 0, 0, 0)) -> Node3D:
	var holder := Node3D.new()
	holder.name = TREE_NODE
	var mesh := tree_mesh(model, tint)
	var mi := MeshInstance3D.new()
	mi.name = TREE_NODE + "Malha"
	mi.mesh = mesh
	holder.add_child(mi)
	var old_h := model_height("res://assets/models/%s.glb" % model)
	var s := old_h / maxf(mesh.get_aabb().end.y, 0.1)
	# um pouco de variação entre árvores vizinhas, sempre a mesma no mesmo lugar
	var v := 0.92 + 0.16 * fposmod(sin(seed_pos.x * 12.9898 + seed_pos.z * 78.233) * 43758.5453, 1.0)
	mi.scale = Vector3.ONE * s * v
	mi.rotation.y = fposmod(seed_pos.x * 0.37 + seed_pos.z * 0.61, TAU)
	return holder


## Altura da malha de um modelo (cacheada).
static func model_height(path: String) -> float:
	if not _heights.has(path):
		var h := 5.0
		var ps := load(path) as PackedScene
		if ps:
			var n := ps.instantiate()
			var top := 0.0
			for mi in n.find_children("*", "MeshInstance3D", true, false):
				top = maxf(top, ((mi as MeshInstance3D).transform * (mi as MeshInstance3D).get_aabb()).end.y)
			if top > 0.1:
				h = top
			n.free()
		_heights[path] = h
	return _heights[path]


## Arbusto novo (troca o arbusto low poly do capim). Escala para ficar entre o joelho e a cintura.
static func bush_mesh() -> Mesh:
	return load(TREES + "arbusto.res") as Mesh


const BUSH_SCALE := 0.62


## Um bloco de grama do SimpleGrassTextured com as instâncias `xf` (relativas a `center`) dentro de `parent`.
static func add_grass_chunk(parent: Node3D, xf: Array[Transform3D], center: Vector3, tall := false) -> void:
	if xf.is_empty():
		return
	var cfg: Dictionary = GRASS_TALL if tall else GRASS
	var g: MultiMeshInstance3D = load(GRASS_SCRIPT).new()
	g.name = "GramaV2"
	g.position = center
	parent.add_child(g)
	g.texture_albedo = load(cfg.texture)
	g.albedo = cfg.albedo
	g.scale_h = cfg.h
	g.scale_w = cfg.w
	g.scale_var = cfg.var
	g.grass_strength = cfg.strength
	g.interactive = true
	g.interactive_level_xz = PUSH_XZ
	g.interactive_level_y = PUSH_Y
	g.optimization_by_distance = false   # não rareia de longe (rarear fazia a grama "brotar" ao andar)
	g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	g.visibility_range_end = GRASS_FAR
	g.visibility_range_end_margin = 12.0
	g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = g.multimesh.mesh if g.multimesh else null
	mm.instance_count = xf.size()
	for i in xf.size():
		mm.set_instance_transform(i, xf[i])
	g.multimesh = mm
	g.recalculate_custom_aabb()


## Luz suave (aprovada no protótipo) por cima da luz do jogo: sombra de borda macia, névoa com profundidade,
## contato leve (SSAO) e um pouco mais de ambiente. O clima (WeatherFX) parte deste resultado.
static func soft_light(env: Environment, sun: DirectionalLight3D) -> void:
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
	sun.shadow_blur = 2.4
	sun.light_energy = 1.45
	sun.directional_shadow_max_distance = 90.0


## Põe no mundo o elo da grama interativa (segue o jogador local). Chamar uma vez, no cliente.
static func attach(world: Node) -> void:
	if not enabled():
		return
	var link: Node = load("res://scripts/world/env_v2_link.gd").new()
	link.name = "EnvV2Link"
	world.add_child(link)

extends SceneTree
## Monta a cena do protótipo visual (scenes/prototypes/vale_visual/): dados do Terrain3D (relevo, mapa de
## cores), texturas e material do terreno, as cenas dos itens espalhados (árvores, arbustos) e a cena com os
## nós do Proton Scatter e a grama. Não toca em nenhuma cena do jogo. Rodar de novo refaz tudo.
## Uso: godot --headless --path . --script res://tools/proto_visual/build_vale_proto.gd

const DIR := "res://scenes/prototypes/vale_visual"
const SCENE := DIR + "/vale_visual_proto.tscn"
const DATA := DIR + "/terrain_data"
const ITEMS := DIR + "/itens"
const SIZE := 256
## Regiões de 128 m: 2 x 2 cobrem exatamente o recorte (com 256 m, sobrava chão plano até ±256 m).
const REGION := 128
const SHAPE := preload("res://scripts/prototypes/proto_terrain_shape.gd")
const FOLIAGE := preload("res://assets/env_v2/shaders/foliage_v2.gdshader")
## Camada 16 só do terreno: o Proton projeta as árvores nela e não em cima de outras árvores ou pedras.
const PROJECT_LAYER := 1 << 15

const PS := "res://addons/proton_scatter/src/"
const DEMO := "res://addons/proton_scatter/demos/assets/"
## Texturas e malhas que o jogo também usa (EnvV2): fora da pasta de demo do addon.
const TEX := "res://assets/env_v2/trees/textures/"
const TREES := "res://assets/env_v2/trees"

var _step := 0
var _terrain: Node3D


func _initialize() -> void:
	for d in [DIR, DATA, ITEMS, TREES]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(d))
	for f in DirAccess.get_files_at(DATA):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(DATA.path_join(f)))
	_terrain = ClassDB.instantiate("Terrain3D")
	_terrain.region_size = REGION
	_terrain.material = _terrain_material()
	_terrain.assets = _terrain_assets()
	get_root().add_child(_terrain)


func _process(_d: float) -> bool:
	_step += 1
	if _step == 3:
		_fill_terrain()
	elif _step == 5:
		_save_terrain_resources()
		var items := _build_items()
		_build_scene(items)
		print("PROTO: cena salva em ", SCENE)
		quit()
	return false


# ---------------------------------------------------------------- terreno

func _terrain_material() -> Resource:
	var m: Resource = ClassDB.instantiate("Terrain3DMaterial")
	m.set("world_background", 0)          # NONE: fora das regiões não há chão
	m.set("auto_shader_enabled", true)    # inclinação vira rocha sozinha
	m.set("macro_variation_enabled", true)
	return m


func _terrain_assets() -> Resource:
	var a: Resource = ClassDB.instantiate("Terrain3DAssets")
	var grass: Resource = ClassDB.instantiate("Terrain3DTextureAsset")
	grass.set("name", "Relva")
	grass.set("albedo_texture", load("res://assets/env_v2/terrain/ground037_alb_ht.png"))
	grass.set("normal_texture", load("res://assets/env_v2/terrain/ground037_nrm_rgh.png"))
	# verde de fantasia: mais saturado e quente que a foto, para casar com a paleta dos personagens
	grass.set("albedo_color", Color(0.7, 0.9, 0.5))
	grass.set("uv_scale", 0.14)
	grass.set("normal_depth", 0.6)
	grass.set("detiling_rotation", 0.3)
	var rock: Resource = ClassDB.instantiate("Terrain3DTextureAsset")
	rock.set("name", "Rocha")
	rock.set("albedo_texture", load("res://assets/env_v2/terrain/rock023_alb_ht.png"))
	rock.set("normal_texture", load("res://assets/env_v2/terrain/rock023_nrm_rgh.png"))
	rock.set("albedo_color", Color(0.86, 0.83, 0.92))
	rock.set("uv_scale", 0.07)
	rock.set("detiling_rotation", 0.2)
	# autoshader do Terrain3D: a textura "base" (id 0) fica nas encostas e a "overlay" (id 1) no plano
	a.call("set_texture_asset", 0, rock)
	a.call("set_texture_asset", 1, grass)
	return a


func _fill_terrain() -> void:
	var shape := SHAPE.new()
	var h := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RF)
	var c := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var lo := INF
	var hi := -INF
	for y in SIZE:
		for x in SIZE:
			var wx := -SIZE / 2.0 + x
			var wz := -SIZE / 2.0 + y
			var v: float = shape.height(wx, wz)
			lo = minf(lo, v)
			hi = maxf(hi, v)
			h.set_pixel(x, y, Color(v, 0, 0, 1))
			c.set_pixel(x, y, shape.color(wx, wz))
	var data: Object = _terrain.get("data")
	data.call("import_images", [h, null, c], Vector3(-SIZE / 2.0, 0, -SIZE / 2.0), 0.0, 1.0)
	var mat: Resource = _terrain.material
	mat.call("set_shader_param", "auto_slope", 1.6)
	mat.call("set_shader_param", "auto_height_reduction", 0.05)
	mat.call("set_shader_param", "blend_sharpness", 0.82)
	print("PROTO: relevo %.1f .. %.1f m, %d regiões" % [lo, hi, data.call("get_region_count")])


func _save_terrain_resources() -> void:
	var data: Object = _terrain.get("data")
	data.call("save_directory", DATA)
	ResourceSaver.save(_terrain.material, DIR + "/terrain_material.tres")
	ResourceSaver.save(_terrain.assets, DIR + "/terrain_assets.tres")
	_terrain.material.take_over_path(DIR + "/terrain_material.tres")
	_terrain.assets.take_over_path(DIR + "/terrain_assets.tres")


# ---------------------------------------------------------------- itens

func _foliage(tex: String, core: Color, mid: Color, tip: Color, variant: Color, crown: Vector3, radius: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = FOLIAGE
	m.set_shader_parameter("texture_albedo", load(tex))
	m.set_shader_parameter("color_core", core)
	m.set_shader_parameter("color_mid", mid)
	m.set_shader_parameter("color_tip", tip)
	m.set_shader_parameter("color_variant", variant)
	m.set_shader_parameter("crown_center", crown)
	m.set_shader_parameter("crown_radius", radius)
	return m


func _bark(tint: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(TEX + "t_tree_bark_rough.png")
	m.albedo_color = tint
	m.roughness = 0.95
	m.uv1_scale = Vector3(1, 1, 1)
	return m


## Cena de item: o modelo com os materiais novos e, se `trunk` > 0, um tronco de colisão (cilindro).
func _item(name: String, glb: String, mats: Dictionary, trunk: Vector2) -> String:
	var root := Node3D.new()
	root.name = name
	# junta as malhas do GLB numa só, já com os materiais novos, e salva à parte (.res): a cena do item fica
	# leve e não depende de mexer nos filhos de uma cena importada
	var src := (load(glb) as PackedScene).instantiate() as Node3D
	# ImporterMesh: junta as superfícies e gera os níveis de detalhe (LOD) que o Godot usa de longe, inclusive em
	# MultiMesh (a serra e as matas do Proton desenham centenas de árvores)
	var merged := ImporterMesh.new()
	for mi in src.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D()
		var n: Node = mi
		while n != src and n is Node3D:
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var mesh: Mesh = (mi as MeshInstance3D).mesh
		var mat: Material = null
		for k in mats:
			if String(mi.name).begins_with(k):
				mat = mats[k]
		for s in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(s)
			if xf != Transform3D():
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var nr: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
				for i in v.size():
					v[i] = xf * v[i]
					if nr.size() == v.size():
						nr[i] = (xf.basis * nr[i]).normalized()
				arr[Mesh.ARRAY_VERTEX] = v
				arr[Mesh.ARRAY_NORMAL] = nr
			merged.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, mat if mat else mesh.surface_get_material(s), String(mi.name))
	src.free()
	var mesh_path := TREES.path_join(name + ".res")
	merged.generate_lods(25.0, 60.0, [])
	var lods := []
	for s in merged.get_surface_count():
		lods.append(merged.get_surface_lod_count(s))
	print("PROTO: %s LODs por superfície %s" % [name, lods])
	var final_mesh := merged.get_mesh()
	ResourceSaver.save(final_mesh, mesh_path)
	var model := MeshInstance3D.new()
	model.name = "Modelo"
	model.mesh = load(mesh_path)
	root.add_child(model)
	model.owner = root
	if trunk.x > 0.0:
		var body := StaticBody3D.new()
		body.name = "Tronco"
		root.add_child(body)
		body.owner = root
		var cs := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = trunk.x
		cyl.height = trunk.y
		cs.shape = cyl
		cs.position.y = trunk.y * 0.5
		body.add_child(cs)
		cs.owner = root
	var path := ITEMS.path_join(name + ".tscn")
	var ps := PackedScene.new()
	ps.pack(root)
	ResourceSaver.save(ps, path)
	root.free()
	return path


func _build_items() -> Dictionary:
	var leaves := TEX + "t_leaves_1.png"
	var crown := Vector3(0.3, 4.3, 0.0)
	var out := {}
	out.folhosa_a = _item("arvore_folhosa_a", DEMO + "models/tree.glb", {
		"Leaves": _foliage(leaves, Color(0.07, 0.2, 0.17), Color(0.24, 0.5, 0.2), Color(0.68, 0.82, 0.3),
				Color(0.34, 0.58, 0.32), crown, 2.6),
		"Trunk": _bark(Color(0.82, 0.66, 0.54))}, Vector2(0.32, 3.2))
	out.folhosa_b = _item("arvore_folhosa_b", DEMO + "models/tree.glb", {
		"Leaves": _foliage(leaves, Color(0.06, 0.18, 0.2), Color(0.18, 0.47, 0.34), Color(0.55, 0.85, 0.5),
				Color(0.42, 0.62, 0.22), crown, 2.6),
		"Trunk": _bark(Color(0.78, 0.66, 0.6))}, Vector2(0.32, 3.2))
	# toque de fantasia: copa dourada, rara
	out.dourada = _item("arvore_dourada", DEMO + "models/tree.glb", {
		"Leaves": _foliage(leaves, Color(0.25, 0.16, 0.08), Color(0.78, 0.55, 0.16), Color(1.0, 0.86, 0.42),
				Color(0.9, 0.42, 0.2), crown, 2.6),
		"Trunk": _bark(Color(0.88, 0.74, 0.64))}, Vector2(0.32, 3.2))
	var pine := _foliage(TEX + "t_pine_branch.png", Color(0.04, 0.14, 0.13), Color(0.14, 0.36, 0.24),
			Color(0.42, 0.62, 0.3), Color(0.2, 0.4, 0.3), Vector3(0, 2.4, 0), 1.3)
	pine.set_shader_parameter("autumn_leaf", 0.0)   # conífera: verde o ano inteiro
	out.pinheiro = _item("pinheiro", DEMO + "models/pine_tree.glb", {"Leaves": pine,
		"Trunk": _bark(Color(0.7, 0.56, 0.48))}, Vector2(0.12, 2.2))
	out.arbusto = _item("arbusto", DEMO + "models/bush.glb", {
		"Bush": _foliage(TEX + "t_bush.png", Color(0.12, 0.28, 0.16), Color(0.34, 0.6, 0.26),
				Color(0.62, 0.8, 0.32), Color(0.5, 0.55, 0.2), Vector3(0, 0.4, 0), 0.7)}, Vector2.ZERO)
	return out


# ---------------------------------------------------------------- cena

func _mod(file: String, props: Dictionary) -> Resource:
	var m: Resource = load(PS + "modifiers/" + file + ".gd").new()
	for k in props:
		m.set(k, props[k])
	return m


func _box(size: Vector3) -> Resource:
	var b: Resource = load(PS + "shapes/box_shape.gd").new()
	b.size = size
	return b


func _sphere(r: float) -> Resource:
	var s: Resource = load(PS + "shapes/sphere_shape.gd").new()
	s.radius = r
	return s


func _trail_band(width: float) -> Resource:
	var p: Resource = load(PS + "shapes/path_shape.gd").new()
	var c := Curve3D.new()
	for q in SHAPE.TRAIL:
		c.add_point(Vector3(q.x, 0, q.y))
	p.closed = false
	p.thickness = width
	p.curve = c
	return p


## Um nó do Proton Scatter: itens [[cena, proporção, escala, distância de corte]], formas
## [[forma, posição, negativa]] e a pilha de modificadores.
func _scatter(parent: Node, owner: Node, name: String, seed: int, items: Array, shapes: Array, stack: Array,
		colliders: bool) -> void:
	var s: Node3D = load(PS + "scatter.gd").new()
	s.name = name
	s.global_seed = seed
	s.render_mode = 0
	s.keep_static_colliders = colliders
	s.force_rebuild_on_load = true
	s.force_uniform_scale = true
	s.use_chunks = true
	s.chunk_dimensions = Vector3(32, 64, 32)
	var st: Resource = load(PS + "stack/modifier_stack.gd").new()
	var arr: Array[ScatterBaseModifier] = []
	for m in stack:
		arr.append(m)
	st.stack = arr
	s.modifier_stack = st
	parent.add_child(s)
	s.owner = owner
	for it in items:
		var item: Node3D = load(PS + "scatter_item.gd").new()
		item.name = String(it[0]).get_file().get_basename()
		item.source = 1
		item.path = it[0]
		item.proportion = it[1]
		item.source_scale_multiplier = it[2]
		item.visibility_range_end = it[3]
		item.visibility_range_end_margin = 6.0
		item.visibility_range_fade_mode = 1
		s.add_child(item)
		item.owner = owner
	var i := 0
	for sh in shapes:
		var node: Node3D = load(PS + "scatter_shape.gd").new()
		node.name = "Forma%d%s" % [i, "_exclui" if sh[2] else ""]
		node.position = sh[1]
		node.shape = sh[0]
		node.negative = sh[2]
		s.add_child(node)
		node.owner = owner
		i += 1


func _project(slope: float, align: bool) -> Resource:
	return _mod("project_on_geometry", {"ray_offset": 90.0, "ray_length": 200.0, "collision_mask": PROJECT_LAYER,
			"max_slope": slope, "align_with_collision_normal": align, "remove_points_on_miss": true})


func _build_scene(it: Dictionary) -> void:
	var root := Node3D.new()
	root.name = "ValeVisualProto"
	root.set_script(load("res://scripts/prototypes/vale_visual_proto.gd"))

	var t: Node3D = ClassDB.instantiate("Terrain3D")
	t.name = "Terrain3D"
	t.region_size = REGION
	t.data_directory = DATA
	t.material = load(DIR + "/terrain_material.tres")
	t.assets = load(DIR + "/terrain_assets.tres")
	t.collision_mode = 4                   # FULL_EDITOR: colisão no editor (projeção do Proton) e no jogo
	t.collision_layer = 1 | PROJECT_LAYER  # 1 = "world" do jogo (jogador e câmera batem)
	t.collision_mask = 1
	root.add_child(t)
	t.owner = root

	var start := Marker3D.new()
	start.name = "Inicio"
	root.add_child(start)
	start.owner = root

	var grass := Node3D.new()
	grass.name = "Grama"
	grass.set_script(load("res://scripts/prototypes/proto_grass_field.gd"))
	root.add_child(grass)
	grass.owner = root

	var veg := Node3D.new()
	veg.name = "Vegetacao"
	root.add_child(veg)
	veg.owner = root

	var whole := _box(Vector3(232, 1, 232))
	var trail := [_trail_band(7.0), Vector3.ZERO, true]
	var clearing := [_sphere(16.0), Vector3.ZERO, true]
	var rot_y := _mod("randomize_transforms", {"rotation": Vector3(4, 180, 4), "scale": Vector3(0.55, 0.55, 0.55)})
	var sink := _mod("offset_position", {"position": Vector3(0, -0.15, 0)})

	# mata fechada da borda: anel em volta da campina
	_scatter(veg, root, "MataDaBorda", 11, [[it.folhosa_a, 45, 0.85, 170.0], [it.folhosa_b, 30, 0.9, 170.0],
			[it.pinheiro, 25, 1.9, 170.0]],
			[[whole, Vector3.ZERO, false], [_sphere(72.0), Vector3.ZERO, true], trail],
			[_mod("create_inside_poisson", {"radius": 4.4}), rot_y, _project(34.0, false), sink], true)
	# bosque no meio da campina, a oeste
	_scatter(veg, root, "Bosque", 23, [[it.folhosa_a, 50, 0.8, 150.0], [it.folhosa_b, 40, 0.85, 150.0],
			[it.dourada, 10, 0.85, 150.0]],
			[[_sphere(20.0), Vector3(-46, 0, 26), false], trail],
			[_mod("create_inside_poisson", {"radius": 4.6}), rot_y, _project(30.0, false), sink], true)
	# árvores soltas na campina (silhuetas isoladas, sombra para descansar)
	_scatter(veg, root, "ArvoresSoltas", 37, [[it.folhosa_a, 40, 0.95, 160.0], [it.dourada, 15, 0.9, 160.0],
			[it.pinheiro, 45, 2.0, 160.0]],
			[[_sphere(70.0), Vector3.ZERO, false], clearing, trail, [_sphere(22.0), Vector3(-46, 0, 26), true]],
			[_mod("create_inside_poisson", {"radius": 17.0}), rot_y, _project(26.0, false), sink], true)
	# pedras grandes: espalhadas e concentradas no morro rochoso
	var rock_rot := _mod("randomize_transforms", {"rotation": Vector3(25, 180, 25), "scale": Vector3(1.4, 1.4, 1.4)})
	var rocks := [["res://assets/env_v2/rocks/RockA.tscn", 40, 0.16, 160.0], ["res://assets/env_v2/rocks/RockB.tscn", 25, 0.14, 160.0],
			["res://assets/env_v2/rocks/RockC.tscn", 35, 0.16, 160.0]]
	_scatter(veg, root, "PedrasDoMorro", 41, rocks,
			[[_sphere(42.0), Vector3(SHAPE.HILL.x, 0, SHAPE.HILL.y), false], trail],
			[_mod("create_inside_poisson", {"radius": 6.5}), rock_rot, _project(60.0, true),
			_mod("offset_position", {"position": Vector3(0, -0.35, 0)})], true)
	_scatter(veg, root, "PedrasSoltas", 43, rocks, [[whole, Vector3.ZERO, false], clearing, trail],
			[_mod("create_inside_poisson", {"radius": 14.0}), rock_rot, _project(45.0, true),
			_mod("offset_position", {"position": Vector3(0, -0.3, 0)})], true)
	# arbustos e detalhes (sem colisão: o jogador atravessa, como o capim do jogo)
	_scatter(veg, root, "Arbustos", 53, [[it.arbusto, 100, 0.75, 70.0]], [[whole, Vector3.ZERO, false], trail],
			[_mod("create_inside_poisson", {"radius": 6.0}), _mod("remove_random", {"probability": 50.0}),
			_mod("randomize_transforms", {"rotation": Vector3(0, 180, 0), "scale": Vector3(0.35, 0.35, 0.35)}),
			_project(35.0, true)], false)
	_scatter(veg, root, "Detalhes", 59, [[DEMO + "mushroom.tscn", 25, 0.5, 35.0], [DEMO + "dead_branch.tscn", 50, 1.4, 35.0],
			[DEMO + "small_rock.tscn", 60, 1.0, 45.0]], [[whole, Vector3.ZERO, false], trail],
			[_mod("create_inside_random", {"amount": 700}),
			_mod("randomize_transforms", {"rotation": Vector3(0, 180, 0), "scale": Vector3(0.8, 0.8, 0.8)}),
			_project(40.0, true)], false)

	var ps := PackedScene.new()
	var err := ps.pack(root)
	if err != OK:
		push_error("PROTO: pack falhou %d" % err)
	err = ResourceSaver.save(ps, SCENE)
	if err != OK:
		push_error("PROTO: save falhou %d" % err)
	root.free()

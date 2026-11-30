extends Node3D
## Visual do chão do Vale com o Terrain3D (I4, Fase C). SÓ VISUAL e SÓ NO CLIENTE com tela: a altura e a colisão
## continuam do .vhm (vale_heightmap.gd, Fase B); o Terrain3D aqui fica sem colisão e nunca é consultado para
## altura. Os dados são os do gerador (scenes/continente/terrain: as 4 regiões de 512 m, as texturas e o
## material). O ground.gd carrega este script por load() só quando can_use() deixa: o servidor dedicado, o editor e
## `--visual-antigo` nem chegam a ler a classe Terrain3D.

const DIR := "res://scenes/continente/terrain"
const DATA := DIR + "/terrain_data_512"
const MATERIAL := DIR + "/terrain_material.tres"
const ASSETS := DIR + "/terrain_assets.tres"
const CAMERA_CHECK := 0.5

var terrain: Node3D
var _t := 0.0


## Dá para usar o Terrain3D aqui? (cliente com tela, cenário novo ligado, extensão e dados presentes)
static func can_use() -> bool:
	return EnvV2.enabled() and ClassDB.class_exists("Terrain3D") and ResourceLoader.exists(MATERIAL) \
			and ResourceLoader.exists(ASSETS) and DirAccess.dir_exists_absolute(DATA)


## Monta o Terrain3D. Chamar com este nó já na árvore; `world_origin` = onde fica a origem do mundo no espaço do
## pai (os dados do Terrain3D estão em coordenadas do mundo).
func build(world_origin: Vector3) -> void:
	name = "TerrenoVale"
	position = world_origin
	var t: Terrain3D = ClassDB.instantiate("Terrain3D")
	t.name = "Terrain3D"
	t.vertex_spacing = 1.0
	# material ANTES do add_child: ao entrar na árvore sem material o Terrain3D cria um padrão, e
	# trocá-lo depois gera 576 erros "material is null" no RenderingServer
	t.material = load(MATERIAL)
	add_child(t)
	# depois do add_child: antes de entrar na árvore o Terrain3D refaz a colisão e perde esses ajustes, e as
	# texturas (assets) postas antes ficam com a lista vazia (chão xadrez de depuração)
	t.collision_mode = 0   # DISABLED
	t.region_size = Terrain3D.SIZE_512
	t.assets = load(ASSETS)
	t.data_directory = DATA
	terrain = t
	_follow_camera()


func _process(delta: float) -> void:
	_t -= delta
	if _t <= 0.0:
		_t = CAMERA_CHECK
		_follow_camera()


## O Terrain3D centra o detalhe (clipmap) na câmera: acompanha a câmera ativa (jogador, cenas, closeups).
func _follow_camera() -> void:
	if terrain == null or not is_inside_tree():
		return
	var cam := get_viewport().get_camera_3d()
	if cam != null and (terrain as Terrain3D).get_camera() != cam:
		(terrain as Terrain3D).set_camera(cam)

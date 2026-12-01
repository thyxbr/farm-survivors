extends Node
## Elo entre o jogador local e a grama interativa do cenário novo (EnvV2): liga o modo interativo do
## SimpleGrassTextured, põe no jogador um corpo invisível na camada visual 17 (só a câmera da grama o vê),
## tira essa camada da câmera do jogo e manda a posição do jogador para a grama a cada quadro.
## Fica fora do player.gd de propósito: nada do jogador muda além desses dois nós visuais.

var _player: Node3D
var _sg: Node


func _ready() -> void:
	_sg = get_node_or_null(^"/root/SimpleGrass")
	if _sg:
		_sg.call("set_interactive", true)


func _process(_delta: float) -> void:
	if _sg == null:
		return
	if not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group(&"player") as Node3D
		if _player == null:
			return
		_hook(_player)
	_sg.set("player_position", _player.global_position)
	# a câmera ativa muda (cutscene de chegada, close de diálogo): nenhuma desenha a camada da grama
	var cam := get_viewport().get_camera_3d()
	if cam and cam.cull_mask & EnvV2.GRASS_LAYER:
		cam.cull_mask &= ~EnvV2.GRASS_LAYER


func _hook(p: Node3D) -> void:
	if p.get_node_or_null(^"EmpurraGrama") == null:
		var pusher := MeshInstance3D.new()
		pusher.name = "EmpurraGrama"
		var cap := CapsuleMesh.new()
		cap.radius = 0.5
		cap.height = 1.4
		pusher.mesh = cap
		pusher.position.y = 0.5
		pusher.layers = EnvV2.GRASS_LAYER
		pusher.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.add_child(pusher)

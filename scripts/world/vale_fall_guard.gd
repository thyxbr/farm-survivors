extends Node
## Rede de proteção do Vale (I4, Fase B): monstro que ficou ABAIXO do chão do .vhm volta para cima dele. Só onde os
## monstros são simulados (servidor dedicado e solo; o cliente online só desenha o que o servidor manda) e só no
## Vale (os outros mapas e as dungeons não mudam). O mundo cria este nó depois de montar o Vale.
##
## Critério: y < altura do chão − FALL_MARGIN, confirmado por um raio de cima para baixo nesse x, z que acerta o
## corpo do chão do Vale ACIMA do monstro (então ele está mesmo embaixo do terreno, não num pulo, numa rampa ou
## em outro corpo). O monstro volta para o chão + SPAWN_LIFT (a mesma folga do nascimento, world._spawn) sem
## velocidade vertical. Nada muda para quem está acima do chão.

const FALL_MARGIN := 0.5
const SPAWN_LIFT := 0.2
const CHECK_EVERY := 0.25

var ground: Node3D   ## chão do Vale (ground.gd com vhm)
var rescued := 0     ## quantas vezes trouxe um monstro de volta (o teste lê)
var _t := 0.0


func _physics_process(delta: float) -> void:
	_t -= delta
	if _t > 0.0 or ground == null or ground.get("vhm") == null:
		return
	_t = CHECK_EVERY
	var body: StaticBody3D = ground.get("_vhm_body")
	if body == null or not body.is_inside_tree():
		return
	var space := body.get_world_3d().direct_space_state
	var o := ground.global_position
	for e in get_tree().get_nodes_in_group("enemies"):
		if not (e is CharacterBody3D) or not is_instance_valid(e) or e.get("dead"):
			continue
		var p: Vector3 = e.global_position
		if Regions.region_at(p) != "vila":
			continue
		var h: float = ground.height_at(p.x - o.x, p.z - o.z)
		if is_nan(h) or p.y >= h - FALL_MARGIN:
			continue
		var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, h + 1.0, p.z), Vector3(p.x, p.y, p.z),
				body.collision_layer)
		var hit := space.intersect_ray(q)
		if hit.is_empty() or hit.collider != body or float(hit.position.y) < p.y + FALL_MARGIN:
			continue
		push_warning("Vale: monstro %s abaixo do chão em (%.1f, %.2f, %.1f), chão %.2f: volta para cima"
				% [e.name, p.x, p.y, p.z, h])
		e.global_position = Vector3(p.x, h + SPAWN_LIFT, p.z)
		var v: Vector3 = e.velocity
		e.velocity = Vector3(v.x, 0.0, v.z)
		rescued += 1

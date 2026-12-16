class_name AstralOrbAbilities
extends RefCounted
## Orbe Astral: habilidade do cajado na tecla 5 (ItemDB "staff_astral_orb", `aim: "ground"`). A tecla prepara e mostra
## o círculo no chão; o clique esquerdo confirma (Player._arm_area / confirm_area) e o módulo lê `player.area_point`.
##   1. Carga (0 .. T_RELEASE): o mago ergue o cajado; um orbe de água astral cresce na ponta enquanto fios de água
##      sobem em espiral em volta dele e entram no orbe, e pedrinhas do chão levitam.
##   2. Arremesso: o cajado desce apontando para o alvo e o orbe voa em arco (T_FLIGHT s) com rastro de fios
##      torcidos, linhas tracejadas, anéis de vento e respingos.
##   3. Impacto: estouro em cúpula que esfria em fumaça, poeira rasteira, pedras e rachaduras acesas; dano em área
##      (uma vez), atordoamento curto e empurrão para fora.
## Visual: AstralOrbFX (scripts/vfx/astral_orb). Os nós do efeito vivem na cena do mundo e se liberam sozinhos.
## Movimento: parado durante a carga e o arremesso; a esquiva só cancela na carga (sem dano; a mana e a recarga já
## saíram, como nas outras habilidades). Depois do arremesso o herói volta a andar e o orbe segue sozinho.
## Rede: o dono manda "staff_astral_orb" (a = posição, b = alvo): as réplicas tocam a mesma carga, voo e estouro,
## sem dano. Cancelado na carga: "staff_astral_orb_cancel".

const ID := "staff_astral_orb"
const CANCEL_EVENT := "staff_astral_orb_cancel"

const ORB_RADIUS := 0.8       ## raio do orbe cheio (m)
const T_CHARGE := 0.8         ## o orbe cresce até aqui (s)
const T_RELEASE := 0.9        ## solta o orbe (s)
const T_FLIGHT := 0.55        ## duração do voo (s)
const T_END := 1.3            ## o herói volta a se mexer (s)
const ARC_HEIGHT := 2.0       ## altura extra do arco do voo no meio do caminho (m)

## Dano: (BASE + INT x SP) x bônus, nos inimigos a RADIUS m do ponto (mais o raio de cada um).
const BASE := 45.0
const SP := 4.5
const RADIUS := 4.5           ## o mesmo `aim_radius` da habilidade (círculo da mira)
const STUN := 0.6
const KNOCKBACK := 5.0
const HITSTOP := 0.05
const CAMERA_BACK := 2.2      ## a câmera recua (m) na carga e no arremesso: o orbe cheio cabe na tela

## Arremesso: o cajado desce do alto da cabeça e aponta para o alvo, o tronco vai junto.
const THROW := {
	"arm_r": Vector3(-1.3, 0.05, -0.2), "elbow_r": -0.2, "wrist_r": 1.0,
	"arm_l": Vector3(-1.0, 0.2, 0.3), "elbow_l": -0.45, "wrist_l": 0.0,
	"twist": 0.12, "body_x": 0.24, "body_y": -0.05, "head_x": 0.12, "head_y": 0.0,
	"leg_l": -0.4, "knee_l": 0.42, "leg_r": 0.3, "knee_r": 0.3,
}


static func use(player: Node, id: String) -> bool:
	if id != ID:
		return false
	var at: Vector3 = player.area_point
	_begin(player, at)
	Network.send_event(ID, player.global_position, at)
	return true


static func _begin(player: Node, at: Vector3) -> void:
	var to: Vector3 = at - player.global_position
	var yaw: float = atan2(to.x, to.z) if Vector2(to.x, to.z).length() > 0.3 else player.model.rotation.y
	var d := {"at": at, "yaw": yaw, "released": false}
	var root := FX._scene()
	if root != null:   # servidor dedicado: sem visual (o dano é do cliente dono)
		var orb := AstralOrbFX.orb(root, ORB_RADIUS)
		orb.grow = 0.0
		orb.global_position = _orb_point(player, orb)
		d["orb"] = orb
		AstralOrbFX.motes(root, orb, T_CHARGE - 0.1)
		d["charge"] = AstralOrbFX.charge(root, player, orb)
		AstralOrbFX.ground_glow(root, orb)
		Sfx.play_at("arcane_cast", player.global_position, 0.05, -4.0 if player.remote else 0.0)
	player.begin_ability(ID, d)
	d["on_end"] = _on_end.bind(player, d)


## Onde o orbe fica na carga: acima da ponta do cajado, subindo conforme cresce (a esfera não engole o cajado).
static func _orb_point(player: Node, orb: AstralOrbFX.OrbNode) -> Vector3:
	return player.weapon_tip() + Vector3.UP * ORB_RADIUS * clampf(orb.grow, 0.0, 1.0) * 0.9


static func tick(player: Node, delta: float, _move_dir := Vector3.ZERO, _move_speed := 0.0) -> void:
	player.ability_t += delta
	var t: float = player.ability_t
	var d: Dictionary = player.ability_data
	player.model.rotation.y = lerp_angle(player.model.rotation.y, float(d.get("yaw", 0.0)), 1.0 - exp(-12.0 * delta))
	if not player.remote:
		player.velocity.x = move_toward(player.velocity.x, 0.0, 40.0 * delta)
		player.velocity.z = move_toward(player.velocity.z, 0.0, 40.0 * delta)
		player.cam_back = CAMERA_BACK
	var orb = d.get("orb")
	if not d.released:
		if orb != null and is_instance_valid(orb):
			orb.grow = smoothstep(0.08, T_CHARGE, t)
			orb.global_position = _orb_point(player, orb)
		if t >= T_RELEASE:
			_release(player, d)
	if t >= T_END:
		player.end_ability()


## Solta o orbe: as pedrinhas caem, o orbe voa em arco e estoura no alvo (o estouro fere só no dono).
static func _release(player: Node, d: Dictionary) -> void:
	d.released = true
	var charge = d.get("charge")
	if charge != null and is_instance_valid(charge):
		charge.stop()
	var orb = d.get("orb")
	var root := FX._scene()
	var at: Vector3 = d.at
	var owner_ref: WeakRef = null if player.remote else weakref(player)
	if root == null or orb == null or not is_instance_valid(orb):
		if owner_ref != null:   # sem visual (não deveria acontecer no cliente): o dano sai na hora certa mesmo assim
			player.get_tree().create_timer(T_FLIGHT).timeout.connect(_land.bind(at, null, owner_ref))
		return
	d.erase("orb")   # daqui em diante o voo é dono do orbe (o fim da habilidade não o libera)
	var side := randf() * TAU
	AstralOrbFX.bolt(root, orb, at + Vector3.UP * 0.3, T_FLIGHT, ARC_HEIGHT,
		func(p: Vector3) -> void: _land(Vector3(p.x, at.y, p.z), root, owner_ref, side))
	Sfx.play_at("arcane_cast", orb.global_position, 0.15, -6.0)


static func _land(at: Vector3, root: Node, owner_ref: WeakRef, side := 0.0) -> void:
	if root != null and is_instance_valid(root):
		AstralOrbFX.impact(root, at, 1.0, side)
		Sfx.play_at("explode", at, 0.1, -2.0)
	if owner_ref == null:
		return
	var player = owner_ref.get_ref()
	if player == null or not is_instance_valid(player):
		return
	_damage(player, at)


## Dano em área no ponto do estouro (só o dono: as réplicas só veem).
static func _damage(player: Node, at: Vector3) -> void:
	player.add_shake(0.25)
	var any := false
	for e in player.get_tree().get_nodes_in_group("enemies"):
		if e.dead:
			continue
		var flat := Vector2(e.global_position.x - at.x, e.global_position.z - at.z).length()
		if flat > RADIUS + e.radius or absf(e.global_position.y - at.y) > 3.0:
			continue
		var crit: bool = randf() < Game.crit_chance()
		var dmg := (BASE + Game.spell_power() * SP) * Game.damage_mult() * Game.ability_dmg_mult(ID) \
			* (1.8 if crit else 1.0) * randf_range(0.92, 1.08)
		e.take_damage(dmg, at, crit, 0.0, STUN, -KNOCKBACK, ElementRules.NEUTRAL)
		Game.on_damage_dealt(dmg, e.max_hp)
		any = true
	if any and HITSTOP > 0.0:
		FXEpic.hit_stop(HITSTOP)


static func release(_player: Node) -> void:
	pass


## A esquiva cancela só na carga (o orbe ainda não saiu).
static func can_dodge_cancel(player: Node) -> bool:
	return player.ability == ID and not player.ability_data.get("released", false)


static func dodge_cancel(player: Node) -> void:
	player.end_ability()


## Fim por qualquer caminho: na carga, o orbe se desfaz (sem dano) e as pedrinhas caem; depois do arremesso o voo
## segue sozinho.
static func _on_end(player: Node, d: Dictionary) -> void:
	if d.get("released", false):
		return
	var charge = d.get("charge")
	if charge != null and is_instance_valid(charge):
		charge.stop()
	var orb = d.get("orb")
	if orb != null and is_instance_valid(orb):
		orb.queue_free()
	if not player.remote:
		Network.send_event(CANCEL_EVENT, player.global_position, Vector3.ZERO)


## Pose: o cajado sobe com as duas mãos (a mesma da Chuva de Meteoros) e, no arremesso, desce apontando o alvo.
static func pose(player: Node, p: Dictionary) -> void:
	var t: float = player.ability_t
	if t < T_RELEASE:
		KnightAnim.meteor_pose(p, clampf(t / 0.4, 0.0, 1.0), clampf((t - 0.3) / 0.5, 0.0, 1.0) * 0.5)
		return
	KnightAnim.meteor_pose(p, 1.0, 0.0)
	var go := KnightAnim.ease_curve((t - T_RELEASE + 0.06) / 0.16, "out")
	var back := KnightAnim.ease_curve((t - (T_END - 0.2)) / 0.2, "io")
	var w := go * (1.0 - back)
	for j in THROW:
		p[j] = lerp(p[j], THROW[j], w)
	p["two_hand"] = lerpf(float(p.get("two_hand", 0.0)), 0.0, back)


static func play_remote(player: Node, kind: String, _a: Vector3, b: Vector3) -> void:
	match kind:
		ID:
			_begin(player, b)
		CANCEL_EVENT:
			if player.ability == ID:
				player.end_ability()


## Monta malhas e nuvens (AstralOrbFX.prewarm) e toca um orbe e um estouro bem abaixo do mapa, para os shaders e
## pipelines ficarem prontos antes do primeiro uso da sessão. Chamado (deferred) pelo jogador local.
static func prewarm_instances(at: Node3D) -> void:
	var root := FX._scene()
	# sem tela (servidor dedicado, testes): nada é desenhado, não vale montar as malhas no carregamento
	if root == null or at == null or not is_instance_valid(at) or not at.is_inside_tree() \
			or DisplayServer.get_name() == "headless":
		return
	AstralOrbFX.prewarm()
	var p := at.global_position + Vector3(0, -200, 0)
	var orb := AstralOrbFX.orb(root, ORB_RADIUS)
	orb.global_position = p
	AstralOrbFX.bolt(root, orb, p + Vector3(0, 0, -2), 0.3, 0.5,
		func(q: Vector3) -> void: AstralOrbFX.impact(root, q, 1.0, 0.0))

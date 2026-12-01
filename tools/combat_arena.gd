extends Node
## Arena de combate da Vertical Slice (VS1): um jogador, solo, num personagem descartável
## (user://demo_solo.json, apagado a cada vez: não mexe no save solo).
##   godot --path . res://scenes/world.tscn -- --combatarena --weapon=iron_sword
## Leva o herói para a Arena da Horda (scenes/maps/arena.tscn) SEM ligar o Desafio da Horda, sobe para o nível 5
## (Investida, Golpe Sísmico e Fúria Picante liberadas; o Vórtice pede o 6) e põe um Esqueleto Guerreiro (melee) e
## um Esqueleto Mago (à distância). Inimigo morto volta depois de RESPAWN s no ponto dele. Abates não dão XP, loot,
## missão nem bestiário (Enemy.no_rewards). Morrer não abre a tela de morte da vila nem cobra ouro: o herói volta
## no ponto da arena e os inimigos recomeçam.
##   G  recomeça os inimigos (T e H já são do jogo: trocar comida e ajuda do HUD)

## Onde cada um nasce, relativo ao centro da arena (World.ARENA). O mago fica mais longe: ele mantém ~8 m.
const PLAYER_AT := Vector3(0, 0.5, 8)
const SPAWNS := [
	{"kind": "esqueleto", "at": Vector3(0, 0.3, -4)},
	{"kind": "esqueleto_mago", "at": Vector3(7, 0.3, -9)},
]
const LEVEL := 5
const RESPAWN := 4.0
const REVIVE_DELAY := 1.8

var _world: Node
var _player: Player
var _center := Vector3.ZERO
var _mobs: Array = []        ## um por SPAWNS (null = morto, esperando voltar)
var _wait: Array = []        ## segundos até o inimigo de cada SPAWNS voltar (< 0 = vivo)
var _kills := 0
var _deaths := 0
var _gold0 := 0
var _ready_done := false
var _reviving := false
var _label: Label


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var layer := CanvasLayer.new()
	layer.layer = 50
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(20, 120)
	_label.add_theme_font_size_override("font_size", 18)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 6)
	_label.text = "Arena de combate: preparando..."
	layer.add_child(_label)
	if not Array(OS.get_cmdline_user_args()).any(func(a: String) -> bool: return a.begins_with("--weapon=")):
		# sem --weapon= o personagem seria o do save solo de verdade: a arena não mexe nele
		_label.text = "Arena de combate: use junto com --weapon=iron_sword (personagem descartável)."
		push_warning("--combatarena precisa de --weapon=<arma> (personagem descartável)")
		return
	_setup()


func _setup() -> void:
	# espera o mundo e o jogador local (mesmo padrão das demos em tools/)
	while true:
		await get_tree().create_timer(0.5).timeout
		for p in get_tree().get_nodes_in_group("players"):
			if not p.remote:
				_player = p
		if _player != null and Game.char_class != "" and Game.equipment.get("weapon", "") != "":
			break
	_world = get_tree().current_scene
	await get_tree().create_timer(0.5).timeout
	Econ.test_force_level(maxi(Game.level, LEVEL))
	Game.kit_changed.emit()   # o HUD redesenha a barra com as habilidades do nível novo
	# a morte é da arena: sem a tela de morte da vila nem a penalidade de ouro (World._respawn)
	if _world.has_method("_on_player_died") and _player.died.is_connected(_world._on_player_died):
		_player.died.disconnect(_world._on_player_died)
	_player.died.connect(_on_player_died)
	_center = _world.get("ARENA") if _world.get("ARENA") != null else MapData.origin("arena")
	_player.spawn_point = _center + PLAYER_AT   # caiu da borda: volta para a arena, não para a vila
	_place_player()
	_hide_exploration_hud()
	_gold0 = Game.gold
	await get_tree().create_timer(0.3).timeout
	_reset_mobs()
	_ready_done = true
	print("[combat_arena] pronta: centro %s, kit %s" % [_center, Game.ability_kit()])
	if "--combatarena-selftest" in OS.get_cmdline_user_args():
		_selftest()


# ------------------------------------------------------------ autoteste (--combatarena-selftest)
## Roteiro automático da VS1: confere a arena, os inimigos, o golpe, a esquiva, as três habilidades, a morte e a
## volta dos inimigos, e a morte e a volta do herói sem custo. Imprime "[combat_arena] OK/FALHOU ..." e fecha o jogo
## com código 0 (tudo passou) ou 1.
var _fails := 0
var _checks := 0
var _seen := {}   ## tipo do inimigo -> {ataque: true} (anotado em _process)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[combat_arena] %s %s" % ["OK    " if ok else "FALHOU", what])


func _wait_s(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _selftest() -> void:
	var xp0 := Game.xp
	var lv0 := Game.level
	# 1. arena sem Horda
	_check(_world.get("survival") == null, "Desafio da Horda não foi ligado (world.survival == null)")
	_check(not bool(Game.run_mods.get("active", false)), "run_mods da Horda desligado")
	_check(_player.global_position.distance_to(_center + PLAYER_AT) < 1.5, "herói no ponto da arena %s" % (_center + PLAYER_AT))
	_check(Game.level >= LEVEL, "herói no nível %d" % Game.level)
	var kit := Game.ability_kit()
	_check(kit.slice(0, 3) == ["sword_charge", "sword_quake", "sword_fury"], "kit 1-3 = Investida, Golpe Sísmico, Fúria (%s)" % [kit])
	for id in ["sword_charge", "sword_quake", "sword_fury"]:
		_check(Game.knows_ability(id), "%s liberada" % ItemDB.ABILITIES[id].name)
	# 2. os dois inimigos
	var alive := _mobs.filter(func(e) -> bool: return e != null and is_instance_valid(e) and not e.dead)
	_check(alive.size() == 2, "dois inimigos vivos")
	_check(_mobs[0] != null and _mobs[0].kind == "esqueleto" and _mobs[0].ai() == "melee", "esqueleto melee (ai %s)" % (_mobs[0].ai() if _mobs[0] else "?"))
	_check(_mobs[1] != null and _mobs[1].kind == "esqueleto_mago" and _mobs[1].ai() == "ranged", "esqueleto mago à distância")
	# 3. eles atacam: o herói parado leva dano em até 15 s
	var hp0 := Game.hp
	var hit_kinds := {}
	var t := 0.0
	while t < 15.0 and Game.hp >= hp0 - 0.5:
		for e in _mobs:
			if e != null and is_instance_valid(e) and e.state == "attack":
				hit_kinds[e.kind] = e.attack_kind
		await _wait_s(0.1)
		t += 0.1
	_check(Game.hp < hp0 - 0.5, "herói levou dano dos inimigos (%.0f -> %.0f em %.1f s; ataques vistos %s)" % [hp0, Game.hp, t, hit_kinds])
	Game.hp = Game.max_hp()
	# 4. golpe básico e combo de 3 (o esqueleto melee bem na frente)
	_park_melee(1.6)
	var mhp: float = _mobs[0].hp
	var max_combo := 0
	for i in 3:
		_player._try_attack()
		var tt := 0.0
		while _player.attacking and tt < 1.5:
			max_combo = maxi(max_combo, _player.combo)
			await get_tree().physics_frame
			tt += get_physics_process_delta_time()
		Game.stamina = Game.max_stamina()
		_park_melee(1.6)
	_check(max_combo == 3, "combo de 3 golpes (chegou a %d)" % max_combo)
	_check(_mobs[0] == null or _mobs[0].hp < mhp, "golpes tiraram vida do esqueleto (%.0f -> %.0f)" % [mhp, _mobs[0].hp if _mobs[0] else 0.0])
	# 5. esquiva: rola e fica imune
	await _wait_s(0.5)
	var p0 := _player.global_position
	_player._try_dodge(Vector3.RIGHT)
	_check(_player.dodge_timer > 0.0 and _player.invuln > 0.0, "esquiva começou com imunidade")
	await _wait_s(0.5)
	_check(_player.global_position.distance_to(p0) > 2.5, "esquiva deslocou o herói (%.1f m)" % _player.global_position.distance_to(p0))
	# 6. as três habilidades (cada uma começa, termina e entra em recarga)
	for id in ["sword_charge", "sword_quake", "sword_fury"]:
		await _wait_s(0.4)
		Game.stamina = Game.max_stamina()
		_park_melee(3.0)
		_player.cast(id)
		_check(_player.ability == id, "%s começou" % ItemDB.ABILITIES[id].name)
		var ta := 0.0
		while _player.ability == id and ta < 6.0:
			await _wait_s(0.1)
			ta += 0.1
		_check(_player.ability == "" and float(_player.cooldowns.get(id, 0.0)) > 0.0,
			"%s terminou (%.1f s) e está em recarga (%.1f s)" % [ItemDB.ABILITIES[id].name, ta, float(_player.cooldowns.get(id, 0.0))])
	_check(Game.has_buff("sword_fury"), "buff da Fúria Picante ativo")
	# 7. inimigo morre, não dá prêmio e volta
	Game.hp = Game.max_hp()
	var gold0 := Game.gold
	var tw := 0.0
	while (_mobs[0] == null or not is_instance_valid(_mobs[0])) and tw < RESPAWN + 1.0:   # as habilidades podem já ter matado
		await _wait_s(0.1)
		tw += 0.1
	_check(_mobs[0] != null, "esqueleto vivo para o teste do abate")
	if _mobs[0] == null:
		print("[combat_arena] FALHOU: roteiro interrompido")
		get_tree().quit(1)
		return
	var k0 := _kills
	_mobs[0].take_damage(99999.0, _player.global_position, false)
	await _wait_s(0.3)
	_check(_kills == k0 + 1 and _mobs[0] == null, "esqueleto morreu")
	_check(Game.xp == xp0 and Game.level == lv0 and Game.gold == gold0, "abate sem XP, nível ou ouro (xp %d->%d, ouro %d->%d)" % [xp0, Game.xp, gold0, Game.gold])
	await _wait_s(RESPAWN + 0.5)
	_check(_mobs[0] != null and is_instance_valid(_mobs[0]) and not _mobs[0].dead, "esqueleto voltou depois de %.0f s" % RESPAWN)
	# 8. herói morre e volta na arena sem custo
	_player.invuln = 0.0
	gold0 = Game.gold
	_player.take_damage(999999.0, _player.global_position + Vector3.FORWARD)
	_check(_player.dead, "herói morreu")
	await _wait_s(REVIVE_DELAY + 0.6)
	_check(not _player.dead and Game.hp >= Game.max_hp() - 0.5, "herói voltou com vida cheia")
	_check(_player.global_position.distance_to(_center + PLAYER_AT) < 1.5, "voltou no ponto da arena")
	_check(Game.gold == gold0, "sem penalidade de ouro (%d -> %d)" % [gold0, Game.gold])
	_check(_world.get("modal") == null and not get_tree().paused, "sem tela de morte nem pausa da vila")
	_check(_mobs.all(func(e) -> bool: return e != null and is_instance_valid(e) and not e.dead), "inimigos recomeçaram")
	_check(_world.get("survival") == null, "Horda continua desligada")
	_check(_seen.get("esqueleto", {}).has("swing"), "esqueleto deu golpes corpo a corpo (%s)" % [_seen.get("esqueleto", {}).keys()])
	_check(_seen.get("esqueleto_mago", {}).has("shoot"), "esqueleto mago atirou (%s)" % [_seen.get("esqueleto_mago", {}).keys()])
	print("[combat_arena] %s: %d/%d verificações" % ["PASSOU" if _fails == 0 else "FALHOU", _checks - _fails, _checks])
	get_tree().quit(0 if _fails == 0 else 1)


## Autoteste: põe o esqueleto melee `d` m à frente do herói, parado (o golpe dele não atrapalha o roteiro).
func _park_melee(d: float) -> void:
	var e = _mobs[0]
	if e == null or not is_instance_valid(e) or e.dead:
		return
	e.global_position = _player.global_position + _player.facing() * d
	e.velocity = Vector3.ZERO
	e.stagger = 0.5


func _place_player() -> void:
	_player.global_position = _center + PLAYER_AT
	_player.velocity = Vector3.ZERO
	# de frente para os inimigos (-z) com a câmera atrás
	_player.model.rotation.y = PI
	_player.cam_yaw.rotation.y = 0.0


## Tira todos e cria de novo os de SPAWNS, cada um no seu ponto.
func _reset_mobs() -> void:
	for e in _mobs:
		if e != null and is_instance_valid(e):
			e.queue_free()
	_mobs.clear()
	_wait.clear()
	for i in SPAWNS.size():
		_mobs.append(null)
		_wait.append(-1.0)
		_spawn(i)


func _spawn(i: int) -> void:
	var s: Dictionary = SPAWNS[i]
	var e := Enemy.new()
	e.kind = s.kind
	e.no_rewards = true
	_world.add_child(e)
	e.global_position = _center + s.at
	e.home = e.global_position
	e.died.connect(_on_mob_died.bind(i))
	_mobs[i] = e
	_wait[i] = -1.0


func _on_mob_died(_e: Enemy, i: int) -> void:
	_kills += 1
	Game.kill_lifesteal()   # a cura por abate da Fúria Picante (no mundo vem junto com o prêmio do abate)
	_mobs[i] = null
	_wait[i] = RESPAWN


func _on_player_died() -> void:
	if _reviving:
		return
	_reviving = true
	_deaths += 1
	await get_tree().create_timer(REVIVE_DELAY).timeout
	_player.revive(_center + PLAYER_AT)   # vida, mana e fôlego cheios e 2 s de imunidade; sem custo
	_place_player()
	_reset_mobs()
	_reviving = false


## Some com o que é de exploração (missões, minimapa, bússola, selo da temporada); vida, mana, fôlego, barra de
## habilidades, avisos e números de dano ficam. O HUD reacende o minimapa e o selo a cada quadro, então
## _process apaga de novo (este nó roda depois do mundo: é filho da raiz adicionado depois).
func _hide_exploration_hud() -> void:
	var hud = _world.get("hud")
	if hud == null:
		return
	hud.hide_quests = true
	for k in ["_minimap_frame", "_minimap_hint", "season_badge", "_compass", "_compass_label"]:
		var c = hud.get(k)
		if c is CanvasItem:
			c.visible = false


func _process(delta: float) -> void:
	if not _ready_done or not is_instance_valid(_player):
		return
	_hide_exploration_hud()
	for i in SPAWNS.size():
		var m = _mobs[i]
		if m != null and is_instance_valid(m) and m.state == "attack":
			if not _seen.has(m.kind):
				_seen[m.kind] = {}
			_seen[m.kind][m.attack_kind] = true
		if _wait[i] >= 0.0:
			_wait[i] -= delta
			if _wait[i] < 0.0:
				_spawn(i)
	var lines := []
	for i in SPAWNS.size():
		var e = _mobs[i]
		if e != null and is_instance_valid(e) and not e.dead:
			lines.append("%s: %d/%d  (%s)" % [e.display_name, int(ceil(e.hp)), int(e.max_hp), e.state])
		else:
			lines.append("%s: volta em %.1f s" % [Enemy.TYPES[SPAWNS[i].kind].name, maxf(_wait[i], 0.0)])
	var kit := Game.ability_kit()
	var cds := []
	for id in kit.slice(0, 3):
		var cd: float = _player.cooldowns.get(id, 0.0)
		cds.append("%s %s" % [ItemDB.ABILITIES[id].name, ("%.1fs" % cd) if cd > 0.0 else "pronta"])
	_label.text = "Arena de combate (VS1)   [G] recomeçar inimigos\n" \
		+ "\n".join(lines) + "\n" \
		+ "  |  ".join(cds) + "\n" \
		+ "abates: %d   mortes: %d   ouro: %d (início %d)" % [_kills, _deaths, Game.gold, _gold0]


func _unhandled_input(ev: InputEvent) -> void:
	if not _ready_done or not (ev is InputEventKey) or not ev.pressed or ev.echo:
		return
	match ev.keycode:
		KEY_G:
			_reset_mobs()

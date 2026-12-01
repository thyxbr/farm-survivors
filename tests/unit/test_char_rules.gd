extends RefCounted
## CharState + CharRules + LootRules: regras do personagem puras, com as tabelas reais de data/balance.

var _bt: BalanceTables


func _tables() -> BalanceTables:
	if _bt == null:
		_bt = BalanceTables.load_dir("res://data/balance")
	return _bt


func _price(id: String) -> int:
	return int(_tables().get_table("items")[id]["price"])


func _count(s: CharState, id: String) -> int:
	var n := 0
	for slot in s.inventory:
		if slot.id == id:
			n += int(slot.qty)
	return n


## Personagem vazio (sem kit inicial) para os testes fixarem valores sem ruído.
func _blank(gold := 0) -> CharState:
	var s := CharState.new_character(_tables())
	s.inventory = []
	s.gold = gold
	return s


func _has_event(r: Dictionary, t: String) -> bool:
	for e in r.events:
		if e.t == t:
			return true
	return false


# ---------------------------------------------------------------- estado
func test_new_character_matches_new_game() -> void:
	var s := CharState.new_character(_tables())
	T.eq(s.level, 1, "nível")
	T.eq(s.gold, 25, "ouro inicial")
	T.eq(s.attributes, {"str": 5, "int": 5, "vit": 5, "agi": 5}, "atributos")
	var eq := CharRules.empty_equipment()
	eq.pickaxe = "pickaxe_stone"
	eq.axe = "axe_stone"
	T.eq(s.equipment, eq, "sem equipamento de combate (nem arma) até escolher a classe; só as ferramentas de pedra")
	T.eq(s.char_class, "", "sem classe")
	T.eq(_count(s, "health_potion"), 3, "poções")
	T.eq(_count(s, "seed_wheat"), 4, "sementes de trigo")
	T.eq(_count(s, "short_bow") + _count(s, "apprentice_staff") + _count(s, "leather_cap"), 0, "sem kit de armas")
	T.eq(s.farm.unlocked, 6, "canteiros abertos")
	T.eq(s.farm.plots.size(), 12, "canteiros")
	T.eq(s.hp, 110.0, "vida cheia do nível 1")
	T.eq(s.mp, 55.0, "mana cheia do nível 1")


func test_state_roundtrip_json() -> void:
	var s := CharState.new_character(_tables())
	s.world_pos = Vector3(1.5, 0.5, -3.0)
	s.world_yaw = 0.7
	s.quests = {"slimes": {"state": "active", "progress": 2}}
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var b := CharState.from_dict(d)
	T.eq(b.to_dict(), s.to_dict(), "volta igual depois do JSON")
	T.eq(typeof(b.gold), TYPE_INT, "ouro int")
	T.eq(typeof(b.inventory[0].qty), TYPE_INT, "qty int")
	T.eq(b.world_pos, Vector3(1.5, 0.5, -3.0), "posição")


# ---------------------------------------------------------------- loja
func test_buy_and_sell() -> void:
	var bt := _tables()
	var s := _blank(100)
	var p := _price("health_potion")
	var r := CharRules.buy(s, bt, "health_potion")
	T.ok(r.ok, "compra")
	T.eq(s.gold, 100 - p, "ouro descontado")
	T.eq(_count(s, "health_potion"), 1, "uma poção")
	T.ok(_has_event(r, "looted"), "evento looted")
	r = CharRules.sell(s, bt, "health_potion")
	T.ok(r.ok, "venda")
	T.eq(s.gold, 100 - p + int(ceil(p * 0.5)), "metade arredondada para cima")
	T.eq(_count(s, "health_potion"), 0, "sem poção")
	T.eq(CharRules.sell(s, bt, "health_potion").err, "sem_item", "vender o que não tem")


func test_buy_not_in_shop() -> void:
	var bt := _tables()
	var s := _blank(99999)
	var before := s.to_dict()
	var r := CharRules.buy(s, bt, "dragonfang")
	T.ok(not r.ok, "falha")
	T.eq(r.err, "nao_vende", "lendário não está na loja")
	T.eq(s.to_dict(), before, "estado igual")
	T.ok(CharRules.buy(s, bt, "seed_pumpkin").ok, "semente de cultura pode")


func test_buy_double_without_gold() -> void:
	var bt := _tables()
	var s := _blank(_price("iron_sword"))
	T.ok(CharRules.buy(s, bt, "iron_sword").ok, "primeira")
	var r := CharRules.buy(s, bt, "iron_sword")
	T.eq(r.err, "ouro_insuficiente", "segunda")
	T.eq(s.gold, 0, "ouro zerado, não negativo")
	T.eq(_count(s, "iron_sword"), 1, "só uma espada")


# ---------------------------------------------------------------- equipamento
func test_equip_offhand_needs_class() -> void:
	var bt := _tables()
	var s := _blank()
	s.inventory = [{"id": "arcane_orb", "qty": 1}]
	var r := CharRules.equip(s, bt, "arcane_orb")
	T.eq(r.err, "exige_classe", "orbe com espada")
	T.eq(r.events[0].text, "Orbe Arcano exige cajado.", "texto do aviso")
	T.eq(s.equipment.offhand, "", "nada equipado")
	T.eq(_count(s, "arcane_orb"), 1, "continua na mochila")
	s.inventory.append({"id": "knight_shield", "qty": 1})
	s.level = CharRules.item_level(bt, "knight_shield")
	T.ok(CharRules.equip(s, bt, "knight_shield").ok, "escudo com espada")
	T.eq(s.equipment.offhand, "knight_shield", "escudo equipado")


func test_back_slot_takes_cape() -> void:
	var bt := _tables()
	var s := _blank()
	T.ok(s.equipment.has("back"), "personagem novo tem o espaço das costas")
	T.eq(CharRules.slot_of(bt, "traveler_cape"), "back", "capa vai nas costas")
	CharRules.add_item(s, bt, "traveler_cape", 1)
	T.ok(CharRules.equip(s, bt, "traveler_cape").ok, "equipa a capa")
	T.eq(s.equipment.back, "traveler_cape", "capa nas costas")
	T.eq(_count(s, "traveler_cape"), 0, "saiu da mochila")
	T.ok(CharRules.unequip(s, bt, "back").ok, "tira a capa")
	T.eq(_count(s, "traveler_cape"), 1, "voltou para a mochila")


func test_old_save_gets_empty_back_slot() -> void:
	var bt := _tables()
	var d: Dictionary = _blank().to_dict()
	d.equipment.erase("back")
	var s := CharState.from_dict(d, bt)
	T.eq(s.equipment.get("back", "x"), "", "save antigo ganha o espaço das costas vazio")


func test_equip_swaps_back_to_bag() -> void:
	var bt := _tables()
	var s := _blank()
	CharRules.choose_class(s, bt, "warrior", "m")
	s.level = CharRules.item_level(bt, "iron_sword")
	s.inventory = [{"id": "iron_sword", "qty": 1}]
	var r := CharRules.equip(s, bt, "iron_sword")
	T.ok(r.ok, "equipa")
	T.eq(s.equipment.weapon, "iron_sword", "nova arma")
	T.eq(_count(s, "azure_edge"), 1, "a antiga volta")
	T.eq(_count(s, "iron_sword"), 0, "a nova sai da mochila")
	T.eq(r.events[-1].text, "Equipado: Espada de Ferro", "aviso")
	T.eq(CharRules.equip(s, bt, "iron_sword").err, "sem_item", "não tem outra")
	T.ok(CharRules.unequip(s, bt, "weapon").ok, "desequipa")
	T.eq(s.equipment.weapon, "", "mão vazia")
	T.eq(_count(s, "iron_sword"), 1, "volta para a mochila")
	T.eq(CharRules.unequip(s, bt, "weapon").err, "slot_vazio", "nada para tirar")


func test_weapon_change_returns_offhand() -> void:
	var bt := _tables()
	var s := _blank()
	CharRules.choose_class(s, bt, "warrior", "m")
	s.inventory = [{"id": "knight_shield", "qty": 1}]
	s.level = CharRules.item_level(bt, "knight_shield")
	CharRules.equip(s, bt, "knight_shield")
	T.eq(s.equipment.offhand, "knight_shield", "escudo equipado")
	# a classe é fixa: o escudo só volta para a mochila na escolha da classe de um personagem que o tinha
	var s2 := _blank()
	s2.equipment.offhand = "knight_shield"
	var r := CharRules.choose_class(s2, bt, "mage", "m")
	T.ok(r.ok, "escolheu mago")
	T.eq(s2.equipment.offhand, "", "escudo sai da mão")
	T.eq(_count(s2, "knight_shield"), 1, "escudo na mochila")


func test_two_handed_frees_offhand() -> void:
	var bt := _tables()
	var s := _blank()
	CharRules.choose_class(s, bt, "warrior", "m")
	s.level = 50
	s.inventory = [{"id": "knight_shield", "qty": 1}, {"id": "iron_zweihander", "qty": 1}]
	T.ok(CharRules.two_handed(bt, "iron_zweihander"), "montante é de duas mãos")
	T.ok(not CharRules.two_handed(bt, "iron_sword"), "espada comum não é")
	CharRules.equip(s, bt, "knight_shield")
	T.eq(s.equipment.offhand, "knight_shield", "escudo equipado")
	var r := CharRules.equip(s, bt, "iron_zweihander")
	T.ok(r.ok, "equipa a montante")
	T.eq(s.equipment.offhand, "", "o escudo sai da mão")
	T.eq(_count(s, "knight_shield"), 1, "o escudo volta para a mochila")
	T.eq(CharRules.equip(s, bt, "knight_shield").err, "duas_maos", "com a montante não entra escudo")
	T.eq(s.equipment.offhand, "", "mão secundária continua vazia")
	T.eq(_count(s, "knight_shield"), 1, "escudo continua na mochila")
	CharRules.add_item(s, bt, "iron_sword", 1)
	CharRules.equip(s, bt, "iron_sword")
	T.ok(CharRules.equip(s, bt, "knight_shield").ok, "de volta à espada comum, o escudo entra")


# ---------------------------------------------------------------- consumo e cozinha
func test_consume() -> void:
	var bt := _tables()
	var s := _blank()
	s.inventory = [{"id": "health_potion", "qty": 2}, {"id": "carrot", "qty": 1}, {"id": "iron_sword", "qty": 1}]
	T.ok(CharRules.consume(s, bt, "health_potion", 0.0).ok, "poção")
	T.eq(_count(s, "health_potion"), 1, "tirou uma")
	var r := CharRules.consume(s, bt, "carrot", 0.0)
	T.ok(r.ok, "colheita crua")
	T.eq(r.events[0].text, "Comeu Cenoura", "aviso")
	T.eq(CharRules.consume(s, bt, "carrot", 0.0).err, "sem_item", "acabou")
	T.eq(CharRules.consume(s, bt, "iron_sword", 0.0).err, "nao_consumivel", "espada não se come")


func test_food_buffs_are_generic() -> void:
	var bt := _tables()
	var items: Dictionary = bt.get_table("items")
	var buffs: Dictionary = bt.get_table("buffs")
	var combat := ["damage", "crit", "defense", "lifesteal", "cooldown", "speed", "max_hp_flat", "regen"]
	var n := 0
	for id in items:
		if items[id].get("type", "") != "food":
			continue
		T.ok(not items[id].has("special"), "%s sem special" % id)
		if not items[id].has("buff"):
			continue
		n += 1
		T.ok(items[id].buff is String and buffs.has(items[id].buff), "%s aponta para um buff da tabela" % id)
		for k in buffs[items[id].buff].add:
			T.ok(not k in combat, "%s: bônus de comida sem combate (%s)" % [id, k])
	T.eq(n, 8, "8 comidas com buff")
	for id in ["sword_fury", "bow_focus", "staff_ember", "scepter_ward", "scepter_feast"]:
		T.ok(buffs.has(id) and buffs[id].time > 0.0, "buff de habilidade %s" % id)
	var s := _blank()
	s.inventory = [{"id": "spicy_soup", "qty": 1}]
	var r := CharRules.consume(s, bt, "spicy_soup", 0.0)
	T.ok(r.events[0].text.contains("Calor Picante"), "aviso mostra o buff novo")


func test_cook() -> void:
	var bt := _tables()
	var s := _blank()
	s.inventory = [{"id": "wheat", "qty": 1}]
	var r := CharRules.cook(s, bt, "bread", 1)
	T.eq(r.err, "faltam_ingredientes", "falta trigo")
	T.eq(r.events[0].text, "Faltam ingredientes.", "aviso")
	T.eq(_count(s, "wheat"), 1, "nada gasto")
	s.inventory = [{"id": "wheat", "qty": 4}]
	r = CharRules.cook(s, bt, "bread", 2)
	T.ok(r.ok, "cozinha")
	T.eq(r.n, 2, "dois pães")
	T.eq(_count(s, "bread"), 2, "na mochila")
	T.eq(_count(s, "wheat"), 0, "trigo gasto")
	T.eq(CharRules.cook(s, bt, "nao_existe", 1).err, "receita_invalida", "receita inválida")


# ---------------------------------------------------------------- progressão
func test_kill_levels_up() -> void:
	var bt := _tables()
	var s := _blank()
	var need1 := CharRules.xp_to_next(1, bt)
	var r := CharRules.kill(s, bt, "slime", need1)
	T.ok(r.ok, "ok")
	T.eq(s.level, 2, "nível 2")
	T.eq(s.xp, 0, "xp zerado")
	T.eq(s.stat_points, 3, "3 pontos")
	T.eq(s.kills, 1, "abate contado")
	T.ok(_has_event(r, "level_up"), "evento level_up")
	T.eq(r.events[0].text, "+%d XP" % need1, "aviso de XP")
	T.eq(r.events[1].text, "Nível 2! +3 pontos de atributo (C)", "aviso de nível")
	T.eq(r.events[2].t, "level_up", "sem habilidade nova da espada no nível 2")
	# nível 3: o Golpe Sísmico da espada; o aviso vem do kit (ABILITIES), não da tabela de magias
	var s3 := _blank()
	s3.level = 2
	var r3 := CharRules.kill(s3, bt, "slime", CharRules.xp_to_next(2, bt))
	T.eq(s3.level, 3, "nível 3")
	T.eq(r3.events[2].text, "Nova habilidade: Golpe Sísmico [2]", "habilidade nova do kit")
	# espada + escudo: no nível 3 chegam o Terremoto Devastador (slot 2, no lugar do Golpe Sísmico) e o Martelo de
	# Energia (slot 4, no lugar do Turbilhão)
	var ss := _blank()
	ss.level = 2
	ss.equipment["offhand"] = "wooden_shield"
	var rs := CharRules.kill(ss, bt, "slime", CharRules.xp_to_next(2, bt))
	var got := [rs.events[2].text, rs.events[3].text]
	got.sort()
	T.eq(got, ["Nova habilidade: Martelo de Energia [4]", "Nova habilidade: Terremoto Devastador [2]"],
		"com escudo: o Terremoto na tecla 2 e o Martelo na tecla 4")
	T.eq(rs.events[4].t, "level_up", "um aviso por habilidade nova")
	# cajado equipado: Nova Gélida (nível 3), não a Cura da tabela de magias
	var sc := _blank()
	sc.level = 2
	sc.equipment["weapon"] = "apprentice_staff"
	var rc := CharRules.kill(sc, bt, "slime", CharRules.xp_to_next(2, bt))
	T.eq(rc.events[2].text, "Nova habilidade: Nova Gélida [2]", "kit do cajado")


func test_kill_xp_scaled_by_level_diff() -> void:
	var bt := _tables()
	var s := _blank()
	s.level = 12
	CharRules.kill(s, bt, "slime", 100, 2)
	T.eq(s.xp, 5, "monstro 10 níveis abaixo: 5%")
	s.xp = 0
	CharRules.kill(s, bt, "slime", 100, 12)
	T.eq(s.xp, 100, "mesmo nível: 100%")
	s.xp = 0
	CharRules.kill(s, bt, "slime", 100, 0)
	T.eq(s.xp, 100, "sem nível: sem ajuste")


func test_kill_xp_uses_group_level() -> void:
	var bt := _tables()
	var s := _blank()
	s.level = 5
	CharRules.kill(s, bt, "goblin", 100, 7, 14)
	T.eq(s.xp, 25, "grupo de nível 14 contra monstro 7: 25%")


func test_level_cap_50() -> void:
	var bt := _tables()
	var s := _blank()
	s.level = 49
	CharRules.grant(s, bt, 0, 10_000_000, {})
	T.eq(s.level, 50, "chegou ao 50")
	T.eq(s.xp, 0, "excesso descartado")
	var r := CharRules.grant(s, bt, 0, 1000, {})
	T.eq(s.level, 50, "continua no 50")
	T.eq(s.xp, 0, "sem XP no máximo")
	T.ok(not _has_event(r, "notify"), "sem aviso de XP no máximo")


func test_xp_to_next_delegates() -> void:
	var bt := _tables()
	T.eq(CharRules.xp_to_next(10, bt), ProgressionRules.xp_to_next(bt, 10), "delega")
	T.eq(CharRules.xp_to_next(50, bt), 0, "0 no máximo")


func test_spend_point() -> void:
	var bt := _tables()
	var s := _blank()
	T.eq(CharRules.spend_point(s, bt, "str").err, "sem_pontos", "sem pontos")
	s.stat_points = 1
	T.eq(CharRules.spend_point(s, bt, "sorte").err, "atributo_invalido", "atributo inválido")
	T.ok(CharRules.spend_point(s, bt, "str").ok, "gasta")
	T.eq(s.attributes.str, 6, "força 6")
	T.eq(s.stat_points, 0, "zero pontos")


func test_grant() -> void:
	var bt := _tables()
	var s := _blank()
	var r := CharRules.grant(s, bt, 7, 10, {"slime_gel": 2, "iron_sword": 2})
	T.ok(r.ok, "ok")
	T.eq(s.gold, 7, "ouro")
	T.eq(s.xp, 10, "xp")
	T.eq(_count(s, "slime_gel"), 2, "gel")
	T.eq(s.inventory.size(), 3, "gel empilha, espadas não")
	T.eq(CharRules.grant(s, bt, -5, 0, {}).err, "valor_invalido", "negativo")
	T.eq(CharRules.grant(s, bt, 0, 0, {"nada": 1}).err, "item_invalido", "item desconhecido")


func test_quest_flow() -> void:
	var bt := _tables()
	var s := _blank()
	T.eq(CharRules.start_quest(s, bt, "goblins").err, "missao_indisponivel", "anterior não concluída")
	T.eq(CharRules.complete_quest(s, bt, "slimes").err, "missao_nao_pronta", "nem começou")
	T.eq(CharRules.start_quest(s, bt, "slimes").err, "missao_indisponivel", "antes vêm as conversas da história")
	# conversa: entregue ao falar com o alvo, sem precisar ficar pronta
	T.ok(CharRules.start_quest(s, bt, "chegada").ok, "a história começa")
	T.ok(CharRules.complete_quest(s, bt, "chegada").ok, "conversa entregue enquanto ativa")
	T.eq(_count(s, "health_potion"), 2, "poções da Mira")
	T.ok(CharRules.start_quest(s, bt, "forja").ok and CharRules.complete_quest(s, bt, "forja").ok, "Doran")
	T.eq(CharRules.complete_quest(s, bt, "forja").err, "missao_nao_pronta", "não entrega duas vezes")
	# os abates partem de um personagem zerado (as contas de XP e ouro abaixo são as de antes da história)
	s = _blank()
	s.quests = {"chegada": {"state": "done", "progress": 1}, "forja": {"state": "done", "progress": 1}}
	var r := CharRules.start_quest(s, bt, "slimes")
	T.ok(r.ok, "começa")
	T.eq(r.events[0].text, "Nova missão: Praga Gosmenta", "aviso")
	T.eq(CharRules.start_quest(s, bt, "slimes").err, "missao_indisponivel", "não repete")
	var q: Dictionary = bt.get_table("quests")["slimes"]
	for i in q.count - 1:
		CharRules.kill(s, bt, "slime", 0, 0, 0, "campos_norte")
	T.eq(s.quests.slimes.state, "active", "ainda ativa")
	T.eq(CharRules.complete_quest(s, bt, "slimes").err, "missao_nao_pronta", "antes de pronta")
	r = CharRules.kill(s, bt, "slime", 0, 0, 0, "campos_norte")
	T.eq(s.quests.slimes.state, "ready", "pronta")
	T.ok(_has_event(r, "quest"), "evento quest")
	var gold := s.gold
	r = CharRules.complete_quest(s, bt, "slimes")
	T.ok(r.ok, "conclui")
	T.eq(s.quests.slimes.state, "done", "concluída")
	T.eq(s.gold, gold + int(q.reward_gold), "ouro da recompensa")
	T.eq(_count(s, "health_potion"), 3, "itens da recompensa")
	# o XP da missão vem da tabela (fatia do nível): sobe para o nível 2 e sobra o resto
	var need1 := ProgressionRules.xp_to_next(bt, 1)
	T.ok(int(q.reward_xp) > need1, "a missão dá XP para subir do nível 1")
	T.eq(s.level, 2, "XP da missão: nível 2")
	T.eq(s.xp, int(q.reward_xp) - need1, "sobra o resto")
	T.ok(CharRules.start_quest(s, bt, "gel").ok, "a próxima abre")


func test_collect_and_multi_target_quests() -> void:
	var bt := _tables()
	var s := _blank()
	for id in ["chegada", "forja", "slimes"]:
		s.quests[id] = {"state": "done", "progress": 1}
	T.ok(CharRules.start_quest(s, bt, "gel").ok, "coleta começa")
	CharRules.add_item(s, bt, "slime_gel", 3)
	T.eq(CharRules.complete_quest(s, bt, "gel").err, "missao_nao_pronta", "faltam géis")
	CharRules.add_item(s, bt, "slime_gel", 3)
	T.ok(CharRules.complete_quest(s, bt, "gel").ok, "entrega com 5 géis")
	T.eq(_count(s, "slime_gel"), 1, "os 5 géis saem da mochila")
	for id in ["rival", "goblins", "bilhete"]:
		s.quests[id] = {"state": "done", "progress": 1}
	var r := CharRules.start_quest(s, bt, "torta")
	T.ok(r.ok, "torta começa")
	T.eq(_count(s, "seed_pumpkin"), 2, "sementes de abóbora no início da missão")
	T.ok(_has_event(r, "looted"), "aviso das sementes")
	s.quests["torta"] = {"state": "done", "progress": 1}
	T.ok(CharRules.start_quest(s, bt, "ossos").ok, "ossos começa")
	CharRules.kill(s, bt, "slime", 0, 0, 0, "cemiterio_velho")
	CharRules.kill(s, bt, "esqueleto_arqueiro", 0, 0, 0, "cemiterio_velho")
	CharRules.kill(s, bt, "esqueleto", 0, 0, 0, "cemiterio_velho")
	T.eq(s.quests.ossos.progress, 2, "qualquer esqueleto conta, slime não")


func test_story_rules() -> void:
	var qt: Dictionary = _tables().get_table("quests")
	var q := {}
	T.eq(StoryRules.current(qt, q), "chegada", "começa pela chegada")
	T.eq(StoryRules.marker(qt, q, "elder", {}), "!", "Bram tem missão")
	T.eq(StoryRules.marker(qt, q, "merchant", {}), "", "Mira ainda não")
	q["chegada"] = {"state": "active", "progress": 0}
	T.eq(StoryRules.marker(qt, q, "merchant", {}), "?", "Mira entrega a conversa")
	T.eq(StoryRules.destination(qt, q, "chegada", {}), {"npc": "merchant"}, "rastreador aponta a Mira")
	for id in ["chegada", "forja", "slimes"]:
		q[id] = {"state": "done", "progress": 1}
	T.eq(StoryRules.marker(qt, q, "alchemist", {}), "!", "Pip oferece o gel")
	q["gel"] = {"state": "active", "progress": 0}
	T.eq(StoryRules.destination(qt, q, "gel", {"slime_gel": 1}), {"pos": Vector2(0, -34)}, "falta gel: campos")
	T.eq(StoryRules.marker(qt, q, "alchemist", {"slime_gel": 5}), "?", "com o gel: entregar")
	T.eq(StoryRules.progress(qt, q, "gel", {"slime_gel": 9}), [5, 5], "progresso limitado ao total")
	T.eq(StoryRules.new_chapters(qt, {}, {"chegada": {"state": "active"}}), ["chegada"], "capítulo novo")
	T.eq(StoryRules.after(qt, "cerimonia"), "", "a cerimônia é a última")
	for id in qt:
		var d: Dictionary = qt[id]
		T.ok(StoryRules.giver(qt, id) != "" and StoryRules.turn_in(qt, id) != "", "giver e entrega de %s" % id)
		T.ok(CharRules.quest_type(d) in ["kill", "talk", "collect", "deliver", "gather", "visit"], "tipo de %s" % id)


## Eventos de Natal do Papai Noel: secundárias fora da história, em qualquer ordem, entregues ao Noel.
func test_christmas_events_story_rules() -> void:
	var qt: Dictionary = _tables().get_table("quests")
	var q := {}
	T.eq(StoryRules.marker(qt, q, "santa", {}), "+", "Noel com eventos novos: \"+\"")
	T.eq(StoryRules.side_offers_at(qt, q, "santa", "D").size(), 4, "os 4 eventos com o Noel, sem rank")
	q["natal_ceia"] = {"state": "active", "progress": 0}
	T.ok(not StoryRules.turnable(qt, q, "natal_ceia", {"bread": 2}), "ceia sem o ensopado não entrega")
	T.ok(StoryRules.turnable(qt, q, "natal_ceia", {"bread": 2, "carrot_stew": 1}), "ceia completa entrega")
	T.eq(StoryRules.count_ids(qt.natal_ceia), ["bread", "carrot_stew"], "itens contados da ceia")
	T.eq(StoryRules.progress(qt, q, "natal_ceia", {"bread": 1}), [0, 1], "progresso da ceia: tudo ou nada")
	q["natal_presentes"] = {"state": "active", "progress": 3, "got": [0, 1, 2]}
	T.eq(StoryRules.progress(qt, q, "natal_presentes", {}), [3, 8], "progresso dos presentes")


## Eventos de Natal do Papai Noel: fora da cadeia do Bram, em qualquer ordem.
func test_christmas_events_skip_chain() -> void:
	var bt := _tables()
	var s := _blank()
	for id in ["natal_entregas", "natal_ceia", "natal_ladroes", "natal_presentes"]:
		T.ok(CharRules.start_quest(s, bt, id).ok, "%s abre sem a cadeia do Bram" % id)
	T.eq(CharRules.start_quest(s, bt, "goblins").err, "missao_indisponivel", "cadeia da história continua valendo")
	T.eq(s.quests.natal_presentes.get("got"), [], "coletar começa sem pontos feitos")
	T.ok(not s.quests.natal_ladroes.has("got"), "abate não guarda pontos")


func test_christmas_collect_marks_each_point_once() -> void:
	var bt := _tables()
	var s := _blank()
	var q: Dictionary = bt.get_table("quests")["natal_presentes"]
	T.eq(CharRules.quest_mark(s, bt, "natal_presentes", 0).err, "missao_nao_ativa", "sem aceitar")
	CharRules.start_quest(s, bt, "natal_presentes")
	T.ok(CharRules.quest_mark(s, bt, "natal_presentes", 3).ok, "ponto 3")
	T.eq(CharRules.quest_mark(s, bt, "natal_presentes", 3).err, "ja_feito", "o mesmo ponto não conta duas vezes")
	T.eq(CharRules.quest_mark(s, bt, "natal_presentes", int(q.count)).err, "valor_invalido", "índice fora")
	T.eq(CharRules.quest_mark(s, bt, "natal_presentes", -1).err, "valor_invalido", "índice negativo")
	T.eq(CharRules.quest_mark(s, bt, "natal_ladroes", 0).err, "missao_invalida", "abate não aceita ponto")
	T.eq(s.quests.natal_presentes.progress, 1, "progresso 1")
	for i in int(q.count):
		CharRules.quest_mark(s, bt, "natal_presentes", i)
	T.eq(s.quests.natal_presentes.state, "ready", "todos os pontos: pronta")
	var gold := s.gold
	T.ok(CharRules.complete_quest(s, bt, "natal_presentes").ok, "conclui")
	T.eq(s.gold, gold + int(q.reward_gold), "ouro do Noel")
	T.eq(CharRules.quest_mark(s, bt, "natal_presentes", 0).err, "missao_nao_ativa", "concluída não marca mais")


func test_christmas_kill_any_goblin() -> void:
	var bt := _tables()
	var s := _blank()
	CharRules.start_quest(s, bt, "natal_ladroes")
	for kind in ["goblin", "goblin_arqueiro", "goblin_xama", "slime"]:
		CharRules.kill(s, bt, kind, 0)
	T.eq(s.quests.natal_ladroes.progress, 3, "três goblins de tipos diferentes contam, o slime não")
	var q: Dictionary = bt.get_table("quests")["natal_ladroes"]
	T.ok(CharRules.quest_counts_kill(q, "goblin_bruto"), "qualquer goblin da lista conta")
	T.ok(not CharRules.quest_counts_kill(q, "esqueleto"), "esqueleto não conta")


## Missão com "region" só conta abates de monstros daquela região (a área onde o monstro nasceu).
func test_quest_region_kills() -> void:
	var bt := _tables()
	var q := {"type": "kill", "target": "goblin", "count": 3, "region": "toca_goblins"}
	T.ok(CharRules.quest_counts_kill(q, "goblin", "toca_goblins"), "goblin da toca conta")
	T.ok(not CharRules.quest_counts_kill(q, "goblin", "ruinas_valdoria"), "goblin de outra região não conta")
	T.ok(not CharRules.quest_counts_kill(q, "goblin"), "goblin fora de região não conta")
	T.ok(not CharRules.quest_counts_kill(q, "slime", "toca_goblins"), "outro tipo na região não conta")
	q.erase("region")
	T.ok(CharRules.quest_counts_kill(q, "goblin", "ruinas_valdoria"), "sem region: conta em qualquer lugar")
	var s := _blank()
	s.quests["goblins"] = {"state": "active", "progress": 0}
	T.eq(str(bt.get_table("quests").goblins.get("region", "")), "toca_goblins", "a missão dos batedores cita a toca")
	CharRules.kill(s, bt, "goblin", 0, 0, 0, "ruinas_valdoria")
	T.eq(s.quests.goblins.progress, 0, "batedor das ruínas não avança a missão da toca")
	CharRules.kill(s, bt, "goblin", 0, 0, 0, "toca_goblins")
	T.eq(s.quests.goblins.progress, 1, "batedor da toca avança")
	T.ok(CharRules.is_quest_target(s.quests, bt.get_table("quests"), "goblin", "toca_goblins"), "ícone na toca")
	T.ok(not CharRules.is_quest_target(s.quests, bt.get_table("quests"), "goblin", "ruinas_valdoria"), "sem ícone nas ruínas")


func test_quest_target_icon() -> void:
	var bt := _tables()
	var qt := bt.get_table("quests")
	var s := _blank()
	T.ok(not CharRules.is_quest_target(s.quests, qt, "goblin"), "sem missão, nenhum alvo")
	CharRules.start_quest(s, bt, "natal_ladroes")
	T.ok(CharRules.is_quest_target(s.quests, qt, "goblin_xama"), "goblin da lista é alvo da missão ativa")
	T.ok(not CharRules.is_quest_target(s.quests, qt, "slime"), "slime não é alvo")
	s.quests.natal_ladroes.state = "ready"
	T.ok(not CharRules.is_quest_target(s.quests, qt, "goblin_xama"), "missão pronta para entregar: o ícone some")


func test_christmas_deliver_takes_items() -> void:
	var bt := _tables()
	var s := _blank()
	var q: Dictionary = bt.get_table("quests")["natal_ceia"]
	CharRules.start_quest(s, bt, "natal_ceia")
	T.eq(CharRules.complete_quest(s, bt, "natal_ceia").err, "missao_nao_pronta", "sem os pratos")
	for item in q.deliver:
		CharRules.add_item(s, bt, item, int(q.deliver[item]) + 1)
	var gold := s.gold
	T.ok(CharRules.complete_quest(s, bt, "natal_ceia").ok, "entrega com os pratos")
	for item in q.deliver:
		T.eq(_count(s, item), 1, "%s: sai só o que foi pedido" % item)
	T.eq(s.quests.natal_ceia.state, "done", "concluída")
	T.eq(s.gold, gold + int(q.reward_gold), "ouro da ceia")
	T.eq(CharRules.complete_quest(s, bt, "natal_ceia").err, "missao_nao_pronta", "não entrega duas vezes")


func test_christmas_got_survives_save() -> void:
	var bt := _tables()
	var s := _blank()
	CharRules.start_quest(s, bt, "natal_entregas")
	CharRules.quest_mark(s, bt, "natal_entregas", 2)
	CharRules.quest_mark(s, bt, "natal_entregas", 5)
	var d := s.to_dict()
	d.quests.natal_entregas.got.append_array([2, "x", 999, -3])
	var back := CharState.from_dict(d, bt)
	T.eq(back.quests.natal_entregas.got, [2, 5], "pontos feitos voltam do save, sem lixo nem repetição")


func test_sort_inventory() -> void:
	var bt := _tables()
	var s := _blank()
	s.inventory = [{"id": "slime_gel", "qty": 3}, {"id": "health_potion", "qty": 1},
		{"id": "wooden_sword", "qty": 1}, {"id": "dragonfang", "qty": 1}]
	T.ok(CharRules.sort_inventory(s, bt).ok, "ok")
	var ids := []
	for slot in s.inventory:
		ids.append(slot.id)
	T.eq(ids, ["dragonfang", "wooden_sword", "health_potion", "slime_gel"], "ordem")


# ---------------------------------------------------------------- horta
func test_farm_clock() -> void:
	var bt := _tables()
	var s := _blank(100)
	s.inventory = [{"id": "seed_carrot", "qty": 2}]
	var time := float(bt.get_table("crops")["carrot"]["time"])
	T.eq(CharRules.plant(s, bt, 6, "carrot", false, 1000.0).err, "canteiro_trancado", "canteiro 6 trancado")
	var r := CharRules.plant(s, bt, 0, "carrot", false, 1000.0)
	T.ok(r.ok, "planta")
	T.ok(_has_event(r, "farm"), "evento farm")
	T.eq(_count(s, "seed_carrot"), 1, "semente gasta")
	T.eq(CharRules.plant(s, bt, 0, "carrot", false, 1000.0).err, "canteiro_ocupado", "ocupado")
	var half := 1000.0 + time / 2.0
	T.ok(absf(CharRules.farm_growth(s.farm.plots[0], bt, half) - 0.5) < 0.001, "metade sem regar")
	T.eq(CharRules.harvest(s, bt, 0, half, _rng(1)).err, "nao_pronto", "colher antes falha")
	# outro canteiro, regado na hora de plantar
	CharRules.plant(s, bt, 1, "carrot", false, 1000.0)
	T.ok(CharRules.water(s, bt, 1, 1000.0).ok, "rega")
	T.eq(CharRules.water(s, bt, 1, 1000.0).err, "ja_regado", "não rega duas vezes")
	T.ok(absf(CharRules.farm_growth(s.farm.plots[1], bt, half) - 1.0) < 0.001, "regado fica pronto")
	r = CharRules.harvest(s, bt, 1, half, _rng(1))
	T.ok(r.ok, "colhe")
	T.ok(int(r.harvest.qty) >= 3, "colheita regada rende +1")
	T.eq(_count(s, "carrot"), int(r.harvest.qty), "cenouras na mochila")
	T.eq(s.farm.plots[1].crop, "", "canteiro vazio")
	# rega no meio: o que cresceu antes conta, o resto vai 2x
	T.ok(CharRules.water(s, bt, 0, half).ok, "rega no meio")
	T.ok(absf(CharRules.farm_growth(s.farm.plots[0], bt, half + time / 4.0) - 1.0) < 0.001, "0.5 + 0.25*2")
	# sem semente, comprando
	s.inventory = []
	T.eq(CharRules.plant(s, bt, 2, "carrot", false, 1000.0).err, "sem_semente", "sem semente")
	var gold := s.gold
	T.ok(CharRules.plant(s, bt, 2, "carrot", true, 1000.0).ok, "compra a semente")
	T.eq(s.gold, gold - _price("seed_carrot"), "pagou a semente")


func test_fertilize_and_unlock() -> void:
	var bt := _tables()
	var s := _blank(30)
	s.inventory = [{"id": "seed_carrot", "qty": 1}]
	CharRules.plant(s, bt, 0, "carrot", false, 1000.0)
	T.eq(CharRules.fertilize(s, bt, 0, 1000.0).err, "sem_adubo", "sem gel")
	s.inventory.append({"id": "slime_gel", "qty": 2})
	T.ok(CharRules.fertilize(s, bt, 0, 1000.0).ok, "aduba")
	T.ok(absf(CharRules.farm_growth(s.farm.plots[0], bt, 1000.0) - 0.4) < 0.001, "+40%")
	T.eq(CharRules.fertilize(s, bt, 0, 1000.0).err, "ja_adubado", "uma vez por plantio")
	T.eq(_count(s, "slime_gel"), 1, "um gel gasto")
	var r := CharRules.unlock_plot(s, bt)
	T.ok(r.ok, "abre o 7º canteiro por 30")
	T.eq(s.farm.unlocked, 7, "7 abertos")
	T.eq(s.gold, 0, "pagou 30")
	r = CharRules.unlock_plot(s, bt)
	T.eq(r.err, "ouro_insuficiente", "o próximo custa 45")
	T.eq(r.events[0].text, "Ouro insuficiente (45).", "aviso com o preço")


# ---------------------------------------------------------------- loot
func _rng(seed_: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = seed_
	return r


func test_loot_roll_deterministic() -> void:
	var bt := _tables()
	var a := LootRules.roll(bt, "goblin_king", _rng(42))
	var b := LootRules.roll(bt, "goblin_king", _rng(42))
	T.eq(a, b, "mesma seed, mesmo resultado")
	T.ok(int(a.gold) >= 90 and int(a.gold) <= 130, "ouro na faixa")
	T.eq(int(a.items.get("goblin_crown", 0)), 1, "chance 1.0 sempre cai")
	T.eq(LootRules.roll(bt, "nao_existe", _rng(1)), {"gold": 0, "items": {}}, "tipo desconhecido")


func test_health_potion_upgrades_by_monster_level() -> void:
	var bt := _tables()
	T.eq(LootRules.potion_for_level(bt, "health_potion", 0), "health_potion", "sem nível: poção comum")
	T.eq(LootRules.potion_for_level(bt, "health_potion", 14), "health_potion", "nível 14: comum")
	T.eq(LootRules.potion_for_level(bt, "health_potion", 15), "health_potion_greater", "nível 15: Maior")
	T.eq(LootRules.potion_for_level(bt, "health_potion", 30), "health_potion_superior", "nível 30: Superior")
	T.eq(LootRules.potion_for_level(bt, "health_potion", 50), "health_potion_supreme", "nível 50: Suprema")
	T.eq(LootRules.potion_for_level(bt, "mana_potion", 50), "mana_potion", "mana não muda")
	# chefe com poção garantida: no nível alto ela já cai Suprema, e o bestiário (rolled) guarda a da tabela
	var loot := LootRules.roll(bt, "goblin_king", _rng(7), "", 45)
	T.eq(int(loot.items.get("health_potion_supreme", 0)), 1, "Rei Goblin nível 45 deixa a Suprema")
	T.eq(int(loot.items.get("health_potion", 0)), 0, "e não a comum")
	T.eq(int(loot.rolled.get("health_potion", 0)), 1, "rolled continua com a poção da tabela")
	var items: Dictionary = bt.get_table("items")
	var prev := 0.0
	var prev_price := 0
	for id in ["health_potion", "health_potion_greater", "health_potion_superior", "health_potion_supreme"]:
		T.ok(float(items[id].heal_hp) > prev and int(items[id].price) > prev_price, "%s cura e custa mais que a anterior" % id)
		prev = float(items[id].heal_hp)
		prev_price = int(items[id].price)


# ---------------------------------------------------------------- loot por nível
## Cópia das tabelas com `gear_drop.chance` trocado (não mexe nas tabelas compartilhadas).
func _tables_gear_chance(chance: float) -> BalanceTables:
	var bt := BalanceTables.from_dict(_tables().to_dict())
	var prog: Dictionary = bt.get_table("progression").duplicate(true)
	prog["gear_drop"]["chance"] = chance
	bt.set_table("progression", prog)
	return bt


func _is_gear(bt: BalanceTables, id: String) -> bool:
	return CharRules.slot_of(bt, id) != ""


func test_loot_has_no_gear_for_common() -> void:
	var bt := _tables_gear_chance(0.0)
	var rng := _rng(7)
	for i in 2000:
		var loot := LootRules.roll(bt, "goblin", rng, "", 6)
		for id in loot.items:
			T.ok(not _is_gear(bt, id), "goblin sem equipamento na tabela: " + id)


func test_quest_materials_keep_rate() -> void:
	var bt := _tables()
	var rng := _rng(9)
	var ear := 0
	var bone := 0
	for i in 4000:
		if LootRules.roll(bt, "goblin", rng, "", 6).items.has("goblin_ear"):
			ear += 1
		if LootRules.roll(bt, "esqueleto", rng, "", 22).items.has("bone_shard"):
			bone += 1
	# o loot entra direto no inventário e caiu para ~0,4-0,65 item por morte: a orelha e o osso ficaram em 0,25,
	# sem cair abaixo disso para as missões de coleta
	T.ok(ear / 4000.0 >= 0.21 and ear / 4000.0 <= 0.29, "goblin_ear ~0,25: %f" % (ear / 4000.0))
	T.ok(bone / 4000.0 >= 0.21 and bone / 4000.0 <= 0.29, "bone_shard ~0,25: %f" % (bone / 4000.0))


func test_gear_drop_respects_level() -> void:
	var bt := _tables_gear_chance(1.0)
	var rng := _rng(3)
	var seen := 0
	for i in 500:
		var loot := LootRules.roll(bt, "goblin", rng, "", 20)
		for id in loot.items:
			if _is_gear(bt, id):
				seen += 1
				var lv := CharRules.item_level(bt, id)
				T.ok(lv >= 17 and lv <= 21, "%s nível %d fora da janela 17..21" % [id, lv])
	T.ok(seen >= 400, "com chance 1.0 quase todo sorteio dá equipamento: %d" % seen)


func test_gold_scales_with_level() -> void:
	var bt := _tables()
	var rng := _rng(5)
	var lo := 0
	var hi := 0
	for i in 1000:
		lo += int(LootRules.roll(bt, "goblin", rng, "", 6).gold)
		hi += int(LootRules.roll(bt, "goblin", rng, "", 30).gold)
	# o ouro escala com o nível (design: "ouro escala com o nível"), sem explodir
	T.ok(hi >= 1.5 * lo and hi <= 3 * lo, "ouro no nível 30 (%d) entre 1,5x e 3x o do nível 6 (%d)" % [hi, lo])


func test_roll_without_level_unchanged() -> void:
	var bt := _tables()
	T.eq(LootRules.roll(bt, "slime", _rng(42)), LootRules.roll(bt, "slime", _rng(42), "", 0), "sem nível = nível 0")
	T.eq(LootRules.roll(bt, "slime", _rng(42)), LootRules.roll(bt, "slime", _rng(42), "", 0, false), "elite sem nível não muda")


func test_gear_pool_window_and_named() -> void:
	var bt := _tables()
	var pool := LootRules.gear_pool(bt, 20)
	T.ok(not pool.is_empty(), "há equipamento perto do nível 20")
	var sorted := pool.duplicate()
	sorted.sort()
	T.eq(pool, sorted, "ordenado")
	for id in pool:
		T.ok(not bt.get_table("items")[id].get("named", false), "sem nomeado: " + id)
		T.ok(CharRules.item_level(bt, id) >= 17 and CharRules.item_level(bt, id) <= 21, "janela: " + id)


func test_gear_roll_deterministic_and_adapted_in_window() -> void:
	var bt := _tables_gear_chance(1.0)
	T.eq(LootRules.roll(bt, "goblin", _rng(8), "mage", 20), LootRules.roll(bt, "goblin", _rng(8), "mage", 20), "mesma seed")
	var rng := _rng(8)
	for i in 300:
		for id in LootRules.roll(bt, "goblin", rng, "mage", 20).items:
			if _is_gear(bt, id):
				T.ok(CharRules.item_level(bt, id) <= 21, "adaptada continua na janela: " + id)


# ---------------------------------------------------------------- correções da revisão
func test_counts_are_bounded() -> void:
	var bt := _tables()
	var s := _blank(1000)
	s.inventory = [{"id": "wheat", "qty": 400}]
	var before := s.to_dict()
	for q in [0, -1, 100, 1 << 62, 2.0, "3"]:
		T.eq(CharRules.buy(s, bt, "health_potion", q).err, "args", "buy qty %s" % var_to_str(q))
		T.eq(CharRules.buy(s, bt, "iron_sword", q).err, "args", "buy não empilhável qty %s" % var_to_str(q))
		T.eq(CharRules.cook(s, bt, "bread", q).err, "args", "cook times %s" % var_to_str(q))
	T.eq(s.to_dict(), before, "estado igual")
	T.ok(CharRules.buy(s, bt, "health_potion", 5).ok, "5 pode")
	T.eq(CharRules.cook(s, bt, "bread", 99).n, 99, "99 pode")


func test_from_dict_rejects_malicious() -> void:
	var bt := _tables()
	var d := {"level": 0, "xp": -10, "gold": -5, "stat_points": [], "kills": null,
		"attributes": {"str": 5, "int": 0, "vit": "x", "hack": 99},
		"inventory": [{"id": "nao_existe", "qty": 3}, {"id": "slime_gel", "qty": -2}, {"id": "slime_gel", "qty": 4},
			{"id": "iron_sword", "qty": 50}, {"id": null, "qty": 1}, "lixo"],
		"equipment": {"weapon": "health_potion", "head": "iron_helm", "ring": 7, "cauda": "x"},
		"quests": {"slimes": {"state": "ready", "progress": 5}, "goblins": {"state": "hack"}, "falsa": {"state": "done"},
			"goblin_king": "x"},
		"flags": null, "farm": {"unlocked": 99, "plots": [{"crop": "trufa", "growth": 1.0}, null,
			{"crop": "carrot", "growth": "x", "t": null, "watered": "sim"}]},
		"hp": null, "mp": -3, "world_pos": [1, null, 2], "world_yaw": "x"}
	var s := CharState.from_dict(d, bt)
	T.eq(s.level, 1, "nível ≥ 1")
	T.eq([s.xp, s.gold, s.stat_points, s.kills], [0, 0, 0, 0], "não negativos / tipo errado = 0")
	T.eq(s.attributes, {"str": 5, "int": 1, "vit": 5, "agi": 5}, "só os 4 atributos, ≥ 1")
	T.eq(s.inventory, [{"id": "slime_gel", "qty": 4}, {"id": "iron_sword", "qty": 1}], "ids e qty válidos")
	T.eq(s.equipment.weapon, "", "poção não é arma")
	T.eq(s.equipment.head, "iron_helm", "elmo na cabeça")
	T.eq(s.equipment.ring, "", "anel de tipo errado")
	T.ok(not s.equipment.has("cauda"), "espaço desconhecido some")
	T.eq(s.quests, {"slimes": {"state": "ready", "progress": 5}}, "só missões e estados conhecidos")
	T.eq(s.flags, {"map_v": CharState.MAP_V}, "flags padrão (só a versão da planta do vale)")
	T.eq(s.farm.unlocked, 12, "abertos limitados")
	T.eq(s.farm.plots.size(), 12, "12 canteiros")
	T.eq(s.farm.plots[0].crop, "", "cultura desconhecida some")
	T.eq(s.farm.plots[2].crop, "carrot", "cenoura fica")
	T.eq(s.farm.plots[2].growth, 0.0, "crescimento de tipo errado")
	T.eq(s.farm.plots[2].watered, false, "regado de tipo errado")
	T.eq([s.hp, s.mp], [0.0, 0.0], "vida/mana padrão")
	T.eq(s.world_pos, null, "posição inválida")
	T.eq(s.world_yaw, 0.0, "yaw padrão")
	T.eq(CharState.from_dict(null).level, 1, "nem é dicionário")
	# sem bt: só tipos e faixas
	var nb := CharState.from_dict(d)
	T.eq(nb.gold, 0, "sem bt também limita")
	T.eq(nb.inventory.size(), 3, "sem bt não confere ids")


func test_settle_clock_backwards() -> void:
	var bt := _tables()
	var s := _blank()
	s.inventory = [{"id": "seed_carrot", "qty": 1}]
	var time := float(bt.get_table("crops")["carrot"]["time"])
	CharRules.plant(s, bt, 0, "carrot", false, 1000.0)
	T.ok(CharRules.water(s, bt, 0, 1000.0 - time / 4.0).ok, "rega com relógio atrasado")
	T.ok(absf(CharRules.farm_growth(s.farm.plots[0], bt, 1000.0 + time / 4.0) - 0.5) < 0.001,
		"não conta o mesmo intervalo duas vezes")


func test_farm_fail_keeps_state() -> void:
	var bt := _tables()
	var s := _blank()
	s.farm = {"unlocked": 2, "plots": [CharRules._empty_plot(), CharRules._empty_plot()]}
	var before := s.to_dict()
	T.eq(CharRules.water(s, bt, 0, 1000.0).err, "canteiro_vazio", "falha")
	T.eq(s.to_dict(), before, "horta não foi normalizada na falha")
	s.inventory = [{"id": "seed_carrot", "qty": 1}]
	T.ok(CharRules.plant(s, bt, 0, "carrot", false, 1000.0).ok, "sucesso")
	T.eq(s.farm.plots.size(), 12, "normalizada no sucesso")


func test_kill_boss_sets_flag() -> void:
	var bt := _tables()
	var s := _blank()
	CharRules.kill(s, bt, "goblin", 0)
	T.ok(not s.flags.has("king_dead"), "goblin comum")
	CharRules.kill(s, bt, "goblin_king", 0)
	T.eq(s.flags.get("king_dead"), true, "rei morto")


func test_discard() -> void:
	var bt := _tables()
	var s := _blank()
	s.inventory = [{"id": "slime_gel", "qty": 3}]
	var r := CharRules.discard(s, bt, "slime_gel")
	T.ok(r.ok, "jogou fora: %s" % r.err)
	T.eq(_count(s, "slime_gel"), 2, "tirou um")
	T.eq(CharRules.discard(s, bt, "iron_sword").err, "sem_item", "não tem")
	T.eq(CharRules.discard(s, bt, "nao_existe").err, "item_invalido", "id desconhecido")


func test_death_clears_food_buffs() -> void:
	var bt := _tables()
	var s := _blank(95)
	s.food_buffs = {"garden_salad_buff": 9999.0}
	CharRules.death_penalty(s, bt)
	T.ok(s.food_buffs.is_empty(), "morrer limpa a comida no servidor")


func test_food_mult_includes_talent_gold() -> void:
	var bt := _tables()
	var s := _talent_char(10, "archer")
	s.talents = {"a_trap": 2}
	T.ok(is_equal_approx(CharRules.food_mult(s, bt, "gold", 0.0), 1.06), "a_trap 2: ouro x1,06 (%s)" % CharRules.food_mult(s, bt, "gold", 0.0))
	T.eq(CharRules.food_mult(s, bt, "xp", 0.0), 1.0, "outro stat não muda")


func test_death_penalty() -> void:
	var bt := _tables()
	var s := _blank(95)
	var r := CharRules.death_penalty(s, bt)
	T.ok(r.ok, "penalidade")
	T.eq(s.gold, 86, "perde 10% (arredonda para baixo)")
	T.eq(r.events[0].text, "Você perdeu 9 ouro.", "aviso")
	var pobre := _blank(5)
	r = CharRules.death_penalty(pobre, bt)
	T.ok(r.ok and r.events.is_empty() and pobre.gold == 5, "menos de 10 ouro: nada a perder, sem aviso")


# ---------------------------------------------------------------- classes
func test_state_class_roundtrip() -> void:
	var s := _blank()
	s.char_class = "healer"
	s.body = "f"
	var s2 := CharState.from_dict(s.to_dict(), _tables())
	T.eq(s2.char_class, "healer")
	T.eq(s2.body, "f")


func test_state_old_save_has_no_class() -> void:
	var d := _blank().to_dict()
	d.erase("char_class")
	d.erase("body")
	var s := CharState.from_dict(d, _tables())
	T.eq(s.char_class, "")
	T.eq(s.body, "")


func test_state_rejects_unknown_class() -> void:
	var d := _blank().to_dict()
	d["char_class"] = "ninja"
	d["body"] = "x"
	var s := CharState.from_dict(d, _tables())
	T.eq(s.char_class, "")
	T.eq(s.body, "")


func test_class_table_complete() -> void:
	for c in CharRules.CLASS_IDS:
		var w := CharRules.class_weapon(_tables(), c)
		T.ok(w in ["sword", "bow", "staff", "scepter"], c)
		var st: String = _tables().get_table("classes")[c]["starter_weapon"]
		T.eq(CharRules.weapon_class(_tables(), st), w, c)
	T.eq(CharRules.class_weapon(_tables(), "healer"), "scepter")
	T.eq(CharRules.class_weapon(_tables(), "ninja"), "")


func test_scepters_one_per_rarity() -> void:
	var seen := {}
	for id in _tables().get_table("items"):
		var it: Dictionary = _tables().get_table("items")[id]
		if it.get("class", "") == "scepter":
			T.ok(str(id).begins_with("sc_"), id)
			seen[it.rarity] = true
	T.eq(seen.size(), 5)


# ---------------------------------------------------------------- classe
func test_choose_class_new_char_gets_starter() -> void:
	var s := _blank()
	var r := CharRules.choose_class(s, _tables(), "healer", "f")
	T.ok(r.ok, "escolheu")
	T.eq(s.char_class, "healer", "classe")
	T.eq(s.body, "f", "corpo")
	T.eq(s.equipment.weapon, "sc_novice_scepter", "cetro inicial")


func test_choose_class_tank_starts_with_mace_and_shield() -> void:
	var s := _blank()
	T.ok(CharRules.choose_class(s, _tables(), "tank", "m").ok, "escolheu tank")
	T.eq(s.equipment.weapon, "tank_mace", "maça inicial")
	T.eq(s.equipment.offhand, "wooden_shield", "escudo inicial")
	T.eq(CharRules.class_weapon(_tables(), "tank"), "sword", "a maça luta como a espada com escudo")
	T.eq(CharRules.class_of_weapon_name(_tables(), "sword"), "Guerreiro ou Tank", "as duas classes da espada")
	var w := _blank()
	CharRules.choose_class(w, _tables(), "warrior", "m")
	T.eq(w.equipment.get("offhand", ""), "", "o guerreiro continua sem escudo de início")


func test_choose_class_only_once() -> void:
	var s := _blank()
	CharRules.choose_class(s, _tables(), "mage", "m")
	T.ok(not CharRules.choose_class(s, _tables(), "warrior", "m").ok, "só uma vez")
	T.eq(s.char_class, "mage", "continua mago")


func test_choose_class_invalid() -> void:
	var s := _blank()
	T.ok(not CharRules.choose_class(s, _tables(), "ninja", "m").ok, "classe inválida")
	T.ok(not CharRules.choose_class(s, _tables(), "mage", "x").ok, "corpo inválido")
	T.eq(s.char_class, "", "nada gravado")


func test_choose_class_keeps_matching_weapon() -> void:
	var s := _blank()
	s.equipment.weapon = "oak_staff"
	CharRules.choose_class(s, _tables(), "mage", "m")
	T.eq(s.equipment.weapon, "oak_staff", "arma da classe fica")


func test_choose_class_equips_best_owned() -> void:
	var s := _blank()
	s.equipment.weapon = "azure_edge"
	CharRules.add_item(s, _tables(), "apprentice_staff", 1)
	CharRules.add_item(s, _tables(), "archmage_staff", 1)
	CharRules.choose_class(s, _tables(), "mage", "m")
	T.eq(s.equipment.weapon, "archmage_staff", "melhor cajado")
	T.eq(_count(s, "azure_edge"), 1, "espada antiga volta para a mochila")
	T.eq(_count(s, "apprentice_staff"), 1, "cajado menor fica na mochila")


func test_equip_other_class_refused() -> void:
	var s := _blank()
	CharRules.choose_class(s, _tables(), "warrior", "m")
	CharRules.add_item(s, _tables(), "short_bow", 1)
	var r := CharRules.equip(s, _tables(), "short_bow")
	T.ok(not r.ok, "arco recusado")
	T.eq(r.err, "exige_classe", "erro")
	T.eq(r.events[0].text, "Arco Curto é arma de Arqueiro.", "aviso diz a classe do personagem")
	T.eq(s.equipment.weapon, "azure_edge", "arma intacta")


func test_equip_refuses_below_level() -> void:
	var s := _blank()
	CharRules.choose_class(s, _tables(), "warrior", "m")
	s.level = 3
	CharRules.add_item(s, _tables(), "dragonfang", 1)
	var before: String = s.equipment.weapon
	var r := CharRules.equip(s, _tables(), "dragonfang")
	T.ok(not r.ok, "nível baixo recusado")
	T.eq(r.err, "exige_nivel", "erro")
	T.eq(r.events[0].text, "Requer nível %d." % CharRules.item_level(_tables(), "dragonfang"), "aviso diz o nível")
	T.eq(_count(s, "dragonfang"), 1, "item continua na mochila")
	T.eq(s.equipment.weapon, before, "arma intacta")


func test_equip_ok_at_level() -> void:
	var s := _blank()
	CharRules.choose_class(s, _tables(), "warrior", "m")
	CharRules.add_item(s, _tables(), "dragonfang", 1)
	s.level = CharRules.item_level(_tables(), "dragonfang")
	T.ok(CharRules.equip(s, _tables(), "dragonfang").ok, "equipa no nível exigido")
	T.eq(s.equipment.weapon, "dragonfang", "na mão")


func test_item_level_defaults_to_one() -> void:
	T.eq(CharRules.item_level(_tables(), "health_potion"), 1, "sem campo = 1")


func test_all_equipables_have_level() -> void:
	var items: Dictionary = _tables().get_table("items")
	for id in items:
		if CharRules.slot_of(_tables(), id) == "":
			continue
		T.ok(items[id].has("level"), "%s tem level" % id)
		var lv := int(items[id].get("level", 0))
		T.ok(lv >= 1 and lv <= 50, "%s: level %d entre 1 e 50" % [id, lv])


func test_equip_weapon_without_class_refused() -> void:
	var s := _blank()
	CharRules.add_item(s, _tables(), "short_bow", 1)
	T.eq(CharRules.equip(s, _tables(), "short_bow").err, "exige_classe", "sem classe não equipa arma")


func test_new_character_has_no_weapon() -> void:
	var s := CharState.new_character(_tables())
	T.eq(s.equipment.weapon, "", "sem arma")
	T.eq(_count(s, "short_bow"), 0, "sem arco")
	T.eq(_count(s, "apprentice_staff"), 0, "sem cajado")


# ---------------------------------------------------------------- drop segue a classe
func test_adapt_weapon_to_class_same_rarity() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var out := LootRules.adapt_weapon(_tables(), "oak_staff", "warrior", rng)
	T.eq(CharRules.weapon_class(_tables(), out), "sword", "vira espada")
	T.eq(_tables().get_table("items")[out].rarity, "uncommon", "mesma raridade")
	T.ok(not _tables().get_table("items")[out].get("named", false), "não é nomeada")


func test_adapt_weapon_healer_gets_scepter() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var out := LootRules.adapt_weapon(_tables(), "hunter_bow", "healer", rng)
	T.eq(CharRules.weapon_class(_tables(), out), "scepter", "vira cetro")
	T.eq(_tables().get_table("items")[out].rarity, "uncommon", "mesma raridade")


func test_adapt_keeps_named_and_own_class_and_non_weapons() -> void:
	var rng := RandomNumberGenerator.new()
	T.eq(LootRules.adapt_weapon(_tables(), "archmage_staff", "warrior", rng), "archmage_staff", "nomeada fica")
	T.eq(LootRules.adapt_weapon(_tables(), "oak_staff", "mage", rng), "oak_staff", "já é da classe")
	T.eq(LootRules.adapt_weapon(_tables(), "health_potion", "mage", rng), "health_potion", "não é arma")
	T.eq(LootRules.adapt_weapon(_tables(), "oak_staff", "", rng), "oak_staff", "sem classe")


func test_roll_adapts_weapons_to_class() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for i in 200:
		var loot := LootRules.roll(_tables(), "goblin", rng, "archer")
		for id in loot.items:
			var it: Dictionary = _tables().get_table("items")[id]
			# nomeada não se adapta; rara sem arco comum (o único é nomeado) também fica como saiu
			if it.type == "weapon" and not it.get("named", false) and it.rarity in ["common", "uncommon"]:
				T.eq(it["class"], "bow", "arma de goblin para arqueiro é arco: " + id)


func test_roll_without_class_unchanged() -> void:
	var a := RandomNumberGenerator.new()
	var b := RandomNumberGenerator.new()
	a.seed = 5
	b.seed = 5
	T.eq(LootRules.roll(_tables(), "goblin", a), LootRules.roll(_tables(), "goblin", b, ""), "igual sem classe")


# ---------------------------------------------------------------- cura e kit pela classe
func test_heal_amount_healer_novice_scepter() -> void:
	var s := _blank()
	CharRules.choose_class(s, _tables(), "healer", "f")
	s.attributes.int = 5
	var spell: float = float(_tables().get_table("items")["sc_novice_scepter"].stats.spell)
	T.eq(CharRules.spell_power(s, _tables()), 5.0 + spell, "poder mágico")
	T.eq(CharRules.heal_amount(s, _tables()), 30.0 + 4.0 * (5.0 + spell), "cura do cetro de noviço")


func test_heal_amount_uses_scepter_heal_bonus() -> void:
	var s := _blank()
	CharRules.choose_class(s, _tables(), "healer", "f")
	s.attributes.int = 5
	var base: float = CharRules.heal_amount(s, _tables())
	var tables := _tables()
	var id := ""
	for k in tables.get_table("items"):
		if tables.get_table("items")[k].get("class", "") == "scepter" and float(tables.get_table("items")[k].get("heal", 0.0)) > 0.0:
			id = k
			break
	T.ok(id != "", "há cetro com bônus de cura")
	s.equipment.weapon = id
	var it: Dictionary = tables.get_table("items")[id]
	var sp: float = 5.0 + float(it.stats.get("spell", 0.0))
	T.eq(CharRules.heal_amount(s, tables), (30.0 + 4.0 * sp) * (1.0 + float(it.heal)), "bônus de cura da arma")
	T.ok(base > 0.0, "base positiva")


func test_food_mult_xp_and_expiry() -> void:
	var bt := _tables()
	var s := _blank()
	T.eq(CharRules.food_mult(s, bt, "xp", 0.0), 1.0, "sem buff = 1.0")
	s.inventory = [{"id": "garden_salad", "qty": 1}]
	var buff: Dictionary = bt.get_table("buffs")[bt.get_table("items")["garden_salad"].buff]
	T.ok(CharRules.consume(s, bt, "garden_salad", 100.0).ok, "comeu")
	var m := CharRules.food_mult(s, bt, "xp", 100.0)
	T.ok(is_equal_approx(m, 1.0 + float(buff.add.get("xp", 0.0))) and m > 1.0, "salada dá XP: %s" % m)
	T.eq(CharRules.food_mult(s, bt, "damage", 100.0), 1.0, "outro atributo não muda")
	T.eq(CharRules.food_mult(s, bt, "xp", 100.0 + float(buff.time) + 1.0), 1.0, "expirou")
	T.ok(s.food_buffs.is_empty(), "vencido removido")
	T.ok(not s.to_dict().has("food_buffs"), "não vai ao save")


# ---------------------------------------------------------------- talentos
func _talent_char(level: int, cls := "warrior") -> CharState:
	var s := _blank(0)
	s.char_class = cls
	s.level = level
	return s


func test_talent_points() -> void:
	var bt := _tables()
	T.eq(CharRules.talent_points(_talent_char(1), bt), 0, "nível 1: nenhum ponto")
	T.eq(CharRules.talent_points(_talent_char(4), bt), 3, "nível 4: 3 pontos")
	var s := _talent_char(4)
	T.ok(CharRules.learn_talent(s, bt, "w_edge").ok, "aprende")
	T.eq(CharRules.talent_points(s, bt), 2, "gasto desconta")
	T.eq(s.talents, {"w_edge": 1}, "nível 1")


func test_talent_errors_leave_state() -> void:
	var bt := _tables()
	var s := _talent_char(20)
	var before := s.talents.duplicate(true)
	T.eq(CharRules.learn_talent(s, bt, "w_bloodlust").err, "talento_bloqueado", "linha 2 sem 3 pontos no ramo")
	T.eq(CharRules.learn_talent(s, bt, "w_rage").err, "talento_bloqueado", "linha 3 sem 6 pontos")
	T.eq(CharRules.learn_talent(s, bt, "a_aim").err, "talento_invalido", "talento de outra classe")
	T.eq(CharRules.learn_talent(s, bt, "nao_existe").err, "talento_invalido", "id desconhecido")
	T.eq(s.talents, before, "recusas não mudam o estado")
	var z := _talent_char(1)
	T.eq(CharRules.learn_talent(z, bt, "w_edge").err, "sem_pontos", "nível 1 sem pontos")
	var w := _talent_char(2, "")
	T.eq(CharRules.learn_talent(w, bt, "w_edge").err, "talento_invalido", "sem classe")


func test_talent_rows_and_max() -> void:
	var bt := _tables()
	var s := _talent_char(20)
	for i in 3:
		T.ok(CharRules.learn_talent(s, bt, "w_edge").ok, "nível %d" % (i + 1))
	T.eq(CharRules.learn_talent(s, bt, "w_edge").err, "talento_maximo", "4º nível falha")
	T.ok(CharRules.learn_talent(s, bt, "w_bloodlust").ok, "linha 2 liberada com 3 pontos")
	T.eq(CharRules.learn_talent(s, bt, "w_rage").err, "talento_bloqueado", "linha 3 pede 6")
	CharRules.learn_talent(s, bt, "w_bloodlust")
	CharRules.learn_talent(s, bt, "w_bloodlust")
	var r := CharRules.learn_talent(s, bt, "w_rage")
	T.ok(r.ok, "linha 3 com 6 pontos no ramo")
	T.eq(r.events[0], {"t": "talent", "id": "w_rage", "level": 1}, "evento")
	T.eq(CharRules.learn_talent(s, bt, "w_hide").ok, true, "outro ramo, linha 1")


func test_talent_reset() -> void:
	var bt := _tables()
	T.eq(CharRules.reset_cost(_talent_char(5)), 0, "grátis até o 5")
	T.eq(CharRules.reset_cost(_talent_char(6)), 300, "50 x nível")
	var s := _talent_char(4)
	CharRules.learn_talent(s, bt, "w_edge")
	CharRules.learn_talent(s, bt, "w_edge")
	T.ok(CharRules.reset_talents(s, bt).ok, "grátis no nível baixo")
	T.eq(s.talents, {}, "limpou")
	T.eq(CharRules.talent_points(s, bt), 3, "pontos devolvidos")
	T.eq(CharRules.reset_talents(s, bt).err, "sem_talentos", "nada a devolver")
	var p := _talent_char(10)
	CharRules.learn_talent(p, bt, "w_edge")
	p.gold = 499
	T.eq(CharRules.reset_talents(p, bt).err, "sem_ouro", "sem ouro")
	T.eq(p.talents, {"w_edge": 1}, "não muda sem ouro")
	p.gold = 520
	T.ok(CharRules.reset_talents(p, bt).ok, "paga")
	T.eq(p.gold, 20, "cobrou 500")


func test_travel_cost_and_pay() -> void:
	var bt := _tables()
	# cocheiro = 10 + 4 x nível do mapa; mapa-mundi = 5 x o cocheiro
	T.eq(CharRules.travel_cost(bt, "vila", "coach"), 14, "cocheiro até a vila")
	T.eq(CharRules.travel_cost(bt, "pico", "coach"), 130, "cocheiro até o vulcão")
	T.eq(CharRules.travel_cost(bt, "bosque", "map"), 5 * CharRules.travel_cost(bt, "bosque", "coach"), "mapa = 5x cocheiro")
	var prev := 0
	for r in Regions.ORDER:
		var c := CharRules.travel_cost(bt, r, "map")
		T.ok(c > prev, "mais caro quanto maior o nível do mapa (%s: %d)" % [r, c])
		T.ok(c > CharRules.travel_cost(bt, r, "coach"), "mapa mais caro que o cocheiro (%s)" % r)
		prev = c
	T.eq(CharRules.travel_cost(bt, "dg_bosque", "coach"), -1, "dungeon não tem viagem")
	T.eq(CharRules.travel_cost(bt, "bosque", "voo"), -1, "modo inválido")
	var s := CharState.new_character(bt)
	s.gold = 57
	T.eq(CharRules.pay_travel(s, bt, "bosque", "coach").err, "sem_ouro", "sem ouro")
	T.eq(s.gold, 57, "não cobra sem ouro")
	s.gold = 300
	var r := CharRules.pay_travel(s, bt, "bosque", "map")
	T.ok(r.ok, "paga o teleporte")
	T.eq(s.gold, 10, "cobrou 290")
	T.eq(CharRules.pay_travel(s, bt, "dg_mina", "map").err, "destino_invalido", "dungeon recusada")


func test_talent_level_up_notice() -> void:
	var bt := _tables()
	var s := _talent_char(1)
	var r := CharRules.kill(s, bt, "slime", CharRules.xp_to_next(1, bt))
	T.eq(r.events[1].text, "Nível 2! +3 pontos de atributo (C) e 1 de talento (K)", "com classe: avisa o ponto de talento")


func test_talent_reset_notices() -> void:
	var bt := _tables()
	var s := _talent_char(8)
	CharRules.learn_talent(s, bt, "w_edge")
	CharRules.learn_talent(s, bt, "w_hide")
	var poor := CharRules.reset_talents(s, bt)
	T.eq(poor.err, "sem_ouro", "sem ouro")
	T.eq(poor.events[0].text, "Redistribuir custa 400 de ouro.", "aviso do custo")
	s.gold = 400
	var r := CharRules.reset_talents(s, bt)
	T.ok(r.ok, "paga")
	T.eq(r.events[0].text, "Talentos redistribuídos: 2 pontos de volta (-400 de ouro).", "aviso da redistribuição")
	T.ok(_has_event(r, "talents_reset"), "evento talents_reset")
	T.eq(CharRules.reset_talents(s, bt).events[0].text, "Nenhum ponto de talento para devolver.", "aviso sem talentos")
	var f := _talent_char(3)
	CharRules.learn_talent(f, bt, "w_edge")
	T.eq(CharRules.reset_talents(f, bt).events[0].text, "Talentos redistribuídos: 1 ponto de volta (grátis até o nível 5).", "grátis")


func test_talent_mods() -> void:
	var bt := _tables()
	var s := _talent_char(20)
	for id in ["w_edge", "w_edge", "w_bloodlust", "w_hide"]:
		if id == "w_bloodlust":
			CharRules.learn_talent(s, bt, "w_edge")
		CharRules.learn_talent(s, bt, id)
	var m := CharRules.talent_mods(bt, s)
	T.ok(absf(m.get("damage", 0.0) - 0.12) < 0.0001, "3 níveis de dano")
	T.ok(absf(m.get("lifesteal", 0.0) - 1.0) < 0.0001, "roubo de vida")
	T.ok(absf(m.get("defense", 0.0) - 2.0) < 0.0001, "defesa")
	s.talents["a_aim"] = 3   # de outra classe: ignorado
	T.ok(not CharRules.talent_mods(bt, s).has("crit"), "talento de outra classe não conta")


func test_talent_table_is_consistent() -> void:
	var bt := _tables()
	for cls in CharRules.CLASS_IDS:
		var defs := CharRules.talent_defs(bt, cls)
		T.eq(defs.size(), 9, "%s: 9 talentos" % cls)
		var seen := {}
		for d in defs:
			T.ok(not seen.has(d.id), "id único: %s" % d.id)
			seen[d.id] = true
			T.eq(int(d.max), 3, "3 níveis")
			T.ok(not d.add.is_empty(), "tem efeito")
		T.eq(bt.get_table("talents")[cls].branches.size(), 3, "3 ramos")


func test_talents_roundtrip_and_old_save() -> void:
	var bt := _tables()
	var s := _talent_char(6)
	CharRules.learn_talent(s, bt, "w_edge")
	var back := CharState.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())), bt)
	T.eq(back.talents, {"w_edge": 1}, "ida e volta pelo JSON")
	var d := s.to_dict()
	d.erase("talents")
	T.eq(CharState.from_dict(d, bt).talents, {}, "save sem talents carrega vazio")
	T.eq(CharRules.talent_points(CharState.from_dict(d, bt), bt), 5, "pontos retroativos")


func test_talents_from_dict_sanitized() -> void:
	var bt := _tables()
	var d := _talent_char(4).to_dict()
	d["talents"] = {"w_edge": 9, "a_aim": 2, "x": 1, "w_hide": "z"}
	var s := CharState.from_dict(d, bt)
	T.eq(s.talents, {"w_edge": 3}, "nível limitado, outra classe e lixo descartados")
	d["talents"] = {"w_edge": 3, "w_hide": 3}
	T.eq(CharState.from_dict(d, bt).talents, {"w_edge": 3}, "não passa dos pontos do nível (3)")
	d["talents"] = "lixo"
	T.eq(CharState.from_dict(d, bt).talents, {}, "tipo errado")


# ---------------------------------------------------------------- talentos no combate
func test_talent_heal_power_scales_heal() -> void:
	var bt := _tables()
	var s := _talent_char(20, "healer")
	CharRules.choose_class(s, bt, "healer", "f")
	s.level = 20
	var base: float = CharRules.heal_amount(s, bt)
	s.talents = {"h_heal": 2}
	T.ok(absf(CharRules.heal_amount(s, bt) - base * 1.12) < 0.001, "h_heal 2 cura x1,12")
	T.eq(CharRules.talent_mods(bt, s).get("heal_power", 0.0), 0.12, "heal_power 0,12")


func test_talent_ally_radius_and_ability_time() -> void:
	var bt := _tables()
	var s := _talent_char(20, "healer")
	s.talents = {"h_grace": 2, "h_ward": 1}
	var m := CharRules.talent_mods(bt, s)
	T.eq(float(m.get("ally_radius", 0.0)), 2.0, "h_grace 2 = +2 m")
	T.eq(float(m.get("ability_time:scepter_ward", 0.0)), 2.0, "h_ward 1 = +2 s")


# ================================================================ migração da progressão
## Personagem de antes da progressão por nível (sem prog_v).
func _old_char(level: int, rank: String) -> CharState:
	var s := _blank()
	s.level = level
	s.flags.erase("prog_v")
	s.flags["rank"] = rank
	return s


func test_migrate_refunds_points() -> void:
	var bt := _tables()
	var s := _old_char(18, "C")
	s.attributes = {"str": 56, "int": 5, "vit": 5, "agi": 5}
	s.stat_points = 0
	T.ok(CharRules.migrate_progression(s, bt), "mudou")
	for k in ["str", "int", "vit", "agi"]:
		T.eq(s.attributes[k], 5, "atributo %s volta a 5" % k)
	var pts := int(bt.get_table("rules").get("points_per_level", 3))
	var rank_pts := 0
	var ranks := CharRules.ranks(bt)
	for i in CharRules.rank_index(bt, "C") + 1:
		rank_pts += int(ranks[i].get("stat_points", 0))
	T.eq(s.stat_points, 17 * pts + rank_pts, "pontos de nível + rank")
	T.eq(s.stat_points, 17 * 3 + 3, "17 níveis x 3 + 3 do Rank C")
	T.ok(s.flags.get("prog_notice", false), "aviso marcado")
	T.eq(int(s.flags.prog_v), CharRules.PROG_VERSION, "versão gravada")


func test_migrate_clamps_xp() -> void:
	var bt := _tables()
	var s := _old_char(5, "D")
	s.xp = 999999999
	CharRules.migrate_progression(s, bt)
	T.eq(s.xp, CharRules.xp_to_next(5, bt) - 1, "xp limitado ao que falta para subir")
	var m := _old_char(ProgressionRules.max_level(bt), "D")
	m.xp = 500
	CharRules.migrate_progression(m, bt)
	T.eq(m.xp, 0, "nível máximo: xp 0")


func test_migrate_keeps_gear_above_level() -> void:
	var bt := _tables()
	var s := _old_char(3, "D")
	s.equipment["weapon"] = "dragonfang"
	CharRules.migrate_progression(s, bt)
	T.eq(s.equipment["weapon"], "dragonfang", "continua equipado")
	var s2 := CharState.from_dict(s.to_dict(), bt)
	T.eq(s2.equipment["weapon"], "dragonfang", "continua equipado depois de salvar e ler")


func test_migrate_runs_once() -> void:
	var bt := _tables()
	var s := _old_char(10, "D")
	T.ok(CharRules.migrate_progression(s, bt), "primeira vez")
	s.stat_points -= 1
	s.attributes["str"] += 1
	var left := s.stat_points
	T.ok(not CharRules.migrate_progression(s, bt), "segunda vez não muda")
	T.eq(s.stat_points, left, "ponto gasto continua gasto")
	T.eq(s.attributes["str"], 6, "atributo continua")


func test_new_character_needs_no_migration() -> void:
	var bt := _tables()
	var s := CharState.new_character(bt)
	T.ok(not CharRules.migrate_progression(s, bt), "novo não migra")
	T.ok(not s.flags.get("prog_notice", false), "sem aviso")


func test_migrate_without_refund_has_no_notice() -> void:
	var bt := _tables()
	# nível 1 sem rank e sem pontos gastos: nada a devolver
	var s := _old_char(1, "D")
	s.stat_points = int(CharRules.ranks(bt)[0].get("stat_points", 0))
	T.ok(CharRules.migrate_progression(s, bt), "grava a versão")
	T.eq(int(s.flags.prog_v), CharRules.PROG_VERSION, "versão gravada")
	T.ok(not s.flags.get("prog_notice", false), "sem pontos devolvidos: sem aviso")
	# pontos livres já guardados, atributos intactos: também nada muda
	var t := _old_char(10, "D")
	t.stat_points = 9 * int(bt.get_table("rules").get("points_per_level", 3)) + int(CharRules.ranks(bt)[0].get("stat_points", 0))
	CharRules.migrate_progression(t, bt)
	T.ok(not t.flags.get("prog_notice", false), "pontos já livres: sem aviso")


func test_ack_prog_notice() -> void:
	var s := _blank()
	s.flags["prog_notice"] = true
	T.ok(CharRules.ack_prog_notice(s).ok, "limpa")
	T.ok(not s.flags.has("prog_notice"), "aviso some")


# ---------------------------------------------------------------- penteado (criação)
func test_choose_class_hair_default() -> void:
	var s := _blank()
	T.ok(CharRules.choose_class(s, _tables(), "warrior", "m").ok, "escolheu sem penteado")
	T.eq(s.hair, "m_curto", "penteado padrão do corpo masculino")


func test_choose_class_hair_valid() -> void:
	var s := _blank()
	var r := CharRules.choose_class(s, _tables(), "mage", "f", "f_chanel")
	T.ok(r.ok, "escolheu com penteado: %s" % r.get("err", ""))
	T.eq(s.hair, "f_chanel", "penteado gravado")


func test_choose_class_hair_wrong_body() -> void:
	var s := _blank()
	var r := CharRules.choose_class(s, _tables(), "mage", "f", "m_franja")
	T.ok(not r.ok, "penteado do outro corpo recusado")
	T.eq(r.err, "penteado_invalido", "erro do penteado")
	T.eq(s.char_class, "", "classe não muda quando o penteado é recusado")


func test_state_hair_roundtrip() -> void:
	var s := _blank()
	CharRules.choose_class(s, _tables(), "archer", "m", "m_raspado")
	var b := CharState.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())), _tables())
	T.eq(b.hair, "m_raspado", "penteado volta do JSON")


func test_state_old_save_no_hair() -> void:
	var d := _blank().to_dict()
	d.erase("hair")
	d["body"] = "f"
	var b := CharState.from_dict(d, _tables())
	T.eq(b.hair, "", "save antigo sem penteado")
	T.eq(HairStyles.resolve(b.body, b.hair), "f_longo", "cai no padrão do corpo")
	T.eq(HairStyles.resolve("m", "f_marias"), "m_curto", "penteado de outro corpo cai no padrão")
	T.eq(HairStyles.resolve("", ""), "m_curto", "sem corpo = masculino")


## A vila foi para o sul do vale: save antigo (sem flags.map_v) parado dentro da vila antiga volta uma vez para a
## entrada da vila nova (world_pos nulo); fora dela, ou já na planta nova, fica onde estava.
func test_old_village_position_moves_once() -> void:
	var s := CharState.from_dict({"world_pos": [3.0, 0.5, 6.0], "flags": {}})
	T.eq(s.world_pos, null, "save antigo dentro da vila antiga vai para a entrada nova")
	T.eq(int(s.flags.get("map_v", 0)), CharState.MAP_V, "e fica marcado com a planta nova")
	s = CharState.from_dict({"world_pos": [3.0, 0.5, 6.0], "flags": {"map_v": CharState.MAP_V}})
	T.eq(s.world_pos, Vector3(3.0, 0.5, 6.0), "na planta nova os Campos do Norte ficam onde estavam")
	s = CharState.from_dict({"world_pos": [86.0, 0.5, 0.0], "flags": {}})
	T.eq(s.world_pos, Vector3(86.0, 0.5, 0.0), "save antigo fora da vila antiga fica onde estava")
	# a v2 não pode repetir a v1: quem já está na planta 1 e parado nos Campos do Norte fica onde estava
	s = CharState.from_dict({"world_pos": [3.0, 0.5, 6.0], "flags": {"map_v": 1}})
	T.eq(s.world_pos, Vector3(3.0, 0.5, 6.0), "planta 1 nos Campos do Norte não volta para a entrada")


## I3 (MAP_V 2): as dungeons e a Arena foram para a Faixa de Interiores (z = 6144). Quem salvou dentro de uma
## dungeon antiga vai para o mesmo ponto na vaga nova; dentro da Arena antiga, para o nascimento padrão.
func _pos_v(p: Vector3, v) -> Variant:
	var fl := {} if v == null else {"map_v": v}
	return CharState.from_dict({"world_pos": [p.x, p.y, p.z], "flags": fl}).world_pos


func test_interiors_position_migration() -> void:
	T.eq(CharState.MAP_V, 2, "planta atual = 2 (Faixa de Interiores)")
	var off := Vector3(12.5, 0.4, -33.0)
	for id in ["dg_bosque", "dg_mina", "dg_pico", "dg_final"]:
		var o: Vector3 = CharState.OLD_INTERIORS[id]
		var n := Regions.origin(id)
		T.ok(n.z == 6144.0 and o.distance_to(n) > 1000.0, "%s mudou para a Faixa de Interiores (%s)" % [id, n])
		T.eq(_pos_v(o + off, 1), n + off, "%s: planta 1 vai para o mesmo ponto na vaga nova" % id)
		T.eq(_pos_v(o + off, null), n + off, "%s: save sem versão também" % id)
		T.eq(Regions.region_at(n + off), id, "%s: o ponto novo é a dungeon" % id)
		var edge := o + Vector3(CharState.OLD_INTERIOR_BOX, 0.3, -CharState.OLD_INTERIOR_BOX)
		T.eq(_pos_v(edge, 1), n + (edge - o), "%s: canto da caixa antiga ainda migra" % id)
		var out := o + Vector3(CharState.OLD_INTERIOR_BOX + 0.5, 0.3, 0)
		T.eq(_pos_v(out, 1), out, "%s: fora da caixa antiga fica onde estava" % id)
	var ao: Vector3 = CharState.OLD_INTERIORS["arena"]
	T.eq(MapData.origin("arena"), Vector3(0, 0, 6144), "Arena na vaga 0")
	T.eq(_pos_v(ao + Vector3(0, 0.5, 0), 1), null, "Arena antiga volta para o nascimento padrão")
	T.eq(_pos_v(ao + Vector3(-60, 0.5, 40), null), null, "Arena antiga (save sem versão) também")
	T.eq(_pos_v(ao + Vector3(0, 0.5, 101), 1), ao + Vector3(0, 0.5, 101), "perto da Arena antiga, mas fora, fica")


func test_interiors_migration_keeps_continent_and_is_idempotent() -> void:
	# regiões do continente (não mudam nesta etapa), com e sem versão
	for p in [Vector3(86, 0.5, 0), Vector3(0, 0.5, 116), Vector3(10, 0.5, 790), Vector3(805, 0.5, 20),
			Vector3(790, 0.5, 830), Vector3(-200, 0.5, 300)]:
		T.eq(_pos_v(p, 1), p, "continente fica onde estava %s" % p)
		T.eq(_pos_v(p, null), p, "continente (save sem versão) fica %s" % p)
	# já migrado: a planta 2 não mexe nem em quem estiver por acaso nas coordenadas antigas
	var old := Vector3(-790, 0.5, 810)
	T.eq(_pos_v(old, 2), old, "planta 2 não migra de novo")
	var s := CharState.from_dict({"world_pos": [old.x, old.y, old.z], "flags": {"map_v": 1}})
	var once: Vector3 = s.world_pos
	var again := CharState.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	T.eq(again.world_pos, once, "ler de novo o save migrado não muda a posição")
	T.eq(int(again.flags.map_v), CharState.MAP_V, "e a versão fica 2")
	T.eq(CharState.migrate_pos(null, 0), null, "sem posição: nascimento padrão")
	T.eq(CharState.from_dict({}).flags.map_v, CharState.MAP_V, "personagem novo já nasce na planta 2")


func test_interiors_old_boxes_do_not_overlap() -> void:
	var b := CharState.OLD_INTERIOR_BOX
	var ids: Array = CharState.OLD_INTERIORS.keys()
	for i in ids.size():
		var a: Vector3 = CharState.OLD_INTERIORS[ids[i]]
		var ra := Rect2(a.x - b, a.z - b, b * 2.0, b * 2.0)
		for j in range(i + 1, ids.size()):
			var c: Vector3 = CharState.OLD_INTERIORS[ids[j]]
			T.ok(not ra.intersects(Rect2(c.x - b, c.z - b, b * 2.0, b * 2.0)), "caixas antigas %s e %s" % [ids[i], ids[j]])
		T.ok(not ra.intersects(CharState.OLD_VILLAGE), "%s longe da vila antiga" % ids[i])
		for r in Regions.ALL:   # caixa do region_at (meio-lado + 30), na planta nova
			var o: Vector3 = Regions.origin(r)
			var h: float = Regions.DATA[r].half + 30.0
			T.ok(not ra.intersects(Rect2(o.x - h, o.z - h, h * 2.0, h * 2.0)),
				"caixa antiga de %s não encosta em %s de hoje" % [ids[i], r])
		T.eq(Regions.region_at(a), "vila", "célula de %s ficou livre (region_at = vila)" % ids[i])


# ---------------------------------------------------------------- itens caçados (chase_drops)
## Cópia das tabelas com a chance do Rei dos Ventos trocada (1.0 = sempre que a linha se aplica).
func _tables_chase(chance: float) -> BalanceTables:
	var bt := BalanceTables.from_dict(_tables().to_dict())
	var prog: Dictionary = bt.get_table("progression").duplicate(true)
	prog["chase_drops"] = [{"item": "wind_bow", "chance": chance, "min_level": 48, "elite": true}]
	prog["gear_drop"]["chance"] = 0.0
	bt.set_table("progression", prog)
	return bt


func test_chase_drop_needs_level_and_elite() -> void:
	var bt := _tables_chase(1.0)
	T.ok(LootRules.roll(bt, "goblin", _rng(3), "", 50, true).items.has("wind_bow"), "elite nv 50 deixa o Rei dos Ventos")
	T.ok(LootRules.roll(bt, "goblin_king", _rng(3), "", 48).items.has("wind_bow"), "chefe nv 48 também")
	T.ok(not LootRules.roll(bt, "goblin", _rng(3), "", 50, false).items.has("wind_bow"), "monstro comum não deixa")
	T.ok(not LootRules.roll(bt, "goblin", _rng(3), "", 47, true).items.has("wind_bow"), "abaixo do nível mínimo não deixa")
	T.ok(not LootRules.roll(bt, "goblin_king", _rng(3)).items.has("wind_bow"), "sem nível (fora de Valdoria) não deixa")


func test_chase_drop_is_not_adapted_to_class() -> void:
	var loot := LootRules.roll(_tables_chase(1.0), "goblin", _rng(5), "sword", 50, true)
	T.ok(loot.items.has("wind_bow"), "o arco caçado cai como arco até para o guerreiro")


func test_chase_drop_real_chance_is_rare() -> void:
	var bt := _tables()
	var line: Dictionary = bt.get_table("progression").chase_drops[0]
	T.eq(str(line.item), "wind_bow", "o item caçado é o Rei dos Ventos")
	T.ok(float(line.chance) <= 0.01, "chance de item caçado (no máximo 1%)")
	T.eq(str(bt.get_table("items")["wind_bow"].rarity), "mythic", "o Rei dos Ventos é Mítico")


func test_two_handed_level_up_announces_supreme() -> void:
	var bt := _tables()
	# montante: no nível 8 o slot 4 é a Lâmina Suprema (e só ela, não o Turbilhão)
	var s := _blank()
	s.level = 7
	s.equipment["weapon"] = "iron_zweihander"
	var r := CharRules.kill(s, bt, "slime", CharRules.xp_to_next(7, bt))
	T.eq(s.level, 8, "nível 8")
	var names := []
	for e in r.events:
		if e.t == "notify" and str(e.text).begins_with("Nova habilidade"):
			names.append(e.text)
	T.eq(names, ["Nova habilidade: Lâmina Suprema [4]"], "com a montante: a Lâmina Suprema no lugar do Turbilhão")


func test_two_handed_level_up_announces_drag_slash() -> void:
	var bt := _tables()
	# montante: no nível 3 o slot 2 é o Corte do Abismo (e só ele, não o Golpe Sísmico)
	var s := _blank()
	s.level = 2
	s.equipment["weapon"] = "iron_zweihander"
	var r := CharRules.kill(s, bt, "slime", CharRules.xp_to_next(2, bt))
	T.eq(s.level, 3, "nível 3")
	var names := []
	for e in r.events:
		if e.t == "notify" and str(e.text).begins_with("Nova habilidade"):
			names.append(e.text)
	T.eq(names, ["Nova habilidade: Corte do Abismo [2]"], "com a montante: o Corte do Abismo no lugar do Golpe Sísmico")

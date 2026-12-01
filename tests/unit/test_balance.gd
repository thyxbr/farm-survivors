extends RefCounted
## BalanceTables: os JSON em data/balance têm que devolver exatamente o que as antigas `const` tinham.

const DIR := "res://data/balance"
const SNAPSHOT := "res://tests/unit/fixtures/balance_snapshot.bin"


## Tabelas do snapshot que não existem mais.
const REMOVED := ["colony"]


func _snapshot() -> Dictionary:
	var f := FileAccess.open(SNAPSHOT, FileAccess.READ)
	var snap = bytes_to_var(f.get_buffer(f.get_length()))
	f.close()
	return snap


func test_roundtrip_matches_consts() -> void:
	var t := BalanceTables.load_dir(DIR)
	var snap := _snapshot()
	# tabelas que saíram do jogo (a Defesa da Cidade) continuam no snapshot binário: ficam de fora
	for gone in REMOVED:
		snap.erase(gone)
	# o snapshot da fase 1 não tem as tabelas novas (Ecos, passivas, base): basta cada nome dele existir
	for n in snap:
		T.ok(n in BalanceTables.NAMES, "tabela %s do snapshot está em NAMES" % n)
	for n in snap:
		T.ok(not t.get_table(n).is_empty(), "tabela %s carregou" % n)
		# o snapshot tem 40.0 onde o JSON devolve 40 (decode troca float inteiro por int), então
		# normaliza o snapshot com a mesma regra antes do == profundo (que distingue int de float)
		var cur: Dictionary = t.get_table(n)
		if n == "enemies":
			# campos de progressão (ref_level) nasceram depois do snapshot: compara sem eles
			cur = cur.duplicate(true)
			for kind in cur:
				(cur[kind] as Dictionary).erase("ref_level")
				(cur[kind] as Dictionary).erase("elements")   # afinidades elementais (bestiário) nasceram depois
			# o loot foi enxugado (equipamento vem do sorteio por nível): compara o resto, dos dois lados
			var snap_enemies: Dictionary = (BalanceTables.decode(snap[n]) as Dictionary).duplicate(true)
			for kind in cur:
				(cur[kind] as Dictionary).erase("loot")
				(snap_enemies[kind] as Dictionary).erase("loot")
				# "rank" é número de progressão (dificuldade por categoria), ajustado depois do snapshot
				(cur[kind] as Dictionary).erase("rank")
				(snap_enemies[kind] as Dictionary).erase("rank")
				(snap_enemies[kind] as Dictionary).erase("ref_level")   # snapshot regravado já traz o campo
				(snap_enemies[kind] as Dictionary).erase("elements")    # idem (regravado com a Tartaruga-Musgo)
			T.ok(cur == snap_enemies, "tabela enemies igual ao snapshot das const (sem loot)")
			continue
		elif n == "items":
			# o nível de equipar (level) nasceu depois do snapshot: compara sem ele; recompensas de missão
			# rebaixadas de nível ganharam `named` (saem do sorteio de equipamento): sem ele onde o snapshot não tem
			cur = cur.duplicate(true)
			var snap_items: Dictionary = (BalanceTables.decode(snap[n]) as Dictionary).duplicate(true)
			# parte 3 (craft): variantes de qualidade, materiais, pergaminhos e itens novos não existiam no
			# snapshot; os de antes continuam iguais
			for id in cur.keys():
				if not snap_items.has(id):
					cur.erase(id)
			for id in cur:
				(cur[id] as Dictionary).erase("level")
				if snap_items.has(id) and not (snap_items[id] as Dictionary).has("named"):
					(cur[id] as Dictionary).erase("named")
			# o Cutelo do Rei Goblin passou para o nível do chefe, com o dano das armas de lá: sem o dano dele
			(cur["goblin_cleaver"] as Dictionary).erase("damage")
			(snap_items["goblin_cleaver"] as Dictionary).erase("damage")
			# visual e texto (modelo 3D, capa, cor da calça, nome e descrição; roupas refeitas trocam isso), não
			# balanceamento: sem eles dos dois lados. A defesa com escudo (block, guard) nasceu depois do snapshot.
			for id in cur:
				for k in ["style", "cape", "pants", "name", "desc", "model", "block", "guard"]:
					(cur[id] as Dictionary).erase(k)
					(snap_items[id] as Dictionary).erase(k)
			T.ok(cur == snap_items, "tabela items igual ao snapshot (sem level, visual e o dano do Cutelo)")
			continue
		elif n == "rarity":
			# a raridade Mítico (arcos de endgame) nasceu depois do snapshot: compara as de antes
			cur = cur.duplicate(true)
			cur.erase("mythic")
			T.ok(cur == BalanceTables.decode(snap[n]), "tabela rarity igual ao snapshot (sem o Mítico)")
			continue
		elif n == "horde":
			# o elemento de cada combo (afinidades elementais no combate) nasceu depois do snapshot
			cur = cur.duplicate(true)
			for id in cur.get("combos", {}):
				(cur.combos[id] as Dictionary).erase("element")
			T.ok(cur == BalanceTables.decode(snap[n]), "tabela horde igual ao snapshot das const (sem o elemento dos combos)")
			continue
		elif n == "classes":
			# a ficha da tela de criação (história, papel, perfil, emblema) é apresentação, não balanceamento
			# (dos dois lados: o snapshot foi regravado com o Tank e já traz a ficha)
			cur = cur.duplicate(true)
			var snap_classes: Dictionary = (BalanceTables.decode(snap[n]) as Dictionary).duplicate(true)
			for id in cur:
				for k in ["lore", "role", "style", "difficulty", "profile", "emblem", "weapon_label"]:
					(cur[id] as Dictionary).erase(k)
					(snap_classes.get(id, {}) as Dictionary).erase(k)
			T.ok(cur == snap_classes, "tabela classes igual ao snapshot (sem a ficha)")
			continue
		elif n == "quests":
			# o nível da missão e o XP pela fatia do nível nasceram depois do snapshot: compara sem eles
			cur = cur.duplicate(true)
			var snap_quests: Dictionary = (BalanceTables.decode(snap[n]) as Dictionary).duplicate(true)
			for id in cur:
				(cur[id] as Dictionary).erase("level")
				(cur[id] as Dictionary).erase("reward_xp")
				(snap_quests[id] as Dictionary).erase("reward_xp")
				(snap_quests[id] as Dictionary).erase("level")   # snapshot regravado já traz os campos novos
				(snap_quests[id] as Dictionary).erase("region")
				# regiões com nome (parte 2): a missão cita a região e o objetivo perdeu o "onde"
				if (cur[id] as Dictionary).has("region"):
					(cur[id] as Dictionary).erase("region")
					(cur[id] as Dictionary).erase("objective")
					(snap_quests[id] as Dictionary).erase("objective")
			T.ok(cur == snap_quests, "tabela quests igual ao snapshot (sem level, reward_xp e region)")
			continue
		elif n == "recipes":
			# o recipes.json passou a cobrir todas as estações (parte 3): a cozinha de antes é a visão
			# {receita: ingredientes} das receitas da estação "kitchen"
			var kitchen := {}
			for rid in CraftRules.station_recipes(t, "kitchen"):
				kitchen[rid] = CraftRules.ingredients(t, rid)
			T.ok(kitchen == BalanceTables.decode(snap[n]), "receitas da cozinha iguais ao snapshot")
			continue
		elif n == "crops" or n == "world_nodes":
			# parte 3: nível e XP de profissão nas culturas e nos nós; tipos de nó novos; coleta em 2-3 golpes.
			# Coleta com ferramenta: os golpes viraram resistência (tough) e nível mínimo de ferramenta (tier)
			var snap_t: Dictionary = (BalanceTables.decode(snap[n]) as Dictionary).duplicate(true)
			var cur_t: Dictionary = cur.duplicate(true)
			var a: Dictionary = cur_t if n == "crops" else cur_t.get("kinds", {})
			var b: Dictionary = snap_t if n == "crops" else snap_t.get("kinds", {})
			for k in a.keys():
				if not b.has(k):
					a.erase(k)
					continue
				for f in ["level", "xp", "prof", "hits", "tint", "tough", "tier"]:
					(a[k] as Dictionary).erase(f)
					(b[k] as Dictionary).erase(f)
			T.ok(a == b, "tabela %s igual ao snapshot (sem os campos de profissão)" % n)
			continue
		elif n == "shop":
			# a loja foi cortada ao básico na parte 3 (decisão do usuário na revisão da progressão):
			# o que sobrou estava na loja de antes ou é material/semente da camada 1
			var old_stock: Array = (BalanceTables.decode(snap[n]) as Dictionary).get("stock", [])
			for id in cur.get("stock", []):
				T.ok(id in old_stock or id == "wooden_sword" or t.get_table("items").get(id, {}).get("type") in ["seed", "material"]
					or id in ["pickaxe_stone", "axe_stone"]
					or t.get_table("items").get(id, {}).get("potion_line", "") == "health_potion",   # poções de vida maiores
					"loja: %s estava antes, é semente/material, ferramenta de pedra ou poção de vida maior" % id)
			continue
		elif n == "rules":
			# a curva de XP foi para progression.json
			cur = cur.duplicate(true)
			var snap_rules: Dictionary = (BalanceTables.decode(snap[n]) as Dictionary).duplicate(true)
			snap_rules.erase("xp_curve")
			# o raio do sono dos monstros (regiões cheias, parte 2) nasceu depois do snapshot
			cur.erase("enemy_sleep_radius")
			# a viagem paga (carruagem e mapa-mundi) também
			cur.erase("travel")
			T.ok(cur == snap_rules, "tabela rules igual ao snapshot (sem xp_curve, enemy_sleep_radius e travel)")
			continue
		elif n == "buffs":
			# buffs de habilidades novas (o Bastião de Escudos do Grito do Bastião) nasceram depois do snapshot:
			# os de antes continuam iguais
			cur = cur.duplicate(true)
			var snap_buffs: Dictionary = BalanceTables.decode(snap[n])
			for id in cur.keys():
				if not snap_buffs.has(id):
					cur.erase(id)
			T.ok(cur == snap_buffs, "tabela buffs igual ao snapshot (sem os buffs novos)")
			continue
		T.ok(cur == BalanceTables.decode(snap[n]), "tabela %s igual ao snapshot das const" % n)


func test_ints_stay_int() -> void:
	var t := BalanceTables.load_dir(DIR)
	T.eq(typeof(t.get_table("items")["health_potion"].price), TYPE_INT, "price é int")
	T.eq(typeof(t.get_table("progression")["xp_curve"]["base"]), TYPE_INT, "base da curva é int")
	T.eq(typeof(t.get_table("rules")["sell_ratio"]), TYPE_FLOAT, "0.5 continua float")


func test_color_and_vector() -> void:
	var t := BalanceTables.load_dir(DIR)
	T.eq(typeof(t.get_table("items")["wooden_sword"].color), TYPE_COLOR, "cor do item")
	T.eq(t.get_table("enemies")["slime"].color, Color(0.3, 0.9, 0.35), "cor do slime")
	T.eq(BalanceTables.decode({"$v3": [1, 2.5, 3]}), Vector3(1, 2.5, 3), "decode Vector3")
	T.eq(BalanceTables.decode(BalanceTables.encode(Color(0.1, 0.2, 0.3, 0.4))), Color(0.1, 0.2, 0.3, 0.4), "Color ida e volta")


func test_from_dict_and_set_table() -> void:
	var t := BalanceTables.from_dict({"items": {"x": {"price": 3}}})
	T.eq(t.get_table("items")["x"].price, 3, "from_dict")
	T.eq(t.get_table("nada"), {}, "tabela inexistente é vazia")
	t.set_table("items", {"y": 1})
	T.eq(t.to_dict()["items"], {"y": 1}, "set_table/to_dict")


func test_to_dict_from_dict_roundtrip() -> void:
	var t := BalanceTables.load_dir(DIR)
	var again := BalanceTables.from_dict(t.to_dict())
	T.ok(again.to_dict() == t.to_dict(), "to_dict -> from_dict -> to_dict idêntico")
	T.ok(again.get_table("items") == t.get_table("items"), "itens idênticos")


func test_json_wire_roundtrip() -> void:
	# o que o servidor fará: encode -> texto JSON -> parse -> decode
	var t := BalanceTables.load_dir(DIR)
	var wire := JSON.stringify(BalanceTables.encode(t.to_dict()))
	var back = BalanceTables.decode(JSON.parse_string(wire))
	T.ok(back is Dictionary, "JSON da rede volta Dictionary")
	T.ok(back == t.to_dict(), "encode -> JSON -> decode preserva todas as tabelas")


func test_malformed_tags_do_not_crash() -> void:
	for bad in [{"$c": [1, 2]}, {"$v3": "x"}, {"$v2": [1, 2, 3]}, {"$c": ["a", "b", "c"]}, {"$v3": null}]:
		T.eq(BalanceTables.decode(bad), bad, "tag malformada devolve o valor cru")
	T.eq(BalanceTables.decode({"a": {"$v2": [1]}}), {"a": {"$v2": [1]}}, "tag ruim aninhada")


func test_enchant_table() -> void:
	var bt := BalanceTables.load_dir(DIR)
	var e: Dictionary = bt.get_table("enchant")
	var items: Dictionary = bt.get_table("items")
	T.eq(e.get("max_level"), 5, "nível máximo")
	T.eq(e.get("damage"), [0.05, 0.10, 0.16, 0.23, 0.30], "bônus de dano por nível")
	T.eq(e.get("elements", {}).keys(), ["fogo", "gelo", "raio", "veneno", "sagrado", "sombra"], "seis elementos, em ordem")
	T.eq(e.get("levels", []).size(), 5, "um custo por nível")
	for el in e.get("elements", {}):
		T.ok(items.has(e.elements[el].essence), "essência de %s existe em items" % el)
	for id in ["iron_ore", "arcane_crystal", "champion_badge"]:
		T.ok(items.get(id, {}).get("type") == "material" and items.get(id, {}).get("stack", false), "%s é material empilhável" % id)
	for lv in e.get("levels", []):
		for id in lv.get("items", {}):
			T.ok(items.has(id), "item de custo %s existe" % id)


## Todo elemento tem um monstro que solta a essência, e a Insígnia do Campeão (+4) também tem fonte.
func test_essence_sources() -> void:
	var bt := BalanceTables.load_dir(DIR)
	var elements: Dictionary = bt.get_table("enchant").get("elements", {})
	var enemies: Dictionary = bt.get_table("enemies")
	var wanted := {"champion_badge": "insígnia"}
	for el in elements:
		wanted[elements[el].essence] = el
	T.eq(wanted.size(), 7, "seis essências e a insígnia")
	for item in wanted:
		var found := false
		for kind in enemies:
			for entry in enemies[kind].get("loot", []):
				found = found or (entry[0] == item and float(entry[1]) > 0.0)
		T.ok(found, "algum monstro solta %s (%s)" % [item, wanted[item]])


# ---------------------------------------------------------------- _balance só com os itens-base (Passo 4B, Fase 1B-a)
## O que o cliente fica tendo depois de receber `wire` pelo RPC (var_to_bytes/bytes_to_var) e aplicar (from_dict).
func _client_bytes(wire: Dictionary) -> PackedByteArray:
	var got = bytes_to_var(var_to_bytes(wire))
	return var_to_bytes(BalanceTables.from_dict(BalanceTables.decode(got)).to_dict())


## Tabelas de servidor montadas como o load_dir (da base, com o _expand), depois de `mutate` mexer na base.
func _server_from_base(mutate: Callable) -> BalanceTables:
	var d := BalanceTables.base_tables(BalanceTables.load_dir(DIR))
	mutate.call(d)
	return BalanceTables.from_dict(d)


func _check_base_wire(bt: BalanceTables, label: String) -> void:
	var reduced: Dictionary = BalanceTables.encode(BalanceTables.base_tables(bt))
	var full: Dictionary = BalanceTables.encode(bt.to_dict())
	var want := var_to_bytes(bt.to_dict())
	T.ok(BalanceTables.wire_matches(bt, reduced), "%s: a base reexpande igual ao servidor" % label)
	T.ok(_client_bytes(reduced) == _client_bytes(full), "%s: cliente igual com a base e com as tabelas inteiras" % label)
	T.ok(_client_bytes(reduced) == want, "%s: cliente igual ao servidor, byte a byte" % label)
	var w := BalanceTables.balance_wire(bt)
	T.ok(_client_bytes(w) == want, "%s: balance_wire dá ao cliente as tabelas do servidor" % label)
	T.ok(var_to_bytes(w) == var_to_bytes(reduced), "%s: balance_wire manda a base (sem reserva)" % label)


func test_base_wire_current_data() -> void:
	var bt := BalanceTables.load_dir(DIR)
	_check_base_wire(bt, "dados atuais")
	var reduced: Dictionary = BalanceTables.encode(BalanceTables.base_tables(bt))
	var items: Dictionary = reduced["items"]
	T.ok(bt.get_table("items").size() > items.size(), "a base tem menos itens que a tabela expandida (%d < %d)" % [
		items.size(), bt.get_table("items").size()])
	for id in items:
		T.ok(ItemQuality.base(id) == id, "só ids base no payload (%s)" % id)
	T.ok(var_to_bytes(reduced).size() <= 400 * 1024, "payload da base até 400 KB (%d B)" % var_to_bytes(reduced).size())
	for n in bt.to_dict():
		if n != "items":
			T.ok(reduced[n] == BalanceTables.encode(bt.get_table(n)), "tabela %s vai inteira" % n)


func test_base_wire_edge_cases() -> void:
	_check_base_wire(_server_from_base(func(d): d.progression.erase("quality_mult")), "sem quality_mult")
	_check_base_wire(_server_from_base(func(d): d.progression.erase("craft_affix")), "sem craft_affix")
	_check_base_wire(_server_from_base(func(d): d.erase("progression")), "sem progression")
	_check_base_wire(_server_from_base(func(d): d.erase("recipes")), "sem recipes")
	_check_base_wire(_server_from_base(func(d): d.progression.quality_mult = {"fina": 1.15}), "quality_mult só fina")
	_check_base_wire(_server_from_base(func(d): d.progression.quality_mult = {"fina": 1.1234567, "obra": 1.9876543}),
		"multiplicadores quebrados")
	_check_base_wire(_server_from_base(func(d): d.items = {}), "itens vazios")
	# id com sufixo no JSON-base: o _expand (com quality_mult) já o descarta no servidor, e a base também
	_check_base_wire(_server_from_base(func(d): d.items["fake@fina"] = {"name": "x", "type": "material"}),
		"id com @ no JSON-base")
	# sem recipes nem itens o filtro não roda: vai tudo
	var none := BalanceTables.from_dict({"rules": {"sell_ratio": 0.5}})
	_check_base_wire(none, "só uma tabela")


func test_base_wire_fallback() -> void:
	var bt := BalanceTables.load_dir(DIR)
	var full_bytes := var_to_bytes(BalanceTables.encode(bt.to_dict()))
	var want := var_to_bytes(bt.to_dict())
	# payload reduzido adulterado (falta um item-base, item com outro preço, receita a menos): vai a tabela inteira
	var missing: Dictionary = BalanceTables.encode(BalanceTables.base_tables(bt))
	missing.items.erase(missing.items.keys()[0])
	var priced: Dictionary = BalanceTables.encode(BalanceTables.base_tables(bt))
	priced.items["iron_sword"]["price"] = int(priced.items["iron_sword"]["price"]) + 1
	var recipe: Dictionary = BalanceTables.encode(BalanceTables.base_tables(bt))
	recipe.recipes.erase(recipe.recipes.keys()[0])
	for case in [[missing, "falta um item-base"], [priced, "preço diferente"], [recipe, "receita a menos"]]:
		T.ok(not BalanceTables.wire_matches(bt, case[0]), "%s: não confere" % case[1])
		var w := BalanceTables.pick_wire(bt, case[0])
		T.ok(var_to_bytes(w) == full_bytes, "%s: reserva = as tabelas inteiras de antes" % case[1])
		T.ok(_client_bytes(w) == want, "%s: com a reserva o cliente fica igual ao servidor" % case[1])
	# caso real (sem adulterar): sem quality_mult o _expand não roda, um id com @ do JSON fica no servidor e a base o
	# tiraria; a conferência pega e manda tudo
	var odd := _server_from_base(func(d):
		d.progression.erase("quality_mult")
		d.items["fake@fina"] = {"name": "x", "type": "material"})
	T.ok(odd.get_table("items").has("fake@fina"), "servidor sem quality_mult guarda o id com @")
	var w2 := BalanceTables.balance_wire(odd)
	T.ok((w2["items"] as Dictionary).has("fake@fina"), "a reserva manda o id com @")
	T.ok(_client_bytes(w2) == var_to_bytes(odd.to_dict()), "com a reserva o cliente fica igual ao servidor (id com @)")


## Cor e vetor com mais de 4 casas: o encode os arredonda (já arredonda hoje, no payload completo da Fase 1), então
## em nenhum dos dois caminhos o cliente fica byte a byte igual ao servidor. O critério é o cliente ficar igual nos
## dois caminhos, e aí a base tem que ser usada (sem reserva).
func _check_same_on_client(bt: BalanceTables, label: String) -> void:
	var reduced: Dictionary = BalanceTables.encode(BalanceTables.base_tables(bt))
	var full: Dictionary = BalanceTables.encode(bt.to_dict())
	T.ok(_client_bytes(full) != var_to_bytes(bt.to_dict()), "%s: o payload completo já arredonda (o caso existe)" % label)
	T.ok(_client_bytes(reduced) == _client_bytes(full), "%s: cliente igual com a base e com as tabelas inteiras" % label)
	T.ok(BalanceTables.wire_matches(bt, reduced), "%s: confere" % label)
	var w := BalanceTables.balance_wire(bt)
	T.ok(var_to_bytes(w) == var_to_bytes(reduced), "%s: sem reserva, vai a base" % label)
	T.ok(var_to_bytes(w).size() <= 400 * 1024, "%s: payload da base até 400 KB (%d B)" % [label, var_to_bytes(w).size()])
	T.ok(_client_bytes(w) == _client_bytes(full), "%s: cliente igual ao da Fase 1" % label)


func test_base_wire_high_precision() -> void:
	var c := Color(0.123456, 0.654321, 0.111119, 0.987654)
	var v3 := Vector3(0.1234567, 1.2345678, -2.3456789)
	var v2 := Vector2(3.1415926, -0.0001234)
	_check_same_on_client(_server_from_base(func(d): d.items["iron_sword"]["color"] = c), "cor de item")
	_check_same_on_client(_server_from_base(func(d): d.items["iron_sword"]["grip"] = v3), "Vector3 de item")
	_check_same_on_client(_server_from_base(func(d): d.items["iron_sword"]["offset"] = v2), "Vector2 de item")
	_check_same_on_client(_server_from_base(func(d): d.enemies["slime"]["color"] = c), "cor fora de items")
	_check_same_on_client(_server_from_base(func(d): d.progression["test_vec"] = v3), "vetor fora de items")
	_check_same_on_client(_server_from_base(func(d):
		d.items["iron_sword"]["color"] = c
		d.items["iron_sword"]["grip"] = v3
		d.items["iron_sword"]["offset"] = v2
		d.enemies["slime"]["color"] = c
		d.progression["test_vec"] = v3), "cor e vetores juntos")
	# as variantes de qualidade herdam a cor/vetor da base: no cliente elas saem com o valor arredondado, igual
	# ao caminho completo
	var bt := _server_from_base(func(d): d.items["iron_sword"]["grip"] = v3)
	var got := BalanceTables.from_dict(BalanceTables.decode(BalanceTables.balance_wire(bt)))
	var want := BalanceTables.from_dict(BalanceTables.decode(BalanceTables.encode(bt.to_dict())))
	T.ok(got.get_table("items").has("iron_sword@fina"), "variante fina existe no cliente")
	T.eq(got.get_table("items")["iron_sword@fina"]["grip"], want.get_table("items")["iron_sword@fina"]["grip"],
		"variante com o mesmo vetor que no caminho completo")


## A reserva é exatamente o payload completo da Fase 1 (BalanceTables.encode(bt.to_dict())), também com valores
## de alta precisão, e só entra quando o cliente teria um resultado diferente de verdade.
func test_base_wire_fallback_is_phase1_payload() -> void:
	var c := Color(0.123456, 0.654321, 0.111119, 0.987654)
	var bt := _server_from_base(func(d):
		d.items["iron_sword"]["color"] = c
		d.enemies["slime"]["color"] = c)
	var phase1 := var_to_bytes(BalanceTables.encode(bt.to_dict()))
	var full: Dictionary = BalanceTables.encode(bt.to_dict())
	# diferença real: falta um item-base no reduzido
	var missing: Dictionary = BalanceTables.encode(BalanceTables.base_tables(bt))
	missing.items.erase("iron_sword")
	T.ok(_client_bytes(missing) != _client_bytes(full), "o cliente teria tabelas diferentes")
	T.ok(not BalanceTables.wire_matches(bt, missing), "diferença real: não confere")
	var w := BalanceTables.pick_wire(bt, missing)
	T.ok(var_to_bytes(w) == phase1, "reserva = payload completo da Fase 1, byte a byte")
	T.ok(not (w["items"] as Dictionary).is_empty() and (w["items"] as Dictionary).has("iron_sword@fina"),
		"reserva leva as variantes (nada filtrado pela metade)")
	T.ok(_client_bytes(w) == _client_bytes(full), "com a reserva o cliente fica como na Fase 1")
	# diferença real num valor: um preço a mais
	var priced: Dictionary = BalanceTables.encode(BalanceTables.base_tables(bt))
	priced.items["iron_sword"]["price"] = int(priced.items["iron_sword"]["price"]) + 1
	T.ok(var_to_bytes(BalanceTables.pick_wire(bt, priced)) == phase1, "preço diferente: reserva = Fase 1")
	# caso real sem adulterar (sem quality_mult + id com @): a reserva também é o payload da Fase 1
	var odd := _server_from_base(func(d):
		d.progression.erase("quality_mult")
		d.items["fake@fina"] = {"name": "x", "type": "material"})
	T.ok(var_to_bytes(BalanceTables.balance_wire(odd)) == var_to_bytes(BalanceTables.encode(odd.to_dict())),
		"id com @ sem quality_mult: reserva = payload completo da Fase 1")
	# pick_wire não mexe no reduzido nem nas tabelas do servidor
	var before := var_to_bytes(bt.to_dict())
	var red_before := var_to_bytes(missing)
	BalanceTables.pick_wire(bt, missing)
	T.ok(var_to_bytes(bt.to_dict()) == before and var_to_bytes(missing) == red_before, "sem efeito colateral")

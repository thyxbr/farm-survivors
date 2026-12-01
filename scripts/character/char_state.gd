class_name CharState
extends RefCounted
## Estado persistente de um personagem (o que o servidor guarda e o cliente espelha).
## Classe pura: sem autoload. As regras que mudam este estado moram em CharRules.
## hp/mp são do combate (cliente); aqui ficam só para salvar e restaurar.

var level := 1
var xp := 0
var gold := 0
var stat_points := 0
var attributes := {"str": 5, "int": 5, "vit": 5, "agi": 5}
var inventory: Array = []   # [{"id": String, "qty": int}]
var equipment := {}         # espaço -> id ("" = vazio), ver CharRules.SLOTS
var quests := {}            # id -> {"state": "active"|"ready"|"done", "progress": int[, "got": [int]]}
var flags := {"map_v": MAP_V}   # personagem novo já nasce na planta atual do vale
## {"unlocked": int, "plots": [{"crop", "growth" 0..1, "t" unix s, "watered", "fert"}]}
var farm := {}
var hp := 0.0
var mp := 0.0
## null = ponto de nascimento padrão do mundo.
var world_pos: Variant = null
## Versão da planta do mundo que o world_pos já conhece (flags.map_v); ver from_dict e migrate_pos.
##   1: a vila foi para o sul do vale. OLD_VILLAGE = área da vila antiga (x0, z0, largura, profundidade).
##   2: as dungeons e a Arena foram para a Faixa de Interiores (z = 6144). OLD_INTERIORS = centro antigo de cada
##      uma; a caixa é a do Regions.region_at (meio-lado + 30 m).
const MAP_V := 2
const OLD_VILLAGE := Rect2(-36, -18, 75, 45)
const OLD_INTERIORS := {
	"dg_bosque": Vector3(-800, 0, 800), "dg_mina": Vector3(-800, 0, 0),
	"dg_pico": Vector3(-800, 0, -800), "dg_final": Vector3(800, 0, -800), "arena": Vector3(0, 0, -1000)}
const OLD_INTERIOR_BOX := 100.0   # meio-lado 70 das dungeons e da Arena + a folga de 30 m do region_at
var world_yaw := 0.0
var kills := 0
## Fúria 0..FURY_MAX: do combate (cliente), vai ao serviço junto com vida e mana.
const FURY_MAX := 100.0
var fury := 0.0
## Ecos: moeda permanente, ganha ao fim das partidas. Passivas permanentes: id -> nível (>= 1).
var ecos := 0
var passives := {}
## Encantamentos por tipo de arma: id da arma -> {"el": elemento, "lv": nível >= 1} (ver EnchantRules).
var enchants := {}
## Classe fixa escolhida na criação (ver CharRules.CLASS_IDS) e corpo ("m" ou "f"); "" = save antigo, sem escolha.
var char_class := ""
var body := ""
var hair := ""          ## penteado (HairStyles); "" = padrão do corpo (personagens antigos)
## Talentos aprendidos: id -> nível (1..max). Os pontos livres são calculados (ver CharRules.talent_points).
var talents := {}
## Profissões: id -> {"lv": 1..50, "xp": int, "done": [receitas já feitas uma vez]} (ver CraftRules).
## Sem entrada = nível 1 sem XP (save antigo também).
var professions := {}
## Receitas aprendidas por pergaminho (as de NPC todos conhecem).
var recipes: Array = []
## Bestiário (BestiaryRules): kind -> {"n": abates, "a": [regiões], "d": [espólio já visto]}.
var bestiary := {}
## Bônus de comida ativos: buff_id -> expira_em (relógio do serviço). Só da sessão: não vai ao save.
var food_buffs := {}


## Personagem novo: sem equipamento de combate, só consumíveis, sementes e as ferramentas de coleta de pedra.
static func new_character(bt: BalanceTables) -> CharState:
	var s := CharState.new()
	s.gold = 25
	# começa sem nenhum equipamento: o kit completo vem pelas missões
	s.equipment = CharRules.empty_equipment()
	s.farm = CharRules.default_farm(bt)
	s.flags["prog_v"] = CharRules.PROG_VERSION   # já nasce na progressão por nível: nada a migrar
	s.flags["tools_v"] = CharRules.TOOLS_VERSION   # e com a picareta e o machado de pedra equipados
	s.flags["map_v"] = MAP_V   # e na vila do sul do vale
	s.equipment.pickaxe = "pickaxe_stone"
	s.equipment.axe = "axe_stone"
	for e in [["health_potion", 3], ["mana_potion", 1], ["seed_carrot", 4], ["seed_wheat", 4], ["bread", 1]]:
		CharRules.add_item(s, bt, e[0], e[1])
	s.hp = CharRules.base_max_hp(s, bt)
	s.mp = CharRules.base_max_mp(s, bt)
	return s


## Dicionário pronto para JSON (posição vira [x, y, z]).
func to_dict() -> Dictionary:
	return {
		"level": level, "xp": xp, "gold": gold, "stat_points": stat_points,
		"attributes": attributes.duplicate(true), "inventory": inventory.duplicate(true),
		"equipment": equipment.duplicate(true), "quests": quests.duplicate(true), "flags": flags.duplicate(true),
		"farm": farm.duplicate(true), "hp": hp, "mp": mp,
		"world_pos": [world_pos.x, world_pos.y, world_pos.z] if world_pos is Vector3 else null,
		"world_yaw": world_yaw, "kills": kills, "fury": fury,
		"ecos": ecos, "passives": passives.duplicate(true),
		"enchants": enchants.duplicate(true),
		"char_class": char_class, "body": body, "hair": hair, "talents": talents.duplicate(true),
		"professions": professions.duplicate(true), "recipes": recipes.duplicate(),
		"bestiary": bestiary.duplicate(true),
	}


## Inverso de to_dict; aceita o que volta do JSON (todo número como float).
## Valida valores, não só formatos: o dicionário pode vir de save adulterado ou da rede.
## Campo de tipo errado volta ao padrão sem erro de execução; números fora da faixa são
## limitados (nível ≥ 1, ouro/xp/pontos/abates ≥ 0, atributos só str/int/vit/agi e ≥ 1).
## Com `bt`, também descarta ids desconhecidos (itens, equipamento no espaço errado, missões,
## culturas) e normaliza a horta pelas regras; sem `bt` só tipos e faixas são conferidos.
## Canteiro sem "t" (save antigo) volta a crescer a partir de agora.
static func from_dict(d, bt: BalanceTables = null) -> CharState:
	var s := CharState.new()
	if not (d is Dictionary):
		d = {}
	var items: Dictionary = bt.get_table("items") if bt != null else {}
	var quest_t: Dictionary = bt.get_table("quests") if bt != null else {}
	s.level = maxi(1, _int(d.get("level"), 1))
	s.xp = maxi(0, _int(d.get("xp"), 0))
	s.gold = maxi(0, _int(d.get("gold"), 0))
	s.stat_points = maxi(0, _int(d.get("stat_points"), 0))
	s.kills = maxi(0, _int(d.get("kills"), 0))
	var attrs = d.get("attributes")
	for k in s.attributes:
		if attrs is Dictionary:
			s.attributes[k] = maxi(1, _int(attrs.get(k), 5))
	var inv = d.get("inventory")
	if inv is Array:
		for slot in inv:
			if not (slot is Dictionary) or not (slot.get("id") is String):
				continue
			var id: String = slot.id
			var qty := _int(slot.get("qty"), 0)
			if id == "" or qty < 1 or (bt != null and not items.has(id)):
				continue
			if bt != null and not items[id].get("stack", false):
				qty = 1   # item não empilhável ocupa um espaço por unidade
			s.inventory.append({"id": id, "qty": qty})
	s.equipment = CharRules.empty_equipment()
	var eq = d.get("equipment")
	if eq is Dictionary:
		for k in s.equipment:
			var v = eq.get(k)
			if v is String and (bt == null or CharRules.slot_of(bt, v) == k):
				s.equipment[k] = v
	var qs = d.get("quests")
	if qs is Dictionary:
		for id in qs:
			var q = qs[id]
			if not (id is String) or not (q is Dictionary) or (bt != null and not quest_t.has(id)):
				continue
			var st = q.get("state")
			if not (st is String and st in ["active", "ready", "done"]):   # "none" = sem entrada
				continue
			s.quests[id] = {"state": st, "progress": maxi(0, _int(q.get("progress"), 0))}
			var got = q.get("got")
			if got is Array:   # missões de coletar/visitar: os pontos já feitos (índices sem repetição)
				var clean: Array = []
				for g in got:
					var gi := _int(g, -1)
					if gi >= 0 and gi < 64 and not gi in clean:
						clean.append(gi)
				s.quests[id]["got"] = clean
	var fl = d.get("flags")
	s.flags = fl.duplicate(true) if fl is Dictionary else {}
	if s.flags.has("prog_v"):
		s.flags["prog_v"] = _int(s.flags["prog_v"], 0)   # vem do JSON como float
	if s.flags.has("tools_v"):   # idem; a versão 1 gravava true
		var tv = s.flags["tools_v"]
		s.flags["tools_v"] = (1 if tv else 0) if tv is bool else _int(tv, 0)
	s.farm = _parse_farm(d.get("farm"), bt)
	s.hp = maxf(0.0, _float(d.get("hp"), 0.0))
	s.mp = maxf(0.0, _float(d.get("mp"), 0.0))
	s.fury = clampf(_float(d.get("fury"), 0.0), 0.0, FURY_MAX)
	var p = d.get("world_pos")
	if p is Array and p.size() == 3 and _num(p[0]) and _num(p[1]) and _num(p[2]):
		s.world_pos = Vector3(float(p[0]), float(p[1]), float(p[2]))
	elif p is Vector3 and p.is_finite():
		s.world_pos = p
	s.world_yaw = _float(d.get("world_yaw"), 0.0)
	var map_v := _int(s.flags.get("map_v", 0), 0)   # vem do JSON como float
	s.world_pos = migrate_pos(s.world_pos, map_v)
	s.flags["map_v"] = maxi(map_v, MAP_V)
	s.ecos = maxi(0, _int(d.get("ecos"), 0))
	var ps = d.get("passives")
	if ps is Dictionary:
		var pt: Dictionary = bt.get_table("meta_passives").get("passives", {}) if bt != null else {}
		for id in ps:
			var lv := _int(ps[id], 0)
			if not (id is String) or lv < 1 or (bt != null and not pt.has(id)):
				continue
			if bt != null:
				lv = mini(lv, pt[id].get("cost", []).size())
				if lv < 1:
					continue
			s.passives[id] = lv
	s.enchants = _parse_enchants(d.get("enchants"), bt)
	var cc = d.get("char_class")
	s.char_class = cc if cc is String and cc in CharRules.CLASS_IDS else ""
	var bd = d.get("body")
	s.body = bd if bd is String and bd in ["m", "f", "d"] else ""
	var hr = d.get("hair")
	s.hair = hr if hr is String and HairStyles.valid(s.body, hr) else ""
	s.talents = _parse_talents(d.get("talents"), s, bt)
	s.professions = _parse_professions(d.get("professions"), bt)
	var rs = d.get("recipes")
	if rs is Array:
		var rt: Dictionary = bt.get_table("recipes") if bt != null else {}
		for r in rs:
			if r is String and not r in s.recipes and (bt == null or rt.has(r)):
				s.recipes.append(r)
	s.bestiary = BestiaryRules.parse(d.get("bestiary"), bt)
	return s


## Leva uma posição salva na planta `map_v` para a planta atual (MAP_V). Idempotente: com map_v >= MAP_V não
## muda nada, e o from_dict grava MAP_V no personagem depois. null = ponto de nascimento padrão do mundo.
##   v0 -> 1: dentro da vila antiga (o miolo do vale, onde hoje ficam os Campos do Norte) volta uma vez para o
##            nascimento padrão, na entrada da vila nova.
##   v1 -> 2: dentro de uma dungeon antiga vai para o mesmo ponto (relativo ao centro) na vaga dela na Faixa de
##            Interiores; dentro da Arena antiga volta para o nascimento padrão (a partida da Horda não continua
##            depois de sair do jogo, e o fim normal dela também leva de volta à vila).
static func migrate_pos(pos: Variant, map_v: int) -> Variant:
	if not (pos is Vector3):
		return pos
	var p: Vector3 = pos
	if map_v < 1 and OLD_VILLAGE.has_point(Vector2(p.x, p.z)):
		return null
	if map_v < 2:
		for id in OLD_INTERIORS:
			var o: Vector3 = OLD_INTERIORS[id]
			if absf(p.x - o.x) <= OLD_INTERIOR_BOX and absf(p.z - o.z) <= OLD_INTERIOR_BOX:
				if id == "arena":
					return null
				return Regions.origin(id) + (p - o)
	return p


## Profissões vindas de save ou da rede: só ids da tabela (com `bt`), nível de 1 ao máximo, XP >= 0 e as
## receitas já feitas sem repetição.
static func _parse_professions(data, bt: BalanceTables) -> Dictionary:
	var out := {}
	if not (data is Dictionary):
		return out
	var pt: Dictionary = bt.get_table("professions") if bt != null else {}
	var top := int(pt.get("max_level", 50)) if bt != null else 50
	for id in data:
		var e = data[id]
		if not (id is String) or not (e is Dictionary) or (bt != null and not pt.get("professions", {}).has(id)):
			continue
		var done: Array = []
		var dn = e.get("done")
		if dn is Array:
			for r in dn:
				if r is String and not r in done and done.size() < 1000:
					done.append(r)
		out[id] = {"lv": clampi(_int(e.get("lv"), 1), 1, top), "xp": maxi(0, _int(e.get("xp"), 0)), "done": done}
	return out


## Talentos vindos de save ou da rede: só ids da árvore da classe, nível de 1 ao máximo, e no total
## não mais que os pontos do nível (o que passar disso é descartado, na ordem da tabela).
## Sem `bt`, só formato e nível >= 1 são conferidos.
static func _parse_talents(data, s: CharState, bt: BalanceTables) -> Dictionary:
	var out := {}
	if not (data is Dictionary):
		return out
	if bt == null:
		for id in data:
			var lv := _int(data[id], 0)
			if id is String and lv >= 1:
				out[id] = lv
		return out
	var budget := maxi(0, s.level - 1)
	for def in CharRules.talent_defs(bt, s.char_class):
		var lv := mini(_int(data.get(def.id), 0), int(def.max))
		if lv < 1:
			continue
		lv = mini(lv, budget)
		if lv < 1:
			break
		budget -= lv
		out[def.id] = lv
	return out


## Encantos vindos de save ou da rede: só arma conhecida, elemento conhecido e nível de 1 ao máximo
## (acima do máximo é limitado). Sem `bt`, só formato e nível >= 1 são conferidos.
static func _parse_enchants(data, bt: BalanceTables) -> Dictionary:
	var out := {}
	if not (data is Dictionary):
		return out
	var items: Dictionary = bt.get_table("items") if bt != null else {}
	var table: Dictionary = bt.get_table("enchant") if bt != null else {}
	var elements: Dictionary = table.get("elements", {})
	for id in data:
		var e = data[id]
		if not (id is String) or not (e is Dictionary) or not (e.get("el") is String):
			continue
		var lv := _int(e.get("lv"), 0)
		if lv < 1:
			continue
		if bt != null:
			if items.get(id, {}).get("type", "") != "weapon" or not elements.has(e.el):
				continue
			lv = mini(lv, int(table.get("max_level", lv)))
		out[id] = {"el": e.el, "lv": lv}
	return out


## Número finito (int ou float)?
static func _num(v) -> bool:
	return v is int or (v is float and is_finite(v))


static func _int(v, def: int) -> int:
	if v is int:
		return v
	if v is float and is_finite(v) and absf(v) < 9.0e18:
		return int(v)
	return def


static func _float(v, def: float) -> float:
	return float(v) if _num(v) else def


static func _parse_farm(data, bt: BalanceTables) -> Dictionary:
	var out := {"unlocked": 0, "plots": []}
	if data is Dictionary:
		out.unlocked = maxi(0, _int(data.get("unlocked"), 0))
		var plots = data.get("plots")
		if plots is Array:
			var now := Time.get_unix_time_from_system()
			for p in plots:
				out.plots.append(CharRules.sanitize_plot(p, now))
	if bt != null:
		var tmp := CharState.new()
		tmp.farm = out
		CharRules._ensure_farm(tmp, bt)
		out = tmp.farm
	return out

extends Node
## Econ: a única porta para mudar o personagem (ouro, itens, XP, equipamento, missões, horta).
##
## O `Game` virou espelho: guarda o estado para a UI e o combate lerem, mas quem decide é o CharacterService.
## - Solo offline: o serviço roda aqui mesmo, sobre um arquivo local (`user://solo_character.json`, conta
##   local 1, FileCharStore — o cliente não leva o SQLite, que é só do servidor). Cada pedido é aplicado
##   na hora (síncrono): o resultado chega antes de `request()` voltar.
## - Online (cliente): `request()` manda `_econ_req` ao servidor, que aplica no `Network.characters` e
##   responde só ao remetente com `_econ_res` (estado completo + eventos). Pedidos do mesmo peer chegam
##   em ordem (RPC confiável), então clique duplo vira dois pedidos processados em sequência.
##
## Todas as RPCs novas moram aqui (e não no Network): o Godot numera as RPCs de cada nó em ordem
## alfabética, e uma RPC nova no Network mudaria o id do `_register` que clientes antigos usam para
## receber a mensagem "atualize o jogo". Este autoload existe no mesmo caminho em servidor e clientes.
##
## Tabelas de balanceamento pela rede: o servidor manda `BalanceTables.encode(Balance.tables.to_dict())`
## (o mesmo formato dos JSON; as tabelas de Balance ficam sempre decodificadas) e o cliente aplica
## `Balance.apply(BalanceTables.decode(d))`. Os eventos das regras levam Color direto (RPC do Godot
## serializa Color nativamente).

## Resposta de um pedido (as UIs que precisavam do `bool` de retorno escutam isto).
signal result(op: String, ok: bool, err: String)
## O mesmo, com os argumentos do pedido e os eventos (efeitos visuais: colheita, cozinha).
signal done(op: String, args: Array, ok: bool, err: String, events: Array)

const SOLO_ACCOUNT := CharacterService.SOLO_ACCOUNT
const PICKUP := preload("res://scripts/world/pickup.gd")
## Sessão fixa do solo (o servidor usa o peer id; aqui só existe uma).
const SOLO_SESSION := 0
## Servidor: intervalo mínimo entre relatórios de vida/posição do mesmo peer (o resto é ignorado).
const REPORT_MIN_MS := 1000
## Servidor: de quanto em quanto tempo grava as contas que só mudaram por relatório.
const FLUSH_EVERY := 60.0
## Solo: de quanto em quanto tempo escreve no disco o abate e o loot que ficaram só na memória.
const SOLO_FLUSH := 2.0
## Servidor: de quanto em quanto tempo limpa os pickups expirados.
const PURGE_EVERY := 10.0
## seq das respostas que o servidor manda sem pedido (concessões: abate, loot, prêmios de partida).
const PUSH_SEQ := -1
## Servidor: limite de pedidos por peer (balde de fichas: rajada, fichas por segundo). Acima dele o pedido é
## recusado com "devagar" sem tocar no banco. A coleta de loot tem balde próprio, mais folgado (a Horda
## derruba muitos pickups de uma vez); o cliente devolve ao chão o pickup recusado com "devagar".
const REQ_BURST := 10.0
const REQ_RATE := 5.0
const CLAIM_BURST := 30.0
const CLAIM_RATE := 10.0

## Arquivo do personagem solo (`--solo-save=CAMINHO` troca). Ao lado ficam a economia (*_economy.jsonl),
## a base local (*_base.json) e as partidas/recordes (*_runs.json): FileCharStore.
## O user://solo.db da 0.8.0 (SQLite) é ignorado.
var solo_save_path := "user://solo_character.json"
## Testes adiantam o relógio (horta). Vale para o serviço local e para o desenho dos canteiros.
var time_offset := 0.0
## Relatórios de vida/posição enviados (o net_test confere o envio periódico).
var reports_sent := 0
## Cliente online: concessões tentadas no próprio cliente (bug: quem concede é o servidor). O net_test exige 0.
var client_grant_errors := 0

var _store: FileCharStore = null
var _svc: CharacterService = null
var _solo_loaded := false
var _wipe_on_open := false
var _seq := 0
var _pending := {}   # cliente: seq -> {"op", "args"}
var _report_t := 0.0
var _test_server := false
var _last_report := {}   # servidor: peer -> Time.get_ticks_msec() do último relatório aceito
var _flush_t := FLUSH_EVERY
var _solo_flush_t := SOLO_FLUSH
## Servidor: loot no chão de cada jogador (pickups com net_id).
var pickups := PickupRegistry.new()
var _loot_rng := RandomNumberGenerator.new()
var _purge_t := PURGE_EVERY
var _req_limit := TokenBuckets.new(REQ_BURST, REQ_RATE)
var _claim_limit := TokenBuckets.new(CLAIM_BURST, CLAIM_RATE)
## Coleta de ferro e cristal em Valdoria: quando cada conta pode coletar cada veio de novo.
var _gather := WorldHarvest.new()
## Cliente: nós de coleta esgotados por outros jogadores -> instante (s, relógio do motor) em que voltam. O mundo
## consulta ao montar os nós (node_down_for), que pode ser depois do aviso chegar.
var _nodes_down := {}
## Cliente: nós em que outro jogador está batendo agora (id -> true). Ninguém mais começa a coletar neles.
var _nodes_busy := {}
## Servidor: de quanto em quanto tempo as reservas vencidas são liberadas (s).
const CLAIM_SWEEP := 1.0
var _claim_sweep_t := CLAIM_SWEEP
## Servidor: o argumento do _balance (BalanceTables.balance_wire), montado uma vez só e reaproveitado em
## todas as conexões (_balance_wire). `_balance_wire_src` é a instância de Balance.tables que o gerou: se o
## Balance trocar de instância (apply/reload_local), o payload é refeito. A referência forte também impede que
## outra instância nasça no mesmo endereço e pareça a mesma.
var _balance_wire_cache: Dictionary = {}
var _balance_wire_src: BalanceTables = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var args := OS.get_cmdline_user_args()
	var explicit := false
	for a in args:
		if a.begins_with("--solo-save="):
			solo_save_path = a.substr(12)
			explicit = true
	if "--smoketest" in args:
		# o smoke test começa sempre de um personagem novo, num arquivo só dele
		if not explicit:
			solo_save_path = "user://smoketest_solo.json"
		_wipe_on_open = true
	elif "--vilatest" in args:
		# idem para o teste da vila
		if not explicit:
			solo_save_path = "user://vilatest_solo.json"
		_wipe_on_open = true
	_test_server = "--test" in args
	_report_t = Network.autosave_interval
	_loot_rng.randomize()


func now() -> float:
	return Time.get_unix_time_from_system() + time_offset


# ================================================================ pedidos
## Pede uma operação do CharacterService.CLIENT_OPS. A resposta chega por `result`/`done` (no solo,
## antes desta função voltar). Online o pedido segue como está: o servidor recusa op/args inválidos.
func request(op: String, args: Array = []) -> void:
	if Network.is_client():
		_seq += 1
		_pending[_seq] = {"op": op, "args": args.duplicate(true)}
		if op == "claim_pickup":
			# fora de CLIENT_OPS: o servidor confere dono, validade e distância (PickupRegistry)
			_claim_pickup.rpc_id(1, _seq, int(args[0]) if not args.is_empty() else 0)
		else:
			_econ_req.rpc_id(1, _seq, op, args)
		return
	if op == "claim_pickup":
		# pickup do servidor só existe online
		_deliver(op, args, {"ok": false, "err": "op_invalida", "events": [], "state": {}})
		return
	if Network.is_server():
		push_error("Econ.request no servidor: use Network.characters (%s)" % op)
		return
	if not ensure_solo():
		_deliver(op, args, {"ok": false, "err": "sem_banco", "events": [], "state": {}})
		return
	var r := _svc.apply(SOLO_ACCOUNT, op, args)
	_deliver(op, args, r)


## Só para testes (solo): troca a classe do personagem sem passar pelas regras, para o smoke test poder
## experimentar as quatro armas. A escolha de verdade é a op "choose_class" (uma vez só).
func test_force_class(cls: String) -> void:
	if Network.is_online() or not ensure_solo():
		return
	_svc.load_or_create(SOLO_ACCOUNT).char_class = cls
	_svc.save(SOLO_ACCOUNT)
	Game.char_class = cls


## Só testes (solo): troca o nível gravado, para o smoke test equipar itens acima do nível do personagem.
func test_force_level(lv: int) -> void:
	if Network.is_online() or not ensure_solo():
		return
	_svc.load_or_create(SOLO_ACCOUNT).level = lv
	_svc.save(SOLO_ACCOUNT)
	Game.level = lv


## Só testes (solo): troca o corpo gravado ("m"/"f"), como test_force_class troca a classe.
func test_force_body(body: String) -> void:
	if Network.is_online() or not ensure_solo():
		return
	_svc.load_or_create(SOLO_ACCOUNT).body = body
	_svc.save(SOLO_ACCOUNT)
	Game.body = body
	Game.inventory_changed.emit()


## Liga/desliga o modo admin (resposta como op "admin"). Solo: sempre pode. Online: o servidor decide
## (AdminRules.OPEN_TO_ALL ou conta em ADMIN_USERS).
func set_admin(on: bool) -> void:
	if Network.is_client():
		_seq += 1
		_pending[_seq] = {"op": "admin", "args": [on]}
		_admin_req.rpc_id(1, _seq, on)
		return
	if Network.is_server():
		return
	if not ensure_solo():
		_deliver("admin", [on], {"ok": false, "err": "sem_banco", "events": [], "state": {}})
		return
	_deliver("admin", [on], _svc.set_admin(SOLO_ACCOUNT, on, true))


## Modo admin: põe `qty` de um item qualquer na mochila (resposta como op "admin_give"). Solo e online
## passam pela mesma regra (AdminRules.give): só funciona com o modo admin ligado.
func admin_give(id: String, qty := 1) -> void:
	if Network.is_client():
		_seq += 1
		_pending[_seq] = {"op": "admin_give", "args": [id, qty]}
		_admin_give_req.rpc_id(1, _seq, id, qty)
		return
	if Network.is_server():
		return
	if not ensure_solo():
		_deliver("admin_give", [id, qty], {"ok": false, "err": "sem_banco", "events": [], "state": {}})
		return
	_deliver("admin_give", [id, qty], _svc.admin_give(SOLO_ACCOUNT, id, qty))


## Ecos para o personagem de demonstração (só solo; usado pelas opções de depuração do Game).
func demo_ecos(amount: int) -> void:
	if Network.is_online() or not ensure_solo():
		return
	_deliver("test_ecos", [amount], _svc.grant_test_ecos(SOLO_ACCOUNT, amount, true))


## Coleta de um veio de ferro ou cristal de Valdoria (nó `id` das cenas dos mapas; ver WorldHarvest).
## Solo: confere e concede na hora, com `from` = posição do jogador. Online: o servidor decide com a
## última posição que recebeu do jogador (precisa estar em Valdoria). Resposta como op "gather".
func gather_node(id: int, from: Vector3) -> void:
	if Network.is_client():
		_seq += 1
		_pending[_seq] = {"op": "gather", "args": [id]}
		_gather_node.rpc_id(1, _seq, id)
		return
	if Network.is_server():
		push_error("Econ.gather_node no servidor")
		return
	if not ensure_solo():
		_deliver("gather", [id], {"ok": false, "err": "sem_banco", "events": [], "state": {}})
		return
	var g := _gather.gather(Balance.tables, SOLO_ACCOUNT, id, from, now())
	if not g.ok:
		_deliver("gather", [id], {"ok": false, "err": g.err, "events": _gather_refusal(g.err), "state": {}})
		return
	var r := _svc.gather(SOLO_ACCOUNT, g)
	if not r.ok:
		_gather.undo(SOLO_ACCOUNT, id)
	_deliver("gather", [id], r)


## Aviso de coleta recusada (só o caso que o jogador honesto encontra: o veio dele ainda não voltou).
func _gather_refusal(err: String) -> Array:
	if err == "esgotado":
		return [CharRules._notify("Este ponto de coleta ainda não se recuperou.", CharRules.C_BAD)]
	if err == "ocupado":
		return [CharRules._notify(BUSY_TEXT, CharRules.C_BAD)]
	return []


const BUSY_TEXT := "Outro jogador já está coletando aqui."


## Reserva do nó `id` para o jogador local: chamada ao começar a bater e renovada a cada golpe (GatherAction).
## Só online; o servidor recusa se outro jogador já está nele (_claim_res tira o jogador do nó).
func claim_node(id: int) -> void:
	if Network.is_client():
		_claim_node.rpc_id(1, id)


## O jogador local parou de bater no nó `id`.
func release_node(id: int) -> void:
	if Network.is_client():
		_release_node.rpc_id(1, id)


## Outro jogador está batendo no nó `id` agora? (só online; no solo nunca)
func node_busy(id: int) -> bool:
	return Network.is_client() and _nodes_busy.has(id)


## Servidor: avisa quem está em Valdoria (menos `except`) que o nó `id` ficou ocupado ou livre.
func _broadcast_busy(id: int, busy: bool, except := 0) -> void:
	for pid in Network.zone_peers("world"):
		if pid != except:
			_node_busy.rpc_id(pid, id, busy)


@rpc("any_peer", "call_remote", "reliable")
func _claim_node(id: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if _sender_char() <= 0 or Network.zone_of(peer) != "world":
		return
	if not _claim_limit.allow(peer, Time.get_ticks_msec() / 1000.0):
		return
	var t := now()
	var was := _gather.holder(id, t)
	if not _gather.claim(Balance.tables, id, peer, t):
		_claim_res.rpc_id(peer, id, false)
		return
	if was != peer:
		_broadcast_busy(id, true, peer)


@rpc("any_peer", "call_remote", "reliable")
func _release_node(id: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if _gather.release(id, peer):
		_broadcast_busy(id, false, peer)


## Cliente: o servidor recusou a reserva (outro jogador chegou antes): para de bater nesse nó.
@rpc("authority", "call_remote", "reliable")
func _claim_res(id: int, ok: bool) -> void:
	if ok:
		return
	var w := get_tree().current_scene
	var p = w.get("player") if w else null
	if p is Player and is_instance_valid(p) and p.ability == GatherAction.ID:
		var n = p.ability_data.get("node")
		if n != null and is_instance_valid(n) and int(n.node_id) == id:
			p.end_ability()
			Game.notify.emit(BUSY_TEXT, CharRules.C_BAD)


@rpc("authority", "call_remote", "reliable")
func _node_busy(id: int, busy: bool) -> void:
	if busy:
		_nodes_busy[id] = true
	else:
		_nodes_busy.erase(id)


## Concessão (loot, missão, prêmio de partida). Só offline: online quem concede é o servidor
## (server_grant/server_kill/pickups) e a chamada no cliente vira erro, para achar as que ficaram para trás.
## `silent` não mostra o aviso de item ganho (o antigo add_item(..., true)). true se concedeu.
func grant(gold: int, xp: int, items: Dictionary, source: String, silent := false) -> bool:
	if Network.is_online():
		client_grant_errors += 1
		push_error("concessão no cliente online: %s (ouro %d, xp %d, itens %s)" % [source, gold, xp, items])
		return false
	if not ensure_solo():
		return false
	_store.defer_writes = source == "loot"   # loot do abate: o disco fica para o flush
	var r := _svc.grant(SOLO_ACCOUNT, gold, xp, items, source)
	_store.defer_writes = false
	if silent:
		r.events = r.events.filter(func(e: Dictionary) -> bool: return e.get("t") != "looted")
	_deliver("grant", [gold, xp, items, source], r)
	return bool(r.get("ok", false))


## Abate (XP, contagem, progresso de missão, chefe). Só offline, como grant().
func kill(kind: String, xp: int, enemy_level := 0, area := "", drops := {}) -> void:
	if Network.is_online():
		client_grant_errors += 1
		push_error("concessão no cliente online: abate de %s (xp %d)" % [kind, xp])
		return
	if not ensure_solo():
		return
	_store.defer_writes = true   # o disco fica para o flush (ver FileCharStore.defer_writes)
	var r := _svc.kill(SOLO_ACCOUNT, kind, xp, enemy_level, 0, area, drops)
	_store.defer_writes = false
	_deliver("kill", [kind, xp], r)


## Começo de uma partida no solo: abre o registro (runs) e devolve o run_id. Online não faz nada (0): quem
## registra é o servidor.
func run_start(mode: String) -> int:
	if Network.is_online() or not ensure_solo():
		return 0
	return _svc.start_run(mode, [SOLO_ACCOUNT])


## Fim de uma partida no solo: concede os Ecos (CharacterService.finish_player), fecha o registro da partida
## (vale para o recorde) e entrega o estado. Devolve os Ecos ganhos. Online não faz nada (0).
func run_finish(run_id: int, mode: String, reached: int, gold: int, xp: int, items: Dictionary, build := {}) -> int:
	if Network.is_online() or not ensure_solo():
		return 0
	var r := _svc.finish_player(run_id, SOLO_ACCOUNT, mode, reached, gold, xp, items, build)
	if r.ok and run_id > 0:
		_svc.close_run(run_id, reached, {})
	_deliver("run_finish", [run_id, mode, reached], r)
	if not r.ok:
		return 0
	Hub.refresh_solo()   # recorde novo no quadro da vila (online quem avisa é o servidor)
	for e in r.events:
		if e.get("t") == "ecos":
			return int(e.get("n", 0))
	return 0


## Solo: recorde de cada modo ({"horde": {"reached", "names"}}). Online {} (Hub.records).
func records() -> Dictionary:
	if Network.is_online() or not ensure_solo():
		return {}
	return _svc.records()


## Recorde de partida (horde_best/city_best) no personagem solo. Online só no espelho: o servidor grava
## (CharacterService.set_record) e manda o estado.
func set_record(key: String, value) -> void:
	if not (key in ["horde_best", "city_best"]):
		return
	Game.flags[key] = value
	if Network.is_online() or not ensure_solo():
		return
	var s := _svc.load_or_create(SOLO_ACCOUNT)
	s.flags[key] = value
	_svc.save(SOLO_ACCOUNT)


## Cliente online, servidor em --test: pede ouro de teste (resposta como op "test_gold").
func request_test_gold(amount: int) -> void:
	if not Network.is_client():
		return
	_seq += 1
	_pending[_seq] = {"op": "test_gold", "args": [amount]}
	_grant_test_gold.rpc_id(1, _seq, amount)


## Cliente online, servidor em --test: pede Ecos de teste (resposta como op "test_ecos").
func request_test_ecos(amount: int) -> void:
	if not Network.is_client():
		return
	_seq += 1
	_pending[_seq] = {"op": "test_ecos", "args": [amount]}
	_grant_test_ecos.rpc_id(1, _seq, amount)


## Cliente online, servidor em --test: pede itens de teste (resposta como op "test_items").
func request_test_items(items: Dictionary) -> void:
	if not Network.is_client():
		return
	_seq += 1
	_pending[_seq] = {"op": "test_items", "args": [items]}
	_grant_test_items.rpc_id(1, _seq, items)


func pending_count() -> int:
	return _pending.size()


## Cliente saiu do servidor (Network.leave): pedidos sem resposta falham com "sem_conexao" (as UIs
## que esperam não ficam travadas) e o solo é recarregado do save solo na próxima vez (nunca roda
## sobre o estado que veio do servidor).
func client_reset() -> void:
	var waiting := _pending
	_pending = {}
	for seq in waiting:
		_finish(str(waiting[seq].op), waiting[seq].args, false, "sem_conexao", [], {})
	_solo_loaded = false
	_nodes_busy.clear()


# ================================================================ vida, mana e posição
## Combate é do cliente: vida/mana/posição vão ao serviço de tempos em tempos e ao trocar de zona.
func report_vitals(pos: Vector3, yaw: float) -> void:
	if Network.is_client():
		if multiplayer.multiplayer_peer == null or \
				multiplayer.multiplayer_peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
			return
		_econ_report.rpc_id(1, Game.hp, Game.mp, pos, yaw, Game.fury)
		reports_sent += 1
	elif not Network.is_online() and _solo_loaded and _svc != null:
		_svc.report(SOLO_ACCOUNT, SOLO_SESSION, Game.hp, Game.mp, pos, yaw, Game.fury)
		_svc.save(SOLO_ACCOUNT)
		reports_sent += 1


## F5 offline: grava vida e posição (o resto já foi gravado a cada pedido). Online não faz nada.
func quick_save(pos: Vector3, yaw: float) -> bool:
	if Network.is_online():
		return false
	if Game.run_mods.get("active", false):
		Game.notify.emit("Não é possível salvar durante o desafio.", Color(1, 0.6, 0.5))
		return false
	if not ensure_solo():
		Game.notify.emit("Falha ao salvar!", Color(1, 0.4, 0.4))
		return false
	report_vitals(pos, yaw)
	Game.notify.emit("Jogo salvo.", Color(0.7, 1.0, 0.7))
	return true


## F9 offline: relê o personagem do save solo e recomeça Valdoria nele. Online não faz nada.
func quick_load() -> bool:
	if Network.is_online() or not has_solo():
		return false
	if not reload_solo():
		return false
	Game.reset_run_mods()
	get_tree().paused = false
	Loading.go(Game.WORLD_SCENE)
	return true


func _physics_process(delta: float) -> void:
	if Network.is_server():
		# relatórios só mexem no cache: a gravação é do servidor, em lote, não a cada pedido do cliente
		_flush_t -= delta
		if _flush_t <= 0.0:
			_flush_t = FLUSH_EVERY
			if Network.characters != null:
				Network.characters.flush_dirty()
		_purge_t -= delta
		if _purge_t <= 0.0:
			_purge_t = PURGE_EVERY
			pickups.purge_expired()
		_claim_sweep_t -= delta
		if _claim_sweep_t <= 0.0:
			_claim_sweep_t = CLAIM_SWEEP
			for id in _gather.expire_claims(now()):
				_broadcast_busy(id, false)
		return
	# solo: o abate e o loot adiam a escrita no disco; aqui ela acontece no máximo a cada SOLO_FLUSH s
	if _store != null and _store.has_pending():
		_solo_flush_t -= delta
		if _solo_flush_t <= 0.0:
			_solo_flush_t = SOLO_FLUSH
			_store.flush()
	# solo: relatório periódico (online o Network cuida, com o mesmo intervalo)
	if Network.is_online() or not _solo_loaded:
		return
	_report_t -= delta
	if _report_t > 0.0:
		return
	_report_t = Network.autosave_interval
	var w := get_tree().current_scene
	if w == null or w.get("role") != null or Game.run_mods.get("active", false):
		return
	var p = w.get("player")
	if p is Player and is_instance_valid(p) and not p.dead:
		report_vitals(p.global_position, p.model.rotation.y)


## Saindo do jogo (fechar a janela ou quit): escreve o abate/loot que ainda estava só na memória.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		if _store != null:
			_store.flush()


# ================================================================ solo (user://solo_character.json)
## Abre o armazenamento local e carrega o personagem solo no Game (se ainda não estiver carregado).
func ensure_solo() -> bool:
	if _solo_loaded and _svc != null:
		return true
	return start_solo()


## Abre o save solo e aplica o personagem salvo (vida, mana e posição inclusive).
func start_solo(choose_class := true) -> bool:
	if not _open_store():
		return false
	if Balance.from_server:
		Balance.reload_local()   # o solo usa as tabelas da versão, não as do último servidor
	if _svc != null:
		_svc.save(SOLO_ACCOUNT)
	_svc = CharacterService.new(_store, Balance.tables, now)
	_svc.set_session(SOLO_ACCOUNT, SOLO_SESSION)
	var s := _svc.load_or_create(SOLO_ACCOUNT)
	_solo_loaded = true
	Game.apply_state(s.to_dict(), true)
	if choose_class:
		Game.auto_choose_class()
	return true


## Fecha o armazenamento e o serviço e abre tudo de novo a partir do arquivo (F9 e testes de persistência).
func reload_solo() -> bool:
	if _svc != null:
		_svc.save(SOLO_ACCOUNT)
	_svc = null
	_solo_loaded = false
	if _store != null:
		_store.close()
		_store = null
	return start_solo()


## Existe personagem solo salvo neste PC?
func has_solo() -> bool:
	if not _open_store():
		return false
	return _store.load_char(SOLO_ACCOUNT) is Dictionary


## "Nível 3 — 2026-11-13 18:20:05" do personagem solo ("" se não houver).
func solo_info() -> String:
	if not _open_store():
		return ""
	var d = _store.load_char(SOLO_ACCOUNT)
	if not (d is Dictionary):
		return ""
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	return "Nível %d — %s" % [int(d.get("level", 1)),
		Time.get_datetime_string_from_unix_time(int(d.get("updated_at", 0)) + bias, true)]


## "Novo jogo": apaga o personagem solo (o menu pergunta antes) e começa um novo.
func reset_solo() -> bool:
	if not _open_store():
		return false
	if _svc != null:
		_svc.unload(SOLO_ACCOUNT)
	_svc = null
	_solo_loaded = false
	var ok := _store.delete_char(SOLO_ACCOUNT)
	if not ok:
		push_error("Econ: não apagou o personagem solo: %s" % _store.last_error)
	return start_solo() and ok


func _open_store() -> bool:
	if _store != null:
		return true
	_store = FileCharStore.new(solo_save_path)
	if _wipe_on_open:
		_wipe_on_open = false
		_store.remove_files()   # personagem, temporário e registro da economia
	return true


## Demos de screenshot (`--farmdemo`/`--geardemo`/`--weapon=`): personagem novo num arquivo à parte,
## apagado a cada vez (não mexe no save solo). Chamado pelo Game antes do _ready deste autoload.
func start_scratch_solo(path: String, choose_class := true) -> bool:
	if _store != null:
		_store.close()
		_store = null
	_svc = null
	_solo_loaded = false
	solo_save_path = path
	_wipe_on_open = true
	return start_solo(choose_class)


# ================================================================ entrega do resultado
## Dados extras do resultado (colheita) viram eventos, que é o que atravessa a rede.
static func events_of(r: Dictionary) -> Array:
	var ev: Array = r.get("events", []).duplicate()
	if r.has("harvest"):
		var h: Dictionary = r.harvest.duplicate()
		h["t"] = "harvest"
		ev.append(h)
	return ev


func _deliver(op: String, args: Array, r: Dictionary) -> void:
	_finish(op, args, bool(r.get("ok", false)), str(r.get("err", "")), events_of(r), r.get("state", {}))


func _finish(op: String, args: Array, ok: bool, err: String, events: Array, state: Dictionary) -> void:
	if not state.is_empty():
		Game.apply_state(state)
	Game.apply_events(events)
	Game.after_op(op, args, ok, events)
	done.emit(op, args, ok, err, events)
	result.emit(op, ok, err)


# ================================================================ servidor
## Tabelas de balanceamento, uma vez por conexão, no _register (a tela de seleção mostra classes antes de
## existir personagem). É a única cópia: o _enter_world vem depois, na mesma conexão e no mesmo canal
## confiável, então o cliente já tem as tabelas quando chega o estado inicial. Trocar de personagem e reconectar
## abrem uma conexão nova, que passa de novo pelo _register.
func server_send_balance(peer: int) -> void:
	_balance.rpc_id(peer, _balance_wire())


## Logo antes do _accepted: o estado inicial (o cliente aplica antes de trocar de cena). As tabelas já foram no
## _register desta conexão (server_send_balance).
func server_send_initial(peer: int, char_id: int) -> void:
	var s := Network.characters.load_or_create(char_id)
	_econ_res.rpc_id(peer, 0, true, "", [], s.to_dict())


## Servidor: o argumento do _balance, no formato de sempre (as tabelas codificadas com BalanceTables.encode), mas
## com `items` só nos itens-base: o cliente refaz as variantes de qualidade e de afixo no from_dict
## (BalanceTables.balance_wire). Uma vez, aqui, confere que o cliente fica com o mesmo resultado que teria com as
## tabelas inteiras; se não ficar, vão as tabelas inteiras, como antes. Montado só na primeira vez e quando
## Balance.tables passa a ser outra instância; nas outras conexões é o mesmo Dictionary. Depois de montado, o
## payload é tratado como imutável: não modifique o Dictionary em cache, porque ele é reenviado a cada conexão
## (nada impede a escrita; é uma convenção). A auditoria do Passo 4B não achou nenhum caminho de escrita no
## servidor atual. A invalidação continua só pela identidade da instância de Balance.tables: uma mudança dentro
## da mesma instância não refaz o cache. (O RPC ainda serializa o argumento a cada envio; isso não muda aqui.)
func _balance_wire() -> Dictionary:
	if _balance_wire_src != Balance.tables:
		_balance_wire_cache = BalanceTables.balance_wire(Balance.tables)
		_balance_wire_src = Balance.tables
	return _balance_wire_cache


## Servidor, na subida (Network.start_server), antes de abrir a porta UDP: monta e valida o payload do _balance
## (~0,25 s com os dados atuais) para nenhum _register pagar isso. O _register só reaproveita (_balance_wire);
## se Balance.tables trocar de instância depois, o _balance_wire refaz como antes.
func server_prepare_balance() -> Dictionary:
	return _balance_wire()


## Servidor: o peer saiu (esquece o relógio do relatório).
func server_peer_gone(peer: int) -> void:
	_last_report.erase(peer)
	_req_limit.forget(peer)
	_claim_limit.forget(peer)
	pickups.drop_peer(peer)
	for id in _gather.release_owner(peer):
		_broadcast_busy(id, false, peer)


## Servidor: o peer trocou de zona; o loot que ficou no chão da zona antiga some (o cliente já trocou de cena).
## Sair de Valdoria leva junto o loot da Horda (a partida acontece dentro dela).
func server_peer_zone_left(peer: int, old_zone: String) -> void:
	pickups.drop_peer(peer, old_zone)
	if old_zone == "world":
		pickups.drop_peer(peer, "horde")
		for id in _gather.release_owner(peer):
			_broadcast_busy(id, false, peer)


## Conta do peer (0 se não está no jogo).
func account_of(peer: int) -> int:
	return int(Network.players[peer].get("account", 0)) if Network.players.has(peer) else 0


## Personagem com que o peer está jogando (0 se não está no jogo). É a chave do CharacterService.
func char_of(peer: int) -> int:
	return int(Network.players[peer].get("char", 0)) if Network.players.has(peer) else 0


## Servidor: manda ao peer o estado e os eventos de uma concessão (resposta sem pedido, seq PUSH_SEQ).
func server_push(peer: int, r: Dictionary, extra_events: Array = []) -> void:
	if not Network.is_server() or not Network.players.has(peer):
		return
	_econ_res.rpc_id(peer, PUSH_SEQ, bool(r.get("ok", false)), str(r.get("err", "")),
		events_of(r) + extra_events, r.get("state", {}))


## Servidor: concede ao personagem do peer e avisa o cliente. `account` > 0 serve para quem já saiu da
## lista de jogadores (desconexão no meio da partida): aí só grava. `silent` tira os avisos de item.
func server_grant(peer: int, gold: int, xp: int, items: Dictionary, source: String, char_id := 0,
		silent := false, extra_events: Array = []) -> Dictionary:
	if char_id <= 0:
		char_id = char_of(peer)
	if char_id <= 0 or Network.characters == null:
		return {"ok": false, "err": "sem_sessao", "events": [], "state": {}}
	var r := Network.characters.grant(char_id, gold, xp, items, source)
	if silent:
		r.events = r.events.filter(func(e: Dictionary) -> bool: return e.get("t") != "looted")
	server_push(peer, r, extra_events)
	return r


## Servidor: abate (XP, contagem, missões, chefe) no personagem do peer.
func server_kill(peer: int, kind: String, xp: int, enemy_level := 0, group_level := 0, area := "",
		drops := {}) -> Dictionary:
	var char_id := char_of(peer)
	if char_id <= 0 or Network.characters == null:
		return {"ok": false, "err": "sem_sessao", "events": [], "state": {}}
	var r := Network.characters.kill(char_id, kind, xp, enemy_level, group_level, area, drops)
	server_push(peer, r)
	return r


## Servidor: recorde de partida no personagem (só sobe) e avisa o cliente.
func server_record(peer: int, key: String, value, char_id := 0) -> void:
	if char_id <= 0:
		char_id = char_of(peer)
	if char_id <= 0 or Network.characters == null:
		return
	var r := Network.characters.set_record(char_id, key, value)
	if r.ok:
		server_push(peer, r)


## Servidor: um pickup no chão só para o peer (o cliente cria o nó e pede a coleta pelo net_id).
## Um pickup por coisa: ouro sozinho ou um item com a quantidade (como os nós do solo).
func server_spawn_pickup(peer: int, zone: String, pos: Vector3, gold: int, items: Dictionary) -> int:
	if not Network.players.has(peer) or (gold <= 0 and items.is_empty()):
		return 0
	var id := pickups.spawn(peer, zone, pos, gold, items)
	_pickup_spawned.rpc_id(peer, id, gold, items, pos)
	return id


## Servidor: sorteio do loot de um inimigo (LootRules) para um jogador (um sorteio por jogador). O ouro e os
## itens entram direto no personagem (sem pickup no chão) e o cliente vê o espólio voando até ele (_loot_fx).
## Devolve o que saiu da tabela do monstro (antes da troca por classe), para o bestiário.
func server_drop_loot(peer: int, kind: String, pos: Vector3, zone := "world", level := 0, elite := false,
		chief := false) -> Dictionary:
	var cls := ""
	var char_id := char_of(peer)
	if char_id > 0 and Network.characters != null:
		cls = Network.characters.load_or_create(char_id).char_class
	var boss: bool = Balance.tables.get_table("enemies").get(kind, {}).get("boss", false) or chief
	var extra := DungeonRules.extra_loot(Balance.tables, Regions.region_at(pos), boss)
	var loot := LootRules.roll(Balance.tables, kind, _loot_rng, cls, level, elite, extra)
	var gold := int(loot.gold)
	var items: Dictionary = loot.items
	if (gold > 0 or not items.is_empty()) and Network.players.has(peer):
		var r := server_grant(peer, gold, 0, items, "horde_run" if zone == "horde" else "loot", char_id)
		if r.ok:
			_loot_fx.rpc_id(peer, pos, gold, items)
	return loot.get("rolled", {})


func _sender_char() -> int:
	if not Network.is_server() or Network.characters == null:
		return 0
	var id := multiplayer.get_remote_sender_id()
	return int(Network.players[id].get("char", 0)) if Network.players.has(id) else 0


## Pedido sem sessão (ainda não aceito, já derrubado): responde a falha para o cliente não ficar esperando.
func _reply_no_session(seq: int) -> void:
	if Network.is_server():
		_econ_res.rpc_id(multiplayer.get_remote_sender_id(), seq, false, "sem_sessao", [], {})


@rpc("any_peer", "call_remote", "reliable")
func _econ_req(seq: int, op: String, args: Array) -> void:
	var char_id := _sender_char()
	if char_id <= 0:
		_reply_no_session(seq)
		return
	var peer := multiplayer.get_remote_sender_id()
	if not _req_limit.allow(peer, Time.get_ticks_msec() / 1000.0):
		_econ_res.rpc_id(peer, seq, false, "devagar", [], {})
		return
	var r := Network.characters.apply(char_id, op, args)
	_econ_res.rpc_id(multiplayer.get_remote_sender_id(), seq, r.ok, r.err, events_of(r), r.state)
	if r.ok and op in ["enchant", "equip", "unequip", "choose_class"]:
		Network.server_refresh_look(peer)   # o brilho que os outros veem acompanha o que foi gravado
	# título novo: os outros jogadores veem acima do nome
	if r.ok and op == "set_title":
		Network.server_refresh_title(peer)


## Só atualiza o cache (CharacterService.report); grava no próximo pedido, na saída ou no flush periódico.
## Um relatório por segundo por peer, no máximo (os legítimos vêm a cada autosave ou troca de zona).
@rpc("any_peer", "call_remote", "reliable")
func _econ_report(hp: float, mp: float, pos: Vector3, yaw: float, fury: float) -> void:
	var char_id := _sender_char()
	if char_id <= 0:
		return
	var peer := multiplayer.get_remote_sender_id()
	var now_ms := Time.get_ticks_msec()
	if _last_report.has(peer) and now_ms - int(_last_report[peer]) < REPORT_MIN_MS:
		return
	_last_report[peer] = now_ms
	Network.characters.report(char_id, peer, hp, mp, pos, yaw, fury)


## Só com o servidor em --test (net_test): ouro para os testes de compra.
@rpc("any_peer", "call_remote", "reliable")
func _grant_test_gold(seq: int, amount: int) -> void:
	var char_id := _sender_char()
	if char_id <= 0:
		_reply_no_session(seq)
		return
	var r := Network.characters.grant_test_gold(char_id, amount, _test_server)
	_econ_res.rpc_id(multiplayer.get_remote_sender_id(), seq, r.ok, r.err, events_of(r), r.state)


## Só com o servidor em --test (net_test): Ecos para os testes de passiva e doação.
@rpc("any_peer", "call_remote", "reliable")
func _grant_test_ecos(seq: int, amount: int) -> void:
	var char_id := _sender_char()
	if char_id <= 0:
		_reply_no_session(seq)
		return
	var r := Network.characters.grant_test_ecos(char_id, amount, _test_server)
	_econ_res.rpc_id(multiplayer.get_remote_sender_id(), seq, r.ok, r.err, events_of(r), r.state)


## Só com o servidor em --test (net_test): materiais para o teste de encantamento.
@rpc("any_peer", "call_remote", "reliable")
func _grant_test_items(seq: int, items: Dictionary) -> void:
	var char_id := _sender_char()
	if char_id <= 0:
		_reply_no_session(seq)
		return
	var r := Network.characters.grant_test_items(char_id, items, _test_server)
	_econ_res.rpc_id(multiplayer.get_remote_sender_id(), seq, r.ok, r.err, events_of(r), r.state)


## Modo admin: com AdminRules.OPEN_TO_ALL qualquer conta; senão só contas em ADMIN_USERS
## (Network.players[peer].admin, vindo do AccountStore).
@rpc("any_peer", "call_remote", "reliable")
func _admin_req(seq: int, on: bool) -> void:
	var char_id := _sender_char()
	if char_id <= 0:
		_reply_no_session(seq)
		return
	var peer := multiplayer.get_remote_sender_id()
	var allowed := AdminRules.OPEN_TO_ALL or bool(Network.players.get(peer, {}).get("admin", false))
	if allowed:
		print("[server] modo admin %s: %s" % ["ligado" if on else "desligado", Network.players[peer].get("name", "?")])
	var r := Network.characters.set_admin(char_id, on, allowed)
	_econ_res.rpc_id(peer, seq, r.ok, r.err, events_of(r), r.state)


## Modo admin: adicionar item. Quem pode é quem conseguiu ligar o modo admin (ver _admin_req); com ele
## desligado a regra recusa.
@rpc("any_peer", "call_remote", "reliable")
func _admin_give_req(seq: int, id: String, qty: int) -> void:
	var char_id := _sender_char()
	if char_id <= 0:
		_reply_no_session(seq)
		return
	var peer := multiplayer.get_remote_sender_id()
	var r := Network.characters.admin_give(char_id, id, qty)
	if r.ok:
		print("[server] admin adicionou %d x %s: %s" % [qty, id, Network.players[peer].get("name", "?")])
	_econ_res.rpc_id(peer, seq, r.ok, r.err, events_of(r), r.state)


## Coleta de um pickup do servidor: confere dono, se já foi pego, validade e distância (última posição
## recebida do jogador, na mesma zona) e concede. Loot da Horda conta para o resumo da partida.
@rpc("any_peer", "call_remote", "reliable")
func _claim_pickup(seq: int, net_id: int) -> void:
	var char_id := _sender_char()
	if char_id <= 0:
		_reply_no_session(seq)
		return
	var peer := multiplayer.get_remote_sender_id()
	if not _claim_limit.allow(peer, Time.get_ticks_msec() / 1000.0):
		_econ_res.rpc_id(peer, seq, false, "devagar", [], {})
		return
	var zone := pickups.zone_of(net_id)
	var pos: Vector3 = Network.last_pos.get(peer, Vector3.INF)
	# a Horda acontece dentro de Valdoria (mesmas coordenadas)
	if Network.zone_of(peer) != ("world" if zone == "horde" else zone):
		pos = Vector3.INF
	var c := pickups.claim(net_id, peer, pos)
	if not c.ok:
		_econ_res.rpc_id(peer, seq, false, str(c.err), [], {})
		return
	var horde := zone == "horde"
	var r := Network.characters.grant(char_id, int(c.gold), 0, c.items, "horde_run" if horde else "loot")
	if not r.ok:
		# não concedeu (erro no banco): o pickup volta ao chão, o cliente pode tentar de novo
		pickups.restore(net_id, c.entry)
		_econ_res.rpc_id(peer, seq, false, str(r.err), [], {})
		return
	if horde and Network.horde_run != null and is_instance_valid(Network.horde_run):
		Network.horde_run.server_note_gain(peer, int(c.gold), c.items)
	_econ_res.rpc_id(peer, seq, r.ok, r.err, events_of(r), r.state)


## Coleta de um veio de Valdoria: confere zona, distância (última posição recebida do jogador) e o tempo
## de volta do veio para aquela conta, e concede o material.
@rpc("any_peer", "call_remote", "reliable")
func _gather_node(seq: int, id: int) -> void:
	var char_id := _sender_char()
	if char_id <= 0:
		_reply_no_session(seq)
		return
	var peer := multiplayer.get_remote_sender_id()
	if not _claim_limit.allow(peer, Time.get_ticks_msec() / 1000.0):
		_econ_res.rpc_id(peer, seq, false, "devagar", [], {})
		return
	var pos: Vector3 = Network.last_pos.get(peer, Vector3.INF)
	if Network.zone_of(peer) != "world":
		pos = Vector3.INF   # fora de Valdoria não há veios
	var g := _gather.gather(Balance.tables, char_id, id, pos, now(), peer)
	if not g.ok:
		_econ_res.rpc_id(peer, seq, false, str(g.err), _gather_refusal(g.err), {})
		return
	var r := Network.characters.gather(char_id, g)
	if not r.ok:
		_gather.undo(char_id, id)
	else:
		# o nó é do mundo: some para todo mundo em Valdoria até voltar
		var secs := float(WorldHarvest.node_def(Balance.tables, id).get("respawn", 60.0))
		for pid in Network.zone_peers("world"):
			if pid != peer:
				_node_gone.rpc_id(pid, id, secs)
	_econ_res.rpc_id(peer, seq, r.ok, r.err, events_of(r), r.state)


## Servidor: quem acabou de entrar em Valdoria recebe os nós que estão esgotados agora (e quanto falta para voltarem).
func server_send_depleted(peer: int) -> void:
	var d := _gather.depleted(now())
	if not d.is_empty():
		_nodes_depleted.rpc_id(peer, d)
	for id in _gather.claims(now()):
		_node_busy.rpc_id(peer, id, true)   # nós em que alguém está batendo agora


## Cliente: outro jogador coletou o nó `id`; ele volta em `secs` segundos.
@rpc("authority", "call_remote", "reliable")
func _node_gone(id: int, secs: float) -> void:
	_mark_node_down(id, secs)


@rpc("authority", "call_remote", "reliable")
func _nodes_depleted(d: Dictionary) -> void:
	for id in d:
		_mark_node_down(int(id), float(d[id]))


func _mark_node_down(id: int, secs: float) -> void:
	_nodes_down[id] = Time.get_ticks_msec() / 1000.0 + secs
	_nodes_busy.erase(id)
	var w := get_tree().current_scene
	if w and "resource_by_id" in w:
		var n = w.resource_by_id.get(id)
		if n != null and is_instance_valid(n):
			n.deplete(secs)


## Segundos até o nó `id` voltar, se outro jogador o esgotou (0 = de pé).
func node_down_for(id: int) -> float:
	if not _nodes_down.has(id):
		return 0.0
	var left := float(_nodes_down[id]) - Time.get_ticks_msec() / 1000.0
	if left <= 0.0:
		_nodes_down.erase(id)
		return 0.0
	return left


# ================================================================ cliente
@rpc("authority", "call_remote", "reliable")
func _balance(tables: Dictionary) -> void:
	Balance.apply(BalanceTables.decode(tables), true)


## seq 0 = estado inicial (na aceitação): aplica tudo, vida/mana/posição inclusive.
@rpc("authority", "call_remote", "reliable")
func _econ_res(seq: int, ok: bool, err: String, events: Array, state: Dictionary) -> void:
	if seq == 0:
		Game.apply_state(state, true)
		Game.auto_choose_class()
		return
	if seq == PUSH_SEQ:
		# concessão do servidor (abate, loot, prêmio): estado novo + eventos, sem pedido pendente
		_finish("push", [], ok, err, events, state)
		return
	var req: Dictionary = _pending.get(seq, {"op": "", "args": []})
	_pending.erase(seq)
	_finish(str(req.op), req.args, ok, err, events, state)


## Servidor → dono: o espólio de um abate, já no inventário: só o efeito (LootFx) e o aviso do ouro.
@rpc("authority", "call_remote", "reliable")
func _loot_fx(pos: Vector3, gold: int, items: Dictionary) -> void:
	show_loot(pos, gold, items)


## Cliente/solo: o espólio que acabou de entrar no inventário saltando de `pos` até o jogador, e o ouro no
## HUD (os itens já avisam pelo evento "looted" da concessão).
func show_loot(pos: Vector3, gold: int, items: Dictionary, parent: Node = null) -> void:
	if gold > 0:
		Game.gold_looted.emit(gold)
	var w := parent
	if w == null or not is_instance_valid(w):
		w = Network.world if Network.world != null and is_instance_valid(Network.world) else get_tree().current_scene
	if w != null and DisplayServer.get_name() != "headless":
		LootFx.play(w, pos, gold, items)


## Servidor → dono: pickup novo no chão (ouro ou um item). O nó pede a coleta com request("claim_pickup").
@rpc("authority", "call_remote", "reliable")
func _pickup_spawned(net_id: int, gold: int, items: Dictionary, pos: Vector3) -> void:
	var w := Network.world
	if w == null or not is_instance_valid(w):
		return
	# na Horda o loot fica dentro da partida (some com ela)
	var parent: Node = w
	var sv = w.get("survival")
	if sv != null and is_instance_valid(sv) and sv.get("role") == "client":
		parent = sv
	if gold > 0:
		PICKUP.spawn(parent, "", gold, pos, net_id)
		return
	for id in items:
		if ItemDB.ITEMS.has(str(id)):
			PICKUP.spawn(parent, str(id), int(items[id]), pos, net_id)
		return

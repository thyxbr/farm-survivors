extends Node
## Multiplayer: servidor dedicado (headless) + clientes, via ENet (UDP).
##
## Servidor:  godot --headless --path . -- --server [--port=7777] [--http-port=8080] [--db=user://server.db]
## Cliente:   menu principal → Multiplayer → Entrar (login pela API HTTP; o ENet recebe o token da sessão).
##
## Modelo: o servidor é dono dos inimigos (IA, vida, morte) e do personagem de cada conta (ouro, itens,
## XP, equipamento, missões, horta — no banco, pelo CharacterService; os pedidos passam pelo autoload Econ).
## O cliente é dono do combate (movimento, vida/mana) e envia a posição ~20x/s.
## As RPCs deste autoload ficam como estão (o id de cada uma segue a ordem alfabética e o _register
## precisa do mesmo id para clientes antigos); as RPCs novas moram no Econ.
##
## Desafio da Horda em grupo: quem entra no portal abre uma fila (HORDE_LOBBY_TIME s) e todos os
## outros jogadores recebem o convite. Quem aceita entra junto na mesma arena: o servidor cria um
## survival_mode com role "server" (rodadas, spawn, abates) e cada cliente um com role "client".

signal join_failed(reason: String)
signal players_changed
## Cliente: chegou a lista de personagens da conta (tela de seleção). `created` = id recém-criado (0 = nenhum).
signal char_list_changed(list: Array, created: int, err: String)
## Cliente: a fila do Desafio da Horda mudou (convite novo, alguém aceitou, fila fechou).
signal horde_changed
## Cliente: mensagem de chat (nome vazio = aviso do servidor).
signal chat_received(from: String, text: String)

const DEFAULT_PORT := 7777
## Endereço sugerido no menu "Entrar". Troque pelo IP/domínio do seu servidor antes de exportar.
const DEFAULT_ADDRESS := "infra-farm-survivors.yy2dhi.easypanel.host"
const MAX_PLAYERS := 8
const SEND_RATE := 20.0
const CONNECT_TIMEOUT := 8.0
const WORLD_SCENE := "res://scenes/world.tscn"
const PLAYER := preload("res://scripts/player/player.gd")
const ENEMY := preload("res://scripts/enemies/enemy.gd")
const FIREBALL := preload("res://scripts/player/fireball.gd")
const UPG := preload("res://scripts/survival/upgrades.gd")

const STATES := ["idle", "wander", "chase", "return", "attack", "dead", "burrow"]
const ATTACK_KINDS := ["swing", "lunge", "slam", "shoot", "fuse", "cast", "web", "tongue", "throw", "emerge", "quake", "rockfall", "acid_rain",
	"roots", "sprouts", "spores",   # Espinheira (no fim: os índices de antes não mudam)
	"hammer", "vent", "rune_shield",   # Forjador Rúnico
	"volley", "voids", "mirage", "collapse",   # Arauto do Abismo (AbyssRules.KINDS)
	"breath", "icicles", "blizzard"]   # Sentinela da Nevasca
const SNAP_STRIDE := 11   # id, x, y, z, yaw, hp, state, attack_timer, attack_kind, flags, status (StatusRules.BITS)
## Tempo da fila do Desafio da Horda (cai para HORDE_LOBBY_ALL quando todos já responderam).
const HORDE_LOBBY_TIME := 15.0
const HORDE_LOBBY_ALL := 3.0
## Quem aceitou o convite ainda carregando Valdoria: a partida espera por ele de HORDE_TRAVEL_STEP em
## HORDE_TRAVEL_STEP segundos, até HORDE_TRAVEL_WAIT no total; quem não chegou fica fora.
const HORDE_TRAVEL_WAIT := 12.0
const HORDE_TRAVEL_STEP := 0.5
## Chat: tamanho máximo da mensagem e limite de mensagens por janela de tempo (anti-spam).
const CHAT_MAX := 120
const CHAT_BURST := 5
const CHAT_WINDOW := 6.0

enum Mode { OFFLINE, SERVER, CLIENT }

var mode := Mode.OFFLINE
var port := DEFAULT_PORT
## peer_id -> {"name": String (nome da conta), "account": int, "char": int (personagem), "admin": bool, "look": Dictionary (espaço -> item),
## "ready": bool, "zone": String}
var players := {}
var my_name := ""
## Personagens por conta (tela de seleção; cabem em volta da fogueira).
const MAX_CHARACTERS := 4
const CHAR_SELECT_SCENE := "res://scenes/char_select.tscn"
## Cliente: token da sessão (do Auth.login) mandado no _register.
var my_token := ""
## Cliente: endereço da última conexão (join), para voltar à seleção de personagem (rejoin).
var my_address := ""
## Mensagem mostrada no menu principal depois de uma desconexão.
var last_error := ""
var world: Node = null
var enemies := {}         # net_id -> Enemy (servidor: reais; cliente: réplicas)
var remote_players := {}  # peer_id -> Player (réplica)
## Servidor: última posição recebida de cada jogador na zona atual (coleta de pickups confere a distância).
var last_pos := {}        # peer_id -> Vector3
var _last_heal := {}      # peer_id -> instante (s) da última Cura de healer aceita
var _last_ally := {}      # peer_id -> {id da habilidade: instante (s)} do último buff em aliados aceito

## Servidor: banco SQLite, contas e API HTTP de login (abertos em start_server).
var db: Db = null
var accounts: AccountStore = null
var auth_http: AuthHttp = null
## Servidor: personagens das contas (sessão = peer id do ENet).
var characters: CharacterService = null
var http_port := 0
var db_path := ""
var admin_users := PackedStringArray()

var _next_enemy_id := 1
## Servidor com `--metrics=<arquivo>`: instrumentação (scripts/server/server_metrics.gd); null = desligada.
var metrics: Node = null
## Servidor: área de interesse dos monstros (Etapa 2, Passo 2; scripts/server/enemy_interest.gd). Cada jogador
## recebe spawn, snapshot, acerto, morte e sumiço só dos monstros do conjunto dele, decidido aqui. null =
## desligada (`--aoi=off`, para comparar): todos recebem todos os monstros, como antes.
## Raios, célula e frequência são hipóteses, ajustáveis por `--aoi-cell=`, `--aoi-enter=`, `--aoi-exit=`,
## `--aoi-combat=`, `--aoi-hz=` e `--aoi-jump=` (ver docs/mundo/etapa2/PASSO_2_AOI_MONSTROS.md).
var aoi: EnemyInterest = null
## Com --metrics e carga sintética: os conjuntos das réplicas sintéticas (não são peers: nada é mandado, só
## contado), na mesma grade do `aoi`, para medir o custo da AOI com mais de MAX_PLAYERS.
var _aoi_synth: EnemyInterest = null
var aoi_hz := 5.0
## Observador fora de ±AOI_MAX_COORD m não tem conjunto (o mundo de hoje fica dentro de ±1.100 m).
const AOI_MAX_COORD := 100000.0
## Salto de posição (m) entre dois estados que conta como teleporte: o conjunto é refeito no mesmo quadro.
var aoi_jump := 30.0
## `--aoi-debug`: imprime cada mudança de conjunto (diagnóstico; desligado por padrão).
var aoi_debug := false
var _aoi_t := 0.0
var _aoi_dirty := {}      # peer -> true: refazer o conjunto já (entrou no mundo ou saltou de lugar)
var snapshots_received := 0
var _stats_t := 0.0
var _snapshots_sent := 0
var _snap_t := 0.0
var _connect_t := 0.0
## Segundos entre os saves automáticos do cliente (--autosave=N nos testes).
var autosave_interval := 120.0
var _autosave_t := 120.0
var _pending := {}        # servidor: peer_id -> segundos até expulsar quem não se registrou
var _chat_log := {}       # servidor: peer_id -> [instantes das últimas mensagens]
var _shut_down := false   # servidor: personagens já gravados na saída

## Servidor: contas logadas que ainda estão na tela de seleção de personagem (fora de `players`).
## peer_id -> {"name", "account", "admin"}
var _selecting := {}
## Cliente: personagens da conta (o último _char_list do servidor).
var char_list: Array = []
## Cliente: nome da conta logada (vem com a lista de personagens; no jogo aparece o nome do herói).
var account_name := ""
## Cliente: id do personagem que o servidor acabou de criar (a seleção abre com ele escolhido; 0 = nenhum).
var char_created := 0

## Servidor: fila aberta {"leader": id, "members": {id: true}, "declined": {id: true}, "t": s} ou {}.
var _lobby := {}
## Servidor: partida em andamento (survival_mode com role "server").
var horde_run: Node = null
## Servidor: duração da rodada (--horde-round=SEG encurta para os testes).
var horde_round_time := 45.0
## Servidor: tempo máximo para o grupo escolher as cartas de nível (--horde-pick=SEG encurta nos testes).
var horde_pick_time := 20.0
## Força um evento em toda rodada (--horde-event=ID, para testes e screenshots; vale também offline).
var horde_force_event := ""
## Cliente: fila vista pelo servidor {"leader": nome, "members": [ids], "names": [nomes], "declined": [ids]}.
var horde_lobby := {}
## Cliente: segundos até a fila fechar (contado localmente).
var horde_lobby_t := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	var args := OS.get_cmdline_user_args()
	http_port = int(OS.get_environment("HTTP_PORT")) if OS.get_environment("HTTP_PORT") != "" else 8080
	db_path = OS.get_environment("DB_PATH") if OS.get_environment("DB_PATH") != "" else "user://server.db"
	admin_users = _split_names(OS.get_environment("ADMIN_USERS"))
	for a in args:
		if a.begins_with("--port="):
			port = int(a.substr(7))
		elif a.begins_with("--horde-round="):
			horde_round_time = maxf(3.0, float(a.substr(14)))
		elif a.begins_with("--horde-pick="):
			horde_pick_time = maxf(2.0, float(a.substr(13)))
		elif a.begins_with("--horde-event="):
			horde_force_event = a.substr(14)
		elif a.begins_with("--http-port="):
			http_port = int(a.substr(12))
		elif a.begins_with("--db="):
			db_path = a.substr(5)
		elif a.begins_with("--admins="):
			admin_users = _split_names(a.substr(9))
		elif a.begins_with("--autosave="):
			autosave_interval = maxf(1.0, float(a.substr(11)))
	if "--server" in args:
		start_server.call_deferred()


func is_online() -> bool:
	return mode != Mode.OFFLINE


func is_server() -> bool:
	return mode == Mode.SERVER


func is_client() -> bool:
	return mode == Mode.CLIENT


func version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "dev"))


# ================================================================ servidor
## "ana, bob" -> ["ana", "bob"] (sem vazios).
func _split_names(csv: String) -> PackedStringArray:
	var out := PackedStringArray()
	for n in csv.split(","):
		if n.strip_edges() != "":
			out.append(n.strip_edges())
	return out


func start_server() -> void:
	if OS.get_environment("DB_REQUIRE_MOUNT") == "1" and not _db_dir_is_mounted():
		get_tree().quit(1)
		return
	db = Db.open(db_path)
	if db == null:
		printerr("[server] não foi possível abrir o banco em %s" % db_path)
		get_tree().quit(1)
		return
	if http_port < 1 or http_port > 65535:
		printerr("[server] porta HTTP inválida: %d (use 1-65535)" % http_port)
		get_tree().quit(1)
		return
	if not Migrations.ensure_latest(db):
		printerr("[server] migração do banco %s falhou (ou o banco é de uma versão mais nova): não subo" % db_path)
		get_tree().quit(1)
		return
	accounts = AccountStore.new(db, admin_users)
	characters = CharacterService.new(SqliteCharStore.new(db), Balance.tables)
	characters.allow_reclass = "--test" in OS.get_cmdline_user_args()
	for n in accounts.missing_admins():
		var msg := "[server] aviso: admin '%s' ainda não tem conta — crie a conta antes que outro jogador registre esse nome" % n
		print(msg)
		push_warning(msg)
	auth_http = AuthHttp.new()
	auth_http.name = "AuthHttp"
	add_child(auth_http)
	if auth_http.start(http_port, accounts) == OK:
		print("[server] API de login em TCP %d (banco: %s)" % [http_port, db_path])
	else:
		get_tree().quit(1)
		return
	# tabelas de balanceamento prontas para a rede ANTES de abrir a porta UDP: montagem e validação do payload
	# do _balance ficam na subida, e nenhum _register as paga (o socket ainda não existe, ninguém conecta antes)
	var t_wire := Time.get_ticks_msec()
	var wire := Econ.server_prepare_balance()
	print("[server] tabelas para a rede prontas em %d ms (%d de %d itens no payload)" % [Time.get_ticks_msec() - t_wire,
		(wire.get("items", {}) as Dictionary).size(), Balance.tables.get_table("items").size()])
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, MAX_PLAYERS)
	if err != OK:
		printerr("[server] não foi possível abrir a porta UDP %d (erro %d)" % [port, err])
		get_tree().quit(1)
		return
	multiplayer.multiplayer_peer = peer
	mode = Mode.SERVER
	Engine.max_fps = 60
	if Array(OS.get_cmdline_user_args()).any(func(a: String) -> bool: return a.begins_with("--metrics=")):
		metrics = load("res://scripts/server/server_metrics.gd").new()
		add_child(metrics)
	_aoi_setup(OS.get_cmdline_user_args())
	print("[server] Ecos de Valdoria v%s ouvindo em UDP %d (máx. %d jogadores)" % [version(), port, MAX_PLAYERS])
	get_tree().change_scene_to_file(WORLD_SCENE)


## DB_REQUIRE_MOUNT=1 (imagem Docker): a pasta do banco tem que ser um volume montado (/proc/mounts),
## senão o banco ficaria na camada do container e o próximo deploy apagaria todas as contas.
func _db_dir_is_mounted() -> bool:
	var dir := ProjectSettings.globalize_path(db_path).get_base_dir()
	var mounts := Mounts.read_proc_mounts()
	if mounts.is_empty():
		var out := []
		OS.execute("cat", ["/proc/mounts"], out)
		mounts = "".join(out)
	if Mounts.is_mount_point(dir, mounts):
		return true
	printerr("[server] DB_REQUIRE_MOUNT=1 e a pasta do banco (%s) não é um volume montado: monte um volume em %s " % [dir, dir]
		+ "(no Easypanel: Mounts → Volume em /data) ou rode com DB_REQUIRE_MOUNT=0 para testar sem guardar as contas")
	return false


## Servidor desligando (pedido de fechar ou saída da árvore no quit): grava todos os personagens em memória.
## Idempotente (pode vir do pedido de fechar e da saída da árvore).
func _server_shutdown() -> void:
	if characters == null or _shut_down:
		return
	_shut_down = true
	var n := characters.save_all()
	print("[server] desligando: %d personagem(ns) gravado(s)" % n)


func _exit_tree() -> void:
	if is_server():
		_server_shutdown()


func _on_peer_connected(id: int) -> void:
	if is_server():
		_pending[id] = 10.0
		_no_throttle(id)


## O ENet derruba pacotes não confiáveis quando acha que a rede oscila (o "throttle").
## Para snapshots pequenos de 20/s isso só atrapalha: mantém o envio sempre em 100%.
func _no_throttle(id: int) -> void:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return
	var pp := enet.get_peer(id)
	if pp:
		pp.throttle_configure(5000, ENetPacketPeer.PACKET_THROTTLE_SCALE, 0)


func _on_peer_disconnected(id: int) -> void:
	_pending.erase(id)
	_selecting.erase(id)
	_chat_log.erase(id)
	Econ.server_peer_gone(id)
	if is_server() and players.has(id):
		print("[server] %s saiu (%d online)" % [players[id].name, players.size() - 1])
		_drop_player(id)


## Servidor: tira o jogador do jogo (saiu ou foi substituído por uma conexão nova da mesma conta).
func _drop_player(id: int) -> void:
	var char_id := int(players[id].get("char", 0))
	players.erase(id)
	last_pos.erase(id)
	_aoi_forget(id)
	_last_heal.erase(id)
	_last_ally.erase(id)
	_remove_remote_player(id)
	for pid in _all_peers():
		_player_left.rpc_id(pid, id)
	players_changed.emit()
	_horde_peer_gone(id)
	Party.server_peer_gone(id)
	if characters != null and char_id > 0:
		# por sessão: a queda tardia de uma conexão velha não descarrega a sessão nova
		characters.unload(char_id, id)


@rpc("any_peer", "call_remote", "reliable")
## Assinatura estável entre versões: (token, versão, visual, extra). O 1º argumento já foi o nome digitado
## (também texto); os dois últimos ficam sem tipo para que um cliente de versão antiga (que mandava arma e
## armadura como texto) ainda chegue à checagem de versão e receba a mensagem "atualize o jogo" em vez de
## um erro de RPC. Não mude a quantidade de argumentos.
func _register(token: String, client_version: String, _look = {}, _extra = "") -> void:
	if not is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if players.has(id) or _selecting.has(id):
		return
	_pending.erase(id)
	if client_version != version():
		print("[server] recusado peer %d: versão %s (servidor %s)" % [id, client_version, version()])
		_rejected.rpc_id(id, "Versão diferente do servidor (sua: %s, servidor: %s). Atualize o jogo." % [client_version, version()])
		_kick_later(id)
		return
	var acc: Dictionary = accounts.resolve_token(token) if accounts != null else {}
	if acc.is_empty():
		print("[server] recusado peer %d: token inválido ou expirado" % id)
		_rejected.rpc_id(id, "Sessão expirada. Entre de novo.")
		_kick_later(id)
		return
	var account := int(acc.id)
	# uma sessão por conta: a conexão antiga (jogando ou ainda na seleção) cai antes de aceitar a nova
	for old in players.keys() + _selecting.keys():
		var info: Dictionary = players.get(old, _selecting.get(old, {}))
		if int(info.get("account", 0)) == account:
			print("[server] %s entrou de novo (peer %d): derrubando o peer %d" % [acc.name, id, old])
			if players.has(old):
				_drop_player(old)
			_selecting.erase(old)
			_rejected.rpc_id(old, "Sua conta entrou no jogo em outro lugar. Esta conexão foi encerrada.")
			_kick_later(old)
	# a conta fica na tela de seleção (fora do jogo) até escolher um personagem (_char_req "enter")
	_selecting[id] = {"name": str(acc.name), "account": account, "admin": bool(acc.get("is_admin", false))}
	print("[server] %s na seleção de personagem (peer %d, conta %d)" % [acc.name, id, account])
	Econ.server_send_balance(id)
	_char_list.rpc_id(id, characters.list_characters(account), 0, "", str(acc.name))


# ---------------------------------------------------------------- seleção de personagem
## Pedido da tela de seleção: "create" [nome, classe, corpo], "delete" [id] ou "enter" [id]. Só para quem está
## na seleção; o personagem precisa ser da conta. Responde com a lista nova (_char_list).
@rpc("any_peer", "call_remote", "reliable")
func _char_req(op: String, args: Array) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not _selecting.has(id) or characters == null:
		return
	var account := int(_selecting[id].account)
	var acc_name := str(_selecting[id].name)
	var list := characters.list_characters(account)
	match op:
		"create":
			# [nome, classe, corpo] ou [nome, classe, corpo, penteado] (cliente sem a escolha de penteado)
			if not (args.size() in [3, 4]) or args.any(func(a) -> bool: return not (a is String)):
				return
			if list.size() >= MAX_CHARACTERS:
				_char_list.rpc_id(id, list, 0, "Você já tem %d personagens. Exclua um para criar outro." % MAX_CHARACTERS,
					acc_name)
				return
			var r := characters.create_character(account, args[0], args[1], args[2], args[3] if args.size() > 3 else "")
			if r.ok:
				print("[server] %s criou o personagem %d: %s (%s)" % [acc_name, r.id, characters.name_of(r.id), args[1]])
			_char_list.rpc_id(id, characters.list_characters(account), int(r.id),
				"" if r.ok else CharacterService.explain_create(str(r.err)), acc_name)
		"delete":
			if args.size() != 1 or not (args[0] is int):
				return
			var ok := characters.delete_character(account, args[0])
			_char_list.rpc_id(id, characters.list_characters(account), 0,
				"" if ok else "Não deu para excluir o personagem.", acc_name)
		"enter":
			if args.size() != 1 or not (args[0] is int):
				return
			if characters.owner_of(args[0]) != account or not list.any(func(e: Dictionary) -> bool: return int(e.id) == args[0]):
				_char_list.rpc_id(id, list, 0, "Personagem não encontrado.", acc_name)
				return
			_enter_world(id, args[0])


## Servidor: a conta da seleção entra no jogo com o personagem `char_id` (o que o _register fazia antes).
func _enter_world(id: int, char_id: int) -> void:
	var sel: Dictionary = _selecting[id]
	_selecting.erase(id)
	characters.set_session(char_id, id)
	# o visual vem do personagem guardado no servidor (o `look` do cliente fica só pela assinatura estável)
	var char_look: Dictionary = characters.load_or_create(char_id).equipment
	# no jogo aparece o nome do herói (chat, nome em cima, grupo, Horda); sem nome, o da conta
	var shown := characters.name_of(char_id)
	if shown == "":
		shown = str(sel.name)
	# zona "loading" até o cliente terminar de carregar Valdoria (_client_ready); "ready" = já carregou
	players[id] = {"name": shown, "account": int(sel.account), "char": char_id, "admin": bool(sel.admin),
		"look": _clean_look(char_look, char_id), "ready": false, "zone": "loading",
		"title": _title_of(char_id)}
	print("[server] %s entrou com %s (personagem %d, peer %d, conta %d, %d online)" % [sel.name, shown, char_id, id,
		sel.account, players.size()])
	# personagem antes do _accepted (mesmo canal confiável: chega antes da troca de cena); as tabelas já foram no
	# _register desta conexão (Econ.server_send_balance)
	Econ.server_send_initial(id, char_id)
	Weather.server_send_clock(id)   # estação, hora do jogo e clima pelo relógio do servidor
	_accepted.rpc_id(id, players)
	for pid in _all_peers():
		if pid != id:
			_player_joined.rpc_id(pid, id, players[id])
	players_changed.emit()


## Cliente: lista de personagens da conta (chega depois do login e a cada criar/excluir).
## `created` = id do personagem que acabou de ser criado (0 = nenhum); `err` = aviso para a tela;
## `account` = nome da conta (a seleção mostra).
@rpc("authority", "call_remote", "reliable")
func _char_list(list: Array, created: int, err: String, account: String) -> void:
	_connect_t = 0.0
	char_list = list
	account_name = account
	if is_client() and _auto_pick_character(list, created, err):
		return
	if created > 0:
		char_created = created
	char_list_changed.emit(list, created, err)
	# fora da seleção (menu principal depois do login, tela de criação depois de criar): abre a seleção.
	# Erro na tela de criação fica nela (a tela mostra o aviso).
	var scene := get_tree().current_scene
	if err == "" and (scene == null or scene.scene_file_path != CHAR_SELECT_SCENE):
		Loading.go(CHAR_SELECT_SCENE)


## Testes e demos (Game.harness_class): sem tela, entra no primeiro personagem ou cria um com a classe pedida.
func _auto_pick_character(list: Array, created: int, err: String) -> bool:
	if Game.skip_auto_class:
		return false
	var pick := Game.harness_class(OS.get_cmdline_user_args())
	if pick[0] == "":
		return false
	if created > 0:
		char_enter(created)
	elif not list.is_empty():
		char_enter(int(list[0].id))
	elif err == "":
		char_create(account_name, pick[0], pick[1], pick[2])   # o herói dos testes leva o nome da conta
	else:
		_fail(err)
	return true


## Cliente: pedidos da tela de seleção.
func char_create(name: String, cls: String, body: String, hair := "") -> void:
	if is_client():
		_char_req.rpc_id(1, "create", [name, cls, body, hair])


func char_delete(char_id: int) -> void:
	if is_client():
		_char_req.rpc_id(1, "delete", [char_id])


func char_enter(char_id: int) -> void:
	if is_client():
		_char_req.rpc_id(1, "enter", [char_id])


## O cliente terminou de carregar Valdoria (o mundo do RPG).
@rpc("any_peer", "call_remote", "reliable")
func _client_ready() -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id):
		return
	# personagem sem classe não entra em zona nenhuma: o cliente legítimo passa antes pela tela de criação
	# (choose_class pelo Econ) e só carrega Valdoria depois; fica em "loading" até escolher
	if not server_has_class(id):
		_horde_notice.rpc_id(id, "Escolha sua classe antes de entrar no mundo.")
		return
	server_set_zone(id, "world")
	# quem entrou enquanto este jogador carregava o mapa não foi anunciado para ele: manda todos agora
	for pid in players:
		if pid != id:
			_player_joined.rpc_id(id, pid, players[pid])
	# com a área de interesse, os monstros perto chegam no primeiro estado de posição dele (_aoi_dirty)
	if aoi == null:
		send_zone_enemies(id)
	Econ.server_send_depleted(id)   # veios e árvores que outros já coletaram somem para ele também
	Hub.server_send_state(id)   # recordes (o mestre das passivas e o quadro da vila mostram)
	if not _lobby.is_empty():
		_horde_lobby.rpc_id(id, _lobby_state())


# ---------------------------------------------------------------- zonas ("loading" e Valdoria)
## Servidor: o jogador mudou de zona ("loading" ou "world"). Sai da anterior e avisa todos.
func server_set_zone(id: int, zone: String) -> void:
	if not players.has(id):
		return
	var old: String = players[id].get("zone", "loading")
	_remove_remote_player(id)
	last_pos.erase(id)   # outra zona, outras coordenadas
	_aoi_forget(id)   # o cliente recomeça sem réplicas de monstro (mundo novo ou saindo dele)
	players[id].zone = zone
	players[id].ready = true
	if old != zone:
		print("[server] %s: %s -> %s" % [players[id].name, old, zone])
		if old == "world":
			_horde_peer_gone(id)
		Econ.server_peer_zone_left(id, old)
	for pid in _all_peers():
		_player_zone.rpc_id(pid, id, zone)
	players_changed.emit()


## Servidor: o personagem guardado da conta do peer já tem classe (sem classe não entra em modo nenhum).
func server_has_class(id: int) -> bool:
	if not players.has(id) or characters == null:
		return false
	var char_id := int(players[id].get("char", 0))
	return char_id > 0 and characters.load_or_create(char_id).char_class != ""


## Servidor: a réplica do jogador está caída (flag NF_DEAD do último estado que ele mandou).
func server_peer_dead(id: int) -> bool:
	var rp: Player = remote_players.get(id)
	return rp != null and is_instance_valid(rp) and rp.dead


func zone_of(id: int) -> String:
	return str(players[id].get("zone", "loading")) if players.has(id) else ""


## Servidor: jogadores conectados que já carregaram a zona.
func zone_peers(zone: String) -> Array:
	var out := []
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	for pid in players:
		if not players[pid].ready or players[pid].get("zone", "loading") != zone:
			continue
		var pp := enet.get_peer(pid) if enet else null
		if pp == null or pp.get_state() == ENetPacketPeer.STATE_CONNECTED:
			out.append(pid)
	return out


## Servidor: todos os jogadores registrados (qualquer zona).
func _all_peers() -> Array:
	var out := []
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	for pid in players:
		var pp := enet.get_peer(pid) if enet else null
		if pp == null or pp.get_state() == ENetPacketPeer.STATE_CONNECTED:
			out.append(pid)
	return out


## Servidor: manda ao jogador os inimigos vivos de Valdoria.
func send_zone_enemies(id: int) -> void:
	for net_id in enemies:
		var e: Enemy = enemies[net_id]
		if is_instance_valid(e) and not e.dead:
			_enemy_spawned.rpc_id(id, net_id, e.kind, e.global_position, e.model.rotation.y, e.max_hp, e.hp, _enemy_flags(e), e.level,
				e.area)


@rpc("authority", "call_remote", "reliable")
func _player_zone(id: int, zone: String) -> void:
	if players.has(id):
		players[id].zone = zone
	var me := multiplayer.get_unique_id()
	if id != me and zone != zone_of(me):
		_remove_remote_player(id)
	players_changed.emit()


func _kick_later(id: int) -> void:
	await get_tree().create_timer(0.5).timeout
	# o cliente recusado costuma sair sozinho antes disso
	if multiplayer.multiplayer_peer and is_server() and id in multiplayer.get_peers():
		multiplayer.multiplayer_peer.disconnect_peer(id)


## Servidor: jogadores em Valdoria (o mundo do RPG) que já carregaram o mapa.
func _ready_peers() -> Array:
	var out := []
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	for pid in players:
		if not players[pid].ready or players[pid].get("zone", "loading") != "world":
			continue
		# quem está desconectando ainda aparece na lista por alguns quadros
		var pp := enet.get_peer(pid) if enet else null
		if pp == null or pp.get_state() == ENetPacketPeer.STATE_CONNECTED:
			out.append(pid)
	return out


func _physics_process(delta: float) -> void:
	if is_server():
		for id in _pending.keys():
			_pending[id] -= delta
			if _pending[id] <= 0:
				_pending.erase(id)
				multiplayer.multiplayer_peer.disconnect_peer(id)
		_stats_t += delta
		if _stats_t >= (5.0 if "--netstats" in OS.get_cmdline_user_args() else 300.0):
			# tempo de script por quadro (ms): o servidor trava em 60 fps, então o fps só cai quando já passou do limite
			print("[server] %d online, %d inimigos, %d fps, %d snapshots/s, process %.2f ms, physics %.2f ms" % [
				players.size(), enemies.size(), Engine.get_frames_per_second(), int(_snapshots_sent / _stats_t),
				Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
				Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0])
			_stats_t = 0.0
			_snapshots_sent = 0
		if aoi != null:
			_aoi_t -= delta
			if _aoi_t <= 0.001:
				_aoi_t = maxf(_aoi_t + 1.0 / aoi_hz, 0.0)
				_aoi_update(true)
			elif not _aoi_dirty.is_empty():
				_aoi_update(false)   # só quem entrou no mundo ou saltou de lugar, sem esperar o próximo ciclo
		_snap_t -= delta
		if _snap_t <= 0.001:
			_snap_t = maxf(_snap_t + 1.0 / SEND_RATE, 0.0)
			_send_enemy_snapshot()
		if not _lobby.is_empty():
			_lobby.t -= delta
			if _lobby.t <= 0.0:
				_horde_launch()
	elif mode == Mode.CLIENT:
		if not horde_lobby.is_empty():
			horde_lobby_t = maxf(0.0, horde_lobby_t - delta)
		# vida, mana e posição vão ao servidor de tempos em tempos (o resto ele grava a cada pedido)
		if world != null and _connect_t <= 0:
			_autosave_t -= delta
			if _autosave_t <= 0.0:
				_autosave_t = autosave_interval
				if not Game.run_mods.get("active", false):
					autosave()
		if _connect_t > 0:
			_connect_t -= delta
			if _connect_t <= 0:
				_fail("O servidor não respondeu. Confira o endereço e se a porta UDP está liberada.")


# ---------------------------------------------------------------- inimigos (servidor)
func server_register_enemy(e: Enemy) -> void:
	e.net_id = _next_enemy_id
	_next_enemy_id += 1
	enemies[e.net_id] = e
	# com a área de interesse, só quem está perto recebe o monstro novo agora; quem chegar perto depois o
	# recebe no refresh (_aoi_update)
	var to := aoi.offer(e.net_id, e.global_position, _aoi_peer_positions()) if aoi != null else _ready_peers()
	for pid in to:
		_enemy_spawned.rpc_id(pid, e.net_id, e.kind, e.global_position, e.model.rotation.y, e.max_hp, e.hp, _enemy_flags(e), e.level,
			e.area)
	if metrics:
		metrics.sent_args("enemy_spawned", to, [e.net_id, e.kind, e.global_position, 0.0, e.max_hp, e.hp, 0, e.level, e.area])


## Bits do spawn: 1 = horda, 2 = elite (da horda ou do mundo).
static func _enemy_flags(e: Enemy) -> int:
	return (1 if e.horde else 0) | (2 if e.elite else 0) | (4 if e.chief else 0)


## Quem vê o inimigo: com a área de interesse, quem o tem no conjunto (recebeu o spawn e ainda não o sumiço);
## sem ela, todos os jogadores em Valdoria.
func _enemy_peers(e: Enemy) -> Array:
	return _aoi_live(aoi.peers_seeing(e.net_id)) if aoi != null else _ready_peers()


func unregister_enemy(e: Enemy) -> void:
	if enemies.get(e.net_id) == e:
		enemies.erase(e.net_id)
		if aoi != null:
			# nó apagado sem morte nem sumiço avisados (fim da Horda, cena saindo): quem ainda o tinha apaga a
			# réplica, em vez de ficar com um monstro parado para sempre
			var had := aoi.untrack(e.net_id)
			if _aoi_synth != null:
				_aoi_synth.untrack(e.net_id)
			for pid in _aoi_live(had):
				_send_unseen(pid, PackedInt32Array([e.net_id]))
			if aoi_debug and not had.is_empty():
				print("[aoi] %s %d apagado sem aviso: sumiço para %s" % [e.kind, e.net_id, str(had)])


func server_enemy_killed(e: Enemy) -> void:
	var pos := e.global_position
	if not e.horde:
		# a horda não dá XP/loot do RPG: as gemas vêm pelo _horde_kill do modo sobrevivência.
		# Cada jogador que acertou ganha o próprio sorteio de loot. O XP é dividido com o grupo de quem
		# acertou (em Valdoria) e o abate conta na missão de quem está perto do combate (PartyRules).
		var hitters: Array = []
		for pid in e.contributors:
			if players.has(pid) and zone_of(pid) == "world":
				hitters.append(pid)
		var rewards := Party.server_kill_rewards(e.xp_reward(), hitters, pos, "world")
		# em grupo, a diferença de nível usa o maior nível entre quem recebe do mesmo grupo
		# (um estranho de nível alto que só acertou o monstro não derruba o XP de ninguém)
		var levels := {}
		for pid in rewards:
			levels[pid] = Party._level(pid)
		var group_levels := PartyRules.group_levels(rewards.keys(), Party.book.teams(), levels)
		for pid in rewards:
			if not players.has(pid):
				continue
			var r: Dictionary = rewards[pid]
			var group_level := int(group_levels.get(pid, 1))
			# o loot sai antes do abate: o bestiário registra o espólio que caiu para este jogador
			var drops := {}
			if r.loot:
				drops = Econ.server_drop_loot(pid, e.kind, pos, "world", e.level, e.elite, e.chief)
			if r.kill:
				Econ.server_kill(pid, e.kind, int(r.xp), e.level, group_level, e.area, drops)
			elif int(r.xp) > 0:
				# quem está longe também leva o ajuste de nível (o abate perto o aplica em CharRules.kill)
				var far_xp := int(r.xp)
				if e.level > 0:
					far_xp = int(round(far_xp * ProgressionRules.xp_diff_mult(Balance.tables, e.level, group_level)))
				Econ.server_grant(pid, 0, far_xp, {}, "party_xp", 0, false,
					[{"t": "notify", "text": "+%d XP do grupo (longe demais para contar na missão)" % far_xp,
						"color": Color(0.7, 0.85, 1.0)}])
			if r.loot:
				_kill_reward.rpc_id(pid, e.kind, int(r.xp), pos)
	var to := _enemy_peers(e)
	for pid in to:
		_enemy_died.rpc_id(pid, e.net_id)
	if metrics:
		metrics.sent_args("enemy_died", to, [e.net_id])
	if aoi_debug: print("[aoi] %s %d morreu: morte para %s" % [e.kind, e.net_id, str(to)])
	_aoi_untrack(e.net_id)   # morto sai de todos os conjuntos: quem o via recebeu a morte, não o sumiço


## Monstro abatido pela guarda da vila (Enemy.guard_kill): ninguém ganha nada, as réplicas só veem a morte.
func server_enemy_guard_killed(e: Enemy) -> void:
	var to := _enemy_peers(e)
	for pid in to:
		_enemy_guarded.rpc_id(pid, e.net_id)
	if metrics:
		metrics.sent_args("enemy_guarded", to, [e.net_id])
	if aoi_debug: print("[aoi] %s %d abatido pela guarda: para %s" % [e.kind, e.net_id, str(to)])
	_aoi_untrack(e.net_id)


## Inimigo que some sem morrer (guarda de covil que voltou a dormir): sem recompensa, só sai das réplicas.
func server_enemy_despawn(e: Enemy) -> void:
	if e.net_id == 0:
		return
	var to := _enemy_peers(e)
	for pid in to:
		_enemy_gone.rpc_id(pid, e.net_id)
	if metrics:
		metrics.sent_args("enemy_gone", to, [e.net_id])
	if aoi_debug: print("[aoi] %s %d sumiu: para %s" % [e.kind, e.net_id, str(to)])
	_aoi_untrack(e.net_id)   # antes do unregister: quem o via já recebeu o _enemy_gone
	unregister_enemy(e)


func _send_enemy_snapshot() -> void:
	if enemies.is_empty():
		return
	if aoi != null:
		_send_enemy_snapshot_aoi()
		return
	var t0 := Time.get_ticks_usec() if metrics else 0
	var snap_world := PackedFloat32Array()
	for net_id in enemies:
		var e: Enemy = enemies[net_id]
		if not is_instance_valid(e) or e.dead:
			continue
		snap_world.append_array(_snapshot_row(net_id, e))
	if snap_world.is_empty():
		return
	if metrics:
		metrics.snapshot_built(snap_world.size() / SNAP_STRIDE, 8 + snap_world.size() * 4, Time.get_ticks_usec() - t0)
	var peers := _ready_peers()
	if peers.is_empty():
		return
	_snapshots_sent += 1
	if metrics:
		metrics.sent("enemy_snapshot", peers, 8 + snap_world.size() * 4)
	for pid in peers:
		_enemy_snapshot.rpc_id(pid, snap_world)


## Uma linha do snapshot (SNAP_STRIDE valores) de um monstro vivo. A mesma com e sem área de interesse.
func _snapshot_row(net_id: int, e: Enemy) -> Array:
	var p := e.global_position
	var flags := (1 if e.slow_timer > 0 else 0) | (2 if e.enraged else 0)
	if e.state == "attack" and e.attack_kind in ["throw", "acid_rain", "roots"]:   # Kobold e Mãe-Verme: onde cai
		flags = ThrowRules.pack_flags(flags, e.throw_point - p)
	elif e.state == "attack" and e.attack_kind in ["rockfall", "spores"]:   # Mãe-Verme: semente das pedras (BossRules)
		flags = BossRules.pack_seed(flags, e.boss_seed)
	elif e.state == "attack" and e.ai() == "herald" and e.attack_kind in ["swing", "volley"]:   # Arauto: a direção
		flags = ThrowRules.pack_flags(flags, e.throw_point - p)
	elif e.state == "attack" and e.attack_kind in ["voids", "mirage"]:   # Arauto: semente das zonas e da roda
		flags = BossRules.pack_seed(flags, e.boss_seed)
	if e.state == "attack" and e.attack_kind == "hammer":   # Forjador: para onde aponta o cone da Martelada
		flags = ThrowRules.pack_flags(flags, e.throw_point - p)
	if e.shielded:   # Forjador: Escudo Rúnico de pé (ForgeRules.SHIELD_FLAG)
		flags |= ForgeRules.SHIELD_FLAG
	if e.state == "attack" and e.attack_kind == "breath":   # Sentinela: direção inicial e sentido do sopro
		flags = ThrowRules.pack_flags(flags, e.throw_point - p)
	elif e.state == "attack" and e.attack_kind == "icicles":   # Sentinela: semente das estacas
		flags = BossRules.pack_seed(flags, e.boss_seed)
	if e.ai() == "blizzard":   # Sentinela: braseiros acesos nos bits altos
		flags = BlizzardRules.pack_mask(flags, e.brazier_mask())
	if e.taunt_t > 0.0:
		flags |= Enemy.TAUNT_FLAG   # provocado: as réplicas mostram os olhos vermelhos (depois dos pacotes acima)
	return [net_id, p.x, p.y, p.z, e.model.rotation.y, e.hp,
		max(0, STATES.find(e.state)), e.attack_timer, max(0, ATTACK_KINDS.find(e.attack_kind)), flags,
		e.status.mask()]


# ---------------------------------------------------------------- área de interesse dos monstros (servidor)
## Liga a área de interesse (padrão) ou não (`--aoi=off`), com os parâmetros de teste.
func _aoi_setup(args: PackedStringArray) -> void:
	var on := true
	var cell := 64.0
	var enter := 120.0
	var leave := 140.0
	var combat := 220.0
	for a in args:
		if a == "--aoi=off":
			on = false
		elif a.begins_with("--aoi-cell="):
			cell = float(a.substr(11))
		elif a.begins_with("--aoi-enter="):
			enter = float(a.substr(12))
		elif a.begins_with("--aoi-exit="):
			leave = float(a.substr(11))
		elif a.begins_with("--aoi-combat="):
			combat = float(a.substr(13))
		elif a.begins_with("--aoi-hz="):
			aoi_hz = clampf(float(a.substr(9)), 1.0, 60.0)
		elif a.begins_with("--aoi-jump="):
			aoi_jump = maxf(1.0, float(a.substr(11)))
		elif a == "--aoi-debug":
			aoi_debug = true
	if not on:
		print("[server] área de interesse dos monstros DESLIGADA (--aoi=off): todos recebem todos os monstros")
		return
	aoi = EnemyInterest.new(cell, enter, leave, combat)
	if metrics != null and metrics.has_method("synth_observers"):
		_aoi_synth = EnemyInterest.new(cell, enter, leave, combat)
		_aoi_synth.grid = aoi.grid   # a mesma grade: só os conjuntos são à parte
	print("[server] área de interesse dos monstros: célula %.0f m, entra a %.0f m, sai a %.0f m (%.0f m em combate), %.0f Hz" % [
		aoi.grid.cell, aoi.enter_r, aoi.exit_r, aoi.combat_r, aoi_hz])


## Posição conhecida de cada jogador pronto em Valdoria (INF = ainda não mandou estado).
## Uma posição fora de ±AOI_MAX_COORD (só um cliente adulterado manda) conta como desconhecida.
func _aoi_peer_positions() -> Dictionary:
	var out := {}
	for pid in _ready_peers():
		var p: Vector3 = last_pos.get(pid, Vector3.INF)
		if not p.is_finite() or absf(p.x) > AOI_MAX_COORD or absf(p.z) > AOI_MAX_COORD:
			p = Vector3.INF
		out[pid] = p
	return out


## Só os peers ainda prontos e conectados: o conjunto de quem está saindo fica até o próximo ciclo, mas nenhuma
## mensagem vai para ele (o mesmo filtro que _ready_peers dava antes da AOI).
func _aoi_live(pids: Array) -> Array:
	if pids.is_empty():
		return pids
	var ready := _ready_peers()
	return pids.filter(func(p: int) -> bool: return p in ready)


func _aoi_forget(id: int) -> void:
	if aoi != null:
		aoi.forget_peer(id)
	_aoi_dirty.erase(id)


func _aoi_untrack(net_id: int) -> void:
	if aoi != null:
		aoi.untrack(net_id)
	if _aoi_synth != null:
		_aoi_synth.untrack(net_id)


## Atualiza a grade com as posições dos monstros (`all`) e refaz os conjuntos: de todos os jogadores (`all`) ou
## só dos marcados em _aoi_dirty. Manda o spawn de quem entrou e um _enemy_unseen com quem saiu.
func _aoi_update(all: bool) -> void:
	var t0 := Time.get_ticks_usec() if metrics else 0
	if all:
		for net_id in enemies.keys():
			var e: Enemy = enemies[net_id]
			if not is_instance_valid(e):
				continue
			if e.dead:
				# morto sem o aviso de morte (não devia acontecer): quem o tinha apaga a réplica
				if aoi.grid.has(net_id):
					for pid in _aoi_live(aoi.untrack(net_id)):
						_send_unseen(pid, PackedInt32Array([net_id]))
					if _aoi_synth != null:
						_aoi_synth.untrack(net_id)
				continue
			aoi.track(net_id, e.global_position)
	var pos := _aoi_peer_positions()
	for pid in aoi.seen.keys():
		if not pos.has(pid):
			aoi.forget_peer(pid)   # saiu do mundo sem passar por _aoi_forget (seguro: o cliente já apagou tudo)
	var engaged := Callable(self, "_aoi_engaged")
	for pid in pos:
		if not all and not _aoi_dirty.has(pid):
			continue
		var p: Vector3 = pos[pid]
		if not p.is_finite():
			continue   # ainda sem posição: fica para o primeiro estado (que marca _aoi_dirty)
		var ch := aoi.refresh(pid, p, engaged)
		for id in ch.entered:
			if not _send_spawned(pid, enemies.get(id)):
				aoi.set_of(pid).erase(id)   # não deu para mandar: não fica no conjunto (o cliente não o tem)
		if not ch.left.is_empty():
			_send_unseen(pid, PackedInt32Array(ch.left))
		if aoi_debug and not (ch.entered.is_empty() and ch.left.is_empty()):
			print("[aoi] peer %d em %s (%s): +%d -%d, conjunto %d%s" % [pid, str(p.snapped(Vector3.ONE)),
				"ciclo" if all else "salto", ch.entered.size(), ch.left.size(), aoi.set_of(pid).size(),
				"" if ch.left.size() > 8 else " saíram %s" % str(ch.left.map(func(id: int) -> String:
					var q := aoi.grid.pos_of(id)
					return "%d@%.0fm" % [id, sqrt(InterestGrid.flat_dist2(q, p))] if q.is_finite() else "%d@?" % id))])
	_aoi_dirty.clear()
	var n_synth := 0
	if all and _aoi_synth != null:
		var obs: Dictionary = metrics.synth_observers()
		n_synth = obs.size()
		for pid in obs:
			var ch := _aoi_synth.refresh(pid, obs[pid], engaged)
			metrics.virtual_sent("enemy_spawned", ch.entered.size(), 60)
			if not ch.left.is_empty():
				metrics.virtual_sent("enemy_unseen", 1, 8 + 4 * ch.left.size())
	if metrics:
		metrics.aoi_refreshed(all, pos.size() + n_synth, Time.get_ticks_usec() - t0)


## O monstro está em combate com o jogador `pid`: ele acertou o monstro (`contributors`, zera quando o monstro
## volta a ficar com a vida cheia), o monstro persegue, ataca ou cava atrás da réplica dele, ou é da Horda dele.
func _aoi_engaged(net_id: int, pid: int) -> bool:
	var e: Enemy = enemies.get(net_id)
	if e == null or not is_instance_valid(e) or e.dead:
		return false
	if e.contributors.has(pid):
		return true
	if e.horde and horde_run != null and is_instance_valid(horde_run) and horde_run.team.has(pid):
		return true
	var t = e._tgt
	return t != null and is_instance_valid(t) and t.peer_id == pid and e.state in ["chase", "attack", "burrow"]


## false = monstro inválido ou morto (nada mandado).
func _send_spawned(pid: int, e: Enemy) -> bool:
	if e == null or not is_instance_valid(e) or e.dead:
		return false
	_enemy_spawned.rpc_id(pid, e.net_id, e.kind, e.global_position, e.model.rotation.y, e.max_hp, e.hp, _enemy_flags(e), e.level,
		e.area)
	if metrics:
		metrics.sent_args("enemy_spawned", [pid], [e.net_id, e.kind, e.global_position, 0.0, e.max_hp, e.hp, 0, e.level, e.area])
	return true


func _send_unseen(pid: int, ids: PackedInt32Array) -> void:
	if pid <= 0:
		return
	_enemy_unseen.rpc_id(pid, ids)
	if metrics:
		metrics.sent_args("enemy_unseen", [pid], [ids])


## Snapshot por jogador: só as linhas dos monstros do conjunto dele. Cada linha é montada uma vez por envio,
## mesmo que vários jogadores tenham o monstro; quem tem o conjunto vazio não recebe pacote.
func _send_enemy_snapshot_aoi() -> void:
	var t0 := Time.get_ticks_usec() if metrics else 0
	var rows := {}   # net_id -> PackedFloat32Array (vazio = morto ou fora da árvore)
	var per_peer := {}
	var sent := false
	for pid in _ready_peers():
		var snap := _aoi_snapshot_for(aoi.set_of(pid), rows)
		per_peer[pid] = snap.size() / SNAP_STRIDE
		if snap.is_empty():
			continue
		sent = true
		_enemy_snapshot.rpc_id(pid, snap)
		if metrics:
			metrics.sent("enemy_snapshot", [pid], 8 + snap.size() * 4)
	if _aoi_synth != null:
		var obs: Dictionary = metrics.synth_observers()
		for pid in obs:
			var snap := _aoi_snapshot_for(_aoi_synth.set_of(pid), rows)
			if not snap.is_empty():
				metrics.virtual_sent("enemy_snapshot", 1, 8 + snap.size() * 4)
			metrics.virtual_rows(snap.size() / SNAP_STRIDE)
	if sent:
		_snapshots_sent += 1
	if metrics:
		metrics.aoi_snapshot(per_peer, rows.size(), Time.get_ticks_usec() - t0)


func _aoi_snapshot_for(ids: Dictionary, rows: Dictionary) -> PackedFloat32Array:
	var snap := PackedFloat32Array()
	for id in ids:
		var r = rows.get(id)
		if r == null:
			var e: Enemy = enemies.get(id)
			r = PackedFloat32Array(_snapshot_row(id, e)) if e != null and is_instance_valid(e) and not e.dead \
				else PackedFloat32Array()
			rows[id] = r
		snap.append_array(r)
	return snap


## Círculo da Provocação Sombria pedido por um cliente (Enemy.apply_taunt numa réplica): quem provoca é a réplica
## do jogador aqui no servidor, então a IA do monstro (que roda aqui) passa a perseguir e golpear ele. Só vale
## perto (raio do círculo + folga do atraso da posição), com tempos limitados ao DarkTauntConfig e em levas: uma
## ativação manda um pedido por monstro de uma vez; outra leva só depois de metade da recarga.
const TAUNT_BATCH_WINDOW := 1.0
const TAUNT_BATCH_MAX := 40
var _taunt_batch := {}   # peer_id -> [início da leva (s), pedidos nela]


@rpc("any_peer", "call_remote", "reliable")
func _taunt_enemy(net_id: int, hold: float, secs: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id):
		return
	var e: Enemy = enemies.get(net_id)
	var rp: Player = remote_players.get(id)
	if e == null or not is_instance_valid(e) or e.dead or rp == null or not is_instance_valid(rp) or zone_of(id) != "world":
		return
	var cfg: DarkTauntConfig = DarkTauntAbilities.CONFIG
	var from: Vector3 = last_pos.get(id, Vector3.INF)
	if not from.is_finite() or not DarkTauntRules.in_radius(from, e.global_position, cfg.radius + 6.0, e.radius):
		return
	if not is_finite(hold) or not is_finite(secs):
		return
	var now := Time.get_ticks_msec() / 1000.0
	var b: Array = _taunt_batch.get(id, [-INF, 0])
	if now - float(b[0]) > TAUNT_BATCH_WINDOW:
		if now - float(b[0]) < cfg.cooldown * 0.5:
			return   # leva nova cedo demais para a recarga
		b = [now, 0]
	if int(b[1]) >= TAUNT_BATCH_MAX:
		return
	b[1] = int(b[1]) + 1
	_taunt_batch[id] = b
	e.apply_taunt(rp, clampf(hold, 0.0, cfg.hold_time), clampf(secs, 0.0, cfg.taunt_time))


## Número de dano de um acerto nas réplicas de `e` (já com o nível de quem bateu e o elemento). Usado pelo
## acerto de cliente e pelos pulsos de status (StatusEffects), que rodam aqui.
func server_show_hit(e: Enemy, amount: float, mix, crit := false) -> void:
	var em := e.element_mult(mix)
	var to := _enemy_peers(e)
	for pid in to:
		_enemy_hit_fx.rpc_id(pid, e.net_id, e.incoming(amount) * em, crit, em)
	if metrics:
		metrics.sent_args("enemy_hit_fx", to, [e.net_id, amount, crit, em])


## Status elemental pedido por um cliente (Enemy.apply_status): mesmas conferências de um acerto (zona e
## alcance). O cliente rolou a chance; o servidor recusa alvo imune ao elemento e corta força e tempo ao que a
## tabela permite (StatusRules.cap_*). Quem pediu fica como dono dos pulsos (abate, XP e loot).
@rpc("any_peer", "call_remote", "reliable")
func _apply_status(net_id: int, el: String, power: float, secs: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id):
		return
	var e: Enemy = enemies.get(net_id)
	if e == null or not is_instance_valid(e) or e.dead or zone_of(id) != "world":
		return
	if not (el in StatusRules.STATUS_ELEMENTS) or not is_finite(power) or not is_finite(secs):
		return
	if not HitGuard.accepts(0.0, last_pos.get(id, Vector3.INF), e.global_position):
		return
	if StatusRules.enemy_resist(Balance.tables, e.kind, el) >= 1.0:
		return
	e.status.apply(el, StatusRules.cap_power(Balance.tables, el, power), StatusRules.cap_secs(Balance.tables, el, secs), id)


@rpc("any_peer", "call_remote", "reliable")
func _hit_enemy(net_id: int, amount: float, from_pos: Vector3, crit: bool, slow: float, stun := 0.0, pull := 0.0, element = "fisico") -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id):
		return
	var e: Enemy = enemies.get(net_id)
	if e == null or not is_instance_valid(e) or e.dead or zone_of(id) != "world":
		return
	amount = clampf(amount, 0.0, 5000.0)
	# acerto de dano quase zero ou de longe (última posição recebida) não conta: nem dano, nem lentidão,
	# nem "quem acertou" (que dá XP e sorteio de loot no abate)
	if not HitGuard.accepts(amount, last_pos.get(id, Vector3.INF), e.global_position):
		return
	if amount > 0.0:
		# o elemento vem do cliente, mas o % é o da tabela do servidor (ElementRules.mix_of joga fora o desconhecido)
		var mix := ElementRules.mix_of(element)
		e.last_hitter = id   # antes do número: incoming() usa o nível de quem bateu (monstro bem acima resiste)
		server_show_hit(e, amount, mix, crit)
		e.take_damage(amount, from_pos, crit, 0.0, 0.0, clampf(pull, 0.0, 6.0), mix)
		e.last_hitter = 0
	if slow > 0.0 and not e.dead:
		e.apply_slow(minf(slow, 10.0))
	if stun > 0.0 and not e.dead:
		e.apply_stun(minf(stun, 3.0))


## Servidor: só a conta de classe healer cura, no máximo uma vez a cada HealRules.MIN_INTERVAL. O valor vem do
## personagem gravado no servidor (CharRules.heal_amount), nunca do cliente. Cura um jogador só: o aliado
## `target_peer` mirado (mesma zona, a até HealRules.TARGET_RANGE m) ou, sem alvo válido, o próprio healer.
@rpc("any_peer", "call_remote", "reliable")
func _request_heal(target_peer: int) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id) or characters == null:
		return
	var char_id := int(players[id].get("char", 0))
	if char_id <= 0:
		return
	var s := characters.load_or_create(char_id)
	if s.char_class != "healer" or server_peer_dead(id):
		return
	var now := Time.get_ticks_msec() / 1000.0
	if not HealRules.interval_ok(_last_heal.get(id, -INF), now):
		return
	_last_heal[id] = now
	var amount := CharRules.heal_amount(s, Balance.tables)
	var radius_bonus := float(CharRules.talent_mods(Balance.tables, s).get("ally_radius", 0.0))
	var pid := HealRules.heal_target(id, target_peer, zone_peers(zone_of(id)), last_pos, radius_bonus)
	if not server_peer_dead(pid):   # caído não recebe cura
		_you_were_healed.rpc_id(pid, amount, id)


## Servidor: Escudo de Luz / Banquete do Herói. O cliente manda só o id da habilidade; o buff vem de
## HealRules.ALLY_BUFFS. Mesmas regras da Cura (healer, vivo, intervalo por habilidade, mesma zona, 8 m).
## O Banquete também cura por completo. Quem pede (o healer) está sempre entre os alvos.
@rpc("any_peer", "call_remote", "reliable")
func _request_ally_buff(ability_id: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id) or characters == null or not HealRules.ALLY_BUFFS.has(ability_id):
		return
	var char_id := int(players[id].get("char", 0))
	if char_id <= 0:
		return
	var s := characters.load_or_create(char_id)
	if s.char_class != "healer" or server_peer_dead(id):
		return
	# servidor em --test (allow_reclass): os personagens do net_test ficam no nível 1 e não há como subir; o gate
	# em si é testado em test_heal_rules.gd
	if not characters.allow_reclass and not HealRules.level_ok(s.level, int(ItemDB.ABILITIES[ability_id].level)):
		return
	var now := Time.get_ticks_msec() / 1000.0
	var mine: Dictionary = _last_ally.get(id, {})
	if not HealRules.interval_ok(mine.get(ability_id, -INF), now, ability_id):
		return
	mine[ability_id] = now
	_last_ally[id] = mine
	var buff: String = HealRules.ALLY_BUFFS[ability_id]
	var tm := CharRules.talent_mods(Balance.tables, s)
	# a duração leva o talento do healer que conjurou (o servidor manda os segundos; o cliente só limita)
	var secs := HealRules.ally_buff_seconds(float(ItemDB.BUFFS[buff].time), float(tm.get("ability_time:" + ability_id, 0.0)))
	for pid in HealRules.targets(id, zone_peers(zone_of(id)), last_pos, float(tm.get("ally_radius", 0.0))):
		if server_peer_dead(pid):
			continue
		_you_got_buff.rpc_id(pid, buff, secs)
		if ability_id == "scepter_ult":
			_you_were_healed.rpc_id(pid, HealRules.ULT_HEAL, id)


## Servidor: Grito do Bastião (espada com escudo, PartyShieldAbilities). O cliente manda só o id da habilidade, quando
## a animação termina; o buff e a duração vêm da tabela (buffs.json) e do talento gravado no servidor. Confere: espada
## e escudo nas mãos do personagem gravado, nível, vivo e o intervalo mínimo (PartyShieldRules.min_interval). Recebem
## o herói e cada membro do grupo dele na mesma zona, vivo e a até PartyShieldConfig.radius m (PartyShieldRules.targets).
@rpc("any_peer", "call_remote", "reliable")
func _request_party_buff(ability_id: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id) or characters == null or ability_id != PartyShieldRules.ID:
		return
	var char_id := int(players[id].get("char", 0))
	if char_id <= 0 or server_peer_dead(id):
		return
	var s := characters.load_or_create(char_id)
	var bt: BalanceTables = Balance.tables
	var off_needs := str(CharRules._item(bt, str(s.equipment.get("offhand", ""))).get("needs", ""))
	if not PartyShieldRules.has_kit(CharRules.weapon_class(bt, str(s.equipment.get("weapon", ""))), off_needs):
		return
	# servidor em --test (allow_reclass): os personagens do net_test ficam no nível 1 (ver _request_ally_buff)
	if not characters.allow_reclass and not HealRules.level_ok(s.level, int(ItemDB.ABILITIES[ability_id].level)):
		return
	var buff := PartyShieldRules.BUFF
	var base_time := float(ItemDB.BUFFS[buff].time)
	var now := Time.get_ticks_msec() / 1000.0
	var mine: Dictionary = _last_ally.get(id, {})
	if not PartyShieldRules.interval_ok(mine.get(ability_id, -INF), now, PartyShieldAbilities.CONFIG.cooldown, base_time):
		return
	mine[ability_id] = now
	_last_ally[id] = mine
	var tm := CharRules.talent_mods(bt, s)
	var secs := HealRules.ally_buff_seconds(base_time, float(tm.get("ability_time:" + ability_id, 0.0)))
	var party: Array = Party.book.members(id)
	for pid in PartyShieldRules.targets(id, party, zone_peers(zone_of(id)), last_pos, PartyShieldAbilities.CONFIG.radius):
		if server_peer_dead(pid):
			continue
		_you_got_buff.rpc_id(pid, buff, secs)


@rpc("any_peer", "call_remote", "reliable")
func _request_boss() -> void:
	var id := multiplayer.get_remote_sender_id()
	if is_server() and players.has(id) and world and world.has_method("server_spawn_boss"):
		world.server_spawn_boss()


# ---------------------------------------------------------------- jogadores (servidor)
func server_damage_player(peer_id: int, amount: float, from_pos: Vector3) -> void:
	if players.has(peer_id):
		_you_were_hit.rpc_id(peer_id, amount, from_pos)


func server_chill_player(peer_id: int, secs: float, venom := false) -> void:
	if players.has(peer_id):
		_you_were_chilled.rpc_id(peer_id, secs, venom)


func server_web_player(peer_id: int, secs: float, roots := false) -> void:
	if players.has(peer_id):
		_you_were_webbed.rpc_id(peer_id, secs, roots)


func server_shake_player(peer_id: int, amount: float) -> void:
	if players.has(peer_id):
		_shake.rpc_id(peer_id, amount)


@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _player_state(pos: Vector3, yaw: float, vel: Vector3, flags: int, combo: int, attack_t: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id) or not players[id].ready:
		return
	var zone := zone_of(id)
	if aoi != null:
		# primeiro estado no mundo ou salto (teleporte, carruagem, porta de dungeon): o conjunto de monstros é
		# refeito já, sem esperar o próximo ciclo da área de interesse
		var before: Vector3 = last_pos.get(id, Vector3.INF)
		if not before.is_finite() or InterestGrid.flat_dist2(before, pos) > aoi_jump * aoi_jump:
			_aoi_dirty[id] = true
	_apply_remote_state(id, pos, yaw, vel, flags, combo, attack_t)
	var to: Array = []
	for pid in zone_peers(zone):
		if pid != id:
			_player_state_relay.rpc_id(pid, id, pos, yaw, vel, flags, combo, attack_t)
			if metrics:
				to.append(pid)
	if metrics:
		metrics.received("player_state")
		metrics.sent_args("player_state_relay", to, [id, pos, yaw, vel, flags, combo, attack_t])


@rpc("any_peer", "call_remote", "reliable")
func _player_look(look: Dictionary) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id):
		return
	players[id].look = _clean_look(look, int(players[id].get("char", 0)))
	_relay_look(id)


func _relay_look(id: int) -> void:
	_apply_remote_look(id)
	var to: Array = []
	for pid in _all_peers():
		if pid != id:
			_player_look_relay.rpc_id(pid, id, players[id].look)
			if metrics:
				to.append(pid)
	if metrics:
		metrics.sent_args("player_look_relay", to, [id, players[id].look])


## Servidor: o equipamento ou o encanto do peer mudou (encantou, equipou ou desequipou): refaz o
## visual dele com o que está gravado no personagem (peças e brilho juntos, para a réplica nunca
## receber o brilho novo com a arma antiga) e avisa os outros jogadores. As auras ficam como estavam.
func server_refresh_look(peer: int) -> void:
	if not is_server() or not players.has(peer) or characters == null:
		return
	var char_id := int(players[peer].get("char", 0))
	if char_id <= 0:
		return
	var fresh: Dictionary = characters.load_or_create(char_id).equipment.duplicate()
	fresh["fx"] = players[peer].look.get("fx", {})
	fresh = _clean_look(fresh, char_id)
	if fresh == players[peer].look:
		return
	players[peer].look = fresh
	_relay_look(peer)


## Servidor: nome do título escolhido pelo personagem ("" = sem título), como aparece acima do nome.
func _title_of(char_id: int) -> String:
	if char_id <= 0 or characters == null:
		return ""
	var s := characters.load_or_create(char_id)
	return TitleRules.label(TitleRules.current(s.level, s.flags))


## Servidor: o peer trocou de título (op "set_title"): grava no `players` e avisa todo mundo (ele também).
func server_refresh_title(peer: int) -> void:
	if not is_server() or not players.has(peer):
		return
	var t := _title_of(int(players[peer].get("char", 0)))
	if t == str(players[peer].get("title", "")):
		return
	players[peer].title = t
	for pid in _all_peers():
		_player_title.rpc_id(pid, peer, t)


## Cliente: o título de `id` mudou (pode ser o próprio jogador).
@rpc("authority", "call_remote", "reliable")
func _player_title(id: int, title: String) -> void:
	if players.has(id):
		players[id].title = title
	var rp: Player = remote_players.get(id)
	if rp and is_instance_valid(rp):
		rp.set_title(title)
	players_changed.emit()


## Servidor: encanto ({"el", "lv"}) da arma que a conta tem equipada, lido do personagem gravado.
func server_weapon_enchant(char_id: int) -> Dictionary:
	if char_id <= 0 or characters == null:
		return {"el": "", "lv": 0}
	var s := characters.load_or_create(char_id)
	return EnchantRules.of(s, s.equipment.get("weapon", ""))


## Só espaços e itens conhecidos (o dicionário vem do cliente). O encanto mostrado nunca vem do
## cliente: é o da arma equipada do personagem `char_id` no servidor (conta 0 = sem encanto).
func _clean_look(look: Dictionary, char_id := 0) -> Dictionary:
	var out := {}
	for s in ItemDB.SLOTS:
		var v := str(look.get(s, ""))
		out[s] = v if ItemDB.ITEMS.has(v) else ""
	var fx := _clean_fx(look.get("fx"))
	var e := server_weapon_enchant(char_id)
	if str(ItemDB.get_item(out.weapon).get("type", "")) == "tool":
		e = {"el": "", "lv": 0}   # coletando: a ferramenta na mão não leva o brilho da arma encantada
	fx.en = e.el
	fx.lv = e.lv
	out["fx"] = fx
	out["body"] = server_body(char_id)   # o corpo (m/f) vem do personagem gravado, nunca do cliente
	out["hair"] = server_hair(char_id)   # o penteado também
	return out


## Servidor: corpo escolhido pela conta ("m", "f" ou "" se ainda não escolheu), lido do personagem gravado.
func server_body(char_id: int) -> String:
	if char_id <= 0 or characters == null:
		return ""
	return characters.load_or_create(char_id).body


## Servidor: penteado gravado do personagem ("" = padrão do corpo).
func server_hair(char_id: int) -> String:
	if char_id <= 0 or characters == null:
		return ""
	return characters.load_or_create(char_id).hair


## Efeitos visuais do jogador (auras e encanto): só estilos e elementos conhecidos, sem repetir.
func _clean_fx(fx) -> Dictionary:
	var out := {"auras": [], "en": "", "lv": 0}
	if not (fx is Dictionary):
		return out
	var auras = fx.get("auras")
	if auras is Array:
		for st in BuffAura.STYLES:
			if st in auras:
				out.auras.append(st)
	var en := str(fx.get("en", ""))
	var lv = fx.get("lv", 0)
	if EnchantFX.ELEMENTS.has(en) and (lv is int or lv is float):
		out.lv = clampi(int(lv), 0, EnchantFX.MAX_LEVEL)
		out.en = en if out.lv > 0 else ""
	return out


@rpc("any_peer", "call_remote", "reliable")
func _player_event(kind: String, a: Vector3, b: Vector3) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id):
		return
	# a Égide também vale no servidor (é quem move os monstros e os projéteis): a réplica registra a parede
	if kind.begins_with(ShieldAbilities.ID):
		var srp: Player = remote_players.get(id)
		if srp and is_instance_valid(srp):
			srp.play_remote_event(kind, a, b)
	var to: Array = []
	for pid in zone_peers(zone_of(id)):
		if pid != id:
			_player_event_relay.rpc_id(pid, id, kind, a, b)
			if metrics:
				to.append(pid)
	if metrics:
		metrics.received("player_event")
		metrics.sent_args("player_event_relay", to, [id, kind, a, b])


# ================================================================ cliente
## Conecta em "host" ou "host:porta" com o token da sessão (Auth.login). O personagem (Game) já deve estar carregado.
func join(address: String, token: String) -> void:
	leave()
	var host := address.strip_edges()
	var p := DEFAULT_PORT
	if host.count(":") == 1:
		p = int(host.get_slice(":", 1))
		host = host.get_slice(":", 0)
	if host == "":
		join_failed.emit("Digite o endereço do servidor.")
		return
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(host, p)
	if err != OK:
		join_failed.emit("Não foi possível conectar em %s:%d (erro %d)." % [host, p, err])
		return
	multiplayer.multiplayer_peer = peer
	mode = Mode.CLIENT
	my_token = token
	my_address = address
	my_name = ""
	last_error = ""
	_connect_t = CONNECT_TIMEOUT
	_autosave_t = autosave_interval


## "Trocar de personagem": fecha a conexão e entra de novo com o mesmo token. O servidor tira o herói do
## jogo e responde com a lista da conta (_char_list), como depois do login. false = sem sessão para reusar.
func rejoin() -> bool:
	if my_token == "" or my_address == "":
		return false
	join(my_address, my_token)
	return is_client()


func leave() -> void:
	if multiplayer.multiplayer_peer and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
		if enet != null and enet.host != null:
			enet.host.flush()   # o último relatório de vida/posição sai antes de fechar
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	mode = Mode.OFFLINE
	players.clear()
	enemies.clear()
	remote_players.clear()
	horde_lobby = {}
	char_list = []
	account_name = ""
	_connect_t = 0.0
	Econ.client_reset()
	Hub.client_reset()
	Party.client_reset()
	Social.client_reset()
	Weather.clear_server_time()


func _on_connected_to_server() -> void:
	_no_throttle(1)
	_register.rpc_id(1, my_token, version(), Game.equipment.duplicate(), "")


func _on_connection_failed() -> void:
	_fail("Não foi possível conectar ao servidor.")


func _fail(reason: String) -> void:
	leave()
	join_failed.emit(reason)


func _on_server_disconnected() -> void:
	var in_world := world != null
	if in_world:
		autosave()
	leave()
	if in_world:
		last_error = "Conexão com o servidor perdida. Seu progresso fica salvo no servidor."
		Game.go_to_menu()


@rpc("authority", "call_remote", "reliable")
func _rejected(reason: String) -> void:
	var why := explain_rejection(reason, version())
	if world != null:
		# já estava jogando (a conta entrou em outro lugar): salva e volta ao menu com o aviso
		autosave()
		leave()
		last_error = why
		join_failed.emit(why)
		Game.go_to_menu()
		return
	_fail(why)


## O texto de recusa vem do servidor, que pode ser o antigo: quando o jogador já atualizou e o servidor
## ainda não (o deploy leva alguns minutos depois da release), "Atualize o jogo" estaria errado.
func explain_rejection(reason: String, mine: String) -> String:
	var m := RegEx.create_from_string("servidor: v?([0-9][0-9.]*)").search(reason)
	if reason.begins_with("Versão diferente") and m \
			and Updater.compare_versions(mine, m.get_string(1)) > 0:
		return "O servidor ainda está na v%s e está sendo atualizado para a v%s. Tente de novo em alguns minutos." \
			% [m.get_string(1), mine]
	return reason


@rpc("authority", "call_remote", "reliable")
func _accepted(all_players: Dictionary) -> void:
	_connect_t = 0.0
	players = all_players
	var me: int = multiplayer.get_unique_id()
	if players.has(me):
		my_name = players[me].name
	get_tree().paused = false
	# todo mundo entra direto em Valdoria, onde o personagem estava (Game.spawn_position veio do servidor)
	if Game.hp <= 0.0:
		Game.hp = Game.max_hp()
	Game.go_to_world()   # sem classe ainda: passa antes pela tela de criação


## Chamado pelo mundo quando terminou de montar a cena.
func world_ready(w: Node) -> void:
	world = w
	if is_client():
		_client_ready.rpc_id(1)


func world_closed(w: Node) -> void:
	if world == w:
		world = null
		enemies.clear()
		remote_players.clear()


## Manda vida, mana e posição ao servidor (o personagem mora lá; os pedidos já foram gravados).
func autosave() -> void:
	if world == null or world.get("player") == null:
		return
	var p: Player = world.player
	if is_instance_valid(p):
		Econ.report_vitals(p.global_position if not p.dead else Vector3(0, 0.5, 116), p.model.rotation.y)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and is_client():
		autosave()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST and is_server():
		_server_shutdown()


# ---------------------------------------------------------------- envio (cliente)
func send_player_state(pos: Vector3, yaw: float, vel: Vector3, flags: int, combo: int, attack_t: float) -> void:
	if is_client() and world:
		_player_state.rpc_id(1, pos, yaw, vel, flags, combo, attack_t)


func send_look(look: Dictionary) -> void:
	if is_client():
		_player_look.rpc_id(1, look)


## Healer (cliente): pede ao servidor a Cura no aliado `target_peer` (0 = em si mesmo). Sem valor: o servidor calcula.
func request_heal(target_peer := 0) -> void:
	if is_client():
		_request_heal.rpc_id(1, target_peer)


## Healer (cliente): pede o Escudo de Luz / Banquete do Herói para si e os aliados por perto.
func request_ally_buff(ability_id: String) -> void:
	if is_client():
		_request_ally_buff.rpc_id(1, ability_id)


## Espada com escudo (cliente): o Grito do Bastião terminou; pede o buff para si e o grupo por perto.
func request_party_buff(ability_id: String) -> void:
	if is_client():
		_request_party_buff.rpc_id(1, ability_id)


func send_event(kind: String, a := Vector3.ZERO, b := Vector3.ZERO) -> void:
	if is_client() and world:
		_player_event.rpc_id(1, kind, a, b)


func client_hit_enemy(net_id: int, amount: float, from_pos: Vector3, crit: bool, slow := 0.0, stun := 0.0, pull := 0.0, element = "fisico") -> void:
	if is_client():
		_hit_enemy.rpc_id(1, net_id, amount, from_pos, crit, slow, stun, pull, element)


## Círculo da Provocação Sombria (ver Enemy.apply_taunt): quem aplica é o servidor, com a réplica deste jogador
## como alvo da provocação.
func client_taunt_enemy(net_id: int, hold: float, secs: float) -> void:
	if is_client():
		_taunt_enemy.rpc_id(1, net_id, hold, secs)


## Status elemental da arma encantada (ver Enemy.apply_status): quem aplica é o servidor.
func client_apply_status(net_id: int, el: String, power: float, secs: float) -> void:
	if is_client():
		_apply_status.rpc_id(1, net_id, el, power, secs)


func request_boss() -> void:
	if is_client():
		_request_boss.rpc_id(1)


## Desafio da Horda: build e vida deste jogador (o survival_mode manda a cada segundo).
func horde_send_build(build: Dictionary) -> void:
	if is_client() and multiplayer.multiplayer_peer != null:
		_horde_build.rpc_id(1, build)


## Desafio da Horda: "request" (abrir/entrar na fila), "accept", "decline", "dead", "ready" (bênção
## escolhida) ou "leave" (retirada/abandono).
func horde_send(kind: String) -> void:
	if is_client():
		_horde_msg.rpc_id(1, kind)


func request_horde() -> void:
	horde_send("request")


## XP das gemas coletadas (o nível da horda é do grupo).
func horde_xp(amount: float) -> void:
	if is_client() and amount > 0.0:
		_horde_xp.rpc_id(1, amount)


## Chat: manda uma mensagem para todos os jogadores online.
func send_chat(text: String) -> void:
	var t := _clean_chat(text)
	if is_client() and t != "":
		_chat_send.rpc_id(1, t)


func horde_answer(accept: bool) -> void:
	horde_send("accept" if accept else "decline")
	# resposta otimista: o painel atualiza na hora; o servidor confirma em seguida
	if not horde_lobby.is_empty():
		var me := multiplayer.get_unique_id()
		var members: Array = horde_lobby.get("members", []).filter(func(x) -> bool: return x != me)
		var declined: Array = horde_lobby.get("declined", []).filter(func(x) -> bool: return x != me)
		if accept:
			members.append(me)
		else:
			declined.append(me)
		horde_lobby.members = members
		horde_lobby.declined = declined
		horde_changed.emit()


## Cliente: estou na fila?
func in_horde_lobby() -> bool:
	return multiplayer.get_unique_id() in horde_lobby.get("members", [])


## Cliente: recebi um convite que ainda não respondi?
func horde_invite_pending() -> bool:
	if horde_lobby.is_empty():
		return false
	var me := multiplayer.get_unique_id()
	return not (me in horde_lobby.get("members", [])) and not (me in horde_lobby.get("declined", []))


# ---------------------------------------------------------------- recebimento (cliente)
@rpc("authority", "call_remote", "reliable")
func _player_joined(id: int, info: Dictionary) -> void:
	var known := players.has(id)
	players[id] = info
	if not known:
		Game.notify.emit("%s chegou ao servidor." % info.name, Color(0.6, 0.9, 1.0))
		chat_received.emit("", "%s chegou ao servidor." % info.name)
	# a réplica pode ter sido criada antes (pelo estado) sem nome nem visual
	var rp: Player = remote_players.get(id)
	if rp and is_instance_valid(rp):
		rp.set_display_name(info.name)
		rp.set_title(str(info.get("title", "")))
	_apply_remote_look(id)
	players_changed.emit()


@rpc("authority", "call_remote", "reliable")
func _player_left(id: int) -> void:
	if players.has(id):
		Game.notify.emit("%s saiu." % players[id].name, Color(0.7, 0.75, 0.85))
		chat_received.emit("", "%s saiu." % players[id].name)
	players.erase(id)
	_remove_remote_player(id)
	players_changed.emit()


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func _player_state_relay(id: int, pos: Vector3, yaw: float, vel: Vector3, flags: int, combo: int, attack_t: float) -> void:
	_apply_remote_state(id, pos, yaw, vel, flags, combo, attack_t)


@rpc("authority", "call_remote", "reliable")
func _player_look_relay(id: int, look: Dictionary) -> void:
	if players.has(id):
		players[id].look = look
	_apply_remote_look(id)


@rpc("authority", "call_remote", "reliable")
func _player_event_relay(id: int, kind: String, a: Vector3, b: Vector3) -> void:
	var rp: Player = remote_players.get(id)
	if rp == null or not is_instance_valid(rp):
		return
	rp.play_remote_event(kind, a, b)


@rpc("authority", "call_remote", "reliable")
func _you_were_hit(amount: float, from_pos: Vector3) -> void:
	if world and world.player:
		world.player.take_damage(amount, from_pos)


@rpc("authority", "call_remote", "reliable")
func _you_were_healed(amount: float, _from_peer: int) -> void:
	if world and world.player:
		world.player.receive_heal(amount)


## Buff de um healer aliado. O cliente só aplica ids que existem em buffs.json.
@rpc("authority", "call_remote", "reliable")
func _you_got_buff(buff_id: String, secs: float) -> void:
	if world and world.player and ItemDB.BUFFS.has(buff_id) and secs > 0.0 and secs <= HealRules.MAX_BUFF_SECS:
		Game.add_buff(buff_id, secs)


@rpc("authority", "call_remote", "reliable")
func _you_were_chilled(secs: float, venom: bool) -> void:
	if world and world.player:
		world.player.apply_chill(secs, venom)


@rpc("authority", "call_remote", "reliable")
func _you_were_webbed(secs: float, roots := false) -> void:
	if world and world.player:
		world.player.apply_web(secs, roots)


@rpc("authority", "call_remote", "unreliable")
func _shake(amount: float) -> void:
	if world and world.player:
		world.player.add_shake(amount)


@rpc("authority", "call_remote", "reliable")
func _enemy_spawned(net_id: int, kind: String, pos: Vector3, yaw: float, max_hp: float, hp: float, flags: int,
		level: int, area: String) -> void:
	if world == null or enemies.has(net_id):
		return
	var horde := flags & 1 != 0
	var e := ENEMY.new()
	e.kind = kind
	e.puppet = true
	e.horde = horde
	e.elite = flags & 2 != 0
	e.chief = flags & 4 != 0
	e.level = level
	e.area = area   # a região do ponto de nascimento (o servidor conta a missão por ela)
	e.net_id = net_id
	e.position = pos
	# a cena pode escolher onde os monstros ficam (enemy_parent)
	var parent: Node = world.enemy_parent() if world.has_method("enemy_parent") else world
	parent.add_child(e)
	e.max_hp = max_hp
	e.hp = hp
	e.model.rotation.y = yaw
	e.set_net_target(pos, yaw)
	enemies[net_id] = e
	if e.is_boss:
		if horde:
			# chefe da horda: só importa para quem está no desafio
			var sv := _horde_survival()
			if sv != null:
				sv.boss = e
				if world.get("hud"):
					world.hud.boss = e
			return
		world.boss = e
		if world.get("hud"):
			world.hud.boss = e


@rpc("authority", "call_remote", "unreliable_ordered", 2)
func _enemy_snapshot(snap: PackedFloat32Array) -> void:
	snapshots_received += 1
	var i := 0
	while i + SNAP_STRIDE <= snap.size():
		var e: Enemy = enemies.get(int(snap[i]))
		if e and is_instance_valid(e) and not e.dead:
			e.apply_snapshot(Vector3(snap[i + 1], snap[i + 2], snap[i + 3]), snap[i + 4], snap[i + 5],
				STATES[int(snap[i + 6])], snap[i + 7], ATTACK_KINDS[int(snap[i + 8])], int(snap[i + 9]), int(snap[i + 10]))
		i += SNAP_STRIDE


@rpc("authority", "call_remote", "reliable")
func _enemy_hit_fx(net_id: int, amount: float, crit: bool, em := 1.0) -> void:
	var e: Enemy = enemies.get(net_id)
	if e and is_instance_valid(e):
		e.show_hit(amount, crit, em)


@rpc("authority", "call_remote", "reliable")
func _enemy_gone(net_id: int) -> void:
	var e: Enemy = enemies.get(net_id)
	enemies.erase(net_id)
	if e and is_instance_valid(e):
		e.gone_fx()   # a cópia do Arauto vira fumaça
		e.queue_free()


## Área de interesse: estes monstros saíram do conjunto deste jogador (longe, teleporte). Não morreram: a réplica
## só é apagada, sem efeito. Se voltarem para perto, o servidor manda o _enemy_spawned de novo (mesmo net_id).
@rpc("authority", "call_remote", "reliable")
func _enemy_unseen(ids: PackedInt32Array) -> void:
	for net_id in ids:
		var e: Enemy = enemies.get(net_id)
		enemies.erase(net_id)
		if e and is_instance_valid(e):
			e.queue_free()


@rpc("authority", "call_remote", "reliable")
func _enemy_died(net_id: int) -> void:
	var e: Enemy = enemies.get(net_id)
	enemies.erase(net_id)
	if e and is_instance_valid(e) and not e.dead:
		e.die_visual()


@rpc("authority", "call_remote", "reliable")
func _enemy_guarded(net_id: int) -> void:
	var e: Enemy = enemies.get(net_id)
	enemies.erase(net_id)
	if e and is_instance_valid(e) and not e.dead:
		e.die_visual()
		e.guard_fx()


@rpc("authority", "call_remote", "reliable")
func _kill_reward(_kind: String, _xp: int, _pos: Vector3) -> void:
	# só o efeito no cliente: XP, abate e loot chegam pelo Econ (estado do servidor; o espólio voa por Econ._loot_fx)
	Game.kill_lifesteal()


# ---------------------------------------------------------------- réplicas de jogadores
func _apply_remote_state(id: int, pos: Vector3, yaw: float, vel: Vector3, flags: int, combo: int, attack_t: float) -> void:
	# servidor: a réplica fica em Valdoria; cliente: só quem está na mesma zona
	var parent: Node = world
	if is_server():
		last_pos[id] = pos
		if zone_of(id) != "world":
			return
	elif zone_of(id) != zone_of(multiplayer.get_unique_id()):
		return
	if parent == null:
		return
	var rp: Player = remote_players.get(id)
	if rp == null or not is_instance_valid(rp):
		rp = PLAYER.new()
		rp.remote = true
		rp.peer_id = id
		rp.display_name = players[id].name if players.has(id) else "?"
		rp.display_title = str(players[id].get("title", "")) if players.has(id) else ""
		# já nasce com o corpo do visual conhecido (sem montar o masculino para trocar em seguida)
		rp.model_body = KnightLook.body_key(players[id].get("look", {}).get("body", "")) if players.has(id) else "m"
		rp.position = pos
		parent.add_child(rp)
		remote_players[id] = rp
		_apply_remote_look(id)
	rp.apply_net_state(pos, yaw, vel, flags, combo, attack_t)


func _apply_remote_look(id: int) -> void:
	var rp: Player = remote_players.get(id)
	if rp and is_instance_valid(rp) and players.has(id):
		rp.apply_look(players[id].get("look", {}))


func _remove_remote_player(id: int) -> void:
	var rp: Player = remote_players.get(id)
	remote_players.erase(id)
	if rp and is_instance_valid(rp):
		rp.queue_free()


# ================================================================ Desafio da Horda em grupo
# ---------------------------------------------------------------- servidor
@rpc("any_peer", "call_remote", "reliable")
func _horde_msg(kind: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id) or not players[id].ready:
		return
	var run: Node = horde_run if horde_run != null and is_instance_valid(horde_run) else null
	if kind in ["request", "accept"] and not server_has_class(id):
		_horde_notice.rpc_id(id, "Escolha sua classe antes de entrar no Desafio da Horda.")
		return
	match kind:
		"request":
			_server_horde_request(id)
		"accept", "decline":
			_server_horde_answer(id, kind == "accept")
		"dead":
			if run:
				run.server_player_dead(id)
		"ready":
			if run:
				run.server_player_ready(id)
		"lv_ready":
			if run:
				run.server_player_lv_ready(id)
		"leave":
			if run:
				run.server_player_left(id)


@rpc("any_peer", "call_remote", "reliable")
func _horde_xp(amount: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id):
		return
	if horde_run != null and is_instance_valid(horde_run):
		horde_run.server_add_xp(id, amount)


## Cliente → servidor: build e vida do jogador na horda (placar do Tab e combos do grupo).
@rpc("any_peer", "call_remote", "reliable")
func _horde_build(build: Dictionary) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id):
		return
	if horde_run != null and is_instance_valid(horde_run):
		horde_run.server_player_build(id, _clean_build(build))


## Só armas, passivas e bênçãos conhecidas, com números nos limites (o dicionário vem do cliente).
static func _clean_build(b: Dictionary) -> Dictionary:
	var out := {"lv": clampi(int(b.get("lv", 1)), 1, 999), "hp": clampf(float(b.get("hp", 0.0)), 0.0, 1.0),
		"c": clampi(int(b.get("c", 0)), 0, 1000000), "w": {}, "p": {}, "b": {}}
	for key in [["w", UPG.WEAPONS, UPG.MAX_LEVEL], ["p", UPG.PASSIVES, UPG.MAX_LEVEL], ["b", UPG.BLESSINGS, 99]]:
		var src = b.get(key[0], {})
		if not (src is Dictionary):
			continue
		for id in src:
			if key[1].has(str(id)):
				out[key[0]][str(id)] = clampi(int(src[id]), 0, key[2])
	return out


func _server_horde_request(id: int) -> void:
	if not Game.HORDE_ENABLED:
		_horde_notice.rpc_id(id, "O Desafio da Horda está fechado por enquanto.")
		return
	if horde_run != null and is_instance_valid(horde_run):
		var names: Array[String] = []
		for pid in horde_run.team:
			names.append(str(horde_run.team[pid].name))
		_horde_notice.rpc_id(id, "Já há um Desafio da Horda em andamento (%s). Aguarde terminar." % ", ".join(names))
		return
	if not _lobby.is_empty():
		_server_horde_answer(id, true)   # já existe fila: entra nela
		return
	_lobby = {"leader": id, "members": {id: true}, "declined": {}, "t": HORDE_LOBBY_TIME}
	print("[server] %s abriu o Desafio da Horda" % players[id].name)
	_lobby_check_answered()
	_broadcast_lobby()


func _server_horde_answer(id: int, accept: bool) -> void:
	if _lobby.is_empty():
		if accept and players.has(id):
			_horde_notice.rpc_id(id, "O convite já expirou.")
		return
	if accept:
		_lobby.members[id] = true
		_lobby.declined.erase(id)
	else:
		_lobby.members.erase(id)
		_lobby.declined[id] = true
	if _lobby.members.is_empty():
		_lobby = {}
		print("[server] fila do Desafio da Horda cancelada")
	else:
		if not _lobby.members.has(_lobby.leader):
			_lobby.leader = _lobby.members.keys()[0]
		_lobby_check_answered()
	_broadcast_lobby()


## Todos os jogadores online já responderam: começa logo (alguns segundos para se preparar).
func _lobby_check_answered() -> void:
	for pid in _ready_peers():
		if not _lobby.members.has(pid) and not _lobby.declined.has(pid):
			return
	_lobby.t = minf(_lobby.t, HORDE_LOBBY_ALL)


func _lobby_state() -> Dictionary:
	if _lobby.is_empty():
		return {}
	var names: Array[String] = []
	for pid in _lobby.members:
		if players.has(pid):
			names.append(str(players[pid].name))
	return {"leader": str(players[_lobby.leader].name) if players.has(_lobby.leader) else "?",
		"members": _lobby.members.keys(), "names": names, "declined": _lobby.declined.keys(), "t": _lobby.t}


## A fila vai a quem está em Valdoria.
func _broadcast_lobby() -> void:
	var st := _lobby_state()
	for pid in _ready_peers():
		_horde_lobby.rpc_id(pid, st)


func _horde_launch() -> void:
	# alguém da fila ainda está carregando Valdoria: adia um pouco, até HORDE_TRAVEL_WAIT
	var waited := float(_lobby.get("travel", 0.0))
	if waited < HORDE_TRAVEL_WAIT:
		for pid in _lobby.members:
			if players.has(pid) and zone_of(pid) == "loading":
				_lobby["travel"] = waited + HORDE_TRAVEL_STEP
				_lobby.t = HORDE_TRAVEL_STEP
				return
	var team := {}
	for pid in _lobby.members:
		if not players.has(pid) or not players[pid].ready or not server_has_class(pid):
			continue
		# a partida acontece em Valdoria: só entra quem está lá
		if zone_of(pid) != "world":
			_horde_notice.rpc_id(pid, "Você não chegou a tempo ao portal.")
			continue
		var rp: Player = remote_players.get(pid)
		if rp and is_instance_valid(rp) and rp.dead:
			_horde_notice.rpc_id(pid, "Você estava caído e ficou fora do Desafio da Horda.")
			continue
		team[pid] = {"name": players[pid].name, "dead": false, "ready": false, "lv_ready": true}
	_lobby = {}
	_broadcast_lobby()
	if team.is_empty() or world == null or not world.has_method("server_start_horde"):
		return
	# os clientes montam a partida antes da rodada 1 chegar (RPCs confiáveis chegam em ordem)
	var slot := 0
	for pid in team:
		_horde_start.rpc_id(pid, team, slot, horde_round_time)
		slot += 1
	horde_run = world.server_start_horde(team, horde_round_time)


func horde_run_ended(run: Node) -> void:
	if horde_run == run:
		horde_run = null


## Servidor: manda uma RPC da horda para um jogador (usado pelo survival_mode do servidor).
func horde_rpc(pid: int, method: String, args: Array) -> void:
	if players.has(pid):
		callv("rpc_id", [pid, method] + args)


func _horde_peer_gone(id: int) -> void:
	if not _lobby.is_empty():
		var was_member: bool = _lobby.members.has(id)
		_lobby.declined.erase(id)
		if was_member:
			_server_horde_answer(id, false)
			if not _lobby.is_empty():
				_lobby.declined.erase(id)
		else:
			_lobby_check_answered()
			_broadcast_lobby()
	if horde_run != null and is_instance_valid(horde_run):
		horde_run.server_player_left(id)


# ---------------------------------------------------------------- cliente
func _horde_survival() -> Node:
	if world == null:
		return null
	var sv = world.get("survival")
	return sv if sv != null and sv.get("role") == "client" else null


@rpc("authority", "call_remote", "reliable")
func _horde_lobby(state: Dictionary) -> void:
	var was_open := not horde_lobby.is_empty()
	horde_lobby = state
	horde_lobby_t = float(state.get("t", 0.0))
	if not was_open and not state.is_empty() and horde_invite_pending() and _horde_survival() == null:
		Game.notify.emit("%s abriu o Portal do Desafio! [Y] entrar · [N] recusar" % state.leader, Color(0.85, 0.6, 1.0))
		Sfx.play("quest", 0.0)
	horde_changed.emit()


@rpc("authority", "call_remote", "reliable")
func _horde_start(team: Dictionary, slot: int, round_time: float) -> void:
	horde_lobby = {}
	horde_changed.emit()
	if world and world.has_method("start_survival_net"):
		world.start_survival_net(team, slot, round_time)


@rpc("authority", "call_remote", "reliable")
func _horde_round_start(n: int, t: float, event: String, hunt: int) -> void:
	var sv := _horde_survival()
	if sv:
		sv.net_round_start(n, t, event, hunt)


@rpc("authority", "call_remote", "reliable")
func _horde_round_end(n: int, break_t: float) -> void:
	var sv := _horde_survival()
	if sv:
		sv.net_round_end(n, break_t)


@rpc("authority", "call_remote", "reliable")
func _horde_levelup(level: int, xp: float, picks: int, timeout: float) -> void:
	var sv := _horde_survival()
	if sv:
		sv.net_levelup(level, xp, clampi(picks, 1, 20), timeout)


@rpc("authority", "call_remote", "reliable")
func _horde_resume(level: int, xp: float) -> void:
	var sv := _horde_survival()
	if sv:
		sv.net_resume(level, xp)


@rpc("authority", "call_remote", "reliable")
func _horde_state(level: int, xp: float) -> void:
	var sv := _horde_survival()
	if sv:
		sv.net_state(level, xp)


@rpc("authority", "call_remote", "reliable")
func _horde_fx(kind: String, pos: Vector3) -> void:
	var sv := _horde_survival()
	if sv:
		sv.net_fx(kind, pos)


@rpc("authority", "call_remote", "reliable")
func _horde_bonus(kind: String) -> void:
	var sv := _horde_survival()
	if sv:
		sv.net_bonus(kind)


@rpc("authority", "call_remote", "reliable")
func _horde_kill(kind: String, pos: Vector3, tier: int) -> void:
	var sv := _horde_survival()
	if sv and ENEMY.TYPES.has(kind):
		sv.net_kill(kind, pos, clampi(tier, 0, 2))


@rpc("authority", "call_remote", "reliable")
func _horde_team(team: Dictionary) -> void:
	var sv := _horde_survival()
	if sv:
		sv.net_team(team)


@rpc("authority", "call_remote", "reliable")
func _horde_over(reason: String) -> void:
	var sv := _horde_survival()
	if sv:
		sv.end_run(reason, true)


@rpc("authority", "call_remote", "reliable")
func _horde_notice(text: String) -> void:
	Game.notify.emit(text, Color(1, 0.7, 0.5))


# ================================================================ chat
func _clean_chat(text: String) -> String:
	var t := ""
	for ch in text.strip_edges():
		# sem quebras de linha nem caracteres de controle
		t += " " if ch.unicode_at(0) < 32 else ch
	return t.strip_edges().substr(0, CHAT_MAX)


@rpc("any_peer", "call_remote", "reliable")
func _chat_send(text: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not is_server() or not players.has(id) or not players[id].ready:
		return
	var t := _clean_chat(text)
	if t == "":
		return
	if not chat_allow(id):
		return
	var from: String = players[id].name
	print("[chat] %s: %s" % [from, t])
	# o chat é do servidor inteiro
	var to: Array = []
	for pid in _all_peers():
		if players[pid].ready:
			_chat_msg.rpc_id(pid, from, t)
			if metrics:
				to.append(pid)
	if metrics:
		metrics.sent_args("chat_msg", to, [from, t])


## Servidor: anti-spam do chat (vale também para os sussurros do Social). false = avisou o peer e recusou.
func chat_allow(id: int) -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	var recent: Array = _chat_log.get(id, []).filter(func(x: float) -> bool: return now - x < CHAT_WINDOW)
	if recent.size() >= CHAT_BURST:
		_chat_msg.rpc_id(id, "", "Calma! Espere alguns segundos para mandar outra mensagem.")
		return false
	recent.append(now)
	_chat_log[id] = recent
	return true


## Texto de chat limpo (sem quebras nem controle, até CHAT_MAX); "" se não sobrou nada.
func clean_chat(text: String) -> String:
	return _clean_chat(text)


@rpc("authority", "call_remote", "reliable")
func _chat_msg(from: String, text: String) -> void:
	chat_received.emit(from, text)

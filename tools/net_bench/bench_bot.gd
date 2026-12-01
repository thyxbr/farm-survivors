extends Node
## Cliente de medição (Etapa 2, Passo 1): o cliente de verdade, headless, que entra num servidor local de teste,
## vai para um cenário de BenchScenarios e fica andando (e batendo, nos cenários de combate) durante um tempo,
## mandando o estado como um jogador. No fim grava um JSON com o que ele RECEBEU (bytes e pacotes do ENet,
## snapshots por segundo, monstros e jogadores replicados, RTT) e sai.
##   servidor: godot --headless --path . -- --server --port=P --http-port=H --db=<banco novo> --test --metrics=<arq>
##   cliente:  godot --headless --path . res://tools/net_bench/bench_bot.tscn -- --benchbot=127.0.0.1:P
##             --auth-url=http://127.0.0.1:H --name=Bot1 --class=warrior --bench-scenario=city --bench-index=0
##             --bench-duration=60 --bench-out=<arquivo.json>
## Usa contas de teste (senha fixa) num banco descartável. Não muda nada do jogo: só move o próprio personagem.

const SCEN := preload("res://scripts/server/bench_scenarios.gd")
const PASS := "bench-1234"
const HIT_RANGE := 7.0
const HIT_EVERY := 1.0
const HIT_DMG := 25.0

var address := "127.0.0.1"
var my_name := "Bot"
var scenario := "spread"
var index := 0
var duration := 60.0
var warmup := 10.0
var out_path := ""

var _active := false
var _home := Vector3.ZERO
var _r := 10.0
var _a := 0.0
var _dir := 1.0
var _spd := 4.5
var _hit_t := 0.0
var _t := 0.0
var _samples: Array = []
var _sample_t := 0.0
var _snap0 := 0
var _hits := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--benchbot="):
			address = a.substr(11)
		elif a.begins_with("--name="):
			my_name = a.substr(7)
		elif a.begins_with("--bench-scenario="):
			scenario = a.substr(17)
		elif a.begins_with("--bench-index="):
			index = int(a.substr(14))
		elif a.begins_with("--bench-duration="):
			duration = float(a.substr(17))
		elif a.begins_with("--bench-warmup="):
			warmup = float(a.substr(15))
		elif a.begins_with("--bench-out="):
			out_path = a.substr(12)
	Econ.solo_save_path = "user://benchbot_%s.json" % my_name
	_run()


func _run() -> void:
	var reg: Dictionary = await Auth.register(address, my_name, PASS)
	var log_r: Dictionary = await Auth.login(address, my_name, PASS)
	if not log_r.ok:
		print("BENCHBOT %s: login falhou (%s / %s)" % [my_name, log_r.get("err", "?"), reg.get("err", "")])
		_write({"ok": false, "err": "login"})
		get_tree().quit(1)
		return
	Network.join(address, str(log_r.token))
	var t := 0.0
	while (Network.world == null or Network.world.get("player") == null or not Network.world.get("built")) and t < 60.0:
		await get_tree().create_timer(0.25).timeout
		t += 0.25
	if Network.world == null or Network.world.get("player") == null:
		print("BENCHBOT %s: não entrou no mundo" % my_name)
		_write({"ok": false, "err": "world"})
		get_tree().quit(1)
		return
	var anchors: Array = SCEN.anchors(scenario)
	var an: Array = anchors[index % anchors.size()]
	_home = an[0]
	_r = maxf(2.0, float(an[1]) * (0.35 + 0.65 * fposmod(index * 0.618, 1.0)))
	_a = index * 2.399963
	_dir = 1.0 if index % 2 == 0 else -1.0
	var p: Player = Network.world.player
	p.invuln = 1e9   # o bot não morre: a medição não pode parar por causa de um monstro
	p.global_position = _home + Vector3(cos(_a) * _r, 2.0, sin(_a) * _r)
	p.velocity = Vector3.ZERO
	_active = true
	_snap0 = Network.snapshots_received
	_pop_enet()   # zera os contadores do host do cliente
	print("BENCHBOT %s: no cenário %s (%s, r %.0f)" % [my_name, scenario, _home, _r])


func _physics_process(delta: float) -> void:
	if not _active:
		return
	var w = Network.world
	if w == null or not is_instance_valid(w.player):
		return
	var p: Player = w.player
	p.invuln = 1e9
	_a += _dir * _spd * delta / _r
	var target := _home + Vector3(cos(_a) * _r, 0, sin(_a) * _r)
	var flat := Vector3(target.x - p.global_position.x, 0, target.z - p.global_position.z)
	if flat.length() > 6.0:
		p.global_position = Vector3(target.x, p.global_position.y + 1.0, target.z)   # voltou de longe (empurrão)
	else:
		p.global_position += flat   # anda pelo círculo; a gravidade do próprio jogador assenta no chão
	if SCEN.fights(scenario):
		_hit_t -= delta
		if _hit_t <= 0.0:
			_hit_t = HIT_EVERY
			var e := _nearest_enemy(p.global_position)
			if e != null:
				Network.client_hit_enemy(e.net_id, HIT_DMG, p.global_position, false)
				_hits += 1


func _nearest_enemy(at: Vector3) -> Enemy:
	var best: Enemy = null
	var bd := HIT_RANGE * HIT_RANGE
	for id in Network.enemies:
		var e: Enemy = Network.enemies[id]
		if is_instance_valid(e) and not e.dead:
			var d := e.global_position.distance_squared_to(at)
			if d < bd:
				bd = d
				best = e
	return best


func _process(delta: float) -> void:
	if not _active:
		return
	_t += delta
	_sample_t += delta
	if Network.world == null or not is_instance_valid(Network.world.player):
		_active = false   # o servidor caiu ou fechou antes do fim: grava o que tem
		_write({"ok": false, "err": "desconectado", "last_error": Network.last_error, "at_t": _t,
			"world_null": Network.world == null})
		print("BENCHBOT %s: perdeu o mundo em t=%.1f (%s)" % [my_name, _t, Network.last_error])
		get_tree().quit(1)
		return
	if _sample_t >= 5.0:
		var enet := _pop_enet()
		var row := {"t": _t, "warmup": _t < warmup,
			"recv_kb_s": enet.recv / _sample_t / 1024.0, "recv_packets_s": enet.recv_pk / _sample_t,
			"sent_kb_s": enet.sent / _sample_t / 1024.0, "sent_packets_s": enet.sent_pk / _sample_t,
			"snapshots_s": (Network.snapshots_received - _snap0) / _sample_t,
			"enemies_replicated": Network.enemies.size(), "players_replicated": Network.remote_players.size(),
			"rtt_ms": _rtt(), "fps": Engine.get_frames_per_second(),
			"process_ms": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			"physics_ms": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			"map": Regions.region_at(Network.world.player.global_position)}
		_samples.append(row)
		_snap0 = Network.snapshots_received
		_sample_t = 0.0
	if _t >= duration + warmup:
		_active = false
		_write({"ok": true})
		await get_tree().create_timer(0.3).timeout
		Network.leave()
		get_tree().quit(0)


func _pop_enet() -> Dictionary:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null or enet.host == null:
		return {"recv": 0.0, "recv_pk": 0.0, "sent": 0.0, "sent_pk": 0.0}
	var h := enet.host
	return {"recv": h.pop_statistic(ENetConnection.HOST_TOTAL_RECEIVED_DATA),
		"recv_pk": h.pop_statistic(ENetConnection.HOST_TOTAL_RECEIVED_PACKETS),
		"sent": h.pop_statistic(ENetConnection.HOST_TOTAL_SENT_DATA),
		"sent_pk": h.pop_statistic(ENetConnection.HOST_TOTAL_SENT_PACKETS)}


func _rtt() -> float:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return -1.0
	var pp := enet.get_peer(1)
	return pp.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME) if pp != null else -1.0


func _write(extra: Dictionary) -> void:
	if out_path == "":
		return
	var keep := _samples.filter(func(s: Dictionary) -> bool: return not s.warmup)
	var avg := {}
	for k in ["recv_kb_s", "recv_packets_s", "sent_kb_s", "sent_packets_s", "snapshots_s", "enemies_replicated",
			"players_replicated", "rtt_ms", "fps", "process_ms", "physics_ms"]:
		var tot := 0.0
		for s in keep:
			tot += float(s[k])
		avg[k] = tot / keep.size() if not keep.is_empty() else 0.0
	var d := {"name": my_name, "scenario": scenario, "index": index, "hits_sent": _hits, "avg": avg, "samples": _samples}
	d.merge(extra)
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(d, "  "))
		f.close()

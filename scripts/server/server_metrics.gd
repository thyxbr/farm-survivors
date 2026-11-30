extends Node
## Instrumentação do servidor dedicado (Etapa 2, Passo 1). Só existe com `--metrics=<arquivo.jsonl>`: sem a
## opção, o Network nem cria este nó e nada muda no jogo. Só observa: não muda IA, rede, grupo nem mapas.
##
## A cada `--metrics-interval=S` (padrão 5 s) grava uma linha JSON com:
##   jogadores (reais e sintéticos) por mapa e por região com nome; monstros (vivos, acordados, dormindo, por
##   estado e por mapa); entidades replicadas por jogador; mensagens e bytes de payload por tipo e por peer;
##   bytes e pacotes do ENet (medidos pelo host); tempo de `process` por quadro e de `physics` por PASSO (o
##   monitor TIME_PHYSICS_PROCESS é de um passo), intervalo real entre quadros e passos por quadro (média, p99,
##   máximo); custo de montar o snapshot; memória; RTT e perda por peer.
## O fator de cabeçalho por RPC (RPC_OVERHEAD) e os fragmentos (ENET_MTU) são aproximações; o total do ENet de
## cada amostra é medido e serve de conferência ("calibration" no resumo).
## No fim (`--metrics-duration=S`, depois sai do servidor) grava uma linha "summary" com as médias da coleta
## (o aquecimento `--metrics-warmup=S` fica de fora) e a estimativa de banda para N jogadores.
##
## Carga sintética (`--bench-synth=N --bench-scenario=spread|region|city|combat|dungeon`): N réplicas de jogador
## criadas aqui no servidor, as mesmas `Player` remotas que o servidor cria para quem conecta, andando pelo
## cenário. Elas acordam e atraem os monstros (CPU de verdade), mas não são peers: não recebem pacotes. Servem
## para medir o custo de processamento com mais de MAX_PLAYERS (8) jogadores, que hoje o ENet recusa.
## No cenário `combat`/`dungeon`, cada uma bate (Enemy.take_damage, o mesmo que o _hit_enemy faz) no monstro
## mais perto a até HIT_RANGE m a cada HIT_EVERY s.

const PLAYER := preload("res://scripts/player/player.gd")
const SCEN := preload("res://scripts/server/bench_scenarios.gd")
## Estimativa do cabeçalho de um RPC do Godot (comando, id do nó e do método), em bytes. NÃO MEDIDA: a
## comparação com o total do ENet (campo "calibration") diz o quanto ela erra.
const RPC_OVERHEAD := 8
## MTU de dados do ENet (pacote maior que isso é fragmentado).
const ENET_MTU := 1392
const HIT_RANGE := 7.0
const HIT_EVERY := 1.0
const HIT_DMG := 25.0
const SYNTH_PEER_BASE := -100000   # peer_id das réplicas sintéticas (negativo: nunca colide com um peer do ENet)

var out_path := ""
var interval := 5.0
var duration := 0.0
var warmup := 0.0
var synth_n := 0
var scenario := "spread"
var label := ""
## Sonda (`--bench-synth-probe`): as réplicas sintéticas ficam com o _physics_process e o _process desligados, para
## separar o custo do script do Player remoto do custo que os monstros têm por haver mais jogadores.
var synth_probe := false

var _f: FileAccess
var _t := 0.0          # desde a última amostra
var _clock := 0.0      # desde o início da coleta (o mundo pronto)
var _started := false
var _frames_proc: PackedFloat32Array = []
var _frames_phys: PackedFloat32Array = []
var _frames_wall: PackedFloat32Array = []   # intervalo real entre quadros (ms): 16,7 com o servidor em dia
var _last_us := 0
var _steps: PackedFloat32Array = []        # passos de física por quadro
var _steps_now := 0
var _driver_us: PackedFloat32Array = []    # custo do próprio gerador de carga sintética por passo (µs)
var _snap_build_us: PackedFloat32Array = []
var _msgs := {}        # tipo -> {"count": envios (1 por destinatário), "bytes": payload estimado, "calls": chamadas}
var _peer_bytes := {}  # peer -> bytes de payload estimado
var _peer_msgs := {}   # peer -> mensagens
var _recv := {}        # tipo -> contagem (cliente -> servidor)
var _snap_last_bytes := 0
var _snap_last_rows := 0
## Área de interesse (só com ela ligada): linhas por jogador e montadas por envio, tempo do refresh, conjuntos e
## o que iria às réplicas sintéticas.
var _aoi_on := false
var _aoi_peer_rows := {}   # peer -> linhas no último snapshot dele
var _aoi_rows_hist: PackedFloat32Array = []
var _aoi_built_hist: PackedFloat32Array = []
var _aoi_refresh_us: PackedFloat32Array = []
var _aoi_dirty_us: PackedFloat32Array = []
var _aoi_observers := 0
var _virtual := {}         # tipo -> {"count", "bytes"} (réplicas sintéticas: não enviado)
var _virtual_rows: PackedFloat32Array = []
var _samples: Array = []
var _synth: Array = []          # [{"node": Player, "home": Vector3, "r": float, "a": float, "spd": float, "hit": float}]
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 1000   # depois do resto do quadro: lê o tempo do quadro que acabou
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--metrics="):
			out_path = a.substr(10)
		elif a.begins_with("--metrics-interval="):
			interval = maxf(0.5, float(a.substr(19)))
		elif a.begins_with("--metrics-duration="):
			duration = maxf(0.0, float(a.substr(19)))
		elif a.begins_with("--metrics-warmup="):
			warmup = maxf(0.0, float(a.substr(17)))
		elif a.begins_with("--metrics-label="):
			label = a.substr(16)
		elif a.begins_with("--bench-synth="):
			synth_n = maxi(0, int(a.substr(14)))
		elif a.begins_with("--bench-scenario="):
			scenario = a.substr(17)
		elif a == "--bench-synth-probe":
			synth_probe = true
	# réplicas sintéticas atraem monstros de verdade: só num servidor de teste (--test, banco descartável)
	if synth_n > 0 and not "--test" in OS.get_cmdline_user_args():
		printerr("[metrics] --bench-synth exige --test (servidor de teste): carga sintética desligada")
		synth_n = 0
	_rng.seed = 20261127
	_f = FileAccess.open(out_path, FileAccess.WRITE)
	if _f == null:
		printerr("[metrics] não consegui abrir %s" % out_path)
	print("[metrics] coletando em %s (intervalo %.1f s, duração %.0f s, aquecimento %.0f s, sintéticos %d, cenário %s)" % [
		out_path, interval, duration, warmup, synth_n, scenario])


# ---------------------------------------------------------------- ganchos chamados pelo Network
## Uma mensagem servidor -> clientes: `peers` destinatários, `payload` bytes de argumentos de cada uma.
func sent(kind: String, peers: Array, payload: int) -> void:
	var m: Dictionary = _msgs.get(kind, {"count": 0, "bytes": 0, "calls": 0})
	var b := payload + RPC_OVERHEAD
	m.count += peers.size()
	m.bytes += b * peers.size()
	m.calls += 1
	_msgs[kind] = m
	for pid in peers:
		_peer_bytes[pid] = int(_peer_bytes.get(pid, 0)) + b
		_peer_msgs[pid] = int(_peer_msgs.get(pid, 0)) + 1


## Uma mensagem servidor -> um cliente, com os argumentos (o tamanho vem do var_to_bytes).
func sent_args(kind: String, peers: Array, args: Array) -> void:
	sent(kind, peers, var_to_bytes(args).size() - 8)   # tira o cabeçalho do Array


func received(kind: String) -> void:
	_recv[kind] = int(_recv.get(kind, 0)) + 1


func snapshot_built(rows: int, bytes: int, build_us: int) -> void:
	_snap_last_rows = rows
	_snap_last_bytes = bytes
	_snap_build_us.append(build_us)


# ---------------------------------------------------------------- área de interesse (Passo 2)
## Snapshot por jogador (Network._send_enemy_snapshot_aoi): `per_peer` peer -> linhas mandadas a ele; `built`
## linhas montadas neste envio (uma por monstro de algum conjunto). "rows"/"bytes" passam a ser a média por
## jogador pronto, para comparar com o snapshot inteiro de antes.
func aoi_snapshot(per_peer: Dictionary, built: int, build_us: int) -> void:
	_aoi_on = true
	var tot := 0
	for pid in per_peer:
		tot += int(per_peer[pid])
		_aoi_peer_rows[pid] = int(per_peer[pid])
	var avg := float(tot) / per_peer.size() if not per_peer.is_empty() else 0.0
	_snap_last_rows = roundi(avg)
	_snap_last_bytes = roundi(8 + avg * 11 * 4) if avg > 0.0 else 0
	_aoi_rows_hist.append(avg)
	_aoi_built_hist.append(built)
	_snap_build_us.append(build_us)


## Um refresh dos conjuntos (Network._aoi_update): `full` = o ciclo de todos; `observers` = jogadores + sintéticos.
func aoi_refreshed(full: bool, observers: int, us: int) -> void:
	_aoi_on = true
	if full:
		_aoi_refresh_us.append(us)
		_aoi_observers = observers
	else:
		_aoi_dirty_us.append(us)


## Mensagem que a AOI MANDARIA a uma réplica sintética (não é peer: nada sai). Conta à parte ("virtual").
func virtual_sent(kind: String, count: int, payload: int) -> void:
	if count <= 0:
		return
	var m: Dictionary = _virtual.get(kind, {"count": 0, "bytes": 0})
	m.count += count
	m.bytes += count * (payload + RPC_OVERHEAD)
	_virtual[kind] = m


func virtual_rows(rows: int) -> void:
	_virtual_rows.append(rows)


## Posição de cada réplica sintética (peer_id negativo -> posição), para a AOI calcular os conjuntos delas.
func synth_observers() -> Dictionary:
	var out := {}
	for s in _synth:
		var rp: Player = s.node
		if is_instance_valid(rp):
			out[rp.peer_id] = rp.global_position
	return out


# ---------------------------------------------------------------- quadro
func _physics_process(_delta: float) -> void:
	if not _started:
		if Network.world != null and Network.world.get("built"):
			_started = true
			_spawn_synth()
			print("[metrics] mundo pronto: coleta começou")
		return
	_steps_now += 1
	var t0 := Time.get_ticks_usec()
	_drive_synth(_delta)
	_driver_us.append(Time.get_ticks_usec() - t0)


func _process(delta: float) -> void:
	if not _started:
		return
	var now := Time.get_ticks_usec()
	if _last_us > 0:
		_frames_wall.append((now - _last_us) / 1000.0)
		_steps.append(_steps_now)   # passos de física neste quadro (> 1 = o servidor está correndo atrás)
	_steps_now = 0
	_last_us = now
	_frames_proc.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
	_frames_phys.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
	_t += delta
	_clock += delta
	if _t >= interval:
		_sample()
		_t = 0.0
	if duration > 0.0 and _clock >= duration + warmup:
		_finish()


# ---------------------------------------------------------------- amostra
func _sample() -> void:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	var host: ENetConnection = enet.host if enet != null else null
	var sent_data := 0.0
	var sent_pk := 0.0
	var recv_data := 0.0
	var recv_pk := 0.0
	if host != null:
		sent_data = host.pop_statistic(ENetConnection.HOST_TOTAL_SENT_DATA)
		sent_pk = host.pop_statistic(ENetConnection.HOST_TOTAL_SENT_PACKETS)
		recv_data = host.pop_statistic(ENetConnection.HOST_TOTAL_RECEIVED_DATA)
		recv_pk = host.pop_statistic(ENetConnection.HOST_TOTAL_RECEIVED_PACKETS)
	var dt := _t
	var real_ready: Array = Network._ready_peers()
	var peers_info := {}
	for pid in Network.players:
		var info := {"zone": Network.zone_of(pid), "bytes_s": float(_peer_bytes.get(pid, 0)) / dt,
			"msgs_s": float(_peer_msgs.get(pid, 0)) / dt}
		var pos = Network.last_pos.get(pid)
		if pos is Vector3:
			info["map"] = Regions.region_at(pos)
			info["area"] = Regions.area_at(pos)
		var pp := enet.get_peer(pid) if enet != null else null
		if pp != null:
			info["rtt_ms"] = pp.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME)
			info["loss"] = pp.get_statistic(ENetPacketPeer.PEER_PACKET_LOSS) / float(ENetPacketPeer.PACKET_LOSS_SCALE)
		if _aoi_on:
			info["aoi_rows"] = int(_aoi_peer_rows.get(pid, 0))
			info["aoi_set"] = Network.aoi.set_of(pid).size() if Network.aoi != null else 0
		peers_info[str(pid)] = info
	var row := {
		"t": snappedf(_clock, 0.01), "label": label, "scenario": scenario, "warmup": _clock < warmup + 0.5,
		"players": {"real": Network.players.size(), "ready": real_ready.size(), "synthetic": _synth.size(),
			"by_map": _players_by("map"), "by_area": _players_by("area")},
		"enemies": _enemy_counts(),
		"replicated_per_player": {"enemies": _snap_last_rows, "players": maxi(real_ready.size() - 1, 0)},
		"snapshot": {"rows": _snap_last_rows, "bytes": _snap_last_bytes, "fragments": ceili(float(_snap_last_bytes) / ENET_MTU),
			"build_us": _stats(_snap_build_us)},
		"frame_ms": {"process": _stats(_frames_proc), "physics": _stats(_frames_phys),
			"total": _stats(_sum(_frames_proc, _frames_phys)), "wall": _stats(_frames_wall),
			"over_33ms": _count_over(_frames_wall, 33.3), "physics_steps": _stats(_steps),
			"synth_driver_us": _stats(_driver_us)},
		"fps": Engine.get_frames_per_second(),
		"msgs_s": _per_s(_msgs, dt),
		"recv_s": _per_s_int(_recv, dt),
		"payload_out_bytes_s": _total_bytes(_msgs) / dt,
		"enet": {"sent_bytes_s": sent_data / dt, "sent_packets_s": sent_pk / dt,
			"recv_bytes_s": recv_data / dt, "recv_packets_s": recv_pk / dt},
		"peers": peers_info,
		"memory": {"static_mb": OS.get_static_memory_usage() / 1048576.0,
			"static_peak_mb": OS.get_static_memory_peak_usage() / 1048576.0,
			"objects": Performance.get_monitor(Performance.OBJECT_COUNT),
			"nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT)},
		"physics": {"active_objects": Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS),
			"collision_pairs": Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS)},
		"aoi": _aoi_sample(dt),
	}
	if _f != null:
		_f.store_line(JSON.stringify(row))
		_f.flush()
	if not row.warmup:
		_samples.append(row)
	print("[metrics] t=%.0f jog=%d+%d monstros=%d (acordados %d) quadro %.2f ms (p99 %.2f) enet %.1f KB/s payload %.1f KB/s" % [
		_clock, real_ready.size(), _synth.size(), row.enemies.alive, row.enemies.awake, row.frame_ms.total.avg,
		row.frame_ms.total.p99, row.enet.sent_bytes_s / 1024.0, row.payload_out_bytes_s / 1024.0])
	_frames_proc = PackedFloat32Array()
	_frames_phys = PackedFloat32Array()
	_frames_wall = PackedFloat32Array()
	_steps = PackedFloat32Array()
	_driver_us = PackedFloat32Array()
	_snap_build_us = PackedFloat32Array()
	_msgs = {}
	_recv = {}
	_peer_bytes = {}
	_peer_msgs = {}
	_aoi_rows_hist = PackedFloat32Array()
	_aoi_built_hist = PackedFloat32Array()
	_aoi_refresh_us = PackedFloat32Array()
	_aoi_dirty_us = PackedFloat32Array()
	_virtual = {}
	_virtual_rows = PackedFloat32Array()


## Bloco "aoi" da amostra: desligada = {"enabled": false}.
func _aoi_sample(dt: float) -> Dictionary:
	if Network.aoi == null:
		return {"enabled": false}
	var st: Dictionary = Network.aoi.stats()
	var virt := {}
	for k in _virtual:
		virt[k] = {"msgs_s": _virtual[k].count / dt, "bytes_s": _virtual[k].bytes / dt}
	var vbytes := 0.0
	for k in _virtual:
		vbytes += _virtual[k].bytes
	var n_synth := _synth.size()
	return {"enabled": true, "cell": Network.aoi.grid.cell, "enter": Network.aoi.enter_r, "exit": Network.aoi.exit_r,
		"combat": Network.aoi.combat_r, "hz": Network.aoi_hz,
		"tracked": st.tracked, "cells": st.cells, "set_avg": st.avg, "set_min": st.min, "set_max": st.max,
		"rows_per_player": _stats(_aoi_rows_hist), "rows_built": _stats(_aoi_built_hist),
		"refresh_us": _stats(_aoi_refresh_us), "dirty_refresh_us": _stats(_aoi_dirty_us), "observers": _aoi_observers,
		"synthetic": {"observers": n_synth, "rows": _stats(_virtual_rows), "msgs": virt,
			"bytes_s_per_observer": (vbytes / dt / n_synth) if n_synth > 0 else 0.0}}


func _enemy_counts() -> Dictionary:
	var alive := 0
	var asleep := 0
	var by_state := {}
	var by_map := {}
	var awake_by_map := {}
	for net_id in Network.enemies:
		var e: Enemy = Network.enemies[net_id]
		if not is_instance_valid(e) or e.dead:
			continue
		alive += 1
		if e.asleep:
			asleep += 1
		by_state[e.state] = int(by_state.get(e.state, 0)) + 1
		var m := Regions.region_at(e.global_position)
		var ao := MapData.origin("arena")
		if absf(e.global_position.z - ao.z) < 120.0 and absf(e.global_position.x - ao.x) < 120.0:
			m = "arena"
		by_map[m] = int(by_map.get(m, 0)) + 1
		if not e.asleep:
			awake_by_map[m] = int(awake_by_map.get(m, 0)) + 1
	var nodes := Network.get_tree().get_nodes_in_group("enemies").size()
	return {"registered": Network.enemies.size(), "alive": alive, "awake": alive - asleep, "asleep": asleep,
		"group_nodes": nodes, "by_state": by_state, "by_map": by_map, "awake_by_map": awake_by_map}


func _players_by(key: String) -> Dictionary:
	var out := {}
	var positions: Array = []
	for pid in Network.players:
		var p = Network.last_pos.get(pid)
		if p is Vector3:
			positions.append(p)
	for s in _synth:
		if is_instance_valid(s.node):
			positions.append((s.node as Node3D).global_position)
	for p: Vector3 in positions:
		var k := Regions.region_at(p) if key == "map" else Regions.area_at(p)
		if k == "":
			k = "(fora de área)"
		out[k] = int(out.get(k, 0)) + 1
	return out


static func _stats(a: PackedFloat32Array) -> Dictionary:
	if a.is_empty():
		return {"n": 0, "avg": 0.0, "p50": 0.0, "p99": 0.0, "max": 0.0}
	var s := a.duplicate()
	s.sort()
	var tot := 0.0
	for v in s:
		tot += v
	return {"n": s.size(), "avg": tot / s.size(), "p50": s[int(s.size() * 0.5)],
		"p99": s[mini(int(s.size() * 0.99), s.size() - 1)], "max": s[s.size() - 1]}


static func _count_over(a: PackedFloat32Array, limit: float) -> int:
	var n := 0
	for v in a:
		if v > limit:
			n += 1
	return n


static func _sum(a: PackedFloat32Array, b: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in mini(a.size(), b.size()):
		out.append(a[i] + b[i])
	return out


static func _per_s(m: Dictionary, dt: float) -> Dictionary:
	var out := {}
	for k in m:
		out[k] = {"msgs_s": m[k].count / dt, "bytes_s": m[k].bytes / dt, "calls_s": m[k].calls / dt}
	return out


static func _per_s_int(m: Dictionary, dt: float) -> Dictionary:
	var out := {}
	for k in m:
		out[k] = m[k] / dt
	return out


static func _total_bytes(m: Dictionary) -> float:
	var t := 0.0
	for k in m:
		t += m[k].bytes
	return t


# ---------------------------------------------------------------- carga sintética
func _spawn_synth() -> void:
	if synth_n <= 0:
		return
	var anchors: Array = SCEN.anchors(scenario)   # mesmos pontos dos clientes de medição
	for i in synth_n:
		var an: Array = anchors[i % anchors.size()]
		var home: Vector3 = an[0]
		var r: float = an[1]
		var rp := PLAYER.new()
		rp.remote = true
		rp.peer_id = SYNTH_PEER_BASE - i
		rp.display_name = "Bot%d" % i
		rp.model_body = "m"
		var a := _rng.randf() * TAU
		var d := sqrt(_rng.randf()) * r
		var p := home + Vector3(cos(a) * d, 0.5, sin(a) * d)
		p.y = _ground_y(p) + 0.1
		rp.position = p
		Network.world.add_child(rp)
		rp.apply_net_state(p, 0.0, Vector3.ZERO, 1, 0, 0.0)
		if synth_probe:
			rp.set_physics_process(false)
			rp.set_process(false)
		_synth.append({"node": rp, "home": home, "r": r, "a": a, "d": d, "spd": 5.2 * _rng.randf_range(0.6, 1.0),
			"dir": 1.0 if i % 2 == 0 else -1.0, "hit": _rng.randf() * HIT_EVERY})
	print("[metrics] %d jogadores sintéticos no cenário %s" % [synth_n, scenario])


## Altura do chão no ponto (o chão do mapa onde ele cai, como o servidor usa).
func _ground_y(p: Vector3) -> float:
	var w = Network.world
	var id := Regions.region_at(p)
	var g = w.ground if id == "vila" else w.region_grounds.get(id)
	if g != null and g.has_method("height_at"):
		var o := Regions.origin(id)
		return float(g.height_at(p.x - o.x, p.z - o.z))
	return 0.0


## Cada sintético anda em círculo em volta do ponto dele (posição a 20/s, como um cliente manda) e, em
## combate, bate no monstro mais perto.
func _drive_synth(delta: float) -> void:
	if _synth.is_empty():
		return
	var fight: bool = SCEN.fights(scenario)
	for s in _synth:
		var rp: Player = s.node
		if not is_instance_valid(rp):
			continue
		var r: float = maxf(float(s.d), 2.0)
		s.a = float(s.a) + float(s.dir) * float(s.spd) * delta / r
		var p: Vector3 = s.home + Vector3(cos(s.a) * r, 0, sin(s.a) * r)
		p.y = _ground_y(p) + 0.05
		var vel := Vector3(-sin(s.a), 0, cos(s.a)) * float(s.spd) * float(s.dir)
		rp.apply_net_state(p, atan2(-vel.x, -vel.z), vel, 1, 0, 0.0)
		if synth_probe:
			rp.global_position = p   # sem o _physics_process do Player, a réplica não segue o estado sozinha
		if fight:
			s.hit = float(s.hit) - delta
			if s.hit <= 0.0:
				s.hit = HIT_EVERY
				var e := _nearest_enemy(p)
				if e != null:
					e.take_damage(HIT_DMG, p, false)


func _nearest_enemy(p: Vector3) -> Enemy:
	var best: Enemy = null
	var bd := HIT_RANGE * HIT_RANGE
	for net_id in Network.enemies:
		var e: Enemy = Network.enemies[net_id]
		if is_instance_valid(e) and not e.dead:
			var d := e.global_position.distance_squared_to(p)
			if d < bd:
				bd = d
				best = e
	return best


# ---------------------------------------------------------------- fim
func _finish() -> void:
	set_process(false)
	set_physics_process(false)
	var sm := _summary()
	if _f != null:
		_f.store_line(JSON.stringify(sm))
		_f.flush()
		_f.close()
		_f = null
	print("[metrics] resumo: ", JSON.stringify(sm))
	get_tree().quit(0)


func _avg(key_path: Array) -> float:
	if _samples.is_empty():
		return 0.0
	var tot := 0.0
	for s in _samples:
		var v = s
		for k in key_path:
			v = v.get(k, 0.0) if v is Dictionary else 0.0
		tot += float(v)
	return tot / _samples.size()


func _sum_key(key_path: Array) -> float:
	return _avg(key_path) * _samples.size()


func _max(key_path: Array) -> float:
	var best := 0.0
	for s in _samples:
		var v = s
		for k in key_path:
			v = v.get(k, 0.0) if v is Dictionary else 0.0
		best = maxf(best, float(v))
	return best


func _summary() -> Dictionary:
	var msgs := {}
	for s in _samples:
		for k in s.msgs_s:
			if not msgs.has(k):
				msgs[k] = {"msgs_s": 0.0, "bytes_s": 0.0}
			msgs[k].msgs_s += s.msgs_s[k].msgs_s / _samples.size()
			msgs[k].bytes_s += s.msgs_s[k].bytes_s / _samples.size()
	var ready := _avg(["players", "ready"])
	var n_total := ready + _synth.size()
	var snap_b := _avg(["snapshot", "bytes"])
	# estimativa para N jogadores com o código de hoje: cada um recebe o snapshot inteiro a 20/s e o estado dos
	# outros N-1 a 20/s (o tamanho de um relay medido aqui; sem relay medido, o tamanho dos argumentos)
	var relay_b := 0.0
	if msgs.has("player_state_relay") and msgs.player_state_relay.msgs_s > 0.0:
		relay_b = msgs.player_state_relay.bytes_s / msgs.player_state_relay.msgs_s
	else:
		relay_b = var_to_bytes([1, Vector3.ONE, 0.0, Vector3.ONE, 0, 0, 0.0]).size() - 8 + RPC_OVERHEAD
	var est := {}
	for n in [8, 20, 50, 100]:
		var per: float = 20.0 * (snap_b + RPC_OVERHEAD) + 20.0 * (n - 1) * relay_b
		est[str(n)] = {"per_player_kb_s": per / 1024.0, "total_mb_s": per * n / 1048576.0,
			"relay_msgs_s": 20.0 * n * (n - 1)}
	var payload := _avg(["payload_out_bytes_s"])
	var enet_b := _avg(["enet", "sent_bytes_s"])
	return {"summary": true, "label": label, "scenario": scenario, "samples": _samples.size(),
		"seconds": _samples.size() * interval, "players_ready": ready, "players_synthetic": _synth.size(),
		"players_total": n_total,
		"enemies": {"alive": _avg(["enemies", "alive"]), "awake": _avg(["enemies", "awake"]),
			"awake_max": _max(["enemies", "awake"]), "asleep": _avg(["enemies", "asleep"])},
		"frame_ms": {"avg": _avg(["frame_ms", "total", "avg"]), "p99_avg": _avg(["frame_ms", "total", "p99"]),
			"max": _max(["frame_ms", "total", "max"]), "process_avg": _avg(["frame_ms", "process", "avg"]),
			"physics_avg": _avg(["frame_ms", "physics", "avg"]), "wall_avg": _avg(["frame_ms", "wall", "avg"]),
			"wall_p99_avg": _avg(["frame_ms", "wall", "p99"]), "wall_max": _max(["frame_ms", "wall", "max"]),
			"over_33ms": _sum_key(["frame_ms", "over_33ms"]), "steps_avg": _avg(["frame_ms", "physics_steps", "avg"]),
			"synth_driver_us_avg": _avg(["frame_ms", "synth_driver_us", "avg"])},
		"fps_min": _min_fps(),
		"snapshot": {"rows": _avg(["snapshot", "rows"]), "bytes": snap_b, "fragments": ceili(snap_b / ENET_MTU),
			"build_us_avg": _avg(["snapshot", "build_us", "avg"]), "build_us_max": _max(["snapshot", "build_us", "max"])},
		"msgs": msgs,
		"payload_out_kb_s": payload / 1024.0,
		"enet": {"sent_kb_s": enet_b / 1024.0, "sent_packets_s": _avg(["enet", "sent_packets_s"]),
			"recv_kb_s": _avg(["enet", "recv_bytes_s"]) / 1024.0, "recv_packets_s": _avg(["enet", "recv_packets_s"])},
		"calibration": {"enet_over_payload": enet_b / payload if payload > 0.0 else 0.0},
		"per_player_out_kb_s": (enet_b / ready / 1024.0) if ready > 0.0 else 0.0,
		"memory_mb": {"static_avg": _avg(["memory", "static_mb"]), "static_peak": _max(["memory", "static_peak_mb"]),
			"nodes": _avg(["memory", "nodes"])},
		"estimate_current_code": est,
		"aoi": _aoi_summary(),
	}


func _aoi_summary() -> Dictionary:
	if _samples.is_empty() or not _samples[0].get("aoi", {}).get("enabled", false):
		return {"enabled": false}
	return {"enabled": true, "set_avg": _avg(["aoi", "set_avg"]), "set_max": _max(["aoi", "set_max"]),
		"rows_per_player_avg": _avg(["aoi", "rows_per_player", "avg"]), "rows_built_avg": _avg(["aoi", "rows_built", "avg"]),
		"refresh_us_avg": _avg(["aoi", "refresh_us", "avg"]), "refresh_us_max": _max(["aoi", "refresh_us", "max"]),
		"dirty_refresh_us_avg": _avg(["aoi", "dirty_refresh_us", "avg"]), "cells_avg": _avg(["aoi", "cells"]),
		"synthetic_rows_avg": _avg(["aoi", "synthetic", "rows", "avg"]),
		"synthetic_kb_s_per_observer": _avg(["aoi", "synthetic", "bytes_s_per_observer"]) / 1024.0}


func _min_fps() -> float:
	var m := INF
	for s in _samples:
		m = minf(m, float(s.fps))
	return 0.0 if m == INF else m

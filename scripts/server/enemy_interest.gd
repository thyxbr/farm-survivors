class_name EnemyInterest
extends RefCounted
## Área de interesse dos monstros no servidor (Etapa 2, Passo 2). Decide, só no servidor, quais monstros cada
## jogador recebe: o cliente nunca pede nem escolhe. Puro (ids, posições e peers), sem nós nem RPC: o Network
## alimenta as posições, pergunta o que mudou e manda as mensagens.
##
## Regra (todos os valores são HIPÓTESES de partida, configuráveis por argumento do servidor; ver
## docs/mundo/etapa2/PASSO_2_AOI_MONSTROS.md):
##   - entra a menos de `enter_r` m do jogador (no plano x/z);
##   - quem já está no conjunto só sai a mais de `exit_r` m (histerese: não fica entrando e saindo na borda);
##   - "em combate com o jogador" (ele acertou o monstro, ou o monstro persegue, ataca ou cava atrás dele) só sai
##     a mais de `combat_r` m;
##   - morto, despachado ou tirado do mundo sai de todos os conjuntos na hora (quem o via recebe a morte ou o
##     sumiço, nunca as duas coisas).
## Os mapas de hoje ficam a 600 m ou mais uns dos outros (Regions.DATA), acima de qualquer raio daqui: a
## distância já separa os mapas, sem regra de região.

var enter_r := 120.0
var exit_r := 140.0
var combat_r := 220.0
var grid: InterestGrid
## peer -> {net_id: true}: o que o cliente desse peer tem agora (o servidor mandou o spawn e ainda não o sumiço).
var seen := {}


func _init(cell := 64.0, enter_m := 120.0, exit_m := 140.0, combat_m := 220.0) -> void:
	grid = InterestGrid.new(cell)
	enter_r = enter_m
	exit_r = maxf(exit_m, enter_m)
	combat_r = maxf(combat_m, exit_r)


## Regra pura: o monstro a `d2` (distância ao quadrado) do jogador fica no conjunto dele?
## `was_in` = já estava; `engaged` = em combate com ele.
static func keep(d2: float, was_in: bool, engaged: bool, enter_m: float, exit_m: float, combat_m: float) -> bool:
	if not was_in:
		return d2 < enter_m * enter_m
	if d2 < exit_m * exit_m:
		return true
	return engaged and d2 < combat_m * combat_m


## Posição do monstro (insere ou move de célula). true = trocou de célula.
func track(id: int, p: Vector3) -> bool:
	return grid.put(id, p)


## Monstro saiu do jogo (morte, sumiço ou nó apagado): tira da grade e de todos os conjuntos.
## Devolve os peers que o tinham (para quem chama decidir o que mandar).
func untrack(id: int) -> Array:
	var had := peers_seeing(id)
	for pid in had:
		(seen[pid] as Dictionary).erase(id)
	grid.remove(id)
	return had


func peers_seeing(id: int) -> Array:
	var out := []
	for pid in seen:
		if (seen[pid] as Dictionary).has(id):
			out.append(pid)
	return out


func sees(pid: int, id: int) -> bool:
	return seen.has(pid) and (seen[pid] as Dictionary).has(id)


func set_of(pid: int) -> Dictionary:
	return seen.get(pid, {})


## O peer saiu do jogo ou trocou de zona: esquece o conjunto (o cliente dele apagou as réplicas junto do mundo).
func forget_peer(pid: int) -> void:
	seen.erase(pid)


## Monstro novo em `p`: quem está perto já o recebe (sem esperar o próximo refresh). `peer_pos`: peer -> Vector3.
## Devolve os peers que passam a tê-lo.
func offer(id: int, p: Vector3, peer_pos: Dictionary) -> Array:
	track(id, p)
	var out := []
	var e2 := enter_r * enter_r
	for pid in peer_pos:
		var pp: Vector3 = peer_pos[pid]
		if not pp.is_finite() or sees(pid, id):
			continue
		if InterestGrid.flat_dist2(pp, p) < e2:
			if not seen.has(pid):
				seen[pid] = {}
			seen[pid][id] = true
			out.append(pid)
	return out


## Recalcula o conjunto do peer em `p`. `engaged`: Callable(net_id, peer) -> bool, só chamada para quem sairia
## pela distância. Devolve {"entered": [ids], "left": [ids]} e já deixa o conjunto novo guardado.
func refresh(pid: int, p: Vector3, engaged := Callable()) -> Dictionary:
	var cur: Dictionary = seen.get(pid, {})
	var entered := []
	var left := []
	var c2 := combat_r * combat_r
	for id in cur.keys():
		var q := grid.pos_of(id)
		if not q.is_finite():
			left.append(id)   # não está mais na grade (não devia acontecer: untrack já tira)
			continue
		var d2 := InterestGrid.flat_dist2(q, p)
		if keep(d2, true, false, enter_r, exit_r, combat_r):
			continue
		# o combate só é perguntado a quem sairia pela distância e ainda está no raio de combate (é a parte cara)
		var eng: bool = d2 < c2 and engaged.is_valid() and engaged.call(id, pid)
		if not keep(d2, true, eng, enter_r, exit_r, combat_r):
			left.append(id)
	for id in left:
		cur.erase(id)
	for id in grid.candidates(p, enter_r):
		if not cur.has(id) and keep(InterestGrid.flat_dist2(grid.pos_of(id), p), false, false, enter_r, exit_r, combat_r):
			cur[id] = true
			entered.append(id)
	seen[pid] = cur
	return {"entered": entered, "left": left}


## Média, menor e maior tamanho dos conjuntos (instrumentação).
func stats() -> Dictionary:
	var n := seen.size()
	var tot := 0
	var lo := 0
	var hi := 0
	var first := true
	for pid in seen:
		var s: int = (seen[pid] as Dictionary).size()
		tot += s
		lo = s if first else mini(lo, s)
		hi = s if first else maxi(hi, s)
		first = false
	return {"peers": n, "avg": float(tot) / n if n > 0 else 0.0, "min": lo, "max": hi,
		"tracked": grid.size(), "cells": grid.cell_count()}

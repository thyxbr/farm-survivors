extends RefCounted
## EnemyInterest (Etapa 2, Passo 2): quais monstros cada jogador recebe, decidido no servidor.
## Raios dos testes: entra a 120 m, sai a 140 m, em combate sai a 220 m (as hipóteses padrão).

const A := 101   # peer da Ana
const B := 202   # peer do Beto


func _aoi() -> EnemyInterest:
	return EnemyInterest.new(64.0, 120.0, 140.0, 220.0)


func _no_combat(_id: int, _pid: int) -> bool:
	return false


func test_rule_hysteresis() -> void:
	var d := func(m: float) -> float: return m * m
	T.ok(EnemyInterest.keep(d.call(119.0), false, false, 120.0, 140.0, 220.0), "fora do conjunto: entra a 119 m")
	T.ok(not EnemyInterest.keep(d.call(130.0), false, false, 120.0, 140.0, 220.0), "fora do conjunto: não entra a 130 m")
	T.ok(EnemyInterest.keep(d.call(130.0), true, false, 120.0, 140.0, 220.0), "no conjunto: fica a 130 m (histerese)")
	T.ok(not EnemyInterest.keep(d.call(150.0), true, false, 120.0, 140.0, 220.0), "no conjunto: sai a 150 m")
	T.ok(EnemyInterest.keep(d.call(200.0), true, true, 120.0, 140.0, 220.0), "em combate: fica a 200 m")
	T.ok(not EnemyInterest.keep(d.call(230.0), true, true, 120.0, 140.0, 220.0), "em combate: sai a 230 m")
	T.ok(not EnemyInterest.keep(d.call(130.0), false, true, 120.0, 140.0, 220.0), "combate não faz entrar de longe")


# 1 e 2: perto recebe, longe não
func test_near_player_gets_relevant_far_does_not() -> void:
	var a := _aoi()
	a.track(1, Vector3(30, 0, 0))
	a.track(2, Vector3(600, 0, 0))
	var ch := a.refresh(A, Vector3.ZERO, _no_combat)
	T.eq(ch.entered, [1], "só o monstro a 30 m entra")
	T.ok(a.sees(A, 1) and not a.sees(A, 2), "o de 600 m não é mandado")


# 3 e 4: entrar e sair, com histerese
func test_enter_and_leave() -> void:
	var a := _aoi()
	a.track(1, Vector3(130, 0, 0))
	T.eq(a.refresh(A, Vector3.ZERO, _no_combat).entered, [], "a 130 m ainda não entra")
	a.track(1, Vector3(110, 0, 0))
	T.eq(a.refresh(A, Vector3.ZERO, _no_combat).entered, [1], "a 110 m entra")
	a.track(1, Vector3(135, 0, 0))
	var ch := a.refresh(A, Vector3.ZERO, _no_combat)
	T.eq(ch.left, [], "a 135 m continua (histerese)")
	a.track(1, Vector3(145, 0, 0))
	ch = a.refresh(A, Vector3.ZERO, _no_combat)
	T.eq(ch.left, [1], "a 145 m sai")
	T.ok(not a.sees(A, 1), "fora do conjunto")


# 5: cruzar células não tira nem duplica
func test_crossing_cells_keeps_membership() -> void:
	var a := _aoi()
	a.track(1, Vector3(60, 0, 0))
	a.refresh(A, Vector3.ZERO, _no_combat)
	T.ok(a.track(1, Vector3(70, 0, 0)), "cruzou a borda da célula de 64 m")
	var ch := a.refresh(A, Vector3.ZERO, _no_combat)
	T.eq(ch.entered, [], "não manda o spawn de novo")
	T.eq(ch.left, [], "não sai")
	T.eq(a.grid.candidates(Vector3(70, 0, 0), 1.0).count(1), 1, "uma referência na grade")


# 6 e 7: em combate (acertou, perseguindo ou atacando) não some pela distância normal
func test_combat_is_sticky() -> void:
	var a := _aoi()
	a.track(1, Vector3(40, 0, 0))
	a.refresh(A, Vector3.ZERO, _no_combat)
	a.track(1, Vector3(180, 0, 0))   # o jogador correu / atira de longe e o monstro ficou para trás
	var fighting := func(id: int, pid: int) -> bool: return id == 1 and pid == A
	T.eq(a.refresh(A, Vector3.ZERO, fighting).left, [], "em combate fica a 180 m")
	T.ok(a.sees(A, 1), "segue no conjunto: o snapshot continua chegando")
	a.track(1, Vector3(230, 0, 0))
	T.eq(a.refresh(A, Vector3.ZERO, fighting).left, [1], "mesmo em combate sai além de 220 m")


func test_combat_of_one_player_does_not_hold_the_other() -> void:
	var a := _aoi()
	a.track(1, Vector3(40, 0, 0))
	a.refresh(A, Vector3.ZERO, _no_combat)
	a.refresh(B, Vector3(10, 0, 0), _no_combat)
	a.track(1, Vector3(180, 0, 0))
	var only_a := func(_id: int, pid: int) -> bool: return pid == A
	a.refresh(A, Vector3.ZERO, only_a)
	a.refresh(B, Vector3(10, 0, 0), only_a)
	T.ok(a.sees(A, 1) and not a.sees(B, 1), "o combate é de quem luta: o colega parado longe não segura o monstro")


# 8: morte e sumiço tiram de todos, e devolvem quem via (para mandar o aviso só a eles)
func test_untrack_returns_viewers_and_cleans() -> void:
	var a := _aoi()
	a.track(1, Vector3(10, 0, 0))
	a.refresh(A, Vector3.ZERO, _no_combat)
	a.refresh(B, Vector3(900, 0, 0), _no_combat)
	var had := a.untrack(1)
	T.eq(had, [A], "só a Ana o via: só ela recebe a morte")
	T.ok(not a.sees(A, 1) and not a.grid.has(1), "saiu do conjunto e da grade")
	var ch := a.refresh(A, Vector3.ZERO, _no_combat)
	T.eq(ch.left, [], "depois da morte não vem um sumiço (sem mensagem dupla)")
	T.eq(ch.entered, [], "nem volta")


# 9: respawn = id novo no mesmo lugar, entra como qualquer monstro novo
func test_respawn_is_offered_to_nearby_only() -> void:
	var a := _aoi()
	a.track(1, Vector3(10, 0, 0))
	a.refresh(A, Vector3.ZERO, _no_combat)
	a.refresh(B, Vector3(900, 0, 0), _no_combat)
	a.untrack(1)
	var pos := {A: Vector3.ZERO, B: Vector3(900, 0, 0)}
	T.eq(a.offer(2, Vector3(10, 0, 0), pos), [A], "renasceu: só quem está perto recebe o spawn na hora")
	T.ok(a.sees(A, 2) and not a.sees(B, 2), "id novo no conjunto da Ana")
	T.eq(a.refresh(A, Vector3.ZERO, _no_combat).entered, [], "o refresh seguinte não manda de novo")
	T.eq(a.offer(3, Vector3(10, 0, 0), {A: Vector3.INF}), [], "jogador sem posição ainda não recebe")


# 10: sair e voltar não duplica
func test_reentry_is_single() -> void:
	var a := _aoi()
	a.track(1, Vector3(50, 0, 0))
	var total := 0
	for i in 4:
		var p := Vector3(0, 0, 0) if i % 2 == 0 else Vector3(400, 0, 0)
		var ch := a.refresh(A, p, _no_combat)
		total += ch.entered.count(1)
		T.ok(ch.entered.count(1) <= 1, "no máximo um spawn por refresh")
	T.eq(total, 2, "entrou duas vezes, uma em cada volta")
	T.ok(a.sees(A, 1) == false, "terminou longe: fora")


# 11: teleporte troca o conjunto inteiro, sem sobrar ninguém do lugar velho
func test_teleport_leaves_no_ghosts() -> void:
	var a := _aoi()
	for i in 10:
		a.track(1 + i, Vector3(i * 5.0, 0, 0))
		a.track(100 + i, Vector3(800 + i * 5.0, 0, 800))
	a.refresh(A, Vector3.ZERO, _no_combat)
	T.eq(a.set_of(A).size(), 10, "na vila, os 10 de perto")
	var ch := a.refresh(A, Vector3(810, 0, 800), _no_combat)
	T.eq(ch.left.size(), 10, "os 10 da vila saem")
	T.eq(ch.entered.size(), 10, "os 10 do Vulcão entram")
	for id in a.set_of(A):
		T.ok(int(id) >= 100, "nenhum da vila sobrou (%d)" % id)


# 12: reconexão = peer novo (ou o mesmo esquecido) recebe de novo tudo o que está perto
func test_reconnect_resends() -> void:
	var a := _aoi()
	a.track(1, Vector3(10, 0, 0))
	a.track(2, Vector3(20, 0, 0))
	a.refresh(A, Vector3.ZERO, _no_combat)
	a.forget_peer(A)   # caiu / trocou de zona: o cliente apagou o mundo
	T.ok(not a.seen.has(A), "conjunto esquecido")
	var ch := a.refresh(A, Vector3.ZERO, _no_combat)
	ch.entered.sort()
	T.eq(ch.entered, [1, 2], "volta a receber os dois")
	var ch2 := a.refresh(303, Vector3.ZERO, _no_combat)
	ch2.entered.sort()
	T.eq(ch2.entered, [1, 2], "peer novo (reconexão com outro id) recebe os mesmos ids")


# 13 e 14: dois jogadores longe recebem conjuntos diferentes; perto, os mesmos
func test_two_players_far_and_near() -> void:
	var a := _aoi()
	a.track(1, Vector3(0, 0, 0))
	a.track(2, Vector3(10, 0, 0))
	a.track(3, Vector3(800, 0, 0))
	a.refresh(A, Vector3(5, 0, 0), _no_combat)
	a.refresh(B, Vector3(805, 0, 0), _no_combat)
	T.eq(a.set_of(A).keys().size(), 2, "Ana: os dois da vila")
	T.ok(a.sees(B, 3) and not a.sees(B, 1), "Beto: só o da Geleira")
	a.refresh(B, Vector3(8, 0, 0), _no_combat)
	var sa := a.set_of(A).keys()
	var sb := a.set_of(B).keys()
	sa.sort()
	sb.sort()
	T.eq(sa, sb, "lado a lado: o mesmo conjunto")
	T.eq(sa, [1, 2], "e o certo")
	T.eq(a.peers_seeing(1).size(), 2, "o acerto no monstro 1 vai aos dois")


func test_stats() -> void:
	var a := _aoi()
	a.track(1, Vector3(1, 0, 1))
	a.refresh(A, Vector3.ZERO, _no_combat)
	a.refresh(B, Vector3(900, 0, 0), _no_combat)
	var st := a.stats()
	T.eq(st.peers, 2, "dois conjuntos")
	T.eq(st.max, 1, "maior conjunto")
	T.eq(st.min, 0, "menor conjunto")
	T.eq(st.tracked, 1, "um monstro na grade")

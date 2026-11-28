extends RefCounted
## InterestGrid (Etapa 2, Passo 2): grade espacial do servidor para a área de interesse dos monstros.


func test_insert_and_query() -> void:
	var g := InterestGrid.new(64.0)
	g.put(1, Vector3(10, 0, 10))
	g.put(2, Vector3(500, 0, 500))
	T.ok(g.has(1) and g.has(2), "os dois entraram")
	T.eq(g.size(), 2, "dois na grade")
	T.eq(g.within(Vector3.ZERO, 120.0), [1], "só o perto aparece na busca")
	T.eq(g.within(Vector3(500, 0, 520), 30.0), [2], "o longe aparece perto dele")


func test_remove() -> void:
	var g := InterestGrid.new(64.0)
	g.put(7, Vector3(1, 0, 1))
	T.ok(g.remove(7), "tirou")
	T.ok(not g.has(7), "não está mais")
	T.ok(not g.remove(7), "tirar de novo não faz nada")
	T.eq(g.cell_count(), 0, "célula vazia é apagada")
	T.eq(g.within(Vector3.ZERO, 50.0), [], "busca vazia")


func test_crossing_cells_moves_reference() -> void:
	var g := InterestGrid.new(64.0)
	T.ok(g.put(3, Vector3(60, 0, 0)), "entrou (conta como troca)")
	T.ok(not g.put(3, Vector3(62, 0, 1)), "andou dentro da mesma célula")
	T.eq(g.cell_of(3), Vector2i(0, 0), "célula 0,0")
	T.ok(g.put(3, Vector3(70, 0, 1)), "cruzou para a célula vizinha")
	T.eq(g.cell_of(3), Vector2i(1, 0), "agora na 1,0")
	T.eq(g.cell_count(), 1, "a célula velha ficou vazia e saiu")
	T.eq(g.candidates(Vector3(70, 0, 0), 1.0).count(3), 1, "uma referência só")


func test_negative_coordinates() -> void:
	# a Arena fica em z = -1000 e as dungeons em x = -800: floor, não truncar
	var g := InterestGrid.new(64.0)
	g.put(4, Vector3(-1, 0, -1))
	T.eq(g.cell_of(4), Vector2i(-1, -1), "-1 m cai na célula -1")
	g.put(5, Vector3(-800, 0, -1000))
	T.eq(g.within(Vector3(-790, 0, -1010), 20.0), [5], "acha perto da Arena")


func test_candidates_cover_radius_without_duplicates() -> void:
	var g := InterestGrid.new(64.0)
	var id := 0
	for x in range(-300, 301, 20):
		for z in range(-300, 301, 20):
			id += 1
			g.put(id, Vector3(x, 0, z))
	var c := g.candidates(Vector3(13, 0, -7), 120.0)
	var uniq := {}
	for i in c:
		uniq[i] = true
	T.eq(uniq.size(), c.size(), "nenhum id repetido nos candidatos")
	# todo ponto a menos de 120 m está entre os candidatos
	var missing := 0
	for i in range(1, id + 1):
		if InterestGrid.flat_dist2(g.pos_of(i), Vector3(13, 0, -7)) < 120.0 * 120.0 and not uniq.has(i):
			missing += 1
	T.eq(missing, 0, "a busca por células não perde ninguém do raio")


func test_height_is_ignored() -> void:
	var g := InterestGrid.new(64.0)
	g.put(9, Vector3(5, 40, 5))
	T.eq(g.within(Vector3(5, -10, 5), 2.0), [9], "altura diferente, mesmo ponto no plano")

extends RefCounted
## Nascimento seguro no Vale (scripts/world/vale_spawn.gd) com o heightmap.vhm real. Os pontos e as alturas
## "antigas" vêm da auditoria da Release B (chão de colisão da 0.135.0 medido por raio a cada 0,25 m; repouso da
## cápsula de raio 0,35): quem foi salvo no mundo antigo nesses lugares fica com os pés na altura antiga.

const VS := preload("res://scripts/world/vale_spawn.gd")
const VHM := preload("res://scripts/world/vale_heightmap.gd")
const FALLBACK := Vector3(0, 0.5, 116)   # village_spawn (0, 0.3, 116) + 0,2, como o world.gd
const ORIGIN := Vector3.ZERO
const HALF := 125.0
## A auditoria lia a área da cápsula numa grade de 0,25 m (~13 pontos) e por isso subestima o repouso em cristas
## íngremes; aqui são 129 leituras. O repouso daqui fica entre o da auditoria e até NEAR acima dele (a conferência
## contra a cápsula real, por cast_motion na colisão, fica na validação da Release B).
const NEAR := 0.1

## [nome, x, z, pés no mundo antigo, repouso no chão novo medido na auditoria]
const BURIED_INSIDE := [
	["pior ponto (111, -115)", 111.0, -115.0, 14.6483, 15.7593],
	["maciço NO", -120.25, -111.5, 13.518, 14.3871],
	["maciço SO", -111.75, 114.75, 16.2031, 17.1607],
	["maciço SE", 110.0, 111.75, 9.46, 10.331],
]
const BURIED_BAND := [
	["serra leste (150, 0)", 150.0, 0.0, 0.0, 10.6283],
	["maior diferença (162,5, -41)", 162.5, -41.0, 0.0, 32.3542],
	["serra norte (20, -140)", 20.0, -140.0, 0.0, 5.338],
	["serra em pé no novo (131, 10)", 131.0, 10.0, 0.0, 0.7686],
]


func _vhm():
	var v = VHM.for_map("vila")
	T.ok(v != null, "o .vhm do Vale carrega e confere com o manifesto")
	return v


func _res(v, p: Variant) -> Dictionary:
	return VS.resolve(p, v, ORIGIN, HALF, FALLBACK)


func test_same_half_as_the_vale() -> void:
	T.eq(float(Regions.DATA["vila"].half), HALF, "a meia largura do teste é a do Vale")
	T.eq(Regions.origin("vila"), ORIGIN, "o Vale fica na origem do mundo")


func test_flat_interior_is_kept() -> void:
	var v = _vhm()
	for p: Vector3 in [Vector3(0, 0, 0), Vector3(30, 0, -20), Vector3(0, 0.5, 116), Vector3(0, 0, 140),
			Vector3(126, 0, 30), Vector3(-60.5, 0.001, 72.25)]:
		var r := _res(v, p)
		T.eq(r.action, "keep", "plano seguro %s não muda" % p)
		T.eq(r.pos, p, "posição idêntica em %s" % p)


func test_fallback_itself_is_safe() -> void:
	var r := _res(_vhm(), FALLBACK)
	T.eq(r.action, "keep", "o ponto de nascimento já está sobre o chão novo (%.3f)" % r.below)


func test_buried_inside_is_lifted() -> void:
	var v = _vhm()
	for c: Array in BURIED_INSIDE:
		var p := Vector3(c[1], c[3], c[2])
		var rest: float = VS.rest_height(v, p.x, p.z)
		# a auditoria lê ~13 pontos da área (grade de 0,25 m); aqui são 129: nunca abaixo dela, no máximo uns cm acima
		T.ok(rest >= float(c[4]) - 0.005 and rest - float(c[4]) < NEAR,
				"%s: repouso novo %.4f vs auditoria %.4f" % [c[0], rest, c[4]])
		var r := _res(v, p)
		T.eq(r.action, "lift", "%s enterrado %.3f m sobe" % [c[0], r.below])
		var q: Vector3 = r.pos
		T.ok(is_equal_approx(q.x, p.x) and is_equal_approx(q.z, p.z), "%s: mesmo x, z" % c[0])
		T.ok(is_equal_approx(q.y, rest + VS.LIFT), "%s: pés no repouso + 0,2 (%.3f)" % [c[0], q.y])
		T.ok(q.y > p.y, "%s: só sobe" % c[0])
		T.eq(_res(v, q).action, "keep", "%s: corrigido não é corrigido de novo (sem laço)" % c[0])


func test_buried_band_goes_to_spawn() -> void:
	var v = _vhm()
	for c: Array in BURIED_BAND:
		var p := Vector3(c[1], c[3], c[2])
		var r := _res(v, p)
		T.eq(r.action, "spawn", "%s enterrado %.3f m vai ao nascimento" % [c[0], r.below])
		T.eq(r.pos, FALLBACK, "%s: posição = nascimento" % c[0])


func test_band_already_on_new_ground_is_kept() -> void:
	var v = _vhm()
	for c: Array in BURIED_BAND:
		var rest: float = VS.rest_height(v, c[1], c[2])
		var p := Vector3(c[1], rest, c[2])
		var r := _res(v, p)
		T.eq(r.action, "keep", "%s: em pé no chão novo (serra) não muda" % c[0])
		T.eq(r.pos, p, "%s: posição idêntica" % c[0])


func test_above_ground_is_never_lowered() -> void:
	var v = _vhm()
	for c: Array in BURIED_INSIDE + BURIED_BAND:
		var rest: float = VS.rest_height(v, c[1], c[2])
		for up: float in [0.0, 0.001, 0.2, 3.0, 50.0]:
			var p := Vector3(c[1], rest + up, c[2])
			var r := _res(v, p)
			T.eq(r.pos, p, "%s +%.3f m acima: não muda" % [c[0], up])


func test_exact_tolerance_boundary() -> void:
	var v = _vhm()
	var x := 111.0
	var z := -115.0
	var rest: float = VS.rest_height(v, x, z)
	T.eq(_res(v, Vector3(x, rest - VS.TOLERANCE, z)).action, "keep", "no limite (repouso − 5 cm): não mexe")
	T.eq(_res(v, Vector3(x, rest - VS.TOLERANCE + 0.001, z)).action, "keep", "dentro do limite: não mexe")
	T.eq(_res(v, Vector3(x, rest - VS.TOLERANCE - 0.001, z)).action, "lift", "1 mm além do limite: sobe")


func test_other_maps_and_no_position_untouched() -> void:
	var v = _vhm()
	# Pântano, Geleira, Vulcão (fora do .vhm), vagas novas das dungeons e Arena (Faixa de Interiores), sem posição
	var others := [Vector3(0, 0.5, 800), Vector3(800, 0.5, 0), Vector3(800, 0.5, 800), Vector3(10, -3.0, 790),
		Regions.origin("dg_bosque") + Vector3(12.5, 3, -7.25), Regions.origin("dg_final"), Vector3(0, 0.5, 6144),
		Vector3(5000, -20, 5000)]
	for p: Vector3 in others:
		var r := _res(v, p)
		T.eq(r.action, "keep", "fora do Vale %s não muda" % p)
		T.eq(r.pos, p, "posição idêntica %s" % p)
	T.eq(_res(v, null).pos, null, "sem posição salva: continua sem (nascimento padrão)")
	T.eq(_res(null, Vector3(111, 0, -115)).action, "keep", "sem .vhm: não mexe em nada")
	T.eq(_res(v, Vector3(NAN, 0, 0)).action, "keep", "posição inválida: não mexe")

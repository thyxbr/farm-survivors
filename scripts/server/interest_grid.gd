class_name InterestGrid
extends RefCounted
## Grade espacial do servidor (Etapa 2, Passo 2: área de interesse dos monstros). Guarda cada entidade (um id
## inteiro) na célula quadrada de `cell` metros em que ela está, no plano x/z. Pura: só dados, sem nós.
##
## - A chave da célula é Vector2i(floor(x / cell), floor(z / cell)) num Dictionary: funciona com qualquer
##   coordenada (os mapas de hoje ficam a 800 m uns dos outros; dungeons e Arena na Faixa de Interiores, z = 6144)
##   sem tamanho fixo de mundo
##   e sem migrar mapa nenhum. Célula vazia é apagada.
## - Cada id fica em uma célula só (`_cell_of`), então não há referência duplicada.
## - A altura (y) é guardada mas não entra na célula nem na distância: os mapas são planos separados.

var cell := 64.0
var _cells := {}     # Vector2i -> {id: true}
var _cell_of := {}   # id -> Vector2i
var _pos := {}       # id -> Vector3 (a última posição informada)


func _init(cell_size := 64.0) -> void:
	cell = maxf(1.0, cell_size)


func key_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / cell), floori(p.z / cell))


## Insere ou atualiza `id` em `p`. true = mudou de célula (ou entrou agora).
func put(id: int, p: Vector3) -> bool:
	_pos[id] = p
	var k := key_of(p)
	if _cell_of.has(id):
		var old: Vector2i = _cell_of[id]
		if old == k:
			return false
		_drop_from_cell(id, old)
	_cell_of[id] = k
	if not _cells.has(k):
		_cells[k] = {}
	_cells[k][id] = true
	return true


## Tira `id` da grade. false = não estava.
func remove(id: int) -> bool:
	if not _cell_of.has(id):
		return false
	_drop_from_cell(id, _cell_of[id])
	_cell_of.erase(id)
	_pos.erase(id)
	return true


func _drop_from_cell(id: int, k: Vector2i) -> void:
	var c: Dictionary = _cells.get(k, {})
	c.erase(id)
	if c.is_empty():
		_cells.erase(k)


func has(id: int) -> bool:
	return _cell_of.has(id)


func pos_of(id: int) -> Vector3:
	return _pos.get(id, Vector3.INF)


func cell_of(id: int) -> Vector2i:
	return _cell_of.get(id, Vector2i(2147483647, 2147483647))


func size() -> int:
	return _cell_of.size()


func cell_count() -> int:
	return _cells.size()


## Ids nas células que tocam o quadrado de lado 2 * `r` em volta de `p` (candidatos: a distância exata fica
## com quem chama). Cada id aparece uma vez.
func candidates(p: Vector3, r: float) -> Array:
	var out := []
	var lo := key_of(p - Vector3(r, 0.0, r))
	var hi := key_of(p + Vector3(r, 0.0, r))
	for cx in range(lo.x, hi.x + 1):
		for cz in range(lo.y, hi.y + 1):
			var c = _cells.get(Vector2i(cx, cz))
			if c != null:
				out.append_array((c as Dictionary).keys())
	return out


## Ids a menos de `r` metros de `p` no plano x/z (posição guardada na grade).
func within(p: Vector3, r: float) -> Array:
	var out := []
	var r2 := r * r
	for id in candidates(p, r):
		if flat_dist2(_pos[id], p) < r2:
			out.append(id)
	return out


static func flat_dist2(a: Vector3, b: Vector3) -> float:
	var dx := a.x - b.x
	var dz := a.z - b.z
	return dx * dx + dz * dz

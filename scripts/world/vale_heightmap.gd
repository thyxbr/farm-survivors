@tool
extends RefCounted
## Altura e colisão do Vale a partir do mapa de altura gerado (I4, Fase B): uma fonte só para o cliente, o solo e o
## servidor dedicado. O arquivo é o scenes/continente/terrain/heightmap.vhm, gerado pelo gerador do Vale
## (tools/vale_terrain) a partir do relevo da cena (MapMountain, serra, passagem: a fórmula do ground.gd, sem
## rebaixar os morros) e conferido pelo manifesto SHA-256 ao carregar. Sem dependência do Terrain3D.
##
## Formato do .vhm (little-endian): "VHM1", int32 largura, int32 profundidade, float32 origem X, origem Z,
## espaçamento, altura mínima, altura máxima; depois largura × profundidade float32, linha a linha (Z externo).
##
## A altura entre as amostras usa os mesmos dois triângulos da HeightMapShape3D do GodotPhysics (Godot 4.7):
## diagonal de (x+1, z) a (x, z+1), medida na I4 Fase B por raio (10.000 pontos: a outra diagonal errava até
## 0,93 m na serra). Assim height_at() e a colisão dão o mesmo chão. Trocar o motor de física (Jolt) exige medir
## de novo (tools/vale_terrain/b1_diag.gd).

const DIR := "res://scenes/continente/terrain"
const VHM := DIR + "/heightmap.vhm"
const MANIFEST := DIR + "/terrain_manifest.sha256"
const MAGIC := "VHM1"
## Mapas que usam o .vhm (os outros continuam no chão antigo do ground.gd).
const MAPS := {"vila": VHM}
## Blocos de colisão: CHUNK × CHUNK metros (CHUNK + 1 amostras, a da borda repetida no bloco vizinho).
const CHUNK := 512

static var _cache := {}   # caminho -> instância carregada (null se falhou: o erro sai uma vez só)

var path := ""
var width := 0
var depth := 0
var origin := Vector2.ZERO
var spacing := 1.0
var min_h := 0.0
var max_h := 0.0
var heights := PackedFloat32Array()
var sha256 := ""


## Mapa de altura do mapa `map_id` (null se o mapa não usa .vhm ou se o arquivo falhou na conferência).
static func for_map(map_id: String):
	if not MAPS.has(map_id):
		return null
	return shared(MAPS[map_id])


## Carrega (uma vez por processo) e confere contra o manifesto. null + erro se faltar ou não conferir.
static func shared(file: String = VHM):
	if _cache.has(file):
		return _cache[file]
	var hm = new()
	var err: String = hm._load(file)
	if err != "":
		push_error("Vale: mapa de altura %s recusado (%s); o Vale volta ao chão antigo" % [file, err])
		hm = null
	_cache[file] = hm
	return hm


func _load(file: String) -> String:
	path = file
	if not FileAccess.file_exists(file):
		return "arquivo ausente"
	sha256 = FileAccess.get_sha256(file)
	var want := _manifest_hash(file.get_file())
	if want == "":
		return "sem entrada no manifesto %s" % MANIFEST
	if want != sha256:
		return "SHA-256 %s diferente do manifesto %s" % [sha256, want]
	var f := FileAccess.open(file, FileAccess.READ)
	if f == null:
		return "não abriu: %s" % error_string(FileAccess.get_open_error())
	if f.get_buffer(4).get_string_from_ascii() != MAGIC:
		return "cabeçalho inválido"
	width = f.get_32()
	depth = f.get_32()
	origin = Vector2(f.get_float(), f.get_float())
	spacing = f.get_float()
	min_h = f.get_float()
	max_h = f.get_float()
	heights = f.get_buffer(width * depth * 4).to_float32_array()
	f.close()
	if width < 2 or depth < 2 or heights.size() != width * depth:
		return "tamanho inválido (%d × %d, %d amostras)" % [width, depth, heights.size()]
	if (width - 1) % CHUNK != 0 or (depth - 1) % CHUNK != 0 or not is_equal_approx(spacing, 1.0):
		return "grade incompatível com os blocos de %d m" % CHUNK
	return ""


## Hash esperado do arquivo `name` no manifesto (formato do sha256sum: "<hash>  <nome>" ou "<hash> *<nome>").
static func _manifest_hash(name: String) -> String:
	if not FileAccess.file_exists(MANIFEST):
		return ""
	for line in FileAccess.get_file_as_string(MANIFEST).split("\n"):
		line = line.strip_edges()
		if line.length() < 66:
			continue
		var file := line.substr(66) if line[65] == "*" or line[65] == " " else ""
		if file == name:
			return line.substr(0, 64).to_lower()
	return ""


## Altura do chão em (x, z) do MUNDO; NAN fora do mapa de altura.
func height_at(x: float, z: float) -> float:
	var gx := (x - origin.x) / spacing
	var gz := (z - origin.y) / spacing
	if gx < 0.0 or gz < 0.0 or gx > width - 1 or gz > depth - 1:
		return NAN
	var ix := mini(int(gx), width - 2)
	var iz := mini(int(gz), depth - 2)
	var fx := gx - ix
	var fz := gz - iz
	var h00 := heights[iz * width + ix]
	var h10 := heights[iz * width + ix + 1]
	var h01 := heights[(iz + 1) * width + ix]
	var h11 := heights[(iz + 1) * width + ix + 1]
	if fx + fz <= 1.0:
		return h00 + (h10 - h00) * fx + (h01 - h00) * fz
	return h11 + (h01 - h11) * (1.0 - fx) + (h10 - h11) * (1.0 - fz)


## Põe em `body` um CollisionShape3D com HeightMapShape3D por bloco de CHUNK m. `offset` = posição do mundo onde
## fica a origem local do corpo (o chão do mapa fica na origem da região). Devolve quantos blocos.
func add_collision(body: StaticBody3D, offset := Vector3.ZERO) -> int:
	var n := 0
	for cz in (depth - 1) / CHUNK:
		for cx in (width - 1) / CHUNK:
			var shape := HeightMapShape3D.new()
			shape.map_width = CHUNK + 1
			shape.map_depth = CHUNK + 1
			var block := PackedFloat32Array()
			block.resize((CHUNK + 1) * (CHUNK + 1))
			var i := 0
			for z in CHUNK + 1:
				var row := (cz * CHUNK + z) * width + cx * CHUNK
				for x in CHUNK + 1:
					block[i] = heights[row + x]
					i += 1
			shape.map_data = block
			var cs := CollisionShape3D.new()
			cs.name = "ChaoVHM_%d_%d" % [cx, cz]
			cs.shape = shape
			# a HeightMapShape3D fica centrada no nó e mede CHUNK m (CHUNK + 1 amostras)
			cs.position = Vector3(origin.x + (cx * CHUNK + CHUNK * 0.5) * spacing, 0.0,
					origin.y + (cz * CHUNK + CHUNK * 0.5) * spacing) - offset
			body.add_child(cs)
			n += 1
	return n

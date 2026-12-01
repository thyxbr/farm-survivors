extends RefCounted
## Opção B do servidor (Etapa 1): terreno sem GDExtension. Lê o mapa de altura exportado do Terrain3D
## (arquivo binário próprio, float32) e monta a colisão com HeightMapShape3D do próprio Godot.
##
## Formato do arquivo (.vhm, little-endian):
##   4 bytes  "VHM1"
##   int32    largura (amostras em X)
##   int32    profundidade (amostras em Z)
##   float32  origem X (m) da amostra [0, 0]
##   float32  origem Z (m) da amostra [0, 0]
##   float32  espaçamento entre amostras (m)
##   float32  altura mínima, float32 altura máxima
##   float32 × largura × profundidade, linha a linha (Z externo, X interno)

const MAGIC := "VHM1"
const HEADER_BYTES := 32

## Diagonal usada para dividir cada quadrado em dois triângulos em height_at().
## Medido na Etapa 1 (ver docs/mundo/etapa1): DIAG_MAIN liga (x, z) a (x+1, z+1); DIAG_ANTI liga (x+1, z) a (x, z+1).
enum Interp { BILINEAR, DIAG_MAIN, DIAG_ANTI }

var width := 0
var depth := 0
var origin := Vector2.ZERO
var spacing := 1.0
var min_h := 0.0
var max_h := 0.0
var heights := PackedFloat32Array()
var interp: Interp = Interp.DIAG_MAIN


static func save_file(path: String, data: PackedFloat32Array, w: int, d: int, org: Vector2, sp: float) -> Error:
	assert(data.size() == w * d)
	var lo := INF
	var hi := -INF
	for v in data:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_32(w)
	f.store_32(d)
	f.store_float(org.x)
	f.store_float(org.y)
	f.store_float(sp)
	f.store_float(lo)
	f.store_float(hi)
	f.store_buffer(data.to_byte_array())
	f.close()
	return OK


func load_file(path: String) -> Error:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return FileAccess.get_open_error()
	if f.get_buffer(4).get_string_from_ascii() != MAGIC:
		return ERR_FILE_UNRECOGNIZED
	width = f.get_32()
	depth = f.get_32()
	origin = Vector2(f.get_float(), f.get_float())
	spacing = f.get_float()
	min_h = f.get_float()
	max_h = f.get_float()
	heights = f.get_buffer(width * depth * 4).to_float32_array()
	f.close()
	return OK if heights.size() == width * depth else ERR_FILE_CORRUPT


func sample(ix: int, iz: int) -> float:
	ix = clampi(ix, 0, width - 1)
	iz = clampi(iz, 0, depth - 1)
	return heights[iz * width + ix]


## Altura no ponto (x, z) do mundo, sem física. Fora do mapa devolve NAN.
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
	match interp:
		Interp.BILINEAR:
			return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)
		Interp.DIAG_MAIN:
			if fx >= fz:
				return h00 + (h10 - h00) * fx + (h11 - h10) * fz
			return h00 + (h11 - h01) * fx + (h01 - h00) * fz
		_:
			if fx + fz <= 1.0:
				return h00 + (h10 - h00) * fx + (h01 - h00) * fz
			return h11 + (h01 - h11) * (1.0 - fx) + (h10 - h11) * (1.0 - fz)


## Monta a colisão em blocos de chunk × chunk metros (com uma amostra de sobreposição, sem frestas).
## Devolve os StaticBody3D criados (já filhos de `parent`).
func build_collision(parent: Node, chunk := 512, layer := 1) -> Array[StaticBody3D]:
	var out: Array[StaticBody3D] = []
	var cells_x := (width - 1) / chunk
	var cells_z := (depth - 1) / chunk
	for cz in cells_z:
		for cx in cells_x:
			var shape := HeightMapShape3D.new()
			shape.map_width = chunk + 1
			shape.map_depth = chunk + 1
			var block := PackedFloat32Array()
			block.resize((chunk + 1) * (chunk + 1))
			var i := 0
			for z in chunk + 1:
				var row := (cz * chunk + z) * width + cx * chunk
				for x in chunk + 1:
					block[i] = heights[row + x]
					i += 1
			shape.map_data = block
			var body := StaticBody3D.new()
			body.name = "HM_%d_%d" % [cx, cz]
			body.collision_layer = layer
			body.collision_mask = 0
			var col := CollisionShape3D.new()
			col.shape = shape
			body.add_child(col)
			# HeightMapShape3D fica centrado na origem do corpo e mede (map_width - 1) amostras
			body.position = Vector3(origin.x + (cx * chunk + chunk * 0.5) * spacing, 0.0,
					origin.y + (cz * chunk + chunk * 0.5) * spacing)
			if not is_equal_approx(spacing, 1.0):
				body.scale = Vector3(spacing, 1.0, spacing)
			parent.add_child(body)
			out.append(body)
	return out

extends RefCounted
## I4 Fase A: o relevo ATUAL do Vale lido da estrutura de edição (MapMountain, serra, passagem, rio e pintura de
## scenes/maps/vale.tscn), pela mesma fórmula que o jogo usa hoje (ground.gd). Só o gerador e a medição usam isto;
## depois da geração o .vhm é a fonte da altura.

const MAP_ID := "vila"

var root: Node          ## MapRoot do Vale (fora da árvore)
var ground: Node3D      ## ground.gd montado como o jogo monta (make_ground), fora da árvore
var river_pts := PackedVector2Array()   ## caminho suavizado do rio (espaço do mapa = mundo: o Vale fica na origem)
var river_half := 0.0   ## meia largura da faixa sem chão (água + margem)
var river_w := 0.0      ## meia largura da água
var river_bank := 0.0
var river_water_y := 0.0
var _river_box := Rect2()


func _init() -> void:
	root = MapData.load_root(MAP_ID)
	assert(root != null, "cena do Vale não carregou")
	assert(MapData.origin(MAP_ID) == Vector3.ZERO, "o Vale tem de estar na origem")
	ground = root.make_ground(Vector2.ZERO)
	for r: MapRiver in root.pieces(MapRiver):
		assert(river_pts.is_empty(), "o gerador só trata um rio")
		river_pts = r.samples()
		river_half = r.half_total()
		river_w = r.width / 2.0
		river_bank = r.bank
		river_water_y = r.water_y
	if not river_pts.is_empty():
		var lo := river_pts[0]
		var hi := river_pts[0]
		for p in river_pts:
			lo = lo.min(p)
			hi = hi.max(p)
		_river_box = Rect2(lo, hi - lo).grow(river_half + 4.0)


func free_nodes() -> void:
	ground.free()
	root.free()


## Altura da fórmula atual (ground.gd: max(morros, serra com passagem)); 0 no chão plano.
func formula(x: float, z: float) -> float:
	return ground.height_at(x, z)


## Distância de (x, z) até o eixo do rio (INF longe dele).
func river_distance(x: float, z: float) -> float:
	if river_pts.is_empty() or not _river_box.has_point(Vector2(x, z)):
		return INF
	return MapRiver.distance_to(river_pts, Vector2(x, z))


## Altura do leito escavado (alternativa "leito", só medida): o perfil da margem do MapRiver (_profile), 0 depois
## da margem. Rio é plano (y = 0 no projeto atual).
func bed_height(d: float) -> float:
	var w := river_w
	var b := river_bank
	var prof := [[0.0, river_water_y - 0.6], [w - 1.2, river_water_y - 0.6], [w - 0.1, river_water_y - 0.12],
		[w + b * 0.3, river_water_y + 0.12], [w + b * 0.62, -0.17], [w + b * 0.85, -0.05], [w + b + 0.2, -0.03],
		[w + b + 0.6, 0.0]]
	if d >= prof[prof.size() - 1][0]:
		return 0.0
	for k in prof.size() - 1:
		if d <= prof[k + 1][0]:
			var t: float = (d - prof[k][0]) / maxf(prof[k + 1][0] - prof[k][0], 1e-6)
			return lerpf(prof[k][1], prof[k + 1][1], t)
	return 0.0


## Pintura (MapGroundPaint) em (x, z): [cor sRGB misturada sobre branco, quanto é terra lisa, quanto é forma].
## Mesma conta do ground.gdshader (distância com sinal, borda macia, ordem das formas), SEM o ruído da borda
## (edge_n vem da textura de ruído da GPU) e sem o tom da grama: é a preparação da pintura, não o visual final.
func paint(x: float, z: float) -> Array:
	var col := Color(1, 1, 1)
	var dirt := 0.0
	var cover := 0.0
	var shapes: PackedVector4Array = ground._shapes
	var cols: PackedVector4Array = ground._cols
	var mix: PackedFloat32Array = ground._mix
	var angs: PackedFloat32Array = ground._angs
	for i in shapes.size():
		var s := shapes[i]
		var c := cols[i]
		var dp := Vector2(x - s.x, z - s.y)
		var d := 0.0
		if s.w < 0.0:
			d = dp.length() - s.z
		else:
			var ca := cos(angs[i])
			var sa := sin(angs[i])
			var q := Vector2(dp.x * ca - dp.y * sa, dp.x * sa + dp.y * ca)
			var dd := q.abs() - Vector2(s.z, s.w)
			d = dd.max(Vector2.ZERO).length() + minf(maxf(dd.x, dd.y), 0.0)
		var soft := c.w
		var a := 1.0 - smoothstep(-soft * 0.3 - 0.02, soft * 0.3 + 0.02, d)
		if a <= 0.0:
			continue
		var g := mix[i]
		var sc := Color(c.x, c.y, c.z).linear_to_srgb()
		if g > 0.0:   # grama baixa: a forma só tinge (35 %) a grama
			sc = Color(1, 1, 1).lerp(sc, 0.35)
		col = col.lerp(sc, a)
		dirt = lerpf(dirt, 1.0 - maxf(g, 0.0), a)
		cover = maxf(cover, a)
	return [col, dirt, cover]

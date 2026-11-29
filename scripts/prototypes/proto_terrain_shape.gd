extends RefCounted
## Relevo do protótipo visual (Fase de modernização do cenário, só protótipo): um recorte de 256 x 256 m
## inspirado no Vale de Valdoria. Campina quase plana no meio (onde se anda e se luta), colinas suaves em
## volta, um morro rochoso a nordeste e a serra na borda, como a serra que cerca os mapas do jogo.
## Só o construtor (tools/proto_visual/build_vale_proto.gd) usa isto: no jogo a altura vem do Terrain3D.

const HALF := 128.0
## Trilha de terra batida (x, z), do ponto de partida para o sul e um ramal até o morro rochoso.
const TRAIL := [Vector2(2, 118), Vector2(-6, 82), Vector2(6, 48), Vector2(-2, 18), Vector2(0, 0),
		Vector2(12, -22), Vector2(28, -40), Vector2(44, -50)]
const TRAIL_HALF_WIDTH := 1.6
const HILL := Vector3(58, -66, 46)        # morro rochoso: centro x, z e raio
const HILL_HEIGHT := 17.0

var _n_roll := FastNoiseLite.new()
var _n_detail := FastNoiseLite.new()
var _n_ridge := FastNoiseLite.new()


func _init() -> void:
	_n_roll.seed = 20261127
	_n_roll.frequency = 0.011
	_n_roll.fractal_octaves = 3
	_n_detail.seed = 77
	_n_detail.frequency = 0.07
	_n_detail.fractal_octaves = 2
	_n_ridge.seed = 913
	_n_ridge.frequency = 0.03
	_n_ridge.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_n_ridge.fractal_octaves = 3


## Altura do chão em (x, z), em metros.
func height(x: float, z: float) -> float:
	var p := Vector2(x, z)
	var from_center := p.length()
	# campina: ondula só um pouco perto do centro e vai ganhando relevo para fora
	var open := smoothstep(26.0, 80.0, from_center)
	var h := _n_roll.get_noise_2d(x, z) * (0.7 + 4.3 * open)
	h += _n_detail.get_noise_2d(x, z) * 0.18
	# morro rochoso: encosta íngreme (vira rocha pelo autoshader) com cristas
	var dh := p.distance_to(Vector2(HILL.x, HILL.y)) / HILL.z
	if dh < 1.0:
		var s := 1.0 - dh
		var shape := pow(s, 1.25) * (3.0 - 2.0 * s) * 0.5
		h += HILL_HEIGHT * shape * (0.8 + 0.35 * _n_ridge.get_noise_2d(x, z))
	# serra da borda: sobe nos últimos ~40 m
	var edge := maxf(absf(x), absf(z))
	var rise := smoothstep(86.0, HALF, edge)
	if rise > 0.0:
		h += rise * (16.0 + 9.0 * _n_ridge.get_noise_2d(x * 0.6, z * 0.6) + 5.0 * _n_roll.get_noise_2d(z, x))
	# a trilha fica mais plana e um palmo abaixo do capim em volta
	var td := trail_distance(p)
	if td < 5.0:
		var k := 1.0 - smoothstep(TRAIL_HALF_WIDTH, 5.0, td)
		h = lerpf(h, h * 0.6 - 0.12, k)
	return h


## Distância de (x, z) até a trilha.
func trail_distance(p: Vector2) -> float:
	var best := INF
	for i in TRAIL.size() - 1:
		var a: Vector2 = TRAIL[i]
		var b: Vector2 = TRAIL[i + 1]
		var ab := b - a
		var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		best = minf(best, p.distance_to(a + ab * t))
	return best


## Cor do mapa de cores do Terrain3D (multiplica a textura; alfa = rugosidade, 0,5 = neutro).
## Trilha de terra, manchas de capim mais quente e mais frio (paleta de fantasia, não fotográfica).
func color(x: float, z: float) -> Color:
	var p := Vector2(x, z)
	var warm := _n_roll.get_noise_2d(x * 2.3 + 400.0, z * 2.3) * 0.5 + 0.5
	var c := Color(1.0, 1.0, 1.0).lerp(Color(1.0, 0.95, 0.7), warm * 0.55)
	var cool := _n_detail.get_noise_2d(x * 0.25 - 90.0, z * 0.25) * 0.5 + 0.5
	c = c.lerp(Color(0.8, 0.97, 0.92), smoothstep(0.55, 0.9, cool) * 0.6)
	var td := trail_distance(p)
	var dirt := 1.0 - smoothstep(TRAIL_HALF_WIDTH * 0.7, TRAIL_HALF_WIDTH + 1.4 + _n_detail.get_noise_2d(x, z) * 0.8, td)
	c = c.lerp(Color(0.78, 0.6, 0.42), dirt)
	c.a = lerpf(0.5, 0.62, dirt)
	return c

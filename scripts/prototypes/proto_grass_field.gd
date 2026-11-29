@tool
extends Node3D
## Grama do protótipo visual: camadas do SimpleGrassTextured espalhadas sobre o Terrain3D irmão, em blocos
## (cada bloco é um MultiMesh com AABB próprio, então some fora da câmera e longe dela).
## Monta no editor e no jogo a partir da altura do terreno (não salva as instâncias na cena): mudou o
## relevo no Terrain3D, é só reabrir a cena ou clicar em `rebuild`.

const SGT := preload("res://addons/simplegrasstextured/grass.gd")
const SHAPE := preload("res://scripts/prototypes/proto_terrain_shape.gd")

## Terreno de onde vem a altura e a inclinação.
@export var terrain_path := NodePath("../Terrain3D")
## Meia largura da área com grama (m), a partir do centro do nó.
@export var half_extent := 112.0
@export var chunk_size := 32.0
## Multiplica a densidade de todas as camadas (1 = a do protótipo).
@export_range(0.0, 3.0) var density_scale := 1.0:
	set(v):
		density_scale = v
		_queue_rebuild()
## Acima desta inclinação (graus) não nasce grama: fica a rocha do autoshader.
@export_range(0.0, 60.0) var max_slope_deg := 30.0
## Distância em que cada bloco some (m). 0 = nunca.
@export var chunk_visibility := 62.0
## Grama que se dobra com o personagem (custo extra: um mapa de altura por bloco).
@export var interactive := true
@export var rebuild := false:
	set(v):
		if v:
			_queue_rebuild()

## Camadas: textura, cor, densidade por m², altura, largura, variação, ruído de touceira (limiar, 0 = em tudo).
var layers := [
	{"name": "Relva", "texture": "res://assets/env_v2/grass/grassbushcc008.png",
		"albedo": Color(0.6, 0.78, 0.46), "density": 4.6, "h": 0.42, "w": 0.85, "var": -0.3, "clump": 0.0,
		"strength": 0.5},
	{"name": "Capim alto", "texture": "res://assets/env_v2/grass/t_grass_2.png",
		"albedo": Color(0.62, 0.8, 0.44), "density": 0.7, "h": 0.72, "w": 0.8, "var": -0.35, "clump": 0.15,
		"strength": 0.7},
]

var _shape: RefCounted
var _clump := FastNoiseLite.new()
var _pending := false
var stats := {"instances": 0, "chunks": 0, "ms": 0}


func _ready() -> void:
	_clump.seed = 4242
	_clump.frequency = 0.045
	_queue_rebuild()


func _queue_rebuild() -> void:
	if not is_inside_tree() or _pending:
		return
	_pending = true
	_build.call_deferred()


func _build() -> void:
	_pending = false
	for c in get_children():
		if c.has_meta(&"proto_grass"):
			c.queue_free()
	var terrain: Node = get_node_or_null(terrain_path)
	if terrain == null or terrain.get("data") == null:
		push_warning("ProtoGrassField: sem Terrain3D em %s" % terrain_path)
		return
	var data: Object = terrain.data
	_shape = SHAPE.new()
	var t0 := Time.get_ticks_msec()
	var total := 0
	var chunks := 0
	var n := int(ceil(half_extent * 2.0 / chunk_size))
	var o := global_position
	for li in layers.size():
		var L: Dictionary = layers[li]
		var tex := load(L.texture) as Texture2D
		for cx in n:
			for cz in n:
				var x0 := -half_extent + cx * chunk_size
				var z0 := -half_extent + cz * chunk_size
				var rng := RandomNumberGenerator.new()
				rng.seed = hash(Vector3i(li, cx, cz))
				var xf := _chunk_transforms(data, rng, L, Rect2(x0, z0, chunk_size, chunk_size), o)
				if xf.is_empty():
					continue
				var g: MultiMeshInstance3D = SGT.new()
				g.name = "%s_%d_%d" % [L.name, cx, cz]
				g.set_meta(&"proto_grass", true)
				add_child(g)
				g.texture_albedo = tex
				g.albedo = L.albedo
				g.scale_h = L.h
				g.scale_w = L.w
				g.scale_var = L.var
				g.grass_strength = L.strength
				g.interactive = interactive
				g.interactive_level_xz = 1.8   # quanto a grama abre para o lado ao passar
				g.interactive_level_y = 0.2   # e quanto ela abaixa
				g.optimization_by_distance = true
				g.optimization_dist_min = 26.0
				g.optimization_dist_max = 70.0
				g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				if chunk_visibility > 0.0:
					g.visibility_range_end = chunk_visibility
					g.visibility_range_end_margin = 8.0
					g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
				var mm := MultiMesh.new()
				mm.transform_format = MultiMesh.TRANSFORM_3D
				mm.mesh = g.multimesh.mesh if g.multimesh else null
				mm.instance_count = xf.size()
				for i in xf.size():
					mm.set_instance_transform(i, xf[i])
				g.multimesh = mm
				g.recalculate_custom_aabb()
				total += xf.size()
				chunks += 1
	stats = {"instances": total, "chunks": chunks, "ms": Time.get_ticks_msec() - t0}
	print("ProtoGrassField: %d tufos em %d blocos (%d ms)" % [total, chunks, stats.ms])


func _chunk_transforms(data: Object, rng: RandomNumberGenerator, L: Dictionary, r: Rect2, o: Vector3) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	var count := int(r.size.x * r.size.y * float(L.density) * density_scale)
	var min_up := cos(deg_to_rad(max_slope_deg))
	for i in count:
		var x := r.position.x + rng.randf() * r.size.x
		var z := r.position.y + rng.randf() * r.size.y
		var c := _clump.get_noise_2d(x, z) * 0.5 + 0.5
		if float(L.clump) > 0.0 and c < 0.5 + float(L.clump):
			continue
		# touceiras: o ruído afina a grama em manchas, como o capim do jogo
		if rng.randf() > lerpf(0.45, 1.0, c):
			continue
		if _shape.trail_distance(Vector2(x, z)) < 1.9:
			continue
		var wp := o + Vector3(x, 0.0, z)
		var hgt: float = data.get_height(wp)
		if is_nan(hgt):
			continue
		var nrm: Vector3 = data.get_normal(wp)
		if nrm.y < min_up:
			continue
		var up := Vector3.UP.lerp(nrm, 0.5).normalized()
		var s := rng.randf_range(0.8, 1.25)
		var b := Basis(Vector3.UP, rng.randf() * TAU)
		b = _align(b, up).scaled(Vector3(s, s * rng.randf_range(0.85, 1.2), s))
		out.append(Transform3D(b, Vector3(x, hgt - o.y - 0.03, z)))
	return out


static func _align(b: Basis, up: Vector3) -> Basis:
	var axis := Vector3.UP.cross(up)
	if axis.length_squared() < 1e-6:
		return b
	return Basis(axis.normalized(), Vector3.UP.angle_to(up)) * b

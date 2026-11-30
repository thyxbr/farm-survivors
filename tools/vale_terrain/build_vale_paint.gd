extends SceneTree
## I4 Fase C — 2º passo dos dados do Vale: a PINTURA. Relê as regiões já geradas (build_vale_terrain.gd) e troca só
## o mapa de controle e o de cor; altura, furos do rio e o .vhm não mudam. Rode COM janela, depois do gerador:
##   godot --path . -s res://tools/vale_terrain/build_vale_paint.gd -- [--out=res://scenes/continente/terrain]
## Depois: --import  e  build_vale_terrain_assets.gd (texturas 0 rocha, 1 relva, 2 terra).
##
## Por que no controle: o color map do Terrain3D MULTIPLICA o albedo (e não passa de 1), então pintar a trilha só
## pela cor escurecia a relva (Fase A). Aqui cada vértice das formas de terra (MapGroundPaint sem capim) recebe a
## textura 2 (terra) como base e a relva (1) como overlay, com blend = 1 − quanto é terra (bordas macias e
## irregulares, como o ground.gdshader); o color map só tinge de leve (cor da forma ÷ cor média da textura).
## Gera também textures/terra_alb_ht.png: a Ground037 (CC0, assets/env_v2/terrain) recolorida para terra batida
## clara (mesma altura no alfa; normal e rugosidade são as da Ground037).

const Relief := preload("res://tools/vale_terrain/vale_relief.gd")
const BOX := 200.0                    ## pintura só no miolo (as formas do Vale ficam dentro de ±130)
const TERRA_MEAN := Color(0.66, 0.6, 0.5)    ## cor média da terra gerada (sRGB): o tingimento divide por ela
const RELVA_MEAN := Color(0.5, 0.62, 0.36)   ## cor média aproximada da relva (Ground037 × albedo_color do asset)
const GELO_MEAN := Color(0.86, 0.9, 0.95)    ## cor média do gelo gerado
const ROCHA_MEAN := Color(0.45, 0.42, 0.42)  ## cor média aproximada da rocha (Rock023 × albedo_color do asset)
## Ids das texturas (build_vale_assets_c.gd): 0 rocha, 1 relva, 2 terra, 3 gelo.
const TEX_ROCHA := 0
const TEX_TERRA := 2
const TEX_GELO := 3
const SRC_ALB := "res://assets/env_v2/terrain/ground037_alb_ht.png"

var out := "res://scenes/continente/terrain"
var rep := {}


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6).trim_suffix("/")
	_run.call_deferred()


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	var relief := Relief.new()
	var g: Node3D = relief.ground
	var shapes: PackedVector4Array = g._shapes
	var cols: PackedVector4Array = g._cols
	var mix: PackedFloat32Array = g._mix
	var angs: PackedFloat32Array = g._angs
	var n1 := FastNoiseLite.new()
	n1.seed = 4711
	n1.frequency = 0.05
	var n2 := FastNoiseLite.new()
	n2.seed = 1174
	n2.frequency = 0.23

	var terrain := Terrain3D.new()
	terrain.vertex_spacing = 1.0
	root.add_child(terrain)
	await process_frame
	terrain.collision_mode = 0
	terrain.region_size = Terrain3D.SIZE_512
	terrain.data_directory = out + "/terrain_data_512"
	await process_frame
	var data: Terrain3DData = terrain.data
	if data.get_region_count() != 4:
		printerr("[pintura] esperava 4 regiões, vieram %d" % data.get_region_count())
		quit(1)
		return
	rep["auto_antes_no_centro"] = data.get_control_auto(Vector3(0, 0, 0))
	rep["auto_antes_morro"] = data.get_control_auto(Vector3(-110, 0, 110))
	var holes_before := _count_holes(data)
	var dirt_n := 0
	var tint_n := 0
	var b := int(BOX)
	for z in range(-b, b + 1):
		for x in range(-b, b + 1):
			var pos := Vector3(x, 0, z)
			var col := Color(1, 1, 1)
			var dirt := 0.0
			var base_tex := TEX_TERRA
			var base_a := 0.0
			var en := n1.get_noise_2d(x, z) * 0.7 + n2.get_noise_2d(x, z) * 0.3   # borda irregular (~ −0,5..0,5)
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
				d += en * 1.4 * soft
				var a := 1.0 - smoothstep(-soft * 0.3 - 0.02, soft * 0.3 + 0.02, d)
				if a <= 0.0:
					continue
				var gm := mix[i]
				var sc := Color(c.x, c.y, c.z).linear_to_srgb()
				var t: Color
				if gm > 0.0:
					# capim parcial: a parte de terra (1 − gm) tingida pela cor da forma; a parte de relva (gm) só de
					# leve, como a grama baixa do ground.gdshader (ex.: o chão escuro da Teia das Tecelãs, gm 0,35)
					t = _ratio(sc, TERRA_MEAN).lerp(Color(1, 1, 1).lerp(_ratio(sc, RELVA_MEAN), 0.35), gm)
				else:
					# superfície da forma (MapGroundPaint): gelo (ou chão claro de neve) -> gelo; rocha nua -> rocha;
					# o resto (ruas, praças, trilhas) -> terra; cada uma tingida pela cor da forma
					var tex := TEX_TERRA
					var mean := TERRA_MEAN
					if (gm <= -0.5 and gm > -1.5) or sc.get_luminance() > 0.7:
						tex = TEX_GELO
						mean = GELO_MEAN
					elif gm <= -1.5:
						tex = TEX_ROCHA
						mean = ROCHA_MEAN
					t = _ratio(sc, mean)
					if a >= base_a:   # a forma que mais cobre o vértice escolhe a textura de base
						base_a = a
						base_tex = tex
				col = col.lerp(t, a)
				dirt = lerpf(dirt, 1.0 - maxf(gm, 0.0), a)
			if dirt > 0.02:
				data.set_control_auto(pos, false)
				data.set_control_base_id(pos, base_tex)
				data.set_control_overlay_id(pos, 1)
				data.set_control_blend(pos, clampf(1.0 - dirt, 0.0, 1.0))
				dirt_n += 1
			if col != Color(1, 1, 1):
				tint_n += 1
			col.a = 0.5
			data.set_pixel(Terrain3DRegion.TYPE_COLOR, pos, col)
	data.update_maps(Terrain3DRegion.TYPE_CONTROL)
	data.update_maps(Terrain3DRegion.TYPE_COLOR)
	rep["vertices_terra"] = dirt_n
	rep["vertices_tingidos"] = tint_n
	rep["furos_antes"] = holes_before
	rep["furos_depois"] = _count_holes(data)
	for loc in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(0, 0)]:
		data.set_region_modified(loc, true)
	data.save_directory(out + "/terrain_data_512")

	# textura de terra (Ground037 recolorida), com o .import igual ao da Ground037 (VRAM, mipmaps)
	_recolor("terra_alb_ht.png", Color(0.42, 0.35, 0.26), Color(0.86, 0.79, 0.66), 0.12)
	_recolor("gelo_alb_ht.png", Color(0.66, 0.75, 0.86), Color(0.97, 0.98, 1.0), 0.0)

	# manifesto: o .vhm não muda; as regiões têm hash novo
	var mlines := PackedStringArray()
	mlines.append("%s  heightmap.vhm" % FileAccess.get_sha256(out + "/heightmap.vhm"))
	var files := Array(DirAccess.get_files_at(out + "/terrain_data_512"))
	files.sort()
	for f in files:
		mlines.append("%s  terrain_data_512/%s" % [FileAccess.get_sha256(out + "/terrain_data_512/" + f), f])
	var mf := FileAccess.open(out + "/terrain_manifest.sha256", FileAccess.WRITE)
	mf.store_string("\n".join(mlines) + "\n")
	mf.close()
	rep["ms"] = Time.get_ticks_msec() - t0
	var jf := FileAccess.open(out + "/paint_report.json", FileAccess.WRITE)
	jf.store_string(JSON.stringify(rep, "  ", true))
	jf.close()
	print("[pintura] OK ", JSON.stringify(rep))
	terrain.queue_free()
	relief.free_nodes()
	await process_frame
	quit(0)


## Textura derivada da Ground037 (CC0): a luminância vira uma rampa de `dark` a `light` (+ `keep` da cor original);
## o alfa (altura) fica. O .import copia a seção [params] da Ground037 (VRAM, mipmaps: o Terrain3D exige o mesmo
## formato em todas as texturas).
func _recolor(file: String, dark: Color, light: Color, keep: float) -> void:
	var src := Image.load_from_file(ProjectSettings.globalize_path(SRC_ALB))
	src.decompress()
	src.convert(Image.FORMAT_RGBA8)
	for y in src.get_height():
		for x in src.get_width():
			var p := src.get_pixel(x, y)
			var l := clampf((p.r * 0.299 + p.g * 0.587 + p.b * 0.114 - 0.12) / 0.5, 0.0, 1.0)
			var nc := dark.lerp(light, smoothstep(0.0, 1.0, l))
			nc = nc.lerp(Color(p.r, p.g, p.b).lerp(nc, 0.5), keep)
			nc.a = p.a
			src.set_pixel(x, y, nc)
	var tpath := out + "/textures/" + file
	src.save_png(ProjectSettings.globalize_path(tpath))
	if FileAccess.file_exists(tpath + ".import"):
		return   # o .import guarda o uid: não reescreve
	var imp := FileAccess.get_file_as_string(SRC_ALB + ".import")
	var params := imp.substr(imp.find("[params]"))
	var f := FileAccess.open(tpath + ".import", FileAccess.WRITE)
	f.store_string("[remap]\n\nimporter=\"texture\"\ntype=\"CompressedTexture2D\"\n\n" + params)
	f.close()


## Cor da forma ÷ cor média da textura, por canal, até 1 (o color map só escurece).
static func _ratio(c: Color, mean: Color) -> Color:
	return Color(clampf(c.r / mean.r, 0.35, 1.0), clampf(c.g / mean.g, 0.35, 1.0), clampf(c.b / mean.b, 0.35, 1.0))


func _count_holes(data) -> int:
	var n := 0
	for z in range(-60, 0):
		for x in range(-160, 161):
			if data.get_control_hole(Vector3(x, 0, z)):
				n += 1
	return n

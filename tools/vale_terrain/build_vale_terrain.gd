extends SceneTree
## I4 Fase A: gerador dos dados Terrain3D do Vale a partir do relevo ATUAL (MapMountain + serra + passagem da
## cena scenes/maps/vale.tscn, fórmula do ground.gd). Rode COM janela (o Terrain3D precisa do renderizador):
##   godot --path . -s res://tools/vale_terrain/build_vale_terrain.gd -- [--out=res://scenes/continente/terrain]
## A pasta de saída tem de não existir ou estar vazia (o Terrain3D dá SIGFPE gravando por cima). Gera:
##   <out>/terrain_data_512/terrain3d*.res   4 regiões de 512 m: o Vale é a célula central do continente (±512 m)
##   <out>/heightmap.vhm                     altura exportada DAS REGIÕES (não da fórmula): o que o jogo vai ler
##   <out>/terrain_manifest.sha256           SHA-256 do .vhm e das regiões (formato do sha256sum)
##   <out>/textures/*.png (+ .import)        texturas em arquivo (encosta, grama); o .tres vem do 2º passo
##   <out>/terrain_material.tres             material (auto-shader)
##   <out>/build_report.json                 números da geração
## Depois: godot --headless --path . --import  e  -s res://tools/vale_terrain/build_vale_terrain_assets.gd
## Rio: modo "furo" (o atual): a altura fica a da fórmula (0 no leito) e as células da faixa do rio viram buraco
## SÓ no visual do Terrain3D, como o shader do chão faz hoje; a margem e a água continuam do MapRiver.

const Relief := preload("res://tools/vale_terrain/vale_relief.gd")
const HM := preload("res://tools/vale_terrain/heightmap_terrain.gd")

const HALF := 512           ## de -512 a +512 m (4 regiões de 512 m)
const SIZE := HALF * 2
## Furo do rio: vértice com distância ao eixo < meia faixa - recuo vira buraco (a quadra do Terrain3D com um vértice
## furado some). O recuo deixa a grama cobrir a parte de cima da margem (que fica 3–17 cm abaixo do chão).
const HOLE_INSET := 0.75
## Só fura no chão plano (fora dos morros/serra: lá o relevo cobre o rio, como hoje).
const HOLE_MAX_H := 0.02

var out := "res://scenes/continente/terrain"
var rep := {}


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6).trim_suffix("/")
	_build.call_deferred()


func _fail(msg: String) -> void:
	printerr("[vale] FALHOU: " + msg)
	quit(1)


func _build() -> void:
	var t0 := Time.get_ticks_msec()
	var abs_out := ProjectSettings.globalize_path(out)
	if DirAccess.dir_exists_absolute(abs_out):
		var d := DirAccess.open(abs_out)
		if not d.get_files().is_empty() or not d.get_directories().is_empty():
			_fail("pasta de saída não está vazia: " + abs_out)
			return
	DirAccess.make_dir_recursive_absolute(abs_out + "/terrain_data_512")
	DirAccess.make_dir_recursive_absolute(abs_out + "/textures")
	rep["godot"] = Engine.get_version_info().string
	rep["terrain3d"] = ProjectSettings.get_setting("editor_plugins/enabled", []).size()

	# 1) fórmula -> imagem de altura (1 amostra/m) e pintura -> color map
	var relief := Relief.new()
	var himg := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RF)
	var cimg := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var hmin := INF
	var hmax := -INF
	for pz in SIZE:
		for px in SIZE:
			var x := float(px - HALF)
			var z := float(pz - HALF)
			var h := relief.formula(x, z)
			hmin = minf(hmin, h)
			hmax = maxf(hmax, h)
			himg.set_pixel(px, pz, Color(h, 0, 0, 1))
			var pt: Array = relief.paint(x, z) if absf(x) < 200.0 and absf(z) < 200.0 else [Color(1, 1, 1), 0.0, 0.0]
			var c: Color = pt[0]
			c.a = 0.5   # alfa do color map = rugosidade (0,5 = sem mudança)
			cimg.set_pixel(px, pz, c)
	rep["formula_ms"] = Time.get_ticks_msec() - t0
	rep["formula_min"] = hmin
	rep["formula_max"] = hmax
	print("[vale] fórmula: %d × %d em %d ms, altura %.3f .. %.3f m" % [SIZE, SIZE, rep.formula_ms, hmin, hmax])

	# 2) Terrain3D: regiões de 512 m; region_size e collision_mode DEPOIS do add_child (antes se perdem)
	var terrain := Terrain3D.new()
	terrain.name = "Terrain3D"
	terrain.vertex_spacing = 1.0
	root.add_child(terrain)
	await process_frame
	terrain.collision_mode = 0  # DISABLED (a colisão do jogo virá do .vhm)
	terrain.region_size = Terrain3D.SIZE_512
	if terrain.region_size != 512:
		_fail("region_size não ficou 512")
		return
	terrain.data.import_images([himg, null, cimg], Vector3(-HALF, 0, -HALF), 0.0, 1.0)
	rep["regions"] = terrain.data.get_region_count()
	var locs := []
	for r in terrain.data.get_regions_active():
		locs.append(str(r.location))
	locs.sort()
	rep["region_locations"] = locs
	if rep.regions != 4:
		_fail("esperava 4 regiões, vieram %d" % rep.regions)
		return

	# 3) furo do rio (só visual: a altura não muda)
	var holes := 0
	if not relief.river_pts.is_empty():
		var lo := relief.river_pts[0]
		var hi := relief.river_pts[0]
		for p in relief.river_pts:
			lo = lo.min(p)
			hi = hi.max(p)
		var m := relief.river_half + 1.0
		for z in range(floori(lo.y - m), ceili(hi.y + m) + 1):
			for x in range(floori(lo.x - m), ceili(hi.x + m) + 1):
				if absi(x) >= HALF or absi(z) >= HALF:
					continue
				if relief.river_distance(x, z) < relief.river_half - HOLE_INSET and relief.formula(x, z) <= HOLE_MAX_H:
					terrain.data.set_control_hole(Vector3(x, 0, z), true)
					holes += 1
		terrain.data.update_maps(Terrain3DRegion.TYPE_CONTROL)
	rep["river_hole_vertices"] = holes

	# 4) material e texturas (PNG em arquivo; o .tres de assets é montado no 2º passo, depois do import)
	var mat := terrain.material
	mat.world_background = Terrain3DMaterial.NONE
	mat.auto_shader_enabled = true
	mat.set_shader_param("auto_slope", 1.6)
	mat.set_shader_param("blend_sharpness", 0.85)
	mat.show_region_grid = false
	await _tex_png("encosta", Color(0.40, 0.36, 0.30), Color(0.55, 0.50, 0.42))
	await _tex_png("grama", Color(0.22, 0.38, 0.14), Color(0.36, 0.53, 0.20))

	# 5) salvar os dados do Terrain3D
	terrain.data_directory = out + "/terrain_data_512"
	terrain.data.save_directory(out + "/terrain_data_512")
	ResourceSaver.save(mat, out + "/terrain_material.tres")

	# 6) .vhm lido das imagens de altura das regiões (1025 × 1025, de -512 a +512; a última linha/coluna repete a
	#    borda: não há região além de +512)
	var n := SIZE + 1
	var data := PackedFloat32Array()
	data.resize(n * n)
	for rz in range(-1, 1):
		for rx in range(-1, 1):
			var region = terrain.data.get_region(Vector2i(rx, rz))
			var img: Image = region.get_height_map()
			var px0 := (rx + 1) * 512
			var pz0 := (rz + 1) * 512
			for z in 512:
				for x in 512:
					data[(pz0 + z) * n + px0 + x] = img.get_pixel(x, z).r
	for i in n:
		data[i * n + SIZE] = data[i * n + SIZE - 1]
		data[SIZE * n + i] = data[(SIZE - 1) * n + i]
	var err := HM.save_file(out + "/heightmap.vhm", data, n, n, Vector2(-HALF, -HALF), 1.0)
	if err != OK:
		_fail("não salvou o .vhm: " + error_string(err))
		return
	# conferência: .vhm × data.get_height nos vértices (o buraco devolve NaN: contado à parte)
	var worst := 0.0
	var nan_count := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for k in 20000:
		var ix := rng.randi_range(0, SIZE - 1)
		var iz := rng.randi_range(0, SIZE - 1)
		var h: float = terrain.data.get_height(Vector3(ix - HALF, 0, iz - HALF))
		if is_nan(h):
			nan_count += 1
			continue
		worst = maxf(worst, absf(h - data[iz * n + ix]))
	rep["vhm_vs_get_height_20000_max"] = worst
	rep["vhm_vs_get_height_nan"] = nan_count

	# 7) manifesto (formato texto do sha256sum, LF, caminhos relativos a <out>)
	var lines := PackedStringArray()
	lines.append("%s  heightmap.vhm" % FileAccess.get_sha256(out + "/heightmap.vhm"))
	var files := Array(DirAccess.get_files_at(out + "/terrain_data_512"))
	files.sort()
	for f in files:
		lines.append("%s  terrain_data_512/%s" % [FileAccess.get_sha256(out + "/terrain_data_512/" + f), f])
	var mf := FileAccess.open(out + "/terrain_manifest.sha256", FileAccess.WRITE)
	mf.store_string("\n".join(lines) + "\n")
	mf.close()
	rep["files"] = files
	rep["total_ms"] = Time.get_ticks_msec() - t0
	var jf := FileAccess.open(out + "/build_report.json", FileAccess.WRITE)
	jf.store_string(JSON.stringify(rep, "  ", true))
	jf.close()
	print("[vale] OK: %d regiões, %d furos, .vhm × get_height máx %.6f m (NaN %d), %d ms"
			% [rep.regions, holes, worst, nan_count, rep.total_ms])
	terrain.queue_free()
	relief.free_nodes()
	await process_frame
	quit(0)


## Textura de ruído (albedo com alfa = altura, normal) gravada em PNG + .import (I2.2: sem perda, com mipmaps).
func _tex_png(stem: String, c0: Color, c1: Color) -> void:
	var fnl := FastNoiseLite.new()
	fnl.seed = 101 if stem == "encosta" else 202
	fnl.frequency = 0.01
	var grad := Gradient.new()
	grad.set_color(0, c0)
	grad.set_color(1, c1)
	var alb := NoiseTexture2D.new()
	alb.width = 512
	alb.height = 512
	alb.seamless = true
	alb.noise = fnl
	alb.color_ramp = grad
	await alb.changed
	var aimg := alb.get_image()
	aimg.convert(Image.FORMAT_RGBA8)
	for y in aimg.get_height():
		for x in aimg.get_width():
			var c := aimg.get_pixel(x, y)
			c.a = c.v
			aimg.set_pixel(x, y, c)
	var nrm := NoiseTexture2D.new()
	nrm.width = 512
	nrm.height = 512
	nrm.seamless = true
	nrm.as_normal_map = true
	nrm.noise = fnl
	await nrm.changed
	var nimg := nrm.get_image()
	nimg.convert(Image.FORMAT_RGBA8)
	for y in nimg.get_height():
		for x in nimg.get_width():
			var c := nimg.get_pixel(x, y)
			c.a = 0.85
			nimg.set_pixel(x, y, c)
	_save_png(aimg, out + "/textures/%s_albedo.png" % stem)
	_save_png(nimg, out + "/textures/%s_normal.png" % stem)


func _save_png(img: Image, path: String) -> void:
	var base := img.duplicate() as Image
	base.clear_mipmaps()
	var err := base.save_png(path)
	assert(err == OK, "não salvou %s" % path)
	var imp := path + ".import"
	if FileAccess.file_exists(imp):
		return
	var f := FileAccess.open(imp, FileAccess.WRITE)
	f.store_string("[remap]\n\nimporter=\"texture\"\ntype=\"CompressedTexture2D\"\n\n[params]\n\n"
			+ "compress/mode=0\nmipmaps/generate=true\nmipmaps/limit=-1\nprocess/fix_alpha_border=false\n"
			+ "process/premult_alpha=false\nprocess/normal_map_invert_y=false\ndetect_3d/compress_to=0\n")
	f.close()

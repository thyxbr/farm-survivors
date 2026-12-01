extends SceneTree
## I4 Fase A: medição dos dados gerados do Vale (headless).
##   godot --headless --path . -s res://tools/vale_terrain/measure_vale_terrain.gd -- [--out=...] [--json=caminho]
## 1) .vhm (interpolação da HeightMapShape3D) × fórmula atual, 10.000 pontos aleatórios por zona
## 2) nós da grade: .vhm × fórmula (devem ser iguais até o float32)
## 3) Terrain3D recarregado da pasta: get_height × .vhm em todos os vértices; furos só na faixa do rio
## 4) rio: altura no leito (modo furo) e o que mudaria com o leito escavado (alternativa, só medida)
## 5) .vhm × colisão ATUAL do jogo (raio na física: caixa em y=0 + morros côncavos com MTN_SINK)
## 6) peças com follow_ground (props, spawns, entidades...): altura assentada hoje × .vhm

const Relief := preload("res://tools/vale_terrain/vale_relief.gd")
const HM := preload("res://tools/vale_terrain/heightmap_terrain.gd")
const N_PTS := 10000

var out := "res://scenes/continente/terrain"
var json_path := ""
var R := {}
var relief
var hm


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6).trim_suffix("/")
		elif a.begins_with("--json="):
			json_path = a.substr(7)
	_run.call_deferred()


static func stats(errs: PackedFloat32Array, signed: PackedFloat32Array) -> Dictionary:
	var a := Array(errs)
	a.sort()
	var n := a.size()
	var sum := 0.0
	var ssum := 0.0
	for v in a:
		sum += v
	for v in signed:
		ssum += v
	var p := func(q: float) -> float: return a[clampi(int(ceil(q * n)) - 1, 0, n - 1)]
	return {"n": n, "max": a[n - 1], "mean_abs": sum / n, "mean_signed": ssum / n, "p50": p.call(0.5),
		"p95": p.call(0.95), "p99": p.call(0.99), "p999": p.call(0.999)}


func _zone_points(zone: String, rng: RandomNumberGenerator) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var peaks: Array = relief.root.mountain_data()
	while pts.size() < N_PTS:
		var p := Vector2.ZERO
		match zone:
			"tudo":
				p = Vector2(rng.randf_range(-511.0, 511.0), rng.randf_range(-511.0, 511.0))
			"jogavel":   # dentro das paredes da borda (±127)
				p = Vector2(rng.randf_range(-126.0, 126.0), rng.randf_range(-126.0, 126.0))
			"morros":    # dentro do raio de algum morro interno
				var m: Vector4 = peaks[rng.randi_range(0, peaks.size() - 1)]
				var ang := rng.randf() * TAU
				var r := sqrt(rng.randf()) * m.z
				p = Vector2(m.x + cos(ang) * r, m.y + sin(ang) * r)
			"serra":     # serra visível (fora das paredes até 275 m)
				p = Vector2(rng.randf_range(-275.0, 275.0), rng.randf_range(-275.0, 275.0))
				if maxf(absf(p.x), absf(p.y)) < 127.0:
					continue
		pts.append(p)
	return pts


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	relief = Relief.new()
	hm = HM.new()
	var err: int = hm.load_file(out + "/heightmap.vhm")
	assert(err == OK)
	R["vhm"] = {"width": hm.width, "depth": hm.depth, "origin": [hm.origin.x, hm.origin.y], "spacing": hm.spacing,
		"min": hm.min_h, "max": hm.max_h, "bytes": FileAccess.get_file_as_bytes(out + "/heightmap.vhm").size()}

	# 1) pontos aleatórios por zona
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261130
	R["vhm_x_formula"] = {}
	for zone in ["tudo", "jogavel", "morros", "serra"]:
		var e := PackedFloat32Array()
		var s := PackedFloat32Array()
		for p in _zone_points(zone, rng):
			var d: float = hm.height_at(p.x, p.y) - relief.formula(p.x, p.y)
			e.append(absf(d))
			s.append(d)
		R.vhm_x_formula[zone] = stats(e, s)
	print("[medida] 1 ok ", Time.get_ticks_msec() - t0)

	# 2) nós da grade (todos, menos a última linha/coluna que repete a borda)
	var worst := 0.0
	var diff_nodes := 0
	for iz in hm.depth - 1:
		for ix in hm.width - 1:
			var x: float = hm.origin.x + ix
			var z: float = hm.origin.y + iz
			var f: float = relief.formula(x, z)
			var v: float = hm.heights[iz * hm.width + ix]
			var d := absf(v - f)
			if d > 0.0:
				diff_nodes += 1
				worst = maxf(worst, d)
	R["grid_nodes"] = {"n": (hm.depth - 1) * (hm.width - 1), "nodes_diff": diff_nodes, "max": worst}
	print("[medida] 2 ok ", Time.get_ticks_msec() - t0)

	# 3) Terrain3D recarregado da pasta gerada
	var terrain := Terrain3D.new()
	terrain.vertex_spacing = 1.0
	root.add_child(terrain)
	await process_frame
	terrain.collision_mode = 0
	terrain.region_size = Terrain3D.SIZE_512
	terrain.data_directory = out + "/terrain_data_512"
	await process_frame
	var t3 := {"regions": terrain.data.get_region_count(), "height_range": [terrain.data.get_height_range().x,
			terrain.data.get_height_range().y]}
	var w3 := 0.0
	var nan3 := 0
	var holes := 0
	var holes_bad := 0
	var hole_h_max := 0.0
	var color_sum := Vector3.ZERO
	for iz in 1024:
		for ix in 1024:
			var pos := Vector3(ix - 512, 0, iz - 512)
			var hv: float = hm.heights[iz * hm.width + ix]
			var h: float = terrain.data.get_height(pos)
			if is_nan(h):
				nan3 += 1
			else:
				w3 = maxf(w3, absf(h - hv))
			if terrain.data.get_control_hole(pos):
				holes += 1
				hole_h_max = maxf(hole_h_max, absf(hv))
				if relief.river_distance(pos.x, pos.z) >= relief.river_half:
					holes_bad += 1
	t3["get_height_x_vhm_all_vertices_max"] = w3
	t3["get_height_nan"] = nan3
	t3["hole_vertices"] = holes
	t3["holes_outside_river_band"] = holes_bad
	t3["max_abs_height_at_holes"] = hole_h_max
	R["terrain3d_reload"] = t3
	terrain.queue_free()
	print("[medida] 3 ok ", Time.get_ticks_msec() - t0)

	# 4) rio: na faixa (d < meia faixa + 0,6) e fora dela
	var band := PackedVector2Array()
	var lo: Vector2 = relief.river_pts[0]
	var hi: Vector2 = relief.river_pts[0]
	for p in relief.river_pts:
		lo = lo.min(p)
		hi = hi.max(p)
	var rr := RandomNumberGenerator.new()
	rr.seed = 99
	var tries := 0
	while band.size() < N_PTS and tries < 10000000:
		tries += 1
		var p := Vector2(rr.randf_range(lo.x - 7.0, hi.x + 7.0), rr.randf_range(lo.y - 7.0, hi.y + 7.0))
		if relief.river_distance(p.x, p.y) < relief.river_half + 0.6:
			band.append(p)
	var e_furo := PackedFloat32Array()
	var s_furo := PackedFloat32Array()
	var e_leito := PackedFloat32Array()
	var s_leito := PackedFloat32Array()
	var leito_min := 0.0
	for p in band:
		var f: float = relief.formula(p.x, p.y)
		var d: float = hm.height_at(p.x, p.y) - f
		e_furo.append(absf(d))
		s_furo.append(d)
		var bed: float = f + minf(0.0, relief.bed_height(relief.river_distance(p.x, p.y))) if f <= 0.02 else f
		e_leito.append(absf(bed - f))
		s_leito.append(bed - f)
		leito_min = minf(leito_min, bed - f)
	# o mesmo só na planície (dentro das paredes, |x|,|z| <= 126): onde o rio é visível e jogável
	var e_pl := PackedFloat32Array()
	var s_pl := PackedFloat32Array()
	for p in band:
		if maxf(absf(p.x), absf(p.y)) <= 126.0:
			var d: float = hm.height_at(p.x, p.y) - relief.formula(p.x, p.y)
			e_pl.append(absf(d))
			s_pl.append(d)
	R["rio"] = {"pontos": band.size(), "meia_faixa": relief.river_half, "agua_y": relief.river_water_y,
		"furo_vhm_x_formula": stats(e_furo, s_furo), "furo_vhm_x_formula_planicie": stats(e_pl, s_pl),
		"leito_alternativa_x_formula": stats(e_leito, s_leito), "leito_min": leito_min}
	print("[medida] 4 ok ", Time.get_ticks_msec() - t0)

	# 5) colisão atual do jogo (física): o chão montado como o jogo monta (headless = só colisão)
	var g: Node3D = relief.root.make_ground(Vector2.ZERO)
	root.add_child(g)
	g.build_terrain()
	for i in 3:
		await physics_frame
	var space := (g as Node3D).get_world_3d().direct_space_state
	var rq := RandomNumberGenerator.new()
	rq.seed = 4242
	var zones := {"jogavel": [], "morros": []}
	for zone in zones:
		var e := PackedFloat32Array()
		var s := PackedFloat32Array()
		var miss := 0
		for p in _zone_points(zone, rq):
			if maxf(absf(p.x), absf(p.y)) > 126.0:
				continue
			var q := PhysicsRayQueryParameters3D.create(Vector3(p.x + 0.0037, 300.0, p.y + 0.0041),
					Vector3(p.x + 0.0037, -50.0, p.y + 0.0041))
			var hit := space.intersect_ray(q)
			if hit.is_empty():
				miss += 1
				continue
			var d: float = hm.height_at(p.x + 0.0037, p.y + 0.0041) - hit.position.y
			e.append(absf(d))
			s.append(d)
		var st := stats(e, s)
		st["sem_acerto"] = miss
		zones[zone] = st
	R["vhm_x_colisao_atual"] = zones
	g.queue_free()
	print("[medida] 5 ok ", Time.get_ticks_msec() - t0)

	# 6) peças assentadas no relevo (follow_ground de topo): y de hoje (fórmula) × .vhm
	var kinds := {}
	var e6 := PackedFloat32Array()
	var s6 := PackedFloat32Array()
	var on_slope := 0
	for n in relief.root.all_pieces():
		if not n.get("follow_ground"):
			continue
		var o: Vector3 = MapData.local_xform(relief.root, n).origin
		var f: float = relief.formula(o.x, o.z)
		var d: float = hm.height_at(o.x, o.z) - f
		e6.append(absf(d))
		s6.append(d)
		if absf(d) > 0.1:
			var lst: Array = R.get("pecas_acima_10cm", [])
			lst.append({"no": str(relief.root.get_path_to(n)), "x": snappedf(o.x, 0.01), "z": snappedf(o.z, 0.01),
				"formula": snappedf(f, 0.001), "vhm": snappedf(hm.height_at(o.x, o.z), 0.001), "dif": snappedf(d, 0.001),
				"inclinacao": snappedf(relief.ground.slope_at(o.x, o.z), 0.01)})
			R["pecas_acima_10cm"] = lst
		if f > 0.05:
			on_slope += 1
		var k: String = n.get_script().resource_path.get_file().get_basename()
		kinds[k] = int(kinds.get(k, 0)) + 1
	var st6 := stats(e6, s6)
	st6["no_relevo_acima_de_5cm"] = on_slope
	st6["por_tipo"] = kinds
	R["pecas_follow_ground"] = st6
	R["ms"] = Time.get_ticks_msec() - t0
	var txt := JSON.stringify(R, "  ", true)
	print(txt)
	if json_path != "":
		var f := FileAccess.open(json_path, FileAccess.WRITE)
		f.store_string(txt)
		f.close()
	relief.free_nodes()
	quit(0)

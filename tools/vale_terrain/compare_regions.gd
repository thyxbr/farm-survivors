extends SceneTree
## Compara duas pastas de regiões do Terrain3D mapa a mapa (altura, controle, cor) e as propriedades.
##   godot --headless --path . -s res://tools/vale_terrain/compare_regions.gd -- --a=res://... --b=res://...


func _initialize() -> void:
	var a := ""
	var b := ""
	for s in OS.get_cmdline_user_args():
		if s.begins_with("--a="):
			a = s.substr(4)
		elif s.begins_with("--b="):
			b = s.substr(4)
	var files := Array(DirAccess.get_files_at(a))
	files.sort()
	var all_ok := true
	for f in files:
		if not f.ends_with(".res"):
			continue
		var ra: Resource = ResourceLoader.load(a + "/" + f, "", ResourceLoader.CACHE_MODE_IGNORE)
		var rb: Resource = ResourceLoader.load(b + "/" + f, "", ResourceLoader.CACHE_MODE_IGNORE)
		var line: String = f
		for prop in ra.get_property_list():
			var nm: String = prop.name
			if not (prop.usage & PROPERTY_USAGE_STORAGE):
				continue
			var va = ra.get(nm)
			var vb = rb.get(nm)
			if va is Image:
				var ia: Image = va
				var ib: Image = vb
				var da := ia.get_data()
				var db := ib.get_data()
				var diff := 0
				if da.size() != db.size():
					diff = -1
				else:
					for i in da.size():
						if da[i] != db[i]:
							diff += 1
				line += " | %s fmt=%d/%d %dx%d bytes_dif=%d" % [nm, ia.get_format(), ib.get_format(), ia.get_width(), ia.get_height(), diff]
				if diff != 0:
					all_ok = false
			elif typeof(va) in [TYPE_OBJECT]:
				continue
			elif va != vb:
				line += " | %s: %s != %s" % [nm, str(va), str(vb)]
				all_ok = false
		print(line)
	print("RESULTADO: ", "IGUAIS" if all_ok else "DIFERENTES")
	quit(0)

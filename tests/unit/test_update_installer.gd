extends RefCounted
## Auto update com vários arquivos (scripts/autoload/update_installer.gd), numa pasta temporária em user://:
## manifesto, arquivos ausentes, corrompidos, hash errado, falha em cada troca, processo morrendo em cada
## ponto da instalação, reparo de arquivos faltando, sobras, e o que o updater antigo (0.134.0) faz com
## o manifesto novo.

const INST := preload("res://scripts/autoload/update_installer.gd")
const ROOT := "user://test_update_installer"
const EXE := "EcosDeValdoria.exe"
const DLL := "libterrain.windows.release.x86_64.dll"

var _case := 0


# ---------------------------------------------------------------- ajudantes

func _sha(b: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(b)
	return ctx.finish().hex_encode()


func _bytes(tag: String, n := 3000) -> PackedByteArray:
	var b := PackedByteArray()
	var t := tag.to_utf8_buffer()
	while b.size() < n:
		b.append_array(t)
	b.resize(n)
	return b


## Pasta nova e vazia para cada caso.
func _dir() -> String:
	_case += 1
	var d := ProjectSettings.globalize_path("%s/c%d" % [ROOT, _case])
	_rm_tree(d)
	DirAccess.make_dir_recursive_absolute(d)
	return d


func _rm_tree(d: String) -> void:
	if not DirAccess.dir_exists_absolute(d):
		return
	for f in DirAccess.get_files_at(d):
		DirAccess.remove_absolute(d.path_join(f))
	for s in DirAccess.get_directories_at(d):
		_rm_tree(d.path_join(s))
	DirAccess.remove_absolute(d)


func _write(path: String, b: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(b)
	f.close()


func _read(path: String) -> PackedByteArray:
	return FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()


func _len(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	var n := f.get_length()
	f.close()
	return n


## Zip com {nome_no_zip: bytes}; devolve o caminho.
func _zip(d: String, entries: Dictionary) -> String:
	var p := d.path_join(INST.ZIP_NAME)
	var z := ZIPPacker.new()
	z.open(p)
	for k in entries:
		z.start_file(k)
		z.write_file(entries[k])
		z.close_file()
	z.close()
	return p


## Manifesto formato 2 como o CI vai gerar (campos do formato 1 + "files").
func _manifest_v2(zip_path: String, files: Dictionary, version := "0.135.0") -> Dictionary:
	var list: Array = []
	for k in files:
		list.append({"name": k, "size": files[k].size(), "sha256": _sha(files[k])})
	return {"version": version, "url": "http://127.0.0.1/x.zip", "sha256": FileAccess.get_sha256(zip_path),
		"size": _len(zip_path), "exe": EXE, "format": 2, "files": list}


func _parsed(raw: Dictionary) -> Dictionary:
	var m := INST.parse_manifest(JSON.parse_string(JSON.stringify(raw)), EXE)
	T.ok(m.ok, "manifesto de teste válido: %s" % m.get("error", ""))
	return m


## Instalação completa (stage + swap) como o Updater faz.
func _install(d: String, zip_path: String, m: Dictionary, only: Array = [], fault := Callable()) -> String:
	var st := INST.stage(d, zip_path, m, only, fault)
	if not st.ok:
		return st.error
	return INST.swap(d, m.version, m.install_exe, st.staged, fault)


## Nada sobrou na pasta além destes nomes.
func _only_files(d: String, names: Array, msg: String) -> void:
	var got := Array(DirAccess.get_files_at(d))
	got.sort()
	var want := names.duplicate()
	want.sort()
	T.eq(got, want, msg)


# ---------------------------------------------------------------- manifesto

func test_manifest_v1_is_exe_only() -> void:
	var m := INST.parse_manifest({"version": "0.134.0", "url": "u", "sha256": "a".repeat(64), "size": 5,
		"exe": EXE}, "Outro.exe")
	T.ok(m.ok, "formato 1 aceito")
	T.eq(m.format, 1, "formato 1")
	T.eq(m.files.size(), 1, "só o exe")
	T.eq(m.files[0].name, EXE, "nome do exe do manifesto (no zip)")
	T.eq(m.files[0].target, "Outro.exe", "instala no exe em uso")
	T.eq(m.install_exe, "Outro.exe", "install_exe é o exe em uso")
	var m2 := INST.parse_manifest({"version": "1", "url": "u", "sha256": "A".repeat(64), "size": 5}, "Jogo.exe")
	T.ok(m2.ok and m2.exe == "Jogo.exe", "sem 'exe' usa o nome do exe em uso")
	T.eq(m2.sha256, "a".repeat(64), "hash em minúsculas")


func test_manifest_v2_valid() -> void:
	var raw := {"version": "0.135.0", "url": "u", "sha256": "b".repeat(64), "size": 9, "exe": EXE, "format": 2,
		"files": [{"name": DLL, "size": 10, "sha256": "c".repeat(64)}, {"name": EXE, "size": 20.0, "sha256": "d".repeat(64)}]}
	var m := INST.parse_manifest(JSON.parse_string(JSON.stringify(raw)), EXE)
	T.ok(m.ok, "formato 2 aceito")
	T.eq(m.format, 2, "formato 2")
	T.eq(m.files.size(), 2, "dois arquivos")
	T.eq(m.files[1]["size"], 20, "tamanho vira inteiro")


func test_manifest_rejects_bad_input() -> void:
	var base := {"version": "1", "url": "u", "sha256": "b".repeat(64), "size": 1, "exe": EXE}
	T.ok(INST.parse_manifest(base, EXE).ok, "controle: a base (formato 1) é aceita")
	T.ok(not INST.parse_manifest(null, EXE).ok, "nulo")
	T.ok(not INST.parse_manifest({"version": "1", "url": "u"}, EXE).ok, "sem sha256 (o updater antigo também recusa)")
	T.ok(not INST.parse_manifest({"version": "1", "sha256": "b".repeat(64)}, EXE).ok, "sem url")
	var bad_sha := base.duplicate()
	bad_sha.sha256 = "xyz"
	T.ok(not INST.parse_manifest(bad_sha, EXE).ok, "hash do zip inválido")
	var bad_exe := base.duplicate()
	bad_exe.exe = "../jogo.exe"
	T.ok(not INST.parse_manifest(bad_exe, EXE).ok, "exe com pasta")
	var cases := {
		"sem o exe": [{"name": DLL, "size": 1, "sha256": "c".repeat(64)}],
		"lista vazia": [],
		"subir pasta": [{"name": EXE, "size": 1, "sha256": "c".repeat(64)}, {"name": "../x.dll", "size": 1, "sha256": "c".repeat(64)}],
		"subpasta": [{"name": EXE, "size": 1, "sha256": "c".repeat(64)}, {"name": "bin/x.dll", "size": 1, "sha256": "c".repeat(64)}],
		"barra invertida": [{"name": EXE, "size": 1, "sha256": "c".repeat(64)}, {"name": "bin\\x.dll", "size": 1, "sha256": "c".repeat(64)}],
		"drive": [{"name": EXE, "size": 1, "sha256": "c".repeat(64)}, {"name": "C:x.dll", "size": 1, "sha256": "c".repeat(64)}],
		"oculto": [{"name": EXE, "size": 1, "sha256": "c".repeat(64)}, {"name": ".x.dll", "size": 1, "sha256": "c".repeat(64)}],
		"extensão": [{"name": EXE, "size": 1, "sha256": "c".repeat(64)}, {"name": "x.bat", "size": 1, "sha256": "c".repeat(64)}],
		"duplicado": [{"name": EXE, "size": 1, "sha256": "c".repeat(64)}, {"name": "ecosdevaldoria.EXE", "size": 1, "sha256": "c".repeat(64)}],
		"tamanho negativo": [{"name": EXE, "size": -1, "sha256": "c".repeat(64)}],
		"tamanho fracionário": [{"name": EXE, "size": 1.5, "sha256": "c".repeat(64)}],
		"tamanho texto": [{"name": EXE, "size": "1", "sha256": "c".repeat(64)}],
		"hash curto": [{"name": EXE, "size": 1, "sha256": "c".repeat(63)}],
		"sem hash": [{"name": EXE, "size": 1}],
	}
	var ok_raw := base.duplicate()
	ok_raw.format = 2
	ok_raw.files = [{"name": EXE, "size": 1, "sha256": "c".repeat(64)}, {"name": DLL, "size": 1, "sha256": "c".repeat(64)}]
	T.ok(INST.parse_manifest(JSON.parse_string(JSON.stringify(ok_raw)), EXE).ok, "controle: lista válida é aceita")
	for k in cases:
		var raw := base.duplicate()
		raw.format = 2
		raw.files = cases[k]
		T.ok(not INST.parse_manifest(JSON.parse_string(JSON.stringify(raw)), EXE).ok, "recusa: %s" % k)


# ---------------------------------------------------------------- instalação

func test_v2_installs_exe_and_new_dll() -> void:
	var d := _dir()
	_write(d.path_join(EXE), _bytes("exe-old"))
	var new_exe := _bytes("exe-new", 4000)
	var dll := _bytes("dll-1", 2000)
	var z := _zip(d, {EXE: new_exe, DLL: dll, "EcosDeValdoria.console.exe": _bytes("console")})
	var m := _parsed(_manifest_v2(z, {EXE: new_exe, DLL: dll}))
	T.eq(_install(d, z, m), "", "instala")
	T.eq(_read(d.path_join(EXE)), new_exe, "exe novo")
	T.eq(_read(d.path_join(DLL)), dll, "DLL nova (não existia: só havia o exe)")
	T.eq(INST.read_journal(d).get("phase"), "done", "diário na fase done")
	var r := INST.recover(d)
	T.eq(r.action, "cleaned", "próxima abertura limpa")
	T.ok(not r.restart, "sem reabrir")
	_only_files(d, [EXE, DLL, INST.ZIP_NAME], "sem .old/.new/diário (o zip o Updater apaga)")


func test_v1_exe_only_still_works() -> void:
	var d := _dir()
	_write(d.path_join(EXE), _bytes("exe-old"))
	var new_exe := _bytes("exe-new", 4000)
	# como o CI de hoje: zip só com o exe; e numa subpasta, que o updater antigo também aceitava
	var z := _zip(d, {"pasta/" + EXE: new_exe})
	var m := _parsed({"version": "0.135.0", "url": "u", "sha256": FileAccess.get_sha256(z), "size": _len(z), "exe": EXE})
	T.eq(_install(d, z, m), "", "instala")
	T.eq(_read(d.path_join(EXE)), new_exe, "exe novo")
	INST.recover(d)
	DirAccess.remove_absolute(z)
	_only_files(d, [EXE], "só o exe, sem DLL e sem sobras")
	T.eq(INST.files_needing_repair(d, m), [], "formato 1 nunca pede reparo")


func test_v1_falls_back_to_any_exe_like_old_updater() -> void:
	var d := _dir()
	_write(d.path_join(EXE), _bytes("exe-old"))
	var new_exe := _bytes("exe-renomeado")
	var z := _zip(d, {"Jogo.console.exe": _bytes("console"), "Jogo.exe": new_exe})
	var m := _parsed({"version": "2", "url": "u", "sha256": FileAccess.get_sha256(z), "size": _len(z), "exe": EXE})
	T.eq(_install(d, z, m), "", "aceita o exe com outro nome no formato 1")
	T.eq(_read(d.path_join(EXE)), new_exe, "pula o .console.exe")


func test_unchanged_dll_is_skipped() -> void:
	var d := _dir()
	var dll := _bytes("dll-1", 2000)
	_write(d.path_join(EXE), _bytes("exe-old"))
	_write(d.path_join(DLL), dll)
	var new_exe := _bytes("exe-new", 4000)
	var z := _zip(d, {EXE: new_exe, DLL: dll})
	var m := _parsed(_manifest_v2(z, {EXE: new_exe, DLL: dll}))
	var st := INST.stage(d, z, m)
	T.ok(st.ok, "prepara")
	T.eq(st.staged.size(), 1, "só o exe mudou")
	T.eq(st.staged[0].name, EXE, "a DLL igual não é preparada")
	T.eq(INST.swap(d, m.version, m.install_exe, st.staged), "", "troca")
	T.ok(not FileAccess.file_exists(d.path_join(DLL) + ".old"), "a DLL nem foi renomeada")


func test_zip_hash_mismatch_changes_nothing() -> void:
	var d := _dir()
	var old_exe := _bytes("exe-old")
	_write(d.path_join(EXE), old_exe)
	var new_exe := _bytes("exe-new")
	var z := _zip(d, {EXE: new_exe})
	var raw := _manifest_v2(z, {EXE: new_exe})
	raw.sha256 = "0".repeat(64)
	var err := _install(d, z, _parsed(raw))
	T.ok(err.contains("corrompido"), "recusa o zip: %s" % err)
	T.eq(_read(d.path_join(EXE)), old_exe, "exe intacto")
	_only_files(d, [EXE, INST.ZIP_NAME], "sem .new nem diário")


func test_missing_file_in_zip_changes_nothing() -> void:
	var d := _dir()
	var old_exe := _bytes("exe-old")
	_write(d.path_join(EXE), old_exe)
	var new_exe := _bytes("exe-new")
	var dll := _bytes("dll-1")
	var z := _zip(d, {EXE: new_exe})   # a DLL do manifesto não veio no zip
	var err := _install(d, z, _parsed(_manifest_v2(z, {EXE: new_exe, DLL: dll})))
	T.ok(err.contains(DLL), "acusa o arquivo ausente: %s" % err)
	T.eq(_read(d.path_join(EXE)), old_exe, "exe intacto")
	_only_files(d, [EXE, INST.ZIP_NAME], "sem .new nem diário")


func test_corrupted_file_changes_nothing() -> void:
	# o zip confere (o hash dele é o do zip publicado), mas um arquivo dentro não bate com o manifesto
	var d := _dir()
	var old_exe := _bytes("exe-old")
	_write(d.path_join(EXE), old_exe)
	var new_exe := _bytes("exe-new")
	var dll := _bytes("dll-1")
	var bad_dll := dll.duplicate()
	bad_dll[10] = bad_dll[10] ^ 0xff
	var z := _zip(d, {EXE: new_exe, DLL: bad_dll})
	var err := _install(d, z, _parsed(_manifest_v2(z, {EXE: new_exe, DLL: dll})))
	T.ok(err.contains("corrompido") and err.contains(DLL), "acusa o arquivo corrompido: %s" % err)
	T.eq(_read(d.path_join(EXE)), old_exe, "exe intacto")
	_only_files(d, [EXE, INST.ZIP_NAME], "o .new do exe já gravado foi apagado")


func test_wrong_size_changes_nothing() -> void:
	var d := _dir()
	var old_exe := _bytes("exe-old")
	_write(d.path_join(EXE), old_exe)
	var new_exe := _bytes("exe-new")
	var z := _zip(d, {EXE: new_exe})
	var raw := _manifest_v2(z, {EXE: new_exe})
	raw.files[0]["size"] = new_exe.size() + 1
	var err := _install(d, z, _parsed(raw))
	T.ok(err.contains("tamanho"), "acusa o tamanho: %s" % err)
	T.eq(_read(d.path_join(EXE)), old_exe, "exe intacto")


func test_not_a_zip_changes_nothing() -> void:
	var d := _dir()
	var old_exe := _bytes("exe-old")
	_write(d.path_join(EXE), old_exe)
	var z := d.path_join(INST.ZIP_NAME)
	_write(z, _bytes("<html>página de erro</html>"))
	var raw := {"version": "2", "url": "u", "sha256": FileAccess.get_sha256(z), "size": _len(z), "exe": EXE}
	var err := _install(d, z, _parsed(raw))
	T.ok(err != "", "recusa o que não é zip: %s" % err)
	T.eq(_read(d.path_join(EXE)), old_exe, "exe intacto")


# ---------------------------------------------------------------- falhas e interrupções

## Pasta com o jogo antigo (exe + DLL antiga, ou só o exe) e um zip com a versão nova.
func _scenario(with_old_dll: bool) -> Dictionary:
	var d := _dir()
	var s := {"dir": d, "old_exe": _bytes("exe-old"), "old_dll": _bytes("dll-old", 2500),
		"new_exe": _bytes("exe-new", 4000), "new_dll": _bytes("dll-new", 2000)}
	_write(d.path_join(EXE), s.old_exe)
	if with_old_dll:
		_write(d.path_join(DLL), s.old_dll)
	s.zip = _zip(d, {EXE: s.new_exe, DLL: s.new_dll})
	s.m = _parsed(_manifest_v2(s.zip, {EXE: s.new_exe, DLL: s.new_dll}))
	s.with_old_dll = with_old_dll
	return s


func _is_old(s: Dictionary) -> bool:
	var dll_ok: bool = _read(s.dir.path_join(DLL)) == s.old_dll if s.with_old_dll \
		else not FileAccess.file_exists(s.dir.path_join(DLL))
	return _read(s.dir.path_join(EXE)) == s.old_exe and dll_ok


func _is_new(s: Dictionary) -> bool:
	return _read(s.dir.path_join(EXE)) == s.new_exe and _read(s.dir.path_join(DLL)) == s.new_dll


## Os pontos onde a instalação pode falhar ou morrer, na ordem.
func _fault_points(with_old_dll: bool) -> Array:
	var s := _scenario(with_old_dll)
	var seen: Array = []
	var rec := func(op: String, file_name: String) -> int:
		seen.append([op, file_name])
		return OK
	T.eq(_install(s.dir, s.zip, s.m, [], rec), "", "instalação de referência")
	return seen


func test_replace_failure_rolls_back_everything() -> void:
	for with_old_dll in [true, false]:
		var points := _fault_points(with_old_dll)
		var renames := points.filter(func(p): return p[0] in ["to_old", "to_target"])
		T.eq(renames.size(), 4 if with_old_dll else 3, "trocas esperadas (DLL antiga: %s)" % with_old_dll)
		for target in renames:
			var s := _scenario(with_old_dll)
			var hit := func(op: String, file_name: String) -> int:
				return ERR_FILE_CANT_WRITE if [op, file_name] == target else OK
			var err := _install(s.dir, s.zip, s.m, [], hit)
			var label := "%s %s (DLL antiga: %s)" % [target[0], target[1], with_old_dll]
			T.ok(err != "" and err != INST.CRASHED, "falha em %s vira erro: %s" % [label, err])
			T.ok(_is_old(s), "falha em %s: o jogo antigo fica inteiro" % label)
			var left := [EXE, INST.ZIP_NAME]
			if with_old_dll:
				left.append(DLL)
			_only_files(s.dir, left, "falha em %s: sem .new/.old/diário" % label)
			T.eq(INST.recover(s.dir).action, "none", "falha em %s: nada a recuperar" % label)


func test_interrupted_install_recovers_at_each_point() -> void:
	for with_old_dll in [true, false]:
		var points := _fault_points(with_old_dll)
		T.ok(points.size() >= 6, "pontos de interrupção: %d" % points.size())
		for i in points.size():
			var s := _scenario(with_old_dll)
			var calls := [0]
			var crash := func(_op: String, _file_name: String) -> int:
				calls[0] += 1
				return INST.CRASH if calls[0] == i + 1 else OK
			var label := "%s %s (DLL antiga: %s)" % [points[i][0], points[i][1], with_old_dll]
			T.eq(_install(s.dir, s.zip, s.m, [], crash), INST.CRASHED, "morre em %s" % label)
			# próxima abertura do jogo: recover() e depois a limpeza, como o Updater faz
			var r := INST.recover(s.dir)
			INST.cleanup_leftovers(s.dir, EXE)
			if INST.read_journal(s.dir).get("phase") == "done":
				INST.recover(s.dir)   # a abertura seguinte limpa os .old
			T.eq(r.error, "", "recupera sem erro em %s" % label)
			var journal_written: bool = points[i][0] != "stage_write" and points[i][0] != "journal"
			if journal_written:
				T.ok(_is_new(s), "morreu em %s: termina a troca (versão nova inteira)" % label)
			else:
				T.ok(_is_old(s), "morreu em %s (antes da troca): o jogo antigo fica inteiro" % label)
				T.eq(r.action, "none", "morreu em %s: nada a terminar" % label)
			var left := [EXE]   # o zip baixado também some na abertura
			if with_old_dll or journal_written:
				left.append(DLL)
			_only_files(s.dir, left, "morreu em %s: sem sobras depois de abrir de novo" % label)


func test_recover_rolls_back_when_staged_files_vanished() -> void:
	var s := _scenario(true)
	var crash := func(op: String, file_name: String) -> int:
		return INST.CRASH if op == "to_old" and file_name == EXE else OK
	T.eq(_install(s.dir, s.zip, s.m, [], crash), INST.CRASHED, "morre no meio (DLL já trocada)")
	DirAccess.remove_absolute(s.dir.path_join(EXE) + ".new")   # o .new do exe sumiu (antivírus, disco)
	var r := INST.recover(s.dir)
	T.eq(r.action, "rolled_back", "desfaz")
	T.ok(r.restart, "pede para reabrir (a DLL em uso mudou)")
	T.ok(_is_old(s), "volta a versão antiga inteira")
	_only_files(s.dir, [EXE, DLL, INST.ZIP_NAME], "sem sobras")


func test_journal_with_bad_names_is_ignored() -> void:
	var d := _dir()
	var outside := ProjectSettings.globalize_path(ROOT).path_join("fora.dll")
	_write(outside, _bytes("não mexer"))
	_write(d.path_join("fora.dll.old"), _bytes("x"))
	var f := FileAccess.open(d.path_join(INST.JOURNAL), FileAccess.WRITE)
	f.store_string(JSON.stringify({"phase": "swap", "files": [{"name": "../fora.dll", "size": 1, "sha256": "a".repeat(64)}]}))
	f.close()
	var r := INST.recover(d)
	T.eq(r.action, "blocked", "diário com nome inválido não é seguido (bloqueado)")
	T.ok(not r.restart, "e não reabre o jogo")
	T.eq(_read(outside), _bytes("não mexer"), "nome com .. no diário não mexe fora da pasta")
	T.ok(FileAccess.file_exists(d.path_join(INST.JOURNAL)), "o diário fica (nada é declarado pronto)")
	T.ok(INST.pending(d), "continua pendente")
	DirAccess.remove_absolute(outside)


func test_cleanup_leftovers_only_touches_update_files() -> void:
	var d := _dir()
	for n in [EXE, EXE + ".old", EXE + ".new", DLL + ".new", DLL + ".old", INST.ZIP_NAME, "save.json",
			"notas.txt.old", "override.cfg"]:
		_write(d.path_join(n), _bytes(n, 10))
	INST.cleanup_leftovers(d, EXE)
	_only_files(d, [EXE, "save.json", "notas.txt.old", "override.cfg"], "só as sobras do update somem")


# ---------------------------------------------------------------- reparo (o updater antigo só trouxe o exe)

func test_repair_detects_missing_or_corrupted_dll() -> void:
	var d := _dir()
	var exe := _bytes("exe-new", 4000)
	var dll := _bytes("dll-1", 2000)
	_write(d.path_join(EXE), _bytes("o exe em uso nunca é conferido"))
	var z := _zip(d, {EXE: exe, DLL: dll})
	var m := _parsed(_manifest_v2(z, {EXE: exe, DLL: dll}))
	T.eq(INST.files_needing_repair(d, m), [DLL], "DLL ausente")
	var bad := dll.duplicate()
	bad[0] = bad[0] ^ 1
	_write(d.path_join(DLL), bad)
	T.eq(INST.files_needing_repair(d, m), [DLL], "DLL corrompida (mesmo tamanho)")
	_write(d.path_join(DLL), dll)
	T.eq(INST.files_needing_repair(d, m), [], "DLL certa: nada a reparar")


func test_repair_installs_only_missing_files() -> void:
	var d := _dir()
	var running := _bytes("exe que está rodando")
	_write(d.path_join(EXE), running)
	var exe := _bytes("exe-new", 4000)
	var dll := _bytes("dll-1", 2000)
	var z := _zip(d, {EXE: exe, DLL: dll})
	var m := _parsed(_manifest_v2(z, {EXE: exe, DLL: dll}))
	var only := INST.files_needing_repair(d, m)
	T.eq(_install(d, z, m, only), "", "repara")
	T.eq(_read(d.path_join(DLL)), dll, "DLL instalada")
	T.eq(_read(d.path_join(EXE)), running, "o exe não é trocado no reparo")
	T.eq(INST.files_needing_repair(d, m), [], "depois do reparo, nada falta")


# ---------------------------------------------------------------- o updater antigo (0.134.0) e o manifesto novo

## Cópias literais do que o updater.gd da 0.134.0 (commit 50d3213) faz: validação do manifesto e _find_exe.
func _old_accepts(data) -> bool:
	return data is Dictionary and data.has("version") and data.has("url") and data.has("sha256")


func _old_find_exe(files: PackedStringArray, exe_name: String) -> String:
	for p in files:
		if p.get_file().to_lower() == exe_name.to_lower():
			return p
	for p in files:
		if p.to_lower().ends_with(".exe") and not p.to_lower().ends_with(".console.exe"):
			return p
	return ""


func test_old_updater_reads_v2_manifest_and_zip() -> void:
	var d := _dir()
	var exe := _bytes("exe-new", 4000)
	var dll := _bytes("dll-1", 2000)
	# a DLL antes do exe no zip, para garantir que a busca do updater antigo não pega a DLL
	var z := _zip(d, {DLL: dll, "EcosDeValdoria.console.exe": _bytes("console"), EXE: exe})
	var raw := _manifest_v2(z, {EXE: exe, DLL: dll})
	var data = JSON.parse_string(JSON.stringify(raw))
	T.ok(_old_accepts(data), "o updater antigo aceita o manifesto formato 2")
	T.eq(str(data.sha256).to_lower(), FileAccess.get_sha256(z).to_lower(), "o hash de cima continua sendo o do zip")
	var zr := ZIPReader.new()
	zr.open(z)
	var inner := _old_find_exe(zr.get_files(), str(data.get("exe", "x.exe")))
	T.eq(inner, EXE, "o updater antigo acha o exe, não a DLL nem o .console.exe")
	T.eq(zr.read_file(inner), exe, "e extrai o exe certo")
	zr.close()
	# depois disso o exe novo abre sem a DLL: o reparo dele pede só a DLL
	_write(d.path_join(EXE), exe)
	T.eq(INST.files_needing_repair(d, _parsed(raw)), [DLL], "o exe novo detecta a DLL que o antigo não trouxe")


# ---------------------------------------------------------------- I1: exe renomeado pelo jogador

func test_renamed_exe_v1_installs_over_running_exe() -> void:
	var d := _dir()
	_write(d.path_join("Ecos.exe"), _bytes("exe-old"))
	var new_exe := _bytes("exe-new", 4000)
	var z := _zip(d, {EXE: new_exe})
	var raw := {"version": "0.135.0", "url": "u", "sha256": FileAccess.get_sha256(z), "size": _len(z), "exe": EXE}
	var m := INST.parse_manifest(raw, "Ecos.exe")
	T.ok(m.ok, "aceita com o exe renomeado")
	T.eq(_install(d, z, m), "", "instala")
	T.eq(_read(d.path_join("Ecos.exe")), new_exe, "o exe em uso (Ecos.exe) virou o novo")
	T.ok(not FileAccess.file_exists(d.path_join(EXE)), "não cria um EcosDeValdoria.exe ao lado")
	INST.recover(d)
	DirAccess.remove_absolute(z)
	_only_files(d, ["Ecos.exe"], "sem sobras")


func test_renamed_exe_v2_installs_and_does_not_loop() -> void:
	var d := _dir()
	_write(d.path_join("Ecos.exe"), _bytes("exe-old"))
	var new_exe := _bytes("exe-new", 4000)
	var dll := _bytes("dll-1", 2000)
	var z := _zip(d, {EXE: new_exe, DLL: dll})
	var m := INST.parse_manifest(JSON.parse_string(JSON.stringify(_manifest_v2(z, {EXE: new_exe, DLL: dll}))), "Ecos.exe")
	T.ok(m.ok, "aceita com o exe renomeado")
	T.eq(_install(d, z, m), "", "instala")
	T.eq(_read(d.path_join("Ecos.exe")), new_exe, "Ecos.exe virou o novo")
	T.eq(_read(d.path_join(DLL)), dll, "DLL instalada")
	T.ok(not FileAccess.file_exists(d.path_join(EXE)), "não cria um EcosDeValdoria.exe ao lado")
	INST.recover(d)
	# o jogo reaberto (Ecos.exe) confere de novo: nada a reparar e nada a trocar
	T.eq(INST.files_needing_repair(d, m), [], "sem reparo depois")
	var again := INST.stage(d, z, m)
	T.ok(again.ok and again.staged.is_empty(), "segunda instalação não teria o que trocar (sem loop)")


func test_manifest_rejects_target_collision_and_bad_running_name() -> void:
	var raw := {"version": "1", "url": "u", "sha256": "b".repeat(64), "size": 1, "exe": EXE, "format": 2, "files": [
		{"name": EXE, "size": 1, "sha256": "c".repeat(64)}, {"name": "Ecos.exe", "size": 1, "sha256": "d".repeat(64)}]}
	T.ok(not INST.parse_manifest(raw, "Ecos.exe").ok, "outro arquivo do manifesto cairia em cima do exe renomeado")
	T.ok(not INST.parse_manifest(raw, EXE).ok, "um segundo .exe na lista é recusado mesmo sem colisão")
	var v1 := {"version": "1", "url": "u", "sha256": "b".repeat(64), "size": 1, "exe": EXE}
	T.ok(not INST.parse_manifest(v1, "Ecos..exe").ok, "nome do exe em uso inválido: não atualiza sozinho")
	T.ok(not INST.parse_manifest(v1, "Ecos.com").ok, "exe em uso sem .exe")


# ---------------------------------------------------------------- I2: rollback que falha

## Falha na troca do exe e, depois, na devolução do exe antigo (todas as tentativas).
func _fail_exe_and_restore(extra: Array) -> Callable:
	return func(op: String, file_name: String) -> int:
		if file_name == EXE and (op in ["to_target", "restore_old"] or op in extra):
			return ERR_FILE_CANT_WRITE
		return OK


func test_restore_failure_finishes_forward() -> void:
	var s := _scenario(true)
	var err := _install(s.dir, s.zip, s.m, [], _fail_exe_and_restore([]))
	T.eq(err, "", "o desfazer falhou, mas terminar para a frente deu certo")
	T.ok(_is_new(s), "versão nova inteira")
	T.eq(INST.read_journal(s.dir).get("phase"), "done", "diário em done")
	INST.recover(s.dir)
	INST.cleanup_leftovers(s.dir, EXE)
	_only_files(s.dir, [EXE, DLL], "sem sobras")


func test_restore_failure_keeps_journal_and_recovers_later() -> void:
	var s := _scenario(true)
	var err := _install(s.dir, s.zip, s.m, [], _fail_exe_and_restore(["fwd_to_target"]))
	T.ok(err.ends_with(INST.INCOMPLETE), "avisa que ficou incompleta: %s" % err)
	T.eq(INST.read_journal(s.dir).get("phase"), "swap", "o diário continua na fase swap")
	T.ok(INST.pending(s.dir), "pendente")
	T.ok(FileAccess.file_exists(s.dir.path_join(EXE) + ".new"), "o exe novo conferido continua (.new)")
	T.ok(FileAccess.file_exists(s.dir.path_join(DLL) + ".old"), "a DLL antiga continua (.old)")
	T.eq(_read(s.dir.path_join(EXE)), s.old_exe, "o exe antigo voltou ao lugar (o jogo abre)")
	# próxima abertura, sem falhas: termina a troca
	var r := INST.recover(s.dir)
	T.eq(r.action, "rolled_forward", "termina para a frente")
	T.ok(r.restart, "pede para reabrir")
	T.ok(_is_new(s), "versão nova inteira")
	INST.recover(s.dir)
	INST.cleanup_leftovers(s.dir, EXE)
	_only_files(s.dir, [EXE, DLL], "sem sobras")


func test_restore_failure_without_exe_still_recoverable() -> void:
	# pior caso: nem o exe antigo voltou; o diário, o .old e o .new ficam para a recuperação
	var s := _scenario(true)
	var err := _install(s.dir, s.zip, s.m, [], _fail_exe_and_restore(["fwd_to_target", "fwd_restore"]))
	T.ok(err.ends_with(INST.INCOMPLETE), "incompleta: %s" % err)
	T.ok(not FileAccess.file_exists(s.dir.path_join(EXE)), "(cenário) ficou sem exe no lugar")
	T.ok(FileAccess.file_exists(s.dir.path_join(EXE) + ".old") and FileAccess.file_exists(s.dir.path_join(EXE) + ".new"),
		".old e .new do exe preservados")
	T.ok(INST.pending(s.dir), "diário preservado")
	INST.cleanup_leftovers(s.dir, EXE)
	T.ok(FileAccess.file_exists(s.dir.path_join(EXE) + ".new"), "a limpeza não apaga nada com diário pendente")
	var r := INST.recover(s.dir)
	T.eq(r.action, "rolled_forward", "a recuperação termina")
	T.ok(_is_new(s), "versão nova inteira")


func test_recover_failure_is_incomplete_not_done() -> void:
	var s := _scenario(true)
	var crash := func(op: String, file_name: String) -> int:
		return INST.CRASH if op == "to_old" and file_name == EXE else OK
	T.eq(_install(s.dir, s.zip, s.m, [], crash), INST.CRASHED, "morre no meio")
	var block := func(op: String, file_name: String) -> int:
		return ERR_FILE_CANT_WRITE if op == "fwd_to_old" else OK
	var r := INST.recover(s.dir, block)
	T.eq(r.action, "incomplete", "não declara pronto")
	T.ok(not r.restart, "não reabre (evita loop)")
	T.ok(INST.pending(s.dir), "diário continua")
	T.eq(INST.recover(s.dir).action, "rolled_forward", "na abertura seguinte termina")
	T.ok(_is_new(s), "versão nova inteira")


func test_real_locked_files_during_swap() -> void:
	# arquivos bloqueados de verdade: um arquivo aberto pelo Godot no Windows não pode ser renomeado
	if OS.get_name() != "Windows":
		T.ok(true, "só no Windows (no Linux um arquivo aberto pode ser renomeado)")
		return
	var s := _scenario(true)
	var handles: Array = []
	var lock_now := func(op: String, file_name: String) -> int:
		if op == "to_target" and file_name == EXE:
			# o exe antigo acabou de virar .old: bloqueia o .new (a troca) e o .old (a devolução)
			handles.append(FileAccess.open(s.dir.path_join(EXE) + ".new", FileAccess.READ))
			handles.append(FileAccess.open(s.dir.path_join(EXE) + ".old", FileAccess.READ))
		return OK
	var err := _install(s.dir, s.zip, s.m, [], lock_now)
	T.ok(err.ends_with(INST.INCOMPLETE), "troca e devolução falharam de verdade: %s" % err)
	T.ok(INST.pending(s.dir), "diário preservado")
	for h in handles:
		h.close()
	var r := INST.recover(s.dir)
	T.eq(r.action, "rolled_forward", "solto o bloqueio, a recuperação termina")
	T.ok(_is_new(s), "versão nova inteira")


# ---------------------------------------------------------------- I3: trava exclusiva

func test_lock_acquire_release() -> void:
	var d := _dir()
	var a := INST.acquire_lock(d)
	T.ok(a.ok, "pega a trava")
	T.ok(INST.holds_lock(d, a.token), "é dela")
	T.ok(not INST.holds_lock(d, "outro"), "não é de outro token")
	INST.release_lock(d, a)
	T.ok(not DirAccess.dir_exists_absolute(d.path_join(INST.LOCK_DIR)), "soltar apaga a pasta da trava")
	var b := INST.acquire_lock(d)
	T.ok(b.ok, "depois de soltar, outro pega")
	INST.release_lock(d, b)


func test_lock_second_instance_refused() -> void:
	if OS.get_name() != "Windows":
		T.ok(true, "só no Windows (a trava depende do arquivo aberto bloquear a pasta)")
		return
	var d := _dir()
	var a := INST.acquire_lock(d)
	T.ok(a.ok, "primeira pega")
	var b := INST.acquire_lock(d)
	T.ok(not b.ok, "segunda é recusada enquanto a primeira está viva")
	T.ok(str(b.get("error", "")).contains("Outra cópia"), "mensagem: %s" % b.get("error", ""))
	T.ok(INST.holds_lock(d, a.token), "a recusa não mexe na trava da primeira")
	INST.release_lock(d, a)


func test_lock_dead_owner_is_broken() -> void:
	var d := _dir()
	var a := INST.acquire_lock(d)
	T.ok(a.ok, "primeira pega")
	a.handle.close()   # o processo "morreu": o sistema fecha o arquivo, a pasta da trava fica
	T.ok(DirAccess.dir_exists_absolute(d.path_join(INST.LOCK_DIR)), "(cenário) a trava ficou para trás")
	var b := INST.acquire_lock(d)
	T.ok(b.ok, "trava de processo morto é quebrada")
	T.ok(INST.holds_lock(d, b.token) and not INST.holds_lock(d, a.token), "agora é da segunda")
	INST.release_lock(d, a)   # a primeira "voltando" não solta a trava da segunda
	T.ok(INST.holds_lock(d, b.token), "soltar com o token antigo não mexe na trava nova")
	INST.release_lock(d, b)
	# trava corrompida (sem dono) também é quebrada
	DirAccess.make_dir_recursive_absolute(d.path_join(INST.LOCK_DIR))
	var c := INST.acquire_lock(d)
	T.ok(c.ok, "trava sem dono é quebrada")
	INST.release_lock(d, c)
	INST.cleanup_leftovers(d, EXE)
	_only_files(d, [], "sem arquivos de trava")
	T.eq(Array(DirAccess.get_directories_at(d)), [], "sem pastas de trava")


# ---------------------------------------------------------------- P1: recuperação para trás não destrói cópia válida

## {nome: sha256} de todos os arquivos da pasta (para provar que nada mudou).
func _snapshot(d: String) -> Dictionary:
	var out := {}
	for f in DirAccess.get_files_at(d):
		out[f] = FileAccess.get_sha256(d.path_join(f))
	return out


## Estado do P1: a DLL já foi trocada e o exe não (o processo morreu); depois a DLL nova sumiu por
## completo (antivírus) e há um EcosDeValdoria.exe.old de uma atualização ainda mais antiga (sobra).
func _p1_scenario() -> Dictionary:
	var s := _scenario(true)
	var crash := func(op: String, file_name: String) -> int:
		return INST.CRASH if op == "to_old" and file_name == EXE else OK
	T.eq(_install(s.dir, s.zip, s.m, [], crash), INST.CRASHED, "(cenário) morre com a DLL trocada e o exe não")
	DirAccess.remove_absolute(s.dir.path_join(DLL))   # a DLL nova sumiu (alvo e .new)
	s.stray = _bytes("exe de uma versão mais antiga")
	_write(s.dir.path_join(EXE) + ".old", s.stray)
	T.eq(_read(s.dir.path_join(EXE) + ".new"), s.new_exe, "(cenário) o .new do exe é a cópia nova válida")
	return s


func test_p1_backward_keeps_old_exe_and_stray_old() -> void:
	var s := _p1_scenario()
	var r := INST.recover(s.dir)
	T.eq(r.action, "rolled_back", "volta a versão antiga (a DLL nova não existe em lugar nenhum)")
	T.eq(_read(s.dir.path_join(EXE)), s.old_exe, "o exe antigo NÃO foi movido (antes: ia para .new, apagando o .new válido)")
	T.eq(_read(s.dir.path_join(DLL)), s.old_dll, "a DLL antiga voltou")
	T.eq(_read(s.dir.path_join(EXE) + ".old"), s.stray, "a sobra .old (de outra atualização) não foi tocada")


func test_p1_real_locked_old_preserves_valid_new() -> void:
	if OS.get_name() != "Windows":
		T.ok(true, "só no Windows (bloqueio real de arquivo)")
		return
	var s := _p1_scenario()
	# bloqueio real: o .old do exe (sobra) e o .old da DLL abertos, como por outra cópia do jogo
	var h1 := FileAccess.open(s.dir.path_join(EXE) + ".old", FileAccess.READ)
	var h2 := FileAccess.open(s.dir.path_join(DLL) + ".old", FileAccess.READ)
	var r := INST.recover(s.dir)
	T.eq(r.action, "incomplete", "a devolução da DLL antiga falhou de verdade: incompleta")
	T.ok(not r.restart, "não reabre")
	T.eq(_read(s.dir.path_join(EXE) + ".new"), s.new_exe, "o .new válido do exe continua intacto")
	T.eq(_read(s.dir.path_join(EXE)), s.old_exe, "o exe antigo continua no lugar (o jogo abre)")
	T.eq(_read(s.dir.path_join(EXE) + ".old"), s.stray, "a sobra presa continua")
	T.ok(INST.pending(s.dir), "o diário continua")
	h1.close()
	h2.close()
	var r2 := INST.recover(s.dir)
	T.eq(r2.action, "rolled_back", "solto o bloqueio, a recuperação termina")
	T.ok(_is_old(s), "versão antiga inteira e conferida")


func test_p1_simulated_restore_failure_preserves_everything() -> void:
	var s := _p1_scenario()
	var fail := func(op: String, _file_name: String) -> int:
		return ERR_FILE_CANT_WRITE if op == "back_restore" else OK
	var before := _snapshot(s.dir)
	var r := INST.recover(s.dir, fail)
	T.eq(r.action, "incomplete", "(simulado) devolução falhou: incompleta")
	T.eq(_snapshot(s.dir), before, "nada mudou na pasta (nenhum arquivo apagado ou movido)")
	T.eq(INST.recover(s.dir).action, "rolled_back", "a próxima abertura termina")


func test_p1_new_target_with_existing_new_is_blocked_untouched() -> void:
	# o alvo já é a versão nova e existe também um .new válido: mover o alvo apagaria o .new -> bloqueia
	var s := _scenario(true)
	var crash := func(op: String, _file_name: String) -> int:
		return INST.CRASH if op == "done" else OK
	T.eq(_install(s.dir, s.zip, s.m, [], crash), INST.CRASHED, "(cenário) morre depois das trocas")
	DirAccess.remove_absolute(s.dir.path_join(DLL))   # a DLL nova sumiu
	_write(s.dir.path_join(EXE) + ".new", s.new_exe)   # cópia nova duplicada
	var before := _snapshot(s.dir)
	var r := INST.recover(s.dir)
	T.eq(r.action, "blocked", "bloqueado em vez de sobrescrever o .new")
	T.eq(_snapshot(s.dir), before, "nada mudou na pasta")


func test_backward_never_leaves_mixed_versions() -> void:
	# o exe não tem cópia antiga comprovada: nada é voltado (nem a DLL, que poderia)
	var s := _p1_scenario()
	DirAccess.remove_absolute(s.dir.path_join(EXE))   # o exe antigo some
	var before := _snapshot(s.dir)
	var r := INST.recover(s.dir)
	T.eq(r.action, "blocked", "bloqueado: o exe não tem cópia antiga comprovada (o .old é sobra de outra versão)")
	T.eq(_snapshot(s.dir), before, "nada mudou: a DLL antiga NÃO foi devolvida sozinha (sem versões misturadas)")


# ---------------------------------------------------------------- P2: diário inválido, corrompido ou irrecuperável

func _journal_case(content: PackedByteArray) -> Dictionary:
	var s := _p1_scenario()
	_write(s.dir.path_join(INST.JOURNAL), content)
	s.before = _snapshot(s.dir)
	return s


func test_p2_corrupted_and_invalid_journals_block_without_touching() -> void:
	var good := INST.read_journal(_p1_scenario().dir)
	T.eq(good.get("phase"), "swap", "(referência) diário válido")
	var bad_old: Dictionary = good.duplicate(true)
	bad_old.files[0].erase("old_sha256")
	var dup: Dictionary = good.duplicate(true)
	dup.files.append(dup.files[0])
	var cases := {
		"lixo binário": PackedByteArray([0, 255, 13, 7, 0, 0, 1]),
		"JSON cortado": JSON.stringify(good).substr(0, 40).to_utf8_buffer(),
		"vazio": PackedByteArray(),
		"fase desconhecida": JSON.stringify({"phase": "xyz", "files": good.files}).to_utf8_buffer(),
		"sem hash antigo": JSON.stringify(bad_old).to_utf8_buffer(),
		"arquivo duplicado": JSON.stringify(dup).to_utf8_buffer(),
		"lista vazia": JSON.stringify({"phase": "swap", "files": []}).to_utf8_buffer(),
	}
	for k in cases:
		var s := _journal_case(cases[k])
		for i in 3:   # idempotente: várias aberturas não mudam nada
			var r := INST.recover(s.dir)
			T.eq(r.action, "blocked", "%s: bloqueado (rodada %d)" % [k, i])
			T.ok(not r.restart and r.error != "", "%s: sem reabrir, com motivo" % k)
		T.ok(INST.pending(s.dir), "%s: continua pendente (não é ignorado)" % k)
		INST.cleanup_leftovers(s.dir, EXE)
		var after := _snapshot(s.dir)
		after.erase(INST.ZIP_NAME)
		var want: Dictionary = s.before.duplicate()
		want.erase(INST.ZIP_NAME)
		T.eq(after, want, "%s: diário, .new e .old preservados byte a byte" % k)


func test_p2_missing_files_are_blocked_not_destroyed() -> void:
	# a DLL sumiu de todo (alvo, .new e .old): nenhuma versão pode ser comprovada
	var s := _p1_scenario()
	DirAccess.remove_absolute(s.dir.path_join(DLL) + ".old")
	var before := _snapshot(s.dir)
	var r := INST.recover(s.dir)
	T.eq(r.action, "blocked", "irrecuperável: bloqueado")
	T.ok(r.error.contains(DLL), "o motivo cita o arquivo: %s" % r.error)
	T.eq(_snapshot(s.dir), before, "nada mudou (o .new válido do exe continua)")
	# conteúdo desconhecido no alvo também bloqueia
	var s2 := _p1_scenario()
	_write(s2.dir.path_join(EXE), _bytes("exe que não é de nenhuma versão"))
	var r2 := INST.recover(s2.dir)
	T.eq(r2.action, "blocked", "alvo com conteúdo desconhecido: bloqueado")


func test_p2_quarantine_preserves_evidence_and_unblocks() -> void:
	var s := _journal_case("{lixo".to_utf8_buffer())
	var j_bytes := _read(s.dir.path_join(INST.JOURNAL))
	var q := INST.quarantine_journal(s.dir)
	T.ok(q != "" and FileAccess.file_exists(q), "diário vai para a quarentena: %s" % q)
	T.eq(_read(q), j_bytes, "a quarentena guarda o diário original byte a byte")
	T.ok(not INST.pending(s.dir), "sem diário pendente: o auto update é liberado")
	T.eq(INST.recover(s.dir).action, "none", "nada a recuperar")
	INST.cleanup_leftovers(s.dir, EXE)
	T.ok(FileAccess.file_exists(s.dir.path_join(EXE) + ".new") and FileAccess.file_exists(s.dir.path_join(DLL) + ".old"),
		"com quarentena, a limpeza não apaga .new/.old")
	# uma segunda quarentena não sobrescreve a primeira
	_write(s.dir.path_join(INST.JOURNAL), "{outro".to_utf8_buffer())
	var q2 := INST.quarantine_journal(s.dir)
	T.ok(q2 != "" and q2 != q and _read(q) == j_bytes, "segunda quarentena em outro nome, a primeira intacta")


func test_p2_journal_done_but_file_missing_is_not_cleaned() -> void:
	# diário "done", mas a DLL nova sumiu depois: não apaga as cópias como se estivesse tudo certo
	var s := _scenario(true)
	T.eq(_install(s.dir, s.zip, s.m), "", "instala")
	T.eq(INST.read_journal(s.dir).get("phase"), "done", "(cenário) diário done")
	DirAccess.remove_absolute(s.dir.path_join(DLL))
	var r := INST.recover(s.dir)
	T.ok(r.action != "cleaned", "não limpa como se estivesse completo: %s" % r.action)
	T.eq(r.action, "rolled_back", "volta para a versão antiga comprovada (DLL e exe antigos nos .old)")
	T.ok(_is_old(s), "versão antiga inteira")


# ---------------------------------------------------------------- Etapa 2B: allowlist, formato, limites, zip, diagnóstico

func _v2(files: Array, extra := {}) -> Dictionary:
	var raw := {"version": "0.135.0", "url": "u", "sha256": "b".repeat(64), "size": 1, "exe": EXE, "format": 2,
		"files": files}
	raw.merge(extra, true)
	return INST.parse_manifest(JSON.parse_string(JSON.stringify(raw)), EXE)


func _f(n: String, size := 1) -> Dictionary:
	return {"name": n, "size": size, "sha256": "c".repeat(64)}


func test_2b_constants_cover_real_artifacts() -> void:
	T.eq(INST.MAX_FILES, 1 + INST.ALLOWED_LIBS.size(), "MAX_FILES = exe + allowlist")
	T.ok(INST.ALLOWED_LIBS.has(DLL), "a DLL do Terrain3D está na allowlist")
	for k in INST.ALLOWED_LIBS:
		T.eq(k, k.to_lower(), "chave da allowlist em minúsculas: %s" % k)
		T.ok(INST.valid_name(k), "nome da allowlist é válido: %s" % k)
	# tamanhos medidos em 01/12/2026 (ver o comentário dos limites em update_installer.gd)
	T.ok(3_878_912 <= INST.max_size_for(DLL), "DLL real (3.878.912 B) cabe no limite")
	T.ok(482_631_672 <= INST.EXE_MAX, "exe com Terrain3D (482.631.672 B) cabe no limite")
	T.ok(367_319_530 <= INST.zip_max(), "zip da 0.134.0 (367.319.530 B) cabe no limite")
	T.ok(INST.EXE_MAX <= 1024 * INST.MIB, "o limite do exe fica abaixo de 1 GiB (pico de memória do stage)")


func test_2b_allowlist_only() -> void:
	T.ok(_v2([_f(EXE), _f(DLL)]).ok, "controle: exe + DLL da allowlist")
	T.ok(_v2([_f(EXE), _f(DLL.to_upper())]).ok, "a allowlist não diferencia maiúsculas (Windows)")
	for n in ["version.dll", "dbghelp.dll", "winmm.dll", "libterrain.windows.debug.x86_64.dll",
			"libterrain.windows.release.arm64.dll", "libgdsqlite.windows.template_release.x86_64.dll",
			DLL + ".", DLL + " ", "x" + DLL, "nul.dll", "readme.txt"]:
		T.ok(not _v2([_f(EXE), _f(n)]).ok, "recusa biblioteca fora da allowlist: '%s'" % n)
	for n in ["CON.exe", "nul.exe", "Lpt1.exe", "com9.tar.exe", ".exe", "Jogo.exe.", "Jo\u007fgo.exe"]:
		T.ok(not INST.valid_name(n), "nome reservado/estranho recusado: '%s'" % n)
	T.ok(INST.valid_name("Ecos.exe") and INST.valid_name("console.exe"), "exe com nome comum continua válido")
	# a limpeza não apaga sobras de DLLs que não são do jogo
	var d := _dir()
	for n in ["version.dll.old", "version.dll.new", DLL + ".old", "save.json"]:
		_write(d.path_join(n), _bytes(n, 10))
	INST.cleanup_leftovers(d, EXE)
	_only_files(d, ["version.dll.old", "version.dll.new", "save.json"], "só a sobra da DLL da allowlist sai")
	# diário que cita uma DLL fora da allowlist: bloqueado, nada mexido
	var d2 := _dir()
	_write(d2.path_join("version.dll"), _bytes("sistema"))
	var fj := FileAccess.open(d2.path_join(INST.JOURNAL), FileAccess.WRITE)
	fj.store_string(JSON.stringify({"phase": "swap", "files": [{"name": "version.dll", "size": 7, "had": false,
		"sha256": "a".repeat(64)}]}))
	fj.close()
	T.eq(INST.recover(d2).action, "blocked", "diário com DLL fora da allowlist fica bloqueado")
	T.eq(_read(d2.path_join("version.dll")), _bytes("sistema"), "e não mexe na DLL")


func test_2b_format_rules() -> void:
	var v1 := {"version": "1", "url": "u", "sha256": "b".repeat(64), "size": 1, "exe": EXE}
	var files := [_f(EXE)]
	var cases := {
		"formato 1 explícito, sem files": [{"format": 1}, true],
		"formato 2.0 (float do JSON) com files": [{"format": 2.0, "files": files}, true],
		"files sem format": [{"files": files}, false],
		"format 1 com files": [{"format": 1, "files": files}, false],
		"format 2 sem files": [{"format": 2}, false],
		"format 0": [{"format": 0}, false],
		"format negativo": [{"format": -2, "files": files}, false],
		"format texto": [{"format": "2", "files": files}, false],
		"format fracionário": [{"format": 2.5, "files": files}, false],
		"format nulo": [{"format": null}, false],
		"format lista": [{"format": [2], "files": files}, false],
	}
	for k in cases:
		var raw := v1.duplicate()
		raw.merge(cases[k][0], true)
		var m := INST.parse_manifest(JSON.parse_string(JSON.stringify(raw)), EXE)
		T.eq(m.ok, cases[k][1], "%s: %s" % [k, m.get("error", "aceito")])
	var raw3 := v1.duplicate()
	raw3.merge({"format": 3, "files": files}, true)
	var m3 := INST.parse_manifest(raw3, EXE)
	T.ok(not m3.ok and m3.get("manual", false), "formato mais novo: recusado e manda baixar à mão")
	T.eq(m3.get("version", ""), "1", "e informa a versão, para o painel mostrar a versão nova")
	for bad in [{"version": "1.2.x"}, {"version": ""}, {"version": 135}, {"version": "1.-2"}, {"url": ""},
			{"url": 5}, {"exe": "Jogo.bat"}]:
		var raw := v1.duplicate()
		raw.merge(bad, true)
		T.ok(not INST.parse_manifest(raw, EXE).ok, "recusa %s" % JSON.stringify(bad))


func test_2b_size_limits() -> void:
	var v1 := {"version": "1", "url": "u", "sha256": "b".repeat(64), "exe": EXE}
	for s in [null, 0, -5, "10", 1.5, INST.zip_max() + 1]:
		var raw := v1.duplicate()
		raw.size = s
		T.ok(not INST.parse_manifest(raw, EXE).ok, "recusa tamanho de pacote %s" % str(s))
	var no_size := v1.duplicate()
	T.ok(not INST.parse_manifest(no_size, EXE).ok, "tamanho do pacote é obrigatório")
	T.ok(_v2([_f(EXE, INST.EXE_MAX)]).ok, "exe no limite")
	T.ok(not _v2([_f(EXE, INST.EXE_MAX + 1)]).ok, "exe acima do limite")
	T.ok(_v2([_f(EXE), _f(DLL, INST.max_size_for(DLL))]).ok, "DLL no limite")
	T.ok(not _v2([_f(EXE), _f(DLL, INST.max_size_for(DLL) + 1)]).ok, "DLL acima do limite")
	T.ok(not _v2([_f(EXE, 0)]).ok, "arquivo vazio")
	T.ok(not _v2([_f(EXE, 10)], {"size": 10 + INST.ZIP_OVERHEAD + 1}).ok, "zip maior que os arquivos + cabeçalhos")
	T.ok(_v2([_f(EXE, 10)], {"size": 10 + INST.ZIP_OVERHEAD}).ok, "zip no limite dos arquivos + cabeçalhos")


func test_2b_zip_entries_and_download_size() -> void:
	var exe := _bytes("exe-new", 4000)
	var dll := _bytes("dll-1", 2000)
	var old_exe := _bytes("exe-old")
	# DLL numa subpasta: no formato 2 só vale a raiz
	var d := _dir()
	_write(d.path_join(EXE), old_exe)
	var z := _zip(d, {EXE: exe, "bin/" + DLL: dll})
	var err := _install(d, z, _parsed(_manifest_v2(z, {EXE: exe, DLL: dll})))
	T.ok(err != "", "DLL fora da raiz do zip é recusada: %s" % err)
	T.eq(_read(d.path_join(EXE)), old_exe, "exe intacto")
	_only_files(d, [EXE, INST.ZIP_NAME], "nada gravado")
	# o mesmo nome duas vezes (maiúsculas diferentes): pacote ambíguo
	var d2 := _dir()
	_write(d2.path_join(EXE), old_exe)
	var z2 := _zip(d2, {EXE: exe, DLL: dll, DLL.to_upper(): _bytes("outra")})
	T.ok(_install(d2, z2, _parsed(_manifest_v2(z2, {EXE: exe, DLL: dll}))) != "", "nome repetido no zip é recusado")
	_only_files(d2, [EXE, INST.ZIP_NAME], "nada gravado (ambíguo)")
	# entradas a mais no zip nunca são extraídas
	var d3 := _dir()
	_write(d3.path_join(EXE), old_exe)
	var z3 := _zip(d3, {"version.dll": _bytes("hijack"), "../fora.dll": _bytes("x"), "leia.txt": _bytes("t"),
		EXE: exe, DLL: dll})
	T.eq(_install(d3, z3, _parsed(_manifest_v2(z3, {EXE: exe, DLL: dll}))), "", "instala só o que está na lista")
	INST.recover(d3)
	DirAccess.remove_absolute(z3)
	_only_files(d3, [EXE, DLL], "version.dll, leia.txt e ../fora.dll não foram extraídos")
	T.ok(not FileAccess.file_exists(ProjectSettings.globalize_path(ROOT).path_join("fora.dll")), "nada fora da pasta")
	# download com tamanho diferente do manifesto: recusado antes do hash
	var d4 := _dir()
	_write(d4.path_join(EXE), old_exe)
	var z4 := _zip(d4, {EXE: exe})
	var m4 := _parsed(_manifest_v2(z4, {EXE: exe}))
	var fa := FileAccess.open(z4, FileAccess.READ_WRITE)
	fa.seek_end()
	fa.store_8(0)
	fa.close()
	T.eq(INST.stage(d4, z4, m4).error, "O arquivo baixado veio com tamanho errado. Tente de novo.", "zip com 1 byte a mais")
	_only_files(d4, [EXE, INST.ZIP_NAME], "nada gravado (tamanho)")


func test_2b_diagnose_libs() -> void:
	var has_terrain := func(p: String) -> bool: return p == INST.ALLOWED_LIBS[DLL].extension
	var none := func(_p: String) -> bool: return false
	var yes := func(_p: String) -> bool: return true
	T.eq(INST.expected_libs(none), [], "build sem o .gdextension não espera a DLL (Release A)")
	T.eq(INST.expected_libs(has_terrain), [DLL], "build com o Terrain3D espera a DLL (Release B)")
	var d := _dir()
	var dll := _bytes("dll-1", 2000)
	var exe := _bytes("exe", 100)
	var z := _zip(d, {EXE: exe, DLL: dll})
	var m := _parsed(_manifest_v2(z, {EXE: exe, DLL: dll}))
	var st := func(loaded: Callable, man: Dictionary) -> String:
		return INST.diagnose_libs(d, [DLL], loaded, man)[0].state
	T.eq(st.call(none, {}), "missing", "sem o arquivo e sem carregar: ausente")
	T.eq(st.call(none, m), "missing", "ausente também com o manifesto")
	_write(d.path_join(DLL), dll)
	T.eq(st.call(yes, {}), "ok", "carregou")
	T.eq(st.call(yes, m), "ok", "carregou e confere com o publicado")
	T.eq(st.call(none, {}), "load_failed", "arquivo presente, não carregou, sem como conferir: causa desconhecida")
	T.eq(st.call(none, m), "load_failed", "arquivo certo mas não carregou: causa desconhecida (não culpa o Windows)")
	var bad := dll.duplicate()
	bad[3] = bad[3] ^ 1
	_write(d.path_join(DLL), bad)
	T.eq(st.call(none, {}), "load_failed", "sem o manifesto nunca conclui hash errado")
	T.eq(st.call(none, m), "hash_mismatch", "com o manifesto desta versão: diferente do publicado")
	T.eq(st.call(yes, m), "hash_mismatch", "carregou, mas é diferente do publicado")
	var e: Dictionary = INST.diagnose_libs(d, [DLL], none)[0]
	T.eq(e.name, DLL, "nome")
	T.ok(str(e.label) != "", "tem um nome para o jogador")


func test_zz_cleanup() -> void:
	_rm_tree(ProjectSettings.globalize_path(ROOT))
	T.ok(not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(ROOT)), "pasta temporária apagada")

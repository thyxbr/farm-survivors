extends SceneTree
## Monta e confere o pacote do cliente Windows (zip + latest.json) com as MESMAS regras do auto update
## (scripts/autoload/update_installer.gd): allowlist de bibliotecas, limites de tamanho, formato 2, nomes,
## entradas do zip e SHA-256. Usado pelo CI (.github/workflows/deploy.yml) e pelos testes E2E.
##
##   godot --headless --path . -s res://tools/release/verify_package.gd -- <modo>
##   --check-build=<pasta>   a pasta do export tem só o exe e as bibliotecas que ESTE projeto espera
##                           (allowlist + .gdextension presente), idênticas às do repositório
##   --make=<pasta> --out=<pasta> --version=<x.y.z> --url=<url do zip>
##                           confere a pasta (como --check-build), gera <out>/<nome do zip da url> e
##                           <out>/latest.json, e confere o resultado (como --verify)
##   --verify=<pasta> [--url-prefix=<prefixo>]
##                           confere latest.json e o zip: o manifesto passa no parse do jogo, o zip tem
##                           exatamente os arquivos listados (na raiz) e o stage() do jogo instala todos
##                           numa pasta temporária com tamanho e hash certos
## Sai com código 0 se tudo confere; 1 (e linhas "[package] ERRO") se não.

const INST := preload("res://scripts/autoload/update_installer.gd")
const EXE := "EcosDeValdoria.exe"

var _errors := 0


func _init() -> void:
	var a := {}
	for s in OS.get_cmdline_user_args():
		var i := s.find("=")
		if s.begins_with("--") and i > 2:
			a[s.substr(2, i - 2)] = s.substr(i + 1)
	if a.has("check-build"):
		_check_build(a["check-build"])
	elif a.has("make"):
		if not (a.has("out") and a.has("version") and a.has("url")):
			_err("--make precisa de --out, --version e --url")
		elif _check_build(a.make):
			_make(a.make, a.out, a.version, a.url)
			if _errors == 0:
				_verify(a.out, str(a.get("url-prefix", "")))
	elif a.has("verify"):
		_verify(a.verify, str(a.get("url-prefix", "")))
	else:
		_err("modo não informado (--check-build, --make ou --verify)")
	print("[package] %s" % ("OK" if _errors == 0 else "FALHOU (%d erro(s))" % _errors))
	quit(0 if _errors == 0 else 1)


func _err(msg: String) -> void:
	_errors += 1
	print("[package] ERRO: " + msg)


func _size(p: String) -> int:
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return -1
	var n := f.get_length()
	f.close()
	return n


## Cabeçalho PE de 64 bits (x86_64): "MZ", "PE\0\0", Machine 0x8664.
func _is_pe_x64(p: String) -> bool:
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null or f.get_length() < 0x40:
		return false
	var mz := f.get_16()
	f.seek(0x3C)
	var pe := f.get_32()
	if mz != 0x5A4D or pe + 6 > f.get_length():
		f.close()
		return false
	f.seek(pe)
	var sig := f.get_32()
	var machine := f.get_16()
	f.close()
	return sig == 0x4550 and machine == 0x8664


static func _has_res(p: String) -> bool:
	return FileAccess.file_exists(p)


## A pasta do export: o exe e exatamente as bibliotecas que este projeto espera, cada uma igual à do repo.
func _check_build(dir: String) -> bool:
	var before := _errors
	var expected := INST.expected_libs(_has_res)
	print("[package] bibliotecas esperadas por este projeto: %s" % (", ".join(expected) if not expected.is_empty() else "nenhuma"))
	if not DirAccess.dir_exists_absolute(dir):
		_err("a pasta %s não existe" % dir)
		return false
	for sub in DirAccess.get_directories_at(dir):
		_err("subpasta inesperada no export: %s" % sub)
	var exe := dir.path_join(EXE)
	var exe_size := _size(exe)
	if exe_size <= 0:
		_err("o export não tem %s" % EXE)
	elif exe_size > INST.EXE_MAX:
		_err("%s tem %d bytes, acima do limite do auto update (%d)" % [EXE, exe_size, INST.EXE_MAX])
	elif not _is_pe_x64(exe):
		_err("%s não é um executável Windows x86_64" % EXE)
	else:
		print("[package] %s: %d bytes (limite %d)" % [EXE, exe_size, INST.EXE_MAX])
	for f in DirAccess.get_files_at(dir):
		if f == EXE:
			continue
		var key := f.to_lower()
		if not INST.ALLOWED_LIBS.has(key) or f != key:
			_err("arquivo fora da allowlist no export: %s" % f)
			continue
		if not (key in expected):
			_err("%s está no export, mas este projeto não carrega a extensão dela" % f)
	for n in expected:
		var p := dir.path_join(n)
		var info: Dictionary = INST.ALLOWED_LIBS[n]
		var sz := _size(p)
		if sz <= 0:
			_err("falta %s no export (o projeto tem %s)" % [n, info.extension])
			continue
		if sz > int(info.max_size):
			_err("%s tem %d bytes, acima do limite %d" % [n, sz, info.max_size])
		if not _is_pe_x64(p):
			_err("%s não é uma DLL Windows x86_64" % n)
		var src := str(info.source)
		var sha := FileAccess.get_sha256(p).to_lower()
		if not FileAccess.file_exists(src):
			_err("a cópia do repositório %s não existe" % src)
		elif FileAccess.get_sha256(src).to_lower() != sha:
			_err("%s do export difere de %s" % [n, src])
		else:
			print("[package] %s: %d bytes, sha256 %s (igual a %s)" % [n, sz, sha, src])
	return _errors == before


func _make(build: String, out: String, version: String, url: String) -> void:
	DirAccess.make_dir_recursive_absolute(out)
	var zip_name := url.get_file()
	if zip_name == "" or not zip_name.ends_with(".zip") or not INST._valid_version(version):
		_err("url (%s) ou versão (%s) inválida" % [url, version])
		return
	var zp := out.path_join(zip_name)
	# bibliotecas primeiro, o exe por último (a ordem do zip não importa para o jogo)
	var names: Array = INST.expected_libs(_has_res)
	names.append(EXE)
	var z := ZIPPacker.new()
	if z.open(zp) != OK:
		_err("não foi possível criar %s" % zp)
		return
	var files: Array = []
	for n in names:
		var p := build.path_join(n)
		files.append({"name": n, "size": _size(p), "sha256": FileAccess.get_sha256(p).to_lower()})
		var bytes := FileAccess.get_file_as_bytes(p)
		z.start_file(n)
		z.write_file(bytes)
		z.close_file()
	z.close()
	var m := {"version": version, "url": url, "sha256": FileAccess.get_sha256(zp).to_lower(), "size": _size(zp),
		"exe": EXE, "format": 2, "files": files}
	var f := FileAccess.open(out.path_join("latest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(m, "  ") + "\n")
	f.close()
	print("[package] gerado %s (%d bytes) e latest.json" % [zp, _size(zp)])


func _verify(out: String, url_prefix: String) -> void:
	var mp := out.path_join("latest.json")
	if not FileAccess.file_exists(mp):
		_err("falta %s" % mp)
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string(mp))
	# o que o updater antigo (até a 0.134.0) exige
	if not (data is Dictionary and data.has("version") and data.has("url") and data.has("sha256")):
		_err("latest.json não tem version/url/sha256 (o updater 0.134.0 recusaria)")
		return
	var m := INST.parse_manifest(data, EXE)
	if not m.ok:
		_err("o jogo recusaria o manifesto: %s" % m.error)
		return
	if int(m.format) != 2:
		_err("o manifesto não é formato 2")
	if url_prefix != "" and not str(m.url).begins_with(url_prefix):
		_err("a url %s não começa com %s" % [m.url, url_prefix])
	var zp := out.path_join(str(m.url).get_file())
	if _size(zp) != int(m.size):
		_err("o zip %s tem %d bytes; o manifesto diz %d" % [zp, _size(zp), m.size])
		return
	if FileAccess.get_sha256(zp).to_lower() != str(m.sha256):
		_err("o hash do zip não confere com o manifesto")
		return
	# a lista é exatamente o exe + as bibliotecas que este projeto espera
	var want: Array = INST.expected_libs(_has_res)
	want.append(EXE)
	var got: Array = []
	for f in m.files:
		got.append(str(f.name))
	want.sort()
	got.sort()
	if want != got:
		_err("o manifesto lista %s; este projeto precisa de %s" % [got, want])
	# o zip tem exatamente esses arquivos, na raiz, uma vez cada
	var zr := ZIPReader.new()
	if zr.open(zp) != OK:
		_err("não foi possível abrir o zip")
		return
	var entries := Array(zr.get_files())
	zr.close()
	entries.sort()
	if entries != got:
		_err("o zip tem %s; o manifesto lista %s" % [entries, got])
	# o exe é achado como o updater 0.134.0 acha (pelo nome)
	if not (str(data.get("exe", "")) in entries):
		_err("o updater 0.134.0 não acharia o exe pelo nome no zip")
	# instala de verdade, com o código do jogo, numa pasta temporária
	var tmp := OS.get_user_data_dir().path_join("verify_package_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(tmp)
	var st := INST.stage(tmp, zp, m)
	if not st.ok:
		_err("o stage() do jogo falhou: %s" % st.error)
	else:
		if st.staged.size() != m.files.size():
			_err("o stage() preparou %d de %d arquivos" % [st.staged.size(), m.files.size()])
		for s in st.staged:
			print("[package] confere no stage: %s %d bytes sha256 %s" % [s.name, s.size, s.sha256])
	for f in DirAccess.get_files_at(tmp):
		DirAccess.remove_absolute(tmp.path_join(f))
	DirAccess.remove_absolute(tmp)
	print("[package] manifesto: versão %s, %d arquivo(s), zip %d bytes" % [m.version, m.files.size(), m.size])

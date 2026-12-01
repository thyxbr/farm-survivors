extends SceneTree
# Confere que o cliente EXPORTADO leva os dados REAIS do terreno do continente: abre o PCK (o .pck ou o exe com
# o PCK embutido), lê de dentro dele cada arquivo de scenes/continente/terrain/terrain_manifest.sha256 e exige
# o SHA-256 do manifesto. Um ponteiro do Git LFS exportado no lugar do dado (checkout sem `git lfs pull`), um
# arquivo que o export deixou de fora ou uma região a mais em terrain_data_512/ fazem falhar.
#
# Rodar num projeto Godot VAZIO (só um project.godot), nunca no projeto do jogo: lá o res:// do disco
# responderia por um arquivo que faltasse no PCK e a conferência passaria sem olhar o pacote.
#   godot --headless --path <projeto vazio> -s res://check_terrain_pck.gd -- \
#       --pck=<build/EcosDeValdoria.exe> --manifest=<scenes/continente/terrain/terrain_manifest.sha256>
# Saída: "[terreno-pck] OK" e código 0; qualquer falha imprime "[terreno-pck] FALHOU" e sai com 1.

const DIR := "res://scenes/continente/terrain"
const REG := "terrain_data_512"
const LFS_SPEC := "version https://git-lfs.github.com/spec/"

var _fail := false


func _init() -> void:
	var pck := ""
	var man := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--pck="):
			pck = a.substr(6)
		elif a.begins_with("--manifest="):
			man = a.substr(11)
	quit(_run(pck, man))


func _bad(msg: String) -> void:
	printerr("[terreno-pck] " + msg)
	_fail = true


func _run(pck: String, man: String) -> int:
	if pck == "" or man == "":
		printerr("[terreno-pck] uso: -- --pck=<exe ou pck> --manifest=<terrain_manifest.sha256>")
		return 1
	# o projeto vazio não pode ter o terreno no disco
	if DirAccess.dir_exists_absolute(DIR) or FileAccess.file_exists("res://project.godot") == false:
		printerr("[terreno-pck] rode num projeto vazio (o res:// daqui não pode ter %s)" % DIR)
		return 1
	var want := _read_manifest(man)
	if want.is_empty():
		printerr("[terreno-pck] FALHOU (manifesto inválido; nada foi conferido)")
		return 1
	if not FileAccess.file_exists(pck):
		printerr("[terreno-pck] pacote não encontrado: " + pck)
		return 1
	if not ProjectSettings.load_resource_pack(pck, false):
		printerr("[terreno-pck] não consegui abrir o PCK de " + pck)
		return 1

	for rel in want:
		var path: String = DIR + "/" + rel
		if not FileAccess.file_exists(path):
			_bad("FALTA NO PACOTE: " + path)
			continue
		var bytes := FileAccess.get_file_as_bytes(path)
		if bytes.size() < 1024 and bytes.get_string_from_utf8().begins_with(LFS_SPEC):
			_bad("PONTEIRO LFS NO PACOTE (o checkout não baixou o dado real): %s (%d bytes)" % [path, bytes.size()])
			continue
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		ctx.update(bytes)
		var got := ctx.finish().hex_encode()
		if got != want[rel]:
			_bad("HASH DIFERENTE NO PACOTE: %s (%s, esperado %s)" % [path, got, want[rel]])
		else:
			print("[terreno-pck] ok %s (%d bytes, sha256 %s)" % [rel, bytes.size(), got])

	# nada a mais nem a menos nas regiões do Terrain3D dentro do pacote
	var regs := PackedStringArray()
	for rel in want:
		if rel.begins_with(REG + "/"):
			regs.append(rel.substr(REG.length() + 1))
	regs.sort()
	var inside := DirAccess.get_files_at(DIR + "/" + REG)
	inside.sort()
	if inside != regs:
		_bad("regiões no pacote %s diferentes do manifesto %s" % [inside, regs])

	if _fail:
		printerr("[terreno-pck] FALHOU")
		return 1
	print("[terreno-pck] %d arquivos do terreno conferem dentro de %s" % [want.size(), pck.get_file()])
	print("[terreno-pck] OK")
	return 0


# manifesto no formato do tools/check_terrain_data.sh: "<sha256>  <arquivo>" ou "<sha256> *<arquivo>"
func _read_manifest(man: String) -> Dictionary:
	var f := FileAccess.open(man, FileAccess.READ)
	if f == null:
		printerr("[terreno-pck] manifesto ausente: " + man)
		return {}
	var text := f.get_as_text()
	if text.begins_with(LFS_SPEC):
		printerr("[terreno-pck] o manifesto é um ponteiro do Git LFS")
		return {}
	var re := RegEx.create_from_string("^([0-9a-fA-F]{64}) ([ *])(heightmap\\.vhm|" + REG + "/[^/\\\\]+\\.res)$")
	var out := {}
	var n := 0
	for raw in text.split("\n"):
		n += 1
		var line := raw.strip_edges(false, true)
		if line.strip_edges() == "":
			continue
		var m := re.search(line)
		if m == null:
			printerr("[terreno-pck] linha %d do manifesto fora do formato: %s" % [n, line])
			return {}
		var rel := m.get_string(3)
		if out.has(rel):
			printerr("[terreno-pck] arquivo repetido no manifesto: " + rel)
			return {}
		out[rel] = m.get_string(1).to_lower()
	if not out.has("heightmap.vhm"):
		printerr("[terreno-pck] manifesto sem heightmap.vhm")
		return {}
	return out

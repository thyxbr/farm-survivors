extends RefCounted
## Instalação do auto update com vários arquivos (exe + bibliotecas ao lado dele), sem nó nem autoload:
## o Updater (updater.gd) chama estas funções estáticas com a pasta do jogo, e os testes unitários
## (tests/unit/test_update_installer.gd) chamam com uma pasta temporária.
##
## Manifesto (`latest.json`). Os campos do formato 1 continuam obrigatórios: é o que o updater antigo
## (até a 0.134.0) lê, e ele só extrai o exe do zip, ignorando o resto:
##   {"version": "0.135.0", "url": ".../EcosDeValdoria-v0.135.0-windows.zip", "sha256": "<sha do zip>",
##    "size": 123, "exe": "EcosDeValdoria.exe",
##    "format": 2,
##    "files": [{"name": "EcosDeValdoria.exe", "size": 456, "sha256": "<sha do arquivo>"},
##              {"name": "libterrain.windows.release.x86_64.dll", "size": 789, "sha256": "..."}]}
## Sem "files" (formato 1) a lista é só o exe, conferido pelo hash do zip.
## O exe do manifesto é sempre instalado no lugar do exe EM USO (o jogador pode ter renomeado o arquivo,
## ex.: Ecos.exe), como o updater antigo fazia: cada arquivo tem "name" (no zip) e "target" (no disco).
##
## Trava: só uma instalação por pasta. acquire_lock() cria a pasta EcosDeValdoria-update.lock de forma
## atômica (renomeia uma pasta temporária já com o dono dentro: renomear uma pasta para um nome que já
## existe falha) e deixa o arquivo do dono ABERTO enquanto a trava vale. No Windows, uma pasta com
## arquivo aberto dentro não pode ser renomeada; quando o processo termina (ou morre), o sistema fecha
## o arquivo e a trava pode ser quebrada (renomeada para fora do caminho) pelo próximo. Não usa PID:
## OS.is_process_running do Godot só conhece processos filhos. Ninguém troca arquivos sem conferir,
## logo antes, que a trava ainda é dele. No Linux a trava não é exclusiva (o updater só roda no Windows).
##
## Instalação em duas fases, para nunca deixar o jogo pela metade:
## 1. stage(): confere o hash do zip e, para cada arquivo, tamanho e SHA-256; grava `<alvo>.new` e confere
##    o que foi gravado. Arquivo que já está igual no disco (ex.: a DLL que não mudou) é pulado.
##    Qualquer erro apaga os `.new` e não toca em nada do jogo.
## 2. swap(): grava o diário (EcosDeValdoria-update.json, fase "swap") com o hash da versão nova E da
##    antiga de cada arquivo, e troca arquivo por arquivo (`<alvo>` → `<alvo>.old`, `<alvo>.new` → `<alvo>`),
##    bibliotecas primeiro e o exe por último. O Windows deixa renomear um exe ou DLL em uso, só não
##    sobrescrever nem apagar. Se uma troca falhar, desfaz as anteriores (o arquivo novo volta para `.new`).
##    Se o desfazer também falhar, tenta terminar para a frente; se nem isso der, tudo fica para recover().
## recover() (na abertura) classifica cada alvo, `.new` e `.old` pelo hash ("new", "old", "absent" ou
## "other") e só age sobre o que está comprovado: termina para a frente se toda versão nova existe, ou
## devolve a versão antiga. Nunca renomeia por cima de um arquivo existente e nunca apaga uma cópia nova
## ou antiga que ainda seja necessária. Só apaga o diário (e as cópias que sobraram) depois de conferir,
## pelo hash, que todos os arquivos estão numa versão inteira.
## Estados que não dá para resolver com segurança (diário ilegível, arquivo sem nenhuma cópia, conteúdo
## desconhecido) ficam BLOQUEADOS: nada é apagado e o jogador recebe instruções para reinstalar à mão.
## Depois de reinstalar, quarantine_journal() renomeia o diário para `.quarentena-<data>` (preservado,
## e os `.new`/`.old` também ficam), liberando o auto update.

##
## Formato (campo "format"): ausente = 1 (só sem "files"); com "files" tem de ser exatamente 2. Qualquer
## outro valor é recusado com `manual: true` (o jogador baixa à mão): um formato que este exe não conhece
## não é adivinhado.
##
## Confiança: o manifesto e o zip vêm do GitHub Releases por HTTPS e são gerados pelo CI (deploy.yml) a
## partir do main; NÃO são assinados. O SHA-256 garante que o zip é o que o manifesto descreve, não que o
## manifesto é legítimo: quem conseguir publicar uma release (token do repositório, CI comprometido) controla
## os dois. A allowlist abaixo só limita O QUE pode ser gravado ao lado do exe (nomes fixos, nunca uma DLL
## qualquer como version.dll, que o Windows carregaria por ordem de busca) e QUANTO; ela não prova que o
## conteúdo é autêntico. Autenticidade do conteúdo é a Etapa 3 (assinatura do exe e da DLL).
##
## Limites de tamanho, medidos em 01/12/2026 com margem de 1,5x (arredondado):
## - exe: 0.134.0 publicado tem 442.976.168 B; o export com o Terrain3D e os dados do Vale (validação I4,
##   30/11/2026) tem 482.631.672 B. Limite 720 MiB (755 MB, 1,56x o maior). O stage() lê o arquivo inteiro
##   do zip para a memória (o ZIPReader do Godot não lê em partes): o pico de memória da instalação é
##   ~ o tamanho do exe, por isso o limite não pode crescer à toa.
## - DLL do Terrain3D 1.1.0 (release x86_64): 3.878.912 B; a de debug tem 4.594.176 B. Limite 16 MiB.
## - zip: no máximo a soma dos arquivos (zip sem compressão) mais 1 MiB de cabeçalhos; o 0.134.0 tem
##   367.319.530 B. O download vai direto para o disco (HTTPRequest.download_file) e é cortado no tamanho
##   do manifesto (body_size_limit).
## O CI (tools/release/verify_package.gd) usa estas mesmas constantes e recusa publicar acima delas: um jogo
## que crescer além do limite para no CI, não no jogador. Aumentar um limite exige antes uma release cujo
## exe já aceite o limite novo (como um formato novo).

const JOURNAL := "EcosDeValdoria-update.json"
const ZIP_NAME := "EcosDeValdoria-update.zip"
const LOCK_DIR := "EcosDeValdoria-update.lock"
const LOCK_OWNER := "owner.json"
const MIB := 1024 * 1024
const EXE_MAX := 720 * MIB
const ZIP_OVERHEAD := 1 * MIB
## As ÚNICAS bibliotecas que podem ser instaladas ao lado do exe (nomes em minúsculas). "extension": o
## .gdextension que carrega a biblioteca (o build só a espera se esse arquivo estiver no pacote do jogo);
## "source": a cópia do repositório que o CI compara com a exportada; "label": nome para o jogador.
const ALLOWED_LIBS := {
	"libterrain.windows.release.x86_64.dll": {
		"max_size": 16 * MIB,
		"extension": "res://addons/terrain_3d/terrain.gdextension",
		"source": "res://addons/terrain_3d/bin/libterrain.windows.release.x86_64.dll",
		"label": "do terreno (Terrain3D)",
	},
}
const FORMAT_MAX := 2
## exe + cada biblioteca da allowlist
const MAX_FILES := 1 + 1   # atualize junto com ALLOWED_LIBS
const RESERVED_NAMES := ["con", "prn", "aux", "nul", "com1", "com2", "com3", "com4", "com5", "com6", "com7",
	"com8", "com9", "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9"]
## Renomear pode falhar por um instante (antivírus lendo o arquivo novo): tenta de novo.
const RENAME_TRIES := 5
const RENAME_DELAY_MS := 150
## Retorno de `fault` (só nos testes): simula o processo morrendo neste ponto, sem rollback.
const CRASH := -1
const CRASHED := "__crash__"
const INCOMPLETE := "A atualização ficou incompleta; ela será terminada na próxima vez que o jogo abrir."


# ---------------------------------------------------------------- manifesto

## Nome simples de arquivo, sem pasta, sem "..", sem nome reservado do Windows: um .exe qualquer (o exe do
## jogo pode ter sido renomeado) ou uma biblioteca da allowlist. Nada mais pode ir ao lado do exe.
static func valid_name(n: String) -> bool:
	if n.is_empty() or n.length() > 128 or n != n.strip_edges() or n.ends_with("."):
		return false
	if n.begins_with(".") or n.contains("/") or n.contains("\\") or n.contains(":") or n.contains(".."):
		return false
	for c in n:
		if c.unicode_at(0) < 32 or c.unicode_at(0) == 127 or c in ["<", ">", "\"", "|", "?", "*"]:
			return false
	if n.get_slice(".", 0).strip_edges().to_lower() in RESERVED_NAMES:
		return false
	var ext := n.get_extension().to_lower()
	if ext == "exe":
		return n.get_basename() != ""
	return ext == "dll" and ALLOWED_LIBS.has(n.to_lower())


static func is_exe_name(n: String) -> bool:
	return n.get_extension().to_lower() == "exe"


## Maior tamanho aceito para um arquivo da lista (pelo nome no zip).
static func max_size_for(n: String) -> int:
	if is_exe_name(n):
		return EXE_MAX
	return int(ALLOWED_LIBS.get(n.to_lower(), {}).get("max_size", 0))


## Maior zip aceito: todos os arquivos no limite, sem compressão, mais os cabeçalhos.
static func zip_max() -> int:
	var total := EXE_MAX + ZIP_OVERHEAD
	for k in ALLOWED_LIBS:
		total += int(ALLOWED_LIBS[k].max_size)
	return total


## Número inteiro do JSON (o parser devolve float): -1 se não for um inteiro >= 0.
static func _json_int(v: Variant) -> int:
	if not (v is int or v is float):
		return -1
	var f := float(v)
	if f < 0.0 or f != floorf(f) or f > 9.0e15:
		return -1
	return int(f)


## "1.2.3" (1 a 4 partes numéricas).
static func _valid_version(v: Variant) -> bool:
	if not v is String:
		return false
	var parts: PackedStringArray = (v as String).split(".")
	if parts.size() < 1 or parts.size() > 4:
		return false
	for p in parts:
		if p.is_empty() or p.length() > 6 or not p.is_valid_int() or p.begins_with("-") or p.begins_with("+"):
			return false
	return true


static func _valid_sha(s: String) -> bool:
	if s.length() != 64:
		return false
	for c in s.to_lower():
		if not (c in "0123456789abcdef"):
			return false
	return true


## Lê e valida o manifesto. Retorna {"ok": true, "version", "url", "sha256", "size", "exe", "install_exe",
## "format", "files": [{"name", "target", "size", "sha256"}]} ou {"ok": false, "error": "..."}.
## `running_exe`: nome do exe em uso; o exe do manifesto é instalado nele ("install_exe").
static func parse_manifest(data: Variant, running_exe: String) -> Dictionary:
	if not (data is Dictionary and data.has("version") and data.has("url") and data.has("sha256")):
		return {"ok": false, "error": "O manifesto de atualização veio em um formato inesperado."}
	if not valid_name(running_exe) or not is_exe_name(running_exe):
		return {"ok": false, "error": "O nome do executável do jogo (%s) não permite atualizar sozinho." % running_exe}
	# formato: ausente = 1; com "files" tem de ser exatamente 2; outro valor não é adivinhado
	var fmt := 1
	if data.has("format"):
		fmt = _json_int(data.format)
		if fmt < 1:
			return {"ok": false, "error": "O manifesto de atualização tem um formato inválido."}
	if fmt > FORMAT_MAX:
		# a versão (se válida) vai junto: o painel mostra que há versão nova e oferece a página de download
		return {"ok": false, "manual": true, "version": str(data.version) if _valid_version(data.version) else "",
			"error": "Esta versão do jogo não sabe instalar a atualização publicada (formato %d). Baixe a versão nova pela página de download." % fmt}
	if data.has("files") != (fmt == 2):
		return {"ok": false, "error": "O manifesto de atualização tem um formato inválido (\"format\" e \"files\" não combinam)."}
	if not _valid_version(data.version):
		return {"ok": false, "error": "O manifesto de atualização tem uma versão inválida."}
	if not (data.url is String) or (data.url as String).is_empty() or (data.url as String).length() > 1024:
		return {"ok": false, "error": "O manifesto de atualização tem um endereço inválido."}
	var zip_size := _json_int(data.get("size", -1))
	if zip_size <= 0 or zip_size > zip_max():
		return {"ok": false, "error": "O manifesto de atualização tem um tamanho de pacote inválido."}
	var exe := str(data.get("exe", running_exe))
	if not valid_name(exe) or not is_exe_name(exe):
		return {"ok": false, "error": "O manifesto de atualização tem um nome de executável inválido."}
	var out := {"ok": true, "version": str(data.version), "url": str(data.url),
		"sha256": str(data.sha256).to_lower(), "size": zip_size, "exe": exe,
		"install_exe": running_exe, "format": 1,
		"files": [{"name": exe, "target": running_exe, "size": -1, "sha256": ""}]}
	if not _valid_sha(out.sha256):
		return {"ok": false, "error": "O manifesto de atualização tem um hash inválido."}
	if fmt == 1:
		return out
	var list = data.files
	if not (list is Array) or list.is_empty() or list.size() > MAX_FILES:
		return {"ok": false, "error": "O manifesto de atualização tem uma lista de arquivos inválida."}
	var files: Array = []
	var seen := {}
	var targets := {}
	var has_exe := false
	var total := 0
	for e in list:
		if not (e is Dictionary and e.has("name") and e.has("size") and e.has("sha256")):
			return {"ok": false, "error": "O manifesto de atualização tem um arquivo sem nome, tamanho ou hash."}
		if not (e.name is String and e.sha256 is String):
			return {"ok": false, "error": "O manifesto de atualização tem um arquivo com nome ou hash inválido."}
		var n: String = e.name
		var key := n.to_lower()
		if not valid_name(n) or seen.has(key):
			return {"ok": false, "error": "O manifesto de atualização tem um nome de arquivo inválido: %s" % n}
		if is_exe_name(n) and key != exe.to_lower():
			return {"ok": false, "error": "O manifesto de atualização tem um executável a mais: %s" % n}
		var fsize := _json_int(e["size"])
		if fsize <= 0 or fsize > max_size_for(n):
			return {"ok": false, "error": "O manifesto de atualização tem um tamanho inválido: %s" % n}
		total += fsize
		var sha: String = (e.sha256 as String).to_lower()
		if not _valid_sha(sha):
			return {"ok": false, "error": "O manifesto de atualização tem um hash inválido: %s" % n}
		seen[key] = true
		var target := n
		if key == exe.to_lower():
			has_exe = true
			target = running_exe
		# dois arquivos no mesmo lugar do disco (ex.: outro .exe com o nome do exe renomeado)
		if targets.has(target.to_lower()):
			return {"ok": false, "error": "O manifesto de atualização instalaria dois arquivos em %s." % target}
		targets[target.to_lower()] = true
		files.append({"name": n, "target": target, "size": fsize, "sha256": sha})
	if not has_exe:
		return {"ok": false, "error": "O manifesto de atualização não lista o executável do jogo."}
	# o zip não pode ser maior que os arquivos guardados sem compressão mais os cabeçalhos
	if zip_size > total + ZIP_OVERHEAD:
		return {"ok": false, "error": "O manifesto de atualização tem um tamanho de pacote incoerente."}
	out.files = files
	out.format = 2
	return out


# ---------------------------------------------------------------- reparo

## Arquivos do manifesto (fora o exe) que faltam ou estão diferentes na pasta do jogo; devolve os "name".
## Serve para quando o updater antigo instalou só o exe: o exe novo baixa de novo o que falta.
## Manifesto sem "files" (formato 1) não tem o que reparar.
static func files_needing_repair(dir: String, m: Dictionary) -> Array:
	var out: Array = []
	if int(m.get("format", 1)) < 2:
		return out
	for f in m.files:
		if str(f.name).to_lower() == str(m.exe).to_lower():
			continue
		if not _matches(dir.path_join(f.target), f):
			out.append(f.name)
	return out


## Bibliotecas da allowlist que ESTE build espera: as que têm o .gdextension dentro do pacote do jogo.
## `has_res`: Callable(caminho res://) -> bool (nos testes, um falso).
static func expected_libs(has_res: Callable) -> Array:
	var out: Array = []
	for k in ALLOWED_LIBS:
		if has_res.call(str(ALLOWED_LIBS[k].extension)):
			out.append(k)
	return out


## Situação de cada biblioteca esperada, sem adivinhar a causa. Para cada nome de `expected`:
## - "ok": a extensão carregou (e, se `m` traz o hash desta versão, o arquivo confere);
## - "missing": não carregou e o arquivo não está na pasta;
## - "hash_mismatch": o arquivo está na pasta mas difere do publicado para ESTA versão (`m` = manifesto
##   da mesma versão do jogo, ou {} quando não se sabe: aí nunca se conclui hash errado);
## - "load_failed": o arquivo está na pasta (e confere, ou não há como conferir), mas a extensão não
##   carregou. A causa não é conhecida (antivírus, política do Windows, arquivo ilegível...): não é dita.
## `loaded`: Callable(caminho do .gdextension) -> bool. Retorna [{"name", "state", "label"}].
static func diagnose_libs(dir: String, expected: Array, loaded: Callable, m: Dictionary = {}) -> Array:
	var known := {}
	if int(m.get("format", 1)) >= 2:
		for f in m.get("files", []):
			known[str(f.name).to_lower()] = f
	var out: Array = []
	for n in expected:
		var key := str(n).to_lower()
		var info: Dictionary = ALLOWED_LIBS.get(key, {})
		var path := dir.path_join(str(n))
		var state := "ok"
		var is_loaded := bool(loaded.call(str(info.get("extension", ""))))
		var exists := FileAccess.file_exists(path)
		# arquivo que existe mas não abre: não dá para conferir o hash (fica "load_failed", sem causa)
		var readable := exists and _size_of(path) >= 0
		if known.has(key) and readable and not _matches(path, known[key]):
			state = "hash_mismatch"
		elif is_loaded:
			state = "ok"
		elif not exists:
			state = "missing"
		else:
			state = "load_failed"
		out.append({"name": str(n), "state": state, "label": str(info.get("label", ""))})
	return out


## O arquivo existe e tem o tamanho e o hash esperados (o tamanho primeiro: evita hashear à toa).
static func _matches(path: String, f: Dictionary) -> bool:
	if str(f.sha256) == "" or not FileAccess.file_exists(path):
		return false
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return false
	var n_bytes := fa.get_length()
	fa.close()
	if int(f["size"]) >= 0 and n_bytes != int(f["size"]):
		return false
	return FileAccess.get_sha256(path).to_lower() == str(f.sha256)


# ---------------------------------------------------------------- trava

## Tenta pegar a trava da pasta. Retorna {"ok": true, "token", "handle"} ou {"ok": false, "error"}.
## Guarde o "handle" (o arquivo do dono aberto) até chamar release_lock(): soltá-lo solta a trava.
static func acquire_lock(dir: String) -> Dictionary:
	var token := "%d-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec(), randi()]
	var lock := dir.path_join(LOCK_DIR)
	var busy := {"ok": false, "error": "Outra cópia do jogo está instalando uma atualização nesta pasta. Feche-a e tente de novo."}
	for attempt in 2:
		var tmp := lock + ".tmp-" + token
		_rm_lock_dir(tmp)
		if DirAccess.make_dir_absolute(tmp) != OK:
			return {"ok": false, "error": "Não foi possível criar a trava da atualização na pasta do jogo."}
		var owner := {"pid": OS.get_process_id(), "time": int(Time.get_unix_time_from_system()), "token": token}
		var fa := FileAccess.open(tmp.path_join(LOCK_OWNER), FileAccess.WRITE)
		if fa == null:
			_rm_lock_dir(tmp)
			return {"ok": false, "error": "Não foi possível gravar a trava da atualização."}
		fa.store_string(JSON.stringify(owner))
		fa.close()
		# atômico: só um processo consegue dar este nome à sua pasta
		if DirAccess.rename_absolute(tmp, lock) == OK:
			# segura a trava: com o arquivo aberto, ninguém renomeia a pasta. Se alguém a tirou do caminho
			# entre o rename e o open, o open falha ou o dono não confere: desiste.
			var handle := FileAccess.open(lock.path_join(LOCK_OWNER), FileAccess.READ)
			if handle != null and str(_read_owner(lock).get("token", "")) == token:
				return {"ok": true, "token": token, "handle": handle}
			return busy
		_rm_lock_dir(tmp)
		if attempt == 1 or not _break_lock(lock, token):
			return busy
	return busy


## A trava existe e o dono é este token.
static func holds_lock(dir: String, token: String) -> bool:
	return token != "" and str(_read_owner(dir.path_join(LOCK_DIR)).get("token", "")) == token


## Solta a trava: fecha o arquivo do dono e apaga a pasta (se ainda for deste dono).
static func release_lock(dir: String, lk: Dictionary) -> void:
	var handle = lk.get("handle")
	if handle is FileAccess:
		handle.close()
	if holds_lock(dir, str(lk.get("token", ""))):
		_rm_lock_dir(dir.path_join(LOCK_DIR))


## Tenta tirar a trava existente do caminho, renomeando a pasta. Só dá certo se o dono não está mais com
## o arquivo aberto (o processo terminou ou morreu): no Windows, a pasta com arquivo aberto não renomeia.
## Atômico: se dois tentarem, só um consegue.
static func _break_lock(lock: String, token: String) -> bool:
	var stale := lock + ".stale-" + token
	if DirAccess.rename_absolute(lock, stale) != OK:
		return not DirAccess.dir_exists_absolute(lock)   # sumiu sozinha (o dono soltou): pode tentar pegar
	_rm_lock_dir(stale)
	return true


static func _read_owner(lock_dir: String) -> Dictionary:
	var p := lock_dir.path_join(LOCK_OWNER)
	if not FileAccess.file_exists(p):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(p))
	return data if data is Dictionary else {}


static func _rm_lock_dir(d: String) -> void:
	if not DirAccess.dir_exists_absolute(d):
		return
	for f in DirAccess.get_files_at(d):
		DirAccess.remove_absolute(d.path_join(f))
	DirAccess.remove_absolute(d)


# ---------------------------------------------------------------- fase 1: conferir e preparar

## Confere o zip e grava `<alvo>.new` para cada arquivo que precisa mudar.
## `only`: se não vazio, só estes "name" (reparo). Retorna {"ok", "error", "staged": [{"name" (alvo no
## disco), "size", "sha256"}]}.
static func stage(dir: String, zip_path: String, m: Dictionary, only: Array = [], fault := Callable()) -> Dictionary:
	# o tamanho primeiro (barato), depois o hash: o pacote é exatamente o que o manifesto descreve
	if _size_of(zip_path) != int(m.get("size", -1)):
		return {"ok": false, "error": "O arquivo baixado veio com tamanho errado. Tente de novo.", "staged": []}
	if FileAccess.get_sha256(zip_path).to_lower() != str(m.sha256):
		return {"ok": false, "error": "O arquivo baixado está corrompido (hash não confere). Tente de novo.", "staged": []}
	var zip := ZIPReader.new()
	if zip.open(zip_path) != OK:
		return {"ok": false, "error": "Não foi possível abrir o zip da atualização.", "staged": []}
	var entries := zip.get_files()
	var staged: Array = []
	var err_msg := ""
	for f in m.files:
		if not only.is_empty() and not (f.name in only):
			continue
		var target := dir.path_join(f.target)
		if _matches(target, f):
			continue   # já está igual no disco (ex.: a DLL não mudou nesta versão)
		var is_exe := str(f.name).to_lower() == str(m.exe).to_lower()
		var inner := _find_entry(entries, f.name, int(m.format) < 2, is_exe)
		if inner == "":
			err_msg = "O zip da atualização não tem o arquivo %s (ou o tem mais de uma vez)." % f.name
			break
		# só arquivos da lista são lidos do zip; o resto do zip nunca é extraído. O arquivo inteiro vai para
		# a memória (pico ~ tamanho do maior arquivo, limitado por max_size_for)
		var bytes := zip.read_file(inner)
		if bytes.is_empty():
			err_msg = "O arquivo %s dentro do zip está vazio." % f.name
			break
		if bytes.size() > max_size_for(str(f.name)):
			err_msg = "O arquivo %s da atualização é maior que o permitido." % f.name
			break
		if int(f["size"]) >= 0 and bytes.size() != int(f["size"]):
			err_msg = "O arquivo %s da atualização veio com tamanho errado. Tente de novo." % f.name
			break
		var sha := str(f.sha256)
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		ctx.update(bytes)
		var got := ctx.finish().hex_encode()
		if sha != "" and got != sha:
			err_msg = "O arquivo %s da atualização está corrompido (hash não confere). Tente de novo." % f.name
			break
		var new_path := target + ".new"
		DirAccess.remove_absolute(new_path)
		if _fault(fault, "stage_write", f.target) == CRASH:
			zip.close()
			return {"ok": false, "error": CRASHED, "staged": staged}
		var fa := FileAccess.open(new_path, FileAccess.WRITE)
		if fa == null:
			err_msg = "Não foi possível gravar a atualização (erro %d)." % FileAccess.get_open_error()
			break
		fa.store_buffer(bytes)
		fa.close()
		# o diário guarda o hash do que foi gravado (no formato 1, o do exe tirado do zip conferido)
		var entry := {"name": f.target, "size": bytes.size(), "sha256": got}
		bytes = PackedByteArray()
		staged.append(entry)
		# confere o que foi para o disco (disco cheio, antivírus mexendo no arquivo...)
		if not _matches(new_path, entry):
			err_msg = "A atualização de %s foi gravada com erro. Tente de novo." % f.name
			break
	zip.close()
	if err_msg != "":
		for s in staged:
			DirAccess.remove_absolute(dir.path_join(s.name) + ".new")
		return {"ok": false, "error": err_msg, "staged": []}
	return {"ok": true, "error": "", "staged": staged}


## Acha o arquivo no zip. Formato 2: só na raiz, com o nome exato (sem diferenciar maiúsculas), e uma
## única vez (dois candidatos = pacote ambíguo, recusado). Formato 1 (igual ao updater antigo): na raiz,
## depois numa subpasta e, para o exe, o primeiro .exe que não seja o .console.exe.
static func _find_entry(entries: PackedStringArray, file_name: String, legacy: bool, is_exe := true) -> String:
	if not legacy:
		var found := ""
		for p in entries:
			if p.to_lower() == file_name.to_lower():
				if found != "":
					return ""
				found = p
		return found
	for p in entries:
		if p.to_lower() == file_name.to_lower():
			return p
	for p in entries:
		if p.get_file().to_lower() == file_name.to_lower():
			return p
	if is_exe:
		for p in entries:
			if p.to_lower().ends_with(".exe") and not p.to_lower().ends_with(".console.exe"):
				return p
	return ""


# ---------------------------------------------------------------- fase 2: trocar

## Troca os arquivos preparados por stage(). `exe` é o nome do exe em uso (vai por último).
## Retorna "" se a versão nova ficou inteira no disco; senão a mensagem de erro: com a versão antiga
## inteira de volta, ou terminando em INCOMPLETE (diário e `.new`/`.old` mantidos para a próxima abertura).
## CRASHED só nos testes (o processo "morreu" aqui).
static func swap(dir: String, version: String, exe: String, staged: Array, fault := Callable()) -> String:
	if staged.is_empty():
		return ""
	var order := _swap_order(staged, exe)
	# o hash da versão antiga entra no diário: é o que permite à recuperação comprovar a volta
	for f in order:
		var target := dir.path_join(f.name)
		f["had"] = FileAccess.file_exists(target)
		f["old_size"] = -1
		f["old_sha256"] = ""
		if f.had:
			f["old_size"] = _size_of(target)
			f["old_sha256"] = FileAccess.get_sha256(target).to_lower()
			if not _valid_sha(f.old_sha256) or int(f.old_size) < 0:
				_remove_new(dir, order)
				return "Não foi possível ler %s para preparar a troca." % f.name
	if _fault(fault, "journal", "") == CRASH:
		return CRASHED
	if not _write_journal(dir, {"version": version, "phase": "swap", "exe": exe, "files": order}):
		_remove_new(dir, order)
		_remove_journal(dir)
		return "Não foi possível gravar o diário da atualização."
	var done: Array = []   # [{"name", "had", "installed"}], na ordem em que foram mexidos
	for f in order:
		var target := dir.path_join(f.name)
		var old := target + ".old"
		if FileAccess.file_exists(old):
			# sobra de outra atualização: só sai se não for uma cópia desta (nova ou antiga)
			var o := _state(old, f)
			if o == "new" or (o == "old" and not f.had):
				return _abort(dir, order, done, "%s.old tem uma cópia desta atualização; a troca foi cancelada." % f.name, fault)
			if DirAccess.remove_absolute(old) != OK:
				return _abort(dir, order, done, "Não foi possível apagar %s.old (em uso?). Feche outras cópias do jogo e tente de novo." % f.name, fault)
		if f.had:
			var e := _rename(fault, "to_old", f.name, target, old)
			if e == CRASH:
				return CRASHED
			if e != OK:
				return _abort(dir, order, done, "Não foi possível trocar %s (erro %d). Feche outras cópias do jogo e tente de novo." % [f.name, e], fault)
		var e2 := _rename(fault, "to_target", f.name, target + ".new", target)
		if e2 == CRASH:
			return CRASHED
		if e2 != OK:
			if f.had:
				done.append({"name": f.name, "had": true, "installed": false})   # falta devolver o .old
			return _abort(dir, order, done, "Não foi possível instalar %s (erro %d)." % [f.name, e2], fault)
		done.append({"name": f.name, "had": f.had, "installed": true})
	if _fault(fault, "done", "") == CRASH:
		return CRASHED
	_write_journal(dir, {"version": version, "phase": "done", "exe": exe, "files": order})
	return ""


## Uma troca falhou: desfaz. Se desfazer também falhar, deixa para recover() decidir pelo estado
## comprovado (terminar para a frente, voltar, ou ficar pendente/bloqueado sem apagar nada).
static func _abort(dir: String, order: Array, done: Array, msg: String, fault: Callable) -> String:
	if _rollback(dir, done, fault):
		_remove_new(dir, order)
		_remove_journal(dir)
		return msg
	var r := recover(dir, fault)
	if r.action == "rolled_forward":
		return ""   # a versão nova ficou inteira mesmo assim
	if r.action == "rolled_back":
		return msg
	return "%s %s" % [msg, INCOMPLETE]


## Bibliotecas primeiro, o exe por último: se morrer no meio, o exe antigo abre e recover() termina.
static func _swap_order(staged: Array, exe: String) -> Array:
	var libs: Array = []
	var exes: Array = []
	for f in staged:
		if str(f.name).to_lower() == exe.to_lower():
			exes.append(f.duplicate())
		else:
			libs.append(f.duplicate())
	return libs + exes


## Desfaz as trocas, da última para a primeira: o arquivo novo volta para `.new` e o `.old` volta ao
## lugar, sempre sem renomear por cima de nada. Retorna false se algo não voltou.
static func _rollback(dir: String, done: Array, fault: Callable) -> bool:
	for i in range(done.size() - 1, -1, -1):
		var target := dir.path_join(done[i].name)
		if done[i].installed and FileAccess.file_exists(target):
			if _safe_rename(fault, "restore_new", done[i].name, target, target + ".new") != OK:
				return false
		if done[i].had:
			if _safe_rename(fault, "restore_old", done[i].name, target + ".old", target) != OK:
				return false
	return true


static func _remove_new(dir: String, files: Array) -> void:
	for f in files:
		var p := dir.path_join(f.name) + ".new"
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


# ---------------------------------------------------------------- recuperação

## Há um diário de troca que não terminou (fase "swap" ou diário ilegível).
static func pending(dir: String) -> bool:
	var j := read_journal(dir)
	return not j.is_empty() and str(j.get("phase", "")) != "done"


## Estado de um arquivo em relação a esta atualização: "new" (hash da versão nova), "old" (hash da
## versão antiga), "absent" ou "other" (existe, mas não é nenhuma das duas).
static func _state(path: String, f: Dictionary) -> String:
	if not FileAccess.file_exists(path):
		return "absent"
	if _matches(path, {"size": f["size"], "sha256": f.sha256}):
		return "new"
	if str(f.get("old_sha256", "")) != "" and _matches(path, {"size": f.get("old_size", -1), "sha256": f.old_sha256}):
		return "old"
	return "other"


## Chamado ao abrir o jogo (com a trava). Retorna {"action", "restart", "error"}:
## - "none": sem diário; "cleaned": instalação já completa (sobras apagadas);
## - "rolled_forward" / "rolled_back": a troca foi terminada / desfeita e CONFERIDA pelo hash;
## - "incomplete": uma renomeação falhou (arquivo em uso?): tudo fica, tenta de novo depois;
## - "blocked": o estado não pode ser resolvido com segurança: tudo fica, precisa reinstalar à mão.
## "restart": os arquivos mudaram com o jogo já aberto (reabrir). Nunca é true em incomplete/blocked.
static func recover(dir: String, fault := Callable()) -> Dictionary:
	var j := read_journal(dir)
	if j.is_empty():
		return {"action": "none", "restart": false, "error": ""}
	if str(j.get("phase", "")) == "invalid":
		return _blocked("o diário da atualização está ilegível ou corrompido")
	var files: Array = j.files
	if str(j.phase) == "done":
		var all_new := true
		for f in files:
			if _state(dir.path_join(f.name), f) != "new":
				all_new = false
		if all_new:
			# versão nova comprovada: as cópias que sobraram podem sair
			for f in files:
				for suffix in [".old", ".new"]:
					var p: String = dir.path_join(f.name) + str(suffix)
					if FileAccess.file_exists(p):
						DirAccess.remove_absolute(p)
			# o .old do exe que estava aberto pode continuar preso; fica o diário para a próxima vez
			for f in files:
				if FileAccess.file_exists(dir.path_join(f.name) + ".old"):
					return {"action": "cleaned", "restart": false, "error": ""}
			_remove_journal(dir)
			return {"action": "cleaned", "restart": false, "error": ""}
		# o diário diz "done", mas algum arquivo não é a versão nova (ex.: antivírus): trata como troca parada
	var can_forward := true
	for f in files:
		var target := dir.path_join(f.name)
		if _state(target, f) != "new" and _state(target + ".new", f) != "new":
			can_forward = false
	if can_forward:
		return _forward(dir, j, fault)
	return _backward(dir, files, fault)


## Termina a troca: cada alvo vira a cópia nova conferida que está em `.new`.
static func _forward(dir: String, j: Dictionary, fault: Callable) -> Dictionary:
	# primeiro confere TODOS os arquivos; só mexe se nenhum estiver num estado que não dá para resolver
	for f in j.files:
		var target := dir.path_join(f.name)
		var t := _state(target, f)
		if t == "new" or t == "absent":
			continue
		var o := _state(target + ".old", f)
		if o == "new" or (o == "old" and t != "old"):
			return _blocked("%s.old é a única cópia comprovada de uma versão" % f.name)
	var changed := false
	for f in j.files:
		var target := dir.path_join(f.name)
		var old := target + ".old"
		var t := _state(target, f)
		if t == "new":
			continue
		changed = true
		if t != "absent":
			# o alvo atual vai para .old; um .old que já existe é sobra (conferido acima) e sai antes
			var o := _state(old, f)
			if o != "absent":
				if o == "new" or (o == "old" and t != "old"):
					return _blocked("%s.old é a única cópia comprovada de uma versão" % f.name)
				if DirAccess.remove_absolute(old) != OK:
					return _incomplete("não foi possível apagar %s.old (em uso?)" % f.name)
			if _safe_rename(fault, "fwd_to_old", f.name, target, old) != OK:
				return _incomplete("não foi possível mover %s" % f.name)
		if _safe_rename(fault, "fwd_to_target", f.name, target + ".new", target) != OK:
			# não deixa o alvo vazio: devolve o que estava lá
			if not FileAccess.file_exists(target) and FileAccess.file_exists(old):
				_safe_rename(fault, "fwd_restore", f.name, old, target)
			return _incomplete("não foi possível instalar %s" % f.name)
	for f in j.files:
		if _state(dir.path_join(f.name), f) != "new":
			return _incomplete("a conferência de %s depois da troca falhou" % f.name)
	j.phase = "done"
	_write_journal(dir, j)
	return {"action": "rolled_forward", "restart": changed, "error": ""}


## Volta a versão antiga, arquivo por arquivo, só com cópias comprovadas pelo hash.
static func _backward(dir: String, files: Array, fault: Callable) -> Dictionary:
	# primeiro confere TODOS os arquivos: com um só sem cópia antiga comprovada, nada é mexido
	# (voltar só parte dos arquivos deixaria versões misturadas)
	for f in files:
		var target := dir.path_join(f.name)
		var had: bool = f.had
		var t := _state(target, f)
		if (had and t == "old") or (not had and t == "absent"):
			continue
		if t == "other":
			return _blocked("%s tem um conteúdo que não é de nenhuma das duas versões" % f.name)
		if had and _state(target + ".old", f) != "old":
			return _blocked("falta %s na versão antiga e não há cópia antiga comprovada" % f.name)
		if t == "new" and FileAccess.file_exists(target + ".new"):
			return _blocked("%s e %s.new existem ao mesmo tempo" % [f.name, f.name])
	for f in files:
		var target := dir.path_join(f.name)
		var old := target + ".old"
		var np := target + ".new"
		var had: bool = f.had
		var t := _state(target, f)
		if (had and t == "old") or (not had and t == "absent"):
			continue   # já está na versão antiga
		if t == "new":
			# a versão nova sai do caminho para .new, sem sobrescrever nada que já esteja lá
			if _safe_rename(fault, "back_aside", f.name, target, np) != OK:
				return _incomplete("não foi possível mover %s" % f.name)
		if had:
			if _safe_rename(fault, "back_restore", f.name, old, target) != OK:
				# não deixa o alvo vazio: a cópia nova volta ao lugar (fica pendente)
				if not FileAccess.file_exists(target) and _state(np, f) == "new":
					_safe_rename(fault, "back_undo", f.name, np, target)
				return _incomplete("não foi possível devolver %s" % f.name)
	for f in files:
		var t := _state(dir.path_join(f.name), f)
		if not ((f.had and t == "old") or (not f.had and t == "absent")):
			return _incomplete("a conferência de %s depois de desfazer falhou" % f.name)
	# versão antiga comprovada: as cópias novas que sobraram podem sair
	for f in files:
		var np := dir.path_join(f.name) + ".new"
		if FileAccess.file_exists(np):
			DirAccess.remove_absolute(np)   # pode falhar se for o exe em uso: a limpeza da próxima abertura apaga
	_remove_journal(dir)
	return {"action": "rolled_back", "restart": true, "error": ""}


static func _incomplete(msg: String) -> Dictionary:
	# não reabre o jogo: reabrir cairia de novo aqui (loop); o diário fica para a próxima tentativa
	return {"action": "incomplete", "restart": false, "error": msg}


static func _blocked(msg: String) -> Dictionary:
	return {"action": "blocked", "restart": false, "error": msg}


## Depois de o jogador reinstalar à mão: renomeia o diário para `<diário>.quarentena-<data>` (sem
## sobrescrever nada) e libera o auto update. Os `.new`/`.old` ficam onde estão. Retorna o caminho da
## quarentena, ou "" se não deu.
static func quarantine_journal(dir: String) -> String:
	var p := dir.path_join(JOURNAL)
	if not FileAccess.file_exists(p):
		return ""
	var base := "%s.quarentena-%d" % [p, int(Time.get_unix_time_from_system())]
	var q := base
	var i := 1
	while FileAccess.file_exists(q):
		q = "%s-%d" % [base, i]
		i += 1
	return q if DirAccess.rename_absolute(p, q) == OK else ""


## Há algum diário em quarentena (evidência de uma recuperação manual): a limpeza não mexe nos .new/.old.
static func has_quarantine(dir: String) -> bool:
	for f in DirAccess.get_files_at(dir):
		if f.begins_with(JOURNAL + ".quarentena-"):
			return true
	return false


## Sobras: o zip baixado e as pastas temporárias da trava (sempre); sem diário nem quarentena, os `.new`
## de uma atualização que morreu antes da troca e o `.old` do exe deixado pelo updater antigo (até a
## 0.134.0). Com diário, recover() cuida deles. Chamar só com a trava.
static func cleanup_leftovers(dir: String, exe: String) -> void:
	var zip := dir.path_join(ZIP_NAME)
	if FileAccess.file_exists(zip):
		DirAccess.remove_absolute(zip)
	for d in DirAccess.get_directories_at(dir):
		if d.begins_with(LOCK_DIR + ".tmp-") or d.begins_with(LOCK_DIR + ".stale-"):
			_rm_lock_dir(dir.path_join(d))
	if FileAccess.file_exists(dir.path_join(JOURNAL)) or has_quarantine(dir):
		return
	var jtmp := dir.path_join(JOURNAL) + ".tmp"
	if FileAccess.file_exists(jtmp):
		DirAccess.remove_absolute(jtmp)
	var paths := [dir.path_join(exe) + ".old", dir.path_join(exe) + ".new"]
	for f in DirAccess.get_files_at(dir):
		var low := f.to_lower()
		for suffix in [".old", ".new"]:
			if low.ends_with(suffix) and valid_name(f.substr(0, f.length() - suffix.length())):
				paths.append(dir.path_join(f))
	for p in paths:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


# ---------------------------------------------------------------- diário

## Lê o diário. {} se não existe; {"phase": "invalid"} se está ilegível, corrompido ou incoerente.
static func read_journal(dir: String) -> Dictionary:
	var p := dir.path_join(JOURNAL)
	if not FileAccess.file_exists(p):
		return {}
	var invalid := {"phase": "invalid", "files": []}
	var data = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (data is Dictionary and data.get("files") is Array and str(data.get("phase", "")) in ["swap", "done"]):
		return invalid
	if (data.files as Array).is_empty() or (data.files as Array).size() > MAX_FILES:
		return invalid
	# tudo conferido: o diário fica numa pasta que o jogador pode mexer
	var files: Array = []
	var seen := {}
	for f in data.files:
		if not (f is Dictionary and valid_name(str(f.get("name", ""))) and _valid_sha(str(f.get("sha256", "")))
				and f.get("had") is bool and (f.get("size") is int or f.get("size") is float)):
			return invalid
		var key := str(f.name).to_lower()
		if seen.has(key) or int(f.size) < 0:
			return invalid
		seen[key] = true
		var e := {"name": str(f.name), "size": int(f.size), "sha256": str(f.sha256).to_lower(),
			"had": f.had, "old_size": -1, "old_sha256": ""}
		if f.had:
			if not (_valid_sha(str(f.get("old_sha256", ""))) and (f.get("old_size") is int or f.get("old_size") is float)):
				return invalid
			e.old_size = int(f.old_size)
			e.old_sha256 = str(f.old_sha256).to_lower()
		files.append(e)
	data.files = files
	return data


## Grava num .tmp e renomeia: um diário cortado no meio não chega a existir.
static func _write_journal(dir: String, j: Dictionary) -> bool:
	var p := dir.path_join(JOURNAL)
	var tmp := p + ".tmp"
	var fa := FileAccess.open(tmp, FileAccess.WRITE)
	if fa == null:
		return false
	fa.store_string(JSON.stringify(j))
	fa.close()
	return DirAccess.rename_absolute(tmp, p) == OK


static func _remove_journal(dir: String) -> void:
	for p in [dir.path_join(JOURNAL), dir.path_join(JOURNAL) + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


static func _size_of(path: String) -> int:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return -1
	var n := fa.get_length()
	fa.close()
	return n


# ---------------------------------------------------------------- renomear (com pontos de falha para os testes)

static func _fault(fault: Callable, op: String, file_name: String) -> int:
	return int(fault.call(op, file_name)) if fault.is_valid() else OK


static func _rename(fault: Callable, op: String, file_name: String, from: String, to: String) -> int:
	var e := _fault(fault, op, file_name)
	if e != OK:
		return e
	return DirAccess.rename_absolute(from, to)


## Renomeia SEM sobrescrever (o rename do Godot no Windows apagaria o destino) e com novas tentativas:
## é o que desfazer e recuperar usam, onde um destino existente pode ser a única cópia de uma versão.
static func _safe_rename(fault: Callable, op: String, file_name: String, from: String, to: String) -> int:
	if FileAccess.file_exists(to):
		return ERR_ALREADY_EXISTS
	if not FileAccess.file_exists(from):
		return ERR_FILE_NOT_FOUND
	var e := ERR_BUG
	for i in RENAME_TRIES:
		e = _rename(fault, op, file_name, from, to)
		if e == OK or e == CRASH:
			return e
		if i < RENAME_TRIES - 1:
			OS.delay_msec(RENAME_DELAY_MS)
	return e

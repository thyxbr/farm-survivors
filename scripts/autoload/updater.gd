extends Node
## Auto update do cliente Windows a partir do GitHub Releases.
##
## O CI publica, a cada versão nova, uma release com o zip do jogo e um `latest.json`:
##   {"version": "0.3.0", "url": ".../EcosDeValdoria-v0.3.0-windows.zip", "sha256": "...", "size": 123, "exe": "EcosDeValdoria.exe"}
## O link `releases/latest/download/latest.json` sempre aponta para a release mais nova.
##
## Fluxo: check() lê o manifesto → se a versão for maior, emite `state_changed` com AVAILABLE →
## install() baixa o zip ao lado do exe e update_installer.gd confere e troca os arquivos: o exe e, no
## manifesto com "files" (formato 2), as bibliotecas que vão ao lado dele, cada uma com tamanho e SHA-256.
## A troca renomeia o arquivo em uso para `.old` (o Windows deixa renomear um exe ou DLL abertos, só não
## sobrescrever), desfaz tudo se uma troca falhar, abre o jogo de novo e fecha este. Na próxima abertura
## os `.old` são apagados; se o jogo morreu no meio da troca, a próxima abertura termina a troca e reabre.
## Se a versão é a mesma do manifesto mas falta (ou está diferente) um arquivo listado, oferece um reparo
## (ex.: o updater antigo, até a 0.134.0, só extraía o exe do zip).
##
## Com o jogo aberto, procura de novo a cada CHECK_INTERVAL segundos; se achar versão nova durante a partida,
## mostra um aviso no topo da tela (a instalação fica no menu de pausa, que salva antes de reabrir).
##
## Só funciona no jogo exportado para Windows; no editor, no servidor e nos testes headless fica desligado.
## Para testar com outro manifesto: `EcosDeValdoria.exe -- --update-manifest=http://127.0.0.1:8000/latest.json`
## (`--update-now` instala sem esperar o clique no botão; `--update-interval=30` muda o intervalo em segundos).

signal state_changed(state: int)
signal progress(fraction: float)

enum State { DISABLED, IDLE, CHECKING, UP_TO_DATE, AVAILABLE, DOWNLOADING, INSTALLING, FAILED }

const INSTALLER := preload("res://scripts/autoload/update_installer.gd")

const REPO := "thyxbr/farm-survivors"
const MANIFEST_URL := "https://github.com/" + REPO + "/releases/latest/download/latest.json"
## Com o manifesto oficial, o pacote só pode vir das releases deste repositório.
const PACKAGE_URL_PREFIX := "https://github.com/" + REPO + "/releases/download/"
const RELEASES_PAGE := "https://github.com/" + REPO + "/releases/latest"
const CHECK_TIMEOUT := 15.0
## De quanto em quanto tempo procura de novo com o jogo aberto.
const CHECK_INTERVAL := 300.0
## Quanto tempo o aviso de versão nova fica na tela durante a partida.
const TOAST_TIME := 15.0

var state := State.DISABLED
## Versão oferecida pelo manifesto (vazia até a checagem terminar).
var latest_version := ""
## Mensagem para mostrar ao jogador quando algo falha.
var error := ""
## A pasta do jogo não aceita gravação (ex.: Arquivos de Programas): só dá para baixar manualmente.
var manual_only := false
## A versão é a mesma do manifesto, mas faltam arquivos (ou estão diferentes): AVAILABLE vira um reparo.
var repair_needed := false
## Uma atualização anterior não terminou: "incomplete" (arquivo em uso: dá para tentar de novo) ou
## "blocked" (precisa reinstalar à mão). Enquanto não for "", nada é procurado nem instalado, e o
## painel de atualização mostra o problema com o que fazer.
var recovery_issue := ""
## Bibliotecas que este build espera (ex.: a DLL do Terrain3D) e não estão "ok":
## [{"name", "state": "missing"/"hash_mismatch"/"load_failed", "label"}] (update_installer.diagnose_libs).
## Sem a biblioteca o jogo segue com o visual antigo; isto só informa o jogador.
var lib_issues: Array = []

const INCOMPLETE_MSG := "A atualização anterior ainda não terminou (%s). Feche as outras cópias do jogo e clique em \"Tentar de novo\"."
const BLOCKED_MSG := "O auto update está bloqueado: a atualização anterior não pôde ser concluída com segurança (%s). Para resolver: feche o jogo, baixe a versão mais recente pela página de download, extraia todos os arquivos do zip nesta pasta substituindo os existentes, abra o jogo e clique em \"Já reinstalei\". Seus personagens e configurações não são afetados; nenhum arquivo foi apagado."

var _manifest := {}
## Nomes a reinstalar no reparo (vazio numa atualização normal: todos os arquivos do manifesto).
var _repair_files: Array = []
## Trava da instalação ({"token", "handle"}), segurada do download até a troca; vazia sem instalação.
var _lock := {}
var _manifest_url := MANIFEST_URL
var _http: HTTPRequest
var _zip_path := ""
var _interval := CHECK_INTERVAL
var _toast: CanvasLayer
var _toast_label: Label
var _toast_tween: Tween


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--update-manifest="):
			_manifest_url = a.substr(18)
		elif a.begins_with("--update-interval="):
			_interval = maxf(a.substr(18).to_float(), 5.0)
	state_changed.connect(_on_state_for_toast)
	if "--boot-check" in OS.get_cmdline_user_args():
		_print_boot_check()
	if not is_supported():
		return
	_diagnose_libs()
	state = State.IDLE
	if _recover_on_start():
		# este processo está fechando (o quit só vale no fim do quadro, e o menu ainda abre e chama
		# recheck()): desligado, para não procurar nem instalar junto com o jogo que acabou de reabrir
		state = State.DISABLED
		return
	var t := Timer.new()
	t.wait_time = _interval
	t.autostart = true
	t.timeout.connect(recheck)
	add_child(t)


## Procura de novo, menos quando já há versão nova conhecida ou algo em andamento.
## Chamado pelo timer e sempre que o menu principal abre (ex.: depois de cair do servidor que reiniciou).
func recheck() -> void:
	if state in [State.IDLE, State.UP_TO_DATE] or (state == State.FAILED and not has_update()):
		check()


## Só o jogo exportado para Windows, com tela, se atualiza sozinho.
func is_supported() -> bool:
	return OS.has_feature("template") and OS.get_name() == "Windows" \
		and DisplayServer.get_name() != "headless" and not ("--server" in OS.get_cmdline_user_args())


func current_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0"))


## Compara versões "1.2.3" número a número. Retorna 1 se a > b, -1 se a < b, 0 se iguais.
static func compare_versions(a: String, b: String) -> int:
	var pa := a.strip_edges().trim_prefix("v").split(".")
	var pb := b.strip_edges().trim_prefix("v").split(".")
	for i in maxi(pa.size(), pb.size()):
		var x := pa[i].to_int() if i < pa.size() else 0
		var y := pb[i].to_int() if i < pb.size() else 0
		if x != y:
			return 1 if x > y else -1
	return 0


## O manifesto já informou uma versão maior que esta.
func has_newer() -> bool:
	return latest_version != "" and compare_versions(latest_version, current_version()) > 0


## Há o que instalar: versão nova ou reparo de arquivos da versão atual.
func has_update() -> bool:
	return has_newer() or repair_needed


## Pergunta ao GitHub qual é a versão mais nova. Pode ser chamado de novo (ex.: servidor recusou a versão).
func check() -> void:
	if recovery_issue != "":
		return   # o painel continua mostrando o problema da atualização anterior
	if state in [State.DISABLED, State.CHECKING, State.DOWNLOADING, State.INSTALLING]:
		return
	_set_state(State.CHECKING)
	_new_http()
	_http.timeout = CHECK_TIMEOUT
	_http.request_completed.connect(_on_manifest, CONNECT_ONE_SHOT)
	var err := _http.request(_manifest_url)
	if err != OK:
		_fail("Não foi possível procurar atualizações (erro %d)." % err)


func _on_manifest(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fail("Não foi possível procurar atualizações (HTTP %d, resultado %d)." % [code, result])
		return
	var m := INSTALLER.parse_manifest(JSON.parse_string(body.get_string_from_utf8()),
		OS.get_executable_path().get_file())
	if not m.ok:
		if m.get("manual", false):
			manual_only = true   # formato que este exe não conhece: só o download manual
			latest_version = str(m.get("version", ""))   # o painel aparece se for versão nova
		_fail(m.error)
		return
	if _manifest_url == MANIFEST_URL and not str(m.url).begins_with(PACKAGE_URL_PREFIX):
		_fail("O manifesto de atualização aponta para um endereço fora das releases do jogo.")
		return
	_manifest = m
	latest_version = m.version
	repair_needed = false
	_repair_files = []
	if compare_versions(latest_version, current_version()) == 0:
		var dir := OS.get_executable_path().get_base_dir()
		_repair_files = INSTALLER.files_needing_repair(dir, m)
		repair_needed = not _repair_files.is_empty()
		_diagnose_libs(m)   # agora com o hash publicado desta versão
	if has_update():
		if repair_needed:
			print("[update] faltam arquivos da versão %s: %s" % [latest_version, ", ".join(_repair_files)])
		else:
			print("[update] versão nova disponível: %s (esta: %s)" % [latest_version, current_version()])
		_set_state(State.AVAILABLE)
		if "--update-now" in OS.get_cmdline_user_args():
			install()
	else:
		_set_state(State.UP_TO_DATE)


## Baixa e instala a versão do manifesto. No fim o jogo reabre sozinho.
func install() -> void:
	if not can_install():
		return
	var dir := OS.get_executable_path().get_base_dir()
	if not _dir_writable(dir):
		manual_only = true
		_fail("Sem permissão para gravar em %s. Baixe a versão nova manualmente." % dir)
		return
	# só uma instalação por pasta (outra cópia do jogo aberta na mesma pasta é recusada)
	var lk := INSTALLER.acquire_lock(dir)
	if not lk.ok:
		_fail(lk.error)
		return
	_lock = lk
	# uma troca anterior que não terminou é resolvida antes (nunca por cima do diário dela); se não
	# resolver, o fluxo para aqui: nada é baixado nem preparado
	if INSTALLER.pending(dir):
		var r := INSTALLER.recover(dir)
		if r.restart:
			# os arquivos mudaram com este processo aberto: reabre em vez de seguir
			_release_lock()
			_set_state(State.INSTALLING)
			if not _relaunch():
				_fail("A atualização anterior foi concluída, mas o jogo não reabriu sozinho. Feche e abra o jogo de novo.")
			return
		if r.action in ["incomplete", "blocked"] or INSTALLER.pending(dir):
			_set_recovery_issue(r)
			return
	if not INSTALLER.holds_lock(dir, str(_lock.get("token", ""))):
		_lock = {}
		_fail("A trava da atualização foi perdida. Tente de novo.")
		return
	_zip_path = dir.path_join(INSTALLER.ZIP_NAME)
	DirAccess.remove_absolute(_zip_path)
	_set_state(State.DOWNLOADING)
	_new_http()
	_http.download_file = _zip_path
	# vai direto para o disco e para no tamanho do manifesto (que já tem limite em update_installer)
	_http.body_size_limit = int(_manifest.size)
	_http.request_completed.connect(_on_downloaded, CONNECT_ONE_SHOT)
	var err := _http.request(str(_manifest.url))
	if err != OK:
		_fail("Não foi possível baixar a atualização (erro %d)." % err)


## Há uma versão nova conhecida (também depois de um download que falhou, para tentar de novo).
func can_install() -> bool:
	if manual_only or recovery_issue != "":
		return false
	return state == State.AVAILABLE or (state == State.FAILED and not _manifest.is_empty() and has_update())


func _process(_delta: float) -> void:
	if state == State.DOWNLOADING and _http:
		var total := _http.get_body_size()
		if total <= 0:
			total = int(_manifest.get("size", 0))
		if total > 0:
			progress.emit(clampf(float(_http.get_downloaded_bytes()) / total, 0.0, 1.0))


func _on_downloaded(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		DirAccess.remove_absolute(_zip_path)
		_fail("O download da atualização falhou (HTTP %d, resultado %d)." % [code, result])
		return
	progress.emit(1.0)
	_set_state(State.INSTALLING)
	# deixa a tela mostrar "Instalando..." antes do trabalho pesado (hash + extração travam um instante)
	await get_tree().process_frame
	await get_tree().process_frame
	var err_msg := _apply_update()
	if err_msg != "":
		_fail(err_msg)


## Confere, extrai e troca os arquivos. Retorna "" se deu certo (e o jogo já está reabrindo).
func _apply_update() -> String:
	var dir := OS.get_executable_path().get_base_dir()
	# a trava é conferida antes de gravar os .new e de novo antes da troca: sem ela, não mexe em nada
	if not INSTALLER.holds_lock(dir, str(_lock.get("token", ""))):
		_lock = {}
		return "A trava da atualização foi perdida. Tente de novo."
	var st := INSTALLER.stage(dir, _zip_path, _manifest, _repair_files)
	DirAccess.remove_absolute(_zip_path)
	if not st.ok:
		return st.error
	if not INSTALLER.holds_lock(dir, str(_lock.get("token", ""))):
		_lock = {}   # não é mais nossa: não mexe em nada
		return "A trava da atualização foi perdida. Tente de novo."
	# o exe do manifesto vai para o lugar do exe em uso (que pode ter outro nome, ex.: Ecos.exe)
	var err_msg := INSTALLER.swap(dir, latest_version, _manifest.install_exe, st.staged)
	if err_msg != "":
		return err_msg
	print("[update] instalado %s (%d arquivo(s)); reabrindo o jogo" % [latest_version, st.staged.size()])
	_release_lock()
	if not _relaunch():
		return "Atualização instalada, mas o jogo não reabriu sozinho. Abra-o de novo."
	return ""


## Abre o exe de novo com os mesmos argumentos e fecha este.
func _relaunch() -> bool:
	# get_cmdline_args() não inclui o que vem depois de "--": repassa os dois
	var args := OS.get_cmdline_args()
	var user_args := OS.get_cmdline_user_args()
	if not user_args.is_empty():
		args.append("--")
		args.append_array(user_args)
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid <= 0:
		return false
	get_tree().quit()
	return true


func open_releases_page() -> void:
	OS.shell_open(RELEASES_PAGE)


# ---------------------------------------------------------------- bibliotecas (DLL do Terrain3D)

static func _has_res(path: String) -> bool:
	return FileAccess.file_exists(path)


static func _ext_loaded(path: String) -> bool:
	return GDExtensionManager.is_extension_loaded(path)


## Confere as bibliotecas que este build espera. `m`: manifesto da MESMA versão (com o hash publicado),
## ou {} (sem hash: nunca conclui "hash errado").
func _diagnose_libs(m: Dictionary = {}) -> void:
	var dir := OS.get_executable_path().get_base_dir()
	var all := INSTALLER.diagnose_libs(dir, INSTALLER.expected_libs(_has_res), _ext_loaded, m)
	lib_issues = all.filter(func(e: Dictionary) -> bool: return e.state != "ok")
	for e in all:
		print("[update] biblioteca %s: %s" % [e.name, e.state])


## Texto para o jogador sobre as bibliotecas que faltam ou não carregaram ("" se está tudo certo).
## Diz só o que se sabe: ausente, diferente da publicada, ou "não foi carregada" (causa desconhecida).
func lib_notice() -> String:
	var lines: Array = []
	for e in lib_issues:
		match str(e.state):
			"missing":
				lines.append("A biblioteca %s (%s) não está na pasta do jogo." % [e.label, e.name])
			"hash_mismatch":
				lines.append("A biblioteca %s (%s) está diferente da versão publicada." % [e.label, e.name])
			_:
				lines.append("A biblioteca %s (%s) está na pasta do jogo, mas não foi carregada; a causa não pôde ser identificada." % [e.label, e.name])
	if lines.is_empty():
		return ""
	return "%s O jogo continua funcionando com o visual simplificado. Se continuar assim, reinstale o jogo pela página de download." % " ".join(lines)


## `--boot-check` (CI, exe sem tela): diz quais bibliotecas este build espera e se carregaram.
func _print_boot_check() -> void:
	var dir := OS.get_executable_path().get_base_dir()
	var expected := INSTALLER.expected_libs(_has_res)
	print("[boot-check] bibliotecas esperadas: %s" % (", ".join(expected) if not expected.is_empty() else "nenhuma"))
	for e in INSTALLER.diagnose_libs(dir, expected, _ext_loaded):
		print("[boot-check] biblioteca %s: %s" % [e.name, e.state])
	print("[boot-check] fim")


## Termina (ou desfaz) uma atualização que morreu no meio e apaga as sobras. Retorna true se o jogo
## está reabrindo (os arquivos mudaram com este processo já aberto).
func _recover_on_start() -> bool:
	var exe := OS.get_executable_path()
	var dir := exe.get_base_dir()
	# com outra cópia instalando nesta pasta, não mexe em nada (nem nos .new dela)
	var lk := INSTALLER.acquire_lock(dir)
	if not lk.ok:
		print("[update] recuperação e limpeza adiadas: %s" % lk.error)
		return false
	var r := INSTALLER.recover(dir)
	if r.error != "":
		printerr("[update] " + r.error)
	if r.action != "none":
		print("[update] recuperação na abertura: %s" % r.action)
	if r.restart:
		INSTALLER.release_lock(dir, lk)
		return _relaunch()
	if r.action in ["incomplete", "blocked"]:
		# nada é apagado; o painel mostra o problema e o que fazer (sem reabrir: evita loop)
		INSTALLER.release_lock(dir, lk)
		_set_recovery_issue(r)
		return false
	INSTALLER.cleanup_leftovers(dir, exe.get_file())
	INSTALLER.release_lock(dir, lk)
	return false


func _set_recovery_issue(r: Dictionary) -> void:
	recovery_issue = str(r.action)
	_fail((BLOCKED_MSG if recovery_issue == "blocked" else INCOMPLETE_MSG) % str(r.error))


## "Tentar de novo" com a atualização anterior incompleta (ex.: depois de fechar a outra cópia do jogo).
func retry_recovery() -> void:
	if recovery_issue == "":
		return
	var exe := OS.get_executable_path()
	var dir := exe.get_base_dir()
	var lk := INSTALLER.acquire_lock(dir)
	if not lk.ok:
		error = lk.error
		_set_state(State.FAILED)
		return
	var r := INSTALLER.recover(dir)
	if r.restart:
		INSTALLER.release_lock(dir, lk)
		recovery_issue = ""
		_set_state(State.INSTALLING)
		if not _relaunch():
			_fail("A atualização anterior foi concluída, mas o jogo não reabriu sozinho. Feche e abra o jogo de novo.")
		return
	if r.action in ["incomplete", "blocked"]:
		INSTALLER.release_lock(dir, lk)
		_set_recovery_issue(r)
		return
	INSTALLER.cleanup_leftovers(dir, exe.get_file())
	INSTALLER.release_lock(dir, lk)
	recovery_issue = ""
	_set_state(State.IDLE)
	check()


## "Já reinstalei": o jogador reinstalou à mão. O diário vai para quarentena (renomeado, preservado,
## assim como os .new/.old) e o auto update volta a funcionar.
func acknowledge_manual_reinstall() -> void:
	if recovery_issue != "blocked":
		return
	var dir := OS.get_executable_path().get_base_dir()
	var lk := INSTALLER.acquire_lock(dir)
	if not lk.ok:
		error = lk.error
		_set_state(State.FAILED)
		return
	var q := INSTALLER.quarantine_journal(dir)
	INSTALLER.release_lock(dir, lk)
	if q == "" and INSTALLER.pending(dir):
		error = "Não foi possível liberar o auto update (o diário está em uso?). Feche o jogo e tente de novo."
		_set_state(State.FAILED)
		return
	print("[update] diário da atualização anterior em quarentena: %s" % q)
	recovery_issue = ""
	_set_state(State.IDLE)
	check()


func _dir_writable(dir: String) -> bool:
	var probe := dir.path_join(".update-probe")
	var f := FileAccess.open(probe, FileAccess.WRITE)
	if f == null:
		return false
	f.close()
	DirAccess.remove_absolute(probe)
	return true


func _new_http() -> void:
	if _http:
		_http.cancel_request()
		_http.queue_free()
	_http = HTTPRequest.new()
	_http.use_threads = true
	add_child(_http)


func _fail(msg: String) -> void:
	error = msg
	printerr("[update] " + msg)
	_release_lock()
	_set_state(State.FAILED)


func _release_lock() -> void:
	if not _lock.is_empty():
		INSTALLER.release_lock(OS.get_executable_path().get_base_dir(), _lock)
		_lock = {}


func _set_state(s: State) -> void:
	state = s
	state_changed.emit(s)


# ---------------------------------------------------------------- aviso durante a partida
## O menu principal tem o próprio aviso; nas outras cenas aparece este, no topo da tela.
func _on_state_for_toast(s: int) -> void:
	if s != State.AVAILABLE:
		_hide_toast()
		return
	var scene := get_tree().current_scene
	if scene == null or scene.scene_file_path == ProjectSettings.get_setting("application/run/main_scene", ""):
		return
	if repair_needed:
		_show_toast("Faltam arquivos do jogo (v%s).
Aperte Esc e escolha \"Atualizar agora\" para baixá-los — o jogo salva e reabre sozinho." % latest_version)
		return
	_show_toast("Nova versão disponível: v%s (você tem v%s).
Aperte Esc e escolha \"Atualizar agora\" — o jogo salva e reabre sozinho." 		% [latest_version, current_version()])


func _show_toast(text: String) -> void:
	if _toast == null:
		_toast = CanvasLayer.new()
		_toast.layer = 90
		add_child(_toast)
		var root := Control.new()
		root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		root.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.theme = UITheme.get_theme()
		_toast.add_child(root)
		var box := PanelContainer.new()
		box.add_theme_stylebox_override("panel", UITheme.kit_panel(14))
		box.anchor_left = 0.5
		box.anchor_right = 0.5
		box.offset_top = 18
		box.grow_horizontal = Control.GROW_DIRECTION_BOTH
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(box)
		_toast_label = UITheme.label("", 18)
		_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(_toast_label)
	_toast_label.text = text
	var box := _toast_label.get_parent() as Control
	box.modulate.a = 1.0
	_toast.visible = true
	if _toast_tween:
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(TOAST_TIME)
	_toast_tween.tween_property(box, "modulate:a", 0.0, 1.0)
	_toast_tween.tween_callback(func() -> void: _toast.visible = false)


func _hide_toast() -> void:
	if _toast_tween:
		_toast_tween.kill()
	if _toast:
		_toast.visible = false

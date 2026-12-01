#!/usr/bin/env bash
# Overlay do Terrain3D 1.1.0 OFICIAL num projeto que ainda não tem o addon: usado só pela validação de pacote
# dos Pull Requests (.github/workflows/deploy.yml, job package-pr), para exportar, empacotar e ligar no Windows
# o exe JUNTO com a DLL real antes de o addon entrar no main (Release B). Nunca é usado na publicação.
#
#   tools/release/terrain3d_overlay.sh <pasta do projeto> <pasta de trabalho, fora do projeto>
#   T3D_ZIP=<arquivo>  usa um zip já baixado (testes locais); é conferido exatamente como o baixado.
#   tools/release/terrain3d_overlay.sh --verify <pasta do projeto>
#                      quando o addon já está no repositório (Release B): não baixa nem copia nada, só confere
#                      o addons/terrain_3d do projeto contra os mesmos hashes fixados abaixo.
#
# Procedência (auditoria da Etapa 2C, 01/12/2026): release v1.1.0-stable de TokisanGames/Terrain3D (MIT), o
# asset que o GitHub registra com este SHA-256. A DLL Windows, a .so Linux e a árvore inteira abaixo (175
# arquivos, sem csharp/) são idênticas às do addon da integração (integration/valdoria-world), que é o que
# a Release B vai publicar. A release NÃO é imutável (o asset já foi trocado uma vez): por isso tudo é
# conferido por hash, e qualquer diferença aborta antes de copiar qualquer arquivo para o projeto.
#
# Ordem: baixa para fora do projeto → confere o SHA-256 do zip (aborta se não bater, sem extrair) → confere a
# lista de entradas (só arquivos comuns, sem caminho absoluto, "..", "\" ou link) → extrai SÓ
# addons/terrain_3d/ (menos csharp/; demo/ e o resto do zip ficam de fora) numa pasta temporária → confere
# a quantidade de arquivos, o hash da árvore, da DLL Windows e da .so Linux, o LICENSE.txt e a versão do
# plugin.cfg → só então copia para <projeto>/addons/terrain_3d (que não pode existir antes).
set -euo pipefail

URL="https://github.com/TokisanGames/Terrain3D/releases/download/v1.1.0-stable/Terrain3D_v1.1.0-stable.zip"
ZIP_SHA="51b78bc758f5759cbc8eaaab14e5cf4e8661717e265fdd760f5abf945f15b243"
ZIP_MAX=100000000   # bytes; o zip oficial tem 45.665.295
DLL="bin/libterrain.windows.release.x86_64.dll"
DLL_SHA="7ada91d28444a6cdb23f79b70f0461a9ffb62f345af79a1df7b9a4d47be8ef92"
SO="bin/libterrain.linux.release.x86_64.so"
SO_SHA="cfa04d936965e8874f4487129416e806090f98e2bb9bb49d13b20942545a5fe7"
PREFIX="addons/terrain_3d/"
SKIP="addons/terrain_3d/csharp/"   # bindings C#: o projeto é só GDScript e a integração não os tem
FILES=175
# sha256 da lista "sha256␠␠./caminho" de todos os arquivos extraídos, em ordem (LC_ALL=C)
TREE_SHA="181d5ae1e61033e2c0f4eaa5164c18058f382937841a0447f5740a7bb955b405"

die() { echo "::error::terrain3d-overlay: $*"; exit 1; }
sha() { sha256sum "$1" | cut -c1-64; }
tree_sha() { # pasta → hash da árvore (a saída do sha256sum é normalizada: o Windows marca binário com "*")
	(cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum \
		| sed -E 's/^([0-9a-f]{64}) [ *]/\1  /') | sha256sum | cut -c1-64
}
# confere uma pasta addons/terrain_3d contra o oficial fixado: quantidade de arquivos, sem csharp/ nem link,
# hash da árvore, DLL Windows, .so Linux, LICENSE.txt (MIT), plugin.cfg 1.1.0 e terrain.gdextension
check_addon() {
	local src=$1 n t
	[ -d "$src" ] || die "pasta do addon ausente: $src"
	[ -z "$(find "$src" -type l)" ] || die "o addon em $src tem link simbólico"
	[ -z "$(find "$src" -path '*/csharp*')" ] || die "o addon em $src não devia ter csharp/"
	n=$(find "$src" -type f | wc -l)
	[ "$n" -eq "$FILES" ] || die "o addon em $src tem $n arquivos; esperado $FILES"
	t=$(tree_sha "$src")
	[ "$t" = "$TREE_SHA" ] || die "hash da árvore do addon diferente: $t (esperado $TREE_SHA)"
	[ "$(sha "$src/$DLL")" = "$DLL_SHA" ] || die "SHA-256 da DLL Windows diferente: $(sha "$src/$DLL")"
	[ "$(sha "$src/$SO")" = "$SO_SHA" ] || die "SHA-256 da biblioteca Linux diferente: $(sha "$src/$SO")"
	[ -s "$src/LICENSE.txt" ] && grep -q "MIT License" "$src/LICENSE.txt" || die "falta o LICENSE.txt (MIT) do addon"
	grep -qx 'version="1.1.0"' "$src/plugin.cfg" || die "plugin.cfg não é da versão 1.1.0"
	[ -s "$src/terrain.gdextension" ] || die "falta terrain.gdextension"
}

# Modo --verify (Release B, o addon já está no repositório): confere o addons/terrain_3d do projeto contra o
# mesmo oficial fixado acima, sem baixar nem copiar nada. Usado pelo package-pr e pelo export.
if [ "${1:-}" = "--verify" ]; then
	[ $# -eq 2 ] || die "uso: $0 --verify <pasta do projeto>"
	[ -f "$2/project.godot" ] || die "$2 não é um projeto Godot (falta project.godot)"
	check_addon "$2/addons/terrain_3d"
	echo "terrain3d-overlay: addons/terrain_3d do projeto confere com o Terrain3D 1.1.0 oficial ($FILES arquivos, árvore $TREE_SHA)"
	echo "terrain3d-overlay: $DLL sha256 $DLL_SHA"
	echo "terrain3d-overlay: $SO sha256 $SO_SHA"
	exit 0
fi

[ $# -eq 2 ] || die "uso: $0 <pasta do projeto> <pasta de trabalho>"
[ -f "$1/project.godot" ] || die "$1 não é um projeto Godot (falta project.godot)"
proj=$(cd "$1" && pwd -P)
mkdir -p "$2"
work=$(cd "$2" && pwd -P)
case "$work/" in "$proj/"*) die "a pasta de trabalho ($work) não pode ficar dentro do projeto";; esac
dest="$proj/addons/terrain_3d"
[ ! -e "$dest" ] || die "o projeto já tem addons/terrain_3d: o overlay não sobrescreve nada"

# 1. baixar (ou usar o zip local) e conferir o hash ANTES de abrir o zip
zip="$work/Terrain3D_v1.1.0-stable.zip"
if [ -n "${T3D_ZIP:-}" ]; then
	echo "terrain3d-overlay: usando o zip local $T3D_ZIP"
	cp -f "$T3D_ZIP" "$zip"
else
	echo "terrain3d-overlay: baixando $URL"
	curl -sS --fail --location --proto '=https' --proto-redir '=https' --tlsv1.2 --retry 3 \
		--max-filesize "$ZIP_MAX" -o "$zip" "$URL" || die "o download falhou"
fi
got=$(sha "$zip")
[ "$got" = "$ZIP_SHA" ] || die "SHA-256 do zip diferente do fixado: $got (esperado $ZIP_SHA). Nada foi extraído."
echo "terrain3d-overlay: zip ok ($(stat -c %s "$zip") bytes, sha256 $got)"

# 2. conferir as entradas: só arquivos/pastas comuns, nomes relativos e sem ".." nem "\"
if zipinfo "$zip" | awk 'NR > 2 && /^[^-d]/ && !/^[0-9]+ files?,/' | grep -q .; then
	die "o zip tem entradas que não são arquivos comuns (link simbólico ou especial)"
fi
while IFS= read -r e; do
	case "$e" in
		/*|*\\*|..|../*|*/..|*/../*) die "entrada insegura no zip: $e";;
	esac
done < <(zipinfo -1 "$zip")
# a lista exata do que sai do zip: os arquivos de addons/terrain_3d/ fora de csharp/. Os nomes vão para o
# unzip um a um (sem curinga: o "*" do unzip muda de comportamento entre builds), então não podem ter
# caracteres que o unzip trata como curinga.
pick=()
while IFS= read -r e; do
	case "$e" in "$SKIP"*|*/) continue;; "$PREFIX"*) ;; *) continue;; esac
	case "$e" in *[][*?]*) die "nome com caractere de curinga no zip: $e";; esac
	pick+=("$e")
done < <(zipinfo -1 "$zip")
[ "${#pick[@]}" -eq "$FILES" ] || die "o zip tem ${#pick[@]} arquivos em $PREFIX (sem csharp/); esperado $FILES"

# 3. extrair só esses arquivos numa pasta temporária fora do projeto
stage="$work/stage"
rm -rf "$stage"
mkdir -p "$stage"
unzip -q "$zip" "${pick[@]}" -d "$stage"
[ "$(ls -A "$stage")" = "addons" ] && [ "$(ls -A "$stage/addons")" = "terrain_3d" ] \
	|| die "a extração criou algo fora de addons/terrain_3d"
src="$stage/addons/terrain_3d"
[ -z "$(find "$stage" -type l)" ] || die "a extração criou link simbólico"

# 4. conferir o conteúdo extraído (quantidade, csharp/, árvore, DLL, .so, licença, versão)
check_addon "$src"

# 5. copiar para o projeto e conferir de novo onde ficou
mkdir -p "$proj/addons"
cp -R "$src" "$dest"
[ "$(tree_sha "$dest")" = "$TREE_SHA" ] || die "a cópia em $dest não confere com a árvore extraída"
echo "terrain3d-overlay: addons/terrain_3d instalado ($FILES arquivos, árvore $TREE_SHA)"
echo "terrain3d-overlay: $DLL sha256 $DLL_SHA ($(stat -c %s "$dest/$DLL") bytes)"
echo "terrain3d-overlay: $SO sha256 $SO_SHA"
echo "terrain3d-overlay: LICENSE.txt presente; plugin.cfg versão 1.1.0"

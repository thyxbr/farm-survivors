#!/usr/bin/env bash
# Confere os dados do terreno do continente (scenes/continente/terrain/) contra o manifesto versionado
# terrain_manifest.sha256, no formato de saída do sha256sum, uma entrada por linha:
#   <64 hex>  <caminho>     (modo texto)
#   <64 hex> *<caminho>     (modo binário, o padrão do sha256sum no Windows)
# Caminhos relativos a scenes/continente/terrain/, com "/"; só são aceitos heightmap.vhm e
# terrain_data_512/<nome>.res (nomes com espaço são aceitos). Linhas vazias são ignoradas; comentários não fazem
# parte do formato e são recusados. A última linha não precisa terminar em quebra de linha; CRLF é aceito.
# Confere:
#   - cada arquivo do manifesto existe, é um arquivo comum (não link), não é ponteiro do Git LFS e tem o SHA-256 dele;
#   - terrain_data_512/ tem exatamente os arquivos do manifesto: arquivo a mais, subpasta ou link faz falhar
#     (o Terrain3D carregaria uma região que ninguém conferiu); .res/.vhm soltos na pasta do terreno também.
# Uso (na raiz do repositório):  bash tools/check_terrain_data.sh
# Saída: 0 tudo confere; 1 dados não conferem (falta, sobra, ponteiro, hash diferente);
#        2 manifesto ausente, vazio ou malformado (nada foi conferido).
set -u
export LC_ALL=C
DIR="scenes/continente/terrain"
REG="terrain_data_512"
MAN="$DIR/terrain_manifest.sha256"
LFS_SPEC='version https://git-lfs.github.com/spec/'
RE_LINE='^([0-9a-fA-F]{64}) ([ *])(.+)$'
RE_REGION="^$REG/[^/]+\\.res\$"

if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo "[terreno] precisa de bash 4 ou mais novo" >&2; exit 2
fi
bad_manifest() { echo "[terreno] MANIFESTO INVÁLIDO: $*" >&2; echo "[terreno] FALHOU (nada foi conferido)" >&2; exit 2; }

[ -d "$DIR" ] || bad_manifest "pasta do terreno ausente: $DIR (rode na raiz do repositório)"
[ -f "$MAN" ] || bad_manifest "manifesto ausente: $MAN"

# 1) lê e valida o manifesto inteiro antes de conferir qualquer arquivo
declare -A want=()     # caminho relativo -> sha256 esperado
order=()
lineno=0
while IFS= read -r line || [ -n "$line" ]; do   # o "|| [ -n ]" lê a última linha sem quebra de linha
  lineno=$((lineno + 1))
  line=${line%$'\r'}
  [[ "$line" =~ ^[[:space:]]*$ ]] && continue
  if [ "$lineno" -eq 1 ] && [[ "$line" == "$LFS_SPEC"* ]]; then
    bad_manifest "$MAN é um ponteiro do Git LFS"
  fi
  [[ "$line" =~ $RE_LINE ]] ||
    bad_manifest "linha $lineno fora do formato '<sha256>  <arquivo>' ou '<sha256> *<arquivo>': $line"
  sum=${BASH_REMATCH[1],,}
  rel=${BASH_REMATCH[3]}
  case "$rel" in
    *\\*) bad_manifest "linha $lineno: use '/' nos caminhos (sem '\\'): $rel" ;;
    /*|[A-Za-z]:*) bad_manifest "linha $lineno: caminho absoluto (use relativo a $DIR): $rel" ;;
  esac
  case "/$rel/" in
    *//*|*/./*|*/../*) bad_manifest "linha $lineno: caminho com componente vazio, '.' ou '..': $rel" ;;
  esac
  if [ "$rel" != "heightmap.vhm" ] && ! [[ "$rel" =~ $RE_REGION ]]; then
    bad_manifest "linha $lineno: caminho inesperado (só heightmap.vhm e $REG/<nome>.res): $rel"
  fi
  [ -z "${want[$rel]+x}" ] || bad_manifest "linha $lineno: arquivo repetido: $rel"
  want[$rel]=$sum
  order+=("$rel")
done < "$MAN"
[ "${#order[@]}" -gt 0 ] || bad_manifest "manifesto vazio: $MAN"
[ -n "${want[heightmap.vhm]+x}" ] || bad_manifest "manifesto sem heightmap.vhm (o servidor depende dele)"

fail=0
pointers=0
# 2) cada arquivo do manifesto
for rel in "${order[@]}"; do
  f="$DIR/$rel"
  if [ -L "$f" ]; then
    echo "[terreno] LINK SIMBÓLICO (esperado arquivo comum): $f" >&2; fail=1; continue
  fi
  if [ ! -f "$f" ]; then
    echo "[terreno] FALTA: $f" >&2; fail=1; continue
  fi
  if head -c 40 "$f" | grep -qF "$LFS_SPEC"; then
    echo "[terreno] PONTEIRO LFS (rode 'git lfs pull'): $f" >&2; fail=1; pointers=$((pointers + 1)); continue
  fi
  got=$(sha256sum < "$f") || { echo "[terreno] ERRO AO LER: $f" >&2; fail=1; continue; }
  got=${got%% *}
  if [ "$got" != "${want[$rel]}" ]; then
    echo "[terreno] HASH DIFERENTE: $f" >&2; fail=1
  fi
done

# 3) o conjunto real: nada em terrain_data_512/ além do manifesto, nem .res/.vhm soltos na pasta do terreno
#    (a pasta terrain_data/, geração antiga ignorada pelo git, não é lida pelo Terrain3D e não entra aqui)
extras=0
if [ -e "$DIR/$REG" ]; then
  while IFS= read -r -d '' p; do
    rel=${p#"$DIR/"}
    if [ -d "$p" ] && [ ! -L "$p" ]; then
      echo "[terreno] SUBPASTA INESPERADA: $p" >&2; fail=1; extras=$((extras + 1)); continue
    fi
    if [ -z "${want[$rel]+x}" ]; then
      echo "[terreno] ARQUIVO FORA DO MANIFESTO: $p" >&2; fail=1; extras=$((extras + 1))
    fi
  done < <(find "$DIR/$REG" -mindepth 1 -print0)
fi
while IFS= read -r -d '' p; do
  rel=${p#"$DIR/"}
  if [ -z "${want[$rel]+x}" ]; then
    echo "[terreno] ARQUIVO FORA DO MANIFESTO: $p" >&2; fail=1; extras=$((extras + 1))
  fi
done < <(find "$DIR" -mindepth 1 -maxdepth 1 \( -name '*.res' -o -name '*.vhm' \) -print0)

n=${#order[@]}
if [ "$fail" -eq 0 ]; then
  echo "[terreno] ok: $n arquivos conferem com $MAN e $DIR/$REG não tem nada a mais"
else
  [ "$pointers" -gt 0 ] && echo "[terreno] $pointers ponteiro(s) do Git LFS: instale o git-lfs e rode 'git lfs pull'" >&2
  [ "$extras" -gt 0 ] && echo "[terreno] $extras item(ns) fora do manifesto: apague-os ou regenere o manifesto" >&2
  echo "[terreno] FALHOU" >&2
fi
exit "$fail"

#!/usr/bin/env bash

set -u
set -o pipefail

usage() {
  printf 'Uso: %s ARQUIVO.docx [DIRETORIO_RESULTADOS]\n' "$0" >&2
  exit 2
}

[[ $# -ge 1 && $# -le 2 ]] || usage

evidence=$1
[[ -f "$evidence" ]] || { printf 'Arquivo não encontrado: %s\n' "$evidence" >&2; exit 1; }

results_dir=${2:-./resultados_triagem}
mkdir -p "$results_dir" || exit 1

for required in shasum file unzip grep awk sed; do
  command -v "$required" >/dev/null 2>&1 || {
    printf 'Ferramenta obrigatória ausente: %s\n' "$required" >&2
    exit 1
  }
done

timestamp=$(date '+%Y%m%d_%H%M%S')
base_name=$(basename "$evidence")
safe_name=$(printf '%s' "$base_name" | sed 's/[^[:alnum:]._-]/_/g')
report="$results_dir/Triagem_${safe_name}_${timestamp}.txt"
temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/triagem_docx.XXXXXX") || exit 1
trap 'rm -rf "$temp_dir"' EXIT HUP INT TERM

sha_before=$(shasum -a 256 "$evidence" | awk '{print $1}')

{
  printf 'TRIAGEM ESTÁTICA DE DOCUMENTO DOCX\n'
  printf '===================================\n\n'
  printf 'Arquivo: %s\n' "$evidence"
  printf 'Nome: %s\n' "$base_name"
  printf 'Início: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z %z')"
  printf 'SHA-256 inicial: %s\n\n' "$sha_before"

  printf '[1] AMBIENTE\n'
  if command -v sw_vers >/dev/null 2>&1; then
    sw_vers
  else
    uname -a
  fi
  printf '\n'

  printf '[2] IDENTIFICAÇÃO DO TIPO\n'
  file "$evidence"
  printf '\n'

  printf '[3] ATRIBUTOS DO SISTEMA DE ARQUIVOS\n'
  if [[ $(uname -s) == Darwin ]]; then
    stat -x "$evidence"
  else
    stat "$evidence"
  fi
  printf '\n'

  printf '[4] METADADOS DO SISTEMA OPERACIONAL\n'
  if command -v mdls >/dev/null 2>&1; then
    mdls "$evidence"
  else
    printf 'mdls não disponível neste ambiente.\n'
  fi
  printf '\n'
  if command -v xattr >/dev/null 2>&1; then
    printf 'Atributos estendidos:\n'
    xattr -l "$evidence" 2>&1 || true
  else
    printf 'xattr não disponível neste ambiente.\n'
  fi
  printf '\n'

  printf '[5] TESTE E INVENTÁRIO DO PACOTE\n'
  unzip -t "$evidence" 2>&1
  printf '\n'
  unzip -l "$evidence" 2>&1
  printf '\n'

  package_list=$(unzip -Z1 "$evidence" 2>/dev/null || true)
  printf '[6] INDICADORES ESTRUTURAIS\n'
  if printf '%s\n' "$package_list" | grep -Eq '(^|/)vbaProject\.bin$'; then
    printf 'ALERTA: componente VBA encontrado.\n'
  else
    printf 'Nenhum vbaProject.bin encontrado no inventário.\n'
  fi
  if printf '%s\n' "$package_list" | grep -Eq '^word/embeddings/'; then
    printf 'ALERTA: pasta de objetos incorporados encontrada.\n'
  else
    printf 'Nenhuma pasta word/embeddings encontrada.\n'
  fi
  if printf '%s\n' "$package_list" | grep -Eq '^word/comments.*\.xml$'; then
    printf 'Componente de comentários encontrado.\n'
  else
    printf 'Nenhum componente de comentários encontrado.\n'
  fi
  printf '\n'

  printf '[7] PROPRIEDADES INTERNAS — core.xml\n'
  if command -v xmllint >/dev/null 2>&1; then
    unzip -p "$evidence" docProps/core.xml 2>/dev/null | xmllint --format - 2>/dev/null || true
  else
    unzip -p "$evidence" docProps/core.xml 2>/dev/null || true
  fi
  printf '\n\n'

  printf '[8] PROPRIEDADES INTERNAS — app.xml\n'
  if command -v xmllint >/dev/null 2>&1; then
    unzip -p "$evidence" docProps/app.xml 2>/dev/null | xmllint --format - 2>/dev/null || true
  else
    unzip -p "$evidence" docProps/app.xml 2>/dev/null || true
  fi
  printf '\n\n'

  printf '[9] RELAÇÕES EXTERNAS\n'
  found_external=0
  : > "$temp_dir/external_targets.txt"
  while IFS= read -r rel_file; do
    [[ -n "$rel_file" ]] || continue
    unzip -p "$evidence" "$rel_file" > "$temp_dir/relationships.xml" 2>/dev/null || continue
    if grep -q 'TargetMode="External"' "$temp_dir/relationships.xml"; then
      found_external=1
      printf 'Componente: %s\n' "$rel_file"
      grep -o 'Relationship[^>]*Target="[^"]*"[^>]*TargetMode="External"' "$temp_dir/relationships.xml" \
        | sed 's/.*Target="\([^"]*\)".*/\1/' >> "$temp_dir/external_targets.txt" || true
      if command -v xmllint >/dev/null 2>&1; then
        xmllint --xpath '//*[local-name()="Relationship" and @TargetMode="External"]' "$temp_dir/relationships.xml" 2>/dev/null || true
        printf '\n'
      else
        grep -o 'Relationship[^>]*TargetMode="External"[^>]*' "$temp_dir/relationships.xml" || true
      fi
    fi
  done < <(printf '%s\n' "$package_list" | grep '_rels/.*\.rels$' || true)
  [[ $found_external -eq 1 ]] || printf 'Nenhuma relação externa declarada foi encontrada.\n'
  printf '\n'

  printf '[10] TEXTO VISÍVEL EXTRAÍDO DO XML\n'
  unzip -p "$evidence" word/document.xml > "$temp_dir/document.xml" 2>/dev/null || true
  if [[ -s "$temp_dir/document.xml" ]]; then
    sed 's#</w:t>#</w:t>\n#g' "$temp_dir/document.xml" \
      | sed -n 's#.*<w:t[^>]*>\(.*\)</w:t>.*#\1#p' \
      | tee "$temp_dir/visible_text.txt"
  else
    printf 'word/document.xml não encontrado.\n'
  fi
  printf '\n'

  printf '[10A] COMPARAÇÃO ENTRE URL VISÍVEL E DESTINO EXTERNO\n'
  if [[ -s "$temp_dir/visible_text.txt" && -s "$temp_dir/external_targets.txt" ]]; then
    grep -Eo 'https?://[^[:space:]<]+' "$temp_dir/visible_text.txt" \
      | sort -u > "$temp_dir/visible_urls.txt" || true
    while IFS= read -r visible_url; do
      [[ -n "$visible_url" ]] || continue
      printf 'URL visível: %s\n' "$visible_url"
      if grep -Fxq "$visible_url" "$temp_dir/external_targets.txt"; then
        printf 'Correspondência: existe destino externo idêntico.\n'
      else
        printf 'ALERTA: nenhum destino externo idêntico foi encontrado para esta URL visível.\n'
      fi
    done < "$temp_dir/visible_urls.txt"
    printf 'Destinos externos declarados:\n'
    sed 's/^/- /' "$temp_dir/external_targets.txt"
  else
    printf 'Comparação não realizada: URL visível ou destino externo não identificado.\n'
  fi
  printf '\n'

  printf '[11] TEXTO OCULTO E MARCAS DE REVISÃO\n'
  if grep -q '<w:vanish' "$temp_dir/document.xml" 2>/dev/null; then
    printf 'ALERTA: propriedade w:vanish encontrada; revisar o XML manualmente.\n'
  else
    printf 'Propriedade w:vanish não encontrada no corpo principal.\n'
  fi
  if grep -Eq '<w:(ins|del|commentRangeStart)' "$temp_dir/document.xml" 2>/dev/null; then
    printf 'Marcas de revisão ou comentário encontradas; revisar manualmente.\n'
  else
    printf 'Marcas de inserção, exclusão ou comentário não encontradas no corpo principal.\n'
  fi
  printf '\n'

  printf '[12] TRIAGEM ANTIMALWARE\n'
  if command -v clamscan >/dev/null 2>&1; then
    clamscan "$evidence" 2>&1 || true
  else
    printf 'clamscan não disponível; varredura antimalware não executada.\n'
  fi
  printf '\n'

  sha_after=$(shasum -a 256 "$evidence" | awk '{print $1}')
  printf '[13] VERIFICAÇÃO FINAL DE INTEGRIDADE\n'
  printf 'SHA-256 final: %s\n' "$sha_after"
  if [[ "$sha_before" == "$sha_after" ]]; then
    printf 'Resultado: hash inicial e final coincidem.\n'
  else
    printf 'ALERTA: hash inicial e final divergem. Interromper e investigar.\n'
  fi
  printf 'Fim: %s\n\n' "$(date '+%Y-%m-%d %H:%M:%S %Z %z')"

  printf 'LIMITES\n'
  printf 'Este relatório é uma triagem automatizada. Ausência de alerta não certifica autenticidade, autoria ou ausência de malware. Relações, metadados e textos destacados exigem interpretação e, quando pertinente, validação manual.\n'
} > "$report"

printf 'Triagem concluída.\nRelatório: %s\n' "$report"

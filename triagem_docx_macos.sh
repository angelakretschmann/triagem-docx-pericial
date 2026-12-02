#!/usr/bin/env bash
#
# triagem_docx_macos.sh — Triagem estática de DOCX para perícia digital
# Versão 1.1 · Ângela Kretschmann · Licença MIT
# https://github.com/angelakretschmann/triagem-docx-pericial
#
# Trabalha somente sobre CÓPIA DE TRABALHO. Não acessa links.
# Alertas indicam pontos para revisão humana; ausência de alerta não
# certifica autenticidade, autoria ou ausência de malware.

set -u
set -o pipefail

VERSAO='1.1'

usage() {
  printf 'Uso: %s ARQUIVO.docx [DIRETORIO_RESULTADOS]\n' "$0" >&2
  exit 2
}

[[ $# -ge 1 && $# -le 2 ]] || usage

evidence=$1
[[ -f "$evidence" ]] || { printf 'Arquivo não encontrado: %s\n' "$evidence" >&2; exit 1; }

results_dir=${2:-./resultados_triagem}
mkdir -p "$results_dir" || exit 1

for required in shasum file unzip grep awk sed sort tr; do
  command -v "$required" >/dev/null 2>&1 || {
    printf 'Ferramenta obrigatória ausente: %s\n' "$required" >&2
    exit 1
  }
done

has_xslt=0
command -v xsltproc >/dev/null 2>&1 && has_xslt=1
has_xmllint=0
command -v xmllint >/dev/null 2>&1 && has_xmllint=1

timestamp=$(date '+%Y%m%d_%H%M%S')
base_name=$(basename "$evidence")
safe_name=$(printf '%s' "$base_name" | sed 's/[^[:alnum:]._-]/_/g')
report="$results_dir/Triagem_${safe_name}_${timestamp}.txt"
temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/triagem_docx.XXXXXX") || exit 1
trap 'rm -rf "$temp_dir"' EXIT HUP INT TERM

tool_hash=$(shasum -a 256 "$0" 2>/dev/null | awk '{print $1}')
sha_before=$(shasum -a 256 "$evidence" | awk '{print $1}')

# ---------------------------------------------------------------------------
# Folha XSLT usada para ler o XML do Word sem depender de expressões
# regulares: separa texto visível e oculto por parágrafo, decodifica
# entidades (&amp; etc.), reúne trechos de um mesmo link divididos em vários
# "runs" e lista hiperlinks, campos HYPERLINK e relações.
# ---------------------------------------------------------------------------
cat > "$temp_dir/ooxml.xsl" <<'XSL'
<xsl:stylesheet version="1.0"
  xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
  xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
  xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  xmlns:pr="http://schemas.openxmlformats.org/package/2006/relationships">
  <xsl:output method="text" encoding="UTF-8"/>
  <xsl:param name="mode" select="'visible'"/>
  <xsl:param name="hs" select="'|'"/>

  <xsl:template match="/">
    <xsl:choose>
      <xsl:when test="$mode='hiddenstyles'">
        <xsl:for-each select="//w:style[w:rPr/w:vanish[not(@w:val='0' or @w:val='false' or @w:val='off')]]">
          <xsl:value-of select="@w:styleId"/><xsl:text>|</xsl:text>
        </xsl:for-each>
      </xsl:when>
      <xsl:when test="$mode='rels'">
        <xsl:for-each select="//pr:Relationship">
          <xsl:value-of select="@Id"/><xsl:text>&#9;</xsl:text>
          <xsl:value-of select="@TargetMode"/><xsl:text>&#9;</xsl:text>
          <xsl:value-of select="@Target"/><xsl:text>&#10;</xsl:text>
        </xsl:for-each>
      </xsl:when>
      <xsl:when test="$mode='links'">
        <xsl:for-each select="//w:hyperlink">
          <xsl:text>HL&#9;</xsl:text><xsl:value-of select="@r:id"/>
          <xsl:text>&#9;</xsl:text><xsl:value-of select="@w:anchor"/>
          <xsl:text>&#9;</xsl:text>
          <xsl:for-each select=".//w:t"><xsl:value-of select="."/></xsl:for-each>
          <xsl:text>&#10;</xsl:text>
        </xsl:for-each>
        <xsl:for-each select="//w:fldSimple[contains(@w:instr,'HYPERLINK')]">
          <xsl:text>FLD&#9;</xsl:text><xsl:value-of select="normalize-space(@w:instr)"/><xsl:text>&#10;</xsl:text>
        </xsl:for-each>
        <xsl:for-each select="//w:p[w:r/w:instrText[contains(.,'HYPERLINK')]]">
          <xsl:text>FLD&#9;</xsl:text>
          <xsl:for-each select="w:r/w:instrText"><xsl:value-of select="."/></xsl:for-each>
          <xsl:text>&#10;</xsl:text>
        </xsl:for-each>
      </xsl:when>
      <xsl:otherwise>
        <xsl:for-each select="//w:p">
          <xsl:variable name="p" select="."/>
          <xsl:variable name="pstyle_hidden" select="contains($hs, concat('|', w:pPr/w:pStyle/@w:val, '|')) and boolean(w:pPr/w:pStyle)"/>
          <xsl:variable name="out">
            <xsl:for-each select=".//*[self::w:t or self::w:br or self::w:cr or self::w:tab][generate-id(ancestor::w:p[1]) = generate-id($p)]">
              <xsl:variable name="run" select="ancestor::w:r[1]"/>
              <xsl:variable name="v" select="$run/w:rPr/w:vanish"/>
              <xsl:variable name="direct" select="boolean($v) and not($v/@w:val='0' or $v/@w:val='false' or $v/@w:val='off')"/>
              <xsl:variable name="explicit_off" select="boolean($v) and ($v/@w:val='0' or $v/@w:val='false' or $v/@w:val='off')"/>
              <xsl:variable name="rstyle_hidden" select="boolean($run/w:rPr/w:rStyle) and contains($hs, concat('|', $run/w:rPr/w:rStyle/@w:val, '|'))"/>
              <xsl:variable name="hidden" select="$direct or (not($explicit_off) and ($rstyle_hidden or $pstyle_hidden))"/>
              <xsl:if test="($mode='visible' and not($hidden)) or ($mode='hidden' and $hidden)">
                <xsl:choose>
                  <xsl:when test="self::w:br or self::w:cr"><xsl:text>&#10;</xsl:text></xsl:when>
                  <xsl:when test="self::w:tab"><xsl:text>&#9;</xsl:text></xsl:when>
                  <xsl:otherwise><xsl:value-of select="."/></xsl:otherwise>
                </xsl:choose>
              </xsl:if>
            </xsl:for-each>
          </xsl:variable>
          <xsl:if test="string-length(normalize-space($out)) &gt; 0">
            <xsl:value-of select="$out"/><xsl:text>&#10;</xsl:text>
          </xsl:if>
        </xsl:for-each>
      </xsl:otherwise>
    </xsl:choose>
  </xsl:template>
</xsl:stylesheet>
XSL

xslt() { # xslt MODO ARQUIVO_XML [lista_estilos_ocultos]
  xsltproc --nonet --novalid --stringparam mode "$1" --stringparam hs "${3:-|}" \
    "$temp_dir/ooxml.xsl" "$2" 2>/dev/null
}

# Extrai o host de uma URL ou texto (minúsculas, sem esquema, porta ou caminho)
host_of() {
  printf '%s' "$1" | tr 'A-Z' 'a-z' \
    | sed -e 's|^[[:space:]]*||' -e 's|^[a-z][a-z0-9+.-]*://||' -e 's|^www\.||' \
          -e 's|[/?#:].*$||' -e 's|[[:space:]].*$||'
}

{
  printf 'TRIAGEM ESTÁTICA DE DOCUMENTO DOCX\n'
  printf '===================================\n\n'
  printf 'Arquivo: %s\n' "$evidence"
  printf 'Nome: %s\n' "$base_name"
  printf 'Início: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z %z')"
  printf 'SHA-256 inicial: %s\n' "$sha_before"
  printf 'Ferramenta: triagem_docx_macos.sh v%s · SHA-256 %s\n\n' "$VERSAO" "${tool_hash:-indisponível}"

  printf '[1] AMBIENTE\n'
  if command -v sw_vers >/dev/null 2>&1; then
    sw_vers
  else
    uname -a
  fi
  if [[ $has_xslt -eq 1 ]]; then
    printf 'Leitor XML: xsltproc (análise estrutural).\n'
  else
    printf 'AVISO: xsltproc indisponível; usando extração simplificada por expressões regulares (menos precisa).\n'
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
  if printf '%s\n' "$package_list" | grep -Eiq '(^|/)vbaProject\.bin$'; then
    printf 'ALERTA: componente VBA (macro) encontrado.\n'
  else
    printf 'Nenhum vbaProject.bin encontrado no inventário.\n'
  fi
  if printf '%s\n' "$package_list" | grep -Eq '^word/embeddings/'; then
    printf 'ALERTA: pasta de objetos incorporados encontrada:\n'
    printf '%s\n' "$package_list" | grep -E '^word/embeddings/' | sed 's/^/  - /'
  else
    printf 'Nenhuma pasta word/embeddings encontrada.\n'
  fi
  if printf '%s\n' "$package_list" | grep -Eq '^word/activeX/'; then
    printf 'ALERTA: controles ActiveX encontrados.\n'
  fi
  if printf '%s\n' "$package_list" | grep -Eq '^word/comments.*\.xml$'; then
    printf 'Componente de comentários encontrado.\n'
  else
    printf 'Nenhum componente de comentários encontrado.\n'
  fi
  printf '\n'

  printf '[7] PROPRIEDADES INTERNAS — core.xml\n'
  if [[ $has_xmllint -eq 1 ]]; then
    unzip -p "$evidence" docProps/core.xml 2>/dev/null | xmllint --format - 2>/dev/null || true
  else
    unzip -p "$evidence" docProps/core.xml 2>/dev/null || true
  fi
  printf '\n\n'

  printf '[8] PROPRIEDADES INTERNAS — app.xml\n'
  if [[ $has_xmllint -eq 1 ]]; then
    unzip -p "$evidence" docProps/app.xml 2>/dev/null | xmllint --format - 2>/dev/null || true
  else
    unzip -p "$evidence" docProps/app.xml 2>/dev/null || true
  fi
  printf '\n\n'

  # Partes de texto examinadas: corpo, cabeçalhos, rodapés, notas, comentários
  text_parts=$(printf '%s\n' "$package_list" \
    | grep -E '^word/(document|header[0-9]*|footer[0-9]*|footnotes|endnotes|comments)\.xml$' || true)

  hidden_styles='|'
  if [[ $has_xslt -eq 1 ]]; then
    unzip -p "$evidence" word/styles.xml > "$temp_dir/styles.xml" 2>/dev/null || true
    if [[ -s "$temp_dir/styles.xml" ]]; then
      hidden_styles="|$(xslt hiddenstyles "$temp_dir/styles.xml")"
    fi
  fi

  printf '[9] RELAÇÕES EXTERNAS\n'
  found_external=0
  : > "$temp_dir/external_targets.txt"
  while IFS= read -r rel_file; do
    [[ -n "$rel_file" ]] || continue
    unzip -p "$evidence" "$rel_file" > "$temp_dir/relationships.xml" 2>/dev/null || continue
    if [[ $has_xslt -eq 1 ]]; then
      xslt rels "$temp_dir/relationships.xml" | awk -F '\t' '$2=="External"{print $1"\t"$3}' > "$temp_dir/ext_part.txt"
    else
      grep -o '<Relationship [^>]*TargetMode="External"[^>]*>' "$temp_dir/relationships.xml" \
        | sed -n 's/.*Id="\([^"]*\)".*Target="\([^"]*\)".*/\1	\2/p' > "$temp_dir/ext_part.txt" || true
    fi
    if [[ -s "$temp_dir/ext_part.txt" ]]; then
      found_external=1
      printf 'Componente: %s\n' "$rel_file"
      sed 's/^\([^	]*\)	/  - [\1] /' "$temp_dir/ext_part.txt"
      cut -f2 "$temp_dir/ext_part.txt" >> "$temp_dir/external_targets.txt"
    fi
  done < <(printf '%s\n' "$package_list" | grep '_rels/.*\.rels$' || true)
  [[ $found_external -eq 1 ]] || printf 'Nenhuma relação externa declarada foi encontrada.\n'
  printf '\n'

  printf '[10] TEXTO VISÍVEL (exibido na leitura normal)\n'
  : > "$temp_dir/visible_text.txt"
  : > "$temp_dir/hidden_text.txt"
  : > "$temp_dir/links.txt"
  while IFS= read -r part; do
    [[ -n "$part" ]] || continue
    unzip -p "$evidence" "$part" > "$temp_dir/part.xml" 2>/dev/null || continue
    [[ -s "$temp_dir/part.xml" ]] || continue
    if [[ $has_xslt -eq 1 ]]; then
      xslt visible "$temp_dir/part.xml" "$hidden_styles" > "$temp_dir/vis.txt"
      xslt hidden "$temp_dir/part.xml" "$hidden_styles" > "$temp_dir/hid.txt"
      # hiperlinks: resolve r:id pelas relações da própria parte
      part_rels="word/_rels/$(basename "$part").rels"
      unzip -p "$evidence" "$part_rels" > "$temp_dir/part_rels.xml" 2>/dev/null || : > "$temp_dir/part_rels.xml"
      if [[ -s "$temp_dir/part_rels.xml" ]]; then
        xslt rels "$temp_dir/part_rels.xml" > "$temp_dir/part_rels.txt"
      else
        : > "$temp_dir/part_rels.txt"
      fi
      xslt links "$temp_dir/part.xml" | while IFS= read -r line; do
        kind=$(printf '%s' "$line" | cut -f1)
        if [[ $kind == HL ]]; then
          rid=$(printf '%s' "$line" | cut -f2)
          anchor=$(printf '%s' "$line" | cut -f3)
          shown=$(printf '%s' "$line" | cut -f4-)
          target=''
          [[ -n "$rid" ]] && target=$(awk -F '\t' -v id="$rid" '$1==id{print $3; exit}' "$temp_dir/part_rels.txt")
          [[ -z "$target" && -n "$anchor" ]] && target="#$anchor (âncora interna)"
          printf '%s\037%s\037%s\n' "$part" "$shown" "$target"
        else
          url=$(printf '%s' "$line" | cut -f2- | sed -n 's/.*HYPERLINK[[:space:]]*"\([^"]*\)".*/\1/p')
          [[ -n "$url" ]] && printf '%s\037%s\037%s\n' "$part" '(campo HYPERLINK)' "$url"
        fi
      done >> "$temp_dir/links.txt"
    else
      sed 's#</w:t>#</w:t>\
#g' "$temp_dir/part.xml" | sed -n 's#.*<w:t[^>]*>\(.*\)</w:t>.*#\1#p' > "$temp_dir/vis.txt"
      : > "$temp_dir/hid.txt"
    fi
    if [[ -s "$temp_dir/vis.txt" ]]; then
      [[ $part == word/document.xml ]] || printf -- '--- %s ---\n' "$part" >> "$temp_dir/visible_text.txt"
      cat "$temp_dir/vis.txt" >> "$temp_dir/visible_text.txt"
    fi
    if [[ -s "$temp_dir/hid.txt" ]]; then
      printf -- '--- %s ---\n' "$part" >> "$temp_dir/hidden_text.txt"
      cat "$temp_dir/hid.txt" >> "$temp_dir/hidden_text.txt"
    fi
  done < <(printf '%s\n' "$text_parts" | sort)
  if [[ -s "$temp_dir/visible_text.txt" ]]; then
    cat "$temp_dir/visible_text.txt"
  else
    printf 'Nenhum texto encontrado.\n'
  fi
  printf '\n'

  printf '[10A] HIPERLINKS — TEXTO EXIBIDO × DESTINO REAL\n'
  if [[ $has_xslt -eq 0 ]]; then
    printf 'Não realizado: requer xsltproc.\n'
  elif [[ -s "$temp_dir/links.txt" ]]; then
    while IFS=$'\037' read -r part shown target; do
      printf 'Parte: %s\n  Texto exibido: %s\n  Destino:       %s\n' "$part" "$shown" "${target:-(não resolvido)}"
      sh=$(host_of "$shown")
      th=$(host_of "$target")
      if printf '%s' "$target" | grep -iq '^mailto:'; then
        shown_mail=$(printf '%s' "$shown" | tr 'A-Z' 'a-z' | sed 's/^mailto://; s/^[[:space:]]*//; s/[[:space:]]*$//')
        target_mail=$(printf '%s' "$target" | tr 'A-Z' 'a-z' | sed 's/^mailto://; s/?.*$//')
        if printf '%s' "$shown_mail" | grep -q '@' && [[ "$shown_mail" != "$target_mail" ]]; then
          printf '  ALERTA: o texto exibe o e-mail "%s", mas o link envia para "%s".\n' "$shown_mail" "$target_mail"
        else
          printf '  Link de e-mail; endereço exibido e destino coincidem ou texto não é e-mail.\n'
        fi
      elif printf '%s' "$sh" | grep -Eq '^[a-z0-9-]+(\.[a-z0-9-]+)+$'; then
        if [[ -n "$th" && "$sh" != "$th" ]]; then
          printf '  ALERTA: o texto exibe o domínio "%s", mas o link leva a "%s".\n' "$sh" "$th"
        else
          printf '  Domínio exibido e domínio de destino coincidem.\n'
        fi
      else
        printf '  Texto exibido não é endereço; conferir se o destino é compatível com o contexto.\n'
      fi
    done < "$temp_dir/links.txt"
  else
    printf 'Nenhum hiperlink encontrado nas partes de texto.\n'
  fi
  printf '\n'

  printf '[10B] URLs ESCRITAS NO TEXTO × DESTINOS EXTERNOS DECLARADOS\n'
  if [[ -s "$temp_dir/visible_text.txt" && -s "$temp_dir/external_targets.txt" ]]; then
    grep -Eo 'https?://[^[:space:]<>"]+' "$temp_dir/visible_text.txt" \
      | sed 's/[.,;:)]*$//' | sort -u > "$temp_dir/visible_urls.txt" || true
    if [[ -s "$temp_dir/visible_urls.txt" ]]; then
      while IFS= read -r visible_url; do
        [[ -n "$visible_url" ]] || continue
        printf 'URL visível: %s\n' "$visible_url"
        if grep -Fxq "$visible_url" "$temp_dir/external_targets.txt"; then
          printf 'Correspondência: existe destino externo idêntico.\n'
        else
          printf 'Observação: não há link com destino idêntico a esta URL (pode ser apenas texto; se ela for um link, ver 10A).\n'
        fi
      done < "$temp_dir/visible_urls.txt"
    else
      printf 'Nenhuma URL escrita no texto visível.\n'
    fi
    printf 'Destinos externos declarados:\n'
    sort -u "$temp_dir/external_targets.txt" | sed 's/^/- /'
  else
    printf 'Comparação não realizada: URL visível ou destino externo não identificado.\n'
  fi
  printf '\n'

  printf '[11] TEXTO OCULTO E MARCAS DE REVISÃO\n'
  vanish_parts=''
  while IFS= read -r part; do
    [[ -n "$part" ]] || continue
    if unzip -p "$evidence" "$part" 2>/dev/null | grep -q '<w:vanish'; then
      vanish_parts="$vanish_parts $part"
    fi
  done < <(printf '%s\n' "$text_parts")
  if [[ -n "$vanish_parts" ]]; then
    printf 'ALERTA: propriedade w:vanish encontrada em:%s\n' "$vanish_parts"
  else
    printf 'Propriedade w:vanish não encontrada nas partes de texto.\n'
  fi
  if [[ "$hidden_styles" != '|' ]]; then
    printf 'ALERTA: estilos que ocultam texto definidos em styles.xml: %s\n' "$(printf '%s' "$hidden_styles" | sed 's/^|//; s/|$//; s/|/, /g')"
  fi
  if [[ -s "$temp_dir/hidden_text.txt" ]]; then
    printf 'Texto oculto extraído (não aparece na leitura normal):\n'
    sed 's/^/  > /' "$temp_dir/hidden_text.txt"
  elif [[ -n "$vanish_parts" && $has_xslt -eq 1 ]]; then
    printf 'w:vanish presente, mas sem texto oculto associado (pode estar em marca de parágrafo ou desativado).\n'
  fi
  revision_found=0
  while IFS= read -r part; do
    [[ -n "$part" ]] || continue
    if unzip -p "$evidence" "$part" 2>/dev/null | grep -Eq '<w:(ins|del|moveFrom|moveTo|commentRangeStart)[ >]'; then
      printf 'Marcas de revisão ou comentário em %s; revisar manualmente.\n' "$part"
      revision_found=1
    fi
  done < <(printf '%s\n' "$text_parts")
  [[ $revision_found -eq 1 ]] || printf 'Marcas de inserção, exclusão ou comentário não encontradas.\n'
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

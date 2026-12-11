#!/usr/bin/env bash
#
# triagem_docx_macos.sh — Triagem estática de DOCX para perícia digital
# Versão 1.2 · Ângela Kretschmann · Licença MIT
# https://github.com/angelakretschmann/triagem-docx-pericial
#
# Trabalha somente sobre CÓPIA DE TRABALHO. Não acessa links.
# Alertas indicam pontos para revisão humana; ausência de alerta não
# certifica autenticidade, autoria ou ausência de malware.
#
# Saídas: registro técnico integral (.txt) e relatório formatado (.docx),
# com quadro-resumo em linguagem acessível, para uso pelo perito.
# Opcional: PERITO="Nome" PROCESSO="nº" ./triagem_docx_macos.sh arquivo.docx

set -u
set -o pipefail

VERSAO='1.2'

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
report_docx="$results_dir/Relatorio_${safe_name}_${timestamp}.docx"
while [[ -e "$report" || -L "$report" || -e "$report_docx" || -L "$report_docx" ]]; do
  timestamp="${timestamp}_$RANDOM"
  report="$results_dir/Triagem_${safe_name}_${timestamp}.txt"
  report_docx="$results_dir/Relatorio_${safe_name}_${timestamp}.docx"
done
temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/triagem_docx.XXXXXX") || exit 1
trap 'rm -rf "$temp_dir"' EXIT HUP INT TERM

tool_hash=$(shasum -a 256 "$0" 2>/dev/null | awk '{print $1}')
exam_start=$(date '+%d/%m/%Y %H:%M:%S %Z')
file_type=''; zip_ok=1; has_macro=0; has_embed=0; has_activex=0; has_comments=0
link_count=0; link_alerts=0; clam_rc=-1
sha_before=$(shasum -a 256 "$evidence" | awk '{print $1}')
[[ "$sha_before" =~ ^[0-9a-fA-F]{64}$ ]] || { printf "Falha no SHA-256 inicial.\n" >&2; exit 1; }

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
    "$temp_dir/ooxml.xsl" "$2" 2>/dev/null || { : > "$temp_dir/xml_failed"; return 1; }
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
  file_type=$(file -b "$evidence")
  printf '%s: %s\n' "$evidence" "$file_type"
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
  unzip -t "$evidence" 2>&1 || zip_ok=0
  printf '\n'
  unzip -l "$evidence" 2>&1
  printf '\n'

  package_list=$(unzip -Z1 "$evidence" 2>/dev/null || true)
  printf '[6] INDICADORES ESTRUTURAIS\n'
  if printf '%s\n' "$package_list" | grep -Eiq '(^|/)vbaProject\.bin$'; then
    printf 'ALERTA: componente VBA (macro) encontrado.\n'
    has_macro=1
  else
    printf 'Nenhum vbaProject.bin encontrado no inventário.\n'
  fi
  if printf '%s\n' "$package_list" | grep -Eq '^word/embeddings/'; then
    printf 'ALERTA: pasta de objetos incorporados encontrada:\n'
    has_embed=1
    printf '%s\n' "$package_list" | grep -E '^word/embeddings/' | sed 's/^/  - /'
  else
    printf 'Nenhuma pasta word/embeddings encontrada.\n'
  fi
  if printf '%s\n' "$package_list" | grep -Eq '^word/activeX/'; then
    printf 'ALERTA: controles ActiveX encontrados.\n'
    has_activex=1
  fi
  if printf '%s\n' "$package_list" | grep -Eq '^word/comments.*\.xml$'; then
    printf 'Componente de comentários encontrado.\n'
    has_comments=1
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
      link_count=$((link_count + 1))
      sh=$(host_of "$shown")
      th=$(host_of "$target")
      if printf '%s' "$target" | grep -iq '^mailto:'; then
        shown_mail=$(printf '%s' "$shown" | tr 'A-Z' 'a-z' | sed 's/^mailto://; s/^[[:space:]]*//; s/[[:space:]]*$//')
        target_mail=$(printf '%s' "$target" | tr 'A-Z' 'a-z' | sed 's/^mailto://; s/?.*$//')
        if printf '%s' "$shown_mail" | grep -q '@' && [[ "$shown_mail" != "$target_mail" ]]; then
          printf '  ALERTA: o texto exibe o e-mail "%s", mas o link envia para "%s".\n' "$shown_mail" "$target_mail"
          link_alerts=$((link_alerts + 1))
          printf '%s\037%s\n' "$shown" "$target" >> "$temp_dir/link_alerts.txt"
        else
          printf '  Link de e-mail; endereço exibido e destino coincidem ou texto não é e-mail.\n'
        fi
      elif printf '%s' "$sh" | grep -Eq '^[a-z0-9-]+(\.[a-z0-9-]+)+$'; then
        if [[ -n "$th" && "$sh" != "$th" ]]; then
          printf '  ALERTA: o texto exibe o domínio "%s", mas o link leva a "%s".\n' "$sh" "$th"
          link_alerts=$((link_alerts + 1))
          printf '%s\037%s\n' "$shown" "$target" >> "$temp_dir/link_alerts.txt"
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

  [[ ! -f "$temp_dir/xml_failed" ]] || printf 'AVISO: falha em pelo menos uma leitura XML estrutural; resultados incompletos.\n\n'
  printf '[12] TRIAGEM ANTIMALWARE\n'
  if command -v clamscan >/dev/null 2>&1; then
    clamscan "$evidence" 2>&1
    clam_rc=$?
  else
    printf 'clamscan não disponível; varredura antimalware não executada.\n'
  fi
  printf '\n'

  sha_after=$(shasum -a 256 "$evidence" | awk '{print $1}')
  printf '[13] VERIFICAÇÃO FINAL DE INTEGRIDADE\n'
  printf 'SHA-256 final: %s\n' "$sha_after"
  if [[ "$sha_after" =~ ^[0-9a-fA-F]{64}$ && "$sha_before" == "$sha_after" ]]; then
    printf 'Resultado: hash inicial e final coincidem.\n'
  else
    printf 'ALERTA: hash inicial e final divergem. Interromper e investigar.\n'
  fi
  printf 'Fim: %s\n\n' "$(date '+%Y-%m-%d %H:%M:%S %Z %z')"

  printf 'LIMITES\n'
  printf 'Este relatório é uma triagem automatizada. Ausência de alerta não certifica autenticidade, autoria ou ausência de malware. Relações, metadados e textos destacados exigem interpretação e, quando pertinente, validação manual.\n'
} > "$report"

report_hash=$(shasum -a 256 "$report" | awk '{print $1}')

# ---------------------------------------------------------------------------
# RELATÓRIO FORMATADO (.docx)
# Montado diretamente em WordprocessingML e compactado com zip (nativo do
# macOS), sem conversores externos. Resume os resultados do registro técnico
# em linguagem acessível; não acrescenta conclusões que o registro não traga.
# ---------------------------------------------------------------------------
docx_ok=0
if command -v zip >/dev/null 2>&1; then
  out="$temp_dir/docx"
  mkdir -p "$out/_rels" "$out/word" "$out/docProps"
  body="$temp_dir/body.xml"
  : > "$body"

  # decodifica entidades XML de valores extraídos dos metadados
  xml_dec() {
    printf '%s' "$1" | sed -e 's/&lt;/</g' -e 's/&gt;/>/g' -e 's/&quot;/"/g' -e "s/&apos;/'/g" -e 's/&amp;/\&/g'
  }
  # escapa texto para XML e remove caracteres de controle inválidos
  x() {
    printf '%s' "$1" | tr -d '\000-\010\013\014\016-\037' \
      | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' | tr '\n\t' '  '
  }
  # R "texto" "propriedades" -> trecho (run)
  R() {
    local props=''
    [[ -n "${2:-}" ]] && props="<w:rPr>$2</w:rPr>"
    printf '<w:r>%s<w:t xml:space="preserve">%s</w:t></w:r>' "$props" "$(x "$1")"
  }
  # P "propriedades do parágrafo" trechos... -> parágrafo
  P() {
    local ppr=$1; shift
    [[ -n "$ppr" ]] && ppr="<w:pPr>$ppr</w:pPr>"
    printf '<w:p>%s%s</w:p>' "$ppr" "$*"
  }
  B='<w:b/><w:bCs/>'
  out_p() { P "$@" >> "$body"; }
  heading() { out_p '<w:keepNext/><w:spacing w:before="300" w:after="120"/>' "$(R "$1" "$B<w:color w:val=\"1F3864\"/><w:sz w:val=\"26\"/><w:szCs w:val=\"26\"/>")"; }
  text_p() { out_p '<w:spacing w:after="120"/><w:jc w:val="both"/>' "$(R "$1" "${2:-}")"; }
  # TC largura cor_de_fundo conteúdo
  TC() {
    local shd=''
    [[ -n "$2" ]] && shd="<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"$2\"/>"
    printf '<w:tc><w:tcPr><w:tcW w:w="%s" w:type="dxa"/>%s</w:tcPr>%s</w:tc>' "$1" "$shd" "$3"
  }
  tbl_open() { # larguras das colunas
    local grid='' w total=0
    for w in "$@"; do grid="$grid<w:gridCol w:w=\"$w\"/>"; total=$((total + w)); done
    printf '<w:tbl><w:tblPr><w:tblW w:w="%s" w:type="dxa"/><w:tblBorders>' "$total" >> "$body"
    for side in top left bottom right insideH insideV; do
      printf '<w:%s w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>' "$side" >> "$body"
    done
    printf '</w:tblBorders><w:tblLayout w:type="fixed"/><w:tblCellMar><w:top w:w="60" w:type="dxa"/><w:left w:w="100" w:type="dxa"/><w:bottom w:w="60" w:type="dxa"/><w:right w:w="100" w:type="dxa"/></w:tblCellMar></w:tblPr><w:tblGrid>%s</w:tblGrid>' "$grid" >> "$body"
  }
  tbl_close() { printf '</w:tbl>' >> "$body"; out_p '<w:spacing w:after="0"/>' ''; }
  cellp() { P '<w:spacing w:after="0"/>' "$(R "$1" "${2:-}")"; }
  kv_row() { # rótulo valor
    printf '<w:tr><w:trPr><w:cantSplit/></w:trPr>%s%s</w:tr>' \
      "$(TC 2900 F2F2F2 "$(cellp "$1" "$B")")" \
      "$(TC 6738 '' "$(cellp "${2:--}")")" >> "$body"
  }

  n_alert=0; n_attn=0
  rows="$temp_dir/rows.xml"; : > "$rows"
  # status: OK | ATENCAO | ALERTA | INFO | NAO
  check_row() { # verificação status resultado explicação
    local label fill color
    case $2 in
      OK)      label='SEM ACHADOS';   fill='DFF0D8'; color='1E5631' ;;
      ATENCAO) label='ATENÇÃO';       fill='FCF3CF'; color='7D5A00'; n_attn=$((n_attn + 1)) ;;
      ALERTA)  label='ALERTA';        fill='F5D5D5'; color='8B1A1A'; n_alert=$((n_alert + 1)) ;;
      INFO)    label='INFORMATIVO';   fill='DCE6F2'; color='1F3864' ;;
      *)       label='NÃO REALIZADO'; fill='E7E6E6'; color='404040' ;;
    esac
    printf '<w:tr><w:trPr><w:cantSplit/></w:trPr>%s%s%s</w:tr>' \
      "$(TC 2300 '' "$(cellp "$1" "$B")")" \
      "$(TC 1700 "$fill" "$(P '<w:spacing w:after="0"/><w:jc w:val="center"/>' "$(R "$label" "$B<w:color w:val=\"$color\"/><w:sz w:val=\"18\"/><w:szCs w:val=\"18\"/>")")")" \
      "$(TC 5638 '' "$(cellp "$3")$(P '<w:spacing w:before="40" w:after="0"/>' "$(R "$4" '<w:i/><w:iCs/><w:color w:val="595959"/><w:sz w:val="18"/><w:szCs w:val="18"/>')")")" >> "$rows"
  }

  # --- metadados internos (core.xml / app.xml)
  core_xml=$(unzip -p "$evidence" docProps/core.xml 2>/dev/null | tr '\n\r' '  ' || true)
  app_xml=$(unzip -p "$evidence" docProps/app.xml 2>/dev/null | tr '\n\r' '  ' || true)
  tag() { printf '%s' "$1" | sed -n "s|.*<$2[^>/]*>\([^<]*\)</$2>.*|\1|p" | head -n 1; }
  m_title=$(xml_dec "$(tag "$core_xml" 'dc:title')")
  m_creator=$(xml_dec "$(tag "$core_xml" 'dc:creator')")
  m_last=$(xml_dec "$(tag "$core_xml" 'cp:lastModifiedBy')")
  m_created=$(tag "$core_xml" 'dcterms:created')
  m_modified=$(tag "$core_xml" 'dcterms:modified')
  m_printed=$(tag "$core_xml" 'cp:lastPrinted')
  m_rev=$(tag "$core_xml" 'cp:revision')
  m_app=$(xml_dec "$(tag "$app_xml" 'Application')")
  m_appver=$(tag "$app_xml" 'AppVersion')
  m_time=$(tag "$app_xml" 'TotalTime')
  m_pages=$(tag "$app_xml" 'Pages')
  m_words=$(tag "$app_xml" 'Words')
  m_company=$(xml_dec "$(tag "$app_xml" 'Company')")
  m_template=$(xml_dec "$(tag "$app_xml" 'Template')")
  utc() { case "$1" in *Z) printf '%s (UTC)' "$(printf '%s' "$1" | sed 's/T/ /; s/Z$//')";; *) printf '%s' "$1";; esac; }

  # --- origem registrada pelo macOS (informativo)
  origin=''
  if command -v xattr >/dev/null 2>&1 && xattr -p com.apple.quarantine "$evidence" >/dev/null 2>&1; then
    origin='O macOS marcou o arquivo como vindo de fora deste computador (atributo de quarentena).'
  fi
  if command -v mdls >/dev/null 2>&1; then
    where=$(mdls -raw -name kMDItemWhereFroms "$evidence" 2>/dev/null | grep -o '"[^"]*"' | tr -d '"' | paste -sd ';' - | sed 's/;/; /g')
    [[ -n "$where" ]] && origin="${origin:+$origin }Origem registrada pelo sistema: $where."
  fi

  # --- quadro de verificações
  if [[ "$sha_after" =~ ^[0-9a-fA-F]{64}$ && "$sha_before" == "$sha_after" ]]; then
    check_row 'Integridade durante o exame' OK 'Os valores de SHA-256 calculados no início e no fim do exame coincidem.' \
      'O SHA-256 funciona como impressão digital matemática do arquivo: qualquer alteração, mesmo mínima, muda o valor. Valores iguais indicam que o exame não alterou o arquivo.'
  else
    check_row 'Integridade durante o exame' ALERTA 'Os valores de SHA-256 do início e do fim do exame divergem.' \
      'O arquivo mudou durante o exame. A análise deve ser interrompida e a causa investigada.'
  fi
  if printf '%s' "$file_type" | grep -Eiq 'Microsoft Word 2007|Microsoft OOXML'; then
    check_row 'Tipo real do arquivo' OK "Identificado como: $file_type." \
      'Confere se o conteúdo corresponde de fato a um documento Word (.docx), independentemente da extensão do nome.'
  else
    check_row 'Tipo real do arquivo' ATENCAO "Identificado como: ${file_type:-indeterminado}." \
      'O conteúdo não foi reconhecido como documento Word padrão; confirmar manualmente a natureza do arquivo.'
  fi
  if [[ $zip_ok -eq 1 ]]; then
    check_row 'Estrutura do pacote' OK 'Todos os componentes internos foram lidos sem erro.' \
      'O .docx é um pacote compactado de componentes (texto, estilos, imagens). O teste confere se o pacote está íntegro.'
  else
    check_row 'Estrutura do pacote' ALERTA 'Foram detectados erros na leitura do pacote.' \
      'Componentes corrompidos ou adulterados podem impedir a leitura correta do documento; ver o registro técnico, item [5].'
  fi
  if [[ $zip_ok -ne 1 ]]; then
    for item in 'Macros (VBA)' 'Objetos incorporados e ActiveX' 'Relações externas' 'Links: texto exibido × destino real' 'Texto oculto' 'Revisões e comentários'; do
      check_row "$item" NAO 'Resultado inconclusivo: falha na leitura do pacote.' 'A ausência de achados não pode ser estabelecida em um pacote com erro.'
    done
    n_ext=0
  else
  if [[ $has_macro -eq 1 ]]; then
    check_row 'Macros (VBA)' ALERTA 'Foi encontrado componente de macro (vbaProject.bin).' \
      'Macros são programas embutidos que podem executar ações ao abrir o documento. Um .docx comum não as contém.'
  else
    check_row 'Macros (VBA)' OK 'Nenhum componente de macro encontrado.' \
      'Macros são programas embutidos que podem executar ações ao abrir o documento.'
  fi
  if [[ $has_embed -eq 1 || $has_activex -eq 1 ]]; then
    check_row 'Objetos incorporados e ActiveX' ALERTA 'Foram encontrados objetos incorporados ou controles ActiveX (ver Achados).' \
      'Arquivos ou controles inseridos dentro do documento exigem exame próprio.'
  else
    check_row 'Objetos incorporados e ActiveX' OK 'Nenhum objeto incorporado ou controle ActiveX encontrado.' \
      'Arquivos ou controles inseridos dentro do documento exigiriam exame próprio.'
  fi
  n_ext=0
  [[ -s "$temp_dir/external_targets.txt" ]] && n_ext=$(sort -u "$temp_dir/external_targets.txt" | grep -c . || true)
  # destinos externos que não correspondem a links já examinados (ex.: imagem ou modelo remoto)
  n_ext_other=0
  if [[ $n_ext -gt 0 ]]; then
    : > "$temp_dir/link_targets.txt"
    [[ -s "$temp_dir/links.txt" ]] && awk -F '\037' '{print $3}' "$temp_dir/links.txt" | sort -u > "$temp_dir/link_targets.txt"
    n_ext_other=$(sort -u "$temp_dir/external_targets.txt" | grep -v '^$' | grep -cvFxf "$temp_dir/link_targets.txt" || true)
    [[ -s "$temp_dir/link_targets.txt" ]] || n_ext_other=$n_ext
  fi
  if [[ $has_xslt -eq 0 || -f "$temp_dir/xml_failed" ]]; then
    check_row 'Relações externas' NAO 'Extração simplificada, sem análise XML estrutural.' 'Consulte o registro técnico; a ausência de destinos não foi confirmada.'
  elif [[ $n_ext -gt 0 && $n_ext_other -eq 0 && $link_alerts -eq 0 ]]; then
    check_row 'Relações externas' OK "$n_ext destino(s) externo(s), todos correspondentes a links examinados abaixo, sem divergência." \
      'Endereços fora do documento que ele referencia, como links, imagens ou modelos remotos. Não foram acessados durante o exame.'
  elif [[ $n_ext -gt 0 ]]; then
    check_row 'Relações externas' ATENCAO "O documento declara $n_ext destino(s) externo(s) (ver Achados)." \
      'Endereços fora do documento que ele referencia, como links, imagens ou modelos remotos. Não foram acessados durante o exame.'
  else
    check_row 'Relações externas' OK 'Nenhuma relação externa declarada.' \
      'Endereços fora do documento que ele referencia, como links, imagens ou modelos remotos.'
  fi
  if [[ $has_xslt -eq 0 || -f "$temp_dir/xml_failed" ]]; then
    check_row 'Links: texto exibido × destino real' NAO 'Comparação estrutural incompleta (xsltproc ausente ou falha de leitura).' \
      'Compara o texto que o leitor vê em cada link com o destino real.'
  elif [[ $link_alerts -gt 0 ]]; then
    check_row 'Links: texto exibido × destino real' ALERTA "$link_alerts link(s) exibem um endereço e levam a outro (ver Achados)." \
      'Divergência entre o endereço mostrado e o destino real é indício típico de phishing.'
  elif [[ $link_count -gt 0 ]]; then
    check_row 'Links: texto exibido × destino real' OK "$link_count link(s) examinado(s), sem divergência de endereço." \
      'Compara o texto que o leitor vê em cada link com o destino real.'
  else
    check_row 'Links: texto exibido × destino real' OK 'Nenhum hiperlink encontrado.' \
      'Compara o texto que o leitor vê em cada link com o destino real.'
  fi
  if [[ $has_xslt -eq 0 || -f "$temp_dir/xml_failed" ]]; then
    check_row 'Texto oculto' NAO 'Extração estrutural incompleta (xsltproc ausente ou falha de leitura).' 'Consulte os indicadores do registro técnico; a ausência de texto oculto não foi confirmada.'
  elif [[ -n "$vanish_parts" || "$hidden_styles" != '|' || -s "$temp_dir/hidden_text.txt" ]]; then
    check_row 'Texto oculto' ALERTA 'Há texto ou formatação de texto oculto no documento (ver Achados).' \
      'Texto presente no arquivo, mas marcado para não aparecer na tela nem na impressão.'
  else
    check_row 'Texto oculto' OK 'Nenhum texto oculto encontrado.' \
      'Texto presente no arquivo, mas marcado para não aparecer na tela nem na impressão.'
  fi
  if [[ $revision_found -eq 1 || $has_comments -eq 1 ]]; then
    check_row 'Revisões e comentários' ATENCAO 'Há marcas de revisão ou comentários (ver Achados).' \
      'Inserções, exclusões ou comentários do controle de alterações podem revelar versões anteriores do texto.'
  else
    check_row 'Revisões e comentários' OK 'Nenhuma marca de revisão ou comentário encontrada.' \
      'Inserções, exclusões ou comentários do controle de alterações podem revelar versões anteriores do texto.'
  fi
  fi # pacote legível
  case $clam_rc in
    -1) check_row 'Varredura antimalware' NAO 'ClamAV não instalado; varredura não executada.' \
          'A triagem não certifica ausência de programa malicioso.' ;;
    0)  check_row 'Varredura antimalware' OK 'ClamAV não identificou assinatura maliciosa.' \
          'Ausência de detecção não certifica ausência de programa malicioso.' ;;
    1)  check_row 'Varredura antimalware' ALERTA 'ClamAV identificou assinatura maliciosa (ver registro técnico, item [12]).' \
          'O arquivo deve ser isolado e examinado com cautela.' ;;
    *)  check_row 'Varredura antimalware' ATENCAO 'ClamAV retornou erro na varredura.' \
          'Ver o registro técnico, item [12].' ;;
  esac
  meta_note='Autor, datas e programa registrados dentro do arquivo (ver quadro de metadados).'
  check_row 'Metadados internos' INFO "$meta_note" \
    'Os metadados podem ser editados e indicam, mas não provam, autoria ou datas; exigem interpretação.'

  # --- cabeçalho
  out_p '<w:spacing w:after="60"/><w:jc w:val="center"/>' "$(R 'RELATÓRIO DE TRIAGEM PERICIAL DE DOCUMENTO DOCX' "$B<w:color w:val=\"1F3864\"/><w:sz w:val=\"30\"/><w:szCs w:val=\"30\"/>")"
  out_p '<w:spacing w:after="240"/><w:jc w:val="center"/>' "$(R 'Triagem estática automatizada · documento de apoio ao exame pericial' '<w:i/><w:iCs/><w:color w:val="595959"/>')"

  heading '1. Identificação do exame'
  tbl_open 2900 6738
  kv_row 'Arquivo examinado' "$base_name"
  kv_row 'Tamanho' "$(wc -c < "$evidence" | tr -d ' ') bytes"
  kv_row 'SHA-256 no início' "$sha_before"
  kv_row 'SHA-256 no fim' "$sha_after"
  kv_row 'Data e hora do exame' "$exam_start"
  kv_row 'Ferramenta' "triagem_docx_macos.sh v$VERSAO (SHA-256 ${tool_hash:-indisponível})"
  kv_row 'Sistema' "$(if command -v sw_vers >/dev/null 2>&1; then printf 'macOS %s (%s)' "$(sw_vers -productVersion)" "$(sw_vers -buildVersion)"; else uname -sr; fi)"
  kv_row 'Perito responsável' "${PERITO:-________________________________________}"
  kv_row 'Processo ou caso' "${PROCESSO:-________________________________________}"
  tbl_close

  heading '2. Síntese'
  if [[ $n_alert -eq 0 && $n_attn -eq 0 ]]; then
    synth='Nenhuma das verificações automatizadas apontou alerta ou ponto de atenção.'
  else
    synth="A triagem automatizada registrou $n_alert alerta(s) e $n_attn ponto(s) de atenção, que devem ser examinados pelo perito."
  fi
  if [[ "$sha_after" =~ ^[0-9a-fA-F]{64}$ && "$sha_before" == "$sha_after" ]]; then
    synth="$synth Os hashes inicial e final coincidem."
  fi
  if [[ $has_xslt -eq 0 || -f "$temp_dir/xml_failed" || $zip_ok -ne 1 || $clam_rc -eq -1 ]]; then
    synth="$synth Há verificações não realizadas ou inconclusivas; consulte o quadro."
  fi
  text_p "$synth Ausência de alerta não certifica autenticidade, autoria ou ausência de programa malicioso."

  heading '3. Quadro de verificações'
  tbl_open 2300 1700 5638
  printf '<w:tr><w:trPr><w:tblHeader/></w:trPr>%s%s%s</w:tr>' \
    "$(TC 2300 1F3864 "$(cellp 'Verificação' "$B<w:color w:val=\"FFFFFF\"/>")")" \
    "$(TC 1700 1F3864 "$(P '<w:spacing w:after="0"/><w:jc w:val="center"/>' "$(R 'Resultado' "$B<w:color w:val=\"FFFFFF\"/>")")")" \
    "$(TC 5638 1F3864 "$(cellp 'O que foi constatado e o que significa' "$B<w:color w:val=\"FFFFFF\"/>")")" >> "$body"
  cat "$rows" >> "$body"
  tbl_close

  heading '4. Metadados do documento'
  tbl_open 2900 6738
  kv_row 'Título' "$m_title"
  kv_row 'Criado por' "$m_creator"
  kv_row 'Última modificação por' "$m_last"
  kv_row 'Criação' "$(utc "$m_created")"
  kv_row 'Última modificação' "$(utc "$m_modified")"
  kv_row 'Última impressão' "$(utc "$m_printed")"
  kv_row 'Número de revisão' "$m_rev"
  kv_row 'Tempo total de edição' "${m_time:+$m_time minuto(s)}"
  kv_row 'Programa' "$m_app${m_appver:+ (versão $m_appver)}"
  kv_row 'Modelo' "$m_template"
  kv_row 'Empresa' "$m_company"
  kv_row 'Páginas e palavras' "${m_pages:+$m_pages página(s)}${m_words:+, $m_words palavra(s)}"
  kv_row 'Origem (macOS)' "${origin:-Não registrada ou indisponível neste ambiente.}"
  tbl_close
  text_p 'Os metadados são registros gravados pelo programa que criou ou editou o arquivo. Podem ser alterados e devem ser confrontados com os demais elementos do caso.' '<w:i/><w:iCs/><w:color w:val="595959"/><w:sz w:val="18"/><w:szCs w:val="18"/>'

  heading '5. Achados que requerem exame'
  found_any=0
  if [[ -s "$temp_dir/link_alerts.txt" ]]; then
    found_any=1
    text_p 'Links cujo endereço exibido difere do destino real:' "$B"
    while IFS=$'\037' read -r shown target; do
      out_p '<w:spacing w:after="60"/><w:ind w:left="360"/>' "$(R 'Exibido: ' "$B")$(R "$shown")$(R '   Destino real: ' "$B")$(R "$target")"
    done < "$temp_dir/link_alerts.txt"
  fi
  if [[ $n_ext -gt 0 ]]; then
    found_any=1
    text_p 'Destinos externos declarados (não acessados):' "$B"
    sort -u "$temp_dir/external_targets.txt" | while IFS= read -r t; do
      [[ -n "$t" ]] && out_p '<w:spacing w:after="60"/><w:ind w:left="360"/>' "$(R "• $t")"
    done
  fi
  if [[ $has_macro -eq 1 || $has_embed -eq 1 || $has_activex -eq 1 ]]; then
    found_any=1
    text_p 'Componentes ativos ou incorporados:' "$B"
    printf '%s\n' "$package_list" | grep -Ei '(^|/)vbaProject\.bin$|^word/embeddings/|^word/activeX/' | while IFS= read -r t; do
      [[ -n "$t" ]] && out_p '<w:spacing w:after="60"/><w:ind w:left="360"/>' "$(R "• $t")"
    done
  fi
  if [[ -s "$temp_dir/hidden_text.txt" ]]; then
    found_any=1
    text_p 'Texto oculto extraído (primeiras 20 linhas; íntegra no registro técnico, item [11]):' "$B"
    grep -v '^--- ' "$temp_dir/hidden_text.txt" | head -n 20 | while IFS= read -r t; do
      [[ -n "$t" ]] && out_p '<w:spacing w:after="60"/><w:ind w:left="360"/>' "$(R "“${t}”" '<w:i/><w:iCs/>')"
    done
  elif [[ -n "$vanish_parts" || "$hidden_styles" != '|' ]]; then
    found_any=1
    text_p 'Há formatação de texto oculto sem texto associado; ver registro técnico, item [11].'
  fi
  if [[ $revision_found -eq 1 || $has_comments -eq 1 ]]; then
    found_any=1
    text_p 'Há marcas de revisão ou comentários; o conteúdo deve ser examinado no próprio documento, com o controle de alterações visível.'
  fi
  [[ $found_any -eq 1 ]] || text_p 'Nenhum achado específico a detalhar.'

  heading '6. Limites da triagem'
  text_p 'O quadro sintetiza indicadores por categoria, não o número total de ocorrências. A leitura simplificada ou falhas de extração limitam a cobertura. Links e destinos são reproduzidos como texto, não como hiperlinks ativos.'
  text_p 'Este relatório resume uma triagem estática automatizada: o arquivo foi examinado sem ser executado e sem acesso a links ou à rede. A triagem indica pontos para revisão humana e não substitui o exame, a interpretação e as conclusões do perito. Ausência de alerta não certifica autenticidade, autoria, integridade anterior ao recebimento ou ausência de programa malicioso.'

  heading '7. Registro técnico'
  text_p 'A saída integral de todas as etapas do exame está no arquivo abaixo, que deve ser conservado junto com este relatório.'
  out_p '<w:spacing w:after="40"/><w:ind w:left="360"/>' "$(R 'Arquivo: ' "$B")$(R "$(basename "$report")")"
  out_p '<w:spacing w:after="120"/><w:ind w:left="360"/>' "$(R 'SHA-256: ' "$B")$(R "$report_hash")"

  out_p '<w:spacing w:before="600" w:after="0"/>' "$(R '______________________________________')"
  out_p '<w:spacing w:after="0"/>' "$(R "${PERITO:-Perito responsável}")"
  out_p '' "$(R 'Local e data: ______________________________')"

  # --- partes do pacote
  cat > "$out/[Content_Types].xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>
EOF
  cat > "$out/_rels/.rels" <<'EOF'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>
EOF
  mkdir -p "$out/word/_rels"
  cat > "$out/word/_rels/document.xml.rels" <<'EOF'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/></Relationships>
EOF
  cat > "$out/word/styles.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:eastAsia="Arial" w:cs="Arial"/><w:sz w:val="20"/><w:szCs w:val="20"/><w:lang w:val="pt-BR"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="264" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style><w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/><w:tblPr><w:tblCellMar><w:left w:w="108" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style></w:styles>
EOF
  {
    printf '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    printf '<w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:pPr><w:jc w:val="center"/></w:pPr>'
    printf '%s' "$(R "Triagem de $base_name · SHA-256 ${sha_before:0:16}… · página " '<w:color w:val="7F7F7F"/><w:sz w:val="16"/><w:szCs w:val="16"/>')"
    printf '<w:r><w:rPr><w:color w:val="7F7F7F"/><w:sz w:val="16"/><w:szCs w:val="16"/></w:rPr><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:rPr><w:color w:val="7F7F7F"/><w:sz w:val="16"/><w:szCs w:val="16"/></w:rPr><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r><w:r><w:rPr><w:color w:val="7F7F7F"/><w:sz w:val="16"/><w:szCs w:val="16"/></w:rPr><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:rPr><w:color w:val="7F7F7F"/><w:sz w:val="16"/><w:szCs w:val="16"/></w:rPr><w:t>1</w:t></w:r><w:r><w:rPr><w:color w:val="7F7F7F"/><w:sz w:val="16"/><w:szCs w:val="16"/></w:rPr><w:fldChar w:fldCharType="end"/></w:r>'
    printf '</w:p></w:ftr>'
  } > "$out/word/footer1.xml"
  {
    printf '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    printf '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>'
    cat "$body"
    printf '<w:sectPr><w:footerReference w:type="default" r:id="rId2"/><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="567" w:footer="567" w:gutter="0"/></w:sectPr></w:body></w:document>'
  } > "$out/word/document.xml"
  now_utc=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
  cat > "$out/docProps/core.xml" <<EOF
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>Relatório de triagem pericial</dc:title><dc:creator>triagem_docx_macos.sh v$VERSAO</dc:creator><dcterms:created xsi:type="dcterms:W3CDTF">$now_utc</dcterms:created><dcterms:modified xsi:type="dcterms:W3CDTF">$now_utc</dcterms:modified></cp:coreProperties>
EOF

  abs_results=$(cd "$results_dir" && pwd)
  if (cd "$out" && zip -X -D -q -r "$temp_dir/report.docx" '[Content_Types].xml' _rels docProps word) &&
     unzip -tq "$temp_dir/report.docx" >/dev/null &&
     mv "$temp_dir/report.docx" "$abs_results/$(basename "$report_docx")"; then
    docx_ok=1
  fi
fi

printf 'Triagem concluída.\nRegistro técnico: %s\n' "$report"
if [[ $docx_ok -eq 1 ]]; then
  printf 'Relatório formatado: %s\n' "$report_docx"
else
  printf 'Relatório formatado não gerado (zip indisponível ou falha na geração). Registro técnico preservado.\n' >&2
  exit 1
fi

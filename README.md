# Triagem estática de DOCX para perícia digital (macOS)

**Static DOCX triage for digital forensics (macOS)** — [English below](#english)

Script Bash que automatiza a triagem estática inicial de documentos `.docx` em exames periciais e investigações de fontes abertas (OSINT). Ele organiza, em um relatório `.txt` rastreável, verificações que normalmente são feitas manualmente no Terminal: integridade, metadados, estrutura do pacote, relações externas, links divergentes e texto oculto.

Desenvolvido por **Ângela Kretschmann** (advogada, agente da propriedade industrial e perita judicial; pesquisadora do GEDAI/UFPR) a partir de um exame manual documentado em caderno prático de perícia digital.

> **A automação não substitui o perito.** O relatório é uma triagem: alertas indicam pontos para revisão humana, e a ausência de alertas não equivale a documento seguro, íntegro ou autêntico.

## O que o script faz

| Etapa | Verificação |
|---|---|
| 1 | Registra o ambiente (`sw_vers` / `uname`) |
| 2 | Identifica o tipo real do arquivo (`file`) |
| 3–4 | Registra atributos do sistema de arquivos (`stat`), metadados do macOS (`mdls`) e atributos estendidos (`xattr`, p. ex. quarentena) |
| 5 | Testa e inventaria o pacote ZIP/OOXML (`unzip -t`, `unzip -l`) |
| 6 | Procura `vbaProject.bin` (macros), `word/embeddings` (objetos incorporados) e comentários |
| 7–8 | Exibe as propriedades internas `docProps/core.xml` e `docProps/app.xml` |
| 9 | Lista relações externas (`TargetMode="External"`) |
| 10 | Extrai o **texto visível** do corpo, cabeçalhos, rodapés, notas e comentários, com entidades decodificadas |
| 10A | **Compara, link a link, o texto exibido com o destino real** e alerta quando o domínio (ou e-mail) mostrado difere do destino — indício típico de phishing; inclui campos `HYPERLINK` |
| 10B | Confere URLs escritas no texto contra os destinos externos declarados |
| 11 | **Extrai o texto oculto** (`w:vanish` direto ou por estilo) em todas as partes de texto, separado do visível, e sinaliza marcas de revisão/comentário |
| 12 | Executa ClamAV (`clamscan`) somente se estiver instalado; caso contrário, registra expressamente a ausência |
| 13 | Recalcula o SHA-256 e confirma que o arquivo não foi alterado durante o exame |

## O que o script não faz

- não acessa links nem faz conexões de rede;
- não autentica autoria nem comprova veracidade do conteúdo;
- não certifica ausência de malware;
- não substitui interpretação, contextualização ou validação manual;
- **não deve ser executado sobre a evidência original** — apenas sobre uma cópia de trabalho com hash conferido.

## Requisitos

macOS com as ferramentas nativas `shasum`, `file`, `unzip`, `grep`, `awk`, `sed`, `sort` e `tr` (obrigatórias) e `xsltproc` e `xmllint` (já incluídos no macOS). Sem `xsltproc`, o script usa uma extração simplificada e avisa no relatório que ela é menos precisa. Opcionais: `mdls`, `xattr` e `clamscan` (ClamAV). Em Linux o script também roda (instale `xsltproc`), com `stat` no lugar de `stat -x` e sem os metadados do Spotlight.

## Uso

```bash
chmod +x triagem_docx_macos.sh

# arquivo + pasta de resultados
./triagem_docx_macos.sh "02_COPIA_TRABALHO/arquivo.docx" "03_RESULTADOS"

# sem pasta: cria ./resultados_triagem
./triagem_docx_macos.sh "arquivo.docx"
```

Estrutura de pastas sugerida para cada caso:

```
CASO-XXX/
├── 01_ORIGINAL/          # evidência original (somente leitura)
├── 02_COPIA_TRABALHO/    # cópia com hash conferido
├── 03_RESULTADOS/        # relatórios de triagem e hashes
├── 04_RELATORIO/         # laudo / parecer
└── 05_FERRAMENTAS/       # este script (registrar seu SHA-256)
```

## Rastreabilidade

Registre o hash da ferramenta junto com o relatório produzido:

```bash
shasum -a 256 05_FERRAMENTAS/triagem_docx_macos.sh 03_RESULTADOS/Triagem_*.txt \
  | tee 03_RESULTADOS/Hashes_Ferramenta_e_Relatorio.txt
```

O próprio relatório registra a versão e o SHA-256 do script utilizado.

| Versão | SHA-256 de `triagem_docx_macos.sh` |
|---|---|
| 1.1 (atual) | `cad368cff77a5b5dcc2bdd35c57ad9c0aa17a8175ec34c3c19b95dd24e6d7cf9` |
| [1.0](https://github.com/angelakretschmann/triagem-docx-pericial/releases/tag/v1.0) | `8bb81069102d384fbf55290b8e9e2bb6a2cdb6d0b72662828283ce99483aafda` |

Versões anteriores permanecem disponíveis em [Releases](https://github.com/angelakretschmann/triagem-docx-pericial/releases), para que um relatório possa sempre ser reproduzido com a mesma ferramenta que o gerou.

## Validação

**Versão 1.0** — validada contra o documento didático de controle da Aula 1, cujo exame manual havia identificado previamente: hash, autoria e último modificador atribuídos nos metadados, relação externa para domínio suspeito, URL visível diferente do destino real, texto marcado com `w:vanish`, ausência de macros e objetos incorporados e igualdade entre hashes inicial e final. O relatório automatizado reproduziu esses indicadores, reduzindo a triagem básica de algumas horas de exame manual para cerca de um minuto e vinte segundos.

**Versão 1.1** — testada contra o mesmo documento da Aula 1 e contra três [documentos de controle](testes/) com gabarito conhecido (um limpo, um com phishing e texto oculto em várias partes, um com macro e campo de link), além de documentos Word reais sem indícios. Resultado comparado com a versão anterior:

| Indicador do controle | v1.0 | v1.1 |
|---|---|---|
| Texto oculto no corpo | alertado, mas listado como “visível” | extraído e separado do visível |
| Texto oculto no cabeçalho e em nota de rodapé | não detectado | detectado |
| Texto oculto por estilo | não detectado | detectado |
| `w:vanish w:val="0"` (não oculto) | — | tratado como visível |
| Link com texto dividido em vários trechos | comparação por URL solta | texto reunido e comparado ao destino do próprio link |
| Divergência de domínio exibido × destino | alerta genérico | alerta específico, por link |
| Link de e-mail com endereço trocado | não verificado | verificado |
| Campo `HYPERLINK` | não lido | lido |
| Entidades (`&amp;`) e quebras de linha | não tratadas; texto podia ser truncado | decodificadas e preservadas |
| Controle limpo | sem falso alerta | sem falso alerta |

Essa validação demonstra o funcionamento nos casos de controle, mas **não garante cobertura de todos os documentos DOCX existentes**. Recomenda-se validar o script no ambiente em que será utilizado antes de empregá-lo em casos reais.

## Histórico de versões

- **1.1** (dez. 2026) — leitura estrutural do XML com `xsltproc`; texto visível e oculto separados; exame de cabeçalhos, rodapés, notas e comentários; estilos ocultos; comparação link a link (incluindo e-mail e campos `HYPERLINK`); ActiveX; versão e hash da ferramenta no relatório; documentos de controle.
- **1.0** (ago. 2026) — versão validada no caderno prático de perícia digital.

## Como citar

KRETSCHMANN, Ângela. *Triagem estática de DOCX para perícia digital (macOS)*. Versão 1.1. 2026. Programa de computador. Disponível em: GitHub.

## Licença

[MIT](LICENSE) — uso, modificação e redistribuição livres, mantido o aviso de autoria.

---

<a id="english"></a>
## English

Bash script that automates the initial **static triage of `.docx` files** for digital forensics and OSINT work on macOS. It writes a traceable `.txt` report covering: SHA-256 before and after examination, real file type, filesystem attributes and macOS metadata (`stat`, `mdls`, `xattr`), package integrity and inventory, VBA/embedded objects/comments indicators, `core.xml` and `app.xml` properties, external relationships, extracted body text, **comparison between visible URLs and declared external targets**, **hidden text (`w:vanish`)** and revision marks, and an optional ClamAV scan.

It does **not** open links, authenticate authorship, prove content truthfulness or certify the absence of malware, and it must be run on a verified **working copy**, never on the original evidence. **Automation does not replace the forensic examiner**: alerts point to items for human review, and the absence of alerts does not mean a document is safe or authentic.

```bash
chmod +x triagem_docx_macos.sh
./triagem_docx_macos.sh "working_copy/file.docx" "results"
```

Version 1.1 parses the OOXML with `xsltproc` (bundled with macOS), separates visible from hidden text across body, headers, footers, notes and comments, detects style-based hidden text and compares each hyperlink's displayed text with its real target (including e-mail links and `HYPERLINK` fields). It was tested against the original didactic case and three control documents with known answers (see [`testes/`](testes/)); version 1.0 remains available under Releases. Validate it in your own environment before use in real cases. Output messages are in Portuguese.

Author: **Ângela Kretschmann** · License: MIT

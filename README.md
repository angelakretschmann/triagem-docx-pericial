# Triagem estática de DOCX para perícia digital (macOS)

**Static DOCX triage for digital forensics (macOS)** — [English below](#english)

Script Bash que automatiza a triagem estática inicial de documentos `.docx` em exames periciais e investigações de fontes abertas (OSINT). Ele organiza, em um registro técnico `.txt` rastreável e em um relatório formatado `.docx` para o perito, verificações que normalmente são feitas manualmente no Terminal: integridade, metadados, estrutura do pacote, relações externas, links divergentes e texto oculto.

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
| 14 | Gera o **relatório formatado** (`.docx`): identificação do exame, síntese, quadro de verificações com resultado (sem achados, atenção, alerta, informativo, não realizado) e explicação em linguagem acessível, metadados, achados detalhados, limites e o SHA-256 do registro técnico |

## O que o script não faz

- não acessa links nem faz conexões de rede;
- não autentica autoria nem comprova veracidade do conteúdo;
- não certifica ausência de malware;
- não substitui interpretação, contextualização ou validação manual;
- **não deve ser executado sobre a evidência original** — apenas sobre uma cópia de trabalho com hash conferido.

## Requisitos

macOS com as ferramentas nativas `shasum`, `file`, `unzip`, `grep`, `awk`, `sed`, `sort` e `tr` (obrigatórias) e `xsltproc` e `xmllint` (já incluídos no macOS). Para gerar o relatório Word, usa também o `zip` nativo. Sem `xsltproc`, o script usa uma extração simplificada e avisa no relatório que ela é menos precisa. Opcionais: `mdls`, `xattr` e `clamscan` (ClamAV). Em Linux o script também roda (instale `xsltproc`), com `stat` no lugar de `stat -x` e sem os metadados do Spotlight.

## Uso

```bash
chmod +x triagem_docx_macos.sh

# arquivo + pasta de resultados
./triagem_docx_macos.sh "02_COPIA_TRABALHO/arquivo.docx" "03_RESULTADOS"

# sem pasta: cria ./resultados_triagem
./triagem_docx_macos.sh "arquivo.docx"

# opcional: nome do perito e número do processo no relatório formatado
PERITO="Nome do Perito" PROCESSO="0000000-00.0000.0.00.0000" ./triagem_docx_macos.sh "arquivo.docx"
```

Uma execução bem-sucedida gera dois arquivos na pasta de resultados:

- `Triagem_<arquivo>_<data>.txt` — **registro técnico** integral de todas as etapas (rastreável, para o perito e o assistente técnico);
- `Relatorio_<arquivo>_<data>.docx` — **relatório formatado**, que abre no Word ou no Pages, com quadro-resumo em linguagem acessível e campos para perito, processo, local, data e assinatura. Ele resume o registro técnico, sem acrescentar conclusões, e registra o SHA-256 do `.txt`, que deve ser conservado junto.

O `.docx` é montado pelo próprio script e compactado com `zip` (nativo do macOS); não é preciso instalar nada no macOS. Se a geração falhar, o registro técnico é preservado e o script retorna código de erro.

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
| 1.2 (atual) | `d0a193dd78c9d78becd798f22182a641f50791f4d2b396d017bb38f173cd5189` |
| 1.1 | `cad368cff77a5b5dcc2bdd35c57ad9c0aa17a8175ec34c3c19b95dd24e6d7cf9` |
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

**Versão 1.2** — verificação em ambiente Linux com controles fictícios: documento limpo (nenhum alerta ou ponto de atenção), documento com link divergente, texto oculto e revisão (2 alertas e 2 pontos de atenção), execução sem leitor estrutural e arquivo inválido (verificações inconclusivas explicitadas). Os três controles do repositório também reproduziram o gabarito: C1 sem alertas ou pontos de atenção; C2 com 2 alertas e 2 pontos de atenção; C3 com 2 alertas e 1 ponto de atenção. O motor XSLT foi exercitado via adaptador de teste libxslt/lxml, não distribuído. Confirmados o ZIP íntegro, XML bem formado e SHA-256 do registro técnico em cada relatório; não foi feita validação de esquema OOXML nem execução nativa no macOS nesta revisão. Recomenda-se conferir o resultado em Word ou Pages no Mac antes do uso pericial.

Essa validação demonstra o funcionamento nos casos de controle, mas **não garante cobertura de todos os documentos DOCX existentes**. Recomenda-se validar o script no ambiente em que será utilizado antes de empregá-lo em casos reais.

## Histórico de versões

- **1.2** (dez. 2026) — relatório formatado `.docx` para o perito, com síntese, quadro de verificações em linguagem acessível, metadados, achados, limites, SHA-256 do registro técnico e campos opcionais `PERITO` e `PROCESSO`; registro técnico `.txt` preservado, com aviso adicional se houver falha de leitura XML.
- **1.1** (dez. 2026) — leitura estrutural do XML com `xsltproc`; texto visível e oculto separados; exame de cabeçalhos, rodapés, notas e comentários; estilos ocultos; comparação link a link (incluindo e-mail e campos `HYPERLINK`); ActiveX; versão e hash da ferramenta no relatório; documentos de controle.
- **1.0** (ago. 2026) — versão validada no caderno prático de perícia digital.

## Como citar

KRETSCHMANN, Ângela. *Triagem estática de DOCX para perícia digital (macOS)*. Versão 1.2. 2026. Programa de computador. Disponível em: GitHub.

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

Version 1.2 adds a formatted Word report (`.docx`) for the examiner — summary, a findings table in plain language, metadata, detailed findings, limits and the SHA-256 of the technical `.txt` log, which is preserved — built natively with `zip`. Version 1.1 parses the OOXML with `xsltproc` (bundled with macOS), separates visible from hidden text across body, headers, footers, notes and comments, detects style-based hidden text and compares each hyperlink's displayed text with its real target (including e-mail links and `HYPERLINK` fields). It was tested against the original didactic case and three control documents with known answers (see [`testes/`](testes/)); version 1.0 remains available under Releases. Validate it in your own environment before use in real cases. Output messages are in Portuguese.

Author: **Ângela Kretschmann** · License: MIT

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
| 10 | Extrai o texto armazenado no corpo do documento |
| 10A | **Compara URLs visíveis com os destinos externos declarados** e alerta divergências (indício típico de phishing) |
| 11 | **Sinaliza texto oculto (`w:vanish`)** e marcas de revisão/comentário |
| 12 | Executa ClamAV (`clamscan`) somente se estiver instalado; caso contrário, registra expressamente a ausência |
| 13 | Recalcula o SHA-256 e confirma que o arquivo não foi alterado durante o exame |

## O que o script não faz

- não acessa links nem faz conexões de rede;
- não autentica autoria nem comprova veracidade do conteúdo;
- não certifica ausência de malware;
- não substitui interpretação, contextualização ou validação manual;
- **não deve ser executado sobre a evidência original** — apenas sobre uma cópia de trabalho com hash conferido.

## Requisitos

macOS com as ferramentas nativas `shasum`, `file`, `unzip`, `grep`, `awk` e `sed` (obrigatórias). Opcionais: `xmllint` (formatação do XML), `mdls`, `xattr` e `clamscan` (ClamAV). Em Linux o script também roda, com `stat` no lugar de `stat -x` e sem os metadados do Spotlight.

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

SHA-256 da versão 1.0 (`triagem_docx_macos.sh`):
`8bb81069102d384fbf55290b8e9e2bb6a2cdb6d0b72662828283ce99483aafda`

## Validação

A versão 1.0 foi validada contra um documento didático de controle, cujo exame manual havia identificado previamente: hash, autoria e último modificador atribuídos nos metadados, relação externa para domínio suspeito, URL visível diferente do destino real, texto marcado com `w:vanish`, ausência de macros e objetos incorporados e igualdade entre hashes inicial e final. O relatório automatizado reproduziu todos esses indicadores, reduzindo a triagem básica de algumas horas de exame manual para cerca de um minuto e vinte segundos.

Essa validação demonstra o funcionamento no caso de controle, mas **não garante cobertura de todos os documentos DOCX existentes**. Recomenda-se validar o script no ambiente em que será utilizado antes de empregá-lo em casos reais.

## Como citar

KRETSCHMANN, Ângela. *Triagem estática de DOCX para perícia digital (macOS)*. Versão 1.0. 2026. Programa de computador. Disponível em: GitHub.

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

Version 1.0 was validated against a didactic control document whose indicators had been established by manual examination. Validate it in your own environment before use in real cases. Output messages are in Portuguese.

Author: **Ângela Kretschmann** · License: MIT

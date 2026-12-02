# Documentos de controle

`gerar_controles.py` cria três arquivos `.docx` com indicadores conhecidos (gabarito), usados para validar cada versão do script. Requer apenas Python 3, sem bibliotecas externas.

```bash
python3 testes/gerar_controles.py controles
for f in controles/*.docx; do ./triagem_docx_macos.sh "$f" resultados_teste; done
```

| Controle | Indicadores que o relatório deve apontar |
|---|---|
| `C1_limpo.docx` | Nenhum alerta. Link `www.ufpr.br` com destino no mesmo domínio; `&` exibido corretamente. |
| `C2_phishing_oculto.docx` | Link cujo texto (dividido em três trechos) mostra `portal.banco.com.br`, mas leva a `banco-suporte.example`; texto oculto no corpo (`MARCADOR-OCULTO-CORPO`), por estilo (`MARCADOR-OCULTO-ESTILO`), no cabeçalho e em nota de rodapé; `MARCADOR-VISIVEL-VAL0` deve aparecer como **visível** (`w:vanish w:val="0"`); marca de revisão; último modificador `admin-lab`. |
| `C3_macro_campo.docx` | `vbaProject.bin` (macro), objeto incorporado, campo `HYPERLINK` sem relação declarada e relação externa de imagem (possível pixel de rastreamento). |

Os arquivos de controle contêm marcadores fictícios e domínios reservados (`.example`); nenhum é malicioso.

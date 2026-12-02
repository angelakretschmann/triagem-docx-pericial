"""Gera documentos DOCX de controle com indicadores conhecidos (gabarito)."""
import zipfile, sys, os

W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
R = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
NS = f'xmlns:w="{W}" xmlns:r="{R}"'

CT = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
<Default Extension="xml" ContentType="application/xml"/>
<Default Extension="bin" ContentType="application/vnd.ms-office.vbaProject"/>
<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
<Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/>
<Override PartName="/word/footnotes.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footnotes+xml"/>
<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
</Types>'''
ROOT_RELS = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>
</Relationships>'''
def core(author, last):
    return f'''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>Controle</dc:title><dc:creator>{author}</dc:creator><cp:lastModifiedBy>{last}</cp:lastModifiedBy><dcterms:created xsi:type="dcterms:W3CDTF">2026-12-01T10:00:00Z</dcterms:created></cp:coreProperties>'''
APP = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>Controle</Application></Properties>'

def styles(hidden_style):
    extra = '<w:style w:type="character" w:styleId="Oculto"><w:name w:val="Oculto"/><w:rPr><w:vanish/></w:rPr></w:style>' if hidden_style else ''
    return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles {NS}><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>{extra}</w:styles>'

def doc_rels(rels):
    items = ''.join(f'<Relationship Id="{i}" Type="{t}" Target="{tg}"{" TargetMode=\"External\"" if ext else ""}/>' for i, t, tg, ext in rels)
    return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">{items}</Relationships>'

HL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink'
def p(*runs): return '<w:p>' + ''.join(runs) + '</w:p>'
def r(text, rpr=''): return f'<w:r>{"<w:rPr>"+rpr+"</w:rPr>" if rpr else ""}<w:t xml:space="preserve">{text}</w:t></w:r>'
def body(xml, sect=''): return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document {NS}><w:body>{xml}{sect}</w:body></w:document>'

def build(path, files):
    with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED) as z:
        for n, c in files.items():
            z.writestr(n, c)

out = sys.argv[1]
os.makedirs(out, exist_ok=True)

# C1 — limpo: link legítimo, entidade &amp;, sem oculto
c1 = body(
    p(r('Ofício à Almeida &amp; Torres Ltda.')) +
    p(r('Consulte '), f'<w:hyperlink r:id="rId10">{r("www.ufpr.br")}</w:hyperlink>', r(' para mais informações.')) +
    p(r('Valor: R$ 1.000,00.')))
build(f'{out}/C1_limpo.docx', {
    '[Content_Types].xml': CT, '_rels/.rels': ROOT_RELS, 'docProps/core.xml': core('Autora Teste', 'Autora Teste'),
    'docProps/app.xml': APP, 'word/styles.xml': styles(False), 'word/document.xml': c1,
    'word/_rels/document.xml.rels': doc_rels([('rId10', HL, 'https://www.ufpr.br/portal/', True)])})

# C2 — phishing: link fragmentado com domínio divergente, URL escrita, oculto no corpo,
# no cabeçalho, em nota de rodapé, por estilo; vanish desativado (w:val=0) deve ficar visível;
# marca de revisão.
c2 = body(
    p(r('Prezados, acessem o portal: ')) +
    p(f'<w:hyperlink r:id="rId20">{r("https://portal.")}{r("banco.com.br")}{r("/validar")}</w:hyperlink>') +
    p(r('Ou copie o endereço https://portal.banco.com.br/validar no navegador.')) +
    p(r('Texto normal. '), r('MARCADOR-OCULTO-CORPO', '<w:vanish/>'), r(' Fim.')) +
    p(r('MARCADOR-OCULTO-ESTILO', '<w:rStyle w:val="Oculto"/>')) +
    p(r('MARCADOR-VISIVEL-VAL0', '<w:vanish w:val="0"/>')) +
    p('<w:ins w:id="1" w:author="x" w:date="2026-12-01T00:00:00Z">' + r('trecho inserido') + '</w:ins>'),
    '<w:sectPr><w:headerReference w:type="default" r:id="rId21"/></w:sectPr>')
hdr = f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:hdr {NS}>' + p(r('Cabeçalho visível ')) + p(r('MARCADOR-OCULTO-CABECALHO', '<w:vanish/>')) + '</w:hdr>'
fn = f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:footnotes {NS}><w:footnote w:id="1">' + p(r('Nota visível. '), r('MARCADOR-OCULTO-NOTA', '<w:vanish/>')) + '</w:footnote></w:footnotes>'
build(f'{out}/C2_phishing_oculto.docx', {
    '[Content_Types].xml': CT, '_rels/.rels': ROOT_RELS, 'docProps/core.xml': core('Rafael Teste', 'admin-lab'),
    'docProps/app.xml': APP, 'word/styles.xml': styles(True), 'word/document.xml': c2, 'word/header1.xml': hdr,
    'word/footnotes.xml': fn,
    'word/_rels/document.xml.rels': doc_rels([
        ('rId20', HL, 'https://banco-suporte.example/confirmar', True),
        ('rId21', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/header', 'header1.xml', False)])})

# C3 — macro, objeto incorporado, campo HYPERLINK (sem relação) e relação externa de imagem
c3 = body(
    p(r('Documento com macro.')) +
    p('<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> HYPERLINK "https://exemplo-campo.example/pagina" </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>' + r('clique aqui') + '<w:r><w:fldChar w:fldCharType="end"/></w:r>'))
build(f'{out}/C3_macro_campo.docx', {
    '[Content_Types].xml': CT, '_rels/.rels': ROOT_RELS, 'docProps/core.xml': core('Autor', 'Autor'),
    'docProps/app.xml': APP, 'word/styles.xml': styles(False), 'word/document.xml': c3,
    'word/vbaProject.bin': b'\xd0\xcf\x11\xe0FAKE', 'word/embeddings/oleObject1.bin': b'\xd0\xcf\x11\xe0FAKE',
    'word/_rels/document.xml.rels': doc_rels([('rId30', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/image', 'http://rastreio.example/pixel.png', True)])})
print('ok')

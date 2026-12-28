// Gera as planilhas de coleta iguais às que a operação já usa: mesmas colunas, cores, larguras e fórmulas, uma aba por mês.
// A aparência vem dos modelos em branco da pasta modelos/, tirados das próprias planilhas. Sem telas, para poder testar separado.
const PLAN = { // modelo, serviços que entram e nome do arquivo
  dom: { n: 'Domiciliar (15 m³)', m: 'dom', s: ['dom'], arq: 'COL DOM - 15M', aba: (m, a) => m.toLowerCase() + (a ? ' ' + a : '') },
  dif: { n: 'Difícil acesso (6 m³)', m: 'dif', s: ['dif'], arq: '6M', aba: (m, a, y) => `${m} ${y}` },
  hos: { n: 'Hospitalar', m: 'hos', s: ['rsi'], arq: 'COLETA HOSPITALAR', aba: (m, a, y) => `${m} ${y}` },
  sel: { n: 'Seletiva', m: 'sel', s: ['sel'], arq: 'COL SEL', aba: (m, a) => m + (a ? ' ' + a : '') },
  rst: { n: 'RSSS tratados', m: 'hos', s: ['rst'], arq: 'COLETA HOSPITALAR TRATADOS', aba: (m, a, y) => `${m} ${y}` },
  out: { n: 'Outros serviços', m: 'dom', s: ['out'], arq: 'COLETA OUTROS', aba: (m, a) => m.toLowerCase() + (a ? ' ' + a : '') },
};
const MESG = ['JANEIRO', 'FEVEREIRO', 'MARÇO', 'ABRIL', 'MAIO', 'JUNHO', 'JULHO', 'AGOSTO', 'SETEMBRO', 'OUTUBRO', 'NOVEMBRO', 'DEZEMBRO'];
// X: SheetJS (só o compactador), M: modelo, tema: xml do tema, fichas do período
function montaColeta(X, M, tema, fichas, P) {
  const e = s => String(s).replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]), col = i => (i > 25 ? String.fromCharCode(64 + Math.floor(i / 26)) : '') + String.fromCharCode(65 + i % 26);
  const sst = new Map(); let usos = 0; const txt = s => { usos++; if (!sst.has(s)) sst.set(s, sst.size); return sst.get(s); };
  const nu = x => x == null || x === '' ? null : /^[1-9]\d{0,14}$/.test(String(x)) ? +x : String(x), hr = h => h ? horaMin(h) / 1440 : null, resto = x => ((x % 1) + 1) % 1, dia = d => Math.round(Date.parse(d + 'T00:00:00Z') / 864e5) + 25569;
  const limpa = s => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase().replace(/\s+/g, ' ').trim(), campo = M.cab.map(c => COLF.find(([, re]) => re.test(limpa(c)))?.[0] || limpa(c)), NC = M.cab.length;
  // valor de cada coluna; as de resultado repetem a conta da fórmula, para a planilha já abrir com os números em quem não recalcula
  const val = (f, v, i, a) => { const um = !i, n0 = x => x || 0, ht = um ? resto(n0(hr(f.chegada)) - n0(hr(f.saida))) : 0, hc = resto(n0(hr(v.fh)) - n0(hr(v.ih))); return {
    frota: nu(f.frota), setor: nu(f.setor), data: dia(f.data), vg: i + 1, ...um ? { saida: hr(f.saida), chegada: hr(f.chegada), km_ini: f.km_ini, km_fim: f.km_fim, hor_ini: f.hor_ini, hor_fim: f.hor_fim, motorista: nu(f.motorista), substituto: nu(f.substituto), coletores: f.coletores.length > 1 ? f.coletores.join('\n') : nu(f.coletores[0]) } : {},
    ih: hr(v.ih), fh: hr(v.fh), ik: v.ik, fk: v.fk, bh: hr(v.bh), bk: v.bk, dh: hr(v.dh), dk: v.dk, t: v.g ? `grupo ${v.g}${v.t ? ' ' + v.t : ''}` : nu(v.t), p: v.p,
    COLUNA1: M.form[M.cab.indexOf('Coluna1')] ? n0(v.p) / 1000 : null, TONELADA: n0(v.p) / 1000, 'KM DE COLETA': n0(v.fk) - n0(v.ik), 'HORI PERCORRIDO': um ? n0(f.hor_fim) - n0(f.hor_ini) : 0, 'KM TOTAL': um ? n0(f.km_fim) - n0(f.km_ini) : 0, 'PESO DA VIAGEM': n0(v.p), 'HORA TOTAL': ht, 'HORA TOTAL DECIMAL': ht * 24, 'HORA DE COLETA': hc, 'HORA DE COLETA DECIMAL': hc * 24,
    'KM DE DESLOCAMENTO': n0(v.ik) - n0(um ? f.km_ini : a.dk), 'TEMPO DE DESLOCAMENTO': resto(n0(hr(v.ih)) - n0(hr(um ? f.saida : a.dh))) }; };
  const cel = (c, r, s, v, form) => { const a = `<c r="${col(c)}${r}"${s ? ` s="${s}"` : ''}`; return form ? `${a}><f>${form}</f><v>${+(+v || 0).toFixed(10)}</v></c>` : v == null || v === '' ? a + '/>' : typeof v === 'number' ? `${a}><v>${v}</v></c>` : `${a} t="s"><v>${txt(v)}</v></c>`; };
  const F = [...fichas].sort((a, b) => a.data.localeCompare(b.data) || (a.saida || a.viagens[0]?.ih || '').localeCompare(b.saida || b.viagens[0]?.ih || '') || String(a.frota).localeCompare(String(b.frota))), meses = [...new Set(F.map(f => f.data.slice(0, 7)))], varios = new Set(meses.map(m => m.slice(0, 4))).size > 1;
  const NS = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"', RN = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships', XM = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n', RE = '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">', arqs = {}, abas = []; let linhas = 0;
  meses.forEach((m, k) => {
    const T = 'Tabela' + (k + 1), R = []; let r = 3;
    for (const f of F) if (f.data.startsWith(m)) (f.viagens.length ? f.viagens : [{}]).forEach((v, i, L) => { const V = val(f, v, i, L[i - 1]), s = M.linhas[(r + 1) % 2], n = i ? 1 : Math.max(1, f.coletores.length); R.push(`<row r="${r}" ht="${n > 1 ? 15 * n : 18.75}"${n > 1 ? ' customHeight="1"' : ''}>${campo.map((c, j) => cel(j, r, s[j], V[c], M.form[j] && e(M.form[j]).replaceAll('~', r - 1).replaceAll('#', r).replaceAll('[' + r + 'This', '[#This').replaceAll('@T', T))).join('')}</row>`); r++; });
    const N = r - 1; linhas += N - 2; const cab = (n, h, L, S) => `<row r="${n}"${h ? ` ht="${h}" customHeight="1"` : ''}>${L.map((t, j) => cel(j, n, S[j], t)).join('')}</row>`;
    arqs[`xl/worksheets/sheet${k + 1}.xml`] = `${XM}<worksheet ${NS} xmlns:r="${RN}"><dimension ref="A1:${col(NC - 1)}${N}"/><sheetViews><sheetView${k === meses.length - 1 ? ' tabSelected="1"' : ''} workbookViewId="0"/></sheetViews><sheetFormatPr defaultRowHeight="15"/>${M.cols}<sheetData>${cab(1, 26.25, M.tit, M.e1)}${cab(2, M.h2, M.cab, M.e2)}${R.join('')}</sheetData>${M.merge}${(M.cf + M.dv).replaceAll('@N', N)}<pageMargins left="0.7" right="0.7" top="0.75" bottom="0.75" header="0.3" footer="0.3"/><tableParts count="1"><tablePart r:id="rId1"/></tableParts></worksheet>`;
    arqs[`xl/worksheets/_rels/sheet${k + 1}.xml.rels`] = `${XM}${RE}<Relationship Id="rId1" Type="${RN}/table" Target="../tables/table${k + 1}.xml"/></Relationships>`;
    arqs[`xl/tables/table${k + 1}.xml`] = XM + M.tabela.replaceAll('@I', k + 1).replaceAll('@T', T).replaceAll('@N', N);
    abas.push(P.aba(MESG[+m.slice(5) - 1], varios ? m.slice(0, 4) : '', m.slice(0, 4)));
  });
  const n = abas.length, ct = (p, t) => `<Override PartName="/${p}" ContentType="application/vnd.openxmlformats-officedocument.${t}+xml"/>`, S = 'spreadsheetml.';
  const tudo = {
    '[Content_Types].xml': `${XM}<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>${ct('xl/workbook.xml', S + 'sheet.main')}${abas.map((_, i) => ct(`xl/worksheets/sheet${i + 1}.xml`, S + 'worksheet') + ct(`xl/tables/table${i + 1}.xml`, S + 'table')).join('')}${ct('xl/theme/theme1.xml', 'theme')}${ct('xl/styles.xml', S + 'styles')}${ct('xl/sharedStrings.xml', S + 'sharedStrings')}</Types>`,
    '_rels/.rels': `${XM}${RE}<Relationship Id="rId1" Type="${RN}/officeDocument" Target="xl/workbook.xml"/></Relationships>`,
    'xl/workbook.xml': `${XM}<workbook ${NS} xmlns:r="${RN}"><workbookPr/><bookViews><workbookView activeTab="${n - 1}"/></bookViews><sheets>${abas.map((a, i) => `<sheet name="${e(a)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join('')}</sheets><calcPr calcId="191029"/></workbook>`,
    'xl/_rels/workbook.xml.rels': `${XM}${RE}${abas.map((_, i) => `<Relationship Id="rId${i + 1}" Type="${RN}/worksheet" Target="worksheets/sheet${i + 1}.xml"/>`).join('')}<Relationship Id="rId${n + 1}" Type="${RN}/theme" Target="theme/theme1.xml"/><Relationship Id="rId${n + 2}" Type="${RN}/styles" Target="styles.xml"/><Relationship Id="rId${n + 3}" Type="${RN}/sharedStrings" Target="sharedStrings.xml"/></Relationships>`,
    'xl/theme/theme1.xml': XM + tema, 'xl/styles.xml': XM + M.estilos, ...arqs,
    'xl/sharedStrings.xml': `${XM}<sst ${NS} count="${usos}" uniqueCount="${sst.size}">${[...sst.keys()].map(s => `<si><t xml:space="preserve">${e(s)}</t></si>`).join('')}</sst>`,
  };
  const z = X.CFB.utils.cfb_new(), enc = new TextEncoder(); for (const [p, c] of Object.entries(tudo)) X.CFB.utils.cfb_add(z, '/' + p, enc.encode(c)).mt = new Date();
  return { bytes: new Uint8Array(X.CFB.write(z, { fileType: 'zip', type: 'array', compression: true })), abas, linhas };
}

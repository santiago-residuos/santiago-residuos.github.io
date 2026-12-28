// Leitura e geração de planilhas (SheetJS, carregado só quando preciso).
let _x;
const xlsx = () => _x ??= new Promise((ok, no) => { const s = document.createElement('script'); s.src = 'xlsx.full.min.js'; s.onload = () => ok(window.XLSX); s.onerror = () => { _x = null; no(new Error('Não foi possível carregar o leitor de planilhas. Tente de novo.')); }; document.head.append(s); });

// Dados do documento e técnicos, guardados na ficha do veículo.
const FICHA = {
  renavam: ['RENAVAM', ['renavam']], chassi: ['Chassi', ['chassi']], motor: ['Motor', ['motor', 'numeromotor']], categoria: ['Categoria', ['categoriaveiculo', 'categoria']], carroceria: ['Carroceria', ['carroceria']], cor: ['Cor', ['cor']], combustivel: ['Combustível', ['combustivel']], lotacao: ['Lotação', ['lotacao']],
  carga: ['Capacidade de carga (t)', ['capacidadecargat', 'capacidadecarga', 'capacidadedecarga', 'capacidadedecargat']], pbt: ['PBT (t)', ['pbtt', 'pbt']], cmt: ['CMT (t)', ['cmtt', 'cmt']], potencia: ['Potência (cv)', ['potenciacv', 'potencia']], cilindrada: ['Cilindrada (cm³)', ['cilindradacm3', 'cilindradacm', 'cilindrada']],
};
const lerAno = x => { const m = String(x ?? '').match(/\b(19|20)\d{2}\b/g); return m ? [...new Set(m)].slice(0, 2).join('/') : ''; };
const nomeMarca = m => ({ vw: 'Volkswagen', mb: 'Mercedes-Benz', mbenz: 'Mercedes-Benz', mercedes: 'Mercedes-Benz' })[chave(m)] || m;
// "18260" + "CRM 4X2" vira "18.260 CRM 4X2"; se a versão já diz o modelo, fica só ela
function nomeModelo(mo, ve) { if (ve && chave(ve).includes(chave(mo))) return ve; if (/^\d{5}$/.test(mo)) mo = mo.slice(0, 2) + '.' + mo.slice(2); return [mo, ve].filter(Boolean).join(' '); }
const nomeTipo = t => { const s = semAcento(t); return !s ? '' : /^seletiv/.test(s) ? 'Coleta seletiva' : /^hospital/.test(s) ? 'Coleta hospitalar' : t.includes('/') ? t.split('/').pop().trim() : t.length > 3 && t === t.toUpperCase() ? t[0] + t.slice(1).toLowerCase() : t; };
const CAMPOS = {
  veiculos: [
    ['placa', 'Placa', ['placa', 'placaveiculo', 'placadoveiculo']], ['frota', 'Nº de frota', ['frota', 'numerofrota', 'nfrota', 'nofrota', 'prefixo', 'codigo', 'numerodefrota', 'codigofrota', 'tag']],
    ['tipo', 'Tipo', ['tipo', 'tipoveiculo', 'tipodeveiculo', 'especietipo', 'especie', 'implemento', 'categoria']], ['marca', 'Marca', ['marca', 'fabricante', 'montadora']], ['modelo', 'Modelo', ['modelo', 'marcamodelo', 'veiculo', 'descricao']], ['ano', 'Ano', ['ano', 'anomodelo', 'anofabricacao', 'anofab']],
    ['layout', 'Eixos', ['configuracao', 'configuracaodeeixos', 'tracao', 'eixos', 'qtdpneus', 'pneus', 'quantidadedepneus', 'rodado']], ['estepes', 'Estepes', ['estepes', 'estepe', 'qtdestepes']], ['unid', 'Unidade', ['unidade', 'filial', 'base', 'garagem', 'local', 'operacao']],
    ['odo', 'Hodômetro (km)', ['hodometro', 'hodometrokm', 'odometro', 'km', 'kmatual', 'quilometragem']], ['kmMes', 'Km por mês', ['kmpormes', 'kmmes', 'kmmensal', 'mediamensal', 'kmmedio']], ['psiD', 'Pressão dianteira (psi)', ['pressaodianteira', 'pressaodianteirapsi', 'psidianteiro', 'calibragemdianteira']], ['psiT', 'Pressão traseira (psi)', ['pressaotraseira', 'pressaotraseirapsi', 'psitraseiro', 'calibragemtraseira']],
    ['cc', 'Centro de custo', ['centrodecusto', 'centrocusto', 'ccusto']], ['versao', 'Versão', ['versao']], ...Object.entries(FICHA).map(([k, [n, al]]) => ['f_' + k, n, al])],
  pneus: [
    ['fogo', 'Nº de fogo', ['fogo', 'nfogo', 'nofogo', 'numerofogo', 'numerodefogo', 'marcadefogo', 'pneu', 'codigo', 'serie', 'matricula']], ['marca', 'Marca', ['marca', 'fabricante']], ['modelo', 'Modelo', ['modelo', 'desenho', 'banda']], ['medida', 'Medida', ['medida', 'dimensao', 'tamanho']], ['dot', 'DOT', ['dot']], ['rfid', 'Etiqueta RFID', ['rfid', 'etiquetarfid', 'epc', 'tagrfid']],
    ['life', 'Recapagens', ['recapagens', 'vida', 'reformas', 'recap', 'qtdrecapagens']], ['treadNew', 'Sulco inicial (mm)', ['sulcoinicial', 'sulcoinicialmm', 'sulconovo', 'sulcooriginal']], ['tread', 'Sulco atual (mm)', ['sulcoatual', 'sulcoatualmm', 'sulco', 'sulcomm', 'profundidade']], ['km', 'Km rodado', ['kmrodado', 'km', 'kmacumulado', 'kmtotal']], ['custo', 'Custo total (R$)', ['custo', 'custototal', 'custototalr', 'valor', 'preco', 'custor', 'valorpago']], ['data', 'Data da compra', ['datadacompra', 'datacompra', 'data', 'compra', 'aquisicao']],
    ['unid', 'Unidade', ['unidade', 'filial', 'base', 'garagem']], ['status', 'Situação', ['situacao', 'status', 'estado']], ['vei', 'Veículo (placa ou frota)', ['veiculoplacaoufrota', 'veiculo', 'placa', 'frota', 'prefixo']], ['pos', 'Posição', ['posicao', 'pos', 'localizacao']], ['psi', 'Pressão (psi)', ['pressao', 'pressaopsi', 'psi', 'calibragem']]],
  medicoes: [
    ['fogo', 'Nº de fogo', ['fogo', 'nfogo', 'nofogo', 'numerofogo', 'numerodefogo', 'pneu']], ['vei', 'Veículo (placa ou frota)', ['veiculoplacaoufrota', 'veiculo', 'placa', 'frota', 'prefixo']], ['pos', 'Posição', ['posicao', 'pos', 'localizacao']], ['data', 'Data', ['data', 'datahora', 'datamedicao', 'dia']], ['odo', 'Hodômetro (km)', ['hodometro', 'hodometrokm', 'odometro', 'km', 'kmatual']], ['tread', 'Sulco (mm)', ['sulco', 'sulcomm', 'sulcoatual', 'profundidade']], ['psi', 'Pressão (psi)', ['pressao', 'pressaopsi', 'psi', 'calibragem']]],
};
const MODELO = {
  veiculos: [['RTB4E17', 'CP-01', 'Caminhão compactador', 'Mercedes-Benz', 'Atego 1719', 2021, 'toco', 1, 'Matriz', 142300, 3100, 115, 105, ''], ['QXM2A08', 'RO-02', 'Roll-on roll-off', 'Volvo', 'VM 330', 2022, 'bitruck', 1, 'Matriz', 98750, 3800, 115, 105, '']],
  pneus: [['1040', 'Michelin', 'X Multi Z', '275/80R22.5', '1225', '', 0, 16, 12.4, 14200, 2580, '10/03/2026', 'Matriz', 'Rodando', 'RTB4E17', '1E', 112], ['1041', 'Pirelli', 'FR:01', '275/80R22.5', '0825', '', 1, 14, 14, 61000, 2920, '02/02/2025', 'Matriz', 'Estoque', '', '', '']],
  medicoes: [['1040', '', '', '15/12/2026', 143100, 12.1, 110], ['', 'RTB4E17', '1D', '15/12/2026', 143100, 11.8, 114]],
};
const ORIENTA = [['Campo', 'O que preencher'], ['Placa', 'Formato ABC1234 ou ABC1D23. Pode ficar vazia se houver nº de frota.'], ['Eixos', 'leve (4 pneus), toco (6), truck (10), bitruck (12), semi2 (8) ou semi3 (12). Também aceita 4x2, 6x2, 6x4, 8x2, 8x4 ou a quantidade de pneus.'], ['Posição', 'Número do eixo e lado. Rodado simples: 1E, 1D. Rodado duplo: 2EE (esquerdo externo), 2EI (esquerdo interno), 2DI (direito interno), 2DE (direito externo). Estepe: EST1.'], ['Recapagens', '0 para pneu novo, 1 para a primeira recapagem.'], ['Situação', 'Rodando, Estoque, Na recapadora, Em manutenção ou Descartado.'], ['Custo total', 'Compra mais recapagens já feitas.']];

async function lerArquivo(file) {
  const X = await xlsx(), buf = await file.arrayBuffer(); let wb;
  if (/\.(csv|txt|tsv)$/i.test(file.name)) {
    let s; try { s = new TextDecoder('utf-8', { fatal: true }).decode(buf); } catch { s = new TextDecoder('windows-1252').decode(buf); }
    wb = X.read(s, { type: 'string', raw: true });
  } else wb = X.read(buf, { type: 'array' });
  const abas = wb.SheetNames.map(n => ({ nome: n, L: X.utils.sheet_to_json(wb.Sheets[n], { header: 1, raw: true, defval: '', blankrows: false }) })).filter(a => a.L.length > 1);
  // planilhas formatadas até a última coluna do Excel trazem milhares de colunas vazias
  for (const a of abas) { const w = Math.max(...a.L.map(r => { let i = r.length; while (i && r[i - 1] === '') i--; return i; })); a.L = a.L.map(r => r.slice(0, w)); }
  if (!abas.length) throw new Error('A planilha não tem linhas de dados.');
  return abas;
}
// acha a linha de cabeçalho e liga cada coluna a um campo
function mapear(L, tipo) {
  let best = { n: -1, h: 0, m: {} };
  L.slice(0, 12).forEach((r, h) => {
    const cols = r.map(chave), m = {}, usado = new Set();
    for (const [k, , al] of CAMPOS[tipo]) for (const a of al) { const i = cols.findIndex((c, j) => c === a && !usado.has(j)); if (i >= 0) { m[k] = i; usado.add(i); break; } }
    const n = Object.keys(m).length; if (n > best.n) best = { n, h, m };
  });
  return best;
}
function lerData(x) {
  if (x === '' || x == null) return null;
  if (x instanceof Date) return iso(x);
  if (typeof x === 'number' && x > 20000 && x < 80000) { const p = window.XLSX.SSF.parse_date_code(x); return `${p.y}-${pad(p.m)}-${pad(p.d)}`; }
  const s = String(x).trim(); let m, r;
  if (m = s.match(/^(\d{1,2})[\/.-](\d{1,2})[\/.-](\d{2,4})/)) r = [+(m[3].length < 4 ? '20' + m[3] : m[3]), +m[2], +m[1]];
  else if (m = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})/)) r = [+m[1], +m[2], +m[3]];
  if (!r) return NaN;
  const d = new Date(r[0], r[1] - 1, r[2]);
  return d.getMonth() === r[1] - 1 && d.getDate() === r[2] ? iso(d) : NaN;
}
const limparPlaca = p => String(p ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '');
const placaOk = p => /^[A-Z]{3}\d[A-Z0-9]\d{2}$/.test(p);
function lerLayout(x, tipo) {
  const s = chave(x), n = +s, t = semAcento(tipo);
  if (LAYOUTS[s]) return s;
  if (s) {
    if (/8x[248]|bitruck/.test(s)) return 'bitruck'; if (/6x[246]|truck|trucado/.test(s)) return 'truck';
    if (/semi|carreta|reboque/.test(s)) return /2/.test(s) ? 'semi2' : 'semi3';
    if (/toco/.test(s)) return 'toco'; if (/leve/.test(s)) return 'leve';
    if (/4x[24]/.test(s)) return /utilit|leve|pickup|carro|van/.test(t) ? 'leve' : 'toco';
    if (/reboque|carreta/.test(t)) { if (n === 8 || n === 2) return 'semi2'; if (n === 12 || n === 3) return 'semi3'; }
    const q = { 4: 'leve', 6: 'toco', 8: 'semi2', 10: 'truck', 12: 'bitruck', 2: 'toco', 3: 'truck' }[n]; if (q) return q;
  }
  return null;
}
const layoutPadrao = tipo => { const t = semAcento(tipo); return /reboque|carreta/.test(t) ? 'semi3' : /utilit|van|pickup|carro|leve/.test(t) ? 'leve' : /onibus|poli/.test(t) ? 'toco' : 'truck'; };
function lerPos(x) { let s = String(x ?? '').toUpperCase().replace(/[^A-Z0-9]/g, ''); if (/^(ESTEPE|STEP|EST)\d?$/.test(s)) return 'EST' + (s.match(/\d/) || ['1'])[0]; return s; }
const acharV = (x, extra = []) => { const k = chave(x); return k ? [...S.V.values(), ...extra].find(v => chave(v.placa) === k || chave(v.frota) === k) : null; };
const acharT = f => { const k = chave(f); return k ? [...S.T.values()].find(t => chave(t.fogo) === k) : null; };

// Transforma linhas em registros prontos; cada um traz erros (não importa) e notas (importa).
function analisar(tipo, L, h, m, dup) {
  const out = [], visto = new Set(), nv = new Map(), ocup = new Set();
  L.slice(h + 1).forEach((r, i) => {
    if (r.every(c => c === '' || c == null)) return;
    const g = k => m[k] == null || m[k] === '' ? '' : r[m[k]] ?? '', tx = k => String(g(k)).trim(), er = [], no = [];
    const n = (k, nome, mil, min = 0, max = 1e9) => { const x = lerNum(g(k), mil); if (x == null) return null; if (isNaN(x)) { er.push(`${nome}: "${tx(k)}" não é número`); return null; } if (x < min || x > max) { er.push(`${nome}: ${num(x, x % 1 ? 1 : 0)} fora do intervalo aceito`); return null; } return x; };
    const o = { linha: h + i + 2, er, no };
    if (tipo === 'veiculos') {
      const frota = tx('frota'), semPl = frota && tx('placa').length > 3 && !/\d/.test(tx('placa')), placa = semPl ? '' : limparPlaca(g('placa')), k = placa || chave(frota);
      if (!k) er.push('Sem placa e sem nº de frota');
      else if (placa && !placaOk(placa)) er.push(`Placa "${tx('placa')}" inválida`);
      if (k && visto.has(k)) er.push('Repetido na planilha'); visto.add(k);
      const ex = (placa && acharV(placa)) || (frota && acharV(frota)), tp = nomeTipo(semPl ? tx('placa') : tx('tipo')) || ex?.tipo || 'Caminhão';
      if (semPl) no.push(`Sem placa; "${tx('placa')}" virou o tipo`);
      let lay = lerLayout(g('layout'), tp);
      if (!lay) { lay = ex?.layout || nv.get(tp) || layoutPadrao(tp); no.push(`Eixos assumidos: ${LAYOUTS[lay].nome}`); }
      nv.set(tp, lay);
      const ficha = {}; for (const c of Object.keys(FICHA)) { let x = g('f_' + c); if (typeof x === 'string') x = x.trim(); if (x === '' || /^nao informado$/.test(semAcento(x))) continue; if (c === 'renavam' && !/^\d{9,11}$/.test(String(x).replace(/\D/g, ''))) { no.push(`RENAVAM "${x}" incompleto, não importado`); continue; } ficha[c] = c === 'renavam' ? String(x) : x; }
      const d = { placa, frota, tipo: tp, marca: nomeMarca(tx('marca')), modelo: nomeModelo(tx('modelo'), tx('versao')), ano: lerAno(g('ano')), ficha: Object.keys(ficha).length ? ficha : null, layout: lay, estepes: n('estepes', 'Estepes', 0, 0, 2), unid: tx('unid'), odo: n('odo', 'Hodômetro', 1), kmMes: n('kmMes', 'Km por mês', 1, 0, 40000), psiD: n('psiD', 'Pressão dianteira', 0, 10, 180), psiT: n('psiT', 'Pressão traseira', 0, 10, 180) };
      if (ex) { if (dup === 'pular') o.pula = 1; else { if (d.odo != null && ex.odo > d.odo) er.push(`Hodômetro menor que o já registrado (${num(ex.odo)} km)`); if (lay !== ex.layout && pneusDe(ex.id).length) { d.layout = ex.layout; no.push('Eixos mantidos: há pneus montados'); } } o.ex = ex; }
      const c = tx('cc'); if (c) { const z = centrosV().find(y => chave(y.nome) === chave(c)); if (z) d.cc = z.id; else o.er.push(`Centro de custo ${c} não está cadastrado`); }
      o.d = d; o.rot = [d.placa, d.frota, d.tipo, LAYOUTS[lay].nome, d.unid, d.odo == null ? '' : num(d.odo)];
    } else {
      const v = tx('vei') ? acharV(tx('vei')) : null, pos = lerPos(g('pos'));
      const checaV = () => { if (tx('vei') && !v) er.push(`Veículo "${tx('vei')}" não cadastrado`); else if (v && pos && !posicoes(v).some(p => p.id === pos)) er.push(`Posição "${pos}" não existe em ${nomeV(v)}`); };
      if (tipo === 'pneus') {
        const fogo = tx('fogo'), ex = acharT(fogo), k = chave(fogo);
        if (!k) er.push('Sem nº de fogo'); if (k && visto.has(k)) er.push('Nº de fogo repetido na planilha'); visto.add(k);
        const vida = semAcento(g('life')), life = !vida || /nov/.test(vida) ? 0 : +(vida.match(/\d+/) || [NaN])[0], dc = lerData(g('data')), sn = n('treadNew', 'Sulco inicial', 0, 0, 40), tr = n('tread', 'Sulco atual', 0, 0, 40);
        if (isNaN(life) || life > 6) er.push('Recapagens deve ser um número de 0 a 6'); if (Number.isNaN(dc)) er.push(`Data "${tx('data')}" inválida`); if (dc && dc > hoje()) er.push('Data da compra no futuro');
        if (sn != null && tr != null && tr > sn) er.push('Sulco atual maior que o inicial');
        const st = semAcento(g('status')); let status = /recap|reform/.test(st) ? 'recapagem' : /manut|consert|vulcan/.test(st) ? 'manutencao' : /sucat|descart|baix/.test(st) ? 'sucata' : v && pos ? 'montado' : 'estoque';
        checaV(); if (/rodando|montado|em uso/.test(st) && status !== 'montado' && !tx('vei')) er.push('Rodando, mas sem veículo e posição'); if (v && !pos && status === 'estoque') er.push('Informe a posição no veículo');
        const d = { fogo, marca: tx('marca'), modelo: tx('modelo'), medida: tx('medida'), dot: tx('dot'), rfid: tx('rfid'), unid: tx('unid') || v?.unid || '', life, treadNew: sn ?? (life ? S.cfg.sulcoRecap : 16), tread: tr ?? sn, km: n('km', 'Km rodado', 1) || 0, custo: n('custo', 'Custo', 1) || 0, data: dc || hoje(), psi: n('psi', 'Pressão', 0, 0, 200) };
        if (sn == null) no.push(`Sulco inicial assumido: ${d.treadNew} mm`);
        if (!d.custo) no.push('Sem custo, fica fora do CPK');
        if (status === 'montado' && !er.length) { const kk = v.id + pos; if ((pneuEm(v.id, pos) && !(ex && pneuEm(v.id, pos).id === ex.id)) || ocup.has(kk)) er.push(`${posNome(pos)} já está ocupada`); ocup.add(kk); const b = motivoBloqueio({ life }, v, pos); if (b) er.push(b); }
        if (ex) o.pula = 1;
        Object.assign(o, { d, v, pos, status, ex, rot: [fogo, [d.marca, d.modelo].filter(Boolean).join(' '), d.medida, vidaNome(life || 0), d.tread == null ? '' : num(d.tread, 1), status === 'montado' ? `${nomeV(v)} ${pos}` : STATUS[status]] });
      } else {
        checaV(); const t = tx('fogo') ? acharT(tx('fogo')) : v && pos ? pneuEm(v.id, pos) : null, da = lerData(g('data')) ?? hoje(), tr = n('tread', 'Sulco', 0, 0, 40), psi = n('psi', 'Pressão', 0, 0, 200), odo = n('odo', 'Hodômetro', 1);
        if (!t && !er.length) er.push(tx('fogo') ? `Pneu ${tx('fogo')} não cadastrado` : 'Nenhum pneu nessa posição');
        if (Number.isNaN(da)) er.push(`Data "${tx('data')}" inválida`); else if (da > hoje()) er.push('Data no futuro');
        if (tr == null && psi == null) er.push('Sem sulco e sem pressão');
        if (t && t.status !== 'montado') er.push('O pneu não está montado');
        const ul = t && ultima(t); if (t && ul && ul.d > da) er.push(`Já existe medição mais nova (${dbr(ul.d)})`); else if (ul && tr != null && tr > ul.tread + .5) er.push(`Sulco maior que o último registrado (${num(ul.tread, 1)} mm)`);
        const tv = t && S.V.get(t.vid); if (tv && odo != null && t.odo != null && odo < t.odo) er.push('Hodômetro menor que o já registrado no pneu');
        Object.assign(o, { t, d: { d: da, tread: tr, psi, odo }, rot: [t?.fogo || tx('fogo'), tv ? `${nomeV(tv)} ${t.pos}` : tx('vei'), dbr(Number.isNaN(da) ? '' : da), odo == null ? '' : num(odo), tr == null ? '' : num(tr, 1), psi == null ? '' : num(psi)] });
      }
    }
    out.push(o);
  });
  return out;
}
const COLS = { veiculos: ['Placa', 'Frota', 'Tipo', 'Eixos', 'Unidade', 'Hodômetro'], pneus: ['Nº de fogo', 'Marca e modelo', 'Medida', 'Vida', 'Sulco', 'Destino'], medicoes: ['Pneu', 'Veículo', 'Data', 'Hodômetro', 'Sulco', 'Pressão'] };

// Registros aprovados viram documentos para gravar.
function documentos(tipo, R) {
  const V = new Map(), T = new Map(), H = hoje();
  for (const o of R) {
    if (o.er.length || o.pula) continue;
    if (tipo === 'veiculos') {
      const v = o.ex ? clone(o.ex) : { id: uid('v'), log: [] };
      for (const [k, x] of Object.entries(o.d)) if (k !== 'odo' && x !== '' && x != null) v[k] = x;
      v.estepes ??= 0; v.placa ??= ''; v.frota ??= '';
      if (o.d.odo != null) logOdo(v, o.d.odo, H);
      V.set(v.id, v);
    } else if (tipo === 'pneus') {
      let t = novoPneu(o.d);
      if (o.status === 'montado') { t = opMontar(t, o.v, o.pos, H); const u = t.rd[t.rd.length - 1]; u.v = o.v.id; u.p = o.pos; }
      else t.status = o.status;
      if (o.status === 'sucata') t.motivo = 'Outro';
      T.set(t.id, t);
    }
  }
  if (tipo === 'medicoes') for (const o of R.filter(o => !o.er.length).sort((a, b) => a.d.d < b.d.d ? -1 : 1)) {
    const t = T.get(o.t.id) || clone(o.t), v = V.get(t.vid) || clone(S.V.get(t.vid));
    if (o.d.odo != null) { avancar(t, Math.max(o.d.odo, t.odo || 0)); logOdo(v, o.d.odo, o.d.d); V.set(v.id, v); }
    medir(t, { ...o.d, v: v.id, p: t.pos, i: 1 }); T.set(t.id, t);
  }
  return { V: [...V.values()], T: [...T.values()] };
}
async function planilha(abas) {
  const X = await xlsx(), wb = X.utils.book_new();
  for (const [n, L] of abas) { const ws = X.utils.aoa_to_sheet(L); ws['!cols'] = L[0].map((_, i) => ({ wch: Math.min(60, Math.max(10, ...L.slice(0, 50).map(r => String(r[i] ?? '').length + 2))) })); X.utils.book_append_sheet(wb, ws, n); }
  return new Blob([X.write(wb, { type: 'array', bookType: 'xlsx' })]);
}

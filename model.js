// Modelo de dados e cálculos. Nada aqui toca na tela.
const DAY = 864e5;
const pad = n => String(n).padStart(2, '0');
const iso = d => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const hoje = () => iso(new Date());
const dt = s => { const [y, m, d] = String(s).split('-').map(Number); return new Date(y, m - 1, d || 1); };
const dias = (a, b) => Math.round((dt(b) - dt(a)) / DAY);
const maisDias = (s, n) => { const d = dt(s); d.setDate(d.getDate() + n); return iso(d); };
const uid = p => p + Date.now().toString(36) + Math.random().toString(36).slice(2, 7);
const clone = o => o == null ? o : JSON.parse(JSON.stringify(o));
const semAcento = s => String(s ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().trim();
const chave = s => semAcento(s).replace(/[^a-z0-9]/g, '');
const soma = (a, f) => a.reduce((n, x) => n + (f(x) || 0), 0);

// Eixos, da frente para trás. S = rodado simples, D = rodado duplo.
const LAYOUTS = {
  leve:    { nome: 'Leve 4x2, 4 pneus', ax: 'SS' },
  toco:    { nome: 'Toco 4x2, 6 pneus', ax: 'SD' },
  truck:   { nome: 'Truck 6x2 ou 6x4, 10 pneus', ax: 'SDD' },
  bitruck: { nome: 'Bitruck 8x2 ou 8x4, 12 pneus', ax: 'SSDD' },
  semi2:   { nome: 'Semirreboque 2 eixos, 8 pneus', ax: 'DD', reb: 1 },
  semi3:   { nome: 'Semirreboque 3 eixos, 12 pneus', ax: 'DDD', reb: 1 },
};
const TIPOS = ['Caminhão compactador', 'Roll-on roll-off', 'Poliguindaste', 'Caminhão basculante', 'Carroceria ou baú', 'Cavalo mecânico', 'Semirreboque', 'Ônibus', 'Micro-ônibus', 'Utilitário', 'Máquina'];
const STATUS = { montado: 'Rodando', estoque: 'Estoque', recapagem: 'Na recapadora', manutencao: 'Em manutenção', sucata: 'Descartado' };
const MOTIVOS = ['Desgaste normal', 'Corte ou perfuração', 'Avaria no costado', 'Desgaste irregular', 'Separação de banda', 'Acidente', 'Outro'];
const vidaNome = n => n > 0 ? `${n}ª recapagem` : 'Novo';

const CFG0 = { legal: 1.6, retirada: 3, atencao: 5, tolPsi: 10, tolPsiCrit: 20, difDuplo: 3, diasInsp: 30, maxRecap: 2, precoNovo: 2300, precoRecap: 680, sulcoRecap: 14 };

const S = { modo: 'carregando', V: new Map(), T: new Map(), L: new Map(), E: { q: new Map(), ev: new Map() }, P: { c: new Map(), a: new Map(), v: 0 }, W: { c: new Map(), a: new Map(), v: 0 }, K: { p: new Map(), f: new Map(), c: new Map(), l: new Map(), o: new Map(), b: new Map(), z: new Map(), m: new Map(), v: 0 }, O: { f: new Map(), r: {}, v: 0 }, cfg: { ...CFG0 } };
// centro de custo do veículo: a lista é a do estoque; o que for gasto com o veículo vai para ele
const centrosV = s => [...(S.K?.z?.values() || [])].filter(z => z.ativo || z.id === s).sort((a, b) => a.nome.localeCompare(b.nome, 'pt-BR')), nomeCc = id => S.K?.z?.get(id)?.nome || '', opCc = (s, v = 'Sem centro de custo') => [['', v], ...centrosV(s).map(z => [z.id, z.nome])];

function posicoes(v) {
  const L = LAYOUTS[v.layout] || LAYOUTS.truck, out = [];
  [...L.ax].forEach((a, i) => {
    const n = i + 1;
    (a === 'S' ? ['E', 'D'] : ['EE', 'EI', 'DI', 'DE']).forEach(s => out.push({ id: n + s, eixo: n, lado: s, est: false }));
  });
  for (let i = 1; i <= (+v.estepes || 0); i++) out.push({ id: 'EST' + i, est: true });
  return out;
}
function posNome(p) {
  if (!p) return '';
  if (p.startsWith('EST')) return 'Estepe ' + p.slice(3);
  const s = p.slice(1);
  return `Eixo ${p[0]}, ` + { E: 'esquerdo', D: 'direito', EE: 'esquerdo externo', EI: 'esquerdo interno', DI: 'direito interno', DE: 'direito externo' }[s];
}
const dianteiro = (v, p) => !(LAYOUTS[v.layout] || {}).reb && (p[0] === '1' || (p[0] === '2' && v.layout === 'bitruck'));
const psiAlvo = (v, p) => +(dianteiro(v, p) ? v.psiD : v.psiT) || 0;
const ehOnibus = v => /onibus/.test(semAcento(v.tipo));

const pneusDe = vid => [...S.T.values()].filter(t => t.status === 'montado' && t.vid === vid);
const pneuEm = (vid, p) => pneusDe(vid).find(t => t.pos === p);
const nomeV = v => v ? [v.frota, v.placa].filter(Boolean).join(' · ') : '';

const custo = t => soma(t.ev || [], e => e.c);
const kmAtual = t => {
  const v = t.status === 'montado' && !String(t.pos).startsWith('EST') && S.V.get(t.vid);
  return (t.km || 0) + (v && v.odo != null && t.odo != null ? Math.max(0, v.odo - t.odo) : 0);
};
const cpk = t => { const k = kmAtual(t), c = custo(t); return k >= 1000 && c > 0 ? c / k : null; };
const ultima = t => [...(t.rd || [])].reverse().find(r => r.tread != null);
// mm de borracha gastos por km, na vida atual
function desgaste(t) {
  const u = ultima(t);
  if (!u || !t.treadNew) return null;
  const km = u.km - (t.lifeKm || 0), mm = t.treadNew - u.tread;
  return km >= 1000 && mm > 0 ? mm / km : null;
}
// custo dividido pelo km que o pneu deve completar até o limite de retirada
function cpkProj(t) {
  const w = desgaste(t), u = ultima(t), c = custo(t);
  if (!w || !c) return null;
  const km = u.km + Math.max(0, u.tread - S.cfg.retirada) / w;
  return km > 0 ? c / km : null;
}
function kmMes(v) {
  const L = (v.log || []).filter(x => dias(x.d, hoje()) <= 200);
  if (L.length > 1) {
    const a = L[0], b = L[L.length - 1], n = dias(a.d, b.d);
    if (n >= 14 && b.odo > a.odo) return (b.odo - a.odo) / n * 30;
  }
  return +v.kmMes || null;
}
function previsao(t) {
  if (t.status !== 'montado' || String(t.pos).startsWith('EST')) return null;
  const v = S.V.get(t.vid), u = ultima(t), w = desgaste(t), m = v && kmMes(v);
  if (!v || !u || !m) return null;
  if (u.tread <= S.cfg.retirada) return { km: 0, dias: 0, data: hoje() };
  if (!w) return null;
  const km = Math.max(0, (u.tread - S.cfg.retirada) / w - (kmAtual(t) - u.km)), n = Math.round(km / (m / 30));
  return { km, dias: n, data: maisDias(hoje(), Math.min(n, 3650)) };
}
const podeRecapar = t => (t.life || 0) < S.cfg.maxRecap;

// nível: 0 em dia, 1 atenção, 2 crítico; null sem medição
function saude(t) {
  const C = S.cfg, u = ultima(t), por = [];
  let n = u ? 0 : null;
  const add = (k, tipo, txt) => { n = Math.max(n ?? 0, k); por.push({ k, tipo, txt }); };
  if (u) {
    if (u.tread < C.legal) add(2, 'legal', `Sulco de ${num(u.tread, 1)} mm, abaixo do mínimo legal de ${num(C.legal, 1)} mm`);
    else if (u.tread <= C.retirada) add(2, 'sulco', `Sulco de ${num(u.tread, 1)} mm, no limite de retirada`);
    else if (u.tread <= C.atencao) add(1, 'atencao', `Sulco de ${num(u.tread, 1)} mm, perto da retirada`);
  }
  const v = t.status === 'montado' && S.V.get(t.vid);
  if (v) {
    const alvo = psiAlvo(v, t.pos), est = t.pos.startsWith('EST');
    const p = [...(t.rd || [])].reverse().find(r => r.psi != null);
    if (p && alvo && !est) {
      const d = (p.psi - alvo) / alvo * 100;
      if (Math.abs(d) > C.tolPsi) add(Math.abs(d) > C.tolPsiCrit ? 2 : 1, 'pressao', `Pressão de ${num(p.psi)} psi, ${num(Math.abs(d))}% ${d < 0 ? 'abaixo' : 'acima'} do recomendado (${num(alvo)} psi)`);
    }
    if (u && t.pos.length === 3 && !est) {
      const par = pneuEm(v.id, t.pos.slice(0, 2) + (t.pos[2] === 'E' ? 'I' : 'E')), up = par && ultima(par);
      if (up && Math.abs(up.tread - u.tread) > C.difDuplo) add(1, 'duplo', `Diferença de ${num(Math.abs(up.tread - u.tread), 1)} mm para o par do rodado duplo`);
    }
    if (ehOnibus(v) && t.life > 0 && t.pos[0] === '1') add(2, 'norma', 'Pneu reformado no eixo dianteiro de ônibus, proibido pela Resolução Contran 913/2022');
  }
  return { n, por };
}
function ultimaInsp(v) {
  let d = null;
  for (const t of pneusDe(v.id)) for (const r of t.rd || []) if (r.v === v.id && r.i && (!d || r.d > d)) d = r.d;
  return d;
}

// km acumulado em uma data, por interpolação das medições; null antes do primeiro registro
function kmEm(t, d) {
  const R = t.rd || [];
  if (!R.length || R[0].d > d) return null;
  if (d >= hoje()) return kmAtual(t);
  for (let i = R.length - 1; i >= 0; i--) if (R[i].d <= d) {
    const a = R[i], b = R[i + 1];
    if (!b) return a.km;
    const n = dias(a.d, b.d);
    return n ? a.km + (b.km - a.km) * dias(a.d, d) / n : b.km;
  }
}
function cpkFrota(L, d = hoje()) {
  let c = 0, k = 0;
  for (const t of L) {
    const km = kmEm(t, d); if (!km || km < 1) continue;
    const ct = soma((t.ev || []).filter(e => e.d <= d), e => e.c); if (!ct) continue;
    c += ct; k += km;
  }
  return k >= 1000 ? c / k : null;
}
const veiculoRef = t => S.V.get(t.vid || [...(t.rd || [])].reverse().find(r => r.v)?.v);

// --- operações: devolvem os documentos alterados, sem gravar ---
function avancar(t, odo) { // soma ao pneu o que o veículo rodou desde a última conta
  if (odo == null) return;
  if (t.odo != null && odo > t.odo && !String(t.pos).startsWith('EST')) t.km = (t.km || 0) + odo - t.odo;
  t.odo = odo;
}
function logOdo(v, odo, d) {
  if (odo == null || isNaN(odo)) return;
  v.odo = Math.max(+v.odo || 0, odo);
  v.log = (v.log || []).filter(x => x.d !== d && x.odo <= odo);
  v.log.push({ d, odo }); v.log.sort((a, b) => a.d < b.d ? -1 : 1); v.log = v.log.slice(-40);
}
function medir(t, r) {
  t.rd = t.rd || [];
  const x = { d: r.d, km: Math.round(t.km || 0) };
  if (r.tread != null) x.tread = r.tread;
  if (r.psi != null) x.psi = r.psi;
  if (r.v) { x.v = r.v; x.p = r.p; }
  if (r.i) x.i = 1;
  t.rd.push(x);
  t.rd.sort((a, b) => a.d < b.d ? -1 : a.d > b.d ? 1 : a.km - b.km);
  if (t.rd.length > 80) t.rd.splice(1, t.rd.length - 80);
}
const evento = (t, d, tipo, c, n) => { (t.ev = t.ev || []).push({ d, t: tipo, c: c || 0, n: n || '' }); t.ev.sort((a, b) => a.d < b.d ? -1 : a.d > b.d ? 1 : 0); };

function opMontar(t, v, pos, d) {
  t = clone(t);
  Object.assign(t, { status: 'montado', vid: v.id, pos, odo: v.odo ?? null, unid: v.unid || t.unid || '' });
  evento(t, d, 'montagem', 0, `${nomeV(v)}, ${posNome(pos)}`);
  return t;
}
function opRetirar(t, dest, d, motivo, c) {
  const v = S.V.get(t.vid); t = clone(t);
  if (v) avancar(t, v.odo);
  const u = ultima(t);
  medir(t, { d, tread: u?.tread, v: v?.id, p: t.pos });
  evento(t, d, dest === 'sucata' ? 'descarte' : dest === 'recapagem' ? 'envio' : dest === 'manutencao' ? 'manutenção' : v ? 'retirada' : 'retorno', c || 0, [motivo, v && `${nomeV(v)}, ${posNome(t.pos)}`].filter(Boolean).join('. '));
  if (dest === 'sucata') t.motivo = motivo || 'Outro';
  Object.assign(t, { status: dest, vid: null, pos: null, odo: null });
  return t;
}
function opRodizio(v, a, b, d) {
  const A = pneuEm(v.id, a), B = pneuEm(v.id, b), out = [];
  for (const [t, p] of [[A, b], [B, a]]) if (t) {
    const n = clone(t); avancar(n, v.odo);
    evento(n, d, 'rodízio', 0, `De ${posNome(n.pos)} para ${posNome(p)}`);
    n.pos = p; n.odo = v.odo ?? null; out.push(n);
  }
  return out;
}
function motivoBloqueio(t, v, pos) {
  if (ehOnibus(v) && pos[0] === '1' && t.life > 0) return 'Pneu reformado não pode rodar no eixo dianteiro de ônibus e micro-ônibus (Resolução Contran 913/2022).';
  return '';
}
function novoPneu(f) {
  const t = { id: uid('t'), fogo: String(f.fogo).trim(), marca: f.marca || '', modelo: f.modelo || '', medida: f.medida || '', dot: f.dot || '', rfid: f.rfid || '', unid: f.unid || '', life: f.life || 0, status: 'estoque', vid: null, pos: null, odo: null, km: f.km || 0, treadNew: f.treadNew ?? null, lifeKm: f.life > 0 ? (f.lifeKm ?? null) : 0, ev: [], rd: [] };
  const d = f.data || hoje();
  evento(t, d, 'compra', f.custo || 0, '');
  // km anterior ao cadastro sem o início da vida atual: o ritmo passa a contar das próximas medições
  if (t.life > 0 && t.lifeKm == null) { t.lifeKm = t.km; if (f.tread != null && t.km > 0) t.treadNew = f.tread; }
  medir(t, { d: t.km > 0 ? hoje() : d, tread: f.tread ?? f.treadNew, psi: f.psi });
  return t;
}

// --- números em pt-BR ---
const num = (n, c = 0) => n == null || isNaN(n) ? '–' : n.toLocaleString('pt-BR', { minimumFractionDigits: c, maximumFractionDigits: c });
const brl = (n, c = 0) => n == null || isNaN(n) ? '–' : n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL', minimumFractionDigits: c, maximumFractionDigits: c });
const brlk = n => n >= 1e6 ? `R$ ${num(n / 1e6, 1)} mi` : n >= 1e4 ? `R$ ${num(n / 1e3)} mil` : brl(n);
const dbr = s => s ? s.split('-').reverse().join('/') : '–';
const MES = ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'];
// milhar=true trata "125.430" como 125430; em sulco e pressão o ponto é decimal
function lerNum(x, milhar) {
  if (x == null || x === '') return null;
  if (typeof x === 'number') return isFinite(x) ? x : null;
  let s = String(x).replace(/r\$|psi|mm|km|\s/gi, '');
  if (!s) return null;
  if (s.includes(',')) s = s.replace(/\./g, '').replace(',', '.');
  else if (milhar && /^-?\d{1,3}(\.\d{3})+$/.test(s)) s = s.replace(/\./g, '');
  return /^-?\d+(\.\d+)?$/.test(s) ? +s : NaN;
}

// --- frota de exemplo: gerada na hora, nunca gravada ---
function gerarExemplo() {
  let s = 20260117; const R = () => ((s = Math.imul(s ^ s >>> 15, 2246822519) + 0x6D2B79F5 | 0) >>> 0) / 4294967296;
  const rr = (a, b) => a + R() * (b - a), pick = a => a[Math.floor(R() * a.length)];
  const V = new Map(), T = new Map(), H = hoje(); let fogo = 1040;
  const marcas = [['Michelin', 'X Multi Z', 2580, .86], ['Bridgestone', 'R268', 2390, .95], ['Pirelli', 'FR:01', 2240, 1], ['Goodyear', 'KMax S', 2310, 1.02], ['Continental', 'HSR2', 2350, .98], ['Dunlop', 'SP 320', 1820, 1.24]];
  const base = [['CP-01','Caminhão compactador','Mercedes-Benz','Atego 1719','toco'],['CP-02','Caminhão compactador','Volkswagen','Constellation 17.230','toco'],['CP-03','Caminhão compactador','Volkswagen','Constellation 17.230','toco'],['CP-04','Caminhão compactador','Mercedes-Benz','Atego 2430','truck'],['CP-05','Caminhão compactador','Mercedes-Benz','Atego 2430','truck'],['CP-06','Caminhão compactador','Volkswagen','Constellation 24.280','truck'],['RO-01','Roll-on roll-off','Scania','P 320','truck'],['RO-02','Roll-on roll-off','Volvo','VM 330','bitruck'],['RO-03','Roll-on roll-off','Volvo','VM 330','bitruck'],['PG-01','Poliguindaste','Ford','Cargo 1719','toco'],['PG-02','Poliguindaste','Iveco','Tector 170E21','toco'],['BC-01','Caminhão basculante','Mercedes-Benz','Axor 3131','truck'],['BC-02','Caminhão basculante','Scania','P 360','bitruck'],['CV-01','Cavalo mecânico','Volvo','FH 460','truck'],['SR-01','Semirreboque','Librelato','Basculante','semi3'],['UT-01','Utilitário','Iveco','Daily 35-150','leve']];
  const placas = ['RTB4E17','QXM2A08','RUD9F33','SGK1C52','RVA7H20','PLN3B94','SHC5D61','RZE8G45','TAB0J12','QKP6I79','RWF2E30','SDL9A57','TBN4C83','RXH1D06','SQU7F28','RYM3G91'];
  const mk = (life, meses, vid, pos, unid, kmM, fator, ant) => {
    const [m, mod, preco, dur] = pick(marcas), leve = V.get(vid)?.layout === 'leve';
    const w = .00026 * dur * fator * rr(.85, 1.18), ini = maisDias(H, -Math.round(meses * 30.4));
    const t = { id: 'ex' + fogo, fogo: String(fogo++), marca: m, modelo: leve ? 'Transporte' : mod, medida: leve ? '225/75R16C' : vid && V.get(vid).layout.startsWith('semi') ? '295/80R22.5' : '275/80R22.5', dot: pad(Math.ceil(rr(1, 50))) + ini.slice(2, 4), rfid: '', unid, life: 0, status: 'montado', vid, pos, km: 0, treadNew: 16, lifeKm: 0, ev: [], rd: [{ d: ini, km: 0, tread: 16 }] };
    t.ev.push({ d: ini, t: 'compra', c: leve ? 980 : Math.round(preco * rr(.95, 1.05)), n: '' });
    let tr = 16; const est = pos?.startsWith('EST'), N = Math.max(1, Math.floor(meses));
    for (let i = 1; i <= N; i++) {
      const d = maisDias(ini, Math.round(i * (meses * 30.4 - 4) / N)), k = est ? 0 : kmM * rr(.93, 1.07);
      t.km += k; tr -= k * w;
      if (tr < 3.4 && t.life < 2 && (i < N - 1 || R() < .6)) { t.life++; t.ev.push({ d, t: 'recapagem', c: Math.round(rr(610, 740)), n: '' }); tr = 14; t.treadNew = 14; t.lifeKm = Math.round(t.km); }
      else if (tr < 3.2 && t.life === 2 && i < N - 1) { Object.assign(t, { life: 0, km: 0, lifeKm: 0, treadNew: 16, ev: [{ d, t: 'compra', c: Math.round(preco * rr(.97, 1.08)), n: '' }], rd: [{ d, km: 0, tread: 16 }] }); tr = 16; continue; }
      if (tr < 1.9) tr = rr(1.9, 2.8);
      const al = vid ? psiAlvo(V.get(vid), pos) : 110, desv = R() < .05 ? rr(.72, .86) : rr(.95, 1.03);
      t.rd.push({ d, km: Math.round(t.km), tread: +tr.toFixed(1), psi: Math.round(al * desv), v: vid || ant, p: pos || '2EE', i: 1 });
      if (R() < .012) t.ev.push({ d, t: 'conserto', c: Math.round(rr(70, 160)), n: 'Furo na banda' });
    }
    t.km = Math.round(t.km); T.set(t.id, t); return t;
  };
  base.forEach(([fr, tipo, marca, modelo, layout], i) => {
    const id = 'exv' + i, km = Math.round(tipo === 'Cavalo mecânico' || tipo === 'Semirreboque' ? 7200 : rr(2500, 4100)), odo = Math.round(rr(90, 380) * 1000);
    const v = { id, placa: placas[i], frota: fr, tipo, marca, modelo, ano: Math.round(rr(2017, 2025)), layout, estepes: layout === 'leve' || layout.startsWith('semi') ? 0 : 1, unid: i % 3 === 2 ? 'Base Sul' : 'Matriz', odo, kmMes: km, psiD: layout === 'leve' ? 65 : 115, psiT: layout === 'leve' ? 65 : 105, log: [] };
    for (let k = 6; k >= 0; k--) v.log.push({ d: maisDias(H, -k * 30 - 4), odo: Math.round(odo - k * km) });
    V.set(id, v); S.V = V;
    const lote = {}, atraso = i === 9;
    posicoes(v).forEach(p => { const g = p.est ? 'e' : p.eixo; lote[g] ??= rr(9, 31); mk(0, Math.max(1.5, lote[g] + rr(-.4, .4)), id, p.id, v.unid, km, p.est ? 1 : dianteiro(v, p.id) ? .86 : p.eixo === 2 ? 1.1 : 1); });
    for (const t of T.values()) if (t.vid === id) { t.odo = odo; if (atraso) t.rd = t.rd.filter(r => r.d < maisDias(H, -40) || r.d === t.rd[0].d); }
  });
  const ids = [...V.keys()];
  for (let i = 0; i < 9; i++) mk(0, 1, null, null, i % 3 ? 'Matriz' : 'Base Sul', 0, 1), Object.assign([...T.values()].pop(), { status: 'estoque', km: 0, rd: [{ d: maisDias(H, -20), km: 0, tread: 16 }] });
  for (let i = 0; i < 7; i++) { const t = mk(0, rr(11, 15), null, null, 'Matriz', 3200, 1, pick(ids)); t.status = 'recapagem'; t.ev.push({ d: maisDias(H, -Math.round(rr(3, 24))), t: 'envio', c: 0, n: '' }); t.ev.sort((a, b) => a.d < b.d ? -1 : 1); }
  for (let i = 0; i < 17; i++) { const t = mk(0, rr(15, 26), null, null, i % 3 ? 'Matriz' : 'Base Sul', 3100, 1.1, pick(ids)), c = maisDias(H, -Math.round(rr(5, 330))); t.rd = t.rd.filter((r, k) => k < 2 || r.d <= c); t.ev = t.ev.filter(e => e.d <= c); t.km = t.rd[t.rd.length - 1].km; t.status = 'sucata'; t.motivo = pick([MOTIVOS[0], MOTIVOS[0], MOTIVOS[1], MOTIVOS[1], MOTIVOS[1], MOTIVOS[2], MOTIVOS[2], MOTIVOS[3], MOTIVOS[4]]); t.ev.push({ d: c, t: 'descarte', c: 0, n: t.motivo }); }
  for (const t of T.values()) { t.life = t.ev.filter(e => e.t === 'recapagem').length; if (!t.life) { t.treadNew = 16; t.lifeKm = 0; } }
  return { V, T };
}

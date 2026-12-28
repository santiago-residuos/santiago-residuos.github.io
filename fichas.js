// Fichas de controle de coleta: contas, conferência e leitura das planilhas. Sem telas, para poder testar separado.
const SERV = { dom: 'Domiciliar', dif: 'Difícil acesso', rsi: 'RSSS infectante', rst: 'RSSS tratados', sel: 'Seletiva', out: 'Outros' };
// o que muda de um serviço para outro: horímetro e pesagem com tíquete obrigatórios, grupo do resíduo e o peso acima do qual a tela avisa
const REGRA = { dom: { hor: 1, pes: 1, max: 12500 }, dif: { hor: 1, pes: 1, max: 5500 }, rsi: { hor: 1, peso: 1, grupo: 1, max: 3500 }, rst: { hor: 1, peso: 1, grupo: 1, max: 3500 }, sel: { max: 2500 }, out: { max: 15000 } };
// centro de custo de cada serviço, igual a pneus.ficha_centro no banco. Outros aceita só caminhão de centro sem serviço próprio, como o de RCC
const CC_SERV = { dom: 'cc2', dif: 'cc1', rsi: 'cc3', rst: 'cc3', sel: 'cc5' }, servDoCc = (s, cc) => !!cc && (s === 'out' ? !Object.values(CC_SERV).includes(cc) : CC_SERV[s] === cc);
const horaMin = s => s ? +s.slice(0, 2) * 60 + +s.slice(3, 5) : null, minutos = (a, b) => a && b ? (horaMin(b) - horaMin(a) + 1440) % 1440 : null; // passa da meia-noite
const hTxt = m => m == null ? '–' : `${Math.floor(m / 60)}h${String(Math.round(m % 60)).padStart(2, '0')}`;
// "1508", "15:08", "15h08", "11;46" e "10;25" viram 15:08, 11:46 e 10:25; NaN quando não dá para entender
function lerHora(s) {
  s = String(s ?? '').trim(); if (!s) return null; let m = s.match(/^(\d{1,2})\D+(\d{1,2})(\D+\d{1,2})?\D*$/) || s.match(/^(\d{1,2})(\d{2})$/) || s.match(/^(\d{1,2})\D*$/); if (!m) return NaN;
  const h = +m[1], n = +(m[2] || 0); return h > 23 || n > 59 ? NaN : `${String(h).padStart(2, '0')}:${String(n).padStart(2, '0')}`;
}
const somaV = (f, k) => f.viagens.reduce((a, v) => a + (k(v) || 0), 0), dif = (a, b) => a == null || b == null ? null : b - a;
function contaF(f) { // totais da ficha, com as mesmas contas das planilhas
  const V = f.viagens, km = dif(f.km_ini, f.km_fim), tot = minutos(f.saida, f.chegada); let des = 0, kmDes = 0, bal = 0, fila = 0;
  V.forEach((v, i) => { const a = V[i - 1], h = i ? a.dh || a.bh || a.fh : f.saida, k = i ? a.dk ?? a.bk ?? a.fk : f.km_ini, m = minutos(h, v.ih), q = dif(k, v.ik); if (m != null && m < 720) des += m; if (q > 0 && q < 300) kmDes += q; const b = minutos(v.fh, v.bh), d = minutos(v.bh, v.dh); if (b != null && b < 720) bal += b; if (d != null && d < 720) fila += d; });
  const kc = somaV(f, v => { const x = dif(v.ik, v.fk); return x >= 0 && x < 400 ? x : 0; }), mc = somaV(f, v => { const x = minutos(v.ih, v.fh); return x < 960 ? x : 0; });
  return { km: km >= 0 && km <= 500 ? km : null, kc, kmDes, tot, mc, des, bal, fila, hor: dif(f.hor_ini, f.hor_fim), peso: somaV(f, v => v.p), nv: V.filter(v => v.ih || v.ik != null || v.bh).length };
}
// o que não bate na ficha. tiq: tíquete -> quantas vezes aparece; ant: ficha anterior do mesmo caminhão
function avisosF(f, tiq, ant) {
  const o = [], c = contaF(f), R = REGRA[f.servico], n = x => num(x), bruto = dif(f.km_ini, f.km_fim);
  if (bruto < 0) o.push(`KM de chegada (${n(f.km_fim)}) menor que o de saída (${n(f.km_ini)})`); else if (bruto > 300) o.push(`Rodou ${n(bruto)} km em uma saída`);
  if (c.hor < 0) o.push('Horímetro de chegada menor que o de saída'); else if (c.hor > 0 && c.tot != null && c.hor * 60 > c.tot + 180) o.push(`Horímetro subiu ${num(c.hor, c.hor % 1 ? 1 : 0)} h em ${hTxt(c.tot)} de serviço`);
  if (c.tot > 960) o.push(`${hTxt(c.tot)} entre a saída e a chegada`);
  // compara cada leitura com a anterior; a que não bate não serve de base para a próxima, para apontar só o número errado
  let k = f.km_ini, onde = 'o da saída', u = f.saida, uo = 'a saída';
  const passo = (x, nome) => { if (x == null) return; if (k != null && (x < k || x - k > 300)) o.push(x < k ? `KM ${nome} (${n(x)}) menor que ${onde} (${n(k)})` : `KM ${nome} (${n(x)}) salta ${n(x - k)} km`); else { k = x; onde = `o ${nome}`; } };
  const hora = (x, nome) => { if (!x) return; if (u && minutos(u, x) > 720) o.push(`Hora ${nome} (${x}) antes d${uo} (${u.slice(0, 5)})`); else { u = x; uo = nome.replace(/^d/, ''); } };
  f.viagens.forEach((v, i) => {
    const q = `${i + 1}ª viagem`; passo(v.ik, `do início da ${q}`); passo(v.fk, `do término da ${q}`); passo(v.bk, `da balança da ${q}`); passo(v.dk, `da descarga da ${q}`); hora(v.ih, `do início da ${q}`); hora(v.fh, `do término da ${q}`); hora(v.bh, `da balança da ${q}`); hora(v.dh, `da descarga da ${q}`);
    if (v.p > R.max) o.push(`${q} com ${n(v.p)} kg, acima do comum`);
    if (R.pes && v.p && !v.t) o.push(`${q} sem tíquete`); if ((R.pes || R.peso) && (v.t || v.bh) && !v.p) o.push(`${q} sem peso`);
    if (v.t && /^\d{4,}$/.test(v.t) && tiq?.get(v.t) > 1) o.push(`Tíquete ${v.t} repetido`);
  });
  if (!(bruto < 0)) passo(f.km_fim, 'da chegada'); hora(f.chegada?.slice(0, 5), 'da chegada');
  if (f.vid == null && f.origem !== 'planilha') o.push('Caminhão fora do cadastro');
  if (ant?.km_fim != null && f.km_ini != null) { const x = f.km_ini - ant.km_fim; if (x < -3) o.push(`Saiu com ${n(-x)} km a menos que na última chegada`); else if (x > 100) o.push(`${n(x)} km rodados fora de ficha desde a última chegada`); }
  return o;
}
const turnoDe = h => h ? (h >= '14:30' || h < '05:00' ? 'N' : 'D') : '';

// --- planilhas de coleta ---
const servicoDo = nome => /hosp|rss/i.test(nome) ? 'rsi' : /sel/i.test(nome) ? 'sel' : /6\s*m|dif/i.test(nome) ? 'dif' : /dom|15\s*m/i.test(nome) ? 'dom' : '';
const COLF = [['frota', /^(CAMINHAO|PREFIXO)$/], ['setor', /^SETOR$/], ['data', /^DATA$/], ['saida', /^SAIDA$/], ['chegada', /^CHEGADA$/], ['km_ini', /^KM SAIDA$/], ['km_fim', /^KM CHEGADA$/], ['hor_ini', /^HOR\.? SAIDA$/], ['hor_fim', /^HOR\.? (ENTRADA|CHEGADA)$/], ['motorista', /^MOTORISTA$/], ['substituto', /^MOTORISTA SUBSTITUTO$/], ['coletores', /^COLETOR(ES)?$/], ['vg', /^(VG|VIAGEM)$/],
  ['ih', /^INICIO SETOR$/], ['fh', /^FIM SETOR$/], ['ik', /^KM INICIO$/], ['fk', /^KM FIM$/], ['bh', /^HR BALANCA$/], ['bk', /^KM BALANCA$/], ['dh', /^(HR BALANCA ?2|HR DESCARGA)$/], ['dk', /^(KM BALANCA ?[23]|KM DESCARGA)$/], ['t', /^(TICKET|TIQUETE|NR TIQUETE)$/], ['p', /^(PESO|LIQUIDO)$/]];
const MESN = ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'];
function lerFichas(wb, X, servico) {
  const F = [], rel = { linhas: 0, abas: [], puladas: [], datas: [], horas: 0, sem: [] }, limpa = s => String(s ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase().replace(/\s+/g, ' ').trim();
  const txt = x => String(x ?? '').trim(), n = x => { if (typeof x === 'number') return isFinite(x) && x >= 0 ? x : null; const d = txt(x).replace(/\D/g, ''); return d ? +d : null; };
  const hora = x => { if (x == null || x === '') return ''; if (typeof x === 'number') { const m = Math.round((x % 1) * 1440) % 1440; return `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`; } const h = lerHora(x); if (typeof h === 'string') { if (!/^\d{1,2}:\d{2}$/.test(txt(x))) rel.horas++; return h; } return ''; };
  wb.SheetNames.forEach((nome, ia) => {
    const s = wb.Sheets[nome]; if (!s?.['!ref']) return; const r = X.utils.decode_range(s['!ref']); r.e.c = Math.min(r.e.c, 45); r.e.r = Math.min(r.e.r, 20000); // há planilhas com milhares de colunas vazias formatadas
    const L = X.utils.sheet_to_json(s, { header: 1, raw: true, defval: null, blankrows: true, range: r }), hi = L.slice(0, 15).findIndex(l => l.some(c => /^(CAMINHAO|PREFIXO)$/.test(limpa(c))) && l.some(c => limpa(c) === 'DATA')); if (hi < 0) return;
    if (wb.Workbook?.Sheets?.[ia]?.Hidden) { rel.puladas.push(nome.trim()); return; }
    const cab = L[hi].map(limpa), I = Object.fromEntries(COLF.map(([k, re]) => [k, cab.findIndex(c => re.test(c))])), ms = MESN.map((m, i) => limpa(nome).toLowerCase().includes(m) ? i + 1 : 0).filter(Boolean), so = ms.length === 1 ? ms[0] : 0;
    const dia = x => { if (typeof x === 'number' && x > 20000 && x < 80000) { const d = X.SSF.parse_date_code(x); return `${d.y}-${String(d.m).padStart(2, '0')}-${String(d.d).padStart(2, '0')}`; } const m = txt(x).match(/^(\d{1,2})\/(\d{1,2})\/(\d{2,4})$/); return m ? `${m[3].length < 4 ? 20 + m[3] : m[3]}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}` : ''; };
    const R = L.slice(hi + 1).map((l, i) => ({ g: k => I[k] < 0 ? null : l[I[k]], n: hi + 2 + i })).filter(x => txt(x.g('frota')) && ['ih', 'fh', 'ik', 'fk', 'km_ini', 'km_fim', 'p', 'saida'].some(k => { const v = x.g(k); return v != null && v !== '' && v !== 0; })), D = R.map(x => dia(x.g('data')));
    const abertas = new Map(); rel.abas.push([nome.trim(), R.length]);
    R.forEach((x, i) => {
      rel.linhas++; let data = D[i], nota = ''; const frota = txt(x.g('frota')).toUpperCase(), vg = n(x.g('vg'));
      if (data && so && +data.slice(5, 7) !== so) { const c = data.slice(0, 5) + String(so).padStart(2, '0') + data.slice(7), a = D.slice(0, i).findLast(y => y && +y.slice(5, 7) === so), b = D.slice(i + 1).find(y => y && +y.slice(5, 7) === so); if (a && b && c >= a && c <= b) { nota = `Data ${dbr(data)} corrigida para ${dbr(c)} na importação (aba ${nome.trim()}, linha ${x.n})`; rel.datas.push(`${frota}: ${dbr(data)} virou ${dbr(c)}`); data = c; } }
      const v = {}; for (const k of ['ih', 'fh', 'bh', 'dh']) { const h = hora(x.g(k)); if (h) v[k] = h; } for (const k of ['ik', 'fk', 'bk', 'dk', 'p']) { const y = n(x.g(k)); if (y) v[k] = y; }
      const tq = txt(x.g('t')), gr = tq.match(/^grupo\s*(\w+)\s*(.*)/i); if (gr) { v.g = gr[1].toUpperCase(); if (gr[2]) v.t = gr[2].toUpperCase(); } else if (tq && tq !== '0') v.t = tq.toUpperCase();
      const ki = n(x.g('km_ini')), kf = n(x.g('km_fim')), sai = hora(x.g('saida')), ult = abertas.get(frota), continua = ult && (vg !== 1 || vg == null) && !sai && !ki && (!data || Math.abs(dt(data) - dt(ult.data)) <= 864e5);
      if (continua || (ult && vg > 1 && ki && ki === ult.km_ini && data === ult.data)) { if (Object.keys(v).length) ult.viagens.push(v); return; }
      if (ult && ki && ki === ult.km_ini && sai === ult.saida && data === ult.data) { // a mesma saída digitada em duas linhas: completa a primeira
        const w = ult.viagens.find(y => y.ih && y.ih === v.ih); if (w) Object.assign(w, v); else if (Object.keys(v).length) ult.viagens.push(v);
        if (kf > (ult.km_fim || 0)) ult.km_fim = kf; ult.motorista ||= txt(x.g('motorista')); ult.setor ||= txt(x.g('setor')); ult.chegada ||= hora(x.g('chegada')); ult.hor_fim ||= n(x.g('hor_fim')) || null; return;
      }
      if (!data) { rel.sem.push(`${nome.trim()}, linha ${x.n}: sem data`); return; }
      const f = { servico, frota, data, setor: txt(x.g('setor')).toUpperCase().replace(/\//g, '-'), saida: sai, chegada: hora(x.g('chegada')), km_ini: ki || null, km_fim: kf || null, hor_ini: n(x.g('hor_ini')) || null, hor_fim: n(x.g('hor_fim')) || null, motorista: txt(x.g('motorista')), substituto: txt(x.g('substituto')), coletores: (txt(x.g('coletores')).match(/\d{3,}|\p{L}[\p{L} ]+/gu) || []).slice(0, 8).map(txt), viagens: Object.keys(v).length ? [v] : [], nota };
      if (f.hor_fim > 200000) f.hor_fim = null; f.turno = turnoDe(f.saida || v.ih); abertas.set(frota, f); F.push(f);
    });
  });
  const ids = new Map(); for (const f of F) { const b = `p-${f.servico}-${f.frota}-${f.data}-${(f.saida || f.viagens[0]?.ih || 'x').replace(':', '')}`.replace(/[^A-Za-z0-9_-]/g, '').slice(0, 70), q = (ids.get(b) || 0) + 1; ids.set(b, q); f.id = q > 1 ? `${b}-${q}` : b; }
  return { F, rel };
}

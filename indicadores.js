// Indicadores do painel. Só cálculo: recebe pneus e devolve números, sem tocar na tela.

// o que cada movimento faz com a situação do pneu
const EV_ST = { compra: 'estoque', montagem: 'montado', retirada: 'estoque', envio: 'recapagem', recapagem: 'estoque', 'manutenção': 'manutencao', retorno: 'estoque', descarte: 'sucata' };
const CONSERTOS = ['conserto', 'vulcanização'];
const mediaDe = L => L.length ? soma(L, x => x) / L.length : null;

function mesesAtras(d, n) { const x = dt(d), dia = x.getDate(); x.setDate(1); x.setMonth(x.getMonth() - n); x.setDate(Math.min(dia, new Date(x.getFullYear(), x.getMonth() + 1, 0).getDate())); return iso(x); }
// período escolhido e o anterior, com a mesma duração
function janelas(n, H = hoje()) { const a = mesesAtras(H, n), b = mesesAtras(H, 2 * n); return { ini: maisDias(a, 1), fim: H, antIni: maisDias(b, 1), antFim: a }; }
const inicioT = t => [(t.ev || [])[0]?.d, (t.rd || [])[0]?.d].filter(Boolean).sort()[0] || hoje();

// situação do pneu em uma data passada, reconstruída pelos movimentos; null se ainda não existia
function statusEm(t, d) {
  if (d >= hoje()) return t.status;
  if (inicioT(t) > d) return null;
  const E = (t.ev || []).filter(e => EV_ST[e.t]), prox = E.find(e => e.d > d && e.t !== 'compra'); if (!prox) return t.status;
  const ant = E.filter(e => e.d <= d).pop();
  // sem registro de montagem, um pneu que depois saiu de uso estava rodando
  if (!ant || ant.t === 'compra' || ant.t === 'recapagem') return prox.t === 'montagem' ? 'estoque' : 'montado';
  return EV_ST[ant.t];
}
const leituraEm = (t, d, k) => [...(t.rd || [])].reverse().find(r => r.d <= d && r[k] != null);
const noLimiteEm = (t, d) => { const r = statusEm(t, d) === 'montado' && leituraEm(t, d, 'tread'); return !!r && r.tread <= S.cfg.atencao; };
// null quando não há pressão medida ou recomendada
function pressaoForaEm(t, d) {
  if (statusEm(t, d) !== 'montado') return null;
  const r = leituraEm(t, d, 'psi'), v = r && S.V.get(r.v || t.vid), p = r && (r.p || t.pos); if (!v || !p || p.startsWith('EST')) return null;
  const al = psiAlvo(v, p); return al ? Math.abs(r.psi - al) / al * 100 > S.cfg.tolPsi : null;
}
function contagem(T, d) {
  const o = { total: 0, montado: 0, estoque: 0, recapagem: 0, manutencao: 0, sucata: 0, limite: 0, psi: 0, psiN: 0 };
  for (const t of T) { const s = statusEm(t, d); if (!s) continue; o.total++; o[s]++; if (noLimiteEm(t, d)) o.limite++; const p = pressaoForaEm(t, d); if (p != null) { o.psiN++; if (p) o.psi++; } }
  o.indisp = o.recapagem + o.manutencao;
  return o;
}
function gastos(T, a, b) {
  const o = { compra: 0, recapagem: 0, conserto: 0, descarte: 0, total: 0, nRecap: 0, nConserto: 0 };
  for (const t of T) for (const e of t.ev || []) if ((!a || e.d >= a) && e.d <= b) { const c = e.c || 0, k = CONSERTOS.includes(e.t) ? 'conserto' : e.t in o ? e.t : 'conserto'; o[k] += c; o.total += c; if (e.t === 'recapagem') o.nRecap++; if (CONSERTOS.includes(e.t)) o.nConserto++; }
  return o;
}

// cada vida do pneu (novo, 1ª recapagem...) com o km que ela rende até o limite de retirada
function vidasDe(t) {
  const R = (t.rd || []).filter(r => r.tread != null); if (!R.length) return [];
  const G = [[R[0]]]; for (let i = 1; i < R.length; i++) R[i].tread > R[i - 1].tread + 2 ? G.push([R[i]]) : G[G.length - 1].push(R[i]);
  const u = G.length - 1, rec = (t.ev || []).filter(e => e.t === 'recapagem'), compra = (t.ev || []).find(e => e.t === 'compra')?.c || 0;
  return G.map((g, i) => {
    const n = Math.max(0, (t.life || 0) - u + i), fim = g[g.length - 1], k0 = i === u ? t.lifeKm ?? g[0].km : g[0].km, s0 = i === u ? t.treadNew || g[0].tread : g[0].tread;
    const km = fim.km - k0, mm = s0 - fim.tread, w = km >= 1000 && mm > 0 && (i === u || i > 0 || !g[0].km) ? mm / km : null, rende = w && s0 > S.cfg.retirada ? (s0 - S.cfg.retirada) / w : null, c = n ? rec[rec.length - 1 - (u - i)]?.c || 0 : compra;
    return { t, n, km, rende, c, cpk: rende && c ? c / rende : null };
  });
}
// km total que o pneu deve completar até o limite
function kmTotal(t) { const w = desgaste(t), u = ultima(t); return w && u ? u.km + Math.max(0, u.tread - S.cfg.retirada) / w : null; }
// parte da borracha útil já gasta na vida atual: 1 = chegou ao limite de retirada
function consumo(t) { const u = ultima(t), s0 = t.treadNew; return u && s0 > S.cfg.retirada ? Math.max(0, (s0 - u.tread) / (s0 - S.cfg.retirada)) : null; }
const custoVida = t => { const r = (t.ev || []).filter(e => e.t === 'recapagem'); return t.life && r.length ? r[r.length - 1].c || 0 : (t.ev || []).find(e => e.t === 'compra')?.c || 0; };
const dataDescarte = t => [...(t.ev || [])].reverse().find(e => e.t === 'descarte')?.d;
const naSituacaoDesde = t => [...(t.ev || [])].reverse().find(e => EV_ST[e.t] === t.status)?.d || inicioT(t);
const nConsertos = t => (t.ev || []).filter(e => CONSERTOS.includes(e.t)).length;

// média por grupo com o mínimo de amostras
function porGrupo(L, k, v, min = 1) { const m = new Map(); for (const x of L) { const g = k(x), y = v(x); if (!g || y == null) continue; m.has(g) ? m.get(g).push(y) : m.set(g, [y]); } return [...m].filter(([, l]) => l.length >= min).map(([n, l]) => ({ n, v: mediaDe(l), q: l.length })); }
// pneus rodando que vão render 20% menos que a média dos de mesma medida e vida
function abaixoMedia(T) {
  const L = T.filter(t => t.status === 'montado').map(t => ({ t, r: vidasDe(t).pop() })).filter(x => x.r?.rende), g = x => `${x.t.medida}|${x.r.n > 0}`, M = new Map(porGrupo(L, g, x => x.r.rende, 3).map(x => [x.n, x.v]));
  return L.map(x => ({ t: x.t, rende: x.r.rende, media: M.get(g(x)) })).filter(x => x.media && x.rende < x.media * .8).map(x => ({ ...x, p: x.rende / x.media - 1 })).sort((a, b) => a.p - b.p);
}
// recapados sobre todos que terminaram a primeira vida
function carcacas(T) { const r = T.filter(t => t.life > 0).length, f = T.filter(t => !t.life && t.status === 'sucata').length; return r + f ? { p: r / (r + f), r, n: r + f } : null; }
function descartes(T, a, b) {
  const L = T.filter(t => { const d = t.status === 'sucata' && dataDescarte(t); return d && d >= a && d <= b; }).map(t => { const c = consumo(t); return { t, d: dataDescarte(t), c, cedo: c != null && c < .8, perda: c != null && c < .8 ? custoVida(t) * (1 - c) : 0 }; });
  const M = L.filter(x => x.c != null), cedo = L.filter(x => x.cedo); return { L, med: M.length, cedo, p: M.length ? cedo.length / M.length : null, perda: soma(cedo, x => x.perda) };
}
// preço do novo, ajustado pelo km que o recapado rende, menos o valor pago na recapagem
function economia(T, a, b) {
  const W = T.flatMap(vidasDe).filter(x => x.rende), nv = W.filter(x => !x.n).map(x => x.rende), rc = W.filter(x => x.n).map(x => x.rende), aj = nv.length >= 3 && rc.length >= 3, k = aj ? Math.min(1, mediaDe(rc) / mediaDe(nv)) : 1;
  const E = T.flatMap(t => (t.ev || []).filter(e => e.t === 'recapagem' && e.c > 0 && e.d >= a && e.d <= b));
  return { v: soma(E, e => S.cfg.precoNovo * k - e.c), q: E.length, k, aj };
}

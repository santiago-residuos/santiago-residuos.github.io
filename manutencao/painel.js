// Manutenção: painel de indicadores. O banco manda somas por veículo (frota.ver_gestao); aqui elas são filtradas, juntadas e só então divididas.
const PF = { per: '30', u: '', cc: '', cat: '', mod: '', v: '' };
const PER = [['mes', 'Este mês'], ['30', 'Últimos 30 dias'], ['90', 'Últimos 90 dias'], ['180', 'Últimos 180 dias'], ['365', 'Últimos 12 meses'], ['livre', 'Escolher datas']];
const somaDia = (s, n) => new Date(Date.parse(s + 'T12:00:00Z') + n * 864e5).toISOString().slice(0, 10);
const janela = p => p.per === 'livre' ? { ini: p.ini, fim: p.fim } : p.per === 'mes' ? { ini: hoje().slice(0, 8) + '01', fim: hoje() } : { ini: somaDia(hoje(), 1 - p.per), fim: hoje() };
// consulta por período: mantém o desenho anterior enquanto a nova chega
const CONS = {};
function consulta(o_que, p) {
  const c = CONS[o_que] ||= {}, w = janela(p), k = JSON.stringify(w), marca = k + D.v + D.eu.id;
  if (c.marca !== marca) { c.marca = marca; c.indo = 1; if (c.quem !== D.eu.id) { c.d = null; c.quem = D.eu.id; } ver(o_que, k).then(d => { if (c.marca === marca) { c.d = d; c.erro = null; } }, e => { if (c.marca === marca) { c.erro = e.message; c.d = c.k === k ? c.d : null; } }).finally(() => { if (c.marca === marca) { c.indo = 0; c.k = k; if (c.tela === R[0]) render(); } }); }
  c.tela = R[0]; return c;
}
const op = (L, at) => L.map(([k, n]) => `<option value="${esc(k)}"${String(k) === String(at) ? ' selected' : ''}>${esc(n)}</option>`).join('');
const selF = (g, k, n, L, at) => `<label class="fl"><span>${n}</span><select data-pf="${g}" data-k="${k}"><option value="">Todos</option>${op(L, at)}</select></label>`;
const selPer = (g, p) => `<label class="fl"><span>Período</span><select data-pf="${g}" data-k="per">${op(PER, p.per)}</select></label>${p.per === 'livre' ? `<label class="fl"><span>De</span><input type="date" data-pf="${g}" data-k="ini" value="${p.ini || ''}" max="${hoje()}"></label><label class="fl"><span>Até</span><input type="date" data-pf="${g}" data-k="fim" value="${p.fim || ''}" max="${hoje()}"></label>` : ''}`;
const unicos = (L, f) => [...new Set(L.map(f).filter(x => x != null && x !== ''))].sort((a, b) => String(a).localeCompare(String(b), 'pt-BR', { numeric: true })).map(x => [x, x]);

// ===== contas =====
const S = (L, k) => L.reduce((a, x) => a + (+x[k] || 0), 0), dv = (a, b) => b > 0 ? a / b : null;
const custoDe = x => (+x.pecas || 0) + (+x.mo || 0) + (+x.terceiros || 0);
const hoDe = x => x.ho != null && +x.ho > 0 ? +x.ho : Math.max(0, (+x.hc || 0) - (+x.hi || 0)); // sem horímetro, usa as horas disponíveis
function indic(L, d, pv) {
  const hc = S(L, 'hc'), hi = S(L, 'hi'), hr = S(L, 'hr'), ho = L.reduce((a, x) => a + hoDe(x), 0), est = L.filter(x => !(+x.ho > 0) && +x.hc > 0).length, custo = L.reduce((a, x) => a + custoDe(x), 0), f = S(L, 'falhas');
  const kmL = L.filter(x => +x.km > 0), hoL = L.filter(x => +x.ho > 0), B = d.backlog.filter(pv ? b => pv(b.v) : () => true), pend = B.reduce((a, b) => a + (b.est != null ? Math.max(0, b.est - b.ap) : 0), 0), cap = d.equipe.h ? d.equipe.h * d.equipe.prod / 100 : null;
  return { hc, hi, hr, ho, est, custo, f, df: dv(hc - hi, hc), dm: dv(hc - hr, hc), mtbf: f ? dv(ho, f) : null, mttr: dv(S(L, 'mt_h'), S(L, 'mt_n')), mt_n: S(L, 'mt_n'), km: S(L, 'km'), rkm: dv(kmL.reduce((a, x) => a + custoDe(x), 0), S(kmL, 'km')), rh: dv(hoL.reduce((a, x) => a + custoDe(x), 0), S(hoL, 'ho')), rh_est: hoL.length < L.filter(x => +x.hc > 0).length,
    ader: dv(S(L, 'feitas'), S(L, 'previstas')), feitas: S(L, 'feitas'), previstas: S(L, 'previstas'), n_prev: S(L, 'n_prev'), c_prev: S(L, 'c_prev'), c_corr: S(L, 'c_corr'), pend, semEst: B.filter(b => b.est == null).length, nB: B.length, cap, back: cap ? pend / cap : null,
    pecas: S(L, 'pecas'), mo: S(L, 'mo'), terceiros: S(L, 'terceiros'), comb: S(L, 'comb'), kml: dv(S(L, 'c_km'), S(L, 'c_l')), lh: dv(S(L, 'c_lh'), S(L, 'c_h')), arla: dv(S(L, 'c_arla') * 100, S(L, 'c_larla')), rcomb: dv(L.filter(x => +x.c_km > 0).reduce((a, x) => a + (+x.c_valor || 0), 0), S(L, 'c_km')) };
}
// ===== gráficos =====
const cor = k => `var(--c${k})`, GR = [['pecas', 'Peças', 1], ['mo', 'Mão de obra', 2], ['terceiros', 'Terceiros', 3]];
const pct = (v, c = 1) => v == null ? '–' : `${fix(v * 100, c)}%`;
const compacta = v => Math.abs(v) >= 1e6 ? `${num(v / 1e6, 1)} mi` : Math.abs(v) >= 1e4 ? `${num(v / 1e3, 0)} mil` : num(v, 0);
const passo = m => { const p = 10 ** Math.floor(Math.log10(m || 1)), n = m / p; return (n <= 1 ? .25 : n <= 2 ? .5 : n <= 5 ? 1 : 2) * p; };
const dica = L => esc(JSON.stringify(L)); // [título, [cor ou null, nome, valor]...]
const tabela = (H, L, t = 'Ver os números') => `<details class="dados"><summary>${t}</summary><div class="scroll"><table class="tb"><thead><tr>${H.map((h, i) => `<th${i ? ' class="r"' : ''}>${h}</th>`).join('')}</tr></thead><tbody>${L.map(l => `<tr>${l.map((c, i) => `<td${i ? ' class="r"' : ''}>${esc(c)}</td>`).join('')}</tr>`).join('')}</tbody></table></div></details>`;
const legenda = L => `<div class="leg">${L.map(([k, n]) => `<span><i class="s" style="background:${cor(k)}"></i>${n}</span>`).join('')}</div>`;
const mesN = m => { const [a, n] = m.split('-'); return `${['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'][n - 1]}/${a.slice(2)}`; };
function colunas(M, series) { // M: [{mes, chave: valor}] empilhado
  const tot = M.map(m => series.reduce((a, [k]) => a + (m[k] || 0), 0)), mx = Math.max(...tot, 0); if (!mx) return nada('Nenhum custo lançado nos últimos meses.'); const p = passo(mx), topo = Math.ceil(mx / p) * p, T = Array.from({ length: Math.round(topo / p) + 1 }, (_, i) => i * p);
  return `<div class="colg" role="group" aria-label="Custo por mês"><div class="eixo-y">${T.map(t => `<span style="bottom:${t / topo * 100}%">${compacta(t)}</span>`).join('')}</div><div class="plot">${T.map(t => `<hr style="bottom:${t / topo * 100}%">`).join('')}${M.map((m, i) => `<button type="button" class="col" data-tip="${dica([mesN(m.mes), ...series.map(([k, n, c]) => [c, n, brl(m[k] || 0)]), [null, 'Total', brl(tot[i])]])}" aria-label="${mesN(m.mes)}: ${brl(tot[i])}"><span class="pil" style="height:${tot[i] / topo * 100}%">${series.filter(([k]) => m[k] > 0).map(([k, , c]) => `<i style="flex:${m[k]} 0 0;background:${cor(c)}"></i>`).reverse().join('')}</span><small>${mesN(m.mes)}</small></button>`).join('')}</div></div>${legenda(series.map(([, n, c]) => [c, n]))}${tabela(['Mês', ...series.map(s => s[1]), 'Total'], M.map((m, i) => [mesN(m.mes), ...series.map(([k]) => brl(m[k] || 0)), brl(tot[i])]))}`;
}
function linha(M, nome) { // M: [{mes, v (0 a 1) ou null}]
  const P = M.map((m, i) => ({ ...m, i })).filter(m => m.v != null); if (!P.length) return nada('Sem horas registradas para calcular.'); if (P.length < 2) return `<p class="num1">${pct(P[0].v)}</p>${nada(`Só ${mesN(P[0].mes)} tem dados. A linha aparece a partir do segundo mês.`)}`;
  const lo = Math.min(...P.map(p => p.v)), base = lo > .9 ? .9 : lo > .75 ? .75 : lo > .5 ? .5 : 0, W = 600, H = 180, x = i => M.length > 1 ? (i + .5) / M.length * W : W / 2, y = v => H - (v - base) / (1 - base) * H, T = [base, (base + 1) / 2, 1], u = P.at(-1);
  return `<div class="colg lin" role="group" aria-label="${nome} por mês"><div class="eixo-y">${T.map(t => `<span style="bottom:${(t - base) / (1 - base) * 100}%">${pct(t, Number.isInteger(+(t * 100).toFixed(4)) ? 0 : 1)}</span>`).join('')}</div><div class="plot">${T.map(t => `<hr style="bottom:${(t - base) / (1 - base) * 100}%">`).join('')}<svg viewBox="0 0 ${W} ${H}" preserveAspectRatio="none" aria-hidden="true"><polyline points="${P.map(p => `${x(p.i)},${y(p.v)}`).join(' ')}" fill="none" stroke="${cor(1)}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round" vector-effect="non-scaling-stroke"/></svg>${M.map((m, i) => `<button type="button" class="col" ${m.v == null ? 'disabled' : `data-tip="${dica([mesN(m.mes), [1, nome, pct(m.v)]])}"`} aria-label="${mesN(m.mes)}: ${pct(m.v)}">${m.v == null ? '' : `<b class="pt${i === u.i && P.length > 1 && P.at(-2).v > m.v && (m.v - base) / (1 - base) > .15 ? ' bx' : ''}" style="bottom:${(m.v - base) / (1 - base) * 100}%">${i === u.i ? `<span>${pct(m.v)}</span>` : ''}</b>`}<small>${mesN(m.mes)}</small></button>`).join('')}</div></div>${base ? `<p class="mut sm">O eixo começa em ${pct(base, 0)}.</p>` : ''}${tabela(['Mês', nome], M.map(m => [mesN(m.mes), pct(m.v)]))}`;
}
function barras(L, f, { c = 1, vz = 'Sem dados no período.' } = {}) { // L: [{t, v, r (rota), s (detalhe)}]
  if (!L.length) return nada(vz); const mx = Math.max(...L.map(x => x.v), 0) || 1;
  return `<ul class="brs">${L.map(x => { const m = `<span class="bt"><b>${esc(x.t)}</b>${x.s ? `<small>${esc(x.s)}</small>` : ''}</span><span class="bb"><i style="width:${Math.max(.6, x.v / mx * 100)}%;background:${cor(c)}"></i><em>${f(x.v)}</em></span>`; return `<li>${x.r ? `<button type="button" data-a="ir" data-r="${esc(x.r)}">${m}</button>` : `<div>${m}</div>`}</li>`; }).join('')}</ul>`;
}
function partida(L, f) { // barra única dividida: [{n, v, c}]
  const t = L.reduce((a, x) => a + x.v, 0); if (!t) return nada('Sem dados no período.');
  return `<div class="part">${L.filter(x => x.v > 0).map(x => `<button type="button" style="flex:${x.v} 0 0;background:${cor(x.c)}" class="${x.c === 2 ? 'esc' : ''}" data-tip="${dica([x.n, [x.c, f(x.v), pct(x.v / t, 0)]])}" aria-label="${x.n}: ${f(x.v)}, ${pct(x.v / t, 0)}">${x.v / t > .12 ? pct(x.v / t, 0) : ''}</button>`).join('')}</div><ul class="prt">${L.map(x => `<li><i style="background:${cor(x.c)}"></i><span>${x.n}</span><b>${f(x.v)}</b></li>`).join('')}</ul>`;
}
// número com a fórmula na dica e a diferença para o período anterior
function cx(n, v, s, form, { a, b, bom, f = x => num(Math.abs(x), 1), falta } = {}) {
  const dl = a != null && b != null && Math.abs(a - b) > 1e-9 ? a - b : null, ok = dl != null && bom ? (dl > 0) === (bom > 0) : null;
  return `<div class="in kx"><span class="nm">${n}<button type="button" class="ajd" data-tip="${dica([n, [null, form, '']])}" aria-label="Como ${n} é calculado">${ic('info')}</button></span><b>${v ?? 'Sem dados'}</b><span class="sb">${v == null ? esc(falta || 'Nada lançado no período') : s}</span>${v != null && dl != null ? `<span class="dl ${ok == null ? '' : ok ? 'ok' : 'ru'}">${ic(dl > 0 ? 'arrow_upward' : 'arrow_downward')}${f(Math.abs(dl))} ${dl > 0 ? 'a mais' : 'a menos'} que no período anterior</span>` : ''}</div>`;
}

// ===== tela =====
const ABP = [['manutencao', 'Manutenção'], ['rankings', 'Rankings'], ['atencao', 'Atenção'], ['custos', 'Custos e notas']];
const passaV = (d, id) => { const c = d.c$ ||= new Map(d.cad.map(c => [c.v, c])), x = c.get(id); return !!x && (!PF.v || PF.v === id) && (!PF.u || x.unidade === PF.u) && (!PF.cc || x.cc === PF.cc) && (!PF.cat || x.categoria === PF.cat) && (!PF.mod || x.modelo === PF.mod); };
const temFV = () => PF.v || PF.u || PF.cc || PF.cat || PF.mod;
const nV = (d, id) => (d.cad.find(c => c.v === id) || {}).prefixo || 'Sem veículo';
function vPainel() {
  const a = R[1] || 'manutencao', c = a === 'custos' ? consulta('custos', PF) : null, p = consulta('painel', PF), d = p.d, x = c || p;
  const nf_ = ['u', 'cc', 'cat', 'mod', 'v'].filter(k => PF[k]).length;
  const cc = d ? unicos(d.cad, c => c.cc).map(([k]) => [k, X.CC.get(k)?.nome || 'Centro inativo']) : [];
  const fil = d ? `<div class="filp">${selPer('PF', PF)}<details${nf_ || innerWidth > 760 ? ' open' : ''}><summary>${ic('filter_alt')}Filtros${nf_ ? ` (${nf_})` : ''}</summary><div class="fls">${selF('PF', 'u', 'Unidade', unicos(d.cad, c => c.unidade), PF.u)}${selF('PF', 'cc', 'Centro de custo', cc, PF.cc)}${selF('PF', 'cat', 'Categoria', unicos(d.cad, c => c.categoria), PF.cat)}${selF('PF', 'mod', 'Modelo', unicos(d.cad, c => c.modelo), PF.mod)}${selF('PF', 'v', 'Veículo', d.cad.filter(c => !c.fora || c.v === PF.v).map(c => [c.v, c.prefixo]), PF.v)}${nf_ ? btn('pfLimpa', 'filter_alt_off', 'Limpar', 'txt') : ''}</div></details></div>` : '';
  const w = janela(PF), top = hero('Painel', `${dbr(w.ini)} a ${dbr(w.fim)}${d && d.desde > w.ini ? `. Há dados a partir de ${dbr(d.desde)}.` : ''}`, d?.desde ? btn('pnExporta', 'download', 'Exportar', 'ton') : '', fil + abas(ABP, a, 'painel'));
  if (PF.per === 'livre' && (!PF.ini || !PF.fim)) return `${top}<div class="band">${nada('Escolha a data de início e a de fim.')}</div>`;
  if (!d || !x.d) return x.erro || p.erro ? `${top}<div class="band">${vazio('error', 'Não foi possível abrir', x.erro || p.erro, btn('pnTenta', 'refresh', 'Tentar de novo', 'ton'))}</div>` : `${top}<p class="carga">Calculando…</p>`;
  if (!d.desde) return `${top}<div class="band">${vazio('monitoring', 'Ainda não há o que calcular', 'Os indicadores começam quando houver leituras de km e OS.')}</div>`;
  const L = d.veic.filter(r => passaV(d, r.v));
  return `${top}<div class="band pnl${x.indo ? ' espera' : ''}"${x.indo ? ' aria-busy="true"' : ''}>${x.erro ? `<p class="err">${esc(x.erro)} Mostrando os números anteriores.</p>` : ''}${({ manutencao: pnManut, rankings: pnRank, atencao: pnAten, custos: () => pnCustos(c.d, d) })[a]?.(d, L) || ''}</div>`;
}
function pnManut(d, L) {
  const pv = temFV() ? v => passaV(d, v) : null, i = indic(L, d, pv), o = d.antes ? indic(d.antes.filter(r => passaV(d, r.v)), d, pv) : {}, pp = x => `${num(x * 100, 1)} pontos`, din = x => brl(x);
  const MM = [...new Set(d.meses.map(m => m.mes))].map(mes => { const Z = d.meses.filter(m => m.mes === mes && passaV(d, m.v)); return { mes, df: dv(S(Z, 'hc') - S(Z, 'hi'), S(Z, 'hc')), ...Object.fromEntries(GR.map(([k]) => [k, S(Z, k)])) }; });
  const est = i.est ? `. ${qtd(i.est, 'veículo sem horímetro usa', 'veículos sem horímetro usam')} as horas disponíveis` : '';
  return `<div class="ins kxs">
  ${cx('Disponibilidade física', i.df == null ? null : pct(i.df), `${num(i.hi)} h paradas de ${num(i.hc)} h`, 'DF = (horas do calendário − horas paradas) ÷ horas do calendário. Conta 24 horas por dia por veículo ativo; paradas ao mesmo tempo contam uma vez.', { a: i.df, b: o.df, bom: 1, f: pp, falta: 'O período não tem horas controladas' })}
  ${cx('Disponibilidade mecânica', i.dm == null ? null : pct(i.dm), `${num(i.hr)} h em reparo`, 'DM = (horas do calendário − horas em reparo) ÷ horas do calendário. Reparo é diagnóstico, execução e teste, sem a espera por peça.', { a: i.dm, b: o.dm, bom: 1, f: pp })}
  ${cx('MTBF', i.mtbf == null ? null : `${num(i.mtbf)} h`, `${qtd(i.f, 'falha', 'falhas')}${est}`, 'Tempo médio entre falhas = horas de operação ÷ número de falhas. Falha é cada OS corretiva não cancelada.', { a: i.mtbf, b: o.mtbf, bom: 1, f: x => `${num(x)} h`, falta: i.hc ? 'Nenhuma falha no período' : 'Nada lançado no período' })}
  ${cx('MTTR', i.mttr == null ? null : `${num(i.mttr, 1)} h`, `${qtd(i.mt_n, 'corretiva encerrada', 'corretivas encerradas')}`, 'Tempo médio de reparo = horas de reparo das corretivas encerradas ÷ quantidade delas. Não inclui esperas.', { a: i.mttr, b: o.mttr, bom: -1, f: x => `${num(x, 1)} h`, falta: 'Nenhuma corretiva encerrada no período' })}
  ${cx('Custo total', brl(i.custo), `${brl(i.comb)} de combustível, à parte`, 'Peças + mão de obra + serviços de terceiros. Combustível fica à parte, e o custo de pneus está na Borracharia.', { a: i.custo, b: o.custo, bom: -1, f: din })}
  ${cx('Custo por km', i.rkm == null ? null : brl(i.rkm), `${num(i.km)} km rodados`, 'Custo total ÷ km rodado, só com veículos que têm hodômetro lançado no período.', { a: i.rkm, b: o.rkm, bom: -1, f: din, falta: 'Falta lançar hodômetro no período' })}
  ${cx('Custo por hora', i.rh == null ? null : brl(i.rh), i.rh_est ? 'só veículos com horímetro' : 'pelo horímetro', 'Custo total ÷ horas de operação, só com veículos que têm horímetro lançado no período.', { a: i.rh, b: o.rh, bom: -1, f: din, falta: 'Falta lançar horímetro no período' })}
  ${cx('Aderência à preventiva', i.ader == null ? null : pct(i.ader, 0), `${num(i.feitas)} no prazo de ${num(i.previstas)} previstas`, 'Preventivas feitas até o vencimento ÷ previstas no período. A vencida que ainda não foi feita conta como prevista.', { a: i.ader, b: o.ader, bom: 1, f: pp, falta: 'Nenhuma preventiva prevista no período' })}
  ${cx('Backlog', i.back == null ? null : `${num(i.back, 1)} semanas`, `${num(i.pend, 1)} h em ${qtd(i.nB, 'OS aberta', 'OS abertas')}${i.semEst ? `; ${i.semEst} sem horas previstas` : ''}`, `Horas previstas menos apontadas nas OS abertas hoje ÷ horas da equipe por semana (${qtd(d.equipe.n, 'técnico', 'técnicos')}, ${num(d.equipe.prod)}% de produtividade).`, { falta: 'Cadastre a jornada dos técnicos em Ajustes, Pessoas' })}
  ${cx('Consumo', i.kml == null ? null : `${num(i.kml, 2)} km/L`, `${i.lh == null ? '' : `${num(i.lh, 1)} L/h, `}${i.arla == null ? '' : `Arla ${num(i.arla, 1)}%, `}${i.rcomb == null ? '' : `${brl(i.rcomb)} por km`}`, 'Km rodados ÷ litros de diesel, entre dois tanques cheios. Arla é o percentual sobre o diesel, só nos veículos que usam.', { a: i.kml, b: o.kml, bom: 1, f: x => `${num(x, 2)} km/L`, falta: 'Precisa de dois abastecimentos com tanque cheio' })}</div>
  <div class="gr">${cartao('Do que é feito o custo', partida(GR.map(([k, n, c]) => ({ n, v: i[k], c })), brl), { c: 'c6' })}
  ${cartao('Preventiva e corretiva', `<h3>Quantidade de OS</h3>${partida([{ n: 'Preventivas', v: i.n_prev, c: 1 }, { n: 'Corretivas', v: i.f, c: 2 }], num)}<h3>Custo</h3>${partida([{ n: 'Preventivas', v: i.c_prev, c: 1 }, { n: 'Corretivas', v: i.c_corr, c: 2 }], brl)}`, { c: 'c6' })}
  ${cartao('Custo por mês', colunas(MM, GR), { c: 'c7', sub: 'Até 12 meses, com os filtros de veículo' })}
  ${cartao('Disponibilidade física por mês', linha(MM.map(m => ({ mes: m.mes, v: m.df })), 'Disponibilidade'), { c: 'c5' })}
  ${cartao('Por veículo', lista('pnv', { dados: L.filter(r => +r.hc > 0 || custoDe(r) > 0), busca: r => { const c = d.cad.find(c => c.v === r.v); return `${c.prefixo} ${c.placa} ${c.modelo}`; }, ph: 'Prefixo, placa ou modelo', rota: r => X.V.has(r.v) ? 'veiculo/' + r.v : 'painel/manutencao', ord: 6, dir: -1, vazio: ['monitoring', 'Nenhum veículo', 'Mude os filtros.'], cols: [['Veículo', r => nV(d, r.v), r => esc(nV(d, r.v))], ['DF', r => dv(r.hc - (r.hi || 0), +r.hc), r => pct(dv(r.hc - (r.hi || 0), +r.hc)), 'r'], ['Horas paradas', r => +r.hi || 0, r => num(r.hi || 0, 1), 'r'], ['Falhas', r => +r.falhas || 0, r => num(r.falhas || 0), 'r'], ['Km', r => r.km == null ? null : +r.km, r => num(r.km), 'r'], ['km/L', r => dv(+r.c_km, +r.c_l), r => num(dv(+r.c_km, +r.c_l), 2), 'r'], ['Custo', custoDe, r => brl(custoDe(r)), 'r'], ['R$/km', r => dv(custoDe(r), +r.km), r => brl(dv(custoDe(r), +r.km)), 'r']] }))}</div>`;
}
function pnRank(d, L) {
  const t5 = (f, s) => L.map(r => ({ t: nV(d, r.v), v: f(r), r: X.V.has(r.v) ? 'veiculo/' + r.v : null, s: s?.(r) })).filter(x => x.v > 0).sort((a, b) => b.v - a.v).slice(0, 5), SI = new Map(); for (const f of d.falhas) { if (!passaV(d, f.v)) continue; const g = SI.get(f.sis) || SI.set(f.sis, { t: f.sis, v: 0, c: 0 }).get(f.sis); g.v += +f.n; g.c += +f.custo; }
  const sis = [...SI.values()].sort((a, b) => b.v - a.v), tot = sis.reduce((a, x) => a + x.v, 0); let ac = 0; const sis5 = sis.slice(0, 5).map(x => ({ ...x, s: `${pct((ac += x.v) / tot, 0)} acumulado, ${brl(x.c)}` }));
  return `<div class="gr">${cartao('Maior custo de manutenção', barras(t5(custoDe, r => `${brl(dv(custoDe(r), +r.km))} por km`), brl), { c: 'c6', sub: '5 veículos' })}${cartao('Mais tempo parados', barras(t5(r => +r.hi || 0, r => `DF de ${pct(dv(r.hc - r.hi, +r.hc))}`), v => `${num(v, 1)} h`), { c: 'c6', sub: '5 veículos' })}
  ${cartao('Sistemas com mais falhas', barras(sis5, v => qtd(v, 'falha', 'falhas'), { vz: 'Nenhuma falha no período.' }), { c: 'c6', sub: tot ? `${num(tot)} falhas no total` : '' })}</div>`;
}
function pnAten(d) {
  const ok = v => passaV(d, v), sec = (t, i, L, vz) => cartao(`${t}${L.length ? ` <span class="tag k${L[0].n}">${L.length}</span>` : ''}`, L.length ? `<div class="al">${L.slice(0, 8).map(x => itemAl({ i, ...x })).join('')}</div>${L.length > 8 ? nada(`E mais ${L.length - 8}.`) : ''}` : nada(vz), { c: 'c6' });
  const par = D.veiculos.filter(v => ok(v.id_veiculo) && (v.status !== 'Operando' && v.status !== 'Desmobilizado')).map(v => { const o = osV(v.id_veiculo).filter(o => o.pini).sort((a, b) => a.pini < b.pini ? -1 : 1)[0]; return { n: v.status === 'Parado / Indisponível' ? 2 : 1, t: v.prefixo, s: `${o ? `Há ${faz(o.pini)}. ` : ''}${v.status}: ${v.parado_motivo || o?.desc || 'sem motivo informado'}`, r: o ? 'os/' + o.id : 'veiculo/' + v.id_veiculo, d: o?.pini || '9' }; }).sort((a, b) => a.d < b.d ? -1 : 1);
  const pv = D.prev.filter(p => p.situacao === 'Vencida' && ok(p.id_veiculo)).map(p => ({ n: 2, t: `${vNome(p.id_veiculo)}, ${X.PL.get(p.id_plano)?.nome}`, s: falta(p), r: 'veiculo/' + p.id_veiculo }));
  const pc = D.os.filter(o => o.status === 'Aguardando Peça/Aprovação' && (o.v ? ok(o.v) : !temFV())).sort((a, b) => a.status_em < b.status_em ? -1 : 1).map(o => ({ n: 1, t: `${o.numero}, ${vNome(o.v)}`, s: `Esperando há ${faz(o.status_em)}: ${o.desc}`, r: 'os/' + o.id }));
  return `<div class="gr">${sec('Veículos fora de operação', 'car_crash', par, 'Todos operando.')}${sec('Preventivas vencidas', 'event_repeat', pv, 'Nenhuma vencida.')}${sec('OS esperando peça ou aprovação', 'hourglass_top', pc, 'Nenhuma OS esperando.')}</div>`;
}
function pnCustos(c, d) {
  const L = c.linhas.filter(x => x.id_veiculo ? passaV(d, x.id_veiculo) : !temFV()), nc = id => X.CC.get(id)?.nome || 'Sem centro de custo', K = [...GR.map(([, n]) => n), 'Combustível'], M = new Map();
  for (const x of L) { const g = M.get(x.id_centro) || M.set(x.id_centro, { t: nc(x.id_centro), total: 0 }).get(x.id_centro); g[x.grupo] = (g[x.grupo] || 0) + +x.valor; g.total += +x.valor; }
  return `<div class="gr">${cartao('Rateio por centro de custo', lista('rat', { dados: [...M.values()], busca: g => g.t, ph: 'Centro de custo', ord: 6, dir: -1, vazio: ['payments', 'Nenhum custo no período', 'Mude o período ou os filtros.'], cols: [['Centro de custo', g => g.t, g => `<b>${esc(g.t)}</b>`], ...K.map(k => [k, g => g[k] || 0, g => brl(g[k] || 0), 'r']), ['Total', g => g.total, g => `<b>${brl(g.total)}</b>`, 'r']] }), { sub: 'Vale o centro da OS; fora de OS, o do veículo, que é escolhido em Borracharia, Veículos' })}
  ${cartao('Notas para conferir com o Financeiro', lista('notas', { dados: c.notas, busca: n => `${n.fornecedor} ${n.nf} ${n.cnpj || ''} ${n.origem}`, ph: 'Fornecedor, CNPJ ou nota', ord: 2, dir: -1, vazio: ['receipt_long', 'Nenhuma nota no período', 'Aparecem aqui as notas de serviços e de postos.'], filtros: [['f', 'Fornecedor', n => n.fornecedor], ['o', 'Origem', n => n.origem]], cols: [['Nota', n => n.nf, n => `<b>${esc(n.nf)}</b>`], ['Fornecedor', n => n.fornecedor, n => esc(n.fornecedor)], ['Data', n => n.data, n => dbr(n.data)], ['Origem', n => n.origem, n => esc(n.origem)], ['Lançamentos', n => +n.lancamentos, n => num(n.lancamentos), 'r'], ['Valor', n => +n.valor, n => brl(n.valor), 'r']] }), { sub: 'Toda a frota, sem os filtros de veículo' })}
  ${cartao('Lançamentos', lista('lanc', { dados: L, busca: x => `${x.descricao} ${x.numero || ''} ${nV(d, x.id_veiculo)} ${x.nf || ''}`, ph: 'Descrição, OS, veículo ou nota', ord: 0, dir: -1, vazio: ['payments', 'Nenhum custo no período', 'Mude o período ou os filtros.'], filtros: [['g', 'Grupo', x => x.grupo], ['c', 'Centro', x => nc(x.id_centro)]], cols: [['Data', x => x.data, x => dbr(x.data)], ['Grupo', x => x.grupo, x => esc(x.grupo)], ['Descrição', x => x.descricao, x => esc(x.descricao)], ['Veículo', x => x.id_veiculo ? nV(d, x.id_veiculo) : '', x => x.id_veiculo ? esc(nV(d, x.id_veiculo)) : '–'], ['Centro de custo', x => nc(x.id_centro), x => esc(nc(x.id_centro))], ['OS', x => x.numero, x => x.numero ? `<button type="button" class="lk" data-a="ir" data-r="os/${x.id_os}">${x.numero}</button>` : '–'], ['Nota', x => x.nf, x => esc(x.nf || '–')], ['Valor', x => +x.valor, x => brl(x.valor), 'r']] }))}</div>`;
}

// ===== dica: mouse, toque e teclado =====
const tip = document.createElement('div'); tip.id = 'tip'; tip.hidden = true; tip.setAttribute('role', 'tooltip'); document.body.append(tip);
function mostraTip(e) {
  const [t, ...L] = JSON.parse(e.dataset.tip); tip.replaceChildren(); const b = document.createElement('b'); b.textContent = t; tip.append(b);
  for (const [c, n, v] of L) { const p = document.createElement('p'); if (c) { const i = document.createElement('i'); i.style.background = cor(c); p.append(i); } if (v) { const s = document.createElement('strong'); s.textContent = v; p.append(s); } p.append(document.createTextNode(n)); tip.append(p); }
  tip.hidden = false; const r = e.getBoundingClientRect(), w = tip.offsetWidth, h = tip.offsetHeight; tip.style.left = Math.max(8, Math.min(innerWidth - w - 8, r.left + r.width / 2 - w / 2)) + 'px'; tip.style.top = (r.top - h - 8 > 8 ? r.top - h - 8 : Math.min(innerHeight - h - 8, r.bottom + 8)) + 'px';
}
const someTip = () => { tip.hidden = true; };
document.addEventListener('pointerover', e => { const t = e.target.closest?.('[data-tip]'); t ? mostraTip(t) : someTip(); }); document.addEventListener('focusin', e => { const t = e.target.closest?.('[data-tip]'); t ? mostraTip(t) : someTip(); });
document.addEventListener('click', e => { const t = e.target.closest?.('[data-tip]'); if (t) mostraTip(t); }); addEventListener('scroll', someTip, { passive: true }); document.addEventListener('keydown', e => { if (e.key === 'Escape') someTip(); });

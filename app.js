// Telas e interação.
{
const $ = id => document.getElementById(id), main = $('main'), dlg = $('dlg');
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const ic = (n, f) => `<span class="i${f ? ' f' : ''}" aria-hidden="true">${n}</span>`;
const btn = (a, icon, txt, cls = '', d = {}) => !ACESSO.deixa(a, d) ? '' : `<button type="button" class="btn ${cls}" data-a="${a}"${attrs(d)}>${icon ? ic(icon) : ''}${esc(txt)}</button>`;
const attrs = d => Object.entries(d).map(([k, v]) => ` data-${k}="${esc(v)}"`).join('');
const KI = ['check_circle', 'warning', 'error'], KN = ['Em dia', 'Atenção', 'Crítico'];
const tag = (n, txt) => n == null ? `<span class="tag">${ic('help')}${esc(txt || 'Sem medição')}</span>` : `<span class="tag k${n}">${ic(KI[n], 1)}${esc(txt || KN[n])}</span>`;

let db = null, baixar = null, ia = null, form = null, IMP = null;
const U = { rota: 'painel', unid: '', tipo: '', per: 12, qv: '', qt: '', st: 'montado', lim: 60, sel: null, mover: null, iaTxt: '', iaOn: false, vf: '', aba: 'geral', gm: 'marca', marca: '', cc: '' };

// --- persistência ---
const COL = { V: 'veiculos', T: 'pneus' };
const espera = ms => new Promise(r => setTimeout(r, ms));
async function gravar(c, id, d) {
  const ref = db.doc(`${COL[c]}/${id}`);
  for (let i = 0; ; i++) try { return d ? await ref.set(d) : await ref.delete(); }
  catch (e) { if (i > (S.campo ? 1 : 5) || !['resource_exhausted', 'unavailable'].includes(e.code)) throw e; await espera(500 * 2 ** i + Math.random() * 400); }
}
const erroTxt = e => e?.code === 'sem_acesso' ? 'Sua sessão terminou. Entre de novo.' : e?.code === 'descarte' ? 'O descarte exige foto do pneu, ou justificativa com o nome de quem lança.' : e?.code === 'quota_exceeded' ? 'O espaço de dados está cheio.' : e?.code === 'invalid_argument' ? 'Seu acesso não permite esta alteração.' : 'Sem conexão com o banco de dados.';
// mudancas: [{c, id, d}] com d nulo para excluir
async function salvar(mud, msg, prog) {
  const antes = mud.map(m => ({ c: m.c, id: m.id, d: S[m.c].get(m.id) || null }));
  const aplica = L => L.forEach(m => m.d ? S[m.c].set(m.id, m.d) : S[m.c].delete(m.id));
  aplica(mud); render();
  const grava = async L => {
    if (S.modo !== 'real' || !db) return;
    let k = 0, ok = 0; const fila = L.slice(), falhas = [];
    await Promise.all(Array.from({ length: Math.min(4, L.length) }, async () => { while (fila.length) { const m = fila.shift(); try { await gravar(m.c, m.id, m.d); ok++; } catch (e) { falhas.push({ m, e }); } prog?.(++k, L.length); } }));
    if (falhas.length) { const e = falhas[0].e; e.falhas = falhas.map(f => f.m); e.ok = ok; throw e; }
  };
  try {
    await grava(mud);
    if (msg) aviso(msg + (S.modo === 'exemplo' ? ' (no exemplo)' : ''), mud.length < 400 && (async () => { aplica(antes); render(); try { await grava(antes); aviso('Desfeito.'); } catch (e) { aviso('Não foi possível desfazer. ' + erroTxt(e)); } }));
    return true;
  } catch (e) {
    const ids = new Set(e.falhas.map(m => m.c + m.id)); aplica(antes.filter(m => ids.has(m.c + m.id))); render();
    aviso(`Não foi salvo${mud.length > 1 ? `: ${e.falhas.length} de ${mud.length} registros` : ''}. ${erroTxt(e)}`);
    return false;
  }
}
let snT;
function aviso(m, desf) {
  const s = $('snack'); s.innerHTML = `<span>${esc(m)}</span>${desf ? '<button type="button">Desfazer</button>' : ''}`; s.hidden = false;
  // dentro do diálogo modal o aviso precisa estar na mesma camada
  (dlg.open ? dlg : document.body).append(s);
  if (desf) s.querySelector('button').onclick = () => { s.hidden = true; desf(); };
  clearTimeout(snT); snT = setTimeout(() => s.hidden = true, desf ? 9000 : 6000);
}
function entrarExemplo() { const e = gerarExemplo(); S.V = e.V; S.T = e.T; S.L = LAV.exemplo(); S.E = EQP.exemplo(); S.P = ESC.exemplo(); S.W = ESO.exemplo(); S.K = EST.exemplo(); S.O = OPE.exemplo(); S.modo = 'exemplo'; }
let base = { V: new Map(), T: new Map(), L: new Map(), E: S.E, P: S.P, W: S.W, K: S.K, O: S.O }, LAV, EQP, ESC, ESO, DIA, PDI, VEN, ACI, EST, OPE, ACS;
function sairExemplo() { if (S.modo !== 'exemplo') return; S.V = base.V; S.T = base.T; S.L = base.L; S.E = base.E; S.P = base.P; S.W = base.W; S.K = base.K; S.O = base.O; S.modo = 'real'; try { localStorage.setItem('pneus-sem-exemplo', '1'); } catch {} if (/^v-|^pneu/.test(U.rota)) ir('veiculos'); render(); }

// --- seleção de dados pelos filtros ---
const passaV = v => (!U.unid || v?.unid === U.unid) && (!U.tipo || v?.tipo === U.tipo);
const passaT = t => { const v = veiculoRef(t); return (!U.unid || (t.status === 'montado' ? v?.unid : t.unid || v?.unid) === U.unid) && (!U.tipo || v?.tipo === U.tipo); };
const veics = () => [...S.V.values()].sort((a, b) => (a.frota || a.placa).localeCompare(b.frota || b.placa, 'pt-BR', { numeric: true }));
const unicos = (L, k) => [...new Set(L.map(x => x[k]).filter(Boolean))].sort((a, b) => a.localeCompare(b, 'pt-BR'));
const nivelV = v => { let n = null; for (const t of pneusDe(v.id)) { const s = saude(t).n; if (s != null) n = Math.max(n ?? 0, s); } return n; };

// --- caminhão visto de cima ---
function camSvg(v) {
  const L = LAYOUTS[v.layout] || LAYOUTS.truck, ax = [...L.ax], n = ax.length, P = new Map(pneusDe(v.id).map(t => [t.pos, saude(t).n]));
  const H = 170, reb = L.reb, nf = reb ? 0 : v.layout === 'bitruck' ? 2 : 1, nt = n - nf;
  const y = i => i < nf ? 34 + i * 31 : H - 20 - (nt - 1 - (i - nf)) * 31;
  const pn = (p, x, yy, w = 11) => { const k = P.has(p) ? P.get(p) : undefined; return `<rect x="${x}" y="${yy - 13}" width="${w}" height="26" rx="3.5" class="${k === undefined ? 'qn' : k ? 'q' + k : 'q'}"/>`; };
  let s = '';
  ax.forEach((a, i) => s += `<path class="ex" d="M14 ${y(i)}H76"/>`);
  s += reb ? `<path class="ex" d="M45 2V20"/><rect class="corpo" x="25" y="14" width="40" height="${H - 18}" rx="6"/>` : `<rect class="corpo" x="25" y="50" width="40" height="${H - 54}" rx="6"/><rect class="cab" x="21" y="4" width="48" height="44" rx="11"/><path class="vid" d="M27 14q18-7 36 0l-3 9H30z"/>`;
  ax.forEach((a, i) => { const e = i + 1; s += a === 'S' ? pn(e + 'E', 9, y(i)) + pn(e + 'D', 70, y(i)) : pn(e + 'EE', 1, y(i)) + pn(e + 'EI', 13.5, y(i)) + pn(e + 'DI', 65.5, y(i)) + pn(e + 'DE', 78, y(i)); });
  return `<svg viewBox="0 0 90 ${H}" aria-hidden="true">${s}</svg>`;
}

// --- caminhão de lado ---
function lado(v) {
  const s = semAcento(`${v.tipo} ${v.ficha?.carroceria || ''} ${v.modelo || ''}`), L = LAYOUTS[v.layout] || LAYOUTS.truck, crew = +v.ficha?.lotacao >= 4, x0 = crew ? 146 : 166;
  const k = L.reb ? 'reb' : /onibus/.test(s) ? 'bus' : /seletiv/.test(s) ? 'sel' : /hospital/.test(s) ? 'hos' : /poli/.test(s) ? 'poli' : /compact|mecanismo/.test(s) ? 'col' : /roll/.test(s) ? 'roll' : /basculante/.test(s) ? 'bas' : /cavalo/.test(s) ? 'cav' : 'bau';
  const f = x0 - 4, w = f - 16, nt = L.reb ? L.ax.length : L.ax.length - (v.layout === 'bitruck' ? 2 : 1), tr = Array.from({ length: nt }, (_, i) => (k === 'reb' ? 44 : 54) + i * 33), rodas = L.reb ? tr : [...tr, 199, ...(v.layout === 'bitruck' ? [160] : [])];
  const nerv = (a, b, y1, y2, p = 18) => { let d = ''; for (let x = a; x < b; x += p) d += `M${x} ${y1}V${y2}`; return `<path class="lr" d="${d}"/>`; };
  const corpo = {
    col: `<path class="lb" d="M44 86V30q0-8 8-8h${f - 52}v64z"/><path class="lb2" d="M46 24 20 42q-8 5-8 14v26q0 8 8 8h26z"/>${nerv(62, f - 6, 28, 82)}<path class="fa" d="M12 78h34v5H13z"/>`,
    sel: ['#2f7fd6', '#d8473f', '#2f9e57', '#f0b429'].map((c, i) => `<rect x="${16 + i * w / 4}" y="34" width="${w / 4 - 2}" height="52" rx="4" fill="${c}"/>`).join('') + `<path class="ch" d="M14 30h${w + 2}v5H14z"/>`,
    hos: `<rect class="lc" x="16" y="22" width="${w}" height="64" rx="7"/><path class="lb" d="M16 66h${w}v12H16z"/><path class="lb" d="M${16 + w / 2 - 5} 30h10v9h9v10h-9v9h-10v-9h-9V39h9z"/>`,
    poli: `<path class="lb" d="M40 50h92l-13 36H56z"/><path class="lb2" d="M36 46h100v7H36z"/><path class="br" d="M26 84 32 34 58 24M${f - 6} 84V40l-22-14"/>`,
    roll: `<path class="lb" d="M16 36h${w}v50H22z"/><path class="lb2" d="M14 32h${w + 4}v6H14z"/>${nerv(34, f - 6, 42, 82, 15)}`,
    bas: `<path class="lb" d="M18 34h${w - 2}v52H34z"/><path class="lb2" d="M16 30h${w + 14}v6H16z"/>${nerv(44, f - 6, 40, 82)}`,
    cav: `<path class="ch" d="M30 78h54v8H30z"/>`, reb: `<path class="lb" d="M14 26h212v60H24z"/><path class="lb2" d="M12 22h216v6H12z"/>${nerv(34, 222, 32, 82)}<path class="ch" d="M196 90h6v20h-6z"/>`,
    bau: `<rect class="lb" x="16" y="24" width="${w}" height="62" rx="6"/>${nerv(34, f - 6, 30, 80, 22)}`, bus: `<rect class="lc" x="12" y="22" width="216" height="74" rx="12"/><path class="lv" d="M22 34h164v24H22zM194 34h26l4 34h-30z"/><path class="lb" d="M12 72h216v8H12z"/>`,
  }[k];
  const cab = L.reb || k === 'bus' ? '' : `<path class="lc" d="M${x0} 97V32q0-9 9-9h${210 - x0 - 12}q9 0 12 8l9 26q2 6 2 12v28z"/><path class="lv" d="M190 33h13q4 0 6 5l8 23h-27z"/>${crew ? '<path class="lv" d="M156 33h26v28h-26z"/>' : ''}<path class="lb" d="M${x0} 74h64v7h-64z"/><path class="fa" d="M218 82h12v8h-12z"/>`;
  return `<svg class="lad" viewBox="0 0 240 124" aria-hidden="true"><ellipse class="so" cx="122" cy="115" rx="114" ry="6"/>${k === 'bus' ? '' : `<rect class="ch" x="14" y="86" width="${L.reb ? 200 : 206}" height="9" rx="2"/>`}${corpo}${cab}${rodas.map(x => `<circle class="ro" cx="${x}" cy="99" r="15.5"/><circle class="ro2" cx="${x}" cy="99" r="7"/><circle class="ro" cx="${x}" cy="99" r="2.4"/>`).join('')}</svg>`;
}
const onda = p => `<span class="wv" aria-hidden="true">${p > 0 ? `<i style="width:calc(${Math.min(100, p * 100).toFixed(1)}% - ${p >= 1 ? 0 : 6}px)"></i>` : ''}${p < 1 ? '<u></u>' : ''}</span>`;
const bis = i => `<span class="bis">${ic(i, 1)}</span>`;

// --- implantação: o que falta para o painel ficar completo ---
function passos(V) {
  const pos = soma(V, v => posicoes(v).length), mon = soma(V, v => pneusDe(v.id).length), odo = V.filter(v => v.odo != null).length, ins = V.filter(ultimaInsp).length, psi = V.filter(v => v.psiD && v.psiT).length, n = V.length;
  return [['speed', 'Hodômetros', odo, n, 'O km de hoje é o ponto de partida do CPK e da previsão de troca.', btn('odos', 'edit', 'Lançar hodômetros')], ['tune', 'Pressão recomendada', psi, n, 'Sem ela o sistema não avisa pneu fora de pressão. Dá para preencher vários de uma vez.', btn('lote', 'edit_note', 'Preencher em grupo')], ['tire_repair', 'Pneus montados', mon, pos, 'Cadastre o jogo de um veículo e repita nos do mesmo modelo, ou importe a planilha de pneus.', btn('lotePn', 'playlist_add', 'Cadastrar pneus') ], ['fact_check', 'Primeira inspeção', ins, n, 'Com sulco e pressão medidos, os avisos e gráficos começam a aparecer.', mon ? btn('inspSel', 'straighten', 'Fazer inspeção') : '']];
}
function vPassos(V) {
  const P = passos(V), ag = P.findIndex(p => p[2] < p[3]); if (ag < 0) return '';
  return `<div class="pas" style="margin-bottom:16px">${P.map(([i, t, a, b, d, bt], k) => `<section class="pa ${a >= b ? 'ok' : k === ag ? 'ag' : ''}"><div class="row sp">${bis(a >= b ? 'check' : i)}<h2 style="flex:1">${t}</h2></div><p class="n1 n" style="color:inherit">${num(a)} <small>de ${num(b)}</small></p>${onda(b ? a / b : 0)}<p>${a >= b ? 'Concluído.' : d}</p>${a >= b ? '' : bt.replace('class="btn "', `class="btn ${k === ag ? '' : 'ton'}"`)}</section>`).join('')}</div>`;
}

// --- gráficos ---
const cartao = (cls, tit, sub, corpo, cab, linhas) => `<section class="card ${cls}"><header><h2>${esc(tit)}</h2>${sub ? `<p>${esc(sub)}</p>` : ''}</header>${corpo}${linhas?.length ? `<details class="dados"><summary>Ver dados</summary><div class="scroll"><table><thead><tr>${cab.map((c, i) => `<th${i ? ' class="r"' : ''}>${esc(c)}</th>`).join('')}</tr></thead><tbody>${linhas.map(l => `<tr>${l.map((c, i) => `<td${i ? ' class="r"' : ''}>${esc(c)}</td>`).join('')}</tr>`).join('')}</tbody></table></div></details>` : ''}</section>`;
const semDados = t => `<p class="mut sm">${esc(t)}</p>`;
function barras(L, fmt, cor) { const mx = Math.max(...L.map(x => x.v), 1e-9); return `<div class="hb">${L.map(x => `<div data-tip="${esc(x.tip || `${x.n}: ${fmt(x.v)}`)}" tabindex="0"><span>${esc(x.n)}</span><span class="tr"><i style="${x.v ? '' : 'min-width:0;'}width:${(x.v / mx * 100).toFixed(1)}%${x.cor || cor ? `;background:${x.cor || cor}` : ''}"></i></span><b>${esc(fmt(x.v))}</b></div>`).join('')}</div>`; }
function colunas(L, series, fmt) {
  const mx = Math.max(...L.map(x => soma(x.s, y => y)), 1e-9), tot = L.map(x => soma(x.s, y => y)), top = tot.indexOf(Math.max(...tot));
  return (series.length > 1 ? `<div class="leg">${series.map(s => `<span><i class="s" style="background:${s.cor}"></i>${esc(s.n)}</span>`).join('')}</div>` : '') + `<div class="cols">${L.map((x, i) => `<div tabindex="0" data-tip="${esc(x.tip || [x.n, ...series.map((s, k) => `${s.n}: ${fmt(x.s[k])}`)].join('\n'))}">${tot[i] && (L.length <= 7 || i === top) ? `<em>${esc(fmt(tot[i]))}</em>` : ''}${series.map((s, k) => ({ s, h: x.s[k] / mx * 158 })).reverse().filter(y => y.h > 0).map(y => `<i style="height:${Math.max(2, y.h).toFixed(1)}px;background:${y.s.cor}"></i>`).join('')}<small${L.length > 8 && i % 2 ? ' style="visibility:hidden"' : ''}>${esc(x.c)}</small></div>`).join('')}</div>`;
}
const LIN = new Map();
function linha(id, P, fmt, min0) { LIN.set(id, { P, fmt, min0 }); return `<svg class="lin" id="${id}" role="img" aria-label="${esc(P.map(p => `${p.n}: ${fmt(p.v)}`).join('; '))}"></svg>`; }
function pintar(svg) {
  const o = LIN.get(svg.id), w = svg.clientWidth; if (!o || !w) return;
  const { P, fmt } = o, H = svg.clientHeight || 220, l = 58, r = 14, t = 14, b = 30, vs = P.map(p => p.v); let lo = o.min0 ? 0 : Math.min(...vs), hi = Math.max(...vs); const g = (hi - lo || hi || 1) * .15; if (!o.min0) lo = Math.max(0, lo - g); hi += g;
  const X = i => l + (P.length > 1 ? i / (P.length - 1) : .5) * (w - l - r), Y = v => t + (1 - (v - lo) / (hi - lo)) * (H - t - b);
  let s = ''; for (let i = 0; i < 4; i++) { const v = lo + (hi - lo) * i / 3; s += `<line class="g" x1="${l}" x2="${w - r}" y1="${Y(v)}" y2="${Y(v)}"/><text x="${l - 8}" y="${Y(v) + 4}" text-anchor="end">${esc(fmt(v, 1))}</text>`; }
  const d = P.map((p, i) => `${i ? 'L' : 'M'}${X(i).toFixed(1)} ${Y(p.v).toFixed(1)}`).join(''), passo = Math.ceil(P.length / Math.max(2, Math.floor((w - l) / 58)));
  s += `<path d="${d}L${X(P.length - 1)} ${H - b}L${X(0)} ${H - b}z" style="fill:var(--bar);opacity:.13"/><path d="${d}" style="fill:none;stroke:var(--bar);stroke-width:2.5;stroke-linejoin:round"/>`;
  P.forEach((p, i) => { const a = (w - l - r) / Math.max(1, P.length - 1), u = i === P.length - 1; s += `${(P.length - 1 - i) % passo ? '' : `<text x="${X(i)}" y="${H - 8}" text-anchor="${u ? 'end' : 'middle'}">${esc(p.c)}</text>`}<g tabindex="0" data-tip="${esc(`${p.n}\n${fmt(p.v)}`)}"><rect class="hit" x="${X(i) - a / 2}" y="0" width="${a}" height="${H - b}"/><line class="p" x1="${X(i)}" x2="${X(i)}" y1="${t}" y2="${H - b}" style="stroke:var(--mut)"/><circle class="${u ? '' : 'p'}" cx="${X(i)}" cy="${Y(p.v)}" r="5" style="fill:var(--bar);stroke:var(--sf);stroke-width:2"/></g>`; });
  svg.innerHTML = s;
}
const ro = new ResizeObserver(es => es.forEach(e => pintar(e.target)));
const reais = v => brl(v, 4);

// --- painel ---
const mesesTxt = n => n === 1 ? '1 mês' : `${n} meses`;
const filtros = per => `<div class="row fil"><select id="f-unid" aria-label="Unidade"><option value="">${per ? 'Unidades' : 'Todas as unidades'}</option>${unicos([...S.V.values()], 'unid').map(u => `<option${u === U.unid ? ' selected' : ''}>${esc(u)}</option>`).join('')}</select><select id="f-tipo" aria-label="Tipo de veículo"><option value="">${per ? 'Tipos' : 'Todos os tipos'}</option>${unicos([...S.V.values()], 'tipo').map(u => `<option${u === U.tipo ? ' selected' : ''}>${esc(u)}</option>`).join('')}</select>${per ? `<select id="f-marca" aria-label="Fabricante"><option value="">Fabricantes</option>${unicos([...S.T.values()], 'marca').map(u => `<option${u === U.marca ? ' selected' : ''}>${esc(u)}</option>`).join('')}</select><select id="f-per" aria-label="Período">${[1, 3, 6, 12, 24].map(n => `<option value="${n}"${n === U.per ? ' selected' : ''}>${mesesTxt(n)}</option>`).join('')}</select>` : ''}</div>`;
function meses(n) { const h = new Date(), o = []; for (let i = n - 1; i >= 0; i--) { const d = new Date(h.getFullYear(), h.getMonth() - i, 1), f = new Date(d.getFullYear(), d.getMonth() + 1, 0); o.push({ k: iso(d).slice(0, 7), c: MES[d.getMonth()], n: `${MES[d.getMonth()]}/${d.getFullYear()}`, fim: i ? iso(f) : hoje() }); } return o; }
function alertas(V) {
  const A = [];
  for (const v of V) {
    const por = pneusDe(v.id).map(t => ({ t, s: saude(t) })), cr = por.filter(x => x.s.n === 2), at = por.filter(x => x.s.n === 1), d = ultimaInsp(v);
    if (cr.length) { const p = cr.flatMap(x => x.s.por.filter(y => y.k === 2).map(y => ({ ...y, t: x.t }))); A.push({ k: 2, peso: 1000 + p.filter(y => y.tipo === 'legal' || y.tipo === 'norma').length * 100 + cr.length, v, ic: 'error', tit: `${nomeV(v)}: ${cr.length} ${cr.length > 1 ? 'pneus críticos' : 'pneu crítico'}`, txt: `${posNome(p[0].t.pos)}. ${p[0].txt}` }); }
    else if (at.length) A.push({ k: 1, peso: at.length, v, ic: 'warning', tit: `${nomeV(v)}: ${at.length} em atenção`, txt: `${posNome(at[0].t.pos)}. ${at[0].s.por[0].txt}` });
    if (por.length && (!d || dias(d, hoje()) > S.cfg.diasInsp)) A.push({ k: 1, peso: 500, v, ic: 'event_busy', tit: `${nomeV(v)}: inspeção atrasada`, txt: d ? `Última há ${dias(d, hoje())} dias. O intervalo definido é de ${S.cfg.diasInsp} dias.` : 'Ainda sem inspeção registrada.', insp: 1 });
  }
  return A.sort((a, b) => b.peso - a.peso);
}
function resumo() {
  const V = veics().filter(passaV), T = [...S.T.values()].filter(t => passaT(t) && (!U.marca || t.marca === U.marca)), M = T.filter(t => t.status === 'montado'), rod = M.filter(t => !t.pos.startsWith('EST'));
  const cont = { 0: 0, 1: 0, 2: 0, n: 0 }; M.forEach(t => cont[saude(t).n ?? 'n']++);
  const com = rod.map(ultima).filter(Boolean), psi = rod.filter(t => (t.rd || []).some(r => r.psi != null) && psiAlvo(S.V.get(t.vid), t.pos)), fora = psi.filter(t => saude(t).por.some(p => p.tipo === 'pressao'));
  const comP = V.filter(v => pneusDe(v.id).length), insp = comP.filter(v => { const d = ultimaInsp(v); return d && dias(d, hoje()) <= S.cfg.diasInsp; });
  const ms = meses(Math.max(6, U.per)), ini = ms[0].k + '-01', ev = T.flatMap(t => (t.ev || []).filter(e => e.d >= ini).map(e => ({ ...e, m: e.d.slice(0, 7) })));
  return { V, T, M, rod, cont, ms, ev, cpk: cpkFrota(T), sulco: com.length ? soma(com, u => u.tread) / com.length : null, pPsi: psi.length ? 1 - fora.length / psi.length : null, pInsp: comP.length ? insp.length / comP.length : null, gasto: soma(ev, e => e.c) };
}
function previstos(M) { const o = [], ms = Array.from({ length: 6 }, (_, i) => { const d = new Date(new Date().getFullYear(), new Date().getMonth() + i, 1); return { k: iso(d).slice(0, 7), c: MES[d.getMonth()], n: `${MES[d.getMonth()]}/${d.getFullYear()}`, r: 0, x: 0 }; }); for (const t of M) { const p = previsao(t); if (!p) continue; const rec = podeRecapar(t); o.push({ t, p, rec, c: rec ? S.cfg.precoRecap : S.cfg.precoNovo }); const m = ms.find(m => m.k === p.data.slice(0, 7)); if (m) rec ? m.r++ : m.x++; } o.sort((a, b) => a.p.dias - b.p.dias); return { L: o, ms }; }
const media = L => L.length ? soma(L, x => x) / L.length : null;
function marcas(T) { const m = {}; T.forEach(t => { const c = cpkProj(t); if (c && t.marca) (m[t.marca] ??= []).push(c); }); return Object.entries(m).filter(([, l]) => l.length >= 2).map(([n, l]) => ({ n, v: media(l), q: l.length })).sort((a, b) => a.v - b.v); }

const ABAS = { geral: ['Visão geral', 'dashboard'], desempenho: ['Desempenho', 'speed'], custos: ['Custos', 'payments'], operacao: ['Operação', 'local_shipping'], desgaste: ['Desgaste e descarte', 'delete_sweep'] };
const pct = (x, c = 0) => x == null ? '–' : num(x * 100, c) + '%';
const kmT = v => num(v) + ' km', qtd = (n, s, p) => `${num(n)} ${n === 1 ? s : p}`;
// variação ante o período anterior; bom: 'sobe' ou 'desce'
function varia(a, b, { bom, rel, fluxo, fmt = num } = {}) {
  const per = mesesTxt(U.per), q = fluxo ? U.per === 1 ? 'ante o mês anterior' : `ante os ${per} anteriores` : `em ${per}`; if (b == null || a == null || (rel && !b)) return '';
  const d = a - b; if (Math.abs(d) < 1e-9) return `<span class="dl">${ic('trending_flat')}${fluxo ? 'Igual ao período anterior' : `Sem mudança ${q}`}</span>`;
  return `<span class="dl ${bom ? (d > 0) === (bom === 'sobe') ? 'bom' : 'ruim' : ''}">${ic(d > 0 ? 'trending_up' : 'trending_down')}${d > 0 ? '+' : '−'}${rel ? pct(Math.abs(d / b)) : esc(fmt(Math.abs(d)))} ${q}</span>`;
}
const ind = (i, nome, v, sub, dl = '', { lista, cls = '', p } = {}) => `<${lista ? `button type="button" data-a="lista" data-k="${lista}"` : 'div'} class="in ${cls}"><span class="nm">${ic(i)}${esc(nome)}</span><b class="n">${esc(v)}</b>${p == null ? '' : `<span class="md"><i style="width:${Math.min(100, p * 100).toFixed(1)}%"></i></span>`}${sub ? `<span class="sb">${esc(sub)}</span>` : ''}${dl}</${lista ? 'button' : 'div'}>`;
const NS = 'Precisa de pelo menos 1.000 km e duas medições de sulco por pneu.';

// listas que abrem ao tocar em um indicador: [título, quem entra, coluna extra, valor]
const LISTAS = {
  total: ['Pneus cadastrados', () => 1, 'Situação', t => STATUS[t.status]], montado: ['Pneus em operação', t => t.status === 'montado', 'Km rodado', t => kmT(kmAtual(t))],
  estoque: ['Aguardando instalação', t => t.status === 'estoque', 'Em estoque há', t => qtd(dias(naSituacaoDesde(t), hoje()), 'dia', 'dias')], recapagem: ['Aguardando recapagem', t => t.status === 'recapagem', 'Fora há', t => qtd(dias(naSituacaoDesde(t), hoje()), 'dia', 'dias')],
  manutencao: ['Em manutenção', t => t.status === 'manutencao', 'Fora há', t => qtd(dias(naSituacaoDesde(t), hoje()), 'dia', 'dias')], indisp: ['Pneus indisponíveis', t => ['recapagem', 'manutencao'].includes(t.status), 'Situação', t => STATUS[t.status]],
  sucata: ['Pneus descartados', t => t.status === 'sucata', 'Motivo', t => t.motivo], limite: ['Perto do limite de desgaste', t => noLimiteEm(t, hoje()), 'Vida consumida', t => pct(consumo(t))],
  pressao: ['Pressão irregular', t => pressaoForaEm(t, hoje()) === true, 'Problema', t => saude(t).por.find(p => p.tipo === 'pressao')?.txt], minimo: ['Abaixo do limite mínimo', t => t.status === 'montado' && ultima(t)?.tread <= S.cfg.retirada, 'Vida consumida', t => pct(consumo(t))],
  consertos: ['Histórico elevado de manutenção', t => t.status !== 'sucata' && nConsertos(t) >= 2, 'Consertos', t => `${nConsertos(t)}, ${brl(soma((t.ev || []).filter(e => CONSERTOS.includes(e.t)), e => e.c))}`],
  abaixo: ['Rendem abaixo do esperado', null, 'Deve completar', x => `${kmT(x.rende)} nesta vida, ${pct(-x.p)} abaixo da média`], cedo: ['Descartados antes da hora', null, 'Vida consumida', x => `${pct(x.c)}, perda de ${brl(x.perda)}`],
};
function listaDe(k) { const R = resumo(), L = LISTAS[k], w = janelas(U.per); return k === 'abaixo' ? abaixoMedia(R.T).map(x => [x.t, L[3](x)]) : k === 'cedo' ? descartes(R.T, w.ini, w.fim).cedo.map(x => [x.t, L[3](x)]) : R.T.filter(L[1]).sort((a, b) => ['estoque', 'recapagem', 'manutencao', 'indisp'].includes(k) ? naSituacaoDesde(a) < naSituacaoDesde(b) ? -1 : 1 : (ultima(a)?.tread ?? 99) - (ultima(b)?.tread ?? 99)).map(t => [t, L[3](t)]); }

const cAlertas = (A, cls, n = 6) => `<section class="card ${cls}"><header><h2>O que resolver primeiro</h2><p>${A.length ? `${qtd(A.length, 'aviso', 'avisos')}, do mais urgente ao menos urgente` : 'Nenhum aviso aberto'}</p></header><div class="al">${A.slice(0, n).map(a => `<button type="button" data-a="${a.insp ? 'insp' : 'v'}" data-id="${esc(a.v.id)}"><span class="bola k${a.k}">${ic(a.ic, 1)}</span><span><b>${esc(a.tit)}</b><span class="t">${esc(a.txt)}</span></span>${ic('chevron_right')}</button>`).join('') || semDados('Tudo certo por aqui.')}</div></section>`;
function cMensal(R, cls) {
  const ct = R.ms.map(m => { const g = gastos(R.T, m.k + '-01', m.fim); return { c: m.c, n: m.n, s: [g.compra, g.recapagem, g.conserto, g.descarte] }; }), S4 = [['Aquisição', 'c1'], ['Recapagem', 'c2'], ['Consertos e vulcanizações', 'c3'], ['Descarte', 'c4']], us = S4.map((s, i) => i).filter(i => ct.some(x => x.s[i]));
  return cartao(cls, 'Quanto custou cada mês', `Gasto com pneus nos últimos ${R.ms.length} meses`, us.length ? colunas(ct.map(x => ({ ...x, s: us.map(i => x.s[i]) })), us.map(i => ({ n: S4[i][0], cor: `var(--${S4[i][1]})` })), brlk) : semDados('Nenhum custo registrado no período.'), ['Mês', ...S4.map(s => s[0])], ct.map(x => [x.n, ...x.s.map(y => brl(y))]));
}
function cCpk(R, cls) {
  const s = R.ms.map(m => ({ c: m.c, n: m.n, v: cpkFrota(R.T, m.fim) })).filter(x => x.v), f = s[s.length - 1];
  return cartao(cls, s.length > 1 ? `Custo por km ${f.v < s[0].v ? 'caiu' : 'subiu'} ${num(Math.abs(f.v / s[0].v - 1) * 100)}% desde ${s[0].n}` : 'Evolução do custo por km', 'Todos os custos divididos pelo km de cada pneu, acumulado até o fim do mês', s.length > 1 ? linha('g-cpk', s, (v, e) => brl(v, e ? 3 : 4)) : semDados('A curva aparece a partir do segundo mês com custo e km registrados.'), ['Mês', 'R$ por km'], s.map(x => [x.n, reais(x.v)]));
}

function aGeral(R, w) {
  const a = contagem(R.T, w.fim), tem = R.T.some(t => inicioT(t) <= w.antFim), b = tem ? contagem(R.T, w.antFim) : {}, g = gastos(R.T, w.ini, w.fim), ga = tem ? gastos(R.T, w.antIni, w.antFim) : {}, all = gastos(R.T, '', w.fim), inv = all.compra + all.recapagem, invA = tem ? (x => x.compra + x.recapagem)(gastos(R.T, '', w.antFim)) : null, de = (n, t = a.total) => t ? n / t : null;
  const st = (k, i, nome, bom) => ind(i, nome, num(a[k]), `${pct(de(a[k]))} do total`, varia(a[k], b[k], { bom }), { lista: k, p: de(a[k]) || 0 }), pr = previstos(R.M), orc = soma(pr.ms, m => m.r * S.cfg.precoRecap + m.x * S.cfg.precoNovo);
  return `<h2 class="sec">Situação dos pneus</h2>${tem ? '' : `<p class="mut sm" style="margin-top:4px!important">A comparação com o período anterior aparece quando houver ${mesesTxt(U.per)} de histórico. Escolha um período menor para comparar antes.</p>`}<div class="ins">${ind('tire_repair', 'Pneus cadastrados', num(a.total), `${qtd(a.total - a.sucata, 'ativo', 'ativos')} e ${qtd(a.sucata, 'descartado', 'descartados')}`, varia(a.total, b.total), { lista: 'total', cls: 'dest' })}${st('montado', 'local_shipping', 'Em operação')}${st('estoque', 'inventory_2', 'Em estoque')}${st('recapagem', 'autorenew', 'Em recapagem')}${st('manutencao', 'handyman', 'Em manutenção', 'desce')}${st('indisp', 'block', 'Indisponíveis', 'desce').replace('do total', 'do total, em recapagem ou manutenção')}${st('sucata', 'delete_sweep', 'Descartados')}</div>
  <h2 class="sec">Atenção e dinheiro</h2><div class="ins q">${ind('warning', 'Perto do limite de desgaste', num(a.limite), `${pct(de(a.limite, a.montado))} dos pneus em operação, com ${num(S.cfg.atencao, 1)} mm ou menos`, varia(a.limite, b.limite, { bom: 'desce' }), { lista: 'limite', cls: a.limite ? 'av' : '' })}${ind('tire_repair', 'Pressão irregular', a.psiN ? num(a.psi) : '–', a.psiN ? `${pct(de(a.psi, a.psiN))} dos ${num(a.psiN)} com pressão medida` : 'Sem medição ou sem pressão recomendada no veículo', a.psiN ? varia(a.psi, b.psiN ? b.psi : null, { bom: 'desce' }) : '', { lista: 'pressao', cls: a.psi ? 'av' : '' })}${ind('account_balance_wallet', 'Investimento total', brlk(inv), `${brl(a.total ? inv / a.total : 0)} por pneu, em compra e recapagem`, varia(inv, invA, { fmt: brlk }))}${ind('receipt_long', `Custo em ${mesesTxt(U.per)}`, brlk(g.total), R.cpk ? `${reais(R.cpk)} por km rodado` : 'Compra, recapagem, consertos e descarte', varia(g.total, ga.total, { bom: 'desce', rel: 1, fluxo: 1 }))}</div>
  ${S.modo === 'exemplo' ? '' : vPassos(R.V)}<div class="gr">${cAlertas(alertas(R.V), 'c5', 4)}${cMensal(R, 'c7')}${cCpk(R, 'c6')}
  ${cartao('c6', orc ? `Próximos 6 meses pedem ${brlk(orc)}` : 'Trocas previstas', 'Pneus que chegam ao limite de retirada, pelo ritmo de desgaste de cada um', pr.L.length ? colunas(pr.ms.map(m => ({ c: m.c, n: m.n, s: [m.r, m.x] })), [{ n: 'Recapar', cor: 'var(--c1)' }, { n: 'Comprar novo', cor: 'var(--c2)' }], v => num(v)) : semDados('Registre inspeções com hodômetro para o sistema prever as trocas.'), ['Mês', 'Recapar', 'Comprar', 'Orçamento'], pr.L.length ? pr.ms.map(m => [m.n, m.r, m.x, brl(m.r * S.cfg.precoRecap + m.x * S.cfg.precoNovo)]) : [])}
  ${ia ? `<section class="card c12"><header><h2>Leitura do painel pela IA</h2><p>O Claude recebe só os números somados deste painel, sem placas, e sugere ações. Confira antes de decidir.</p></header>${U.iaTxt ? `<div class="ia">${esc(U.iaTxt)}</div>` : ''}<div>${btn('ia', 'auto_awesome', U.iaOn ? 'Analisando…' : U.iaTxt ? 'Analisar de novo' : 'Analisar minha frota', 'ton')}</div></section>` : ''}</div>`;
}

function aDesempenho(R) {
  const km = R.rod.map(kmAtual), sc = R.T.filter(t => t.status === 'sucata' && t.km > 0).map(t => t.km), tot = R.T.map(kmTotal).filter(Boolean), ca = carcacas(R.T), W = R.T.flatMap(vidasDe), ab = abaixoMedia(R.T);
  const G = porGrupo(R.T, t => U.gm === 'marca' ? t.marca : [t.marca, t.modelo].filter(Boolean).join(' '), kmTotal, 2).sort((a, b) => b.v - a.v), vd = {}; R.T.filter(t => t.status !== 'sucata').forEach(t => vd[t.life || 0] = (vd[t.life || 0] || 0) + 1);
  const vk = porGrupo(W, x => vidaNome(x.n), x => x.rende), vc = porGrupo(W, x => vidaNome(x.n), x => x.cpk), ord = L => L.sort((a, b) => (a.n === 'Novo' ? '0' : a.n).localeCompare(b.n === 'Novo' ? '0' : b.n)), tq = (L, f) => L.map(x => ({ ...x, tip: `${x.n}\n${f(x.v)}\n${qtd(x.q, 'amostra', 'amostras')}` }));
  const mx = Math.max(...sc, 1), ps = [5e3, 1e4, 2e4, 25e3, 5e4, 1e5].find(p => mx / p <= 6) || 2e5, fx = Array.from({ length: Math.ceil(mx / ps) }, (_, i) => ({ n: `${num(i * ps / 1e3)} a ${num((i + 1) * ps / 1e3)} mil km`, v: sc.filter(k => k > i * ps && k <= (i + 1) * ps).length }));
  const pv = porGrupo(R.rod.map(t => ({ t, r: vidasDe(t).pop()?.rende })), x => nomeV(S.V.get(x.t.vid)), x => x.r, 2).sort((a, b) => a.v - b.v), m = mediaDe(pv.map(x => x.v)), nv = vk.find(x => x.n === 'Novo'), rc = W.filter(x => x.n && x.rende).map(x => x.rende);
  return `<div class="ins q">${ind('speed', 'Km médio por pneu', km.length ? kmT(mediaDe(km)) : '–', 'Pneus em operação, sem estepes')}${ind('flag', 'Km médio até o descarte', sc.length ? kmT(mediaDe(sc)) : '–', sc.length ? qtd(sc.length, 'pneu descartado', 'pneus descartados') : 'Nenhum descarte com km registrado', '', { lista: 'sucata' })}${ind('timeline', 'Vida útil estimada', tot.length ? kmT(mediaDe(tot)) : '–', tot.length ? `Até o limite de retirada, em ${qtd(tot.length, 'pneu', 'pneus')}` : 'Aparece após 1.000 km medidos')}${ind('recycling', 'Aproveitamento de carcaças', ca ? pct(ca.p) : '–', ca ? `${num(ca.r)} de ${num(ca.n)} foram recapadas ao fim da primeira vida` : 'Nenhum pneu terminou a primeira vida', '', { p: ca?.p })}</div><div class="gr">
  ${cartao('c7', G.length > 1 ? `${G[0].n} roda mais: ${kmT(G[0].v)}` : 'Vida útil por fabricante e modelo', 'Km médio que cada pneu deve completar, com 2 pneus ou mais', `<div class="seg" role="group" aria-label="Comparar por">${[['marca', 'Fabricante'], ['modelo', 'Modelo']].map(([k, n]) => `<button type="button" data-a="gm" data-k="${k}" aria-pressed="${U.gm === k}">${n}</button>`).join('')}</div>${G.length ? barras(tq(G.slice(0, 8), kmT), kmT) : semDados(NS)}`, [U.gm === 'marca' ? 'Fabricante' : 'Modelo', 'Vida útil', 'Pneus'], G.map(x => [x.n, kmT(x.v), x.q]))}
  ${cartao('c5', nv && rc.length ? `Recapado rende ${pct(mediaDe(rc) / nv.v)} do novo` : 'Novos e recapados', 'Km que cada vida rende e quanto custa', vk.length ? `<h3>Km por vida</h3>${barras(tq(ord(vk), kmT), kmT)}${vc.length ? `<h3>Custo por km</h3>${barras(tq(ord(vc), reais), reais)}` : ''}` : semDados(NS))}
  ${cartao('c7', ab.length ? `${qtd(ab.length, 'pneu rende', 'pneus rendem')} bem menos que a média` : 'Pneus abaixo da média', 'Devem rodar 20% a menos que os de mesma medida e vida', ab.length ? tabela(['Pneu', 'Onde está', 'Deve completar', 'Média do grupo', 'Diferença'], ab.slice(0, 5).map(x => [lk(x.t), esc(onde(x.t)), kmT(x.rende), kmT(x.media), `−${pct(-x.p)}`]), 2) + (ab.length > 5 ? `<div>${btn('lista', '', `Ver os ${ab.length}`, 'ton', { k: 'abaixo' })}</div>` : '') : semDados(pv.length ? 'Nenhum pneu destoa do grupo.' : NS))}
  ${cartao('c5', 'Recapagens por pneu', 'Pneus ativos em cada vida', Object.keys(vd).length ? barras(Object.entries(vd).map(([k, v]) => ({ n: vidaNome(+k), v })), v => num(v)) : semDados('Sem pneus ativos.'))}
  ${cartao('c7', pv.length > 1 ? `${pv[0].n} é onde o pneu dura menos` : 'Comparativo por veículo', `Km que cada vida de pneu rende no veículo, do pior para o melhor${m ? `. Média: ${kmT(m)}` : ''}`, pv.length ? barras(tq(pv.slice(0, 10), kmT), kmT) : semDados(NS), ['Veículo', 'Km por vida', 'Pneus'], pv.map(x => [x.n, kmT(x.v), x.q]))}
  ${cartao('c5', 'Km rodado até o descarte', 'Pneus descartados por faixa de km', sc.length ? barras(fx, v => num(v)) : semDados('Nenhum descarte com km registrado.'))}</div>`;
}

function aCustos(R, w) {
  const tem = R.T.some(t => inicioT(t) <= w.antFim), g = gastos(R.T, w.ini, w.fim), a = tem ? gastos(R.T, w.antIni, w.antFim) : {}, ec = economia(R.T, w.ini, w.fim), ano = gastos(R.T, janelas(12).ini, w.fim), per = mesesTxt(U.per), v = k => varia(g[k], a[k], { rel: 1, fluxo: 1, bom: 'desce' });
  const vm = new Map(); for (const t of R.T) { const x = veiculoRef(t); if (!x) continue; const o = vm.get(x.id) || { x, T: [] }; o.T.push(t); vm.set(x.id, o); }
  const Vc = [...vm.values()].map(o => ({ ...o, c: gastos(o.T, w.ini, w.fim).total, k: cpkFrota(o.T) })).filter(o => o.c || o.k).sort((p, q) => q.c - p.c), mc = Math.max(...Vc.map(o => o.c), 1);
  const F = unicos(R.T, 'marca').map(n => { const L = R.T.filter(t => t.marca === n); return { n, v: gastos(L, w.ini, w.fim).total, q: L.length }; }).filter(x => x.v).sort((p, q) => q.v - p.v), mk = marcas(R.T);
  const an = {}; R.T.forEach(t => (t.ev || []).forEach(e => { if (e.c) an[e.d.slice(0, 4)] = (an[e.d.slice(0, 4)] || 0) + e.c; })); const An = Object.entries(an).sort().slice(-5).map(([n, v]) => ({ n, v }));
  return `<h2 class="sec">Gastos em ${per}</h2><div class="ins q">${ind('shopping_cart', 'Aquisição', brlk(g.compra), pct(g.total ? g.compra / g.total : 0) + ' do gasto', v('compra'))}${ind('autorenew', 'Recapagens', brlk(g.recapagem), qtd(g.nRecap, 'recapagem', 'recapagens'), v('recapagem'))}${ind('handyman', 'Consertos e vulcanizações', brlk(g.conserto), qtd(g.nConserto, 'serviço', 'serviços'), v('conserto'))}${ind('delete_sweep', 'Descartes', brlk(g.descarte), 'Transporte e destinação informados', v('descarte'))}</div>
  <div class="ins q">${ind('payments', 'Custo por km', R.cpk ? reais(R.cpk) : '–', R.cpk ? 'Por pneu, desde a compra' : 'Precisa de custo e 1.000 km rodados', varia(R.cpk, tem ? cpkFrota(R.T, w.antFim) : null, { rel: 1, bom: 'desce' }), { cls: 'dest' })}${ind('calendar_month', 'Média por mês', brlk(g.total / U.per), `${brlk(g.total)} em ${per}`)}${ind('event_note', 'Últimos 12 meses', brlk(ano.total), 'Todos os gastos com pneus')}${ind('savings', 'Economia com recapagem', ec.q ? brlk(ec.v) : '–', ec.q ? `${qtd(ec.q, 'recapagem', 'recapagens')} no lugar de pneus novos${ec.aj ? `, contando que o recapado rende ${pct(ec.k)}` : ''}` : 'Nenhuma recapagem com valor no período')}</div><div class="gr">
  ${cMensal(R, 'c7')}${cartao('c5', 'Ano a ano', 'Gasto total com pneus', An.length ? barras(An, brlk) : semDados('Nenhum custo registrado.'))}
  ${cCpk(R, 'c12')}
  ${cartao('c7', Vc.length > 1 ? `${nomeV(Vc[0].x)} é o que mais gasta` : 'Custo por veículo', `Gasto em ${per}, pelos pneus que estão ou estiveram por último em cada veículo`, Vc.length ? tabela(['Veículo', `Gasto em ${per}`, 'R$ por km', 'Pneus'], Vc.slice(0, 8).map(o => [`<button type="button" class="lk" data-a="v" data-id="${esc(o.x.id)}">${esc(nomeV(o.x))}</button>`, `<span class="bv"><i style="width:${(o.c / mc * 100).toFixed(1)}%"></i></span>${brl(o.c)}`, o.k ? reais(o.k) : '–', num(o.T.length)]), 1) : semDados('Nenhum custo ligado a veículos.'), ['Veículo', 'Gasto', 'R$ por km'], Vc.length > 8 ? Vc.map(o => [nomeV(o.x), brl(o.c), o.k ? reais(o.k) : '–']) : [])}
  ${cartao('c5', mk.length > 1 ? `${mk[0].n} tem o km mais barato` : 'Custo por fabricante', `Gasto em ${per} e custo por km estimado até o limite`, F.length ? `<h3>Gasto</h3>${barras(F.slice(0, 8).map(x => ({ ...x, tip: `${x.n}\n${brl(x.v)}\n${qtd(x.q, 'pneu', 'pneus')}` })), brlk)}${mk.length ? `<h3>Custo por km</h3>${barras(mk.slice(0, 8).map(x => ({ ...x, tip: `${x.n}\n${reais(x.v)} por km\n${x.q} pneus` })), reais)}` : ''}` : semDados('Nenhum custo registrado no período.'))}</div>`;
}

function aOperacao(R) {
  const n = k => listaDe(k).length, velho = k => { const L = R.T.filter(t => t.status === k).map(naSituacaoDesde).sort(); return L.length ? `O mais antigo espera há ${qtd(dias(L[0], hoje()), 'dia', 'dias')}` : 'Nenhum no momento'; }, pr = previstos(R.M).L.filter(x => x.p.dias <= 90);
  const Vs = R.V.map(v => { const T = pneusDe(v.id), P = posicoes(v), tr = T.map(ultima).filter(Boolean).map(u => u.tread), d = ultimaInsp(v); return { v, T, P, lim: T.filter(t => noLimiteEm(t, hoje())).length, psi: T.filter(t => pressaoForaEm(t, hoje())).length, min: tr.length ? Math.min(...tr) : null, d, k: nivelV(v) }; }).sort((a, b) => b.lim - a.lim || b.psi - a.psi || (a.min ?? 99) - (b.min ?? 99) || b.T.length - a.T.length);
  const px = new Map(), CO = { E: 0, EE: 0, EI: 1, DI: 2, D: 3, DE: 3 };
  for (const v of R.V) for (const p of posicoes(v)) { const k = p.est ? 'Estepe' : `${LAYOUTS[v.layout].reb ? 'Reboque, eixo' : 'Eixo'} ${p.eixo}`, l = px.get(k) || [0, 1, 2, 3].map(() => ({ n: 0, T: [] })), o = l[p.est ? 0 : CO[p.lado]]; o.n++; const t = pneuEm(v.id, p.id); if (t) o.T.push(t); px.set(k, l); }
  const od = k => /^R/.test(k) ? 1 : /^Es/.test(k) ? 2 : 0, Px = [...px].sort((a, b) => od(a[0]) - od(b[0]) || a[0].localeCompare(b[0]));
  const cel = o => { if (!o.n) return '<td></td>'; const s = mediaDe(o.T.map(ultima).filter(Boolean).map(u => u.tread)), l = o.T.filter(t => noLimiteEm(t, hoje())).length; return `<td><b>${s == null ? '–' : num(s, 1) + ' mm'}</b><span>${o.T.length} de ${o.n}</span>${l ? `<span class="lim">${ic('warning', 1)}${l} no limite</span>` : ''}</td>`; };
  const mv = R.T.flatMap(t => (t.ev || []).filter(e => EV_ST[e.t] && e.t !== 'compra' || e.t === 'rodízio' || CONSERTOS.includes(e.t)).map(e => ({ t, e }))).sort((a, b) => a.e.d < b.e.d ? 1 : a.e.d > b.e.d ? -1 : 0), IC = { montagem: 'build', retirada: 'output', envio: 'outbox', recapagem: 'autorenew', 'manutenção': 'handyman', conserto: 'handyman', 'vulcanização': 'handyman', retorno: 'undo', descarte: 'delete_sweep', 'rodízio': 'swap_horiz' };
  return `<div class="ins">${ind('autorenew', 'Aguardando recapagem', num(n('recapagem')), velho('recapagem'), '', { lista: 'recapagem' })}${ind('inventory_2', 'Aguardando instalação', num(n('estoque')), velho('estoque'), '', { lista: 'estoque' })}${ind('handyman', 'Em manutenção', num(n('manutencao')), velho('manutencao'), '', { lista: 'manutencao' })}${ind('history', 'Manutenção frequente', num(n('consertos')), '2 consertos ou mais', '', { lista: 'consertos', cls: n('consertos') ? 'av' : '' })}${ind('trending_down', 'Rodam menos que o esperado', num(n('abaixo')), '20% abaixo da vida esperada', '', { lista: 'abaixo', cls: n('abaixo') ? 'av' : '' })}</div><div class="gr">
  ${cAlertas(alertas(R.V), 'c6', 7)}
  <section class="card c6"><header><h2>${pr.length ? `${qtd(pr.length, 'substituição prevista', 'substituições previstas')} em 90 dias` : 'Substituições previstas'}</h2><p>Pela data em que cada pneu chega ao limite de retirada</p></header>${pr.length ? tabela(['Data', 'Pneu', 'Onde está', 'O que fazer'], pr.slice(0, 7).map(x => [x.p.dias ? dbr(x.p.data) : tag(2, 'Agora'), lk(x.t), esc(onde(x.t)), x.rec ? 'Recapar' : 'Comprar novo']), 9) + `<div>${btn('ir', '', 'Ver previsão completa', 'ton', { r: 'previsao' })}</div>` : semDados('Nenhuma nos próximos 90 dias, ou ainda faltam medições para prever.')}</section>
  ${cartao('c12', 'Situação por veículo', 'Primeiro os que têm pneus perto do limite ou com pressão irregular', tabela(['Veículo', 'Pneus instalados', 'Perto do limite', 'Pressão irregular', 'Menor sulco', 'Última inspeção', 'Situação'], Vs.slice(0, U.lim > 60 ? 999 : 6).map(o => [`<button type="button" class="lk" data-a="v" data-id="${esc(o.v.id)}">${esc(nomeV(o.v))}</button>`, `${o.T.length} de ${o.P.length}`, num(o.lim), num(o.psi), o.min == null ? '–' : num(o.min, 1) + ' mm', o.d ? dbr(o.d) : 'Nunca', o.T.length ? tag(o.k) : '<span class="tag">Sem pneus</span>']), 9) + (Vs.length > 6 && U.lim <= 60 ? `<div>${btn('mais', '', `Mostrar os ${Vs.length}`, 'ton')}</div>` : ''))}
  ${cartao('c6', 'Pneus por eixo e posição', 'Sulco médio, pneus instalados e quantos estão perto do limite', `<div class="scroll"><table class="px"><thead><tr><th></th><th>Esquerdo externo</th><th>Esquerdo interno</th><th>Direito interno</th><th>Direito externo</th></tr></thead><tbody>${Px.map(([k, l]) => `<tr><th>${esc(k)}</th>${l.map(cel).join('')}</tr>`).join('')}</tbody></table></div><p class="mut sm">Rodado simples aparece nas colunas externas.</p>`)}
  <section class="card c6"><header><h2>Últimas movimentações</h2><p>Montagens, retiradas, rodízios, consertos e descartes</p></header><div class="al">${mv.slice(0, 8).map(({ t, e }) => `<button type="button" data-a="t" data-id="${esc(t.id)}"><span class="bola">${ic(IC[e.t] || 'swap_horiz')}</span><span><b>${esc(`Pneu ${t.fogo}: ${e.t === 'envio' ? 'enviado para recapagem' : e.t === 'recapagem' ? 'voltou recapado' : e.t}`)}</b><span class="t">${esc([dbr(e.d), e.n].filter(Boolean).join('. '))}</span></span>${ic('chevron_right')}</button>`).join('') || semDados('Nenhuma movimentação registrada.')}</div></section></div>`;
}

function aDesgaste(R, w) {
  const us = R.rod.map(ultima).filter(Boolean), cs = R.rod.map(consumo).filter(x => x != null), ds = R.rod.map(desgaste).filter(Boolean), D = descartes(R.T, w.ini, w.fim), Da = R.T.some(t => inicioT(t) <= w.antFim) ? descartes(R.T, w.antIni, w.antFim) : null, mn = us.filter(u => u.tread <= S.cfg.retirada).length, lg = us.filter(u => u.tread < S.cfg.legal).length, per = mesesTxt(U.per);
  const F = [['Até o mínimo legal', 0, S.cfg.legal], ['Retirada', S.cfg.legal, S.cfg.retirada], ['Atenção', S.cfg.retirada, S.cfg.atencao], ['Meia-vida', S.cfg.atencao, 10], ['Alto', 10, 99]], fx = F.map(([n, a, b], i) => ({ n: `${n} (${i === 4 ? 'mais de 10' : `${num(a, a % 1 ? 1 : 0)} a ${num(b, b % 1 ? 1 : 0)}`} mm)`, v: us.filter(u => (i ? u.tread > a : u.tread >= 0) && u.tread <= b).length, cor: i < 2 ? 'var(--crit)' : i === 2 ? 'var(--warn)' : '' }));
  const cx = [[0, .25], [.25, .5], [.5, .75], [.75, 1], [1, 99]].map(([a, b], i) => ({ n: i === 4 ? 'No limite ou além' : `${a * 100}% a ${b * 100}%`, v: cs.filter(c => c >= a && c < b).length, cor: i === 4 ? 'var(--crit)' : '' }));
  const gp = { 'Dianteiro': [], 'Traseiro externo': [], 'Traseiro interno': [], 'Reboque': [] }; R.rod.forEach(t => { const x = desgaste(t), v = S.V.get(t.vid); if (x && v) gp[LAYOUTS[v.layout].reb ? 'Reboque' : dianteiro(v, t.pos) ? 'Dianteiro' : t.pos[2] === 'I' ? 'Traseiro interno' : 'Traseiro externo'].push(x * 1e4); });
  const ex = Object.entries(gp).filter(([, l]) => l.length).map(([n, l]) => ({ n, v: media(l) })).sort((a, b) => b.v - a.v), mt = {}; D.L.forEach(x => mt[x.t.motivo || 'Outro'] = (mt[x.t.motivo || 'Outro'] || 0) + 1); const mts = Object.entries(mt).map(([n, v]) => ({ n, v })).sort((a, b) => b.v - a.v);
  const dm = R.ms.map(m => { const L = descartes(R.T, m.k + '-01', m.fim).L, c = L.filter(x => x.cedo).length; return { c: m.c, n: m.n, s: [L.length - c, c] }; }), pi = R.rod.filter(t => consumo(t) != null).sort((a, b) => consumo(b) - consumo(a)).slice(0, 6), prova = D.L.filter(x => x.t.desc?.foto).length;
  return `<h2 class="sec">Desgaste dos pneus em operação</h2><div class="ins q">${ind('straighten', 'Sulco médio', us.length ? num(R.sulco, 1) + ' mm' : '–', `Limite de retirada: ${num(S.cfg.retirada, 1)} mm`)}${ind('hourglass_bottom', 'Vida útil consumida', cs.length ? pct(mediaDe(cs)) : '–', 'Média da borracha já gasta', '', { p: mediaDe(cs) })}${ind('trending_down', 'Desgaste médio', ds.length ? num(mediaDe(ds) * 1e4, 2) + ' mm' : '–', ds.length ? 'A cada 10 mil km' : 'Aparece após 1.000 km medidos')}${ind('error', 'Abaixo do limite mínimo', num(mn), lg ? `${num(lg)} abaixo do mínimo legal de ${num(S.cfg.legal, 1)} mm` : `Com ${num(S.cfg.retirada, 1)} mm ou menos`, '', { lista: 'minimo', cls: mn ? 'av' : '' })}</div><div class="gr">
  ${cartao('c6', 'Profundidade dos sulcos', 'Pneus rodando por faixa, sem estepes', us.length ? barras(fx, v => num(v)) : semDados('Registre uma inspeção para ver as faixas.'))}${cartao('c6', 'Vida útil consumida', 'Pneus por parte da borracha útil já gasta', cs.length ? barras(cx, v => num(v)) : semDados('Registre uma inspeção para ver as faixas.'))}
  ${cartao('c7', 'Os mais gastos', 'Em ordem de vida útil consumida', pi.length ? tabela(['Pneu', 'Onde está', 'Sulco', 'Consumido'], pi.map(t => [lk(t), esc(onde(t)), barra(t), pct(consumo(t))]), 3) : semDados('Nenhum pneu medido.'))}${cartao('c5', ex.length ? `${ex[0].n} gasta mais` : 'Desgaste por posição', 'Milímetros a cada 10 mil km', ex.length ? barras(ex, v => num(v, 2)) : semDados('Precisa de pelo menos 1.000 km medidos.'))}</div>
  <h2 class="sec">Descartes em ${per}</h2><div class="ins q">${ind('delete_sweep', 'Pneus descartados', num(D.L.length), `${num(prova)} com foto`, varia(D.L.length, Da ? Da.L.length : null, { bom: 'desce', fluxo: 1 }), { lista: 'sucata' })}${ind('running_with_errors', 'Descarte prematuro', D.p == null ? '–' : pct(D.p), D.med ? `${num(D.cedo.length)} de ${num(D.med)} saíram com menos de 80% da vida consumida` : 'Nenhum descarte medido no período', D.p == null ? '' : varia(D.p * 100, Da?.p == null ? null : Da.p * 100, { bom: 'desce', fluxo: 1, fmt: x => num(x) + ' pontos' }), { lista: 'cedo', cls: D.cedo.length ? 'av' : '' })}${ind('money_off', 'Borracha perdida', brlk(D.perda), 'Valor da vida não usada nos descartes prematuros')}${ind('flag', 'Km médio no descarte', D.L.length ? kmT(mediaDe(D.L.map(x => x.t.km || 0))) : '–', 'Dos descartados no período')}</div><div class="gr">
  ${cartao('c5', mts.length ? `${mts[0].n} lidera os descartes` : 'Motivos de descarte', `Motivos em ${per}`, mts.length ? barras(mts, v => num(v)) : semDados('Nenhum descarte no período.'))}${cartao('c7', 'Descartes por mês', 'Prematuro: saiu com menos de 80% da vida útil consumida', dm.some(x => x.s[0] + x.s[1]) ? colunas(dm, [{ n: 'Na hora certa ou sem medição', cor: 'var(--c1)' }, { n: 'Prematuro', cor: 'var(--c2)' }], v => num(v)) : semDados('Nenhum descarte nos últimos meses.'), ['Mês', 'No tempo', 'Prematuro'], dm.map(x => [x.n, ...x.s]))}</div>`;
}
const lk = t => `<button type="button" class="lk" data-a="t" data-id="${esc(t.id)}">${esc(t.fogo)}</button>`;
const onde = t => { const v = S.V.get(t.vid); return v ? `${v.frota || v.placa}, ${posNome(t.pos).toLowerCase()}` : STATUS[t.status]; };
// células já em HTML; a partir da coluna r, alinhadas à direita
const tabela = (cab, L, r = 9) => `<div class="scroll"><table class="stack tb"><thead><tr>${cab.map((c, i) => `<th${i >= r ? ' class="r"' : ''}>${esc(c)}</th>`).join('')}</tr></thead><tbody>${L.map(l => `<tr>${l.map((c, i) => `<td${i >= r ? ' class="r"' : ''}>${c}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`;

function vPainel() {
  const R = resumo(), w = janelas(U.per), impl = !R.T.length, aba = impl ? 'geral' : U.aba, nc = R.cont[2], vc = R.V.filter(v => nivelV(v) === 2).length, posT = soma(R.V, v => posicoes(v).length);
  const tit = !R.V.length && impl ? 'Nenhum veículo neste filtro' : impl ? U.marca ? 'Nenhum pneu neste filtro' : `${num(R.V.length)} veículos prontos para receber ${num(posT)} pneus` : aba !== 'geral' ? { desempenho: 'Desempenho e vida útil', custos: 'Controle financeiro', operacao: 'Monitoramento da operação', desgaste: 'Desgaste e descarte' }[aba] : nc ? `${qtd(nc, 'pneu crítico', 'pneus críticos')} em ${qtd(vc, 'veículo', 'veículos')}` : R.cont[1] ? `Nenhum pneu crítico; ${R.cont[1]} em atenção` : us0(R) ? 'Todos os pneus medidos estão em dia' : 'Pneus cadastrados, faltam as medições';
  const sub = impl ? 'Complete os passos abaixo para o painel ganhar vida.' : { geral: `${qtd(R.V.length, 'veículo', 'veículos')} e ${qtd(R.M.length, 'pneu montado', 'pneus montados')}. Toque em um indicador para ver os pneus.`, desempenho: 'Quanto cada pneu roda e quem rende mais.', custos: 'Para onde vai o dinheiro dos pneus.', operacao: 'Toque em um caminhão para abrir.', desgaste: 'Quanta borracha resta e por que os pneus saem de uso.' }[aba];
  const mapa = impl || aba === 'operacao' ? `<div class="mapa">${R.V.slice(0, 120).map(v => `<button type="button" data-a="v" data-id="${esc(v.id)}" data-tip="${esc(`${nomeV(v)}\n${[v.tipo, KN[nivelV(v)] || 'Sem medição'].join(', ')}`)}" aria-label="${esc(`${nomeV(v)}, ${KN[nivelV(v)] || 'sem medição'}`)}">${camSvg(v)}<span>${esc(v.frota || v.placa)}</span></button>`).join('')}</div>${R.V.length > 120 ? `<p class="sm">Mostrando 120 de ${R.V.length}. Use os filtros para ver os demais.</p>` : ''}${impl ? '' : `<div class="leg"><span><i style="background:#dfeee1"></i>Em dia, ${R.cont[0]}</span><span><i style="background:var(--yel)"></i>Atenção, ${R.cont[1]}</span><span><i style="background:#ff6b5c"></i>Crítico, ${R.cont[2]}</span>${R.cont.n ? `<span><i style="background:#dfeee1;opacity:.6"></i>Sem medição, ${R.cont.n}</span>` : ''}<span><i style="border:1.5px solid #9dbca1"></i>Posição vazia</span></div>`}` : '';
  return `<div class="band hero"><div class="topo"><div><h1>${esc(tit)}</h1><p class="mut" style="margin-top:6px">${sub}</p></div></div><div class="opc">${menuB('painel', aba, impl)}${filtros(1)}</div>${mapa}</div><div class="band pnl">${impl ? S.modo === 'exemplo' ? '' : vPassos(R.V) : { geral: aGeral, desempenho: aDesempenho, custos: aCustos, operacao: aOperacao, desgaste: aDesgaste }[aba](R, w)}</div>`;
}
const us0 = R => R.M.some(ultima);
async function analisarIA() {
  if (U.iaOn) return; const R = resumo(), pr = previstos(R.M); U.iaOn = true; U.iaTxt = ''; render();
  const d = { exemplo: S.modo === 'exemplo', veiculos: R.V.length, pneusRodando: R.M.length, emDia: R.cont[0], atencao: R.cont[1], criticos: R.cont[2], cpk: R.cpk, sulcoMedioMm: R.sulco, pressaoCorreta: R.pPsi, inspecaoEmDia: R.pInsp, meses: U.per, gasto: R.gasto, cpkProjetadoPorMarca: marcas(R.T).map(x => ({ marca: x.n, cpk: +x.v.toFixed(4), pneus: x.q })), trocasPrevistas: pr.ms.map(m => ({ mes: m.n, recapar: m.r, comprar: m.x })), estoque: R.T.filter(t => t.status === 'estoque').length, naRecapadora: R.T.filter(t => t.status === 'recapagem').length, limites: S.cfg };
  try { const r = await ia('Você é gestor de frotas especialista em pneus. Com base apenas nos números em JSON abaixo, escreva em português do Brasil, em texto puro sem markdown, um parecer de até 160 palavras: a situação em uma frase, depois três ações em ordem de prioridade com o número que justifica cada uma. Não invente dados nem economias. Avise se a amostra de alguma marca for pequena.\n' + JSON.stringify(d), { onText: ({ text }) => { U.iaTxt = text; const e = main.querySelector('.ia'); if (e) e.textContent = text; else render(); } }); U.iaTxt = r.text; }
  catch (e) { if (e.code === 'not_granted') ia = null; U.iaTxt = ''; aviso(e.code === 'rate_limited' ? 'Muitas análises seguidas. Tente em alguns minutos.' : 'A análise não foi concluída.'); }
  U.iaOn = false; render();
}

// --- veículos ---
const grupos = L => { const m = new Map(); L.forEach(v => { const k = [v.marca, v.modelo].filter(Boolean).join(' ') || `${v.tipo}, modelo não informado`; m.has(k) ? m.get(k).push(v) : m.set(k, [v]); }); return [...m].sort((a, b) => b[1].length - a[1].length); };
function vVeiculos() {
  const q = chave(U.qv), L = veics().filter(passaV).filter(v => !q || [v.placa, v.frota, v.modelo, v.marca, v.tipo, v.unid, nomeCc(v.cc)].some(x => chave(x).includes(q))).filter(v => !U.cc || (v.cc || '-') === U.cc).filter(v => U.vf === '' || String(nivelV(v)) === U.vf);
  return `<div class="band"><div class="topo"><div><h1>Veículos</h1></div><div class="row">${btn('importar', 'upload_file', 'Importar planilha', 'ton', { tipo: 'veiculos' })}${S.V.size ? btn('centros', 'account_balance', 'Centros de custo', 'ton') + btn('lote', 'edit_note', 'Editar em grupo', 'ton') + btn('odos', 'speed', 'Hodômetros', 'ton') : ''}${btn('novoV', 'add', 'Novo veículo')}</div></div>
  <div class="row" style="margin-bottom:14px"><label class="busca">${ic('search')}<input id="q-v" type="search" placeholder="Placa, frota ou modelo" aria-label="Buscar veículo" value="${esc(U.qv)}"></label>${filtros().replace(/<\/div>$/, () => `<select id="f-cc" aria-label="Centro de custo">${[...opCc(U.cc, 'Todos os centros'), ['-', 'Sem centro de custo']].map(([k, n]) => `<option value="${esc(k)}"${k === U.cc ? ' selected' : ''}>${esc(n)}</option>`).join('')}</select></div>`)}<div class="chips">${[['', 'Todos'], ['2', 'Críticos'], ['1', 'Atenção'], ['0', 'Em dia']].map(([k, n]) => `<button type="button" class="chip" data-a="vf" data-k="${k}" aria-pressed="${U.vf === k}">${n}</button>`).join('')}</div></div>
  ${grupos(L.slice(0, U.lim * 2)).map(([g, G]) => `<div class="vg"><h2>${esc(g)}</h2><span class="mut sm">${G.length} ${G.length > 1 ? 'veículos' : 'veículo'}</span></div><div class="vs">${G.map(v => { const P = posicoes(v), T = pneusDe(v.id), k = nivelV(v); return `<button type="button" class="vc" data-a="v" data-id="${esc(v.id)}"><span class="pal">${lado(v)}</span><span class="tx"><h3>${esc(v.frota || v.placa)}</h3><p>${esc([v.frota && (v.placa || 'Sem placa'), v.tipo].filter(Boolean).join(' · '))}</p><p class="n">${v.odo == null ? 'Sem hodômetro' : num(v.odo) + ' km'}</p><p>${esc(nomeCc(v.cc) || 'Sem centro de custo')}</p><span class="pe"><span class="pts" aria-label="${T.length} de ${P.length} pneus montados">${P.map(p => { const t = pneuEm(v.id, p.id); return `<i class="${t ? 'p' + (saude(t).n || 0) : ''}"></i>`; }).join('')}</span>${T.length ? tag(k) : '<span class="tag">Sem pneus</span>'}</span></span></button>`; }).join('')}</div>`).join('')}${L.length > U.lim * 2 ? `<p style="margin-top:16px">${btn('mais', '', `Mostrar mais (${L.length - U.lim * 2})`, 'ton')}</p>` : ''}${L.length ? '' : vazio('search_off', 'Nenhum veículo encontrado', 'Mude a busca ou os filtros.')}</div>`;
}
const vazio = (i, t, p, b = '') => `<div class="vaz">${ic(i)}<h2>${esc(t)}</h2><p>${esc(p)}</p><div class="row" style="justify-content:center">${b}</div></div>`;
function pnBtn(v, id) {
  const t = pneuEm(v.id, id), s = t && saude(t), u = t && ultima(t), r = t && [...(t.rd || [])].reverse().find(x => x.psi != null), alvo = U.mover && U.mover !== id;
  return `<button type="button" class="pn ${t ? (s.n ? 'k' + s.n : '') : 'vz'}${alvo ? ' alvo' : ''}" data-a="pos" data-pos="${id}" aria-pressed="${U.sel === id}" aria-label="${esc(`${posNome(id)}: ${t ? `pneu ${t.fogo}, ${u ? num(u.tread, 1) + ' mm' : 'sem medição'}, ${KN[s.n] || ''}` : 'vazio'}`)}">${t ? `<span>${esc(id)}</span><b>${u ? num(u.tread, 1) : '–'}</b>${id.startsWith('EST') ? '' : '<span>mm</span>'}${r && !id.startsWith('EST') ? `<span>${num(r.psi)} psi</span>` : ''}` : `${ic('add')}<span>${esc(id)}</span>`}</button>`;
}
const barra = t => { const u = ultima(t); if (!u) return '<span class="mut">–</span>'; const n = u.tread <= S.cfg.retirada ? 2 : u.tread <= S.cfg.atencao ? 1 : 0; return `<span class="sulco"><i><u class="k${n}" style="width:${Math.min(100, u.tread / (t.treadNew || 16) * 100)}%"></u></i>${num(u.tread, 1)} mm</span>`; };
function vVeiculo(id) {
  const v = S.V.get(id); if (!v) return `<div class="band">${vazio('no_crash', 'Veículo não encontrado', 'Ele pode ter sido excluído.', btn('ir', '', 'Ver veículos', '', { r: 'veiculos' }))}</div>`;
  const L = LAYOUTS[v.layout], P = posicoes(v), T = pneusDe(id), livres = P.filter(p => !pneuEm(id, p.id)), t = U.sel && pneuEm(id, U.sel), d = ultimaInsp(v), c = cpkFrota(T), s = t && saude(t), pv = t && previsao(t), m = kmMes(v);
  const f = (n, x) => `<div><span>${n}</span><b class="n">${esc(x || '–')}</b></div>`;
  const painel = U.mover ? `<section class="card"><h2>Rodízio</h2><p>Escolha a posição que vai receber o pneu ${esc(pneuEm(id, U.mover)?.fogo)}. Se houver outro pneu nela, os dois trocam de lugar.</p><div>${btn('cancMover', 'close', 'Cancelar rodízio', 'ton')}</div></section>`
    : t ? `<section class="card"><header class="row sp"><div><h2>Pneu ${esc(t.fogo)}</h2><p>${esc(posNome(U.sel))}</p></div>${tag(s.n)}</header>${s.por.length ? `<div class="al">${s.por.map(p => `<p class="sm">${esc(p.txt)}.</p>`).join('')}</div>` : ''}<div class="fic">${f('Marca e modelo', [t.marca, t.modelo].filter(Boolean).join(' '))}${f('Medida', t.medida)}${f('Vida', vidaNome(t.life))}${f('Km rodado', num(kmAtual(t)) + ' km')}${f('CPK', cpk(t) ? reais(cpk(t)) : '')}${f('Retirada prevista', pv ? pv.dias ? `${dbr(pv.data)} (${num(pv.km)} km)` : 'Agora' : '')}</div><div class="row">${btn('medir', 'straighten', 'Medir', '', { id: t.id })}${btn('mover', 'swap_horiz', 'Rodízio', 'ton')}${btn('retirar', 'output', 'Retirar', 'ton', { id: t.id })}${btn('t', '', 'Histórico', 'txt', { id: t.id })}</div></section>`
    : `<section class="card"><h2>Toque em um pneu</h2><p class="mut">Veja a ficha, registre medição, faça rodízio ou retire. Posições tracejadas estão vazias.</p>${livres.length ? `<div class="row">${btn('jogo', 'playlist_add', `Cadastrar ${livres.length} pneus de uma vez`, 'ton', { id })}</div>` : ''}</section>`;
  return `<div class="band hero"><div class="vh"><div><div class="row" style="margin-bottom:8px"><button type="button" class="ib" data-a="ir" data-r="veiculos" aria-label="Voltar para veículos">${ic('arrow_back')}</button><span class="mut">Veículos</span></div>
  <div class="row" style="gap:16px"><h1>${esc(v.frota || v.placa)}</h1>${v.frota && v.placa ? `<span class="placa">${esc(v.placa)}</span>` : ''}</div><p class="mut" style="margin:8px 0 18px">${esc([v.tipo, [v.marca, v.modelo].filter(Boolean).join(' '), v.ano, v.placa ? '' : 'Sem placa'].filter(Boolean).join(' · '))}</p><div class="row">${btn('insp', 'fact_check', 'Fazer inspeção', '', { id })}${btn('editV', 'edit', 'Editar', 'ton', { id })}<button type="button" class="ib" data-a="delV" data-id="${esc(id)}" aria-label="Excluir veículo">${ic('delete')}</button></div></div>${lado(v)}</div></div>
  <div class="band"><div class="det"><div class="chassi">${L.reb ? '' : '<div class="cabine"></div>'}${[...L.ax].map((a, i) => { const e = i + 1; return `<div class="eixo"><div>${(a === 'S' ? ['E'] : ['EE', 'EI']).map(x => pnBtn(v, e + x)).join('')}</div><span><small>Eixo ${e}</small></span><div>${(a === 'S' ? ['D'] : ['DI', 'DE']).map(x => pnBtn(v, e + x)).join('')}</div></div>`; }).join('')}${+v.estepes ? `<div class="ests"><span class="mut sm">Estepe</span>${P.filter(p => p.est).map(p => pnBtn(v, p.id)).join('')}</div>` : ''}</div>
  <div style="display:grid;gap:16px">${painel}${LAV.cartaoVeiculo(id)}${EQP.cartaoVeiculo(id)}${EST.cartaoVeiculo(id)}<section class="card"><h2>Ficha do veículo</h2><div class="fic">${f('Hodômetro', v.odo == null ? '' : num(v.odo) + ' km')}${f('Horímetro', v.hor == null ? '' : num(v.hor, v.hor % 1 ? 1 : 0) + ' h')}${f('Km por mês', m ? num(m) + ' km' : '')}${f('Centro de custo', nomeCc(v.cc))}${f('Unidade', v.unid)}${f('Eixos', L.nome)}${f('Pressão dianteira', v.psiD ? v.psiD + ' psi' : '')}${f('Pressão traseira', v.psiT ? v.psiT + ' psi' : '')}${f('Última inspeção', d ? dbr(d) : '')}${f('CPK médio dos pneus', c ? reais(c) : '')}</div>${v.ficha ? `<details class="tec"><summary>${ic('description')}Documento e dados técnicos</summary><div class="fic">${Object.entries(FICHA).filter(([k]) => v.ficha[k] != null).map(([k, [n]]) => f(n, typeof v.ficha[k] === 'number' ? num(v.ficha[k], v.ficha[k] % 1 ? 2 : 0) : v.ficha[k])).join('')}</div></details>` : ''}</section></div></div></div>`;
}

// --- pneus ---
function vPneus() {
  const q = chave(U.qt), B = [...S.T.values()].filter(passaT).filter(t => { const v = S.V.get(t.vid); return !q || [t.fogo, t.marca, t.modelo, t.medida, t.rfid, t.dot, v?.placa, v?.frota].some(x => chave(x).includes(q)); });
  const L = B.filter(t => t.status === U.st).sort((a, b) => (saude(b).n ?? -1) - (saude(a).n ?? -1) || a.fogo.localeCompare(b.fogo, 'pt-BR', { numeric: true }));
  return `<div class="band"><div class="topo"><div><h1>Pneus</h1></div><div class="row">${btn('importar', 'upload_file', 'Importar planilha', 'ton', { tipo: 'pneus' })}${btn('novoT', 'add', 'Novo pneu')}</div></div>
  <div class="row" style="margin-bottom:14px"><label class="busca">${ic('search')}<input id="q-t" type="search" placeholder="Nº de fogo, marca, medida, RFID ou placa" aria-label="Buscar pneu" value="${esc(U.qt)}"></label>${filtros()}</div>
  <div class="chips" style="margin-bottom:14px">${Object.entries(STATUS).map(([k, n]) => `<button type="button" class="chip" data-a="st" data-k="${k}" aria-pressed="${U.st === k}">${n} <span class="n">${B.filter(t => t.status === k).length}</span></button>`).join('')}</div>
  ${L.length ? `<div class="scroll"><table class="stack"><thead><tr><th>Nº de fogo</th><th>Marca e modelo</th><th>Medida</th><th>Vida</th><th>${U.st === 'montado' ? 'Onde está' : 'Unidade'}</th><th>Sulco</th><th class="r">Km rodado</th><th class="r">CPK</th><th>Situação</th></tr></thead><tbody>${L.slice(0, U.lim).map(t => { const v = S.V.get(t.vid); return `<tr data-a="t" data-id="${esc(t.id)}"><td><button type="button" class="lk" data-a="t" data-id="${esc(t.id)}">${esc(t.fogo)}</button></td><td>${esc([t.marca, t.modelo].filter(Boolean).join(' '))}</td><td>${esc(t.medida)}</td><td>${vidaNome(t.life)}</td><td>${esc(v ? `${v.frota || v.placa}, ${t.pos}` : t.unid)}</td><td>${barra(t)}</td><td class="r">${num(kmAtual(t))}</td><td class="r">${cpk(t) ? reais(cpk(t)) : '–'}</td><td>${t.status === 'sucata' ? `${esc(t.motivo)}<br><span class="mut sm">${t.desc?.foto ? 'Com foto' : t.desc?.just ? 'Sem foto, justificado' : 'Sem foto'}</span>` : tag(saude(t).n)}</td></tr>`; }).join('')}</tbody></table></div>${L.length > U.lim ? `<p style="margin-top:16px">${btn('mais', '', `Mostrar mais (${L.length - U.lim})`, 'ton')}</p>` : ''}` : vazio('tire_repair', 'Nenhum pneu aqui', 'Mude a busca ou a situação, ou cadastre um pneu.')}</div>`;
}

// --- previsão ---
function vPrevisao() {
  const M = [...S.T.values()].filter(t => t.status === 'montado' && passaT(t)), pr = previstos(M), rod = M.filter(t => !t.pos.startsWith('EST')).length, g = [30, 60, 90].map((n, i, a) => pr.L.filter(x => x.p.dias <= n && (!i || x.p.dias > a[i - 1])));
  const est = [...S.T.values()].filter(t => t.status === 'estoque' && passaT(t)).length, q90 = pr.L.filter(x => x.p.dias <= 90).length, Lx = pr.L.filter(x => x.p.dias <= 180);
  const nm = ['Até 30 dias', '31 a 60 dias', '61 a 90 dias'];
  return `<div class="band hero"><div class="topo"><div><h1>${q90 ? `${q90} pneus chegam ao limite em 90 dias` : 'Nenhuma retirada prevista em 90 dias'}</h1><p class="mut" style="margin-top:6px">Há ${est} em estoque. Previsão feita para ${pr.L.length} de ${rod} pneus; os demais precisam de mais medições ou do km mensal do veículo.</p></div>${filtros()}</div>
  <div class="kpis n" style="border:0;padding:0;margin:0!important">${g.map((l, i) => `<div class="kpi"><b>${l.length} ${l.length === 1 ? 'pneu' : 'pneus'}</b><span>${nm[i]}: ${brl(soma(l, x => x.c))}</span><span>${l.filter(x => x.rec).length} para recapar, ${l.filter(x => !x.rec).length} para comprar</span></div>`).join('')}</div></div>
  <div class="band"><div class="topo"><div><h2>Retiradas previstas em 6 meses</h2><p class="mut sm">Limite de ${num(S.cfg.retirada, 1)} mm. Recapagem a ${brl(S.cfg.precoRecap)} e pneu novo a ${brl(S.cfg.precoNovo)}, valores que você muda em Ajustes, na Borracharia.</p></div>${baixar && Lx.length ? btn('expPrev', 'download', 'Baixar lista', 'ton') : ''}</div>
  ${Lx.length ? `<div class="scroll"><table class="stack"><thead><tr><th>Data prevista</th><th>Pneu</th><th>Veículo</th><th>Posição</th><th>Sulco</th><th class="r">Km restante</th><th>O que fazer</th><th class="r">Custo estimado</th></tr></thead><tbody>${Lx.slice(0, U.lim).map(x => `<tr data-a="t" data-id="${esc(x.t.id)}"><td class="n">${x.p.dias ? dbr(x.p.data) : tag(2, 'Agora')}</td><td><button type="button" class="lk" data-a="t" data-id="${esc(x.t.id)}">${esc(x.t.fogo)}</button></td><td>${esc(nomeV(S.V.get(x.t.vid)))}</td><td>${esc(posNome(x.t.pos))}</td><td>${barra(x.t)}</td><td class="r">${num(x.p.km)}</td><td>${x.rec ? 'Recapar' : 'Comprar novo'}</td><td class="r">${brl(x.c)}</td></tr>`).join('')}</tbody></table></div>${Lx.length > U.lim ? `<p style="margin-top:16px">${btn('mais', '', `Mostrar mais (${Lx.length - U.lim})`, 'ton')}</p>` : ''}` : vazio('event_available', 'Nada previsto', 'Registre inspeções com hodômetro para o sistema calcular o ritmo de desgaste.')}</div>`;
}

// --- ajustes ---
const campos = {
  retirada: ['Sulco de retirada (mm)', 'Hora de recapar ou trocar'], atencao: ['Sulco de atenção (mm)', 'Começa a avisar'], legal: ['Mínimo legal (mm)', 'Resolução Contran 913/2022: 1,6 mm'], tolPsi: ['Tolerância de pressão (%)', 'Acima disso, atenção'], tolPsiCrit: ['Pressão crítica (%)', 'Acima disso, crítico'], difDuplo: ['Diferença no rodado duplo (mm)', 'Entre os dois pneus do par'], diasInsp: ['Intervalo de inspeção (dias)', ''], maxRecap: ['Máximo de recapagens', 'Depois disso, compra novo'], sulcoRecap: ['Sulco após recapagem (mm)', 'Sugestão ao receber'], precoNovo: ['Preço do pneu novo (R$)', 'Usado na previsão'], precoRecap: ['Preço da recapagem (R$)', 'Usado na previsão'] };
const vAjustes = () => `<div class="band"><div class="topo"><div><h1>Ajustes</h1></div></div><div class="gr"><form class="card c8" id="f-cfg" novalidate><header><h2>Limites e preços de referência</h2><p>Valem para todos os avisos, cores e previsões</p></header><div class="cp">${Object.entries(campos).map(([k, [n, h]]) => `<label class="f2">${n}<input id="c-${k}" inputmode="decimal" value="${num(S.cfg[k], S.cfg[k] % 1 ? 1 : 0)}"><small>${h}</small></label>`).join('')}</div><p class="err" id="cfg-err"></p><div class="row">${ACESSO.pode('borracharia', 'editar') ? '<button class="btn">Salvar ajustes</button>' : ''}</div></form>
  <div class="c4" style="display:grid;gap:16px;align-content:start"><section class="card"><header><h2>Planilhas</h2><p>Modelos prontos para preencher e cópia dos seus dados</p></header><div class="row">${btn('importar', 'upload_file', 'Importar', '', { tipo: 'veiculos' })}${baixar ? btn('exportar', 'download', 'Exportar tudo', 'ton') : ''}</div></section><section class="card"><header><h2>Frota de exemplo</h2><p>Dados inventados para explorar as telas. Nunca se misturam com os seus.</p></header><div>${S.modo === 'exemplo' ? btn('sairEx', 'logout', 'Sair do exemplo', 'ton') : btn('verEx', 'visibility', 'Ver exemplo', 'ton')}</div></section></div></div></div>`;

const ROTAS = { painel: ['Painel', 'space_dashboard'], operacional: ['Controle Operacional', 'fact_check'], veiculos: ['Veículos', 'local_shipping'], pneus: ['Pneus', 'tire_repair'], previsao: ['Previsão', 'event_upcoming'], lavagens: ['Lavagens', 'local_car_wash'], acidentes: ['Acidentes de trânsito', 'car_crash'], equipamentos: ['Controle de equipamentos de medição', 'handyman'], escala: ['Escala DSR Manut. / Lavador', 'calendar_month'], estoque: ['Estoque', 'inventory_2'], oper: ['Operacional', 'groups'], diaria: ['Escala diária operacional', 'today'], dia: ['Painel do dia', 'dashboard'], freq: ['Frequência', 'how_to_reg'], venc: ['Vencimentos', 'notifications_active'], ajustes: ['Ajustes', 'tune'], acessos: ['Acessos', 'manage_accounts'] };
// menu principal: as telas de pneus ficam reunidas em Borracharia, com navegação própria no topo
const OPER = ['dia', 'diaria', 'freq'], BORR = ['painel', 'veiculos', 'pneus', 'previsao', 'ajustes'], MENU = Object.fromEntries([['painel', ['Borracharia', 'tire_repair']], ...Object.entries(ROTAS).filter(([k]) => !BORR.includes(k) && !OPER.includes(k))].sort((a, b) => a[1][0].localeCompare(b[1][0], 'pt-BR'))); // em ordem alfabética; Manutenção vem depois, no fim
const menuB = (at, aba, so) => `<div class="abas" role="group" aria-label="Borracharia">${Object.entries(ABAS).filter(([k]) => !so || k === 'geral').map(([k, [n, i]]) => `<button type="button" data-a="aba" data-k="${k}" aria-pressed="${aba === k}">${ic(i)}${n}</button>`).join('')}${BORR.slice(1).map(k => `<a href="#${k}"${k === at ? ' aria-current="page"' : ''}>${ROTAS[k][0]}</a>`).join('')}</div>`;
// no computador, um menu só (no painel ele fica junto dos filtros); no celular, os links ficam no topo
const subNav = (at, junto) => BORR.includes(at) ? `<nav class="sub cel" aria-label="Borracharia"><div>${BORR.map(k => `<a href="#${k}"${k === at ? ' aria-current="page"' : ''}>${ROTAS[k][0]}</a>`).join('')}</div></nav>${junto ? '' : `<nav class="sub pc" aria-label="Borracharia">${menuB(at, at === 'painel' && 'geral', !S.T.size)}</nav>`}` : '';
// a primeira tela que a pessoa pode abrir
const primeira = () => ['painel', ...Object.keys(MENU), ...OPER].find(ACESSO.rota) || 'nada', noMenu = k => ACESSO.rota(k) || (k === 'oper' && OPER.some(ACESSO.rota));
const ir = r => { if (location.hash.slice(1) !== r) location.hash = r; else mudar(); };
function mudar() { const calmo = matchMedia('(prefers-reduced-motion:reduce)').matches, r = location.hash.slice(1); if (r === 'conta' && ACESSO.eu) { history.replaceState(null, '', '#' + U.rota); if (S.modo === 'carregando') U.conta = 1; else return abrir('acConta'); } U.rota = r !== 'conta' && (ROTAS[r] || r.startsWith('v-')) && ACESSO.rota(r) ? r : primeira(); U.sel = U.mover = null; U.lim = 60; const f = () => { cancelAnimationFrame(rq); pinta(); scrollTo(0, 0); }; if (document.startViewTransition && !calmo && S.modo !== 'carregando') document.startViewTransition(f).finished.catch(() => {}); else f(); }
let rq;
// Tela do inspetor: escolher o veículo e lançar a inspeção, nada mais.
function pintaCampo() {
  if (S.modo === 'carregando') return;
  const manut = (ACESSO.rota('manutencao') ? '<a class="btn yel" href="manutencao/">' + ic('build') + 'Manutenção</a>' : '') + (ACESSO.rota('oper') || !OPER.some(ACESSO.rota) ? '' : btn('ir', 'today', ROTAS[OPER.find(ACESSO.rota)][0], 'yel', { r: OPER.find(ACESSO.rota) })) + (ACESSO.eu ? btn('acConta', 'account_circle', 'Minha conta', 'ton') : '');
  const f = document.activeElement?.id === 'q-v' && $('q-v').selectionStart, q = chave(U.qv), V = veics().filter(v => !q || [v.placa, v.frota, v.tipo].some(x => chave(x).includes(q))), hj = v => (ultimaInsp(v) || (v.log || []).at(-1)?.d) === hoje(), feitos = veics().filter(hj).length;
  main.innerHTML = `<div class="band hero"><div class="row" style="margin-bottom:14px">${btn('ir', 'car_crash', 'Acidentes de trânsito', 'yel', { r: 'acidentes' })}${btn('ir', 'handyman', 'Controle de equipamentos de medição', 'yel', { r: 'equipamentos' })}${btn('ir', 'fact_check', 'Controle Operacional', 'yel', { r: 'operacional' })}${btn('ir', 'calendar_month', 'Escala DSR Manut. / Lavador', 'yel', { r: 'escala' })}${btn('ir', 'inventory_2', 'Estoque', 'yel', { r: 'estoque' })}${btn('ir', 'notifications_active', 'Vencimentos', 'yel', { r: 'venc' })}${btn('ir', 'local_car_wash', `Lavagens${LAV.nAbertas() ? ` (${LAV.nAbertas()} em andamento)` : ''}`, 'yel', { r: 'lavagens' })}${btn('ir', 'groups', 'Operacional', 'yel', { r: 'oper' })}${manut}</div><h1>Inspeção de pneus</h1><p class="mut" style="margin:6px 0 16px">${feitos} de ${S.V.size} veículos com lançamento hoje</p><label class="busca" style="display:block">${ic('search')}<input id="q-v" type="search" placeholder="Prefixo ou placa" aria-label="Buscar veículo" value="${esc(U.qv)}"></label></div><div class="band"><div class="vs">${V.map(v => { const n = pneusDe(v.id).length, d = ultimaInsp(v); return `<button type="button" class="vc" data-a="campo" data-id="${esc(v.id)}"><span class="pal">${lado(v)}</span><span class="tx"><h3>${esc(v.frota || v.placa)}</h3><p>${esc([v.placa || 'Sem placa', v.tipo].join(' · '))}</p><span class="pe">${hj(v) ? tag(0, 'Lançado hoje') : `<span class="tag">${n ? d ? 'Última em ' + dbr(d).slice(0, 5) : 'Nunca inspecionado' : 'Só hodômetro'}</span>`}</span></span></button>`; }).join('')}</div>${V.length ? '' : vazio('search_off', 'Nenhum veículo encontrado', 'Confira o prefixo.')}</div>`;
  $('aviso').innerHTML = S.lento ? '<div class="band"><div><p>Sem conexão com o banco. Aguarde o sinal voltar antes de lançar.</p></div></div>' : '';
  if (f !== false && $('q-v')) { $('q-v').focus({ preventScroll: true }); try { $('q-v').setSelectionRange(f, f); } catch {} }
}
const render = () => { cancelAnimationFrame(rq); rq = requestAnimationFrame(pinta); };
function pinta() {
  if (S.campo && !['lavagens', 'acidentes', 'equipamentos', 'escala', 'estoque', 'operacional', 'oper', 'venc', ...OPER].includes(U.rota)) return pintaCampo();
  const at = U.rota.startsWith('v-') ? 'veiculos' : OPER.includes(U.rota) ? 'oper' : U.rota;
  const nx = $('nav').scrollLeft, nr = $('nav').dataset.r;
  $('nav').innerHTML = `<div class="marca"><picture><source srcset="marca/santiago-branco.svg" media="(prefers-color-scheme:dark)"><img src="marca/santiago-verde.svg" alt="Santiago logística e serviços"></picture></div>${ACESSO.deixa('add') ? `<button type="button" class="fab" data-a="add" aria-label="Adicionar">${ic('add')}</button>` : ''}` + Object.entries(MENU).filter(([k]) => noMenu(k)).map(([k, [n, i]]) => `<a href="#${ACESSO.rota(k) ? k : OPER.find(ACESSO.rota)}"${k === (BORR.includes(at) ? 'painel' : at) ? ' aria-current="page"' : ''}>${ic(i)}<span>${k === 'operacional' ? '<i class="lg">Controle Operacional</i><i class="ct">Coleta</i>' : k === 'acidentes' ? 'Acidentes<i class="lg"> de trânsito</i>' : k === 'equipamentos' ? '<i class="lg">Controle de equipamentos de medição</i><i class="ct">Medição</i>' : k === 'venc' ? `Vencimentos${VEN.n() ? ` <b class="nvc">${VEN.n()}</b>` : ''}` : k === 'escala' ? 'Escala<i class="lg"> DSR <b>Manut. / Lavador</b></i>' : n}</span></a>`).join('') + (self.BANCO && !self.BANCO.semFrota && ACESSO.rota('manutencao') ? `<a href="manutencao/">${ic('build')}<span>Manutenção</span></a>` : '') + (ACESSO.eu ? `<a href="#conta">${ic('account_circle')}<span>Minha conta</span></a>` : '');
  $('nav').scrollLeft = nx; if (nr !== at) { $('nav').dataset.r = at; const a = $('nav').querySelector('[aria-current]'); if (a) $('nav').scrollLeft = a.offsetLeft - (innerWidth - a.offsetWidth) / 2; }
  $('aviso').innerHTML = S.modo === 'exemplo' ? `<div class="band"><div><p><b>Frota de exemplo.</b> Os dados são inventados e nada é gravado.</p><div class="row">${btn('importar', 'upload_file', 'Importar minha frota', '', { tipo: 'veiculos' })}${btn('novoV', '', 'Cadastrar um veículo', 'txt')}</div></div></div>`
    : S.modo === 'real' && !db ? '<div class="band"><div><p><b>Sem banco de dados nesta visualização.</b> O que você cadastrar some ao fechar a página.</p></div></div>' : S.lento ? '<div class="band"><div><p>O banco de dados não respondeu. As informações podem estar desatualizadas.</p></div></div>' : '';
  if (S.modo === 'carregando') return;
  const f = document.activeElement, foco = main.contains(f) && f.id && [f.id, f.selectionStart, f.selectionEnd];
  if (U.rota === 'ajustes' && foco && f.closest('#f-cfg')) return; // não apaga o que está sendo digitado
  LIN.clear(); ro.disconnect();
  const zero = !S.V.size && !S.T.size && !['ajustes', 'acidentes', 'equipamentos', 'escala', 'estoque', 'operacional', 'oper', 'venc', ...OPER, 'acessos', 'nada'].includes(U.rota);
  main.innerHTML = subNav(at, at === 'painel' && !zero) + (zero ? inicio() : U.rota.startsWith('v-') ? vVeiculo(U.rota.slice(2)) : { painel: vPainel, veiculos: vVeiculos, pneus: vPneus, previsao: vPrevisao, lavagens: LAV.tela, acidentes: ACI.tela, equipamentos: EQP.tela, escala: ESC.tela, estoque: EST.tela, operacional: OPE.tela, oper: ESO.tela, diaria: DIA.tela, dia: PDI.tela, freq: PDI.telaF, venc: VEN.tela, acessos: ACS.tela, nada: () => `<div class="band">${vazio('lock', 'Nenhum módulo liberado', 'Seu acesso não inclui os módulos desta página. Fale com o gestor.', (ACESSO.rota('manutencao') ? `<a class="btn" href="manutencao/">${ic('build')}Manutenção</a>` : '') + btn('acConta', 'account_circle', 'Minha conta', 'ton'))}</div>`, ajustes: vAjustes }[U.rota]());
  main.querySelectorAll('.stack td').forEach(td => td.dataset.l = td.closest('table').rows[0].cells[td.cellIndex].textContent);
  const abs = main.querySelector('.abas'), aba = abs?.querySelector('[aria-pressed=true],[aria-current]'); if (aba) abs.scrollLeft = aba.offsetLeft - abs.offsetLeft - (abs.clientWidth - aba.offsetWidth) / 2;
  const sb = main.querySelector('.sub:not(.cel):not(.pc)>div'), sa = sb?.querySelector('[aria-current]'); if (sa) sb.scrollLeft = sa.offsetLeft - sb.offsetLeft - (sb.clientWidth - sa.offsetWidth) / 2;
  main.querySelectorAll('.lin').forEach(s => ro.observe(s)); (U.rota === 'oper' ? ESO : U.rota === 'diaria' ? DIA : OPER.includes(U.rota) ? PDI : ESC).pronto();
  if (foco && $(foco[0])) { $(foco[0]).focus({ preventScroll: true }); try { $(foco[0]).setSelectionRange(foco[1], foco[2]); } catch {} }
  $('tip').hidden = true;
}
const inicio = () => `<div class="band hero"><div class="vaz" style="color:inherit"><h1>Comece pela sua frota</h1><p>Traga os veículos de uma planilha ou cadastre um por um. Depois monte os pneus em cada posição.</p><div class="row" style="justify-content:center;margin-top:8px">${btn('importar', 'upload_file', 'Importar planilha', 'yel', { tipo: 'veiculos' })}${btn('novoV', 'add', 'Cadastrar veículo', 'ton')}</div><div class="mapa" style="grid-template-columns:repeat(4,76px)">${['toco', 'truck', 'bitruck', 'semi3'].map(l => `<span>${camSvg({ id: '-', layout: l })}</span>`).join('')}</div>${btn('verEx', '', 'Ver com dados de exemplo', 'ton')}</div></div>`;

// --- diálogos ---
const inp = (id, n, v, o = {}) => `<label class="${o.c || 'f3'}">${esc(n)}${o.op ? `<select id="${id}">${o.op.map(([k, t]) => `<option value="${esc(k)}"${String(k) === String(v ?? '') ? ' selected' : ''}>${esc(t)}</option>`).join('')}</select>` : `<input id="${id}" value="${esc(v ?? '')}" type="${o.t || 'text'}"${o.num ? ' inputmode="decimal"' : ''}${o.list ? ` list="${id}-l"` : ''}${o.max ? ` max="${o.max}"` : ''} autocomplete="off">${o.list ? `<datalist id="${id}-l">${o.list.map(x => `<option value="${esc(x)}">`).join('')}</datalist>` : ''}`}${o.h ? `<small>${esc(o.h)}</small>` : ''}</label>`;
const val = id => $(id)?.value.trim() ?? '';
class Erro extends Error {}
function lerCampo(id, nome, { mil, min = 0, max = 1e9, req } = {}) { const x = lerNum(val(id), mil); if (x == null) { if (req) throw new Erro(`Preencha: ${nome}.`); return null; } if (isNaN(x) || x < min || x > max) throw new Erro(`${nome}: confira o número digitado.`); return x; }
const nf = (x, c = 1) => x == null ? '' : num(x, x % 1 ? c : 0);
function lerDataF(id) { const d = val(id) || hoje(); if (d > hoje()) throw new Erro('A data não pode ser no futuro.'); return d; }

function abrir(tipo, args = {}, vals) {
  const F = FORMS[tipo](args); if (!F) return; form = { tipo, args };
  const sn = $('snack'), nele = sn.parentNode === dlg; if (nele) document.body.append(sn); // o aviso não pode sumir junto com a janela anterior
  dlg.className = F.xl ? 'xl' : '';
  dlg.innerHTML = `<form novalidate id="fdlg"><div class="dh"><h2>${esc(F.tit)}</h2><button type="button" class="ib" data-a="fechar" aria-label="Fechar">${ic('close')}</button></div><div class="db">${F.corpo}<p class="err" id="ferr" role="alert"></p></div>${F.ok ? `<div class="df">${F.extra || ''}${F.semCanc ? '' : '<button type="button" class="btn txt" data-a="fechar">Cancelar</button>'}<button class="btn ${F.per ? 'per' : ''}" id="fok">${esc(F.ok)}</button></div>` : ''}</form>`;
  if (vals) for (const [k, v] of Object.entries(vals)) if ($(k)) $(k).value = v;
  $('fdlg').onsubmit = async e => { e.preventDefault(); if (!F.envia) return; $('ferr').textContent = ''; try { const b = $('fok'); if (S.campo) { b.disabled = true; b.textContent = 'Salvando…'; } await F.envia(); } catch (x) { if (!(x instanceof Erro)) console.error(x); if ($('ferr')) { $('ferr').textContent = x instanceof Erro ? x.message : 'Algo deu errado ao salvar.'; $('ferr').scrollIntoView({ block: 'nearest' }); if (S.campo) { $('fok').disabled = false; $('fok').textContent = F.ok; } } } };
  if (!dlg.open) dlg.showModal();
  if (nele) dlg.append(sn);
  if (F.ok && !sn.querySelector('button')) sn.hidden = true; // não cobre o botão de salvar
  F.pronto?.();
}
function fechar() { form = null; IMP = null; if ($('snack').parentNode === dlg) document.body.append($('snack')); dlg.close(); dlg.innerHTML = ''; }
dlg.addEventListener('cancel', e => { e.preventDefault(); if (!IMP?.gravando) fechar(); });
const conclui = async (mud, msg, segura = S.campo) => {
  // no campo o sinal falha: a ficha só fecha depois de gravada, para não perder o que foi digitado
  if (segura && !await salvar(mud, msg)) throw new Erro('Não foi salvo. Confira o sinal e toque em salvar de novo; o que você digitou continua aqui.');
  fechar(); if (!segura) await salvar(mud, msg);
};

// --- prova do descarte: foto do pneu ou, na falta dela, justificativa com nome ---
let FOTO = {};
const fotosMem = new Map(); // exemplo e visualização sem banco: a foto vale só nesta visita
const provaHtml = just => `<section class="prova f6" id="prova"><h3>Foto do pneu</h3><p class="mut sm">${just ? 'Obrigatória para descartar.' : 'Mostre o desgaste ou o dano.'}</p><div id="pv-foto"></div>${just ? `<div id="pv-just" class="cp" hidden><label class="f6">Por que não há foto<textarea id="x-just" rows="3" maxlength="500"></textarea></label><label class="f6">Nome de quem está lançando<input id="x-nome" maxlength="80" autocomplete="off"></label></div>` : ''}<p id="pv-troca"></p></section>`;
function provaPinta() {
  if (!$('pv-foto')) return;
  const campo = (id, icone, txt, cap) => `<label class="btn ton${cap ? ' cam' : ''}">${ic(icone)}${txt}<input type="file" id="${id}" accept="image/*"${cap ? ' capture="environment"' : ''}></label>`;
  $('pv-foto').hidden = !!FOTO.sem;
  $('pv-foto').innerHTML = FOTO.lendo ? '<p class="mut">Preparando a foto…</p>' : FOTO.img ? `<img src="${FOTO.img}" alt="Foto escolhida para o descarte"><div class="row">${btn('fotoTira', 'delete', 'Trocar foto', 'txt')}</div>` : `<div class="row">${campo('pv-cam', 'photo_camera', 'Tirar foto', 1)}${campo('pv-arq', 'add_photo_alternate', 'Escolher foto')}</div>`;
  if ($('pv-just')) { $('pv-just').hidden = !FOTO.sem; $('pv-troca').innerHTML = FOTO.img || FOTO.lendo ? '' : btn('fotoSem', '', FOTO.sem ? 'Voltar e colocar a foto' : 'Não tenho foto', 'txt'); }
}
const provaInicia = () => { FOTO = {}; provaPinta(); };
// reduz a foto do celular (vários MB) para cerca de 200 KB
async function reduzFoto(arq, niveis = [[1280, .75], [1280, .55], [960, .5], [640, .45]], teto = 400000) {
  const url = URL.createObjectURL(arq);
  try {
    const im = new Image(); im.src = url; await im.decode();
    for (const [lado, q] of niveis) {
      const k = Math.min(1, lado / Math.max(im.naturalWidth, im.naturalHeight)), c = document.createElement('canvas'); c.width = Math.max(1, Math.round(im.naturalWidth * k)); c.height = Math.max(1, Math.round(im.naturalHeight * k));
      const x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); x.drawImage(im, 0, 0, c.width, c.height);
      const s = c.toDataURL('image/jpeg', q); if (s.length <= teto) return s;
    }
    throw 0;
  } finally { URL.revokeObjectURL(url); }
}
async function fotoEscolhida(arq) {
  if (!arq) return; const F = FOTO = { lendo: 1 }; provaPinta(); $('ferr').textContent = '';
  try { const img = await reduzFoto(arq); if (FOTO === F) FOTO = { img, id: uid('f') }; }
  catch { if (FOTO === F) { FOTO = {}; $('ferr').textContent = 'Não foi possível abrir essa imagem. Tire a foto de novo ou escolha um arquivo JPG ou PNG.'; } }
  provaPinta();
}
// confere e grava a prova; devolve o que fica registrado no pneu
async function provaGrava(pneu) {
  if (FOTO.lendo) throw new Erro('Espere a foto terminar de carregar.');
  if (FOTO.sem) {
    const just = val('x-just'), nome = val('x-nome');
    if (just.length < 10) throw new Erro('Explique por que não há foto, com pelo menos 10 letras.');
    if ((nome.match(/\p{L}/gu) || []).length < 3) throw new Erro('Informe o nome de quem está lançando.');
    return { just, nome, d: hoje() };
  }
  if (!FOTO.img) throw new Erro($('pv-just') ? 'Coloque a foto do pneu. Se não tiver, toque em "Não tenho foto" e justifique.' : 'Coloque a foto do pneu.');
  if (S.modo === 'real' && db) {
    if (!db.guardarFoto) throw new Erro('Este endereço não guarda fotos. Use a justificativa.');
    try { await db.guardarFoto(FOTO.id, pneu, FOTO.img); } catch (e) { throw new Erro(`A foto não foi enviada. ${erroTxt(e)} Ela continua aqui: toque para salvar de novo.`); }
  } else fotosMem.set(FOTO.id, FOTO.img);
  return { foto: FOTO.id, d: hoje() };
}
// trava o botão durante o envio, para não descartar duas vezes
async function ocupado(f) { const b = $('fok'), t = b.textContent; b.disabled = true; b.textContent = 'Salvando…'; try { return await f(); } finally { if (b.isConnected) { b.disabled = false; b.textContent = t; } } }
async function mostraFoto(id) {
  const el = $('ft-foto'); if (!el) return;
  try { const s = fotosMem.get(id) || await db.verFoto(id); if (!/^data:image\/jpeg;base64,[A-Za-z0-9+/=]+$/.test(s || '')) throw 0; fotosMem.set(id, s); if (el.isConnected) el.innerHTML = `<img src="${s}" alt="Foto do pneu descartado">`; }
  catch { if (el.isConnected) el.innerHTML = '<p class="mut">Não foi possível carregar a foto. Feche e abra a ficha para tentar de novo.</p>'; }
}
const cV = v => ({ c: 'V', id: v.id, d: v }), cT = t => ({ c: 'T', id: t.id, d: t });
const listaM = k => unicos([...S.T.values()], k);
const pneuCampos = t => inp('p-marca', 'Marca', t.marca, { list: listaM('marca').length ? listaM('marca') : ['Bridgestone', 'Continental', 'Dunlop', 'Firestone', 'Goodyear', 'Michelin', 'Pirelli'] }) + inp('p-modelo', 'Modelo', t.modelo, { list: listaM('modelo') }) + inp('p-medida', 'Medida', t.medida, { list: [...new Set([...listaM('medida'), '275/80R22.5', '295/80R22.5', '11.00R22', '215/75R17.5'])] });
function odoCampo(v, id = 'x-odo') { return v ? inp(id, 'Hodômetro agora (km)', nf(v.odo), { num: 1, h: 'Soma o km rodado aos pneus' }) : ''; }
function lerOdo(v, id = 'x-odo') { const o = lerCampo(id, 'Hodômetro', { mil: 1 }); if (o != null && v.odo != null && o < v.odo) throw new Erro(`O hodômetro não pode ser menor que ${num(v.odo)} km.`); return o; }
function comOdo(v, odo, d) { const n = clone(v); if (odo != null) logOdo(n, odo, d); return n; }

const cDesc = () => inp('x-cd', 'Custo do descarte (R$)', '', { c: 'f6', num: 1, h: 'Transporte e destinação, se houver' });
const FORMS = {
  lista: ({ k }) => { const L = listaDe(k), [tit, , col] = LISTAS[k]; return { tit: `${tit}: ${num(L.length)}`, xl: 1, corpo: L.length ? tabela(['Pneu', 'Marca e modelo', 'Onde está', 'Sulco', col], L.slice(0, 200).map(([t, x]) => [lk(t), esc([t.marca, t.modelo].filter(Boolean).join(' ')), esc(onde(t)), barra(t), esc(x)])) + (L.length > 200 ? '<p class="mut sm">Mostrando 200. Use os filtros do painel para reduzir a lista.</p>' : '') : '<p class="mut">Nenhum pneu nesta situação.</p>', pronto: () => dlg.querySelectorAll('.stack td').forEach(td => td.dataset.l = td.closest('table').rows[0].cells[td.cellIndex].textContent) }; },
  add: () => ({ tit: 'O que você quer registrar?', corpo: `<div class="ops">${[['novoV', 'local_shipping', 'Novo veículo', 'Um por vez, com placa e eixos'], ['novoT', 'tire_repair', 'Novo pneu', 'Entra no estoque ou já montado'], ['importar', 'upload_file', 'Importar planilha', 'Veículos, pneus ou medições'], ['inspSel', 'fact_check', 'Inspeção', 'Sulco e pressão de um veículo'], ['adNovo', 'car_crash', 'Acidente de trânsito', 'Sem vítima: boletim, CNH, CRLV e fotos'], ['lvNova', 'local_car_wash', 'Nova lavagem', 'Fotos antes e depois, KM e horímetro'], ['eqNovo', 'handyman', 'Equipamento de medição', 'Manômetro, torquímetro, compressor ou cronotacógrafo'], ['esNovo', 'person_add', 'Colaborador na escala', 'Matrícula, função, horário e DSR'], ['ekEnt', 'input', 'Entrada no estoque', 'Nota fiscal, fornecedor e custo'], ['ekSai', 'output', 'Saída do estoque', 'Setor ou veículo, responsável e OS'], ['ekItem', 'inventory_2', 'Produto do estoque', 'O código pode ser automático']].filter(([k]) => ACESSO.deixa(k)).filter(([k]) => !db?.uso || !['novoV', 'novoT', 'importar', 'inspSel'].includes(k)).map(([a, i, n, d]) => `<button type="button" data-a="${a}">${ic(i)}<b>${n}</b><span>${d}</span></button>`).join('')}</div>` }),
  veiculo: ({ id }) => {
    const v = id ? S.V.get(id) : { layout: 'toco', estepes: 1 }, trava = id && pneusDe(id).length;
    return { tit: id ? 'Editar veículo' : 'Novo veículo', ok: id ? 'Salvar' : 'Cadastrar veículo', corpo: `<div class="cp">${inp('v-placa', 'Placa', v.placa, { c: 'f2', h: 'ABC1234 ou ABC1D23' })}${inp('v-frota', 'Nº de frota', v.frota, { c: 'f2' })}${inp('v-ano', 'Ano', v.ano, { c: 'f2', h: 'Como 2026 ou 2026/2027' })}${inp('v-tipo', 'Tipo', v.tipo, { c: 'f6', list: [...new Set([...TIPOS, ...unicos([...S.V.values()], 'tipo')])] })}${inp('v-marca', 'Marca', v.marca, { list: ['Ford', 'Iveco', 'Mercedes-Benz', 'Scania', 'Volkswagen', 'Volvo'] })}${inp('v-modelo', 'Modelo', v.modelo)}${trava ? `<label class="f3">Eixos<input id="v-layx" disabled value="${esc(LAYOUTS[v.layout].nome)}"><small>Retire os pneus para mudar</small></label>` : inp('v-layout', 'Eixos', v.layout, { op: Object.entries(LAYOUTS).map(([k, l]) => [k, l.nome]) })}${inp('v-est', 'Estepes', v.estepes || 0, { op: [[0, 'Nenhum'], [1, '1'], [2, '2']] })}${inp('v-odo', 'Hodômetro (km)', nf(v.odo), { num: 1 })}${inp('v-km', 'Km por mês', nf(v.kmMes), { num: 1, h: 'Usado até haver leituras suficientes' })}${inp('v-psiD', 'Pressão dianteira (psi)', v.psiD, { num: 1 })}${inp('v-psiT', 'Pressão traseira (psi)', v.psiT, { num: 1 })}${inp('v-cc', 'Centro de custo', v.cc, { c: 'f6', op: opCc(v.cc), h: 'Os custos do veículo vão para este centro' })}${inp('v-unid', 'Unidade', v.unid, { c: 'f6', list: unicos([...S.V.values()], 'unid'), h: 'Base, filial ou garagem' })}</div>`,
      envia() {
        const placa = limparPlaca(val('v-placa')), frota = val('v-frota'); if (!placa && !frota) throw new Erro('Informe a placa ou o nº de frota.'); if (placa && !placaOk(placa)) throw new Erro('Placa inválida. Use ABC1234 ou ABC1D23.');
        for (const x of S.V.values()) if (x.id !== id) { if (placa && x.placa === placa) throw new Erro(`A placa ${placa} já está cadastrada.`); if (frota && chave(x.frota) === chave(frota)) throw new Erro(`O nº de frota ${frota} já está em uso.`); }
        const anoF = () => { const x = val('v-ano'), a = lerAno(x); if (x && !a) throw new Erro('Ano: use 2026 ou 2026/2027.'); return a; };
        const n = id ? clone(v) : { id: uid('v'), log: [] }, est = +val('v-est'); if (id && pneusDe(id).some(t => t.pos.startsWith('EST') && +t.pos.slice(3) > est)) throw new Erro('Retire o estepe montado antes de diminuir a quantidade.');
        Object.assign(n, { placa, frota, tipo: val('v-tipo') || 'Outro', marca: val('v-marca'), modelo: val('v-modelo'), ano: anoF(), layout: trava ? v.layout : val('v-layout'), estepes: est, kmMes: lerCampo('v-km', 'Km por mês', { mil: 1, max: 40000 }), psiD: lerCampo('v-psiD', 'Pressão dianteira', { min: 10, max: 180 }), psiT: lerCampo('v-psiT', 'Pressão traseira', { min: 10, max: 180 }), unid: val('v-unid'), cc: val('v-cc') });
        const o = lerOdo(v, 'v-odo'); if (o != null && o !== v.odo) logOdo(n, o, hoje());
        const novo = !id; return conclui([cV(n)], novo ? 'Veículo cadastrado.' : 'Veículo atualizado.').then(() => novo && ir('v-' + n.id));
      } };
  },
  odos: ({ id }) => { const V = id ? [S.V.get(id)] : veics().filter(passaV); return { tit: 'Hodômetros de hoje', ok: 'Salvar hodômetros', corpo: `<p class="mut">Preencha só os que você tem. O km rodado é somado aos pneus de cada veículo.</p><div class="odl">${V.map(v => `<label><span><b>${esc(v.frota || v.placa)}</b> <span class="mut sm">${esc([v.frota && v.placa, v.odo == null ? 'sem registro' : 'último ' + num(v.odo)].filter(Boolean).join(' · '))}</span></span><input id="h-${esc(v.id)}" inputmode="decimal" autocomplete="off" placeholder="km"></label>`).join('')}</div>`, envia() { const o = []; for (const v of V) { const x = lerCampo('h-' + v.id, `Veículo ${v.frota || v.placa}`, { mil: 1 }); if (x == null) continue; if (v.odo != null && x < v.odo) throw new Erro(`${v.frota || v.placa}: o hodômetro não pode ser menor que ${num(v.odo)} km.`); o.push(cV(comOdo(v, x, hoje())), ...pneusDe(v.id).filter(t => t.odo == null).map(t => cT({ ...clone(t), odo: x }))); } if (!o.length) throw new Erro('Preencha ao menos um hodômetro.'); return conclui(o, 'Hodômetros salvos.'); } }; },
  centros: () => { const V = veics().filter(passaV).filter(v => !U.cc || (v.cc || '-') === U.cc); if (!centrosV().length) { aviso('Cadastre os centros de custo em Estoque, Cadastros.'); return null; } return { tit: 'Centro de custo dos veículos', ok: 'Salvar centros', corpo: `<p class="mut">Combustível, peças, serviços e mão de obra lançados no veículo vão para o centro dele. Ao trocar, o que já foi gasto continua no centro anterior.</p><div class="cp">${inp('cc-t', 'Colocar todos em', '', { c: 'f6', op: opCc('', 'Escolher um por um') })}</div><div class="odl occ">${V.map(v => `<label><span><b>${esc(v.frota || v.placa)}</b> <span class="mut sm">${esc([v.frota && v.placa, v.modelo].filter(Boolean).join(' · '))}</span></span><select id="cc-${esc(v.id)}">${opCc(v.cc).map(([k, n]) => `<option value="${esc(k)}"${k === (v.cc || '') ? ' selected' : ''}>${esc(n)}</option>`).join('')}</select></label>`).join('')}</div>`,
    pronto: () => { $('cc-t').onchange = e => { if (e.target.value) V.forEach(v => { $('cc-' + v.id).value = e.target.value; }); }; },
    envia() { const M = V.filter(v => val('cc-' + v.id) !== (v.cc || '')); if (!M.length) throw new Erro('Nenhum centro foi mudado.'); return conclui(M.map(v => cV({ ...clone(S.V.get(v.id) || v), cc: val('cc-' + v.id) })), `${M.length} ${M.length > 1 ? 'veículos atualizados' : 'veículo atualizado'}.`); } }; },
  lote: () => { const V = veics(), G = grupos(V), T = unicos(V, 'tipo'); return { tit: 'Editar veículos em grupo', ok: 'Aplicar ao grupo', corpo: `<p class="mut">Só os campos preenchidos são alterados.</p><div class="cp">${inp('l-g', 'Quais veículos', '', { c: 'f6', op: [['*', `Todos (${V.length})`], ...G.map(([g, x], i) => ['g' + i, `${g} (${x.length})`]), ...T.map((t, i) => ['t' + i, `Tipo ${t} (${V.filter(v => v.tipo === t).length})`])] })}${inp('l-psiD', 'Pressão dianteira (psi)', '', { num: 1 })}${inp('l-psiT', 'Pressão traseira (psi)', '', { num: 1 })}${inp('l-tipo', 'Tipo', '', { list: [...new Set([...TIPOS, ...T])] })}${inp('l-unid', 'Unidade', '', { list: unicos(V, 'unid') })}${inp('l-est', 'Estepes', '', { op: [['', 'Não mudar'], [0, 'Nenhum'], [1, '1'], [2, '2']] })}${inp('l-km', 'Km por mês', '', { num: 1 })}</div>`,
    envia() { const g = val('l-g'), L = g === '*' ? V : g[0] === 'g' ? G[+g.slice(1)][1] : V.filter(v => v.tipo === T[+g.slice(1)]), d = { psiD: lerCampo('l-psiD', 'Pressão dianteira', { min: 10, max: 180 }), psiT: lerCampo('l-psiT', 'Pressão traseira', { min: 10, max: 180 }), kmMes: lerCampo('l-km', 'Km por mês', { mil: 1, max: 40000 }), tipo: val('l-tipo') || null, unid: val('l-unid') || null, estepes: val('l-est') === '' ? null : +val('l-est') }, M = Object.entries(d).filter(([, x]) => x != null); if (!M.length) throw new Erro('Preencha ao menos um campo.'); if (d.estepes != null) for (const v of L) if (pneusDe(v.id).some(t => t.pos.startsWith('EST') && +t.pos.slice(3) > d.estepes)) throw new Erro(`${nomeV(v)} tem estepe montado. Retire antes de diminuir.`); return conclui(L.map(v => cV(Object.assign(clone(v), Object.fromEntries(M)))), `${L.length} veículos atualizados.`); } }; },
  lotePn: () => { const G = grupos(veics().filter(v => !pneusDe(v.id).length)); if (!G.length) { aviso('Todos os veículos já têm pneus.'); return null; } return { tit: 'Cadastrar pneus de qual modelo?', ok: 'Continuar', corpo: `<div class="cp">${inp('g-v', 'Veículos sem pneus', '', { c: 'f6', op: G.map(([g, x]) => [x[0].id, `${g} (${x.length})`]) })}</div><p class="mut sm">Se você já tem a lista com os números de fogo, use Importar planilha na tela Pneus.</p>`, envia: () => { abrir('jogo', { id: val('g-v') }); return false; } }; },
  excluirV: ({ id }) => { const v = S.V.get(id), T = pneusDe(id); return { tit: `Excluir ${nomeV(v)}?`, ok: 'Excluir veículo', per: 1, corpo: `<p>${T.length ? `Os ${T.length} pneus montados voltam para o estoque com o histórico.` : 'O veículo não tem pneus montados.'}</p>`, envia: () => { const r = conclui([...T.map(t => cT(opRetirar(t, 'estoque', hoje(), 'Veículo excluído'))), { c: 'V', id, d: null }], 'Veículo excluído.'); ir('veiculos'); return r; } }; },
  pneu: ({ id, vid, pos }) => {
    const t = id ? S.T.get(id) : { life: 0, treadNew: 16 }, v = vid && S.V.get(vid);
    return { tit: id ? `Editar pneu ${t.fogo}` : v ? `Novo pneu em ${posNome(pos)}` : 'Novo pneu', ok: id ? 'Salvar' : v ? 'Cadastrar e montar' : 'Cadastrar pneu', corpo: `<div class="cp">${inp('p-fogo', 'Nº de fogo', t.fogo)}${pneuCampos(t)}${inp('p-dot', 'DOT', t.dot, { c: 'f3', h: 'Semana e ano, como 1225' })}${inp('p-rfid', 'Etiqueta RFID', t.rfid, { h: 'Opcional' })}${id ? inp('p-custo', 'Valor da compra (R$)', nf(t.ev?.find(e => e.t === 'compra')?.c, 2), { num: 1 }) : inp('p-life', 'Vida atual', 0, { op: [0, 1, 2, 3, 4].map(n => [n, vidaNome(n)]) }) + inp('p-custo', 'Custo total (R$)', '', { num: 1, h: 'Compra e recapagens já feitas' }) + inp('p-tn', 'Sulco inicial da vida (mm)', '16', { num: 1 }) + inp('p-tr', 'Sulco atual (mm)', '', { num: 1, h: 'Vazio se ainda não rodou' }) + inp('p-km', 'Km já rodado', '0', { num: 1 }) + inp('p-data', 'Data da compra', hoje(), { t: 'date', max: hoje() })}${inp('p-unid', 'Unidade', t.unid || v?.unid, { list: unicos([...S.V.values()], 'unid'), c: 'f6' })}</div>`,
      envia() {
        const fogo = val('p-fogo'); if (!fogo) throw new Erro('Informe o nº de fogo.'); const ex = acharT(fogo); if (ex && ex.id !== id) throw new Erro(`O nº de fogo ${fogo} já está cadastrado.`);
        const b = { fogo, marca: val('p-marca'), modelo: val('p-modelo'), medida: val('p-medida'), dot: val('p-dot'), rfid: val('p-rfid'), unid: val('p-unid') }, custo = lerCampo('p-custo', 'Custo', { mil: 1 }) || 0;
        if (id) { const n = Object.assign(clone(t), b), e = n.ev.find(e => e.t === 'compra'); if (e) e.c = custo; else evento(n, hoje(), 'compra', custo); return conclui([cT(n)], 'Pneu atualizado.'); }
        const tn = lerCampo('p-tn', 'Sulco inicial', { max: 40, req: 1 }), tr = lerCampo('p-tr', 'Sulco atual', { max: 40 }); if (tr != null && tr > tn) throw new Erro('O sulco atual não pode ser maior que o inicial.');
        let n = novoPneu({ ...b, custo, life: +val('p-life'), treadNew: tn, tread: tr, km: lerCampo('p-km', 'Km', { mil: 1 }) || 0, data: lerDataF('p-data') });
        if (v) { const m = motivoBloqueio(n, v, pos); if (m) throw new Erro(m); n = opMontar(n, v, pos, hoje()); }
        return conclui([cT(n)], v ? 'Pneu cadastrado e montado.' : 'Pneu cadastrado no estoque.');
      } };
  },
  montar: ({ vid, pos }) => {
    const v = S.V.get(vid), E = [...S.T.values()].filter(t => t.status === 'estoque').sort((a, b) => a.fogo.localeCompare(b.fogo, 'pt-BR', { numeric: true }));
    return { tit: `Montar em ${posNome(pos)}`, ok: E.length ? 'Montar pneu' : '', extra: btn('novoTem', 'add', 'Cadastrar pneu novo', 'txt', { vid, pos }), corpo: E.length ? `<div class="cp">${inp('m-t', 'Pneu do estoque', '', { c: 'f6', op: E.map(t => [t.id, [t.fogo, t.marca, t.medida, vidaNome(t.life), ultima(t) && num(ultima(t).tread, 1) + ' mm'].filter(Boolean).join(' · ')]) })}${odoCampo(v)}${inp('x-data', 'Data', hoje(), { t: 'date', max: hoje() })}</div>` : `<p>O estoque está vazio.</p><div>${btn('novoTem', 'add', 'Cadastrar pneu novo', '', { vid, pos })}</div>`,
      envia() { const t = S.T.get(val('m-t')), m = motivoBloqueio(t, v, pos); if (m) throw new Erro(m); const d = lerDataF('x-data'), n = comOdo(v, lerOdo(v), d); return conclui([cV(n), cT(opMontar(t, n, pos, d))], 'Pneu montado.'); } };
  },
  montarT: ({ id }) => {
    const t = S.T.get(id), V = veics().filter(v => posicoes(v).some(p => !pneuEm(v.id, p.id)));
    if (!V.length) { aviso('Nenhum veículo com posição vazia.'); return null; }
    return { tit: `Montar pneu ${t.fogo}`, ok: 'Montar pneu', corpo: `<div class="cp">${inp('m-v', 'Veículo', '', { c: 'f6', op: V.map(v => [v.id, `${nomeV(v)} · ${v.tipo}`]) })}${inp('m-p', 'Posição', '', { op: [] })}${inp('x-odo', 'Hodômetro agora (km)', '', { num: 1 })}</div>`,
      pronto() { const f = () => { const v = S.V.get(val('m-v')); $('m-p').innerHTML = posicoes(v).filter(p => !pneuEm(v.id, p.id)).map(p => `<option value="${p.id}">${esc(posNome(p.id))}</option>`).join(''); $('x-odo').value = nf(v.odo); }; $('m-v').onchange = f; f(); },
      envia() { const v = S.V.get(val('m-v')), p = val('m-p'), m = motivoBloqueio(t, v, p); if (m) throw new Erro(m); const n = comOdo(v, lerOdo(v), hoje()); return conclui([cV(n), cT(opMontar(t, n, p, hoje()))], 'Pneu montado.'); } };
  },
  jogo: ({ id }) => {
    const v = S.V.get(id), L = posicoes(v).filter(p => !pneuEm(id, p.id)), irm = grupos(veics()).find(([, G]) => G.some(x => x.id === id))[1].filter(x => x.id !== id && x.layout === v.layout && !pneusDe(x.id).length), slots = todos => [...L.map(p => [v, p]), ...(todos ? irm.flatMap(x => posicoes(x).map(p => [x, p])) : [])], nums = [...S.T.values()].map(t => +t.fogo).filter(n => n > 0), prox = nums.length ? Math.max(...nums) + 1 : 1;
    return { tit: `Jogo de pneus de ${v.frota || v.placa}`, ok: `Cadastrar ${L.length} pneus`, corpo: `<p class="mut">Pneus iguais em todas as posições vazias, com números de fogo em sequência. Depois você ajusta cada um.</p><div class="cp">${irm.length ? inp('j-gr', 'Onde cadastrar', '', { c: 'f6', op: [['', `Só neste veículo (${L.length} pneus)`], ['1', `Neste e em mais ${irm.length} do mesmo modelo, sem pneus (${slots(1).length} pneus)`]] }) : ''}${inp('j-fogo', 'Primeiro nº de fogo', prox, { num: 1, h: `Vai até ${prox + L.length - 1}` })}${pneuCampos({})}${inp('j-custo', 'Valor de cada pneu (R$)', '', { num: 1 })}${inp('j-tn', 'Sulco inicial (mm)', '16', { num: 1 })}${inp('j-tr', 'Sulco atual (mm)', '', { num: 1, h: 'Vazio se ainda não rodaram' })}${inp('j-km', 'Km já rodado', '0', { num: 1 })}</div>`,
      pronto() { const f = () => { const n = slots(val('j-gr')).length, a = +val('j-fogo'); $('j-fogo').nextElementSibling.textContent = a > 0 ? `Vai até ${a + n - 1}` : 'Use um número'; $('fok').textContent = `Cadastrar ${n} pneus`; }; $('j-fogo').oninput = f; if ($('j-gr')) $('j-gr').onchange = f; f(); },
      envia() { const f0 = lerCampo('j-fogo', 'Primeiro nº de fogo', { min: 1, req: 1 }), c = lerCampo('j-custo', 'Valor', { mil: 1 }) || 0, tn = lerCampo('j-tn', 'Sulco inicial', { max: 40, req: 1 }), tr = lerCampo('j-tr', 'Sulco atual', { max: 40 }), km = lerCampo('j-km', 'Km', { mil: 1 }) || 0; if (tr != null && tr > tn) throw new Erro('O sulco atual não pode ser maior que o inicial.'); if (f0 % 1) throw new Erro('Use um número inteiro no nº de fogo.');
        const T = slots(val('j-gr')).map(([v, p], i) => { if (acharT(f0 + i)) throw new Erro(`O nº de fogo ${f0 + i} já existe.`); return cT(opMontar(novoPneu({ fogo: f0 + i, marca: val('p-marca'), modelo: val('p-modelo'), medida: val('p-medida'), custo: c, treadNew: tn, tread: tr, km, unid: v.unid }), v, p.id, hoje())); }); return conclui(T, `${T.length} pneus cadastrados.`); } };
  },
  medir: ({ id }) => { const t = S.T.get(id), v = S.V.get(t.vid), u = ultima(t); return { tit: `Medir pneu ${t.fogo}`, ok: 'Salvar medição', corpo: `<div class="cp">${inp('x-tr', 'Sulco (mm)', '', { num: 1, h: u ? `Último: ${num(u.tread, 1)} mm em ${dbr(u.d)}` : 'Use o menor ponto' })}${inp('x-psi', 'Pressão (psi)', '', { num: 1, h: v && psiAlvo(v, t.pos) ? `Recomendada: ${psiAlvo(v, t.pos)} psi` : '' })}${odoCampo(v)}</div>`, envia() { const tr = lerCampo('x-tr', 'Sulco', { max: 40 }), psi = lerCampo('x-psi', 'Pressão', { max: 200 }); if (tr == null && psi == null) throw new Erro('Informe o sulco ou a pressão.'); if (u && tr != null && tr > u.tread + .5) throw new Erro(`O sulco não pode aumentar: o último foi ${num(u.tread, 1)} mm.`); const n = clone(t), o = [], d = hoje(); if (v) { const w = comOdo(v, lerOdo(v), d); avancar(n, w.odo); o.push(cV(w)); } medir(n, { d, tread: tr, psi, v: v?.id, p: t.pos, i: v ? 1 : 0 }); return conclui([...o, cT(n)], 'Medição salva.'); } }; },
  retirar: ({ id }) => { const t = S.T.get(id), v = S.V.get(t.vid), rec = podeRecapar(t); return { tit: `Retirar pneu ${t.fogo}`, ok: 'Retirar pneu', corpo: `<div class="cp">${inp('x-dest', 'Destino', rec ? 'recapagem' : 'sucata', { c: 'f6', op: [['estoque', 'Estoque'], ['recapagem', 'Recapadora'], ['manutencao', 'Manutenção (conserto ou vulcanização)'], ['sucata', 'Descarte']], h: rec ? '' : `Já fez ${t.life} recapagens, o máximo definido em Ajustes` })}${inp('x-mot', 'Motivo', MOTIVOS[0], { c: 'f6', op: MOTIVOS.map(m => [m, m]) })}${odoCampo(v)}${inp('x-data', 'Data', hoje(), { t: 'date', max: hoje() })}<div id="x-cdb" class="f6">${cDesc()}</div>${provaHtml(1)}</div>`, pronto() { provaInicia(); const f = () => $('x-cdb').hidden = $('prova').hidden = val('x-dest') !== 'sucata'; $('x-dest').onchange = f; f(); }, envia() { const d = lerDataF('x-data'), w = comOdo(v, lerOdo(v), d), o = clone(t); avancar(o, w.odo); const dest = val('x-dest'), n = opRetirar(o, dest, d, val('x-mot'), dest === 'sucata' ? lerCampo('x-cd', 'Custo do descarte', { mil: 1 }) : 0), msg = { estoque: 'Pneu no estoque.', manutencao: 'Pneu em manutenção.', recapagem: 'Pneu enviado à recapadora.', sucata: 'Pneu descartado.' }[dest]; return dest !== 'sucata' ? conclui([cV(w), cT(n)], msg) : ocupado(async () => { n.desc = await provaGrava(id); await conclui([cV(w), cT(n)], msg, 1); }); } }; },
  descartar: ({ id }) => { const t = S.T.get(id); return { tit: `Descartar pneu ${t.fogo}`, ok: 'Descartar pneu', per: 1, corpo: `<div class="cp">${inp('x-mot', 'Motivo', MOTIVOS[0], { c: 'f6', op: MOTIVOS.map(m => [m, m]) })}${cDesc()}${provaHtml(1)}</div>`, pronto: provaInicia, envia() { const n = opRetirar(t, 'sucata', hoje(), val('x-mot'), lerCampo('x-cd', 'Custo do descarte', { mil: 1 })); return ocupado(async () => { n.desc = await provaGrava(id); await conclui([cT(n)], 'Pneu descartado.', 1); }); } }; },
  fotoDesc: ({ id }) => { const t = S.T.get(id); return { tit: `Foto do pneu ${t.fogo}`, ok: 'Salvar foto', corpo: `<div class="cp">${provaHtml()}</div>`, pronto: provaInicia, envia: () => ocupado(async () => { const n = clone(t); n.desc = { ...n.desc, ...await provaGrava(id) }; await conclui([cT(n)], 'Foto salva.', 1); }) }; },
  receber: ({ id }) => { const t = S.T.get(id); return { tit: `Receber pneu ${t.fogo} recapado`, ok: 'Receber no estoque', corpo: `<div class="cp">${inp('x-custo', 'Valor da recapagem (R$)', nf(S.cfg.precoRecap), { num: 1 })}${inp('x-tr', 'Sulco novo (mm)', nf(S.cfg.sulcoRecap), { num: 1 })}${inp('x-mod', 'Desenho da banda', t.modelo)}${inp('x-data', 'Data', hoje(), { t: 'date', max: hoje() })}</div>`, envia() { const n = clone(t), d = lerDataF('x-data'), tr = lerCampo('x-tr', 'Sulco', { min: 5, max: 40, req: 1 }), c = lerCampo('x-custo', 'Valor', { mil: 1 }) || 0; n.life = (n.life || 0) + 1; Object.assign(n, { status: 'estoque', treadNew: tr, lifeKm: n.km || 0, modelo: val('x-mod') }); evento(n, d, 'recapagem', c, vidaNome(n.life)); medir(n, { d, tread: tr }); return conclui([cT(n)], 'Pneu recapado no estoque.'); } }; },
  conserto: ({ id }) => ({ tit: S.T.get(id).status === 'manutencao' ? 'Concluir manutenção' : 'Registrar conserto', ok: 'Salvar conserto', corpo: `<div class="cp">${inp('x-tp', 'Serviço', 'conserto', { c: 'f6', op: [['conserto', 'Conserto'], ['vulcanização', 'Vulcanização']] })}${inp('x-custo', 'Valor (R$)', '', { num: 1 })}${inp('x-data', 'Data', hoje(), { t: 'date', max: hoje() })}${inp('x-nota', 'O que foi feito', '', { c: 'f6' })}</div>`, envia() { const n = clone(S.T.get(id)); const d = lerDataF('x-data'), volta = n.status === 'manutencao'; evento(n, d, val('x-tp'), lerCampo('x-custo', 'Valor', { mil: 1 }) || 0, val('x-nota')); if (volta) { evento(n, d, 'retorno', 0, 'Manutenção concluída'); n.status = 'estoque'; } return conclui([cT(n)], volta ? 'Serviço salvo. Pneu no estoque.' : 'Conserto registrado.'); } }),
  excluirT: ({ id }) => { const t = S.T.get(id); return { tit: `Excluir pneu ${t.fogo}?`, ok: 'Excluir pneu', per: 1, corpo: '<p>Apaga o pneu e todo o histórico, inclusive os custos. Para um pneu que saiu de uso, prefira o descarte: ele continua contando no CPK.</p>', envia: () => conclui([{ c: 'T', id, d: null }], 'Pneu excluído.') }; },
  fichaT: ({ id }) => {
    const t = S.T.get(id); if (!t) return null; const v = S.V.get(t.vid), s = saude(t), pv = previsao(t), cp = cpkProj(t), f = (n, x) => `<div><span>${n}</span><b class="n">${esc(x || '–')}</b></div>`, P = (t.rd || []).filter(r => r.tread != null).map(r => ({ c: r.d.slice(8) + '/' + r.d.slice(5, 7), n: `${dbr(r.d)}, ${num(r.km)} km`, v: r.tread }));
    const ac = t.status === 'montado' ? btn('medir', 'straighten', 'Medir', '', { id }) + btn('retirar', 'output', 'Retirar', 'ton', { id }) + btn('v', 'local_shipping', 'Ver veículo', 'ton', { id: t.vid, pos: t.pos }) : t.status === 'estoque' ? btn('montarT', 'build', 'Montar', '', { id }) + (podeRecapar(t) ? btn('enviar', 'outbox', 'Enviar à recapadora', 'ton', { id }) : '') + btn('manutT', 'build_circle', 'Enviar para manutenção', 'ton', { id }) + btn('descartar', 'delete_sweep', 'Descartar', 'ton', { id }) : t.status === 'manutencao' ? btn('conserto', 'handyman', 'Concluir manutenção', '', { id }) + btn('voltarM', 'undo', 'Devolver ao estoque', 'ton', { id }) + btn('descartar', 'delete_sweep', 'Sem conserto, descartar', 'ton', { id }) : t.status === 'recapagem' ? btn('receber', 'inbox', 'Receber recapado', '', { id }) + btn('voltar', 'undo', 'Devolvido sem recapar', 'ton', { id }) + btn('descartar', 'delete_sweep', 'Recusado, descartar', 'ton', { id }) : '';
    return { tit: `Pneu ${t.fogo}`, corpo: `<div class="row">${t.status === 'sucata' ? tag(null, 'Descartado') : tag(s.n)}<span class="mut">${esc(v ? `${nomeV(v)}, ${posNome(t.pos)}` : STATUS[t.status])}</span></div>${s.por.map(p => `<p class="sm">${esc(p.txt)}.</p>`).join('')}<div class="row">${ac}${!['sucata', 'manutencao'].includes(t.status) ? btn('conserto', 'handyman', 'Conserto', 'ton', { id }) : ''}</div><div class="fic">${f('Marca e modelo', [t.marca, t.modelo].filter(Boolean).join(' '))}${f('Medida', t.medida)}${f('Vida', vidaNome(t.life))}${f('Km rodado', num(kmAtual(t)) + ' km')}${f('Custo total', brl(custo(t)))}${f('CPK até agora', cpk(t) ? reais(cpk(t)) : '')}${f('CPK projetado', cp ? reais(cp) : '')}${f('Retirada prevista', pv ? pv.dias ? dbr(pv.data) : 'Agora' : '')}${f('DOT', t.dot)}${f('RFID', t.rfid)}</div>${P.length > 1 ? `<div><h3>Sulco a cada medição, em mm</h3>${linha('g-t', P, x => num(x, 1), 1)}</div>` : ''}${t.status === 'sucata' ? `<div class="prova"><h3>Descarte</h3>${t.motivo ? `<p>Motivo: ${esc(t.motivo)}</p>` : ''}${t.desc?.just ? `<p>${t.desc.foto ? 'Justificativa inicial' : 'Sem foto'}: ${esc(t.desc.just)}<br><span class="mut sm">Lançado por ${esc(t.desc.nome)}</span></p>` : ''}${t.desc?.foto ? '<div id="ft-foto"><p class="mut">Carregando a foto…</p></div>' : `${t.desc ? '' : '<p class="mut">Descartado sem foto e sem justificativa.</p>'}<div class="row">${btn('fotoDesc', 'add_a_photo', 'Adicionar foto', 'ton', { id })}</div>`}</div>` : ''}<div><h3>Histórico</h3><ul class="lt">${[...(t.ev || [])].reverse().map(e => `<li><span class="n">${dbr(e.d)}</span><span><b>${esc(e.t[0].toUpperCase() + e.t.slice(1))}</b>${e.n ? `<br><span class="mut">${esc(e.n)}</span>` : ''}</span><span class="n">${e.c ? brl(e.c) : ''}</span></li>`).join('')}</ul></div><div class="row">${btn('editT', 'edit', 'Editar dados', 'txt', { id })}${btn('delT', 'delete', 'Excluir', 'txt', { id })}</div>`, pronto: () => { dlg.querySelectorAll('.lin').forEach(x => ro.observe(x)); if (t.status === 'sucata' && t.desc?.foto) mostraFoto(t.desc.foto); } };
  },
  inspSel: () => { const V = veics().filter(v => pneusDe(v.id).length); if (!V.length) { aviso('Monte pneus em um veículo antes de inspecionar.'); return null; } return { tit: 'Inspecionar qual veículo?', ok: 'Continuar', corpo: `<div class="cp">${inp('i-v', 'Veículo', '', { c: 'f6', op: V.map(v => [v.id, `${nomeV(v)} · ${ultimaInsp(v) ? 'última em ' + dbr(ultimaInsp(v)) : 'sem inspeção'}`]) })}</div>`, envia: () => { abrir('insp', { id: val('i-v') }); return false; } }; },
  insp: ({ id }) => {
    const v = S.V.get(id), T = posicoes(v).map(p => pneuEm(id, p.id)).filter(Boolean); if (!T.length) { aviso('Este veículo ainda não tem pneus montados.'); return null; }
    return { tit: `Inspeção de ${v.frota || v.placa}`, ok: 'Salvar inspeção', corpo: `<div class="cp">${odoCampo(v)}${inp('x-data', 'Data', hoje(), { t: 'date', max: hoje() })}</div><div class="insp"><div class="mut sm"><span>Posição</span><span>Sulco (mm)</span><span>Pressão (psi)</span></div>${T.map(t => { const u = ultima(t); return `<div><span><b>${esc(posNome(t.pos))}</b><br><span class="mut sm">${esc(t.fogo)}${u ? `, último ${num(u.tread, 1)} mm` : ''}</span></span><input id="i-tr-${t.pos}" inputmode="decimal" aria-label="Sulco, ${esc(posNome(t.pos))}" autocomplete="off"><input id="i-ps-${t.pos}" inputmode="decimal" aria-label="Pressão, ${esc(posNome(t.pos))}" placeholder="${t.pos.startsWith('EST') ? '' : psiAlvo(v, t.pos) || ''}" autocomplete="off"></div>`; }).join('')}</div><p class="mut sm">Deixe em branco o que não foi medido.</p>`,
      envia() { const d = lerDataF('x-data'), w = comOdo(v, lerOdo(v), d), o = []; for (const t of T) { const nm = posNome(t.pos), tr = lerCampo('i-tr-' + t.pos, `Sulco, ${nm}`, { max: 40 }), psi = lerCampo('i-ps-' + t.pos, `Pressão, ${nm}`, { max: 200 }); if (tr == null && psi == null) continue; const u = ultima(t); if (u && tr != null && tr > u.tread + .5) throw new Erro(`${nm}: o sulco não pode aumentar, o último foi ${num(u.tread, 1)} mm.`); if (u && d < u.d) throw new Erro(`${nm} já tem medição em ${dbr(u.d)}. Use uma data igual ou posterior.`); const n = clone(t); avancar(n, w.odo); medir(n, { d, tread: tr, psi, v: id, p: t.pos, i: 1 }); o.push(cT(n)); } if (!o.length) throw new Erro('Preencha ao menos uma medida.'); return conclui([cV(w), ...o], `Inspeção salva: ${o.length} ${o.length > 1 ? 'pneus' : 'pneu'}.`); } };
  },
  importar: ({ tipo }) => { IMP = { tipo: tipo || 'veiculos', dup: 'atualizar' }; return { tit: 'Importar planilha', xl: 1, corpo: '<div id="imp" style="display:grid;gap:16px"></div>', pronto: impTela }; },
};

// --- importação ---
const TN = { veiculos: 'Veículos', pneus: 'Pneus', medicoes: 'Medições' };
function impTela() {
  const I = IMP, el = $('imp'); if (!el) return;
  if (!I.abas) {
    const aj = { veiculos: 'Placa ou nº de frota, tipo, eixos, hodômetro e unidade.', pneus: 'Nº de fogo, marca, medida, sulco, custo e posição no veículo. Importe os veículos antes.', medicoes: 'Sulco e pressão por pneu ou por posição. Serve também para arquivos exportados de TPMS e telemetria.' };
    el.innerHTML = `<div class="seg" role="group" aria-label="O que importar">${Object.entries(TN).map(([k, n]) => `<button type="button" data-a="impTipo" data-k="${k}" aria-pressed="${I.tipo === k}">${n}</button>`).join('')}</div><p class="mut">${aj[I.tipo]}</p><label class="drop" id="drop"><input type="file" id="i-file" accept=".xlsx,.xls,.csv,.ods,.txt">${ic('upload_file')}<b>${I.lendo ? 'Lendo a planilha…' : 'Solte a planilha aqui ou toque para escolher'}</b><span class="mut sm">Excel (.xlsx, .xls), CSV ou ODS. Os nomes das colunas podem ser diferentes do modelo.</span></label>${baixar ? `<div>${btn('modelo', 'download', `Baixar modelo de ${TN[I.tipo].toLowerCase()}`, 'txt')}</div>` : `<details><summary>Colunas reconhecidas</summary><p class="sm">${CAMPOS[I.tipo].map(c => esc(c[1])).join(', ')}</p></details>`}`;
    const dr = $('drop'); $('i-file').onchange = e => impLer(e.target.files[0]);
    dr.ondragover = e => { e.preventDefault(); dr.classList.add('on'); }; dr.ondragleave = () => dr.classList.remove('on'); dr.ondrop = e => { e.preventDefault(); impLer(e.dataTransfer.files[0]); };
    return;
  }
  const L = I.abas[I.aba].L, cab = L[I.h], R = I.res = analisar(I.tipo, L, I.h, I.m, I.dup), bons = R.filter(o => !o.er.length && !o.pula), ruins = R.filter(o => o.er.length), pul = R.filter(o => !o.er.length && o.pula), at = bons.filter(o => o.ex), notas = bons.filter(o => o.no.length).length;
  const ord = [...ruins, ...bons, ...pul].slice(0, 200);
  el.innerHTML = `<div class="row sp"><p><b>${esc(I.nome)}</b> · ${TN[I.tipo].toLowerCase()}</p><div class="row">${I.abas.length > 1 ? `<select id="i-aba" aria-label="Aba" style="width:auto">${I.abas.map((a, i) => `<option value="${i}"${i === I.aba ? ' selected' : ''}>${esc(a.nome)}</option>`).join('')}</select>` : ''}${btn('impOutro', '', 'Trocar arquivo', 'txt')}</div></div>
  <div class="chips">${tag(0, `${bons.length - at.length} ${I.tipo === 'medicoes' ? 'para registrar' : 'para cadastrar'}`)}${at.length ? tag(0, `${at.length} para atualizar`) : ''}${pul.length ? tag(null, `${pul.length} já existem, sem mudança`) : ''}${ruins.length ? tag(2, `${ruins.length} com erro, ficam de fora`) : ''}${notas ? tag(1, `${notas} com valor assumido`) : ''}</div>
  ${I.tipo === 'veiculos' && R.some(o => o.ex) ? `<div class="row"><span class="sm">Veículos já cadastrados:</span><div class="seg">${[['atualizar', 'Atualizar'], ['pular', 'Não mexer']].map(([k, n]) => `<button type="button" data-a="impDup" data-k="${k}" aria-pressed="${I.dup === k}">${n}</button>`).join('')}</div></div>` : ''}
  <details${I.n < 3 || I.mapa ? ' open' : ''} id="i-map"><summary><b>Colunas da planilha</b> <span class="mut sm">(${Object.values(I.m).filter(x => x !== '').length} ligadas; confira se algo ficou de fora)</span></summary><div class="map" style="margin-top:12px">${CAMPOS[I.tipo].map(([k, n]) => `<label class="lab">${esc(n)}<select data-mapa="${k}" id="im-${k}"><option value="">Não importar</option>${cab.map((c, i) => c === '' ? '' : `<option value="${i}"${String(I.m[k] ?? '') === String(i) ? ' selected' : ''}>${esc(c)}</option>`).join('')}</select></label>`).join('')}</div></details>
  <div class="prev" tabindex="0"><table><thead><tr><th>Linha</th>${COLS[I.tipo].map(c => `<th>${c}</th>`).join('')}<th>Resultado</th></tr></thead><tbody>${ord.map(o => `<tr class="${o.er.length ? 'e' : ''}"><td>${o.linha}</td>${o.rot.map(c => `<td>${esc(c)}</td>`).join('')}<td>${esc(o.er.join('; ') || (o.pula ? 'Já existe' : [o.ex ? 'Atualiza' : 'Pronto', ...o.no].join('. ')))}</td></tr>`).join('')}</tbody></table></div>${R.length > 200 ? `<p class="mut sm">Prévia com 200 de ${R.length} linhas, erros primeiro.</p>` : ''}
  <div id="i-fim">${bons.length ? btn('impOk', 'check', `Importar ${bons.length} ${bons.length > 1 ? 'linhas' : 'linha'}`) : '<p class="err">Nenhuma linha pronta para importar. Confira as colunas acima.</p>'}</div>`;
  if ($('i-aba')) $('i-aba').onchange = e => { I.aba = +e.target.value; impMapa(); impTela(); };
  el.querySelectorAll('[data-mapa]').forEach(s => s.onchange = () => { I.m[s.dataset.mapa] = s.value; I.mapa = 1; const p = dlg.querySelector('.db').scrollTop; impTela(); dlg.querySelector('.db').scrollTop = p; $(s.id)?.focus(); });
}
function impMapa() { const b = mapear(IMP.abas[IMP.aba].L, IMP.tipo); IMP.h = b.h; IMP.m = b.m; IMP.n = b.n; }
async function impLer(f) {
  if (!f || !IMP) return; const I = IMP; I.lendo = 1; $('ferr').textContent = ''; impTela();
  try { const abas = await lerArquivo(f); if (IMP !== I) return; I.abas = abas; I.nome = f.name; I.aba = abas.map((a, i) => [mapear(a.L, I.tipo).n, i]).sort((a, b) => b[0] - a[0] || a[1] - b[1])[0][1]; impMapa(); }
  catch (e) { if (IMP !== I) return; $('ferr').textContent = /linhas de dados|carregar/.test(e.message) ? e.message : 'Não consegui ler este arquivo. Salve como .xlsx ou .csv e tente de novo.'; }
  I.lendo = 0; impTela();
}
async function impGravar() {
  const I = IMP, D = documentos(I.tipo, I.res), mud = [...D.V.map(cV), ...D.T.map(cT)], q = I.res.filter(o => !o.er.length && !o.pula).length; I.gravando = 1;
  $('i-fim').innerHTML = `<label class="lab"><span id="i-pt">Gravando…</span><progress id="i-pr" max="${mud.length}" value="0"></progress></label>`;
  const ok = await salvar(mud, '', (k, n) => { if ($('i-pr')) { $('i-pr').value = k; $('i-pt').textContent = `Gravando ${k} de ${n}`; } });
  I.gravando = 0; if (ok) { const t = I.tipo; fechar(); ir(t === 'medicoes' ? 'painel' : t); aviso(`${q} ${q > 1 ? 'linhas importadas' : 'linha importada'}.`); } else impTela();
}
async function salvarArq(nome, abas) { try { await baixar.save({ filename: nome, data: await planilha(abas) }); aviso('Arquivo pronto.'); } catch (e) { if (e.code !== 'declined') aviso('Não foi possível baixar o arquivo.'); } }
function exportar() {
  const V = veics(), nome = id => { const v = S.V.get(id); return v ? v.placa || v.frota : ''; };
  return salvarArq(`controle-pneus-${S.modo === 'exemplo' ? 'exemplo-' : ''}${hoje()}.xlsx`, [
    ['Veículos', [CAMPOS.veiculos.map(c => c[1]), ...V.map(v => [v.placa, v.frota, v.tipo, v.marca, v.modelo, v.ano, v.layout, v.estepes, v.unid, v.odo, v.kmMes, v.psiD, v.psiT, nomeCc(v.cc), '', ...Object.keys(FICHA).map(k => v.ficha?.[k] ?? '')])]],
    ['Pneus', [CAMPOS.pneus.map(c => c[1]), ...[...S.T.values()].map(t => [t.fogo, t.marca, t.modelo, t.medida, t.dot, t.rfid, t.life, t.treadNew, ultima(t)?.tread, Math.round(kmAtual(t)), custo(t), dbr((t.ev || []).find(e => e.t === 'compra')?.d), t.unid, STATUS[t.status], nome(t.vid), t.pos, [...(t.rd || [])].reverse().find(r => r.psi != null)?.psi])]],
    ['Medições', [['Nº de fogo', 'Data', 'Km do pneu', 'Sulco (mm)', 'Pressão (psi)', 'Veículo', 'Posição'], ...[...S.T.values()].flatMap(t => (t.rd || []).map(r => [t.fogo, dbr(r.d), r.km, r.tread, r.psi, nome(r.v), r.p]))]],
    ['Descartes', [['Nº de fogo', 'Data', 'Motivo', 'Tem foto', 'Justificativa sem foto', 'Lançado por'], ...[...S.T.values()].filter(t => t.status === 'sucata').map(t => [t.fogo, dbr([...(t.ev || [])].reverse().find(e => e.t === 'descarte')?.d), t.motivo, t.desc?.foto ? 'Sim' : 'Não', t.desc?.just, t.desc?.nome])]],
    ['Movimentos e custos', [['Nº de fogo', 'Data', 'Movimento', 'Custo (R$)', 'Detalhe'], ...[...S.T.values()].flatMap(t => (t.ev || []).map(e => [t.fogo, dbr(e.d), e.t, e.c, e.n]))]]]);
}

// --- ações ---
const A = {
  add: () => abrir('add'), fechar, ir: d => ir(d.r), mais: () => { U.lim += 60; render(); },
  v: d => { if (dlg.open) fechar(); ir('v-' + d.id); if (d.pos) setTimeout(() => { U.sel = d.pos; render(); }, 60); },
  t: d => abrir('fichaT', { id: d.id }),
  novoV: () => { sairExemplo(); abrir('veiculo'); }, editV: d => abrir('veiculo', { id: d.id }), delV: d => abrir('excluirV', { id: d.id }),
  novoT: () => { sairExemplo(); abrir('pneu'); }, novoTem: d => abrir('pneu', { vid: d.vid, pos: d.pos }), editT: d => abrir('pneu', { id: d.id }), delT: d => abrir('excluirT', { id: d.id }),
  importar: d => { sairExemplo(); abrir('importar', { tipo: d.tipo }); },
  odos: () => abrir('odos'), campo: d => pneusDe(d.id).length ? abrir('insp', { id: d.id }) : abrir('odos', { id: d.id }), lote: () => abrir('lote'), centros: () => abrir('centros'), lotePn: () => abrir('lotePn'),
  jogo: d => abrir('jogo', { id: d.id }), medir: d => abrir('medir', { id: d.id }), retirar: d => abrir('retirar', { id: d.id }), descartar: d => abrir('descartar', { id: d.id }), fotoDesc: d => abrir('fotoDesc', { id: d.id }), fotoTira: () => { FOTO = {}; provaPinta(); }, fotoSem: () => { FOTO = { sem: !FOTO.sem }; $('ferr').textContent = ''; provaPinta(); if (FOTO.sem) $('x-just').focus(); }, receber: d => abrir('receber', { id: d.id }), conserto: d => abrir('conserto', { id: d.id }), montarT: d => abrir('montarT', { id: d.id }), insp: d => abrir('insp', { id: d.id }), inspSel: () => abrir('inspSel'),
  enviar: d => conclui([cT(opRetirar(S.T.get(d.id), 'recapagem', hoje(), 'Do estoque'))], 'Pneu enviado à recapadora.'),
  voltar: d => conclui([cT(opRetirar(S.T.get(d.id), 'estoque', hoje(), 'Devolvido sem recapar'))], 'Pneu de volta ao estoque.'),
  manutT: d => conclui([cT(opRetirar(S.T.get(d.id), 'manutencao', hoje(), 'Do estoque'))], 'Pneu em manutenção.'), voltarM: d => conclui([cT(opRetirar(S.T.get(d.id), 'estoque', hoje(), 'Manutenção sem custo'))], 'Pneu de volta ao estoque.'),
  aba: d => { U.aba = d.k; if (U.rota !== 'painel') return ir('painel'); const f = () => { cancelAnimationFrame(rq); pinta(); main.querySelector('.abas [aria-pressed=true]')?.focus({ preventScroll: true }); }; f(); }, gm: d => { U.gm = d.k; render(); }, lista: d => abrir('lista', { k: d.k }),
  vf: d => { U.vf = d.k; render(); }, st: d => { U.st = d.k; U.lim = 60; render(); },
  mover: () => { U.mover = U.sel; render(); }, cancMover: () => { U.mover = null; render(); },
  pos: d => {
    const v = S.V.get(U.rota.slice(2)), t = pneuEm(v.id, d.pos);
    if (U.mover && U.mover !== d.pos) { const o = pneuEm(v.id, U.mover), m = motivoBloqueio(o, v, d.pos) || (t && motivoBloqueio(t, v, U.mover)); if (m) return aviso(m); const L = opRodizio(v, U.mover, d.pos, hoje()); U.mover = null; U.sel = d.pos; return salvar(L.map(cT), 'Rodízio registrado.'); }
    U.mover = null; if (!t) return ACESSO.deixa('montar') && abrir('montar', { vid: v.id, pos: d.pos }); U.sel = U.sel === d.pos ? null : d.pos; render();
  },
  verEx: () => { entrarExemplo(); ir('painel'); render(); }, sairEx: () => { sairExemplo(); ir('painel'); render(); },
  ia: analisarIA, exportar,
  expPrev: () => salvarArq(`previsao-pneus-${hoje()}.xlsx`, [['Previsão', [['Data prevista', 'Nº de fogo', 'Veículo', 'Posição', 'Sulco (mm)', 'Km restante', 'O que fazer', 'Custo estimado (R$)'], ...previstos([...S.T.values()].filter(t => t.status === 'montado' && passaT(t))).L.filter(x => x.p.dias <= 180).map(x => [dbr(x.p.data), x.t.fogo, nomeV(S.V.get(x.t.vid)), posNome(x.t.pos), ultima(x.t).tread, Math.round(x.p.km), x.rec ? 'Recapar' : 'Comprar novo', x.c])]]]),
  modelo: () => salvarArq(`modelo-${IMP.tipo}.xlsx`, [[TN[IMP.tipo], [CAMPOS[IMP.tipo].map(c => c[1]).slice(0, MODELO[IMP.tipo][0].length), ...MODELO[IMP.tipo]]], ['Como preencher', ORIENTA]]),
  impTipo: d => { IMP.tipo = d.k; impTela(); }, impDup: d => { IMP.dup = d.k; impTela(); }, impOutro: () => { IMP = { tipo: IMP.tipo, dup: IMP.dup }; impTela(); }, impOk: impGravar,
};
LAV = moduloLavagens({ $, main, dlg, esc, ic, btn, tag, bis, inp, val, abrir, fechar, aviso, render, ir, cartao, semDados, barras, colunas, linha, tabela, vazio, unicos, veics, lado, reduzFoto, ocupado, Erro, U, banco: () => db, baixa: () => baixar || { save: async ({ filename, data }) => { const a = document.createElement('a'); a.href = URL.createObjectURL(data); a.download = filename; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 60000); } } });
Object.assign(A, LAV.acoes); Object.assign(FORMS, LAV.formularios);
EQP = moduloEquipamentos({ $, main, dlg, esc, ic, btn, tag, inp, val, abrir, fechar, aviso, render, ir, cartao, semDados, barras, colunas, tabela, vazio, unicos, veics, reduzFoto, ocupado, Erro, U, banco: () => db, rel: LAV.rel });
Object.assign(A, EQP.acoes); Object.assign(FORMS, EQP.formularios);
// a escala DSR da coleta usa o mesmo módulo, com dados próprios; as telas futuras do Operacional entram nesta barra
const topoOper = at => `<nav class="sub" aria-label="Operacional"><div>${[['dia', 'dashboard', 'Painel do dia'], ['oper', 'calendar_month', 'Escala DSR Operacional'], ['diaria', 'today', 'Escala diária operacional'], ['freq', 'how_to_reg', 'Frequência']].filter(([r]) => ACESSO.rota(r)).map(([r, i, n]) => `<a href="#${r}"${r === (at || 'oper') ? ' aria-current="page"' : ''}>${ic(i)}${n}</a>`).join('')}</div></nav>`;
{ const x = { $, main, dlg, esc, ic, btn, inp, val, abrir, fechar, aviso, render, tabela, vazio, unicos, ocupado, Erro, U, banco: () => db, rel: LAV.rel }; ESC = moduloEscala(x); ESO = moduloEscala(x, { op: 1, st: 'W', db: 'escalaOp', rota: 'oper', u: 'eso', nome: 'Escala DSR Operacional', topo: topoOper }); DIA = moduloDiaria({ ...x, veics, topo: topoOper }); PDI = moduloDia({ ...x, tag, veics, topo: topoOper }); VEN = moduloVencimentos({ ...x, tag, veics }); ACI = moduloAcidentes({ ...x, tag, veics, reduzFoto }); }
Object.assign(A, ACI.acoes); Object.assign(FORMS, ACI.formularios);
Object.assign(A, VEN.acoes); Object.assign(FORMS, VEN.formularios);
Object.assign(A, PDI.acoes); Object.assign(FORMS, PDI.formularios);
Object.assign(A, DIA.acoes); Object.assign(FORMS, DIA.formularios);
for (const [onde, de] of [[A, 'acoes'], [FORMS, 'formularios']]) for (const k of Object.keys(ESC[de])) onde[k] = a => (U.rota === 'oper' ? ESO : ESC)[de][k](a);
EST = moduloEstoque({ $, main, dlg, esc, ic, btn, tag, inp, val, abrir, fechar, aviso, render, ir, cartao, semDados, barras, colunas, vazio, unicos, veics, ocupado, Erro, U, banco: () => db, rel: LAV.rel });
Object.assign(A, EST.acoes); Object.assign(FORMS, EST.formularios);
OPE = moduloOperacional({ $, dlg, esc, ic, btn, tag, inp, val, abrir, fechar, aviso, render, cartao, semDados, barras, colunas, tabela, vazio, unicos, veics, ocupado, Erro, U, banco: () => db, rel: LAV.rel, aoSalvar: d => PDI.limpa(d) });
ACS = moduloAcessos({ $, dlg, esc, ic, btn, tag, inp, val, abrir, fechar, aviso, render, vazio, ocupado, Erro }); Object.assign(A, ACS.acoes); Object.assign(FORMS, ACS.formularios);
Object.assign(A, OPE.acoes); Object.assign(FORMS, OPE.formularios);
document.addEventListener('click', e => { const b = e.target.closest('[data-a]'); if (b) { if (IMP?.gravando) return; if (!ACESSO.deixa(b.dataset.a, b.dataset)) return aviso('Seu acesso não permite esta ação. Fale com o gestor.'); if (b.dataset.a === 'ir' && dlg.open) fechar(); A[b.dataset.a]?.(b.dataset); } });
document.addEventListener('input', e => { if (e.target.id === 'q-v') { U.qv = e.target.value; render(); } if (e.target.id === 'q-t') { U.qt = e.target.value; U.lim = 60; render(); } });
document.addEventListener('change', e => { if (e.target.id === 'pv-cam' || e.target.id === 'pv-arq') return fotoEscolhida(e.target.files[0]); const k = { 'f-marca': 'marca', 'f-unid': 'unid', 'f-tipo': 'tipo', 'f-cc': 'cc', 'f-per': 'per' }[e.target.id]; if (k) { U[k] = k === 'per' ? +e.target.value : e.target.value; render(); } });
document.addEventListener('submit', async e => {
  if (e.target.id !== 'f-cfg') return; e.preventDefault(); const er = $('cfg-err'); er.textContent = '';
  try {
    const c = {}; for (const [k, [n]] of Object.entries(campos)) c[k] = lerCampo('c-' + k, n, { mil: /preco/.test(k), max: /preco/.test(k) ? 1e6 : 400, req: 1 });
    if (!(c.legal <= c.retirada && c.retirada <= c.atencao)) throw new Erro('A ordem deve ser: mínimo legal, retirada e atenção, do menor para o maior.'); if (c.legal < 1.6) throw new Erro('O mínimo legal não pode ser menor que 1,6 mm.'); if (c.tolPsiCrit < c.tolPsi) throw new Erro('A pressão crítica deve ser maior que a tolerância.');
    document.activeElement?.blur(); if (db && S.modo === 'real') await db.doc('config/geral').set(c); S.cfg = { ...CFG0, ...c }; render(); aviso(S.modo === 'exemplo' ? 'Ajustes aplicados só nesta visita, no exemplo.' : 'Ajustes salvos.');
  } catch (x) { er.textContent = x instanceof Erro ? x.message : 'Não foi salvo. ' + erroTxt(x); }
});
document.addEventListener('pointerdown', e => { const b = e.target.closest('.btn,.chip,.fab,.vc,.ib,#nav a,.ops button,.pn'); if (!b || matchMedia('(prefers-reduced-motion:reduce)').matches) return; const r = b.getBoundingClientRect(), s = document.createElement('span'); s.className = 'rip'; s.style.cssText = `left:${e.clientX - r.x}px;top:${e.clientY - r.y}px;width:${r.width * 2.4}px;height:${r.width * 2.4}px`; b.append(s); setTimeout(() => s.remove(), 600); });
// dicas
const tip = $('tip');
function dica(el, x, y) { if (!el) { tip.hidden = true; return; } tip.textContent = el.dataset.tip; tip.hidden = false; const r = tip.getBoundingClientRect(); tip.style.left = Math.max(8, Math.min(innerWidth - r.width - 8, x - r.width / 2)) + 'px'; tip.style.top = (y - r.height - 14 < 8 ? y + 18 : y - r.height - 14) + 'px'; }
document.addEventListener('pointermove', e => { const el = e.target.closest?.('[data-tip]'); if (el && el.closest('dialog') && tip.parentNode !== dlg) dlg.append(tip); else if (el && !el.closest('dialog') && tip.parentNode !== document.body) document.body.append(tip); dica(el, e.clientX, e.clientY); });
document.addEventListener('focusin', e => { if (!e.target.matches?.(':focus-visible')) return; const el = e.target.closest('[data-tip]'); if (el) { const r = el.getBoundingClientRect(); dica(el, r.x + r.width / 2, r.y + 20); } else tip.hidden = true; });
addEventListener('scroll', () => tip.hidden = true, { passive: true });
addEventListener('hashchange', mudar);

// --- início ---
const hot = self.claude?.hot;
hot?.snapshot(() => ({ U: { ...U, iaOn: false }, ex: S.modo === 'exemplo', form: form && form.tipo !== 'importar' ? { ...form, vals: Object.fromEntries([...dlg.querySelectorAll('input[id],select[id]')].map(e => [e.id, e.value])) } : null }));
let volta = null; hot?.ready?.(d => { if (d?.U) { volta = d; Object.assign(U, d.U); if (S.modo !== 'carregando') restaurar(); } });
function restaurar() { const f = volta?.form; volta = null; if (f) try { abrir(f.tipo, f.args, f.vals); } catch { fechar(); } render(); }
const usar = n => self.claude?.use ? self.claude.use(n).catch(() => null) : Promise.resolve(null);
function decide() {
  if (S.modo !== 'carregando') return;
  let sem; try { sem = localStorage.getItem('pneus-sem-exemplo'); } catch {}
  S.modo = 'real'; if (!S.campo && !base.V.size && !base.T.size && !sem) entrarExemplo(); else { S.V = base.V; S.T = base.T; S.L = base.L; S.E = base.E; S.P = base.P; S.W = base.W; S.K = base.K; S.O = base.O; }
  render(); restaurar(); if (U.conta) { U.conta = 0; abrir('acConta'); }
}
async function iniciar() {
  usar('downloads').then(x => { baixar = x; render(); }); usar('sample').then(x => { ia = x; render(); });
  addEventListener('banco-lento', () => { if (S.modo === 'carregando') main.innerHTML = '<p class="carga">Sem conexão com o banco. Continuo tentando.</p>'; });
  db = await usar('db'); if (!db) return decide();
  if (db.semAcesso) { $('nav').innerHTML = ''; return ACESSO.tela(main, db.semAcesso); }
  if (ACESSO.eu && primeira() === 'nada' && ACESSO.rota('manutencao') && location.hash !== '#conta') return location.replace('manutencao/'); // só tem a Manutenção
  if (ACESSO.campo()) { S.campo = 1; document.body.classList.add('campo'); } U.rota = primeira(); mudar();
  const chegou = { V: 0, T: 0 }, prazo = setTimeout(() => { S.lento = 1; if (S.modo === 'carregando') main.innerHTML = '<p class="carga">O banco de dados está demorando a responder. Continuo tentando.</p>'; render(); }, 10000);
  const ouvir = c => db.collection(COL[c]).onSnapshot(s => {
    // durante uma gravação em lote cada retorno já traz as mudanças locais
    base[c] = new Map(s.docs.map(d => [d.id, d.data()])); if (S.modo === 'real') { S[c] = base[c]; render(); }
    if (S.modo === 'exemplo' && base[c].size && !s.metadata.fromCache && !chegou[c]) { S.V = base.V; S.T = base.T; S.L = base.L; S.E = base.E; S.P = base.P; S.W = base.W; S.K = base.K; S.O = base.O; S.modo = 'real'; render(); }
    if (!s.metadata.fromCache || s.docs.length) chegou[c] = 1;
    if (chegou.V && chegou.T) { clearTimeout(prazo); S.lento = 0; decide(); }
  }, e => { clearTimeout(prazo); if (S.modo === 'carregando') main.innerHTML = `<p class="carga">${esc(erroTxt(e))} Recarregue a página para tentar de novo.</p>`; else { S.lento = 1; render(); } });
  ouvir('V'); ouvir('T');
  db.lavagens?.ouvir(m => { base.L = m; if (S.modo === 'real') { S.L = m; render(); } });
  db.equip?.ouvir(m => { base.E = m; if (S.modo === 'real') { S.E = m; render(); } });
  db.escala?.ouvir(m => { base.P = m; if (S.modo === 'real') { S.P = m; render(); } });
  db.escalaOp?.ouvir(m => { base.W = m; if (S.modo === 'real') { S.W = m; if (U.rota === 'oper') render(); } });
  db.estoque?.ouvir(m => { base.K = m; if (S.modo === 'real') { S.K = m; if (!S.campo || U.rota === 'estoque') render(); } });
  db.operac?.ouvir(m => { base.O = m; if (S.modo === 'real') { S.O = m; if (U.rota === 'operacional') render(); } });
  db.acid?.ouvir(() => { if (S.modo === 'real' && U.rota === 'acidentes') render(); });
  db.doc('config/geral').onSnapshot(s => { if (s.exists) { S.cfg = { ...CFG0, ...s.data() }; render(); } }, () => {});
}
{ const r = location.hash.slice(1); U.rota = (ROTAS[r] || r.startsWith('v-')) && ACESSO.rota(r) ? r : primeira(); }
pinta(); iniciar();
}

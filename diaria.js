// Operacional: escala diária da coleta. Monta, por data e turno, quem vai em cada setor e quem está fora, no modelo da folha impressa.
// Quem está de DSR só entra com justificativa e o nome de quem autorizou. As regras finais valem no banco (banco-escala-diaria.sql).
const SIT_DIA = { falta: ['Faltas', 'person_off'], atestado: ['Atestado', 'medical_information'], afastado: ['Afastado', 'personal_injury'], programada: ['Folgas programadas', 'event_available'], troca: ['', 'swap_horiz'], reclusao: ['Auxílio reclusão', 'gavel'], demitido: ['Demitidos', 'logout'], reserva: ['Reserva', 'hourglass_empty'], outros: ['Outros', 'more_horiz'] };

function moduloDiaria({ $, main, dlg, esc, ic, btn, inp, val, abrir, fechar, aviso, render, vazio, veics, ocupado, Erro, U, banco, rel, topo }) {
  const F = U.di = { data: hoje(), turno: 'Diurno' }, C = new Map(), RA = new Map(), real = () => S.modo === 'real' && banco()?.diaria, gestor = () => ACESSO.pode('diaria', 'gestao'), { quem, pedeQuem } = rel;
  const campoQuem = () => quem() ? '' : inp('lv-quem', 'Seu nome', '', { c: 'f6', h: 'Fica gravado neste aparelho e em cada alteração' }), pl = (n, a, b) => `${n} ${n === 1 ? a : b}`, chT = (d = F.data, t = F.turno) => `${d}|${t}`, nmT = k => k === 'troca' ? `Trabalhando no ${F.turno === 'Noturno' ? 'diurno' : 'noturno'}` : SIT_DIA[k][0];
  const motorista = f => /motorista/i.test(f || ''), funN = f => motorista(f) ? 'Motorista' : /hospitalar/i.test(f || '') ? 'Coletor hospitalar' : 'Coletor', copia = x => JSON.parse(JSON.stringify(x));

  // --- dados ---
  const resp = () => C.get(F.data), salva = (t = F.turno) => resp()?.escalas.find(x => x.turno === t);
  const nova = () => ({ v: 0, frentes: [], sit: {}, aut: {}, vagas: [] }), doBanco = x => x ? { v: x.versao, frentes: copia(x.frentes), sit: copia(x.sit), aut: copia(x.aut), vagas: [] } : nova();
  const guarda = () => { const k = chT(), r = RA.get(k); try { r?.suja ? localStorage.setItem('diaria-' + k, JSON.stringify(r)) : localStorage.removeItem('diaria-' + k); } catch {} };
  function rasc() { // o que está na tela; enquanto não é salvo, fica guardado no aparelho
    const k = chT(); let r = RA.get(k); if (r) return r;
    if (real()) try { const g = JSON.parse(localStorage.getItem('diaria-' + k)); if (g?.frentes) r = g; } catch {}
    r ||= doBanco(salva()); RA.set(k, r); return r;
  }
  let lendo = '', erro = 0;
  async function le(d = F.data) {
    const b = real(); if (!b) { if (!C.has(d)) C.set(d, { data: d, escalas: [], anteriores: {}, pessoas: [] }); return C.get(d); }
    if (lendo === d) return; lendo = d;
    try {
      const r = await b.ler(d), a = JSON.stringify(C.get(d)), e = erro; C.set(d, r); erro = 0;
      if (a !== JSON.stringify(r) || e) { for (const t of ['Diurno', 'Noturno']) { const q = RA.get(chT(d, t)); if (q && !q.suja) RA.delete(chT(d, t)); } if (U.rota === 'diaria' && d === F.data) render(); }
      return r;
    } catch { const e = erro; erro = 1; if (!e && U.rota === 'diaria') render(); } finally { if (lendo === d) lendo = ''; }
  }
  setInterval(() => { if (U.rota === 'diaria' && !document.hidden && real()) le(); }, 15000);
  // pessoas do dia: a escala DSR operacional, os coletores e motoristas do cadastro ainda sem grupo e os nomes já gravados na folha
  let _p, _k; function pes() {
    const W = S.W, k = [F.data, W.v, W.c.size, W.a.size].join(), R = resp(); if (_p && _k === k && _p.R === R) return _p; const m = new Map(), ix = new Map(); for (const a of W.a.values()) if (!a.anulado_em) ix.set(a.colaborador + a.data, a);
    for (const c of W.c.values()) { if (c.excluido || !c.matricula) continue; const x = diaEsc(c, F.data, ix), v = x.v || c.vig[0]; m.set(c.matricula, { m: c.matricula, nome: c.nome, fun: v.funcao, turno: v.turno, grupo: v.equipe, ativo: v.ativo, fora: x.k === 'F' ? 'DSR' : x.k === 'A' ? 'ausência' : '', aus: x.k === 'A' ? AUS_ESC[x.aj?.motivo] || 'Ausência' : '' }); }
    for (const p of R?.pessoas || []) if (!m.has(p.mat)) m.set(p.mat, { m: p.mat, nome: p.nome, fun: p.funcao, turno: '', grupo: '', ativo: true, fora: '' });
    for (const e of R?.escalas || []) for (const [i, n] of Object.entries(e.nomes || {})) if (!m.has(i)) m.set(i, { m: i, nome: n, fun: '', turno: '', grupo: '', ativo: false, fora: '' });
    m.R = R; _k = k; return _p = m;
  }
  const P = m => pes().get(m) || { m, nome: 'Matrícula ' + m, fun: '', turno: '', grupo: '', ativo: false, fora: '' }, cmp = (a, b) => motorista(b.fun) - motorista(a.fun) || a.nome.localeCompare(b.nome, 'pt-BR');
  const naSit = (r, k) => (r.sit[k] || []).map(x => k === 'outros' ? x.p : x);
  function lugares(r = rasc()) { const L = new Map(); for (const f of r.frentes) { if (f.mot) L.set(f.mot, { f, t: 'm' }); for (const c of f.col) L.set(c, { f, t: 'c' }); } for (const k of Object.keys(r.sit)) for (const m of naSit(r, k)) L.set(m, { k }); return L; }
  const onde = l => !l ? '' : l.f ? `Setor ${l.f.setor || 'sem nome'}` : nmT(l.k), trabalha = l => !!l && (!!l.f || l.k === 'reserva'), noOutro = m => { const o = salva(F.turno === 'Diurno' ? 'Noturno' : 'Diurno'), l = o && lugares(o).get(m); return trabalha(l) ? l : null; };
  const falta = (r, L = lugares(r)) => [...L].filter(([m, l]) => trabalha(l) && P(m).fora && !(r.aut[m]?.j && r.aut[m]?.a)).map(x => x[0]);

  // --- mudanças ---
  function muda(f) { const r = rasc(); f(r); r.suja = 1; const L = lugares(r); for (const m of Object.keys(r.aut)) if (!trabalha(L.get(m))) delete r.aut[m]; r.vagas = (r.vagas || []).filter(v => !L.has(v.m) && r.frentes.some(x => x.id === v.f)); guarda(); }
  function tira(r, m) { for (const f of r.frentes) { if (f.mot === m) f.mot = null; f.col = f.col.filter(c => c !== m); } for (const k of Object.keys(r.sit)) { r.sit[k] = r.sit[k].filter(x => (x.p || x) !== m); if (!r.sit[k].length) delete r.sit[k]; } }
  function poe(r, m, d, mot) { // d: {f, t} para um setor ou {k} para uma situação
    tira(r, m); if (d.k) return (r.sit[d.k] ||= []).push(d.k === 'outros' ? { p: m, m: mot } : m); const f = r.frentes.find(x => x.id === d.f); if (!f) return;
    if (d.t === 'm') f.mot = m; else f.col.push(m); const i = (r.vagas || []).findIndex(v => v.f === f.id && v.t === d.t); if (i >= 0) r.vagas.splice(i, 1);
  }

  // --- tela ---
  const kd = (i, n, v, s, c = '') => `<div class="in ${c}"><span class="nm">${ic(i)}${n}</span><b class="n">${v}</b><span class="sb">${esc(s)}</span></div>`;
  const pessoa = (m, r, o = {}) => { const p = P(m), a = r.aut[m], ex = o.x || (o.t === 'm' && p.fun && !motorista(p.fun) ? 'Coletor no cadastro' : ''); return `<button type="button" class="dip${p.fora && o.tr ? ' dsr' : ''}" data-a="diPes" data-m="${esc(m)}"><span><b>${esc(p.nome)}</b><small>${esc([m, ex, !p.ativo && 'Inativo'].filter(Boolean).join(' · '))}</small>${p.fora && o.tr ? `<small class="al">${ic(a ? 'verified_user' : 'warning')}${a ? `${esc(p.fora === 'DSR' ? 'DSR' : 'Ausência')}, autorizado por ${esc(a.a)}` : `Está de ${esc(p.fora)}. Falta a autorização`}</small>` : ''}</span></button>`; };
  const vagasDe = (r, f, t) => (r.vagas || []).filter(v => v.f === f.id && v.t === t).map(v => `<button type="button" class="dip vaga" data-a="diPoe" data-f="${esc(f.id)}" data-t="${t}"><span><b>Vaga aberta</b><small>${esc(P(v.m).nome)}: ${esc(v.x)}</small></span>${ic('person_add')}</button>`).join('');
  function cartaoF(f, r) {
    const cp = (k, n, l) => `<label>${n}<input id="di-${k}-${esc(f.id)}" data-f="${esc(f.id)}" data-k="${k}" value="${esc(f[k] || '')}" maxlength="${k === 'setor' ? 40 : 20}" autocomplete="off"${l ? ` list="${l}"` : ''}></label>`, rep = f.veiculo && r.frentes.find(x => x !== f && x.veiculo?.toUpperCase() === f.veiculo.toUpperCase());
    return `<section class="card dif"><header>${cp('setor', 'Setor')}<button type="button" class="ib" data-a="diDelF" data-f="${esc(f.id)}" aria-label="Tirar o setor ${esc(f.setor)}">${ic('delete')}</button></header><div class="div2">${cp('veiculo', 'Veículo', 'di-vs')}${cp('subst', 'Substituição', 'di-vs')}</div>${rep ? `<p class="dia">${ic('info')}Mesmo veículo do setor ${esc(rep.setor || 'sem nome')}</p>` : ''}
      <h3>Motorista</h3>${f.mot ? pessoa(f.mot, r, { tr: 1, t: 'm' }) : vagasDe(r, f, 'm') || `<button type="button" class="dip ad" data-a="diPoe" data-f="${esc(f.id)}" data-t="m">${ic('person_add')}Escolher motorista</button>`}
      <h3>Coletores <span class="mut">${f.col.length}</span></h3>${f.col.map(m => pessoa(m, r, { tr: 1, t: 'c' })).join('')}${vagasDe(r, f, 'c')}<button type="button" class="dip ad" data-a="diPoe" data-f="${esc(f.id)}" data-t="c">${ic('group_add')}Adicionar coletores</button></section>`;
  }
  const ab1 = k => (F[k] ?? innerWidth > 760) ? ' open' : '';
  const lista = (tit, i, L, r, o = {}) => `<section class="card dis"><header><h2>${ic(i)}${esc(tit)} <span class="mut">${L.length}</span></h2>${o.k ? `<button type="button" class="ib" data-a="diPoe" data-k="${o.k}" aria-label="Adicionar em ${esc(tit)}">${ic('person_add')}</button>` : ''}</header>${L.length ? L.map(m => pessoa(m, r, { tr: o.k === 'reserva', x: o.x?.(m) })).join('') : `<p class="mut">${o.v || 'Ninguém.'}</p>`}</section>`;
  function conta(r = rasc()) {
    const L = lugares(r), T = [...pes().values()].filter(p => p.ativo && p.turno === F.turno), dsr = T.filter(p => p.fora === 'DSR' && !L.has(p.m)).sort(cmp), aus = T.filter(p => p.fora === 'ausência' && !L.has(p.m)).sort(cmp), sobra = T.filter(p => !p.fora && !L.has(p.m) && !noOutro(p.m)).sort(cmp), sem = [...pes().values()].filter(p => p.ativo && !p.turno && !L.has(p.m) && !noOutro(p.m)).sort(cmp);
    return { L, dsr, aus, sobra, sem, mot: r.frentes.filter(f => f.mot).length, col: r.frentes.reduce((a, f) => a + f.col.length, 0), fora: [...L.values()].filter(l => l.k && l.k !== 'reserva').length };
  }
  function tela() {
    if (S.modo === 'real' && banco() && !banco().diaria) return topo('diaria') + `<div class="band">${vazio('today', 'Escala diária indisponível neste endereço', 'Este módulo usa o banco próprio do sistema. Abra pelo link de acesso.')}</div>`;
    if (!resp()) le(); const carr = !resp(), r = carr ? nova() : rasc(), n = conta(r), s = salva(), grs = [...new Set([...pes().values()].filter(p => p.ativo && p.fora === 'DSR' && p.turno === F.turno).map(p => p.grupo))].sort(), mudou = r.suja && s && s.versao !== r.v || r.suja && !s && r.v, ant = resp()?.anteriores?.[F.turno], fer = feriado(F.data), tem = r.frentes.length || Object.keys(r.sit).length;
    const vs = veics().map(v => v.frota || v.placa).filter(Boolean).sort();
    return topo('diaria') + `<div class="band hero"><div class="topo"><div>${!S.campo ? '' : `<div class="row" style="margin-bottom:8px">${btn('ir', 'arrow_back', 'Inspeção de pneus', 'ton', { r: 'painel' })}</div>`}<h1>Escala diária operacional</h1><p class="mut" style="margin-top:6px">${esc(DSL[dow(F.data)][0].toUpperCase() + DSL[dow(F.data)].slice(1))}${fer ? `, feriado (${esc(fer)})` : ''}. ${grs.length ? `Em DSR: ${esc(grs.length > 6 ? 'todos os grupos' : grs.join(' e '))}` : 'Nenhum grupo em DSR'}</p></div><div class="row">${s ? btn('diPdf', 'picture_as_pdf', 'Imprimir PDF', 'ton') : ''}${s && gestor() ? btn('diHist', 'history', 'Histórico', 'ton') : ''}${btn('diNovaF', 'add', 'Novo setor', 'yel gr1')}</div></div>
      <div class="row fil dinv"><button type="button" class="ib" data-a="diAnda" data-n="-1" aria-label="Dia anterior">${ic('chevron_left')}</button><input type="date" id="di-data" value="${F.data}" aria-label="Data"><button type="button" class="ib" data-a="diAnda" data-n="1" aria-label="Próximo dia">${ic('chevron_right')}</button>${F.data === hoje() ? '' : btn('diHoje', 'today', 'Hoje', 'ton')}<div class="seg" role="group" aria-label="Turno">${['Diurno', 'Noturno'].map(t => `<button type="button" data-a="diTurno" data-t="${t}" aria-pressed="${t === F.turno}">${t}</button>`).join('')}</div></div></div>
    <div class="band pnl" id="di">${erro ? '<p class="err" role="alert">Sem conexão com o banco. O que você montar fica guardado neste aparelho; salve quando o sinal voltar.</p>' : ''}${carr ? erro ? '' : '<p class="carga">Abrindo a escala do dia…</p>' : `
      ${mudou ? `<div class="card diw"><p>${ic('sync_problem')}<span><b>Outra pessoa salvou esta escala enquanto você montava.</b> Para continuar, abra a versão salva. O que você mudou e não salvou será descartado.</span></p>${btn('diDesc', 'refresh', 'Abrir a versão salva', 'ton')}</div>` : ''}
      <div class="ins esk">${kd('signpost', 'Setores', r.frentes.length, s ? `Salva por ${s.alterado_por.split(' ')[0]}` : 'Ainda não salva')}${kd('local_shipping', 'Motoristas', n.mot, r.frentes.length - n.mot ? pl(r.frentes.length - n.mot, 'setor sem motorista', 'setores sem motorista') : 'Escalados')}${kd('groups', 'Coletores', n.col, 'Escalados')}${kd('weekend', 'Em DSR', n.dsr.length, Object.keys(r.aut).length ? `${Object.keys(r.aut).length} com autorização` : grs.length > 2 ? 'Todos os grupos' : grs.join(', ') || 'Ninguém')}${kd('person_off', 'Fora', n.fora + n.aus.length, 'Faltas, atestados e outros')}${kd('person_search', 'Falta definir', n.sobra.length, n.sobra.length ? 'Sem lugar na escala' : 'Todos têm lugar', n.sobra.length && tem ? 'crit' : '')}</div>
      ${tem ? '' : `<section class="card">${vazio('today', `Escala do turno ${F.turno.toLowerCase()} ainda não montada`, ant ? `Comece pela última, de ${dbr(ant)}. Quem está de DSR sai da equipe, e a vaga fica marcada para você preencher.` : 'Crie o primeiro setor. Nos próximos dias, dá para partir desta escala.', (ant ? btn('diCopia', 'content_copy', `Usar a escala de ${dbr(ant).slice(0, 5)}`) : '') + btn('diNovaF', 'add', 'Novo setor', ant ? 'ton' : ''))}</section>`}
      <div class="dig">${r.frentes.map(f => cartaoF(f, r)).join('')}</div><datalist id="di-vs">${vs.map(v => `<option value="${esc(v)}">`).join('')}</datalist>
      ${n.sobra.length ? `<details class="card dil"${ab1('sobra')} id="di-sobra"><summary>${ic('person_search')}<b>Falta definir</b> <span class="mut">${n.sobra.length}</span></summary><p class="mut sm">Pessoas do turno ${F.turno.toLowerCase()} que trabalham neste dia e ainda não têm lugar. Toque no nome para escolher.</p><div>${n.sobra.map(p => pessoa(p.m, r, { x: `${funN(p.fun)}, ${p.grupo}` })).join('')}</div></details>` : ''}
      ${n.sem.length ? `<details class="card dil"${F.sem ? ' open' : ''} id="di-sem"><summary>${ic('help')}<b>Sem grupo na escala DSR</b> <span class="mut">${n.sem.length}</span></summary><p class="mut sm">Estão no cadastro de funcionários, mas não na Escala DSR Operacional. Para eles, o sistema não sabe o dia do DSR.</p><div>${n.sem.map(p => pessoa(p.m, r, { x: funN(p.fun) })).join('')}</div></details>` : ''}
      <h2 class="dit">Quem não está nos setores</h2><div class="chips">${Object.keys(SIT_DIA).filter(k => !r.sit[k]).map(k => btn('diPoe', SIT_DIA[k][1], nmT(k), 'ton', { k })).join('')}</div>
      ${n.dsr.length ? `<details class="card dil"${ab1('dsr')} id="di-dsr"><summary>${ic('weekend')}<b>Folgas DSR</b> <span class="mut">${n.dsr.length}</span></summary><div>${n.dsr.map(p => pessoa(p.m, r, { x: `${funN(p.fun)}, ${p.grupo}` })).join('')}</div></details>` : ''}<div class="dig">${n.aus.length ? lista('Ausências da escala DSR', 'event_busy', n.aus.map(p => p.m), r, { x: m => P(m).aus }) : ''}${Object.keys(SIT_DIA).filter(k => r.sit[k]).map(k => lista(nmT(k), SIT_DIA[k][1], naSit(r, k), r, { k, x: k === 'outros' ? m => r.sit.outros.find(x => x.p === m)?.m : null })).join('')}</div>`}
      <div class="dib" id="di-bar"${r.suja ? '' : ' hidden'}><span>${ic('edit_note')}<b>Alterações não salvas</b></span>${btn('diDesc', '', 'Descartar', 'txt')}${btn('diSalva', 'save', 'Salvar escala')}</div></div>`;
  }

  // --- escolher pessoas ---
  const autHtml = () => `<div class="f6 diw" id="di-aut" hidden><p>${ic('warning')}<span id="di-aut-t"></span></p><div class="cp"><label class="f6">Justificativa<textarea id="di-j" rows="2" maxlength="500"></textarea></label>${inp('di-a', 'Nome de quem autorizou', '', { c: 'f6' })}</div></div>`;
  const vaiTrab = d => d.f || d.k === 'reserva';
  function pintaAut(M, d) { const D = vaiTrab(d) ? M.filter(m => P(m).fora && !rasc().aut[m]) : []; $('di-aut').hidden = !D.length; if (D.length) $('di-aut-t').innerHTML = `<b>${D.length > 1 ? `${D.length} pessoas não deveriam` : `${esc(P(D[0]).nome)} não deveria`} trabalhar neste dia.</b> ${D.map(m => `${D.length > 1 ? esc(P(m).nome) + ': ' : 'Está de '}${esc(P(m).fora)}${P(m).grupo ? ` (${esc(P(m).grupo)})` : ''}`).join('; ')}. Para escalar mesmo assim, informe a justificativa e quem autorizou.`; return D; }
  function leAut(D) { if (!D.length) return null; const j = val('di-j'), a = val('di-a'); if (j.length < 5) throw new Erro('Escreva a justificativa com pelo menos 5 letras.'); if (a.length < 3) throw new Erro('Informe o nome de quem autorizou.'); return { j, a }; }
  function checaOutro(M, d) { if (vaiTrab(d)) for (const m of M) { const o = noOutro(m); if (o) throw new Erro(`${P(m).nome} já está na escala do outro turno deste dia (${onde(o)}).`); } }
  const leMot = d => { if (d.k !== 'outros') return ''; const x = val('di-mot'); if (x.length < 3) throw new Erro('Escreva o motivo.'); return x; }, campoMot = `<label class="f6" id="di-mot-l">Motivo<input id="di-mot" maxlength="120" autocomplete="off"></label>`;
  function aplica(M, d) { const D = pintaAut(M, d), au = leAut(D), mo = leMot(d); checaOutro(M, d); muda(r => { for (const m of M) { poe(r, m, d, mo); if (D.includes(m)) r.aut[m] = au; } }); fechar(); render(); }
  const formularios = {
    diPoe: ({ f, t, k }) => {
      const r = rasc(), d = k ? { k } : { f, t }, fr = r.frentes.find(x => x.id === f), L = lugares(r), um = t === 'm', G = { a: [], s: [], o: [], d: [], j: [] };
      for (const p of [...pes().values()].filter(p => p.ativo).sort(um ? cmp : (a, b) => motorista(a.fun) - motorista(b.fun) || a.nome.localeCompare(b.nome, 'pt-BR'))) { const l = L.get(p.m); if (l && (k ? l.k === k : l.f === fr && l.t === t)) continue; (l || noOutro(p.m) ? G.j : p.fora ? p.turno === F.turno ? G.d : G.o : !p.turno ? G.s : p.turno === F.turno ? G.a : G.o).push(p); }
      const lin = p => { const l = L.get(p.m), o = !l && noOutro(p.m); return `<label class="dio" data-q="${esc(chave(p.nome + ' ' + p.m))}"><input type="${um ? 'radio' : 'checkbox'}" name="di-p" value="${esc(p.m)}"><span><b>${esc(p.nome)}</b><small>${esc([p.m, funN(p.fun), p.grupo && `${p.grupo}${p.turno !== F.turno ? `, ${p.turno.toLowerCase()}` : ''}`, l ? onde(l) : o ? `Outro turno: ${onde(o)}` : ''].filter(Boolean).join(' · '))}</small></span>${p.fora ? `<i class="ds">${p.fora === 'DSR' ? 'DSR' : 'Ausente'}</i>` : ''}</label>`; };
      return { tit: k ? nmT(k) : `Setor ${fr.setor || 'sem nome'}: ${um ? 'motorista' : 'coletores'}`, ok: um ? 'Escalar motorista' : 'Adicionar', corpo: `<label class="busca" style="display:block">${ic('search')}<input id="di-q" type="search" placeholder="Nome ou matrícula" aria-label="Buscar pessoa" autocomplete="off"></label><div class="diz">${[['a', 'Disponíveis'], ['s', 'Sem grupo na escala DSR'], ['d', 'De folga neste dia (precisa de autorização)'], ['j', 'Já têm lugar (mudam para cá)'], ['o', `Turno ${F.turno === 'Diurno' ? 'noturno' : 'diurno'}`]].map(([g, n]) => G[g].length ? `<fieldset><legend>${n} <span class="mut">${G[g].length}</span></legend>${G[g].map(lin).join('')}</fieldset>` : '').join('')}</div><div class="cp">${k === 'outros' ? campoMot : ''}${autHtml()}</div>`,
        pronto: () => { const sel = () => [...dlg.querySelectorAll('[name=di-p]:checked')].map(x => x.value); dlg.querySelector('.diz').onchange = () => { const M = sel(), D = pintaAut(M, d); if (!um) $('fok').textContent = M.length ? `Adicionar ${M.length}` : 'Adicionar'; if (D.length) $('di-aut').scrollIntoView({ block: 'nearest' }); }; $('di-q').oninput = () => { const q = val('di-q').split(/\s+/).map(chave).filter(Boolean); dlg.querySelectorAll('.dio').forEach(x => x.hidden = !q.every(w => x.dataset.q.includes(w))); dlg.querySelectorAll('.diz fieldset').forEach(x => x.hidden = !x.querySelector('.dio:not([hidden])')); }; if (matchMedia('(hover:hover)').matches) $('di-q').focus(); },
        envia: () => { const M = [...dlg.querySelectorAll('[name=di-p]:checked')].map(x => x.value); if (!M.length) throw new Erro('Escolha pelo menos uma pessoa.'); aplica(M, d); } };
    },
    diPes: ({ m }) => {
      const p = P(m), r = rasc(), l = lugares(r).get(m), at = !l ? '' : l.f ? `f|${l.f.id}|${l.t}` : `k|${l.k}`, a = r.aut[m], o = (v, n) => `<option value="${esc(v)}"${v === at ? ' selected' : ''}>${esc(n)}</option>`, dest = () => { const [x, y, z] = val('di-dest').split('|'); return x === 'f' ? { f: y, t: z } : x === 'k' ? { k: y } : {}; };
      return { tit: p.nome, ok: 'Confirmar', corpo: `<div class="efi"><div><span class="mut sm">Matrícula</span><b>${esc(m)}</b></div><div><span class="mut sm">Função</span><b>${esc(funN(p.fun))}</b></div><div><span class="mut sm">Grupo</span><b>${esc(p.grupo ? `${p.turno} · ${p.grupo}` : 'Sem grupo')}</b></div><div><span class="mut sm">Neste dia</span><b>${esc(p.fora === 'DSR' ? 'De DSR' : p.fora ? 'Ausente' : 'Trabalha')}</b></div></div>${a && p.fora ? `<div class="diw"><p>${ic('verified_user')}<span><b>Autorizado por ${esc(a.a)}.</b> ${esc(a.j)}${a.por ? ` <span class="mut">Lançado por ${esc(a.por)}, ${new Date(a.quando).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' })}</span>` : ''}</span></p></div>` : ''}
        <div class="cp"><label class="f6">Lugar na escala<select id="di-dest">${o('', p.fora === 'DSR' ? 'Nenhum, fica de DSR' : 'Nenhum')}${r.frentes.length ? `<optgroup label="Setores">${r.frentes.map(f => { const n = `Setor ${f.setor || 'sem nome'}`; return o(`f|${f.id}|m`, `${n}: motorista${f.mot && f.mot !== m ? ` (no lugar de ${P(f.mot).nome.split(' ')[0]})` : ''}`) + o(`f|${f.id}|c`, `${n}: coletor`); }).join('')}</optgroup>` : ''}<optgroup label="Fora dos setores">${Object.keys(SIT_DIA).map(k => o('k|' + k, nmT(k))).join('')}</optgroup></select></label>${campoMot}${autHtml()}</div>`,
        pronto: () => { if (l?.k === 'outros') $('di-mot').value = r.sit.outros.find(x => x.p === m)?.m || ''; const f = () => { const d = dest(); $('di-mot-l').hidden = d.k !== 'outros'; pintaAut([m], d); }; $('di-dest').onchange = f; f(); },
        envia: () => { const d = dest(); if (val('di-dest')) { if (d.f && d.t === l?.t && d.f === l?.f?.id && (!p.fora || a)) return fechar(); return aplica([m], d); } muda(r => tira(r, m)); fechar(); render(); } };
    },
    diAut: () => { const r = rasc(), M = falta(r); return { tit: 'Falta a autorização', ok: 'Autorizar e salvar', corpo: `<div class="cp">${autHtml()}</div>`, pronto: () => pintaAut(M, { k: 'reserva' }), envia: () => { const au = leAut(M); muda(r => { for (const m of M) r.aut[m] = au; }); fechar(); render(); salvar(); } }; },
    diQuem: () => ({ tit: 'Quem está montando a escala?', ok: 'Salvar escala', corpo: `<div class="cp">${campoQuem()}</div>`, envia: () => { pedeQuem(); fechar(); salvar(); } }),
    diHist: () => ({ tit: `Histórico: ${dbr(F.data)}, ${F.turno.toLowerCase()}`, corpo: '<div id="di-h"><p class="mut">Lendo o histórico…</p></div>', pronto: () => real()?.historico(F.data, F.turno).then(H => { if ($('di-h')) $('di-h').innerHTML = historico(H); }, () => { if ($('di-h')) $('di-h').textContent = 'Não foi possível ler o histórico. Confira o sinal.'; }) }),
  };
  function historico(H) {
    let an = new Map(), aa = {}; return H.map((h, i) => { const L = lugares(h.dados), nm = m => h.dados.nomes?.[m] || P(m).nome, tx = l => onde(l) + (l?.t === 'm' ? ' (motorista)' : ''), R = []; for (const m of new Set([...an.keys(), ...L.keys()])) { const a = an.has(m) ? tx(an.get(m)) : '', b = L.has(m) ? tx(L.get(m)) : ''; if (a !== b) R.push(`${nm(m)}: ${a ? a + ' → ' : ''}${b || 'sem lugar'}`); }
      const A = Object.entries(h.dados.aut || {}).filter(([m, x]) => JSON.stringify(aa[m]) !== JSON.stringify(x)).map(([m, x]) => `<li><b>${esc(nm(m))}</b>, ${esc(x.m)}: ${esc(x.j)}. Autorizado por ${esc(x.a)}</li>`); an = L; aa = h.dados.aut || {};
      return `<details class="dih"${i === H.length - 1 ? ' open' : ''}><summary><b>${new Date(h.quando).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' })}</b> ${esc(h.por)} <span class="mut">${i ? pl(R.length, 'pessoa mudou', 'pessoas mudaram') : `montou a escala, ${pl(L.size, 'pessoa', 'pessoas')}`}</span></summary>${A.length ? `<p><b>Autorizações</b></p><ul>${A.join('')}</ul>` : ''}${R.length ? `<ul>${R.map(x => `<li>${esc(x)}</li>`).join('')}</ul>` : '<p class="mut">Só mudaram setores ou veículos.</p>'}</details>`; }).reverse().join('') || '<p class="mut">Nada registrado.</p>';
  }

  // --- salvar ---
  const MSG = { chave: 'O link de acesso não vale mais.', usuario: 'Informe seu nome.', dados: 'Algum campo não foi aceito. Confira os setores.', data: 'Data fora do período aceito.', setor: 'Há um setor sem nome. Preencha o campo Setor.', motivo: 'Preencha o motivo de quem está em Outros.' };
  let grava = 0;
  async function salvar() {
    if (grava) return; const r = rasc(), k = chT(), d = F.data, t = F.turno; if (r.frentes.some(f => !f.setor?.trim())) { const f = r.frentes.find(f => !f.setor?.trim()); aviso(MSG.setor); return $('di-setor-' + f.id)?.focus(); }
    if (!quem()) return abrir('diQuem'); if (falta(r).length) return abrir('diAut');
    grava = 1; const b = main.querySelector('[data-a=diSalva]'); if (b) b.disabled = true; const foto = JSON.stringify(r);
    try {
      const dados = { frentes: r.frentes.map(({ id, setor, veiculo, subst, mot, col }) => ({ id, setor, veiculo, subst, mot, col })), sit: r.sit, aut: r.aut }; let x;
      if (real()) x = await real().gravar(d, t, r.v, dados, quem()); else x = { data: d, turno: t, versao: r.v + 1, ...copia(dados), nomes: {}, alterado_por: quem() };
      const R = C.get(d); C.set(d, { ...R, escalas: [...R.escalas.filter(e => e.turno !== t), x] });
      if (JSON.stringify(RA.get(k)) === foto) { RA.delete(k); try { localStorage.removeItem('diaria-' + k); } catch {} } else RA.get(k).v = x.versao; // continuou mexendo enquanto salvava
      aviso('Escala salva.');
    } catch (e) {
      const q = e.r || {}, n = q.pessoa && P(q.pessoa).nome; if (q.erro === 'versao') { await le(d); aviso('Outra pessoa salvou esta escala antes. Veja o aviso no topo.'); }
      else if (q.erro === 'dsr') { aviso(`De folga ou ausente, sem autorização: ${q.pessoas.map(p => p.nome).join(', ')}. A escala DSR mudou; atualize a página.`); }
      else aviso(q.erro === 'repetida' ? `${n} está em dois lugares da escala.` : q.erro === 'outro_turno' ? `${n} já está na escala do outro turno deste dia.` : q.erro === 'pessoa' ? `${n} não está ativo no cadastro. Tire da escala para salvar.` : MSG[q.erro] || 'Não foi possível salvar. Confira o sinal; o que você montou está guardado neste aparelho.');
    } finally { grava = 0; render(); }
  }
  async function copiar() {
    const de = resp()?.anteriores?.[F.turno], d = F.data; if (!de) return; const r0 = real() ? await real().ler(de).catch(() => null) : C.get(de), x = r0?.escalas.find(e => e.turno === F.turno); if (d !== F.data) return; if (!x) return aviso('Não foi possível ler a escala anterior. Confira o sinal.');
    muda(r => { const v = [], ok = (m, f, t) => { const p = P(m), o = noOutro(m), y = !p.ativo ? 'não está mais ativo' : p.fora === 'DSR' ? 'de DSR neste dia' : p.fora ? 'ausente' : o ? 'está no outro turno' : ''; if (y && f) v.push({ f: f.id, t, m, x: y }); return !y; };
      r.frentes = copia(x.frentes); for (const f of r.frentes) { if (f.mot && !ok(f.mot, f, 'm')) f.mot = null; f.col = f.col.filter(m => ok(m, f, 'c')); } r.sit = {}; r.aut = {};
      const L = lugares(r); for (const k of ['afastado', 'reclusao']) { const M = (x.sit[k] || []).filter(m => P(m).ativo && !L.has(m)); if (M.length) r.sit[k] = M; } r.vagas = v; });
    const n = rasc().vagas.length; aviso(n ? `Equipes copiadas. ${pl(n, 'vaga aberta', 'vagas abertas')} para preencher.` : 'Equipes copiadas.'); render();
  }

  // --- folha impressa, no modelo IT-CL-01-IMP-02-REG3 ---
  async function pdf() {
    const s = salva(), r = doBanco(s), n = conta(r), J = await rel.jspdf(), d = new J({ unit: 'mm', format: 'a4' }), t = rel.lt, W = 63.4, X = [8, 73.3, 138.6], nome = m => s.nomes?.[m] || P(m).nome, de = L => L.map(m => [nome(m), m]), au = k => n.aus.filter(p => (p.aus === 'Falta' ? 'falta' : p.aus === 'Atestado' ? 'atestado' : 'outros') === k);
    const blF = r.frentes.map(f => ({ f, R: de(f.col), min: 4 })), blS = [['FALTAS', [...de(naSit(r, 'falta')), ...de(au('falta').map(p => p.m))]], ['FOLGAS DSR', de(n.dsr.map(p => p.m))], ['ATESTADO', [...de(naSit(r, 'atestado')), ...de(au('atestado').map(p => p.m))]], ['AFASTADO', de(naSit(r, 'afastado'))], ['FOLGAS PROGRAMADAS', de(naSit(r, 'programada'))], [F.turno === 'Noturno' ? 'DIA' : 'NOITE', de(naSit(r, 'troca'))], ['AUXÍLIO RECLUSÃO', de(naSit(r, 'reclusao'))], ['DEMITIDOS', de(naSit(r, 'demitido'))], ['RESERVA', de(naSit(r, 'reserva'))]].map(([tit, R]) => ({ tit, R, min: 2 }));
    const out = [...(r.sit.outros || []).map(x => [x.m, nome(x.p), x.p]), ...au('outros').map(p => [p.aus, p.nome, p.m])], A = Object.entries(r.aut), nl = b => (b.f ? 5 : 2) + Math.max(b.min, b.R.length), filas = [blF, blS].map(B => Array.from({ length: Math.ceil(B.length / 3) }, (_, i) => B.slice(i * 3, i * 3 + 3))), G = 1.8;
    const alt = h => 33 + filas.flat().reduce((a, q) => a + Math.max(...q.map(nl)) * h + G, 0) + (2 + Math.max(1, out.length)) * h + (A.length ? (3 + A.length) * h : 0) + 8; let h = 4.2; while (h > 3.3 && alt(h) > 290) h -= .1; let y = 0; const fs = Math.min(7, h * 1.75);
    const cab = () => { d.setDrawColor(150).setLineWidth(.15).setFillColor(226, 230, 226).rect(8, 7, 194, 13, 'FD').setFillColor(40, 78, 41).rect(8, 7, 46, 13, 'F'); rel.logo(d, 11, 8.6, 38); d.setTextColor(20).setFont('helvetica', 'bold').setFontSize(12).text(t('ESCALA DIÁRIA DA COLETA'), 122, 15.2, { align: 'center' }).setFontSize(8).text(t(`DATA: ${dbr(F.data)}`), 8, 24.5).text('UNIDADE: BETIM', 62, 24.5).text(`TURNO: ${F.turno.toUpperCase()}`, 104, 24.5); y = 28; };
    const pag = q => { if (y + q > 288) { d.addPage(); cab(); } }, cor = (x, w, yy) => d.setFillColor(226, 230, 226).rect(x, yy, w, h, 'F'), txt = (s, x, yy, w, o = {}) => { d.setFont('helvetica', o.b ? 'bold' : 'normal'); let f = fs, z = t(s || ''); d.setFontSize(f); while (f > 3.8 && d.getTextWidth(z) > w) d.setFontSize(f -= .2); d.text(z || ' ', o.c ? x + w / 2 : x, yy + h * .72, o.c ? { align: 'center' } : {}); };
    const bloco = (b, x, alto) => { let yy = y; const I = 47.5, lin = () => { yy += h; d.line(x, yy, x + W, yy); }; d.setDrawColor(150).setLineWidth(.12);
      if (b.f) { const f = b.f, L3 = (a, m, v, o = {}) => { txt(a, x + 1, yy, 17, { b: 1 }); txt(m, x + 17, yy, 30, o); txt(v, x + I, yy, W - I, { c: 1, b: o.vb }); lin(); }; txt('SETOR', x + 1, yy, 17, { b: 1 }); txt(f.setor, x + 18, yy, W - 19, { c: 1, b: 1 }); lin(); L3('VEÍCULO', 'ESCALA', f.veiculo, { b: 1, vb: 1 }); L3('', 'SUBSTITUIÇÃO', f.subst || '#', { b: 1 }); L3('MOTORISTA', f.mot ? nome(f.mot) : '', f.mot || ''); }
      else { cor(x, W, yy); txt(b.tit, x, yy, W, { c: 1, b: 1 }); lin(); }
      cor(x, W, yy); txt(b.f ? 'COLETORES' : 'COLETORES / MOTORISTAS', x, yy, I, { c: 1, b: 1 }); txt('ID', x + I, yy, W - I, { c: 1, b: 1 }); lin(); const y0 = yy;
      for (const [a, m] of b.R) { txt(a, x + 1, yy, I - 2, { c: 1 }); txt(m, x + I, yy, W - I, { c: 1 }); lin(); } const fim = y + alto * h; if (fim - yy > h * .6) d.setDrawColor(90).line(x, yy, x + W, fim).setDrawColor(150); d.line(x + I, b.f ? y + h : y0 - h, x + I, fim); d.rect(x, y, W, alto * h); };
    cab(); for (const q of filas.flat()) { const alto = Math.max(...q.map(nl)); pag(alto * h); q.forEach((b, i) => bloco(b, X[i], alto)); y += alto * h + G; }
    const tab = (tits, ws, R, tit) => { pag((R.length + 2) * h); if (tit) { cor(8, 194, y); txt(tit, 8, y, 194, { c: 1, b: 1 }); y += h; } const y0 = tit ? y - h : y; cor(8, 194, y); let x = 8; tits.forEach((q, i) => { txt(q, x + 1, y, ws[i] - 2, { c: 1, b: 1 }); x += ws[i]; }); y += h; for (const l of R.length ? R : [tits.map(() => '')]) { x = 8; l.forEach((q, i) => { txt(q, x + 1, y, ws[i] - 2, { c: i !== 0 || !tit }); x += ws[i]; }); y += h; d.line(8, y, 202, y); } d.rect(8, y0, 194, y - y0); y += G; };
    tab(['OUTROS: MOTIVO', 'COLETORES / MOTORISTAS', 'ID'], [84, 84, 26], out);
    if (A.length) tab(['COLABORADOR', 'ID', 'JUSTIFICATIVA', 'AUTORIZADO POR'], [62, 16, 74, 42], A.map(([m, a]) => [nome(m), m, a.j, a.a]), 'TRABALHO EM DIA DE DSR OU AUSÊNCIA, COM AUTORIZAÇÃO');
    const np = d.getNumberOfPages(); for (let i = 1; i <= np; i++) { d.setPage(i); d.setFont('helvetica', 'normal').setFontSize(6).setTextColor(110).text('IT-CL-01-IMP-02-REG3', 8, 293).text(t(`Salva por ${s.alterado_por} em ${new Date(s.alterado || Date.now()).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' })}${np > 1 ? `. Página ${i} de ${np}` : ''}`), 202, 293, { align: 'right' }); } return d.output('blob');
  }

  // --- ações ---
  const vai = f => { f(); if (!resp()) le(); else if (real()) le(); render(); }, ab = (n, ...k) => d => abrir(n, Object.fromEntries(k.map(x => [x, d[x]])));
  const acoes = {
    diAnda: d => vai(() => F.data = maisDias(F.data, +d.n)), diHoje: () => vai(() => F.data = hoje()), diTurno: d => vai(() => F.turno = d.t), diPoe: ab('diPoe', 'f', 't', 'k'), diPes: ab('diPes', 'm'), diHist: ab('diHist'), diSalva: () => salvar(), diCopia: () => copiar(),
    diNovaF: () => { if (!resp()) return; const id = uid('s'); muda(r => r.frentes.push({ id, setor: '', veiculo: '', subst: '', mot: null, col: [] })); render(); requestAnimationFrame(() => requestAnimationFrame(() => { const e = $('di-setor-' + id); e?.focus(); e?.closest('.card').scrollIntoView({ block: 'center' }); })); },
    diDelF: d => { const antes = copia(rasc()), k = chT(); muda(r => r.frentes = r.frentes.filter(f => f.id !== d.f)); aviso('Setor tirado da escala.', () => { RA.set(k, antes); if (chT() === k) guarda(); render(); }); render(); },
    diDesc: () => { const k = chT(), antes = RA.get(k); RA.delete(k); try { localStorage.removeItem('diaria-' + k); } catch {} aviso('Alterações descartadas.', () => { RA.set(k, { ...antes, v: salva()?.versao || 0 }); if (chT() === k) guarda(); render(); }); render(); },
    diPdf: () => { if (rasc().suja) return aviso('Salve a escala antes de imprimir.'); rel.baixaArq(`escala-diaria-${F.data}-${F.turno.toLowerCase()}.pdf`, pdf); },
  };
  main.addEventListener('input', e => { const { f, k } = e.target.dataset; if (U.rota !== 'diaria' || !f || !k) return; muda(r => { const x = r.frentes.find(x => x.id === f); if (x) x[k] = e.target.value; }); $('di-bar').hidden = false; });
  main.addEventListener('change', e => { if (e.target.id === 'di-data' && e.target.value) vai(() => F.data = e.target.value); });
  main.addEventListener('toggle', e => { const k = /^di-(sem|sobra|dsr)$/.exec(e.target.id)?.[1]; if (k && e.target.isConnected) F[k] = e.target.open; }, true);
  const pronto = () => { const a = main.querySelector('.sub [aria-current]'), n = a?.parentNode; if (n) n.scrollLeft = a.offsetLeft - n.offsetLeft - (n.clientWidth - a.offsetWidth) / 2; };
  return { tela, acoes, formularios, pronto };
}

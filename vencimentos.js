// Vencimentos: tudo o que tem prazo em uma tela, com o que já venceu primeiro. A lista e os prazos vêm do banco (banco-vencimentos.sql).
// CNH e CA são lançados aqui; cronotacógrafo e calibração, em Controle de equipamentos de medição; a revisão preventiva, na Manutenção.
function moduloVencimentos({ $, main, esc, ic, btn, tag, inp, val, abrir, fechar, aviso, render, vazio, ocupado, Erro, U, banco, rel }) {
  const G = { cnh: ['CNH', 'badge'], crono: ['Cronotacógrafo', 'timer'], ca: ['CA de EPI', 'verified_user'], calib: ['Calibração', 'speed'], prev: ['Revisão preventiva', 'event_repeat'], doc: ['Documentos do veículo', 'description'] };
  const F = U.vc = { g: '', q: '', s: '' }, real = () => S.modo === 'real' && banco()?.dia, pl = (n, a, b) => `${num(n)} ${n === 1 ? a : b}`, ORD = { vencido: 0, perto: 1, sem: 2, ok: 3 }, CAT = ['A', 'B', 'C', 'D', 'E', 'AB', 'AC', 'AD', 'AE'];
  let R = null, erro = 0, lendo = 0, quando = 0;
  async function le() {
    const b = real(); if (!b || lendo || !ACESSO.rota('venc')) return; lendo = 1; quando = Date.now();
    try { const r = await b.venc(), a = JSON.stringify(R), e = erro; R = r; erro = 0; if (a !== JSON.stringify(r) || e) render(); } catch { const e = erro; erro = 1; if (!e && U.rota === 'venc') render(); } finally { lendo = 0; }
  }
  setInterval(() => { if (!document.hidden && Date.now() - quando > (U.rota === 'venc' ? 30000 : 600000)) le(); }, 5000);
  const conta = (s, g) => (R?.itens || []).filter(x => x.sit === s && (!g || x.g === g)).length, n = () => conta('vencido');
  const falta = x => { // quanto falta, na medida que aperta primeiro
    if (x.extra?.res === 'reprovado') return 'Reprovado na última verificação'; if (x.sit === 'sem') return x.g === 'crono' && !x.extra?.eq ? 'Certificado não lançado' : x.g === 'prev' ? 'Falta a última revisão ou a leitura do painel' : 'Validade não lançada';
    const o = [], pv = x.g === 'prev' && x.sit === 'vencido', so = (v, l) => v != null && !(pv && v > l) ? v : null, d = so(x.dias, -1), e = { km: so(x.extra?.km, 0), h: so(x.extra?.h, 0) }; if (d != null) o.push(d < 0 ? `venceu há ${pl(-d, 'dia', 'dias')}, em ${dbr(x.validade)}` : d === 0 ? 'vence hoje' : `vence em ${pl(d, 'dia', 'dias')}, em ${dbr(x.validade)}`);
    if (e.km != null) o.push(e.km <= 0 ? `passou ${num(-e.km)} km` : `faltam ${num(e.km)} km`); if (e.h != null) o.push(e.h <= 0 ? `passou ${num(-e.h)} h` : `faltam ${num(e.h)} h`); const t = o.join(', '); return t && t[0].toUpperCase() + t.slice(1);
  };
  const sub = x => x.g === 'calib' ? EV_EQ[x.sub] || x.sub : x.g === 'cnh' ? [x.sub, x.cat && `categoria ${x.cat}`].filter(Boolean).join(', ') : x.g === 'ca' ? `${x.sub.split(' | ').slice(0, 2).join('; ')}${x.sub.split(' | ').length > 2 ? ` e mais ${x.sub.split(' | ').length - 2}` : ''}` : x.sub || '';
  const TAG = { vencido: [2, 'Vencido'], perto: [1, 'Perto'], sem: [1, 'Sem data'], ok: [0, 'Em dia'] };
  function linha(x) {
    const cp = `<span class="bola k${{ vencido: 2, perto: 1, ok: 0 }[x.sit] ?? 9}">${ic(G[x.g][1])}</span><span><b>${esc(x.nome)}</b><span class="t">${esc([sub(x), falta(x)].filter(Boolean).join('. '))}</span></span>${tag(...TAG[x.sit])}`;
    if (x.g === 'prev' || x.g === 'doc') return ACESSO.rota('manutencao') ? `<a href="manutencao/#${x.g === 'prev' ? 'prev' : 'frota'}">${cp}</a>` : `<div>${cp}</div>`;
    if (x.g === 'crono' || x.g === 'calib') { const p = x.extra?.eq ? ['eqVer', x.extra.eq] : ['eqFrota', '']; return ACESSO.rota('equipamentos') && ACESSO.deixa(p[0]) ? `<button type="button" data-a="${p[0]}" data-id="${esc(p[1])}">${cp}</button>` : `<div>${cp}</div>`; }
    return ACESSO.deixa('vcEdita') ? `<button type="button" data-a="vcEdita" data-g="${x.g}" data-id="${esc(x.id)}">${cp}</button>` : `<div>${cp}</div>`;
  }
  const acha = () => { const q = F.q.split(/\s+/).map(chave).filter(Boolean); return R.itens.filter(x => (!F.g || x.g === F.g) && (!F.s || x.sit === F.s) && q.every(w => chave(x.nome + ' ' + (x.sub || '')).includes(w))).sort((a, b) => ORD[a.sit] - ORD[b.sit] || (a.dias ?? 9e5) - (b.dias ?? 9e5) || a.nome.localeCompare(b.nome, 'pt-BR', { numeric: true })); };
  function tela() {
    const cab = `<div class="band hero"><div class="topo"><div>${S.campo ? `<div class="row" style="margin-bottom:8px">${btn('ir', 'arrow_back', 'Inspeção de pneus', 'ton', { r: 'painel' })}</div>` : ''}<h1>Vencimentos</h1><p class="mut" style="margin-top:6px">CNH, cronotacógrafo, CA de EPI, calibração e revisão preventiva</p></div><div class="row">${R ? btn('vcXls', 'download', 'Baixar em Excel', 'ton') : ''}</div></div></div>`;
    if (!real()) return cab + `<div class="band">${vazio('notifications_active', 'Vencimentos disponíveis só com o banco do sistema', 'Saia do exemplo para ver os dados reais.')}</div>`;
    if (!R) le(); return cab + `<div class="band pnl">${erro ? '<p class="err" role="alert">Sem conexão com o banco. Tento de novo em instantes.</p>' : ''}${R ? corpo() : erro ? '' : '<p class="carga">Conferindo os prazos…</p>'}</div>`;
  }
  const oQue = { cnh: ['vcEdita', 'edit_calendar', 'Preencher as CNHs'], ca: ['vcEdita', 'edit_calendar', 'Preencher os CAs'], crono: ['eqFrota', 'edit_calendar', 'Lançar certificados'], calib: ['eqNovo', 'add', 'Cadastrar equipamento'] };
  function corpo() {
    const L = acha(), gs = Object.keys(G).filter(g => g !== 'doc' || R.itens.some(x => x.g === g)), kd = g => { const t = R.itens.filter(x => x.g === g).length, v = conta('vencido', g), p = conta('perto', g), s = conta('sem', g); return `<button type="button" class="in${v ? ' av' : ''}" data-a="vcG" data-g="${g}" aria-pressed="${F.g === g}"><span class="nm">${ic(G[g][1])}${G[g][0]}</span><b class="n">${num(v)}</b><span class="sb">${t ? `${pl(v, 'vencido', 'vencidos').replace(/^\S+ /, '')}, ${num(p)} perto${s ? `, ${num(s)} sem data` : ''}` : 'Nada cadastrado'}</span></button>`; };
    const pr = Object.keys(oQue).filter(g => (!F.g || F.g === g) && (g === 'calib' ? !R.itens.some(x => x.g === g) : conta('sem', g)) && ACESSO.deixa(oQue[g][0]) && (g === 'cnh' || g === 'ca' || ACESSO.rota('equipamentos')) && (g !== 'crono' || R.itens.some(x => x.g === g && !x.extra?.eq)));
    return `<div class="ins opk vck">${gs.map(kd).join('')}</div>
    ${pr.length ? `<section class="card"><header><h2>Falta preencher</h2><p>O sistema só avisa do que tem data lançada</p></header><div class="ops">${pr.map(g => { const [a, i, t] = oQue[g], s = conta('sem', g); return `<button type="button" data-a="${a}" data-g="${g}">${ic(i)}<b>${t}</b><span>${g === 'calib' ? 'Manômetros, torquímetros e compressores' : g === 'cnh' ? pl(s, 'motorista sem data', 'motoristas sem data') : g === 'ca' ? pl(s, 'CA sem data', 'CAs sem data') : pl(s, 'caminhão sem data', 'caminhões sem data')}</span></button>`; }).join('')}</div></section>` : ''}
    <div class="row lvb"><label class="busca">${ic('search')}<input id="vc-q" type="search" placeholder="Nome, prefixo, CA ou plano" aria-label="Buscar vencimento" value="${esc(F.q)}" autocomplete="off"></label><div class="chips" role="group" aria-label="Situação">${[['', 'Todos'], ['vencido', 'Vencidos'], ['perto', 'Perto de vencer'], ['sem', 'Sem data'], ['ok', 'Em dia']].map(([k, t]) => `<button type="button" class="chip" data-a="vcS" data-k="${k}" aria-pressed="${F.s === k}">${t} (${num(k ? conta(k, F.g) : R.itens.filter(x => !F.g || x.g === F.g).length)})</button>`).join('')}</div></div>
    <section class="card"><header><h2>${F.g ? G[F.g][0] : 'O que resolver primeiro'}</h2>${F.g === 'ca' ? `<p>Com o CA vencido, não compre mais o EPI com esse número. O que já foi comprado segue a validade do fabricante.${R.sem_ca.length ? ` ${pl(R.sem_ca.length, 'EPI está', 'EPIs estão')} sem CA no Estoque e não aparecem aqui.` : ''}</p>` : ''}</header>${L.length ? `<div class="al vcl">${L.slice(0, U.lim).map(linha).join('')}</div>${L.length > U.lim ? `<div class="row">${btn('mais', '', `Mostrar mais (${num(L.length - U.lim)})`, 'ton')}</div>` : ''}` : vazio('event_available', 'Nada aqui', 'Mude o tipo ou a situação.')}</section>`;
  }
  const formularios = {
    vcEdita: ({ g, id }) => {
      if (!R) return null; const T = R.itens.filter(x => x.g === g && (!id || x.id === id)); if (!T.length) return null; const cnh = g === 'cnh';
      return { tit: id ? `${cnh ? 'CNH' : 'Validade do CA'}: ${T[0].nome}` : cnh ? 'CNH dos motoristas' : 'Validade dos CAs', xl: !id, ok: 'Salvar', corpo: `<p class="mut">${cnh ? 'Digite a validade que está na CNH. O número do documento não é guardado.' : 'A validade do CA está no certificado do fabricante e na consulta do Ministério do Trabalho.'}${id ? '' : ' Preencha só o que tiver em mãos; o resto pode ficar para depois.'}</p>
        <div class="vcf">${T.map((x, i) => `<div class="cp"><div class="f3"><b>${esc(x.nome)}</b><small class="mut">${esc(cnh ? x.sub : sub(x))}</small></div>${inp('vc-d' + i, 'Validade', x.validade, { c: 'f2', t: 'date' })}${cnh ? inp('vc-c' + i, 'Categoria', x.cat, { c: 'f1', op: [['', '–'], ...CAT.map(c => [c, c])] }) : ''}</div>`).join('')}</div>`,
        envia: () => ocupado(async () => {
          const I = []; T.forEach((x, i) => { const d = val('vc-d' + i), c = cnh ? val('vc-c' + i) : ''; if ($('vc-d' + i).validity.badInput) throw new Erro(`${x.nome}: a data está incompleta.`); if (d === (x.validade || '') && c === (x.cat || '')) return; if (!d && c) throw new Erro(`${x.nome}: informe também a validade.`); if (d && (d < '2015-01-01' || d > maisDias(hoje(), 4000))) throw new Erro(`${x.nome}: confira o ano da validade.`); I.push({ tipo: g, alvo: x.id, validade: d, categoria: c }); });
          if (!I.length) throw new Erro('Nada foi mudado.'); try { await real().gravarVenc(I, rel.quem()); } catch (e) { const x = T.find(t => t.id === e.r?.alvo); throw new Erro(e.r ? e.r.erro === 'permissao' ? 'Seu acesso não permite lançar validades.' : `${x ? x.nome + ': c' : 'C'}onfira a data e a categoria.` : 'Sem conexão com o banco. O que você digitou continua aqui; tente de novo.'); }
          fechar(); aviso(I.length === 1 ? 'Validade salva.' : `${num(I.length)} validades salvas.`); await le(); }) };
    },
  };
  const acoes = {
    vcG: d => { F.g = F.g === d.g ? '' : d.g; F.s = ''; U.lim = 60; render(); }, vcS: d => { F.s = d.k; U.lim = 60; render(); }, vcEdita: d => abrir('vcEdita', { g: d.g, id: d.id }),
    vcXls: () => rel.baixaArq(`vencimentos-${hoje()}.xlsx`, () => planilha([['Vencimentos', [['Tipo', 'Nome', 'Detalhe', 'Validade', 'Dias', 'Situação', 'Observação'], ...acha().map(x => [G[x.g][0], x.nome, x.g === 'ca' ? x.sub : sub(x), x.validade ? dbr(x.validade) : '', x.dias ?? '', TAG[x.sit][1], falta(x)])]]])),
  };
  main.addEventListener('input', e => { if (e.target.id === 'vc-q') { F.q = e.target.value; U.lim = 60; render(); } });
  return { tela, acoes, formularios, n, le };
}

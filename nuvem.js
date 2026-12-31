// Liga o sistema ao banco próprio quando ele roda fora do claude.ai.
// Quem entra e o que cada pessoa pode fazer ficam em acesso.js.
if (!self.claude?.use && self.BANCO?.url) {
  const falha = (code, message = code) => Object.assign(new Error(message), { code });
  async function rpc(f, corpo) {
    let r; const c = new AbortController(), t = setTimeout(() => c.abort(), /foto|ver_|anexar|importar|ler_fichas/.test(f) ? 60000 : 15000);
    try { r = await fetch(`${BANCO.url.replace(/\/$/, '')}/rest/v1/rpc/${f}`, { method: 'POST', signal: c.signal, headers: { 'Content-Type': 'application/json', apikey: BANCO.chavePublica }, body: JSON.stringify({ chave: ACESSO.chave, ...corpo }) }); if (!r.ok) throw 0; r = await r.json(); }
    catch { throw falha('unavailable'); } finally { clearTimeout(t); }
    if (r.erro) throw Object.assign(falha({ chave: 'sem_acesso', trocar: 'sem_acesso', descarte: 'descarte' }[r.erro] || 'invalid_argument'), { r });
    return r;
  }
  // o que tem foto ou documento junto passa pela função de servidor
  async function abre(f, corpo) { const r = await ACESSO.arquivo(f, { chave: ACESSO.chave, ...corpo }); if (r.erro) throw Object.assign(falha(r.erro === 'rede' ? 'unavailable' : ['chave', 'trocar'].includes(r.erro) ? 'sem_acesso' : 'invalid_argument'), { r }); return r; }
  const sobe = async (f, corpo) => { const r = await rpc(f, corpo); ACESSO.guarda(); return r; };
  const ve = m => ACESSO.pode(m, 'ver');
  const D = { veiculos: new Map(), pneus: new Map(), config: new Map() }, ouv = []; let desde = null, papel = '', pend = 0;
  const foto = (id, d) => ({ id, exists: d != null, data: () => d, metadata: { fromCache: false } });
  const avisa = c => ouv.filter(o => o.c === c).forEach(o => o.f(o.id ? foto(o.id, D[c].get(o.id)) : { docs: [...D[c]].map(([i, d]) => foto(i, d)), metadata: { fromCache: false } }));
  async function puxar() {
    const ini = pend, r = await rpc('ler', { desde }); papel = r.papel; ACESSO.novo(r.eu);
    if (pend || ini) return; // não sobrepõe o que está sendo gravado agora
    desde = r.agora; const mud = new Set();
    for (const { c, id, d } of r.docs) { if (JSON.stringify(D[c].get(id)) === JSON.stringify(d ?? undefined)) continue; d ? D[c].set(id, d) : D[c].delete(id); mud.add(c); }
    mud.forEach(avisa);
  }
  // lavagens: tabelas próprias; se o banco ainda não tem o módulo, o resto do sistema segue igual
  const lavs = new Map(); let lDesde = null, lOuve = null, lErro = 0;
  const lPoe = l => { const a = lavs.get(l.id); if (a && Date.parse(a.alterado) > Date.parse(l.alterado)) return 0; if (a && a.alterado === l.alterado) return 0; lavs.set(l.id, l); return 1; };
  async function lPuxa() { if (!ve('lavagens')) return; let r; try { r = await rpc('ler_lavagens', { desde: lDesde }); lErro = 0; } catch { lErro = 1; return; } lDesde = r.agora; if (r.itens.filter(lPoe).length) lOuve?.(lavs); }
  const lavagens = {
    ouvir: f => { lOuve = f; f(lavs); }, puxar: () => Promise.all([puxar(), lPuxa()]).catch(() => {}), get erro() { return lErro; },
    gravar: async (id, acao, dados, usuario) => { const { item } = await rpc('gravar_lavagem', { id, acao, dados, usuario }); lPoe(item); return item; },
    foto: async (lavagem, etapa, imagem, origem, usuario) => { const { item } = await sobe('foto_lavagem', { lavagem, etapa, imagem, origem, usuario }); lPoe(item); return item; },
    ver: id => abre('ver_lavagem', { id }),
  };
  // equipamentos de medição: mesmo esquema das lavagens
  const eqs = { q: new Map(), ev: new Map() }; let eDesde = null, eOuve = null, eErro = 0;
  const ePoe = (m, x) => { const a = m.get(x.id); if (a && Date.parse(a.alterado) >= Date.parse(x.alterado)) return 0; m.set(x.id, x); return 1; };
  async function ePuxa() { if (!ve('equipamentos')) return; let r; try { r = await rpc('ler_equipamentos', { desde: eDesde }); } catch { if (!eErro) { eErro = 1; eOuve?.(eqs); } return; } const v = eErro; eErro = 0; eDesde = r.agora; if (r.itens.filter(x => ePoe(eqs.q, x)).length + r.eventos.filter(x => ePoe(eqs.ev, x)).length || v) eOuve?.(eqs); }
  const eEv = async (f, c) => { const { item } = await rpc(f, c); ePoe(eqs.ev, item); return item; };
  const equip = {
    ouvir: f => { eOuve = f; f(eqs); }, get erro() { return eErro; },
    gravar: async (id, dados, usuario) => { const { item } = await rpc('gravar_equipamento', { id, dados, usuario }); ePoe(eqs.q, item); return item; },
    registrar: (id, equipamento, evento, data, dados, usuario) => eEv('registrar_equipamento', { id, equipamento, evento, data, dados, usuario }),
    anular: (id, motivo, usuario) => eEv('anular_equipamento', { id, motivo, usuario }),
    anexar: async (evento, nome, arquivo, usuario) => { const x = await eEv('anexar_equipamento', { evento, nome, arquivo, usuario }); ACESSO.guarda(); return x; },
    anexo: n => abre('ver_anexo_equipamento', { n }), auditoria: id => rpc('auditoria_equipamento', { id }),
  };
  // escalas de trabalho: Manutenção e Lavador (manut) e coleta (op), com as mesmas funções no banco
  function fazEscala(area) {
    const esq = { c: new Map(), a: new Map(), v: 0 }; let sDesde = null, sOuve = null, sErro = 0; const sf = area === 'op' ? '_op' : '';
    function sPoe(r) { let n = 0; for (const c of r.itens) n += ePoe(esq.c, c); for (const a of r.ajustes) { if (a.anulado_em) n += esq.a.delete(a.id); else n += ePoe(esq.a, a); } if (n) esq.v++; return n; }
    async function puxa() { if (area === 'op' ? !ve('escala_op') && !ve('diaria') : !ve('escala')) return; let r; try { r = await rpc('ler_escala' + sf, { desde: sDesde }); } catch { if (!sErro) { sErro = 1; sOuve?.(esq); } return; } const v = sErro; sErro = 0; sDesde = r.agora; if (sPoe(r) || v) sOuve?.(esq); }
    const sFaz = async (f, c) => { sPoe(await rpc(f, c)); };
    return {
      puxa, ouvir: f => { sOuve = f; f(esq); }, get erro() { return sErro; },
      gravar: (id, dados, usuario) => sFaz('gravar_colaborador', { id, dados: { ...dados, area }, usuario }), substituir: (sai, id, matricula, nome, data, motivo, usuario) => sFaz('substituir_colaborador', { sai, id, matricula, nome, data, motivo, usuario }),
      ajustar: (lote, itens, justificativa, usuario) => sFaz('ajustar_escala', { lote, itens, justificativa, usuario }), anular: (id, motivo, usuario) => sFaz('anular_ajuste', { id, motivo, usuario }),
      excluir: (id, motivo, usuario) => sFaz('excluir_colaborador', { id, motivo, usuario }), historico: colaborador => rpc('historico_escala' + sf, { colaborador }),
    };
  }
  const escala = fazEscala('manut'), escalaOp = fazEscala('op');
  // estoque: além da leitura periódica, um canal do Supabase Realtime avisa na hora que algo mudou; o aviso não traz dados
  const est = { p: new Map(), f: new Map(), c: new Map(), l: new Map(), o: new Map(), b: new Map(), z: new Map(), m: new Map(), v: 0 }; let kDesde = null, kOuve = null, kErro = 0, kVivo = 0;
  function kPoe(r) { let n = 0; for (const [k, L] of [['p', r.produtos], ['f', r.fornecedores], ['c', r.clientes], ['l', r.locais], ['o', r.colaboradores || []], ['z', r.centros || []]]) for (const x of L) n += ePoe(est[k], x); for (const b of r.baixas || []) if (!est.b.has(b.mov + '|' + b.por_mov)) { est.b.set(b.mov + '|' + b.por_mov, b); n++; } for (const m of r.movimentos) if (!est.m.has(m.id)) { est.m.set(m.id, m); n++; } if (n) est.v++; return n; }
  async function kPuxa() { if (!ve('estoque')) return; let r; try { r = await rpc('ler_estoque', { desde: kDesde }); } catch { if (!kErro) { kErro = 1; kOuve?.(est); } return; } const v = kErro; kErro = 0; kDesde = r.agora; if (kPoe(r) || v) kOuve?.(est); }
  function kLiga(n = 0) {
    let w, bate, junta; const url = `${BANCO.url.replace(/\/$/, '').replace(/^http/, 'ws')}/realtime/v1/websocket?apikey=${encodeURIComponent(BANCO.chavePublica)}&vsn=1.0.0`, manda = (topic, event, payload) => w.send(JSON.stringify({ topic, event, payload, ref: String(Date.now()) }));
    const muda = x => { if (kVivo !== x) { kVivo = x; kOuve?.(est); } };
    try { w = new WebSocket(url); } catch { return; }
    w.onopen = () => { manda('realtime:estoque', 'phx_join', { config: { broadcast: { self: false }, private: false } }); bate = setInterval(() => manda('phoenix', 'heartbeat', {}), 25000); };
    w.onmessage = e => { let m; try { m = JSON.parse(e.data); } catch { return; } if (m.topic !== 'realtime:estoque') return; if (m.event === 'phx_reply' && m.payload?.status === 'ok') { n = 0; muda(1); } if (m.event === 'broadcast' && !junta) junta = setTimeout(() => { junta = 0; kPuxa(); }, 250); };
    w.onclose = () => { clearInterval(bate); muda(0); setTimeout(() => kLiga(n + 1), Math.min(60000, 2000 * 2 ** n)); };
  }
  const kFaz = async (f, c) => { const r = await rpc(f, c); kPoe(r); kOuve?.(est); return r; };
  const estoque = {
    ouvir: f => { kOuve = f; f(est); }, get erro() { return kErro; }, get vivo() { return kVivo; },
    movimentar: (lote, tipo, cab, itens, usuario) => kFaz('movimentar_estoque', { lote, tipo, cab, itens, usuario }), estornar: (id, motivo, usuario) => kFaz('estornar_estoque', { id, motivo, usuario }),
    encerrar: (mov, motivo, usuario) => kFaz('encerrar_epi', { mov, motivo, usuario }), gravar: (tabela, itens, usuario) => kFaz('gravar_estoque', { tabela, itens, usuario }), importar: (dados, usuario) => kFaz('importar_estoque', { dados, usuario }),
    checar: (campo, valor, id) => rpc('checar_estoque', { campo, valor, id }), auditoria: (antes_de, item) => rpc('auditoria_estoque', { antes_de, item }),
  };
  // controle operacional: só busca quando a tela é aberta, e só o período pedido
  const ops = { f: new Map(), r: {}, v: 0 }; let oDe = '', oAte = '', oDesde = null, oOuve = null, oErro = 0, oCarr = 0, oFila = 0;
  const oNo = f => f.data >= oDe && f.data <= oAte, oPoe = f => { const a = ops.f.get(f.id); if (a && Date.parse(a.alterado) >= Date.parse(f.alterado)) return 0; if (f.situacao === 'excluida' || !oNo(f)) return +ops.f.delete(f.id); ops.f.set(f.id, f); return 1; };
  const oResumo = async () => { const { meses, setores, ult, pendentes } = await rpc('resumo_fichas', {}); ops.r = { meses, setores, ult, pendentes }; ops.v++; };
  async function oPuxa(tudo) {
    if (!oDe || !ve('operacional')) return; const de = oDe, ate = oAte, vez = tudo ? ++oFila : oFila; if (tudo) oCarr = 1;
    try { const r = await rpc('ler_fichas', { de, ate, desde: tudo ? null : oDesde }); if (vez !== oFila) return; const v = oErro; oErro = 0; oCarr = 0; oDesde = r.agora; let n = 0; if (tudo) { ops.f = new Map(r.itens.map(f => [f.id, f])); ops.v++; n = 1; } else for (const f of r.itens) n += oPoe(f); if (n || tudo) { ops.v++; await oResumo(); } if (n || v) oOuve?.(ops); }
    catch { if (vez !== oFila) return; oCarr = 0; const v = oErro; oErro = 1; if (tudo) oDesde = null; if (!v || tudo) oOuve?.(ops); }
  }
  const operac = {
    ouvir: f => { oOuve = f; f(ops); }, get erro() { return oErro; }, get carregando() { return oCarr; },
    periodo: (de, ate) => { if (de === oDe && ate === oAte) return; oDe = de; oAte = ate; ops.f = new Map(); ops.v++; oPuxa(true); }, recarrega: (de, ate) => { oDe = de; oAte = ate; return oPuxa(true); },
    gravar: async (id, acao, dados, usuario) => { const { item } = await rpc('gravar_ficha', { id, acao, dados, usuario }); oPoe(item); ops.v++; await Promise.all([oResumo(), puxar()]).catch(() => {}); oOuve?.(ops); return item; },
    buscar: async (de, ate) => (await rpc('ler_fichas', { de, ate, desde: null })).itens,
    importar: (dados, usuario) => rpc('importar_fichas', { dados, usuario }), auditoria: id => rpc('auditoria_ficha', { id }),
  };
  // acidentes de trânsito: a lista chega sem os arquivos, que só são baixados ao abrir
  const aM = new Map(); let aDesde = null, aOuve = null, aErro = 0, aMot = [];
  const aPoe = x => { if (x.situacao === 'excluido') return +aM.delete(x.id); return ePoe(aM, x); };
  async function aPuxa() { if (!ve('acidentes')) return; let r; try { r = await rpc('ler_acidentes', { desde: aDesde }); } catch { if (!aErro) { aErro = 1; aOuve?.(); } return; } const v = aErro || !aDesde; aErro = 0; aDesde = r.agora; if (r.motoristas) aMot = r.motoristas; if (r.itens.filter(aPoe).length || v) aOuve?.(); }
  const aFaz = async (f, c) => { const { item } = await rpc(f, c); aPoe(item); return item; }, eu = () => ACESSO.eu?.nome || 'Usuário';
  const acid = {
    ouvir: f => { aOuve = f; f(); }, itens: aM, get erro() { return aErro; }, get pronto() { return !!aDesde; }, get motoristas() { return aMot; },
    gravar: (id, acao, dados, usuario) => aFaz('gravar_acidente', { id, acao, dados, usuario }), anexar: async (id, tipo, nome, arquivo) => { const x = await aFaz('anexar_acidente', { id, tipo, nome, arquivo, usuario: eu() }); ACESSO.guarda(); return x; },
    tirar: async n => { const x = await aFaz('tirar_anexo_acidente', { n, usuario: eu() }); ACESSO.guarda(500); return x; }, ver: n => abre('ver_anexo_acidente', { n, usuario: eu() }), auditoria: async id => (await rpc('auditoria_acidente', { id })).itens,
    lerFicha: id => rpc('ler_ficha_acidente', { id }), conferir: (id, ficha, confirma) => aFaz('conferir_acidente', { id, ficha, confirma, usuario: eu() }),
  };
  // escala diária da coleta: lida por data, só quando a tela está aberta
  const diaria = { ler: data => rpc('ler_diaria', { data }), gravar: async (data, turno, versao, dados, usuario) => (await rpc('gravar_diaria', { data, turno, versao, dados, usuario })).item, historico: async (data, turno) => (await rpc('historico_diaria', { data, turno })).itens };
  // painel do dia, frequência e custo por tonelada
  const dia = { ler: data => rpc('ler_dia', { data }), freq: (de, ate) => rpc('ler_frequencia', { de, ate }), corrigir: (data, mat, cod, obs, usuario) => rpc('corrigir_frequencia', { data, mat, cod, obs, usuario }), freqHist: async (data, mat) => (await rpc('historico_frequencia', { data, mat })).itens, custo: (de, ate) => rpc('custo_tonelada', { de, ate }), venc: () => rpc('ler_vencimentos', {}), gravarVenc: (itens, usuario) => rpc('gravar_vencimentos', { itens, usuario }) };
  async function por(c, id, d) { pend++; try { await rpc('gravar', { colecao: c, id, dados: d }); d ? D[c].set(id, d) : D[c].delete(id); avisa(c); } finally { pend--; } }
  const ouvir = (c, id, f) => { const o = { c, id, f }; ouv.push(o); setTimeout(() => f(id ? foto(id, D[c].get(id)) : { docs: [...D[c]].map(([i, d]) => foto(i, d)), metadata: { fromCache: false } })); return () => ouv.splice(ouv.indexOf(o), 1); };
  const db = {
    get papel() { return papel; }, lavagens, equip, escala, escalaOp, estoque, operac, diaria, dia, acid,
    guardarFoto: (id, pneu, imagem) => sobe('guardar_foto', { id, pneu, imagem }),
    verFoto: async id => (await abre('ver_foto', { id })).imagem,
    doc: p => { const [c, id] = p.split('/'); return { set: d => por(c, id, d), delete: () => por(c, id, null), onSnapshot: f => ouvir(c, id, f) }; },
    collection: c => ({ onSnapshot: f => ouvir(c, null, f) }),
  };
  async function abrir() {
    const falta = await ACESSO.iniciar(); if (falta) return { semAcesso: falta };
    for (;;) try { await puxar(); break; } catch (e) { if (e.code === 'sem_acesso') { ACESSO.limpa(); return { semAcesso: 'entrar' }; } self.dispatchEvent(new Event('banco-lento')); await new Promise(r => setTimeout(r, 4000)); }
    await Promise.all([lPuxa(), ePuxa(), escala.puxa(), escalaOp.puxa(), kPuxa(), aPuxa()]); if (ve('estoque')) kLiga();
    // a tela aberta busca novidades a cada 12 segundos; os outros módulos, a cada minuto e quando a página volta a ser vista
    const PUXA = [[/lavagens|^v-/, lPuxa], [/equipamentos|venc|^v-/, ePuxa], [/^escala/, escala.puxa], [/^(oper|diaria|dia|freq)$/, escalaOp.puxa], [/estoque|venc|^v-/, kPuxa], [/acidentes/, aPuxa]]; let volta = 1;
    const ciclo = e => { if (!document.hidden) { puxar().catch(e => { if (e.code === 'sem_acesso' && !document.querySelector('dialog[open]')) { if (e.r?.erro === 'chave') ACESSO.limpa(); location.reload(); } }); const tudo = volta++ % 5 === 0 || e, r = location.hash.slice(1); for (const [em, f] of PUXA) if (tudo || em.test(r)) f(); if (/operacional/.test(r)) oPuxa(!oDesde); } };
    ACESSO.guardaDia(); setInterval(() => ciclo(), 12000); document.addEventListener('visibilitychange', ciclo);
    return db;
  }
  let aberto;
  self.claude = { use: async n => n === 'db' ? aberto ??= abrir() : n === 'downloads' ? { save: async ({ filename, data }) => { const a = document.createElement('a'); a.href = URL.createObjectURL(data); a.download = filename; document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(a.href), 60000); } } : null };
}

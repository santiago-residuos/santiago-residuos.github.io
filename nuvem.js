// Liga o sistema ao banco próprio quando ele roda fora do claude.ai.
// O acesso vem no link (#chave-...), fica guardado no aparelho e some da barra de endereço.
if (!self.claude?.use && self.BANCO?.url) {
  const m = location.hash.match(/^#chave-([a-f0-9]{32})$/); let chave = m?.[1] || '';
  try { if (chave) localStorage.setItem('pneus-chave', chave); else chave = localStorage.getItem('pneus-chave') || ''; } catch {}
  if (m) history.replaceState(null, '', location.pathname);
  const falha = (code, message = code) => Object.assign(new Error(message), { code });
  async function rpc(f, corpo) {
    let r; const c = new AbortController(), t = setTimeout(() => c.abort(), /foto|ver_|anexar/.test(f) ? 60000 : 15000);
    try { r = await fetch(`${BANCO.url.replace(/\/$/, '')}/rest/v1/rpc/${f}`, { method: 'POST', signal: c.signal, headers: { 'Content-Type': 'application/json', apikey: BANCO.chavePublica }, body: JSON.stringify({ chave, ...corpo }) }); if (!r.ok) throw 0; r = await r.json(); }
    catch { throw falha('unavailable'); } finally { clearTimeout(t); }
    if (r.erro) throw Object.assign(falha({ chave: 'sem_acesso', descarte: 'descarte' }[r.erro] || 'invalid_argument'), { r });
    return r;
  }
  const D = { veiculos: new Map(), pneus: new Map(), config: new Map() }, ouv = []; let desde = null, papel = '', pend = 0;
  const foto = (id, d) => ({ id, exists: d != null, data: () => d, metadata: { fromCache: false } });
  const avisa = c => ouv.filter(o => o.c === c).forEach(o => o.f(o.id ? foto(o.id, D[c].get(o.id)) : { docs: [...D[c]].map(([i, d]) => foto(i, d)), metadata: { fromCache: false } }));
  async function puxar() {
    const ini = pend, r = await rpc('ler', { desde }); papel = r.papel;
    if (pend || ini) return; // não sobrepõe o que está sendo gravado agora
    desde = r.agora; const mud = new Set();
    for (const { c, id, d } of r.docs) { if (JSON.stringify(D[c].get(id)) === JSON.stringify(d ?? undefined)) continue; d ? D[c].set(id, d) : D[c].delete(id); mud.add(c); }
    mud.forEach(avisa);
  }
  // lavagens: tabelas próprias; se o banco ainda não tem o módulo, o resto do sistema segue igual
  const lavs = new Map(); let lDesde = null, lOuve = null, lErro = 0;
  const lPoe = l => { const a = lavs.get(l.id); if (a && Date.parse(a.alterado) > Date.parse(l.alterado)) return 0; if (a && a.alterado === l.alterado) return 0; lavs.set(l.id, l); return 1; };
  async function lPuxa() { let r; try { r = await rpc('ler_lavagens', { desde: lDesde }); lErro = 0; } catch { lErro = 1; return; } lDesde = r.agora; if (r.itens.filter(lPoe).length) lOuve?.(lavs); }
  const lavagens = {
    ouvir: f => { lOuve = f; f(lavs); }, puxar: () => Promise.all([puxar(), lPuxa()]).catch(() => {}), get erro() { return lErro; },
    gravar: async (id, acao, dados, usuario) => { const { item } = await rpc('gravar_lavagem', { id, acao, dados, usuario }); lPoe(item); return item; },
    foto: async (lavagem, etapa, imagem, origem, usuario) => { const { item } = await rpc('foto_lavagem', { lavagem, etapa, imagem, origem, usuario }); lPoe(item); return item; },
    ver: id => rpc('ver_lavagem', { id }),
  };
  // equipamentos de medição: mesmo esquema das lavagens
  const eqs = { q: new Map(), ev: new Map() }; let eDesde = null, eOuve = null, eErro = 0;
  const ePoe = (m, x) => { const a = m.get(x.id); if (a && Date.parse(a.alterado) >= Date.parse(x.alterado)) return 0; m.set(x.id, x); return 1; };
  async function ePuxa() { let r; try { r = await rpc('ler_equipamentos', { desde: eDesde }); } catch { if (!eErro) { eErro = 1; eOuve?.(eqs); } return; } const v = eErro; eErro = 0; eDesde = r.agora; if (r.itens.filter(x => ePoe(eqs.q, x)).length + r.eventos.filter(x => ePoe(eqs.ev, x)).length || v) eOuve?.(eqs); }
  const eEv = async (f, c) => { const { item } = await rpc(f, c); ePoe(eqs.ev, item); return item; };
  const equip = {
    ouvir: f => { eOuve = f; f(eqs); }, get erro() { return eErro; },
    gravar: async (id, dados, usuario) => { const { item } = await rpc('gravar_equipamento', { id, dados, usuario }); ePoe(eqs.q, item); return item; },
    registrar: (id, equipamento, evento, data, dados, usuario) => eEv('registrar_equipamento', { id, equipamento, evento, data, dados, usuario }),
    anular: (id, motivo, usuario) => eEv('anular_equipamento', { id, motivo, usuario }),
    anexar: (evento, nome, arquivo, usuario) => eEv('anexar_equipamento', { evento, nome, arquivo, usuario }),
    anexo: n => rpc('ver_anexo_equipamento', { n }), auditoria: id => rpc('auditoria_equipamento', { id }),
  };
  // escala de trabalho
  const esq = { c: new Map(), a: new Map(), v: 0 }; let sDesde = null, sOuve = null, sErro = 0;
  function sPoe(r) { let n = 0; for (const c of r.itens) n += ePoe(esq.c, c); for (const a of r.ajustes) { if (a.anulado_em) n += esq.a.delete(a.id); else n += ePoe(esq.a, a); } if (n) esq.v++; return n; }
  async function sPuxa() { let r; try { r = await rpc('ler_escala', { desde: sDesde }); } catch { if (!sErro) { sErro = 1; sOuve?.(esq); } return; } const v = sErro; sErro = 0; sDesde = r.agora; if (sPoe(r) || v) sOuve?.(esq); }
  const sFaz = async (f, c) => { sPoe(await rpc(f, c)); };
  const escala = {
    ouvir: f => { sOuve = f; f(esq); }, get erro() { return sErro; },
    gravar: (id, dados, usuario) => sFaz('gravar_colaborador', { id, dados, usuario }), substituir: (sai, id, matricula, nome, data, motivo, usuario) => sFaz('substituir_colaborador', { sai, id, matricula, nome, data, motivo, usuario }),
    ajustar: (lote, itens, justificativa, usuario) => sFaz('ajustar_escala', { lote, itens, justificativa, usuario }), anular: (id, motivo, usuario) => sFaz('anular_ajuste', { id, motivo, usuario }),
    excluir: (id, motivo, usuario) => sFaz('excluir_colaborador', { id, motivo, usuario }), historico: colaborador => rpc('historico_escala', { colaborador }),
  };
  async function por(c, id, d) { pend++; try { await rpc('gravar', { colecao: c, id, dados: d }); d ? D[c].set(id, d) : D[c].delete(id); avisa(c); } finally { pend--; } }
  const ouvir = (c, id, f) => { const o = { c, id, f }; ouv.push(o); setTimeout(() => f(id ? foto(id, D[c].get(id)) : { docs: [...D[c]].map(([i, d]) => foto(i, d)), metadata: { fromCache: false } })); return () => ouv.splice(ouv.indexOf(o), 1); };
  const db = {
    get papel() { return papel; }, lavagens, equip, escala,
    guardarFoto: (id, pneu, imagem) => rpc('guardar_foto', { id, pneu, imagem }),
    verFoto: async id => (await rpc('ver_foto', { id })).imagem,
    doc: p => { const [c, id] = p.split('/'); return { set: d => por(c, id, d), delete: () => por(c, id, null), onSnapshot: f => ouvir(c, id, f) }; },
    collection: c => ({ onSnapshot: f => ouvir(c, null, f) }),
  };
  async function abrir() {
    if (!chave) return { semAcesso: true };
    for (;;) try { await puxar(); break; } catch (e) { if (e.code === 'sem_acesso') { try { localStorage.removeItem('pneus-chave'); } catch {} return { semAcesso: true }; } self.dispatchEvent(new Event('banco-lento')); await new Promise(r => setTimeout(r, 4000)); }
    await Promise.all([lPuxa(), ePuxa(), sPuxa()]);
    const ciclo = () => { if (!document.hidden) { puxar().catch(() => {}); lPuxa(); ePuxa(); sPuxa(); } };
    setInterval(ciclo, 12000); document.addEventListener('visibilitychange', ciclo);
    return db;
  }
  let aberto;
  self.claude = { use: async n => n === 'db' ? aberto ??= abrir() : n === 'downloads' ? { save: async ({ filename, data }) => { const a = document.createElement('a'); a.href = URL.createObjectURL(data); a.download = filename; document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(a.href), 60000); } } : null };
}

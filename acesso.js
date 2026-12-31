// Entrada por e-mail e senha, autorizações de cada pessoa e a tela Acessos (só do acesso principal).
// A tela esconde o que a pessoa não pode fazer; quem impede de verdade é o banco (banco-acessos.sql).
const ACESSO = (() => {
  const K = 'santiago-sessao', le = () => { try { return JSON.parse(localStorage.getItem(K) || 'null') || {}; } catch { return mem || {}; } }; let mem = null, antigo = 0, mudou = 0;
  const poe = s => { mem = s; try { s ? localStorage.setItem(K, JSON.stringify(s)) : localStorage.removeItem(K); } catch {} };
  // os links antigos com chave não abrem mais nada
  if (/^#chave-/.test(location.hash)) { antigo = 1; history.replaceState(null, '', location.pathname); }
  try { for (const k of ['pneus-chave', 'frota-chave', 'frota-sessao', 'pneus-usuario']) localStorage.removeItem(k); } catch {}
  const s = le(); let chave = s.chave || '', eu = s.eu || null;
  const MODS = {
    borracharia: ['Borracharia', 'tire_repair', { ver: 'Painel, veículos, pneus e previsão', criar: 'Lançar medições e hodômetros', editar: 'Cadastrar e alterar veículos e pneus', excluir: 'Excluir veículos e pneus', gestao: 'Painel completo' }],
    acidentes: ['Acidentes de trânsito', 'car_crash', { ver: 'Lista e fotos, sem dados pessoais', criar: 'Registrar e anexar', editar: 'Corrigir e encerrar. Vê CNH, CRLV e telefone', excluir: 'Excluir registro. Vê CNH, CRLV e telefone', gestao: 'Excel e histórico. Vê CNH, CRLV e telefone' }],
    lavagens: ['Lavagens', 'local_car_wash', { criar: 'Fazer lavagens', editar: 'Corrigir lavagem concluída', gestao: 'Relatórios e histórico' }],
    equipamentos: ['Controle de equipamentos de medição', 'handyman', { criar: 'Conferências e ocorrências', editar: 'Cadastrar, calibrar e alterar', excluir: 'Anular registros', gestao: 'Custos e histórico' }],
    escala: ['Escala DSR Manut. / Lavador', 'calendar_month', { criar: 'Cadastrar colaborador', editar: 'Alterar escala e substituir', gestao: 'Relatórios e histórico' }],
    escala_op: ['Escala DSR Operacional', 'groups', { criar: 'Cadastrar colaborador', editar: 'Alterar escala e substituir', gestao: 'Relatórios e histórico' }],
    diaria: ['Escala diária operacional', 'today', { criar: 'Montar a escala do dia', editar: 'Alterar escala já salva', excluir: '', gestao: 'Histórico' }],
    frequencia: ['Frequência', 'how_to_reg', { criar: '', editar: 'Corrigir com motivo', excluir: '', gestao: 'Baixar em Excel' }],
    operacional: ['Controle Operacional', 'fact_check', { criar: 'Lançar fichas', editar: 'Corrigir ficha fechada', gestao: 'Custo por tonelada, exportar e histórico. Com Criar, importa planilha' }],
    vencimentos: ['Vencimentos', 'event_upcoming', { ver: 'CNH, cronotacógrafo, CA, calibração e revisão', criar: '', editar: 'Lançar validade da CNH e do CA', excluir: '', gestao: 'Baixar em Excel' }],
    estoque: ['Estoque', 'inventory_2', { ver: 'Catálogo e saldos', criar: 'Entradas, saídas, EPI e cadastros novos', editar: 'Alterar cadastros e contagem', excluir: 'Estornar', gestao: 'Custos e auditoria. Com Editar, importa planilha' }],
  }, ACOES = { ver: 'Visualizar', criar: 'Criar', editar: 'Editar', excluir: 'Excluir', gestao: 'Gestão' };
  const FUNCOES = { 'Gestor / Engenheiro de Frota': 'Gestor da frota: tudo, menos cadastrar pessoas', PCM: 'PCM: planeja, abre OS e vê custos', 'Mecânico / Técnico': 'Mecânico: executa OS e lança horas', Almoxarife: 'Almoxarife: entrega peças', Motorista: 'Motorista: checklist, anomalia e abastecimento' };
  // sem banco (exemplo aberto direto do arquivo) não há a quem perguntar: tudo liberado
  const livre = () => !self.BANCO?.url || eu?.admin, tem = m => (eu?.perms || {})[m] || [], pode = (m, ...a) => livre() ? true : a.some(x => tem(m).includes(x));
  // a versão completa de cada módulo, com as mesmas regras do banco (pneus.cheio)
  const cheio = m => pode(m, 'editar', 'excluir', 'gestao') || (['estoque', 'escala', 'escala_op'].includes(m) && pode(m, 'criar')) || (m === 'borracharia' && pode(m, 'ver') && !pode(m, 'criar'));
  const campo = () => pode('borracharia', 'criar') && !cheio('borracharia'); // quem só lança medições vê a tela simples de inspeção
  const ROTA = { painel: 'borracharia', veiculos: 'borracharia', pneus: 'borracharia', previsao: 'borracharia', ajustes: 'borracharia', oper: 'escala_op', freq: 'frequencia', venc: 'vencimentos' };
  const rota = r => r === 'acessos' ? !!eu?.admin : r === 'manutencao' ? !!(livre() || eu?.perms?.manutencao) : r === 'dia' ? pode('diaria', 'ver') || pode('operacional', 'ver') : pode(/^v-/.test(r) ? 'borracharia' : ROTA[r] || r, 'ver');
  // o que cada botão exige: módulo e as ações que bastam
  const R = {}, regra = (m, a, nomes) => nomes.split(' ').forEach(n => R[n] = [m, a.split(' ')]);
  regra('borracharia', 'criar editar', 'medir insp inspSel odos campo');
  regra('borracharia', 'editar', 'novoV editV novoT novoTem editT importar impOk lote centros lotePn jogo retirar descartar receber conserto montar montarT enviar voltar manutT voltarM mover'); regra('borracharia', 'excluir', 'delV delT');
  regra('lavagens', 'criar', 'lvNova lvAbre lvSalva'); regra('lavagens', 'criar excluir', 'lvDesc'); regra('lavagens', 'editar', 'lvCorr'); regra('lavagens', 'excluir', 'lvExc');
  regra('equipamentos', 'criar editar', 'eqConf eqOco eqUso'); regra('equipamentos', 'editar', 'eqNovo eqFrota eqEdit eqReg eqMan eqSitu'); regra('equipamentos', 'excluir', 'eqAnula');
  regra('acidentes', 'criar', 'adNovo'); regra('acidentes', 'criar editar', 'adEdit adTira adConf adRasc adDoc'); regra('acidentes', 'editar', 'adEnc adReab'); regra('acidentes', 'excluir', 'adExc'); regra('acidentes', 'gestao', 'adXls adHist');
  regra('escala', 'criar', 'esNovo'); regra('escala', 'editar', 'esEdit esSub esSit esDesf'); regra('escala', 'excluir', 'esExc'); regra('escala', 'gestao', 'esHist');
  regra('diaria', 'criar editar', 'diNovaF diPoe diDelF diCopia diSalva diDesc'); regra('diaria', 'gestao', 'diHist');
  regra('frequencia', 'gestao', 'fqXls'); regra('vencimentos', 'editar', 'vcEdita'); regra('vencimentos', 'gestao', 'vcXls');
  regra('estoque', 'criar', 'ekEnt ekSai ekTroca'); regra('estoque', 'criar editar', 'ekFim'); regra('estoque', 'editar', 'ekAju ekLote ekEpiL ekEpi1 ekIna1'); regra('estoque', 'excluir', 'ekEstn ekEstE'); regra('estoque', 'gestao', 'ekHist');
  regra('operacional', 'criar', 'opNova opDaEsc'); regra('operacional', 'editar', 'opEdita'); regra('operacional', 'excluir', 'opExc'); 
  function deixa(a, d = {}) {
    if (livre()) return true; if (a === 'ir') return rota(d.r); if (a === 'add') return Object.keys(R).some(k => ['novoV', 'inspSel', 'adNovo', 'lvNova', 'eqNovo', 'esNovo', 'ekEnt', 'opNova'].includes(k) && deixa(k)); if (a === 'ekItem' || a === 'ekCad') return pode('estoque', d.id ? 'editar' : 'criar');
    if (a === 'opImp') return pode('operacional', 'gestao') && pode('operacional', 'criar'); if (a === 'ekImp' || a === 'ekImpOk') return pode('estoque', 'gestao') && pode('estoque', 'editar');
    const x = R[a]; return !x || pode(x[0] === 'escala' && location.hash === '#oper' ? 'escala_op' : x[0], ...x[1]);
  }
  // o que não passa pela função btn (lixeira, posições do eixo, nomes da escala) some ou fica sem toque
  if (!livre() && !/\/manutencao\//.test(location.pathname)) new MutationObserver(() => { document.querySelectorAll('main button[data-a]:not([data-ok]), #dlg button[data-a]:not([data-ok])').forEach(b => { b.dataset.ok = 1; if (deixa(b.dataset.a, b.dataset)) return; if (b.classList.contains('ib')) b.remove(); else b.disabled = true; }); }).observe(document.body, { childList: true, subtree: true });
  async function chama(f, corpo) {
    let r; const c = new AbortController(), t = setTimeout(() => c.abort(), 20000);
    try { r = await fetch(`${BANCO.url.replace(/\/$/, '')}/rest/v1/rpc/${f}`, { method: 'POST', signal: c.signal, headers: { 'Content-Type': 'application/json', apikey: BANCO.chavePublica }, body: JSON.stringify(corpo) }); if (!r.ok) throw 0; r = await r.json(); }
    catch { return { erro: 'rede' }; } finally { clearTimeout(t); }
    return r;
  }
  // fotos e documentos ficam fora do banco: a função de servidor "arquivos" confere a permissão no banco e devolve o arquivo junto
  async function servidor(f, args, tempo) {
    const c = new AbortController(), t = setTimeout(() => c.abort(), tempo);
    try { const r = await fetch(`${BANCO.url.replace(/\/$/, '')}/functions/v1/arquivos`, { method: 'POST', signal: c.signal, headers: { 'Content-Type': 'application/json', apikey: BANCO.chavePublica }, body: JSON.stringify({ f, args }) }); if (!r.ok) throw 0; return await r.json(); }
    catch { return null; } finally { clearTimeout(t); }
  }
  async function arquivo(f, args) {
    const r = await servidor(f, args, 60000); if (r) return r;
    const d = await chama(f, args), so = x => x?.caminho && !x.img && !x.imagem && !x.arquivo; // sem a função, ainda dá para abrir o que não saiu do banco
    return so(d) || Object.values(d.fotos || {}).some(so) || d.linhas?.some(so) ? { erro: 'rede' } : d;
  }
  // depois de um envio, pede para tirar os arquivos do banco. Se falhar, eles esperam lá e vão no próximo pedido
  let tg = 0, gd = 0;
  function guarda(espera = 4000) { if (!self.BANCO?.url || !chave) return; clearTimeout(tg); tg = setTimeout(async () => { if (gd) return guarda(); gd = 1; try { for (let i = 0; i < 10 && chave; i++) { const r = await servidor('guardar', { chave }, 60000); if (!r || r.erro) break; try { localStorage.setItem('arquivos-dia', new Date().toDateString()); } catch {} if (!r.mais) break; } } finally { gd = 0; } }, espera); }
  const guardaDia = () => { try { if (localStorage.getItem('arquivos-dia') !== new Date().toDateString()) guarda(15000); } catch {} };
  const limpa = () => { poe(null); chave = ''; eu = null; };
  // ao abrir: '' quando pode seguir, ou a tela que falta ('entrar', 'trocar'). Sem sinal, segue com o que o aparelho já sabe
  async function iniciar() {
    if (!chave) return 'entrar'; const r = await chama('renovar', { chave });
    if (r.erro === 'chave') { limpa(); return 'entrar'; } if (r.eu) { eu = r.eu; poe({ chave, eu }); } return eu?.trocar ? 'trocar' : '';
  }
  // chega a cada leitura: se o gestor mudou as autorizações, a página recarrega assim que não houver janela aberta
  function novo(n) { if (n && JSON.stringify(n) !== JSON.stringify(eu) && !mudou) { mudou = 1; poe({ chave, eu: n }); } if (mudou && !document.querySelector('dialog[open]')) location.reload(); }
  async function apagaAparelho() { // o retrato da Manutenção que fica guardado para usar sem sinal
    await new Promise(ok => { try { const q = indexedDB.open('frota', 1); q.onupgradeneeded = () => { q.result.createObjectStore('kv'); q.result.createObjectStore('fila', { keyPath: 'n', autoIncrement: true }); }; q.onerror = q.onblocked = () => ok(); q.onsuccess = () => { const t = q.result.transaction('kv', 'readwrite'); t.objectStore('kv').clear(); t.oncomplete = t.onerror = () => { q.result.close(); ok(); }; }; } catch { ok(); } setTimeout(ok, 1500); });
  }
  async function sair() { const c = chave; limpa(); await Promise.all([chama('sair', { chave: c }), apagaAparelho()]); location.reload(); }

  const ERR = { rede: 'Sem conexão com o banco. Confira o sinal e tente de novo.', entrada: 'E-mail ou senha incorretos.', espera: 'Muitas tentativas erradas. Espere 15 minutos e tente de novo.', atual: 'A senha atual não confere.', nova: 'A senha nova precisa ter pelo menos 8 caracteres e ser diferente da atual.', chave: 'Sua sessão terminou. Entre de novo.', nome: 'Informe o nome, com pelo menos 3 letras.', email: 'Confira o e-mail.', repetido: 'Já existe um acesso com esse e-mail.', principal: 'O acesso principal não é mudado aqui.', permissao: 'Só o acesso principal cadastra pessoas.' };
  const ic = n => `<span class="i" aria-hidden="true">${n}</span>`, es = t => String(t ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
  const cSenha = (id, n, ac, h = '') => `<label class="f6">${n}<span class="acs"><input id="${id}" type="password" autocomplete="${ac}" maxlength="72" required><button type="button" class="ib" data-olho="${id}" aria-label="Mostrar a senha">${ic('visibility')}</button></span>${h ? `<small>${h}</small>` : ''}</label>`;
  document.addEventListener('click', e => { const b = e.target.closest('[data-olho]'); if (!b) return; const i = document.getElementById(b.dataset.olho), v = i.type === 'password'; i.type = v ? 'text' : 'password'; b.innerHTML = ic(v ? 'visibility_off' : 'visibility'); b.setAttribute('aria-label', v ? 'Esconder a senha' : 'Mostrar a senha'); i.focus(); });
  const camposTroca = () => cSenha('ac-atual', eu?.trocar ? 'Senha provisória' : 'Senha atual', 'current-password') + cSenha('ac-nova', 'Senha nova', 'new-password', 'Pelo menos 8 caracteres') + cSenha('ac-nova2', 'Repita a senha nova', 'new-password');
  async function troca() {
    const v = i => document.getElementById(i).value; if (v('ac-nova') !== v('ac-nova2')) return 'As duas senhas novas não são iguais.'; if (v('ac-nova').length < 8 || v('ac-nova') === v('ac-atual')) return ERR.nova;
    const r = await chama('minha_senha', { chave, atual: v('ac-atual'), nova: v('ac-nova') }); if (r.erro) return ERR[r.erro] || 'Não foi possível trocar a senha.'; eu = { ...eu, trocar: false }; poe({ chave, eu }); return '';
  }
  // tela de entrada, usada pelo sistema e pela Manutenção
  function tela(main, qual = 'entrar') {
    document.body.classList.add('campo'); if (main.querySelector(`#f-${qual}`)) return; const T = qual === 'trocar';
    main.innerHTML = `<div class="band acin"><form class="card" id="f-${qual}" novalidate><header><h1>${T ? 'Crie sua senha' : 'Entrar'}</h1><p>${T ? `Olá, ${es(eu?.nome)}. A senha que você recebeu é provisória; escolha a sua para continuar.` : antigo ? 'Os links com chave não valem mais. Agora cada pessoa entra com o próprio e-mail e senha.' : 'Use o e-mail e a senha que o gestor cadastrou para você.'}</p></header><div class="cp">${T ? camposTroca() : `<label class="f6">E-mail<input id="ac-email" type="email" inputmode="email" autocomplete="username" autocapitalize="none" spellcheck="false" maxlength="200" required></label>${cSenha('ac-senha', 'Senha', 'current-password')}`}</div><p class="err" id="ac-err" role="alert"></p><button class="btn gr1">${T ? 'Salvar e entrar' : 'Entrar'}</button>${T ? '<button type="button" class="btn txt" id="ac-sai">Sair</button>' : '<p class="mut sm">Esqueceu a senha? Peça ao gestor uma senha provisória.</p>'}</form></div>`;
    const f = main.querySelector('form'), er = f.querySelector('#ac-err'), b = f.querySelector('.gr1'); f.querySelector('#ac-sai')?.addEventListener('click', sair); f.querySelector('input').focus();
    f.onsubmit = async e => {
      e.preventDefault(); if (b.disabled) return; er.textContent = ''; const v = i => f.querySelector(i).value; if (!T && (!v('#ac-email').trim() || !v('#ac-senha'))) { er.textContent = 'Preencha o e-mail e a senha.'; return; }
      b.disabled = true; const t = b.textContent; b.textContent = 'Aguarde…'; let m = '';
      if (T) m = await troca(); else { const r = await chama('entrar', { email: v('#ac-email').trim(), senha: v('#ac-senha') }); if (r.erro) m = ERR[r.erro] || 'Não foi possível entrar.'; else { chave = r.chave; eu = r.eu; poe({ chave, eu }); if (eu.trocar) { f.remove(); return tela(main, 'trocar'); } } }
      if (m) { er.textContent = m; b.disabled = false; b.textContent = t; if (m === ERR.chave) location.reload(); } else location.reload();
    };
  }
  return { get chave() { return chave; }, get eu() { return eu; }, MODS, ACOES, FUNCOES, ERR, pode, cheio, campo, rota, deixa, chama, arquivo, guarda, guardaDia, iniciar, novo, limpa, sair, tela, camposTroca, troca };
})();

// ===== tela Acessos =====
function moduloAcessos({ $, dlg, esc, ic, btn, tag, inp, val, abrir, fechar, aviso, render, vazio, ocupado, Erro }) {
  let L = null, H = [], C = null, E = null, erro = 0, indo = 0, F = null, copiando = ''; const { MODS, ACOES, FUNCOES, ERR } = ACESSO, LINK = 'https://' + location.host + '/';
  async function le() { if (indo) return; indo = 1; const r = await ACESSO.chama('acessos', { chave: ACESSO.chave }); indo = 0; erro = !!r.erro; if (!r.erro) { L = r.itens; H = r.historico; C = r.copia; E = r.espaco; } render(); }
  const quando = t => t ? new Date(t).toLocaleString('pt-BR', { timeZone: 'America/Sao_Paulo', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '';
  const resumo = u => u.admin ? 'Todas as autorizações' : [...Object.entries(MODS).filter(([k]) => u.perms[k]).map(([k, [n]]) => n), ...u.perms.manutencao ? ['Manutenção'] : []].join(', ') || 'Nenhum módulo liberado';
  // cópia de segurança: o banco entrega uma tabela por vez e o arquivo é montado aqui, no computador de quem baixou
  const cartaoCopia = () => { const d = C ? Math.floor((Date.now() - new Date(C)) / 864e5) : null, velha = d == null || d >= 7; return `<section class="card" id="ac-cop"><header><h2>Cópia de segurança</h2><p>Baixa todos os dados do sistema em um arquivo, sem as senhas. Faça uma por semana.</p></header><div class="row sp"><p>${tag(velha ? 1 : 0, d == null ? 'Nenhuma cópia feita ainda' : `Última cópia em ${quando(C)}`)}</p>${btn('acCopiaBanco', 'download', copiando || 'Baixar cópia', velha ? '' : 'ton')}</div><p class="mut sm">O arquivo tem dados pessoais da equipe. Guarde em lugar seguro, fora deste computador, e não envie por mensagem.</p></section>`; };
  // espaço do plano gratuito do Supabase: 500 MB de banco e 1 GB de arquivos
  const cartaoEspaco = () => { if (!E) return ''; const mb = b => b >= 1e9 ? `${(b / 1e9).toLocaleString('pt-BR', { maximumFractionDigits: 1 })} GB` : `${(b / 1e6).toLocaleString('pt-BR', { maximumFractionDigits: b < 1e7 ? 1 : 0 })} MB`, L = [['Dados do sistema', E.banco, 5e8], ['Fotos e documentos', E.arquivos, 1e9]], pct = (v, m) => Math.round(v / m * 100), k = p => p >= 90 ? 2 : p >= 70 ? 1 : 0, pior = Math.max(...L.map(([, v, m]) => pct(v, m)));
    return `<section class="card" id="ac-esp"><header><h2>Espaço usado</h2><p>Limites do plano gratuito do banco de dados.</p></header>${L.map(([n, v, m]) => { const p = pct(v, m); return `<div class="esp"><div class="row sp"><b>${n}</b><span class="n">${mb(v)} de ${mb(m)} (${p}%)</span></div><div class="espb k${k(p)}" role="meter" aria-label="${n}" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${Math.min(p, 100)}"><i style="width:${Math.min(Math.max(p, .5), 100)}%"></i></div></div>`; }).join('')}<p>${tag(k(pior), pior >= 90 ? 'Quase cheio' : pior >= 70 ? 'Está enchendo' : 'Há espaço de sobra')}${pior >= 70 ? ' Quando encher, o sistema para de gravar. Planeje a mudança para o plano pago.' : ''}</p><p class="mut sm">Fotos de lavagem são apagadas 12 meses depois da lavagem. O registro da lavagem continua. Documentos de acidentes, pneus, equipamentos e manutenção não são apagados.${E.fila ? ` ${E.fila === 1 ? '1 arquivo aguarda' : `${E.fila} arquivos aguardam`} para sair do banco.` : ''}</p></section>`; };
  async function copiar() {
    if (copiando) return; const passo = t => { copiando = t; const b = document.querySelector('[data-a=acCopiaBanco]'); if (b) { b.disabled = !!t; b.lastChild.textContent = t || 'Baixar cópia'; } }, pede = async d => { for (let i = 0; ; i++) { const q = { chave: ACESSO.chave, ...d }, r = /(fotos|anexos)$/.test(d.tabela || '') ? await ACESSO.arquivo('copia_seguranca', q) : await ACESSO.chama('copia_seguranca', q); if (!r.erro) return r; if (i > 1 || ['chave', 'permissao', 'dados'].includes(r.erro)) throw r; await new Promise(f => setTimeout(f, 1500)); } };
    try {
      passo('Preparando…'); const { tabelas, agora } = await pede({}), partes = [`{"sistema":"Santiago","feita_em":${JSON.stringify(agora)},"tabelas":{`]; let n = 0, faltam = 0;
      for (const t of tabelas) { passo(`Copiando ${++n} de ${tabelas.length}`); const T = []; for (let pular = 0; ;) { const r = await pede({ tabela: t, pular }); T.push(...r.linhas); faltam += r.faltam || 0; if (!r.mais) break; pular = T.length; } partes.push(`${n > 1 ? ',' : ''}\n${JSON.stringify(t)}:${JSON.stringify(T)}`); }
      partes.push('}}'); let b = new Blob(partes, { type: 'application/json' }), nome = `santiago-copia-${new Date().toLocaleDateString('sv-SE', { timeZone: 'America/Sao_Paulo' })}.json`;
      if (self.CompressionStream) { b = await new Response(b.stream().pipeThrough(new CompressionStream('gzip'))).blob(); nome += '.gz'; }
      const a = document.createElement('a'); a.href = URL.createObjectURL(b); a.download = nome; document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(a.href), 60000);
      await pede({ tabela: 'fim' }); passo(''); aviso(faltam ? `Cópia baixada, mas ${faltam === 1 ? '1 foto ou documento não foi encontrado' : `${faltam} fotos ou documentos não foram encontrados`}.` : 'Cópia baixada. Guarde o arquivo em lugar seguro.'); await le();
    } catch { passo(''); aviso('A cópia não terminou. Confira o sinal e tente de novo.'); }
  }
  function tela() {
    if (!L && !erro && !indo) setTimeout(le); const cab = `<div class="band hero"><div class="topo"><div><h1>Acessos</h1><p class="mut" style="margin-top:6px">Quem entra no sistema e o que cada pessoa pode fazer. Só você vê esta tela.</p></div><div class="row">${btn('acNovo', 'person_add', 'Novo usuário', 'yel gr1')}</div></div></div>`;
    if (!L) return cab + `<div class="band">${erro ? vazio('cloud_off', 'Não foi possível abrir', 'Confira o sinal e tente de novo.', btn('acLe', 'refresh', 'Tentar de novo')) : '<p class="mut">Carregando…</p>'}</div>`;
    return cab + `<div class="band pnl"><div class="eqs">${L.map(u => `<${u.admin ? 'div' : 'button type="button" data-a="acEdita" data-id="' + esc(u.id) + '"'} class="eqc"><span class="bis">${ic(u.admin ? 'shield_person' : 'person', 1)}</span><div class="acu"><h3>${esc(u.nome)}</h3><p class="mut sm">${esc(u.email)}</p><p class="sm">${esc(resumo(u))}</p><p class="mut sm">${u.ultimo ? `Último acesso em ${quando(u.ultimo)}` : 'Ainda não entrou'}</p>${u.admin ? tag(0, 'Acesso principal') : !u.ativo ? tag(2, 'Bloqueado') : u.trocar ? tag(1, 'Senha provisória') : tag(0, 'Ativo')}</div></${u.admin ? 'div' : 'button'}>`).join('')}</div>${L.length < 2 ? '<p class="mut">Só você tem acesso. Crie um usuário para cada pessoa que lança informações.</p>' : ''}
      ${cartaoEspaco()}
      ${cartaoCopia()}
      ${H.length ? `<section class="card"><header><h2>Últimas mudanças</h2><p>O que foi alterado nos acessos</p></header><ul class="lt pc">${H.slice(0, 15).map(h => `<li><span><b>${esc(h.por)}</b> ${esc(h.acao)}${/^trocou|cópia/.test(h.acao) ? '' : `: ${esc(h.alvo)}`}</span><span class="mut sm">${quando(h.quando)}</span></li>`).join('')}</ul></section>` : ''}</div>`;
  }
  const sorteia = () => { const A = 'abcdefghjkmnpqrstuvwxyz23456789', r = crypto.getRandomValues(new Uint32Array(10)); return [...r].map((x, i) => (i === 5 ? '-' : '') + A[x % A.length]).join(''); };
  const TUDO = Object.keys(ACOES), PRONTOS = { nada: ['Limpar', () => ({})], ver: ['Só visualizar tudo', () => Object.fromEntries(Object.keys(MODS).map(k => [k, ['ver', 'gestao']]))], lanca: ['Lançar no dia a dia', () => Object.fromEntries(Object.keys(MODS).map(k => [k, ['borracharia', 'lavagens', 'equipamentos', 'diaria', 'operacional', 'acidentes'].includes(k) ? ['ver', 'criar'] : ['ver']]))], tudo: ['Tudo, menos cadastrar pessoas', () => ({ ...Object.fromEntries(Object.keys(MODS).map(k => [k, TUDO])), manutencao: 'Gestor / Engenheiro de Frota' })] };
  const marca = p => { dlg.querySelectorAll('[data-m]').forEach(c => c.checked = (p[c.dataset.m] || []).includes(c.dataset.p)); $('ac-man').value = p.manutencao || ''; };
  const lePerms = () => { const p = {}; dlg.querySelectorAll('[data-m]:checked').forEach(c => (p[c.dataset.m] ??= []).push(c.dataset.p)); if ($('ac-man').value) p.manutencao = $('ac-man').value; return p; };
  document.addEventListener('change', e => { const c = e.target; if (!c.dataset?.m || !dlg.contains(c)) return; const G = [...dlg.querySelectorAll(`[data-m="${c.dataset.m}"]`)]; if (c.dataset.p === 'ver') { if (!c.checked) G.forEach(x => x.checked = false); } else if (c.checked) G.find(x => x.dataset.p === 'ver').checked = true; });
  const manda = async d => { const r = await ACESSO.chama('gravar_acesso', { chave: ACESSO.chave, dados: d }); if (r.erro) throw new Erro(ERR[r.erro === 'nova' ? 'curta' : r.erro] || (r.erro === 'nova' ? 'A senha provisória precisa ter pelo menos 8 caracteres.' : 'Não foi possível salvar.')); await le(); return r; };
  const formularios = {
    acUser: ({ id }) => {
      const u = id ? L.find(x => x.id === id) : { nome: '', email: '', perms: {}, ativo: true }; if (!u) return null;
      return { tit: id ? `Acesso de ${u.nome}` : 'Novo usuário', xl: 1, ok: id ? 'Salvar' : 'Criar usuário', extra: id ? btn('acExc', 'delete', 'Excluir', 'txt', { id }) : '', corpo: `<div class="cp">${inp('ac-nome', 'Nome completo', u.nome, { h: 'Aparece em tudo que a pessoa lançar' })}${inp('ac-mail', 'E-mail', u.email, { t: 'email' })}${inp('ac-prov', id ? 'Nova senha provisória' : 'Senha provisória', id ? '' : sorteia(), { h: id ? 'Só preencha se a pessoa esqueceu a senha' : 'A pessoa cria a própria senha ao entrar' })}${id ? inp('ac-ativo', 'Situação', u.ativo ? '1' : '0', { op: [['1', 'Ativo'], ['0', 'Bloqueado']] }) : ''}</div>
        <h3>Autorizações</h3><div class="row"><span class="mut sm">Começar com:</span>${Object.entries(PRONTOS).map(([k, [n]]) => `<button type="button" class="chip" data-a="acPronto" data-k="${k}">${n}</button>`).join('')}</div>
        <div class="acm">${Object.entries(MODS).map(([m, [n, i, h]]) => `<fieldset><legend>${ic(i)}${n}</legend><div class="acp">${Object.entries(ACOES).filter(([a]) => h[a] !== '').map(([a, t]) => `<label><input type="checkbox" data-m="${m}" data-p="${a}"><span><b>${t}</b>${h[a] ? `<small>${h[a]}</small>` : ''}</span></label>`).join('')}</div></fieldset>`).join('')}<fieldset><legend>${ic('build')}Manutenção</legend><label class="acf">Função na Manutenção<select id="ac-man"><option value="">Sem acesso</option>${Object.entries(FUNCOES).map(([k, t]) => `<option value="${esc(k)}">${esc(t)}</option>`).join('')}</select></label></fieldset></div>`,
        pronto: () => marca(u.perms), envia: () => ocupado(async () => {
          const d = { ...id ? { id } : {}, nome: val('ac-nome'), email: val('ac-mail'), perms: lePerms(), ativo: val('ac-ativo') !== '0' }, sn = val('ac-prov'); if (sn || !id) d.senha = sn; if (d.nome.length < 3) throw new Erro(ERR.nome); if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(d.email)) throw new Erro(ERR.email); if (d.senha != null && d.senha.length < 8) throw new Erro('A senha provisória precisa ter pelo menos 8 caracteres.');
          if (!Object.keys(d.perms).length) throw new Erro('Marque pelo menos uma autorização.'); await manda(d); if (d.senha && d.ativo) { F = d; abrir('acPronta'); } else { fechar(); aviso('Acesso salvo.'); } }) };
    },
    acPronta: () => ({ tit: 'Pronto, envie para a pessoa', corpo: `<p>A senha é provisória e só aparece agora. No primeiro acesso, ${esc(F.nome)} cria a própria senha.</p><div class="fic"><div><span>Endereço</span><b>${LINK}</b></div><div><span>E-mail</span><b>${esc(F.email)}</b></div><div><span>Senha provisória</span><b>${esc(F.senha)}</b></div></div><div class="row">${btn('acCopia', 'content_copy', 'Copiar mensagem')}</div>` }),
    acExc: ({ id }) => { const u = L.find(x => x.id === id); return u && { tit: `Excluir o acesso de ${u.nome}?`, ok: 'Excluir acesso', per: 1, corpo: '<p>A pessoa sai do sistema na hora. O que ela já lançou continua guardado com o nome dela.</p>', envia: () => ocupado(async () => { await manda({ id, excluir: true }); fechar(); aviso('Acesso excluído.'); }) }; },
    acSenha: () => ({ tit: 'Trocar minha senha', ok: 'Trocar senha', corpo: `<div class="cp">${ACESSO.camposTroca()}</div><p class="mut sm">Os outros aparelhos em que você entrou vão pedir a senha nova.</p>`, envia: () => ocupado(async () => { const m = await ACESSO.troca(); if (m) throw new Erro(m); fechar(); aviso('Senha trocada.'); }) }),
    acConta: () => { const e = ACESSO.eu; return e && { tit: e.nome, corpo: `<p class="mut">${esc(e.email)}${e.admin ? ', acesso principal' : ''}</p><div class="ops"><button type="button" data-a="acSenha">${ic('password')}<b>Trocar minha senha</b><span>Vale para todos os aparelhos</span></button>${e.admin ? `<button type="button" data-a="ir" data-r="acessos">${ic('manage_accounts')}<b>Acessos</b><span>Usuários e autorizações</span></button>` : ''}<button type="button" data-a="acSai">${ic('logout')}<b>Sair</b><span>Neste aparelho</span></button></div>` }; },
  };
  const acoes = {
    acNovo: () => abrir('acUser'), acEdita: d => abrir('acUser', { id: d.id }), acExc: d => abrir('acExc', { id: d.id }), acLe: () => { erro = 0; le(); }, acCopiaBanco: () => copiar(), acPronto: d => marca(PRONTOS[d.k][1]()), acConta: () => abrir('acConta'), acSenha: () => abrir('acSenha'), acSai: () => ACESSO.sair(),
    acCopia: async () => { const t = `Sistema Santiago\n${LINK}\nE-mail: ${F.email}\nSenha provisória: ${F.senha}\nAo entrar, crie a sua senha.`; try { await navigator.clipboard.writeText(t); aviso('Mensagem copiada.'); } catch { aviso('Este navegador não copiou. Selecione e copie os dados acima.'); } },
  };
  return { tela, formularios, acoes };
}

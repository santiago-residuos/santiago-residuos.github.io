// Manutenção e pneus: acesso, leitura, gravação com fila sem internet e cálculos usados pelas telas. As regras valem no banco (banco-frota-regras.sql).
const $ = id => document.getElementById(id), main = $('main'), dlg = $('dlg');
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const ic = (n, f) => `<span class="i${f ? ' f' : ''}" aria-hidden="true">${n}</span>`;
const attrs = d => Object.entries(d).map(([k, v]) => v == null ? '' : ` data-${k}="${esc(v)}"`).join('');
const btn = (a, icon, txt, cls = '', d = {}) => `<button type="button" class="btn ${cls}" data-a="${a}"${attrs(d)}>${icon ? ic(icon) : ''}${esc(txt)}</button>`;
const TZ = 'America/Sao_Paulo', uid = () => crypto.randomUUID ? crypto.randomUUID().replace(/-/g, '') : Array.from(crypto.getRandomValues(new Uint8Array(16)), b => b.toString(16).padStart(2, '0')).join('');
const num = (v, c = 0) => v == null || v === '' ? '–' : Number(v).toLocaleString('pt-BR', { minimumFractionDigits: 0, maximumFractionDigits: c });
const fix = (v, c = 1) => v == null ? '–' : Number(v).toLocaleString('pt-BR', { minimumFractionDigits: c, maximumFractionDigits: c });
const brl = v => v == null ? '–' : Number(v).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const dia = v => new Date(v).toLocaleDateString('sv-SE', { timeZone: TZ }); // aaaa-mm-dd no fuso de São Paulo
const hoje = () => dia(Date.now());
const dbr = s => !s ? '–' : /^\d{4}-\d\d-\d\d$/.test(s) ? s.split('-').reverse().join('/') : new Date(s).toLocaleDateString('pt-BR', { timeZone: TZ });
const dhr = s => !s ? '–' : new Date(s).toLocaleString('pt-BR', { timeZone: TZ, day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }).replace(',', '');
const dloc = s => { const d = new Date(s ?? Date.now()); return d.toLocaleString('sv-SE', { timeZone: TZ }).slice(0, 16).replace(' ', 'T'); };
const deLoc = s => s ? new Date(s + ':00-03:00').toISOString() : null; // campo de data e hora sempre em horário de Brasília
const diasAte = s => Math.round((Date.parse(s + 'T12:00:00Z') - Date.parse(hoje() + 'T12:00:00Z')) / 864e5);
const faz = s => { const m = Math.max(0, (Date.now() - Date.parse(s)) / 6e4); return m < 60 ? `${Math.round(m)} min` : m < 2880 ? `${Math.round(m / 60)} h` : `${Math.round(m / 1440)} dias`; };
const qtd = (n, s, p) => `${num(n)} ${n === 1 ? s : p}`;
const chave = s => String(s ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9]/g, '');
// 1.234,5 / 1234,5 / 1.234 (milhar) / 12.5
function lerNum(t) { let s = String(t ?? '').trim().replace(/\s/g, ''); if (!s) return null; s = s.includes(',') ? s.replace(/\./g, '').replace(',', '.') : /^\d{1,3}(\.\d{3})+$/.test(s) ? s.replace(/\./g, '') : s; return /^-?\d+(\.\d+)?$/.test(s) ? +s : NaN; }
const nf = v => v == null ? '' : String(v).replace('.', ',');

const KI = ['check_circle', 'warning', 'error'];
const tag = (n, txt) => `<span class="tag${n == null ? '' : ' k' + n}">${ic(n == null ? 'help' : KI[n], n != null)}${esc(txt)}</span>`;
const vazio = (i, t, p, b = '') => `<div class="vaz">${ic(i)}<h2>${esc(t)}</h2><p>${esc(p)}</p>${b ? `<div class="row" style="justify-content:center">${b}</div>` : ''}</div>`;

const ADM = 'Administrador', GES = 'Gestor / Engenheiro de Frota', PCM = 'PCM', MEC = 'Mecânico / Técnico', BOR = 'Borracheiro / Técnico de Pneus', ALM = 'Almoxarife', MOT = 'Motorista', PERFIS = [ADM, GES, PCM, MEC, BOR, ALM, MOT];
let D = null; // retrato dos dados que o perfil pode ver
const PLAN = [GES, PCM], OFI = [GES, PCM, MEC, BOR], BORR = [GES, PCM, BOR];
const pode = (...p) => !!D && (D.eu.perfil === ADM || p.flat().includes(D.eu.perfil));
const lanca = () => D?.em_uso;

// ===== acesso =====
const guarda = { ler: k => { try { return localStorage.getItem(k); } catch { return null; } }, por: (k, v) => { try { v == null ? localStorage.removeItem(k) : localStorage.setItem(k, v); } catch {} } };
let demo = guarda.ler('frota-modo') === 'demo', CH = '', ses = null;
{ const m = location.hash.match(/^#(chave|demo)-([a-f0-9]{32,64})$/);
  if (m) { demo = m[1] === 'demo'; guarda.por('frota-modo', demo ? 'demo' : null); guarda.por(demo ? 'frota-demo' : 'frota-chave', m[2]); guarda.por(demo ? 'frota-demo-sessao' : 'frota-sessao', null); history.replaceState(null, '', location.pathname + '#inicio'); } }
const kSes = () => demo ? 'frota-demo-sessao' : 'frota-sessao', kChave = () => demo ? guarda.ler('frota-demo') : guarda.ler('frota-chave') || guarda.ler('pneus-chave');
function acharChave() { try { ses = JSON.parse(guarda.ler(kSes()) || 'null'); } catch { ses = null; } if (ses && ses.ate < Date.now()) { guarda.por(kSes(), null); ses = null; } CH = ses?.chave || kChave() || ''; }
acharChave();
const BK = () => (demo && self.BANCO_DEMO) || self.BANCO;
class SemRede extends Error {}
async function rpc(f, corpo, ch = CH, tempo = 20000) {
  const b = BK(), c = new AbortController(), t = setTimeout(() => c.abort(), tempo); let r;
  try { r = await fetch(`${b.url.replace(/\/$/, '')}/rest/v1/rpc/${f}`, { method: 'POST', signal: c.signal, headers: { 'Content-Type': 'application/json', apikey: b.chavePublica }, body: JSON.stringify({ chave: ch, ...corpo }) }); if (r.status >= 500 || r.status === 429) throw 0; }
  catch { throw new SemRede('Sem conexão com o banco.'); } finally { clearTimeout(t); }
  if (!r.ok) throw new Erro('O banco recusou o pedido. Atualize a tela e tente de novo.');
  return r.json();
}
class Erro extends Error {}

// ===== guarda no aparelho =====
const base = new Promise((ok, no) => { const r = indexedDB.open('frota', 1); r.onupgradeneeded = () => { r.result.createObjectStore('kv'); r.result.createObjectStore('fila', { keyPath: 'n', autoIncrement: true }); }; r.onsuccess = () => ok(r.result); r.onerror = () => no(r.error); }).catch(() => null);
async function bd(loja, modo, f) { const b = await base; if (!b) return null; return new Promise((ok, no) => { const t = b.transaction(loja, modo), q = f(t.objectStore(loja)); t.oncomplete = () => ok(q?.result); t.onerror = t.onabort = () => no(t.error); }); }
const kRet = () => (demo ? 'demo' : 'real') + ':' + CH.slice(0, 12);

// ===== leitura =====
let semRede = false, semAcesso = '', FILA = [], ultima = 0, X = {};
function indexar() {
  const I = (L, k = 'id') => new Map((L || []).map(x => [x[k], x]));
  X = { V: I(D.veiculos, 'id_veiculo'), P: I(D.pneus), O: I(D.os), G: I(D.pessoas), PR: I(D.produtos), FO: I(D.fornecedores), CC: I(D.centros), PL: I(D.planos, 'id_plano'), PP: I(D.par_pneu, 'id_parametro'), CA: I(D.calib, 'id_veiculo'), POS: new Map(), MON: new Map(), F: new Map((D.falhas || []).map(f => [f[0], { id: f[0], pai: f[1], n: f[2], nome: f[3] }])) };
  for (const l of D.posicoes || []) (X.POS.get(l.v) || X.POS.set(l.v, []).get(l.v)).push(l);
  for (const p of D.pneus || []) if (p.v) X.MON.set(p.v + '|' + p.pos, p);
  for (const p of D.pneus || []) p.n = nivelPneu(p);
}
let lendo = null, ciclos = 0;
async function puxar(tudo) {
  if (lendo) { await lendo; if (!tudo) return; }
  return lendo = (async () => {
    try {
      const r = await rpc('frota_ler', { versao: tudo || ++ciclos % 20 === 0 ? null : D?.v ?? null }); const antes = semRede; semRede = false; ultima = Date.now();
      if (r.erro) { if (ses) { guarda.por(kSes(), null); acharChave(); lendo = null; return puxar(1); } semAcesso = r.erro; D = null; render(); return; }
      semAcesso = ''; if (!r.igual) { D = r; indexar(); bd('kv', 'readwrite', s => s.put(r, kRet())).catch(() => {}); render(); } else if (antes) render();
    } catch (e) { if (!(e instanceof SemRede)) throw e; if (!semRede) { semRede = true; render(); } }
  })().catch(e => console.error(e)).finally(() => { lendo = null; });
}
const detalhes = new Map(); // detalhe já aberto continua disponível sem sinal
async function ver(o_que, id = null, antes = null) {
  const k = `${kRet()}:${o_que}:${id}`;
  try { const r = await rpc('frota_ver', { o_que, id, antes }); if (r.erro) throw new Erro(r.erro); if (o_que !== 'auditoria' && o_que !== 'anexo') { detalhes.set(k, r); if (o_que !== 'usuarios') bd('kv', 'readwrite', s => s.put(r, k)).catch(() => {}); } return r; }
  catch (e) { if (!(e instanceof SemRede)) throw e; const g = detalhes.get(k) || await bd('kv', 'readonly', s => s.get(k)).catch(() => null); if (g) return { ...g, guardado: 1 }; throw new Erro('Sem internet, e este registro ainda não foi aberto neste aparelho.'); }
}

// ===== gravação =====
// O que se lança no pátio e na oficina entra na fila quando não há sinal; o banco reconhece a mesma operação e não grava duas vezes.
const NA_FILA = new Set(['leitura', 'checklist', 'anomalia', 'sulco', 'calibracao', 'movimentar', 'conserto', 'os_item', 'os_status', 'os_peca', 'mo_iniciar', 'mo_parar', 'mo_lancar', 'foto', 'sucata', 'pneu_estoque', 'pneu_etiqueta', 'abastecer']);
const lerFila = async () => { FILA = ((await bd('fila', 'readonly', s => s.getAll()).catch(() => [])) || []).filter(x => x.demo === demo); };
let EM = null; // ao corrigir um lançamento recusado, vale a hora em que ele foi feito
async function fazer(acao, dados = {}, titulo = 'Lançamento', op = uid(), tempo = 45000) {
  dados = { em: EM || new Date().toISOString(), ...dados }; const enfileira = async () => { if (!await base) throw new Erro('Sem internet, e este navegador não permite guardar o lançamento. Tente de novo com sinal.'); await bd('fila', 'readwrite', s => s.add({ op, acao, dados, titulo, em: dados.em, ch: CH, quem: D?.eu.nome, demo })); await lerFila(); render(); return { fila: true }; };
  if (NA_FILA.has(acao) && (navigator.onLine === false || FILA.some(x => !x.erro))) { const r = await enfileira(); enviarFila(); return r; } // mantém a ordem dos lançamentos
  let pin = null;
  for (;;) {
    let r; try { r = await rpc('frota_fazer', { id: op, acao, dados, pin }, CH, tempo); } catch (e) { if (e instanceof SemRede && NA_FILA.has(acao)) return enfileira(); if (e instanceof SemRede) throw new Erro('Sem conexão com o banco. O que você digitou continua aqui; tente de novo.'); throw e; }
    if (r.pin) { pin = await pedirPin(r.pin, r.erro); if (pin == null) throw new Erro('Nada foi gravado: faltou o PIN.'); continue; }
    if (r.erro) throw new Erro(r.erro);
    detalhes.clear(); await puxar(); return r;
  }
}
let enviando = false;
async function enviarFila() {
  if (enviando) return; enviando = true; let foi = 0;
  try {
    await lerFila();
    for (const x of FILA.filter(x => !x.erro)) {
      let r; try { r = await rpc('frota_fazer', { id: x.op, acao: x.acao, dados: x.dados }, x.ch, 60000); } catch (e) { if (e instanceof SemRede) break; r = { erro: e.message }; }
      if (r.erro) await bd('fila', 'readwrite', s => s.put({ ...x, erro: r.erro })); else { await bd('fila', 'readwrite', s => s.delete(x.n)); foi++; }
    }
    if (foi) { await puxar(1); avisar(`${qtd(foi, 'lançamento enviado', 'lançamentos enviados')}.`); }
  } finally { enviando = false; await lerFila(); if (foi || FILA.some(x => x.erro)) render(); }
}

// ===== cálculos de tela =====
const parDe = p => X.PP.get(p.par) || X.PP.get('geral') || {};
const nSulco = (m, r) => m == null ? null : m <= r.sulco_retirada || m < 1.6 ? 2 : m <= r.sulco_atencao ? 1 : 0;
const nPsi = (v, alvo, r) => { if (v == null || !alvo) return null; const d = Math.abs(v - alvo) / alvo * 100; return d > r.psi_critico_pct ? 2 : d > r.psi_tolerancia_pct ? 1 : 0; };
const psiAgora = p => p.psi ? p.psi.a ?? p.psi.e : null; // depois do ajuste vale a pressão ajustada
const par2 = p => { const l = X.POS.get(p.v)?.find(l => l.p === p.pos); return l?.g ? X.MON.get(p.v + '|' + l.g) : null; };
// problemas do pneu montado: sulco, pressão, prazo e diferença para o geminado
function avisosPneu(p) {
  const r = parDe(p), A = []; const s = nSulco(p.sulco?.m, r); if (s === 2) A.push([2, `Sulco ${fix(p.sulco.m)} mm: retirar`]); else if (s === 1) A.push([1, `Sulco ${fix(p.sulco.m)} mm: planejar retirada`]);
  if (p.v && p.pos && !p.pos.startsWith('EST')) {
    const d = p.psi ? Math.floor((Date.now() - Date.parse(p.psi.em)) / 864e5) : null, n = nPsi(psiAgora(p), p.alvo ?? p.psi?.alvo, r);
    if (d == null) A.push([2, 'Sem calibração neste veículo']); else if (d > r.dias_calibracao) A.push([2, `Calibração atrasada (${d} dias)`]); else if (d >= r.dias_calibracao - 2) A.push([1, 'Calibração vencendo']);
    if (n) A.push([n, `Pressão ${num(psiAgora(p), 1)} PSI; alvo ${num(p.alvo ?? p.psi.alvo, 1)}`]);
    const g = par2(p); if (g) { if (p.sulco && g.sulco && Math.abs(p.sulco.m - g.sulco.m) > r.sulco_dif_geminado) A.push([1, `${fix(Math.abs(p.sulco.m - g.sulco.m))} mm de diferença para o geminado ${g.fogo}`]); if (p.psi && g.psi && Math.abs(psiAgora(p) - psiAgora(g)) > r.psi_dif_geminado) A.push([2, `${num(Math.abs(psiAgora(p) - psiAgora(g)), 1)} PSI de diferença para o geminado ${g.fogo}`]); }
  }
  return A.sort((a, b) => b[0] - a[0]);
}
const nivelPneu = p => { const A = avisosPneu(p); return A.length ? A[0][0] : p.sulco || p.psi ? 0 : null; };
const nomePos = (v, pos) => { const l = X.POS.get(v)?.find(l => l.p === pos); if (!l) return pos || ''; if (l.f === 'Estepe') return pos === 'EST' ? 'Estepe' : 'Estepe ' + pos.slice(3); return `${l.e}º eixo, ${l.l.toLowerCase()}${l.r === 'Simples' ? '' : ' ' + l.r.toLowerCase()}`; };
const vNome = id => X.V.get(id)?.prefixo || (id ? 'Veículo inativo' : 'Sem veículo');
const caminho = id => { const o = []; for (let f = X.F?.get(id); f; f = X.F.get(f.pai)) o.unshift(f.nome); return o.join(' › '); };
const ABERTA = o => o.status !== 'Encerrada' && o.status !== 'Cancelada';
const kSit = { Operando: 0, 'Em Manutenção Preventiva': 1, 'Em Manutenção Corretiva': 1, 'Aguardando Peça': 1, 'Parado / Indisponível': 2, Desmobilizado: null };
const kOs = { Aberta: 2, 'Triagem/Diagnóstico': 1, 'Aguardando Peça/Aprovação': 1, 'Em Execução': 1, 'Em Teste/Qualidade': 1, Encerrada: 0, Cancelada: null };

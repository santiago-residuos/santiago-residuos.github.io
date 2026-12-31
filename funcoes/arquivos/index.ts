// Função de servidor "arquivos": guarda fotos e documentos no depósito fechado do Supabase e entrega de volta a quem pode ver.
// Quem decide a permissão continua sendo o banco: cada pedido passa pela mesma função SQL de sempre, com a sessão da pessoa.
// Publicar com verify_jwt desligado: a sessão do sistema (campo "chave") é conferida pelo banco em todo pedido.
import { Buffer } from 'node:buffer';
const U = Deno.env.get('SUPABASE_URL'), K = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') || '{}').default || Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
const D = 'arquivos', VER = ['ver_foto', 'ver_lavagem', 'ver_anexo_equipamento', 'ver_anexo_acidente', 'frota_ver', 'copia_seguranca'];
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'apikey, content-type, authorization, x-client-info', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
const cab = (k) => ({ apikey: k, ...(k.startsWith('eyJ') ? { Authorization: `Bearer ${k}` } : {}) });
const diz = (o, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...CORS, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } });

async function rpc(f, corpo, k = K) {
  const r = await fetch(`${U}/rest/v1/rpc/${f}`, { method: 'POST', headers: { ...cab(k), 'Content-Type': 'application/json' }, body: JSON.stringify(corpo) });
  if (!r.ok) throw new Error(`${f}: ${r.status}`);
  const t = await r.text(); return t ? JSON.parse(t) : null;
}
const onde = (c) => `${U}/storage/v1/object/${D}/${c.split('/').map(encodeURIComponent).join('/')}`;
// null só quando o arquivo realmente não existe; falha de rede vira erro, para ninguém confundir as duas coisas
async function baixa(c) {
  const r = await fetch(onde(c), { headers: cab(K) }); if (r.ok) return Buffer.from(await r.arrayBuffer());
  const m = await r.json().catch(() => ({})); if (r.status === 404 || String(m.statusCode) === '404') return null;
  throw new Error(`baixar: ${r.status}`);
}
async function apaga(L) {
  const r = await fetch(`${U}/storage/v1/object/${D}`, { method: 'DELETE', headers: { ...cab(K), 'Content-Type': 'application/json' }, body: JSON.stringify({ prefixes: L }) });
  if (!r.ok) throw new Error(`apagar: ${r.status}`); await r.body?.cancel();
}

async function guardar(chave) {
  const q = await rpc('arq_fila', { sessao: chave }); if (q.erro) return q; let foi = 0, falhou = 0;
  if (q.apagar.length) { await apaga(q.apagar); await rpc('arq_apagado', { caminhos: q.apagar }); }
  for (const x of q.itens) {
    try {
      const s = await rpc('arq_ler', { t: x.t, id: x.id }); if (!s) continue; const b = Buffer.from(s, 'base64');
      const r = await fetch(onde(x.destino), { method: 'POST', headers: { ...cab(K), 'Content-Type': x.tipo, 'x-upsert': 'true' }, body: b }); if (!r.ok) throw new Error(`guardar: ${r.status} ${(await r.text()).slice(0, 200)}`); await r.body?.cancel();
      const v = await baixa(x.destino); if (!v || !v.equals(b)) throw new Error('a cópia não confere'); // só libera o banco depois de ler de volta
      if (await rpc('arq_movido', { t: x.t, id: x.id })) foi++; else await apaga([x.destino]);
    } catch (e) { falhou++; console.error(x.t, String(e)); }
  }
  return { foi, falhou, mais: q.mais && !falhou };
}

async function abrir(f, args, k) {
  const r = await rpc(f, args, k); if (!r || r.erro) return r;
  if (f === 'copia_seguranca') {
    for (const x of r.linhas || []) if (x.caminho) {
      const b = await baixa(x.caminho); if (!b) { r.faltam = (r.faltam || 0) + 1; continue; }
      const c = 'arquivo' in x ? 'arquivo' : 'imagem'; x[c] = args.tabela === 'pneus.fotos' ? 'data:image/jpeg;base64,' + b.toString('base64') : '\\x' + b.toString('hex'); x.caminho = null;
    }
    return r;
  }
  if (f === 'ver_lavagem') { for (const x of Object.values(r.fotos || {})) if (x.caminho) { const b = await baixa(x.caminho); if (b) x.img = 'data:image/jpeg;base64,' + b.toString('base64'); else x.falta = true; delete x.caminho; } return r; }
  if (r.caminho && !r.arquivo && !r.imagem) {
    const b = await baixa(r.caminho); if (!b) return { erro: 'sem_arquivo' }; const s = b.toString('base64');
    if (f.startsWith('ver_anexo')) r.arquivo = s; else r.imagem = `data:${r.tipo || 'image/jpeg'};base64,${s}`; delete r.caminho;
  }
  return r;
}

Deno.serve(async (q) => {
  if (q.method === 'OPTIONS') return new Response(null, { headers: CORS });
  if (q.method !== 'POST') return diz({ erro: 'dados' }, 405);
  try {
    const { f, args } = await q.json(), k = q.headers.get('apikey') || '';
    if (typeof args?.chave !== 'string' || !args.chave || !k) return diz({ erro: 'chave' });
    if (f === 'guardar') return diz(await guardar(args.chave));
    return VER.includes(f) ? diz(await abrir(f, args, k)) : diz({ erro: 'dados' }, 400);
  } catch (e) { console.error(String(e)); return diz({ erro: 'servidor' }, 502); }
});

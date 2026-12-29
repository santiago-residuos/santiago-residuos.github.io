// Guarda as telas no aparelho para abrir sem internet. Os dados ficam no IndexedDB (nucleo.js), não aqui.
const V = 'manut-54', BASE = ['./', '../versao.js?v=54', '../config.js?v=54', '../acesso.js?v=54', '../style.css?v=54', 'estilo.css?v=54', 'nucleo.js?v=54', 'telas.js?v=54', 'painel.js?v=54', 'gestao.js?v=54', 'acoes.js?v=54', 'jsqr.min.js', 'qrcode.min.js', 'app.webmanifest', '../marca/icone.svg', '../marca/icone-192.png', '../marca/santiago-branco.svg', '../marca/santiago-verde.svg'];
self.addEventListener('install', e => e.waitUntil(caches.open(V).then(c => c.addAll(BASE)).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(L => Promise.all(L.filter(k => k.startsWith('manut-') && k !== V).map(k => caches.delete(k)))).then(() => self.clients.claim())));
const fonte = u => /^https:\/\/fonts\.(googleapis|gstatic)\.com\//.test(u);
self.addEventListener('message', e => { if (e.data?.fontes) e.waitUntil(caches.open(V).then(c => Promise.all(e.data.fontes.filter(fonte).map(async u => { if (!await c.match(u)) await c.add(new Request(u, { mode: 'cors' })).catch(() => {}); })))); });
self.addEventListener('fetch', e => {
  const r = e.request, u = new URL(r.url); if (r.method !== 'GET' || r.cache === 'reload' && r.mode !== 'navigate' || (u.origin !== location.origin && !fonte(r.url))) return;
  if (r.mode === 'navigate') { // página: a versão nova quando há sinal; a guardada quando não há ou quando demora
    e.respondWith((async () => { const c = await caches.open(V), g = await c.match('./'); const rede = fetch(r).then(x => { if (x.ok) c.put('./', x.clone()); return x; }); if (!g) return rede; return Promise.race([rede.catch(() => g), new Promise(f => setTimeout(() => f(g), 4000))]); })()); return;
  }
  e.respondWith(caches.match(r).then(g => g || fetch(r).then(x => { if (x.ok) { const k = x.clone(); caches.open(V).then(c => c.put(r, k)); } return x; })));
});

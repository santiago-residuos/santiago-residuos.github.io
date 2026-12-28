// O navegador guarda a página por alguns minutos. Aqui o sistema confere se saiu versão nova:
// ao abrir, atualiza sozinho; com a tela já em uso, só avisa, para não perder o que está sendo digitado.
{
  const minha = document.currentScript.src.match(/v=(\d+)/)?.[1], bom = () => location.protocol === 'https:' || location.hostname === 'localhost'; let vista = 0, barra = null;
  const troca = v => { try { if (sessionStorage.getItem('versao-tentada') === v) return false; sessionStorage.setItem('versao-tentada', v); } catch { return false; } location.reload(); return true; };
  function avisa() {
    if (barra) return; barra = document.createElement('button'); barra.type = 'button'; barra.id = 'versao-nova'; barra.textContent = 'Há uma versão nova. Toque para atualizar';
    barra.style.cssText = 'position:fixed;z-index:99;left:50%;top:12px;transform:translateX(-50%);max-width:calc(100vw - 24px);padding:12px 20px;border:0;border-radius:24px;background:#f2b01e;color:#1c1c14;font-family:inherit;font-size:15px;font-weight:600;line-height:1.3;box-shadow:0 4px 16px #0005;cursor:pointer';
    barra.onclick = () => location.reload(); document.body.append(barra);
  }
  async function confere(abrindo) {
    if (!minha || !bom() || Date.now() - vista < 60000) return; vista = Date.now();
    try { // "reload" busca no servidor e já troca a página guardada
      const r = await fetch(location.pathname, { cache: 'reload' }); if (!r.ok) return; const v = (await r.text()).match(/versao\.js\?v=(\d+)/)?.[1]; if (!v || +v <= +minha) return;
      if (!(abrindo && !document.querySelector('dialog[open]') && troca(v))) avisa();
    } catch {} // sem sinal: tenta de novo depois
  }
  confere(true); setInterval(() => confere(false), 300000); document.addEventListener('visibilitychange', () => document.visibilityState === 'visible' && confere(false));
}

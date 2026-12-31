// abre todas as telas no computador e no celular, claro e escuro: sem erro, sem rolagem lateral, com um título e botões com nome
import {T,fim,URL_ as U} from './servidor.mjs'; import {createRequire} from 'node:module'; import fs from 'node:fs'; import os from 'node:os'; const {chromium}=createRequire(import.meta.url)('playwright');
const SAI=process.env.SAIDA||fs.mkdtempSync(os.tmpdir()+'/ensaio-')+'/',b=await chromium.launch();
const R='painel,operacional,veiculos,pneus,previsao,lavagens,equipamentos,escala,estoque,oper,diaria,dia,freq,venc,acidentes,ajustes,acessos,conta'.split(','),M='inicio,painel,frota,os,prev/vencimentos,prev/planos,comb,combustivel,ajustes,auditoria'.split(',');
await Promise.all([[1366,900,'light'],[390,844,'dark']].map(async([width,height,colorScheme])=>{
 const er=[],c=await b.newContext({viewport:{width,height},colorScheme,serviceWorkers:'block'}),p=await c.newPage();p.setDefaultTimeout(20000);p.on('pageerror',e=>er.push(e.message));
 await p.goto(U);await p.waitForSelector('#f-entrar');await p.fill('#ac-email','dono@teste.com');await p.fill('#ac-senha','Senha-Forte1');await p.click('.gr1');await p.waitForFunction(()=>typeof S!='undefined'&&S.modo=='real');await p.waitForTimeout(700);
 const vai=async(h,m)=>{er.length=0;await p.evaluate(h=>{location.hash=h},h);await p.waitForTimeout(700);
  const r=await p.evaluate(()=>({rol:document.documentElement.scrollWidth-innerWidth,h1:document.querySelectorAll('h1').length,nome:[...document.querySelectorAll('button')].filter(e=>e.offsetWidth&&!e.getAttribute('aria-label')&&!e.title&&![...e.childNodes].some(n=>!n.classList?.contains('i')&&n.textContent.trim())&&!e.querySelector('svg title,img[alt]')).length}));
  T(`${width} ${m}${h}`,!er.length&&r.rol<=0&&r.h1==1&&!r.nome,JSON.stringify({...r,er}));await p.screenshot({path:`${SAI}${width}-${m}${h.replace(/\W/g,'_')}.png`})};
 for(const h of R)await vai(h,'');await p.goto(U+'manutencao/');await p.waitForFunction(()=>typeof D!='undefined'&&!!D);for(const h of M)await vai(h,'manutencao/')}));
console.log('Imagens em',SAI);await b.close();fim();

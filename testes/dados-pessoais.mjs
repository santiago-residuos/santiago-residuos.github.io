// O repositório é público. Procura dado pessoal, chave ou senha no que está pronto para sair: arquivos novos ou alterados e commits ainda não enviados.
// Uso: node testes/dados-pessoais.mjs [--tudo]. Abre também .docx. Não reconhece nome de pessoa solto: isso continua sendo conferido por quem publica.
import {execFileSync} from 'node:child_process'; import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path'; import crypto from 'node:crypto'; import {fileURLToPath} from 'node:url';
const RAIZ=process.env.RAIZ||fileURLToPath(new URL('../',import.meta.url)),git=(...a)=>execFileSync('git',['-C',RAIZ,...a],{maxBuffer:1<<28,stdio:['ignore','pipe','ignore']}),lista=(...a)=>git(...a).toString().split('\0').filter(Boolean);
const cpf=s=>{const d=s.replace(/\D/g,'');if(d.length!=11||/^(\d)\1+$/.test(d))return false;const v=n=>{let t=0;for(let i=0;i<n;i++)t+=+d[i]*(n+1-i);return t*10%11%10};return v(9)==+d[9]&&v(10)==+d[10]};
const REGRAS=[
 ['CPF',/(?<![\d.])\d{3}\.\d{3}\.\d{3}-\d{2}(?!\d)/g,s=>!/^(\d)\1+$/.test(s.replace(/\D/g,''))],['CPF sem pontos',/(?<![\w.])\d{11}(?![\w.])/g,cpf],
 ['chassi',/(?<![A-Z0-9.])(?=(?:[A-Z]*\d){6})(?=[A-Z0-9]*[A-Z])[89][A-HJ-NPR-Z0-9]{16}(?![A-Z0-9])/g,s=>!/0{6}/.test(s)],
 ['telefone',/\(\d{2}\) ?9?\d{4}-\d{4}/g,s=>!/^(\d)\1+$/.test(s.replace(/\D/g,'').slice(3))&&!/0000-0000|99999-9999|1234/.test(s)],
 ['e-mail',/[\w.+-]+@[\w-]+\.[\w.-]*[a-z]/gi,s=>!/@(teste|exemplo|example)\.com$|noreply@anthropic\.com$|@playwright\//i.test(s)],
 ['chave secreta',/sb_secret_\w{8,}|sbp_[0-9a-f]{20,}|gh[pousr]_\w{30,}|github_pat_\w{20,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY|eyJ[\w-]{20,}\.eyJ[\w-]{20,}/g],
 ['senha gravada',/\$2[aby]\$\d\d\$[./A-Za-z0-9]{53}/g,s=>!s.includes('abcdefghijklmnopqrstuu')],
];
const TERCEIROS=/\.min\.js$|^LICENSE/,LEITURA=/\.(js|mjs|ts|sql|html|css|md|json|txt|svg|sh|webmanifest|yml|yaml|xml)$|^\.gitignore$/,IMAGENS=/^marca\/[^/]+\.(png|svg)$/;
const LIBERADAS=JSON.parse(fs.readFileSync(new URL('./imagens-liberadas.json',import.meta.url)));
const achados=[],anota=(f,o,s)=>achados.push(`${f}: ${o}${s?' ('+s.slice(0,3)+'…)':''}`);
const texto=(f,t)=>{t=t.replace(/\r/g,'');for(const[n,r,ok]of REGRAS)for(const m of t.matchAll(r))if(!ok||ok(m[0]))anota(f+':'+(t.slice(0,m.index).split('\n').length),n,n=='chave secreta'||n=='senha gravada'?'':m[0])};
const olha=(f,b)=>{
 if(TERCEIROS.test(f)||IMAGENS.test(f))return;if(LEITURA.test(f)){texto(f,b.toString('utf8'));return}
 if(/\.docx$/.test(f)){const d=fs.mkdtempSync(os.tmpdir()+'/doc-'),z=path.join(d,'a.zip');try{fs.writeFileSync(z,b);const ab=n=>execFileSync('unzip',['-p',z,n.replace(/([\[\]*?])/g,'\\$1')],{maxBuffer:1<<28});
  for(const n of execFileSync('unzip',['-Z1',z]).toString().split('\n').filter(Boolean)){const c=ab(n);if(/\.(xml|rels)$/.test(n)){const x=c.toString('utf8');texto(f+' > '+n,x.replace(/<\/w:p>/g,'\n').replace(/<[^>]+>/g,''))}else if(!LIBERADAS[crypto.createHash('sha256').update(c).digest('hex')])anota(f+' > '+n,'imagem não conferida dentro do documento')}
  if(!/\{\{\w+\}\}/.test(ab('word/document.xml').toString()))anota(f,'documento sem marcas {{campo}}: parece preenchido')}catch(e){anota(f,'não consegui abrir para conferir')}finally{fs.rmSync(d,{recursive:true,force:true})}return}
 anota(f,'tipo de arquivo que não pode ser conferido (planilha, PDF, foto, zip…)')};
const tudo=process.argv.includes('--tudo'),V=new Set([...lista('ls-files','-z','-o','--exclude-standard'),...tudo?lista('ls-files','-z'):lista('diff','--name-only','-z','HEAD')]);
for(const f of V){const p=path.join(RAIZ,f);if(fs.existsSync(p)&&fs.statSync(p).isFile())olha(f,fs.readFileSync(p))}
// o que foi para um commit ainda não enviado vai junto no push, mesmo que já tenha sido corrigido depois
let L='';try{L=git('rev-list','--objects','HEAD','--not','--remotes').toString()}catch{}
for(const l of L.split('\n')){const[h,...r]=l.split(' '),f=r.join(' ');if(!f)continue;if(git('cat-file','-t',h).toString().trim()=='blob')olha(f,git('cat-file','blob',h))}
const U=[...new Set(achados)];if(U.length){console.error('Dado que não pode ir para o repositório público:\n- '+U.slice(0,30).join('\n- ')+(U.length>30?`\n(e mais ${U.length-30})`:''));process.exit(1)}console.log('Sem dado pessoal nem chave no que está para sair.');

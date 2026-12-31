// servidor de ensaio: páginas, banco, depósito de arquivos e a função de servidor verdadeira
import http from 'node:http'; import fs from 'node:fs'; import {spawn} from 'node:child_process';
import {fileURLToPath} from 'node:url';
const P=+(process.env.PORTA||8290),DB=process.env.DB||'ensaio',DIR=fileURLToPath(new URL('../',import.meta.url)),U='http://localhost:'+P; export const URL_=U+'/'; export const X={edge:1,sto:1,rq:[],fs:new Map()};
const lit=v=>v==null?'null':typeof v=='number'?v:Array.isArray(v)&&v.every(x=>typeof x=='string')?'array['+v.map(lit)+']::text[]':"'"+(typeof v=='object'?JSON.stringify(v):String(v)).replace(/'/g,"''")+"'";
export const sql=(q,role='postgres')=>new Promise((ok,no)=>{const p=spawn('psql',['-h','/tmp','-p','5498','-U','postgres','-d',DB,'-qAt','-v','ON_ERROR_STOP=1']);let o=[],e='';p.stdout.on('data',x=>o.push(x));p.stderr.on('data',x=>e+=x);p.on('close',c=>c?no(new Error(e.slice(0,300))):ok(Buffer.concat(o).toString().trim()));p.stdin.end(`set role ${role}; ${q}`)});
let H;globalThis.Deno={env:{get:k=>({SUPABASE_URL:U,SUPABASE_SECRET_KEYS:'{"default":"chave-do-servidor-de-teste"}'})[k]},serve:h=>{H=h}};
http.createServer(async(q,r)=>{const n=decodeURIComponent(q.url.split('?')[0].slice(1))||'index.html',L=[];for await(const x of q)L.push(x);const b=Buffer.concat(L);
 try{
 if(n.startsWith('rest/')){const f=n.split('/').pop(),a=JSON.parse(b),sv=q.headers.apikey=='chave-do-servidor-de-teste';X.rq.push(f);try{let o=await sql(`select to_json(public.${f}(${Object.entries(a).map(([k,v])=>k+'=>'+lit(v)).join(',')}));`,sv?'service_role':'anon');r.setHeader('content-type','application/json');return r.end(o||'null')}catch(e){console.log('SQL',f,e.message);r.statusCode=400;return r.end('{}')}}
 if(n.startsWith('functions/')){X.rq.push('F:'+(b.length?JSON.parse(b).f:q.method));if(!X.edge){r.statusCode=503;return r.end()}const R=await H(new Request(U+q.url,{method:q.method,headers:q.headers,body:b.length?b:undefined}));r.statusCode=R.status;R.headers.forEach((v,k)=>r.setHeader(k,v));return r.end(Buffer.from(await R.arrayBuffer()))}
 if(n.startsWith('storage/')){if(q.headers.apikey!='chave-do-servidor-de-teste'||!X.sto){r.statusCode=X.sto?403:500;return r.end('{}')}const k=n.replace('storage/v1/object/arquivos','').slice(1);
  if(q.method=='POST'){X.fs.set(k,X.ruim?b.subarray(0,10):b);await sql(`insert into storage.objects values('arquivos',${lit(k)},'{"size":${b.length}}') on conflict (bucket_id,name) do update set metadata=excluded.metadata`);return r.end('{}')}
  if(q.method=='DELETE'){for(const p of JSON.parse(b).prefixes){X.fs.delete(p);await sql(`delete from storage.objects where name=${lit(p)}`)}return r.end('[]')}
  if(!X.fs.has(k)){r.statusCode=400;return r.end('{"statusCode":"404","error":"not_found"}')}return r.end(X.fs.get(k))}
 if(n=='config.js')return r.end(`window.BANCO={url:'${U}',chavePublica:'x'}`);const f=DIR+(n.endsWith('/')?n+'index.html':n);if(!fs.existsSync(f)){r.statusCode=404;return r.end()}r.setHeader('content-type',{html:'text/html',js:'text/javascript',css:'text/css',svg:'image/svg+xml',png:'image/png'}[f.split('.').pop()]||'text/plain');r.end(fs.readFileSync(f));
 }catch(e){console.log('srv',e);r.statusCode=500;r.end()}}).listen(P);
await import(DIR+'funcoes/arquivos/index.ts');
export const fn=async(f,args)=>(await fetch(U+'/functions/v1/arquivos',{method:'POST',headers:{apikey:'x'},body:JSON.stringify({f,args})})).json();
export const rpc=async(f,a)=>(await fetch(U+'/rest/v1/rpc/'+f,{method:'POST',headers:{apikey:'x'},body:JSON.stringify(a)})).json();
let ruins=0;export const T=(n,ok,x='')=>{if(!ok)ruins++;console.log(ok?'ok  ':'RUIM',n,ok?'':x)};
export const fim=()=>{console.log(ruins?'FALHOU: '+ruins:'Tudo certo');process.exit(ruins?1:0)};
process.on('unhandledRejection',e=>{console.log('PAROU',String(e.stack).slice(0,700));process.exit(1)});
export const entrar=async e=>(await rpc('entrar',{email:e,senha:'Senha-Forte1'})).chave;

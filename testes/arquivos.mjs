// fotos e documentos: saem do banco para o depósito sem perda, com permissão e prazo
import {X,sql,fn,rpc,entrar,T,fim} from './servidor.mjs'; import crypto from 'node:crypto';
const md=b=>crypto.createHash('md5').update(b).digest('hex'),jpg=n=>'data:image/jpeg;base64,'+Buffer.concat([Buffer.from([255,216,255]),crypto.randomBytes(n)]).toString('base64');
const chave=await entrar('dono@teste.com');
await sql(`insert into frota.anexos(entidade,id_registro,nome,tipo,arquivo) values('pneus','x','f.png','image/png','\\x89504e47aabbccddeeff00112233')`);
const aud0=await sql('select count(*) from frota.audit_log');
const cnt=()=>sql("select coalesce(string_agg(t||':'||c||'/'||b,' '),'') from (select t,count(*) c,sum(no_banco::int) b from pneus.arquivos group by t order by t) x");
const orig=Object.fromEntries((await sql("select destino||' '||md5(decode(public.arq_ler(t,id),'base64')) from pneus.arquivos where no_banco")).split('\n').map(l=>l.split(' ')));
T('sem sessão',(await fn('guardar',{chave:'x'})).erro=='chave');T('função estranha',(await fn('gravar_acesso',{chave})).erro=='dados');
let e='';try{await sql(`select public.arq_fila('${chave}')`,'anon')}catch(x){e=x.message}T('anon não chama arq_fila',/permission/.test(e));
e='';try{await sql(`select public.arq_ler('acidentes','1')`,'authenticated')}catch(x){e=x.message}T('nem arq_ler',/permission/.test(e));
const cala=console.error;console.error=()=>{}; // os erros daqui são provocados
X.sto=0;let r=await fn('guardar',{chave});T('depósito fora: nada sai do banco',r.falhou>0&&!r.mais&&(await cnt())==await cnt(),JSON.stringify(r)+(await cnt()));X.sto=1;
X.ruim=1;r=await fn('guardar',{chave});T('cópia estragada recusada',r.foi==0,JSON.stringify(r));X.ruim=0;
console.error=cala;let g=0;do{r=await fn('guardar',{chave});g+=r.foi}while(r.mais);T('guardou tudo',!r.falhou,g+' '+await cnt());
T('conteúdo igual',Object.entries(orig).every(([k,v])=>X.fs.has(k)&&md(X.fs.get(k))==v),Object.keys(orig).length);
T('fora da auditoria da manutenção',(await sql('select count(*) from frota.audit_log'))==aud0);
r=await fn('guardar',{chave});T('repetir não faz nada',r.foi==0&&!r.mais);
// abrir
const n=await sql('select min(n) from pneus.acid_anexos');r=await fn('ver_anexo_acidente',{chave,n:+n,usuario:'x'});T('abre acidente',md(Buffer.from(r.arquivo,'base64'))==(orig[`acidentes/${n}.jpg`]||orig[`acidentes/${n}.pdf`])&&!('caminho'in r));
r=await fn('frota_ver',{chave,o_que:'anexo',id:await sql('select max(id_anexo) from frota.anexos where nome=\'f.png\''),antes:null});T('abre manutenção',r.imagem=='data:image/png;base64,'+Buffer.from('89504e47aabbccddeeff00112233','hex').toString('base64'),JSON.stringify(r).slice(0,90));
for(const[em]of[['ve@teste.com']]){const c=await entrar(em);const doc=await sql("select min(n) from pneus.acid_anexos where tipo not like 'foto%'");r=await fn('ver_anexo_acidente',{chave:c,n:+doc,usuario:'x'});T('quem só vê não abre documento',!!r.erro&&!r.arquivo,JSON.stringify(r))}
r=await fn('copia_seguranca',{chave,tabela:'pneus.acid_anexos',pular:0});T('cópia leva os arquivos',r.linhas.length&&r.linhas.every(x=>x.arquivo?.startsWith('\\x')&&x.caminho===null)&&!r.faltam,r.linhas.length);
// apagar
const p=await sql('select caminho from pneus.acid_anexos where n='+n);await sql('delete from pneus.acid_anexos where n='+n);await fn('guardar',{chave});T('documento retirado some do depósito',!X.fs.has(p)&&(await sql('select count(*) from pneus.arq_apagar'))=='0',p);
// vencimento
const L=await sql("select l.id from pneus.lavagens l join pneus.lavagem_fotos f on f.lavagem=l.id and f.ativa where l.situacao='concluida' group by 1 having count(*)=2 limit 2");const[a,b]=L.split('\n');T('duas lavagens com foto',!!b);
if(b){const h="(now() at time zone 'America/Sao_Paulo')::date";await sql(`alter table pneus.lavagens disable trigger user; update pneus.lavagens set data=(${h}-interval '12 months')::date-1 where id='${a}'; update pneus.lavagens set data=(${h}-interval '12 months')::date where id='${b}'; alter table pneus.lavagens enable trigger user`);
const k=(await sql(`select caminho from pneus.lavagem_fotos where lavagem='${a}'`)).split('\n');await fn('guardar',{chave});await fn('guardar',{chave});
T('venceu: apagada',k.every(x=>!X.fs.has(x)),k.join());r=await fn('ver_lavagem',{chave,id:a});T('mostra apagada',!r.fotos.antes.img&&!!r.fotos.antes.apagada);r=await fn('ver_lavagem',{chave,id:b});T('12 meses exatos: fica',!!r.fotos.antes.img)}
X.edge=1;for(const x of [...X.fs.keys()])if(x.startsWith('manutencao'))X.fs.delete(x);r=await fn('frota_ver',{chave,o_que:'anexo',id:await sql("select max(id_anexo) from frota.anexos where nome='f.png'"),antes:null});T('arquivo sumido avisa',r.erro=='sem_arquivo');
fim();

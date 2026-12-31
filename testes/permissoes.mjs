// nenhuma função pode responder sem sessão válida, e ninguém alcança as tabelas direto
import {sql,rpc,entrar,T,fim} from './servidor.mjs';
const F=(await sql(`select p.proname||'|'||coalesce(array_to_string(p.proargnames[1:p.pronargs],','),'') from pg_proc p where p.pronamespace='public'::regnamespace and p.prokind='f' and has_function_privilege('anon',p.oid,'execute') order by 1`)).split('\n').map(l=>l.split('|'));
T('há funções para conferir',F.length>40,F.length);
for(const[f,a]of F){const A=a?a.split(','):[],k=A.find(x=>/^(chave|sessao)$/.test(x));if(!k){T(f+' é das que abrem sem sessão',['entrar','ping'].includes(f));continue}
 const o=await sql(`select to_json(public.${f}(${A.map(x=>x+'=>'+(x==k?`'${'0'.repeat(64)}'`:'null')).join(',')}))`,'anon').catch(e=>'erro '+e.message);
 T(f+' recusa sessão falsa',/"erro"|^erro |^$|^null$/.test(o)||(f=='sair'),o.slice(0,120))}
T('tabelas fechadas para o público',await sql(`select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in('pneus','frota') and c.relkind in('r','v','m') and (has_schema_privilege('anon',n.oid,'usage') and has_table_privilege('anon',c.oid,'select'))`)=='0');
T('tabelas com trava de linha',await sql(`select coalesce(string_agg(n.nspname||'.'||relname,', '),'') from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in('pneus','frota') and relkind='r' and not relrowsecurity`)=='');
T('funções internas fechadas',await sql(`select count(*) from pg_proc where pronamespace='pneus'::regnamespace and has_function_privilege('anon',oid,'execute')`)=='0');
T('funções com caminho fixo',await sql(`select coalesce(string_agg(proname,', '),'') from pg_proc where pronamespace='public'::regnamespace and prosecdef and not coalesce(array_to_string(proconfig,',') like '%search_path%',false)`)=='');
const n=await entrar('nada@teste.com');T('sem o módulo, não lê acidentes',(await rpc('ler_acidentes',{chave:n,desde:null})).erro=='permissao');
const d=await entrar('dono@teste.com');T('o dono lê',(await rpc('ler_acidentes',{chave:d,desde:null})).itens?.length==1);
fim();

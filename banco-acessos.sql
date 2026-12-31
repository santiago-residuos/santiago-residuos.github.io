-- Acesso por e-mail e senha, com autorizações por módulo. Rode por último, e de novo sempre que rodar outro banco-*.sql.
-- Cada função que o site chama ganha um porteiro: ele confere a sessão, o módulo e a ação, e só então chama a função original,
-- que passa a existir apenas no schema pneus (fechado). Se outro arquivo for rodado depois deste, a função dele recusa todos até este rodar de novo.

create table if not exists pneus.usuarios (
  id text primary key default replace(gen_random_uuid()::text, '-', ''), email text not null unique check (email = lower(email) and email ~ '^[^\s@]+@[^\s@]+\.[^\s@]+$'),
  nome text not null check (length(nome) between 3 and 80), senha text not null, admin boolean not null default false, perms jsonb not null default '{}', ativo boolean not null default true,
  trocar boolean not null default true, ultimo timestamptz, criado_em timestamptz not null default clock_timestamp(), alterado timestamptz not null default clock_timestamp()
);
create unique index if not exists usuarios_um_admin on pneus.usuarios (admin) where admin; -- um só acesso principal
create table if not exists pneus.usuario_sessoes (resumo bytea primary key, usuario text not null references pneus.usuarios on delete cascade, ate timestamptz not null);
create index if not exists usuario_sessoes_usuario on pneus.usuario_sessoes (usuario);
create table if not exists pneus.entradas (n bigint generated always as identity primary key, email text not null, ip text not null, ok boolean not null, quando timestamptz not null default clock_timestamp());
create index if not exists entradas_quando on pneus.entradas (quando);
create table if not exists pneus.acesso_auditoria (n bigint generated always as identity primary key, por text not null, acao text not null, alvo text not null, detalhe jsonb, quando timestamptz not null default clock_timestamp());
alter table pneus.usuarios enable row level security;
alter table pneus.usuario_sessoes enable row level security;
alter table pneus.entradas enable row level security;
alter table pneus.acesso_auditoria enable row level security;

create or replace function pneus.sessao(chave text) returns pneus.usuarios language sql stable security definer set search_path = '' as $$
  select u.* from pneus.usuario_sessoes s join pneus.usuarios u on u.id = s.usuario where s.resumo = sha256(convert_to(coalesce(chave, ''), 'UTF8')) and s.ate > clock_timestamp() and u.ativo
$$;
create or replace function pneus.pode(u pneus.usuarios, m text, a text) returns boolean language sql immutable set search_path = '' as $$ select coalesce(u.admin or (u.perms->m) ? a, false) $$;
-- quem só visualiza (ou só lança) recebe a versão sem custos, fornecedores e motivos; estoque e escalas só funcionam com a versão completa,
-- e quem só consulta a borracharia vê o painel inteiro (a versão reduzida é a da tela de inspeção)
create or replace function pneus.cheio(u pneus.usuarios, m text) returns boolean language sql immutable set search_path = '' as $$
  select coalesce(u.admin or (u.perms->m) ?| array['editar', 'excluir', 'gestao'] or (m in ('estoque', 'escala', 'escala_op') and (u.perms->m) ? 'criar') or (m = 'borracharia' and (u.perms->m) ? 'ver' and not (u.perms->m) ? 'criar'), false) $$;
create or replace function pneus.eu_json(u pneus.usuarios) returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_build_object('nome', u.nome, 'email', u.email, 'admin', u.admin, 'perms', u.perms, 'trocar', u.trocar) $$;

-- o papel e o nome valem só dentro do pedido atual, e só o porteiro os define
create or replace function pneus.papel_de(chave text) returns text language sql stable security definer set search_path = '' as $$ select nullif(current_setting('pneus.papel', true), '') $$;
create or replace function pneus.quem() returns text language sql stable set search_path = '' as $$ select nullif(current_setting('pneus.quem', true), '') $$;

create or replace function pneus.porta(chave text, f text, a jsonb) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare u pneus.usuarios; m text; q text[]; mm text[]; x text; p text;
begin
  perform set_config('pneus.papel', '', true), set_config('pneus.quem', '', true);
  u := pneus.sessao(chave);
  if u.id is null then return jsonb_build_object('erro', 'chave'); end if;
  if u.trocar then return jsonb_build_object('erro', 'trocar'); end if;
  -- módulo (m) e ações que bastam (q)
  if f = 'ler' then m := 'borracharia'; q := null;
  elsif f = 'gravar' then
    m := 'borracharia'; q := case when jsonb_typeof(a->'dados') is distinct from 'object' then '{excluir}' else '{editar,criar}' end;
    p := case when q = '{excluir}' or pneus.pode(u, m, 'editar') then 'gestor' else 'inspetor' end; -- "criar" aqui é lançar medições no que já existe
  elsif f = 'guardar_foto' then m := 'borracharia'; q := '{editar}';
  elsif f = 'ver_foto' then m := 'borracharia'; q := '{ver}';
  elsif f in ('ler_lavagens', 'ver_lavagem') then m := 'lavagens'; q := '{ver}';
    if f = 'ver_lavagem' then p := case when pneus.pode(u, m, 'gestao') then 'gestor' else 'inspetor' end; end if;
  elsif f = 'foto_lavagem' then m := 'lavagens'; q := '{criar,editar}';
  elsif f = 'gravar_lavagem' then
    m := 'lavagens'; select l.situacao into x from pneus.lavagens l where l.id = a->>'id';
    q := case when a->>'acao' = 'excluir' then case when x = 'aberta' then '{excluir,criar}' else '{excluir}' end when x is null or x = 'aberta' then '{criar}' else '{editar}' end; p := 'gestor';
  elsif f in ('ler_equipamentos', 'ver_anexo_equipamento') then m := 'equipamentos'; q := '{ver}';
  elsif f = 'gravar_equipamento' then m := 'equipamentos'; q := '{editar}';
  elsif f = 'anular_equipamento' then m := 'equipamentos'; q := '{excluir}';
  elsif f = 'registrar_equipamento' then m := 'equipamentos'; q := case when a->>'evento' in ('conferencia', 'ocorrencia', 'uso') then '{criar,editar}' else '{editar}' end; p := case when pneus.pode(u, m, 'editar') then 'gestor' else 'inspetor' end;
  elsif f = 'anexar_equipamento' then m := 'equipamentos'; q := '{criar,editar}'; p := case when pneus.pode(u, m, 'editar') then 'gestor' else 'inspetor' end;
  elsif f = 'auditoria_equipamento' then m := 'equipamentos'; q := '{gestao}';
  elsif f = 'ler_escala' then m := 'escala'; q := '{ver}';
  elsif f = 'ler_escala_op' then m := case when pneus.pode(u, 'escala_op', 'ver') then 'escala_op' else 'diaria' end; q := '{ver}'; -- a escala diária precisa saber quem está de DSR
    if m = 'diaria' then p := 'inspetor'; end if;
  elsif f = 'historico_escala' then m := 'escala'; q := '{gestao}';
  elsif f = 'historico_escala_op' then m := 'escala_op'; q := '{gestao}';
  elsif f in ('gravar_colaborador', 'substituir_colaborador', 'ajustar_escala', 'anular_ajuste', 'excluir_colaborador') then
    q := '{editar}'; if f = 'excluir_colaborador' then q := '{excluir}'; end if;
    mm := case f when 'substituir_colaborador' then array[a->>'sai'] when 'anular_ajuste' then array(select j.colaborador from pneus.escala_ajustes j where j.id = (a->>'id')::bigint)
      when 'ajustar_escala' then case when jsonb_typeof(a->'itens') = 'array' then array(select y->>'c' from jsonb_array_elements(a->'itens') y) end else array[a->>'id'] end;
    mm := array(select distinct case c.area when 'op' then 'escala_op' else 'escala' end from pneus.colaboradores c where c.id = any (mm));
    if f = 'gravar_colaborador' then
      if cardinality(mm) = 0 then q := '{criar}'; end if;
      mm := mm || case a->'dados'->>'area' when 'op' then 'escala_op' else 'escala' end; -- vale para a área onde está e para a que foi pedida
    end if;
    if cardinality(mm) = 0 then mm := '{escala,escala_op}'; end if;
    foreach m in array mm loop if not exists (select from unnest(q) y where pneus.pode(u, m, y)) then return jsonb_build_object('erro', 'permissao'); end if; end loop;
    p := 'gestor';
  elsif f = 'ler_diaria' then m := 'diaria'; q := '{ver}';
  elsif f = 'gravar_diaria' then m := 'diaria'; q := case when exists (select from pneus.escala_diaria e where e.data = (a->>'data')::date and e.turno = a->>'turno') then '{editar}' else '{criar}' end;
  elsif f = 'historico_diaria' then m := 'diaria'; q := '{gestao}';
  elsif f in ('ler_estoque', 'checar_estoque') then m := 'estoque'; q := '{ver}';
  elsif f = 'movimentar_estoque' then m := 'estoque'; q := case when a->>'tipo' = 'ajuste' then '{editar}' else '{criar}' end;
  elsif f = 'encerrar_epi' then m := 'estoque'; q := '{criar,editar}';
  elsif f = 'estornar_estoque' then m := 'estoque'; q := '{excluir}';
  elsif f = 'gravar_estoque' then
    m := 'estoque'; q := '{criar}';
    if a->>'tabela' not in ('produtos', 'centros', 'colaboradores', 'fornecedores', 'clientes', 'locais') or jsonb_typeof(a->'itens') is distinct from 'array' then return jsonb_build_object('erro', 'dados'); end if;
    execute format('select 1 from pneus.%I t where t.id in (select y->>''id'' from jsonb_array_elements($1) y) limit 1', 'est_' || (a->>'tabela')) into x using a->'itens';
    if x is not null then q := '{editar}'; end if;
  elsif f in ('importar_estoque', 'auditoria_estoque') then m := 'estoque'; q := '{gestao}';
  elsif f in ('ler_fichas', 'resumo_fichas') then m := 'operacional'; q := '{ver}';
  elsif f = 'gravar_ficha' then
    m := 'operacional'; select l.situacao into x from pneus.fichas l where l.id = a->>'id';
    q := case when a->>'acao' = 'excluir' then '{excluir}' when x is null then '{criar}' when x = 'fechada' then '{editar}' else '{criar,editar}' end; p := 'gestor';
  elsif f = 'custo_tonelada' then m := 'operacional'; q := '{gestao}';
  elsif f = 'ler_dia' then m := case when pneus.pode(u, 'diaria', 'ver') then 'diaria' else 'operacional' end; q := '{ver}'; -- a função só devolve a parte que a pessoa pode ver
  elsif f in ('ler_frequencia', 'historico_frequencia') then m := 'frequencia'; q := '{ver}';
  elsif f = 'ler_vencimentos' then m := 'vencimentos'; q := '{ver}';
  elsif f = 'gravar_vencimentos' then m := 'vencimentos'; q := '{editar}';
  elsif f = 'corrigir_frequencia' then m := 'frequencia'; q := '{editar}';
  elsif f in ('importar_fichas', 'auditoria_ficha') then m := 'operacional'; q := '{gestao}';
  elsif f in ('ler_acidentes', 'ver_anexo_acidente') then m := 'acidentes'; q := '{ver}';
  elsif f = 'auditoria_acidente' then m := 'acidentes'; q := '{gestao}';
  elsif f in ('gravar_acidente', 'tirar_anexo_acidente', 'ler_ficha_acidente', 'conferir_acidente') then -- quem registrou completa o próprio registro enquanto está aberto
    m := 'acidentes'; select l.criado_por into x from pneus.acidentes l where l.id = coalesce(a->>'id', (select y.acidente from pneus.acid_anexos y where y.n = (a->>'n')::bigint));
    q := case when a->>'acao' = 'excluir' then '{excluir}' when a->>'acao' in ('encerrar', 'reabrir') then '{editar}' when x is null then '{criar}' when x = u.nome then '{criar,editar}' else '{editar}' end;
  elsif f = 'anexar_acidente' then m := 'acidentes'; q := '{criar,editar}';
  else return jsonb_build_object('erro', 'permissao'); end if; -- função nova sem regra aqui fica fechada
  if q is not null and not exists (select from unnest(q) y where pneus.pode(u, m, y)) then return jsonb_build_object('erro', 'permissao'); end if;
  if f = 'importar_estoque' and not pneus.pode(u, m, 'editar') or f = 'importar_fichas' and not pneus.pode(u, m, 'criar') then return jsonb_build_object('erro', 'permissao'); end if; -- importar também grava
  if p is null then p := case when pneus.cheio(u, m) or q = '{gestao}' then 'gestor' else 'inspetor' end; end if;
  perform set_config('pneus.papel', p, true), set_config('pneus.quem', u.nome, true);
  return null;
end $$;

-- copia cada função para o schema fechado e põe o porteiro no lugar dela
do $$
declare r record; corpo text; ch text; js text; cfg text;
begin
  for r in select p.oid, p.proname, p.provolatile, p.proargnames n, p.proconfig c, pg_get_functiondef(p.oid) def, pg_get_function_arguments(p.oid) args, pg_get_function_identity_arguments(p.oid) ia
    from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proargnames[1] = 'chave' and p.proname !~ '^frota_' and p.proname not in ('sair', 'renovar', 'minha_senha', 'acessos', 'gravar_acesso', 'copia_seguranca') and p.prosrc not like '%pneus.porta(%' loop
    execute regexp_replace(r.def, '^CREATE OR REPLACE FUNCTION public\.', 'CREATE OR REPLACE FUNCTION pneus.');
    select string_agg(case when x = 'usuario' then 'pneus.quem()' else quote_ident(x) end, ', ' order by i), string_agg(format('%L, %I', x, x), ', ' order by i) filter (where x not in ('chave', 'usuario', 'imagem', 'arquivo')) into ch, js from unnest(r.n) with ordinality q(x, i);
    select string_agg(format('set %I = %s', split_part(x, '=', 1), quote_literal(replace(split_part(x, '=', 2), '"', ''))), ' ') into cfg from unnest(r.c) x;
    corpo := case when r.proname = 'ler' then ' e := pneus.ler(chave, desde); u := pneus.sessao(chave); if not pneus.pode(u, ''borracharia'', ''ver'') then e := jsonb_set(e, ''{docs}'', coalesce((select jsonb_agg(d) from jsonb_array_elements(e->''docs'') d where d->>''c'' <> ''pneus''), ''[]'')); end if; return e || jsonb_build_object(''eu'', pneus.eu_json(u));'
      else format(' return pneus.%I(%s);', r.proname, ch) end;
    execute format('create or replace function public.%I(%s) returns jsonb language plpgsql %s security definer %s as $f$ declare e jsonb; u pneus.usuarios; begin e := pneus.porta(chave, %L, jsonb_build_object(%s)); if e is not null then return e; end if;%s end $f$',
      r.proname, r.args, case r.provolatile when 's' then 'stable' else 'volatile' end, cfg, r.proname, coalesce(js, ''), corpo);
  end loop;
end $$;

-- ===== entrada =====
create or replace function public.entrar(email text, senha text) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare em text := lower(trim(coalesce(email, ''))); ip text; h json; u pneus.usuarios; k text; ok boolean;
begin
  if length(em) not between 5 and 200 or length(coalesce(senha, '')) not between 1 and 200 then return jsonb_build_object('erro', 'entrada'); end if;
  h := nullif(current_setting('request.headers', true), '')::json; ip := left(coalesce(h->>'cf-connecting-ip', split_part(h->>'x-forwarded-for', ',', 1), ''), 60);
  perform pg_advisory_xact_lock(hashtextextended('entrar' || em, 0));
  delete from pneus.entradas x where x.quando < now() - interval '90 days'; delete from pneus.usuario_sessoes s where s.ate < now();
  -- 5 erros da mesma conexão, ou 40 no total, esperam 15 minutos
  if (select count(*) filter (where x.ip = ip) >= 5 or count(*) >= 40 from pneus.entradas x where x.email = em and not x.ok and x.quando > now() - interval '15 minutes')
    or (select count(*) >= 60 from pneus.entradas x where x.ip = ip and ip <> '' and not x.ok and x.quando > now() - interval '15 minutes') then return jsonb_build_object('erro', 'espera'); end if;
  select * into u from pneus.usuarios x where x.email = em;
  ok := extensions.crypt(senha, coalesce(u.senha, '$2a$10$abcdefghijklmnopqrstuuABCDEFGHIJKLMNOPQRSTUVWXYZ01234')) = u.senha and u.ativo; -- a conta gasta o mesmo tempo quando o e-mail não existe
  insert into pneus.entradas (email, ip, ok) values (em, ip, coalesce(ok, false));
  if ok is not true then return jsonb_build_object('erro', 'entrada'); end if;
  delete from pneus.entradas x where x.email = em and x.ip = ip and not x.ok;
  k := encode(extensions.gen_random_bytes(32), 'hex');
  insert into pneus.usuario_sessoes values (sha256(convert_to(k, 'UTF8')), u.id, now() + interval '30 days');
  update pneus.usuarios x set ultimo = clock_timestamp() where x.id = u.id;
  return jsonb_build_object('chave', k, 'eu', pneus.eu_json(u));
end $$;

-- ao abrir o site: confirma a sessão e a estende por mais 30 dias
create or replace function public.renovar(chave text) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u pneus.usuarios := pneus.sessao(chave);
begin
  if u.id is null then return jsonb_build_object('erro', 'chave'); end if;
  update pneus.usuario_sessoes s set ate = now() + interval '30 days' where s.resumo = sha256(convert_to(chave, 'UTF8'));
  update pneus.usuarios x set ultimo = clock_timestamp() where x.id = u.id;
  return jsonb_build_object('eu', pneus.eu_json(u));
end $$;
create or replace function public.sair(chave text) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
begin delete from pneus.usuario_sessoes s where s.resumo = sha256(convert_to(coalesce(chave, ''), 'UTF8')); return '{"ok": true}'; end $$;

create or replace function public.minha_senha(chave text, atual text, nova text) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u pneus.usuarios := pneus.sessao(chave);
begin
  if u.id is null then return jsonb_build_object('erro', 'chave'); end if;
  perform pg_advisory_xact_lock(hashtextextended('entrar' || u.email, 0));
  if (select count(*) >= 5 from pneus.entradas x where x.email = u.email and x.ip = 'troca' and x.quando > now() - interval '15 minutes') then return jsonb_build_object('erro', 'espera'); end if;
  if extensions.crypt(coalesce(atual, ''), u.senha) <> u.senha then insert into pneus.entradas (email, ip, ok) values (u.email, 'troca', false); return jsonb_build_object('erro', 'atual'); end if;
  if length(coalesce(nova, '')) < 8 or octet_length(nova) > 72 or nova = atual then return jsonb_build_object('erro', 'nova'); end if;
  update pneus.usuarios x set senha = extensions.crypt(nova, extensions.gen_salt('bf', 10)), trocar = false, alterado = clock_timestamp() where x.id = u.id;
  delete from pneus.usuario_sessoes s where s.usuario = u.id and s.resumo <> sha256(convert_to(chave, 'UTF8')); -- os outros aparelhos entram de novo
  insert into pneus.acesso_auditoria (por, acao, alvo) values (u.nome, 'trocou a própria senha', u.email);
  return jsonb_build_object('ok', true);
end $$;

-- ===== usuários: só o acesso principal =====
create or replace function public.acessos(chave text) returns jsonb language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare u pneus.usuarios := pneus.sessao(chave);
begin
  if u.id is null then return jsonb_build_object('erro', 'chave'); end if; if not u.admin or u.trocar then return jsonb_build_object('erro', 'permissao'); end if;
  return jsonb_build_object('itens', (select jsonb_agg(pneus.eu_json(x) || jsonb_build_object('id', x.id, 'ativo', x.ativo, 'ultimo', x.ultimo) order by x.admin desc, x.nome) from pneus.usuarios x),
    'historico', coalesce((select jsonb_agg(to_jsonb(y) order by y.n desc) from (select * from pneus.acesso_auditoria z order by z.n desc limit 60) y), '[]'),
    'copia', (select max(z.quando) from pneus.acesso_auditoria z where z.acao = 'concluiu a cópia de segurança'), 'espaco', pneus.espaco());
end $$;

create or replace function public.gravar_acesso(chave text, dados jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u pneus.usuarios := pneus.sessao(chave); a pneus.usuarios; r pneus.usuarios; pe jsonb := '{}'; m text; v jsonb; l jsonb; sn text := dados->>'senha'; novo boolean; perfil text;
begin
  if u.id is null then return jsonb_build_object('erro', 'chave'); end if; if not u.admin or u.trocar then return jsonb_build_object('erro', 'permissao'); end if;
  if jsonb_typeof(dados) is distinct from 'object' or length(dados::text) > 20000 or jsonb_typeof(coalesce(dados->'perms', '{}')) <> 'object' then return jsonb_build_object('erro', 'dados'); end if;
  perform frota.entrar(chave); -- para a auditoria da Manutenção registrar quem mudou
  if dados->>'id' is not null then select * into a from pneus.usuarios x where x.id = dados->>'id' for update; if not found then return jsonb_build_object('erro', 'dados'); end if; end if;
  novo := a.id is null; if a.admin then return jsonb_build_object('erro', 'principal'); end if;
  if dados->'excluir' = 'true' and not novo then
    delete from pneus.usuarios x where x.id = a.id; update frota.usuarios_perfis f set ativo = false where f.id_usuario = 'u-' || a.id;
    insert into pneus.acesso_auditoria (por, acao, alvo) values (u.nome, 'excluiu o acesso', a.nome || ' (' || a.email || ')'); return '{"ok": true}';
  end if;
  r := a; r.nome := left(regexp_replace(trim(coalesce(dados->>'nome', '')), '\s+', ' ', 'g'), 80); r.email := lower(trim(coalesce(dados->>'email', ''))); r.ativo := coalesce(dados->'ativo' <> 'false', true);
  if length(r.nome) < 3 then return jsonb_build_object('erro', 'nome'); end if;
  if r.email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' or length(r.email) > 200 then return jsonb_build_object('erro', 'email'); end if;
  if exists (select from pneus.usuarios x where x.email = r.email and x.id is distinct from a.id) then return jsonb_build_object('erro', 'repetido'); end if;
  if (novo or sn is not null) and (length(coalesce(sn, '')) < 8 or octet_length(sn) > 72) then return jsonb_build_object('erro', 'nova'); end if;
  for m, v in select * from jsonb_each(coalesce(dados->'perms', '{}')) loop
    if m = 'manutencao' then
      if v = 'null' or v = '""' then continue; end if;
      if v #>> '{}' not in ('Gestor / Engenheiro de Frota', 'PCM', 'Mecânico / Técnico', 'Borracheiro / Técnico de Pneus', 'Almoxarife', 'Motorista') then return jsonb_build_object('erro', 'dados'); end if; pe := pe || jsonb_build_object(m, v);
    else
      if m not in ('borracharia', 'lavagens', 'equipamentos', 'escala', 'escala_op', 'diaria', 'frequencia', 'vencimentos', 'estoque', 'operacional', 'acidentes') or jsonb_typeof(v) <> 'array' or exists (select from jsonb_array_elements(v) y where y #>> '{}' not in ('ver', 'criar', 'editar', 'excluir', 'gestao')) then return jsonb_build_object('erro', 'dados'); end if;
      l := (select jsonb_agg(z) from unnest(array['ver', 'criar', 'editar', 'excluir', 'gestao']) z where z = 'ver' or v ? z); if v <> '[]' then pe := pe || jsonb_build_object(m, l); end if; -- toda autorização inclui visualizar
    end if;
  end loop;
  if novo then insert into pneus.usuarios (email, nome, senha, perms, ativo) values (r.email, r.nome, extensions.crypt(sn, extensions.gen_salt('bf', 10)), pe, r.ativo) returning * into r;
  else update pneus.usuarios x set email = r.email, nome = r.nome, perms = pe, ativo = r.ativo, senha = case when sn is null then x.senha else extensions.crypt(sn, extensions.gen_salt('bf', 10)) end, trocar = x.trocar or sn is not null, alterado = clock_timestamp() where x.id = a.id returning * into r; end if;
  if sn is not null or not r.ativo then delete from pneus.usuario_sessoes s where s.usuario = r.id; end if;
  perfil := pe->>'manutencao';
  if perfil is not null then insert into frota.usuarios_perfis (id_usuario, nome, perfil, ativo) values ('u-' || r.id, r.nome, perfil, r.ativo) on conflict (id_usuario) do update set nome = excluded.nome, perfil = excluded.perfil, ativo = excluded.ativo;
  else update frota.usuarios_perfis f set ativo = false where f.id_usuario = 'u-' || r.id; end if;
  insert into pneus.acesso_auditoria (por, acao, alvo, detalhe) values (u.nome, case when novo then 'criou o acesso' when sn is not null then 'alterou o acesso e a senha' when a.ativo and not r.ativo then 'bloqueou o acesso' else 'alterou o acesso' end, r.nome || ' (' || r.email || ')', jsonb_build_object('perms', pe, 'ativo', r.ativo));
  return jsonb_build_object('ok', true, 'id', r.id);
end $$;

-- ===== cópia de segurança: só o acesso principal baixa, uma tabela por vez. Senhas, PINs e sessões nunca saem =====
create or replace function public.copia_seguranca(chave text, tabela text default null, pular int default 0) returns jsonb language plpgsql security definer set search_path = '' as $$
declare u pneus.usuarios := pneus.sessao(chave); fora text[] := '{pneus.chaves,pneus.usuario_sessoes,pneus.entradas,pneus.arq_apagar,frota.sessoes,frota.operacoes}'; L text[]; r jsonb; n int;
begin
  if u.id is null then return jsonb_build_object('erro', 'chave'); end if; if not u.admin or u.trocar then return jsonb_build_object('erro', 'permissao'); end if;
  L := array(select t.schemaname || '.' || t.tablename from pg_catalog.pg_tables t where t.schemaname in ('pneus', 'frota') and t.schemaname || '.' || t.tablename <> all (fora) order by 1);
  if tabela is null or tabela = 'fim' then
    insert into pneus.acesso_auditoria (por, acao, alvo) values (u.nome, case when tabela is null then 'começou uma cópia de segurança' else 'concluiu a cópia de segurança' end, 'todos os módulos');
    return jsonb_build_object('tabelas', to_jsonb(L), 'agora', clock_timestamp());
  end if;
  if tabela <> all (L) then return jsonb_build_object('erro', 'dados'); end if;
  n := case when tabela = 'pneus.lavagem_fotos' then 8 when tabela ~ '(fotos|anexos)$' then 3 else 5000 end; -- as fotos são grandes: poucas por vez, e em ordem fixa, porque podem mudar de lugar durante a cópia
  execute format('select jsonb_agg(to_jsonb(x) - ''{senha,pin_resumo,chave_resumo}''::text[]) from (select * from %I.%I order by %s offset $1 limit $2) x', split_part(tabela, '.', 1), split_part(tabela, '.', 2), case when n < 5000 then '1' else 'ctid' end) into r using greatest(coalesce(pular, 0), 0), n;
  return jsonb_build_object('linhas', coalesce(r, '[]'), 'mais', coalesce(jsonb_array_length(r), 0) = n);
end $$;

-- ===== Manutenção: a mesma sessão, com a função escolhida em Acessos =====
create or replace function frota.entrar(chave text) returns frota.usuarios_perfis language plpgsql security definer set search_path = '' as $$
declare u frota.usuarios_perfis; s pneus.usuarios := pneus.sessao(chave); p text;
begin
  if s.id is null then perform frota.falha('Entre com seu e-mail e senha.'); end if;
  if s.trocar then perform frota.falha('Troque a senha provisória antes de continuar.'); end if;
  p := case when s.admin then 'Administrador' else s.perms->>'manutencao' end;
  select * into u from frota.usuarios_perfis x where x.id_usuario = 'u-' || s.id and x.ativo;
  if p is null or not found then perform frota.falha('Seu acesso não inclui a Manutenção. Fale com o gestor.'); end if;
  u.perfil := p; perform frota.assume(u); return u;
end $$;
update frota.usuarios_perfis set ativo = false where id_usuario like 'link-%' and ativo; -- os links gerais acabaram

revoke all on pneus.usuarios, pneus.usuario_sessoes, pneus.entradas, pneus.acesso_auditoria from public, anon, authenticated;
revoke all on all functions in schema pneus from public, anon, authenticated;
revoke all on all functions in schema frota from public, anon, authenticated;
revoke all on function public.frota_sessao(text, text, text) from public, anon, authenticated; -- trocar de pessoa agora é sair e entrar
revoke all on function public.entrar(text, text), public.renovar(text), public.sair(text), public.minha_senha(text, text, text), public.acessos(text), public.gravar_acesso(text, jsonb), public.copia_seguranca(text, text, int) from public;
grant execute on function public.entrar(text, text), public.renovar(text), public.sair(text), public.minha_senha(text, text, text), public.acessos(text), public.gravar_acesso(text, jsonb), public.copia_seguranca(text, text, int) to anon, authenticated;
notify pgrst, 'reload schema';

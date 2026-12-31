-- Banco do Controle de pneus (Supabase / PostgreSQL). Pode ser executado mais de uma vez.
-- As tabelas ficam fechadas: o site só entra pelas funções ler() e gravar(), com uma chave de acesso.

create schema if not exists pneus;
revoke all on schema pneus from public;

create table if not exists pneus.docs (
  colecao text not null check (colecao in ('veiculos', 'pneus', 'config')),
  id text not null check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  dados jsonb,                                   -- nulo = excluído
  alterado timestamptz not null default clock_timestamp(),
  primary key (colecao, id)
);
create index if not exists docs_alterado on pneus.docs (alterado);

create table if not exists pneus.historico (     -- versão anterior de tudo que muda
  n bigint generated always as identity primary key,
  colecao text not null, id text not null, dados jsonb, papel text, quando timestamptz not null default clock_timestamp()
);

create table if not exists pneus.chaves (papel text primary key check (papel in ('gestor', 'inspetor')), resumo bytea not null);

create table if not exists pneus.fotos (         -- fotos dos pneus descartados
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  pneu text not null, imagem text not null, papel text, quando timestamptz not null default clock_timestamp()
);

alter table pneus.fotos enable row level security;
alter table pneus.docs enable row level security;
alter table pneus.historico enable row level security;
alter table pneus.chaves enable row level security;

create or replace function pneus.papel_de(chave text) returns text
language sql stable security definer set search_path = '' as $$
  select papel from pneus.chaves where resumo = sha256(convert_to(coalesce(chave, ''), 'UTF8'))
$$;

-- Troca a chave de um papel e mostra a nova. O link antigo para de funcionar na hora.
-- Uso, no SQL Editor: select pneus.trocar_chave('inspetor');
create or replace function pneus.trocar_chave(p text) returns text
language plpgsql security definer set search_path = '' as $$
declare k text := replace(gen_random_uuid()::text, '-', '');
begin
  insert into pneus.chaves values (p, sha256(convert_to(k, 'UTF8')))
  on conflict (papel) do update set resumo = excluded.resumo;
  return k;
end $$;

-- Devolve o que mudou desde a última leitura. O inspetor não recebe custos nem dados do documento.
create or replace function public.ler(chave text, desde timestamptz default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object('papel', p, 'agora', now(), 'docs', coalesce((
    select jsonb_agg(jsonb_build_object('c', d.colecao, 'id', d.id, 'd',
      case when p = 'gestor' or d.dados is null then d.dados
           when d.colecao = 'veiculos' then d.dados - 'ficha'
           when d.colecao = 'pneus' then d.dados - 'ev' - 'desc'
           else d.dados - 'precoNovo' - 'precoRecap' end))
    from pneus.docs d
    -- 15 s de folga para gravações que ainda estavam em andamento na leitura anterior
    where (desde is null and d.dados is not null) or d.alterado > desde - interval '15 seconds'), '[]'::jsonb));
end $$;

-- Gestor grava tudo. Inspetor só altera medições e hodômetro do que já existe.
create or replace function public.gravar(chave text, colecao text, id text, dados jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); antes jsonb; achou boolean; novo jsonb := dados; pode text[];
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if dados is not null and (jsonb_typeof(dados) <> 'object' or length(dados::text) > 262144) then return jsonb_build_object('erro', 'dados'); end if;
  select d.dados into antes from pneus.docs d where d.colecao = colecao and d.id = id for update;
  achou := found and antes is not null;
  if p = 'inspetor' then
    pode := case colecao when 'veiculos' then array['odo', 'log'] when 'pneus' then array['km', 'odo', 'rd'] end;
    if pode is null or not achou or dados is null then return jsonb_build_object('erro', 'permissao'); end if;
    novo := antes || coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(dados) e where e.key = any (pode)), '{}'::jsonb);
  end if;
  -- descarte exige foto já guardada deste pneu, ou justificativa com o nome de quem lança
  if colecao = 'pneus' and achou and novo->>'status' = 'sucata' and antes->>'status' is distinct from 'sucata'
     and not exists (select from pneus.fotos f where f.id = novo->'desc'->>'foto' and f.pneu = gravar.id)
     and (length(trim(coalesce(novo->'desc'->>'just', ''))) < 10 or length(trim(coalesce(novo->'desc'->>'nome', ''))) < 3)
  then return jsonb_build_object('erro', 'descarte'); end if;
  if achou then insert into pneus.historico (colecao, id, dados, papel) values (colecao, id, antes, p); end if;
  insert into pneus.docs as t values (colecao, id, novo, clock_timestamp())
  on conflict on constraint docs_pkey do update set dados = excluded.dados, alterado = excluded.alterado;
  return jsonb_build_object('ok', true);
end $$;

-- Fotos do descarte: só o gestor guarda e vê. Uma foto guardada não é substituída.
create or replace function public.guardar_foto(chave text, id text, pneu text, imagem text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if imagem is null or length(imagem) > 500000 or imagem !~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$'
     or not exists (select from pneus.docs d where d.colecao = 'pneus' and d.id = pneu and d.dados is not null)
  then return jsonb_build_object('erro', 'dados'); end if;
  insert into pneus.fotos values (id, pneu, imagem, p) on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.ver_foto(chave text, id text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  return coalesce((select jsonb_build_object('imagem', f.imagem, 'caminho', f.caminho) from pneus.fotos f where f.id = id), '{"imagem": null}');
end $$;

revoke all on all functions in schema pneus from public;
revoke all on function public.ler(text, timestamptz), public.gravar(text, text, text, jsonb), public.guardar_foto(text, text, text, text), public.ver_foto(text, text) from public;
do $$ begin
  if exists (select from pg_roles where rolname = 'anon') then
    revoke all on schema pneus from anon, authenticated;
    revoke all on all functions in schema pneus from anon, authenticated;
    grant execute on function public.ler(text, timestamptz), public.gravar(text, text, text, jsonb), public.guardar_foto(text, text, text, text), public.ver_foto(text, text) to anon, authenticated;
  end if;
end $$;

-- Primeira instalação: cria as duas chaves. Anote-as, elas só aparecem esta vez.
select p as papel, pneus.trocar_chave(p) as chave from unnest(array['gestor', 'inspetor']) p
where not exists (select from pneus.chaves c where c.papel = p);

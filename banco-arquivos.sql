-- Fotos e documentos fora do banco: ficam no armazenamento de arquivos do Supabase (Storage), em um depósito fechado.
-- Rode depois dos outros módulos e antes de banco-acessos.sql. Pode rodar mais de uma vez.
-- O arquivo entra pelo banco, como sempre; a função de servidor "arquivos" (funcoes/arquivos) copia para o depósito, confere e só então libera o espaço no banco.
-- Se ela parar, nada se perde: os arquivos continuam no banco esperando.
alter table pneus.lavagem_fotos add column if not exists caminho text, add column if not exists apagada_em timestamptz;
alter table pneus.lavagem_fotos alter column imagem drop not null;
alter table pneus.equip_anexos add column if not exists caminho text;
alter table pneus.equip_anexos alter column arquivo drop not null;
alter table pneus.fotos add column if not exists caminho text;
alter table pneus.fotos alter column imagem drop not null;
alter table pneus.acid_anexos add column if not exists caminho text;
alter table pneus.acid_anexos alter column arquivo drop not null;
do $$ begin
  if not exists (select from pg_constraint where conname = 'lavagem_fotos_onde') then
    alter table pneus.lavagem_fotos add constraint lavagem_fotos_onde check (num_nonnulls(imagem, caminho, apagada_em) = 1);
    alter table pneus.equip_anexos add constraint equip_anexos_onde check (num_nonnulls(arquivo, caminho) = 1);
    alter table pneus.fotos add constraint fotos_onde check (num_nonnulls(imagem, caminho) = 1);
    alter table pneus.acid_anexos add constraint acid_anexos_onde check (num_nonnulls(arquivo, caminho) = 1);
  end if;
  if to_regclass('storage.buckets') is not null then -- sem nenhuma política: só a função de servidor alcança
    execute $x$insert into storage.buckets (id, name, public, file_size_limit) values ('arquivos', 'arquivos', false, 5242880) on conflict (id) do update set public = false$x$;
  end if;
end $$;

-- arquivos que saíram do sistema e ainda precisam sair do depósito
create table if not exists pneus.arq_apagar (caminho text primary key, quando timestamptz not null default clock_timestamp());
alter table pneus.arq_apagar enable row level security;

create or replace view pneus.arquivos as
  select 'lavagens' t, f.n::text id, 'image/jpeg' tipo, f.imagem is not null no_banco, f.caminho, 'lavagens/' || f.n || '.jpg' destino from pneus.lavagem_fotos f
  union all select 'pneus', f.id, 'image/jpeg', f.imagem is not null, f.caminho, 'pneus/' || f.id || '.jpg' from pneus.fotos f
  union all select 'equipamentos', a.n::text, a.tipo, a.arquivo is not null, a.caminho, 'equipamentos/' || a.n || case a.tipo when 'application/pdf' then '.pdf' else '.jpg' end from pneus.equip_anexos a
  union all select 'acidentes', a.n::text, a.mime, a.arquivo is not null, a.caminho, 'acidentes/' || a.n || case a.mime when 'application/pdf' then '.pdf' else '.jpg' end from pneus.acid_anexos a
  union all select 'manutencao', a.id_anexo, a.tipo, a.arquivo is not null, a.caminho, 'manutencao/' || a.id_anexo from frota.anexos a;

-- apagou a linha, ou venceu o prazo da foto: o arquivo do depósito vai junto, mesmo que a cópia ainda estivesse no meio do caminho
create or replace function pneus.tg_arq_apagar() returns trigger language plpgsql security definer set search_path = '' as $$
declare v jsonb := to_jsonb(old) - '{arquivo,imagem}'::text[]; p text := tg_argv[0]; k text := coalesce(v->>'id_anexo', v->>'n', v->>'id');
begin
  if tg_op = 'UPDATE' and old.caminho is not distinct from new.caminho and (to_jsonb(new)->>'apagada_em') is null then return null; end if;
  if tg_op = 'UPDATE' and new.caminho is not null then return null; end if;
  insert into pneus.arq_apagar (caminho) values (coalesce(old.caminho, p || '/' || k || case when p = 'manutencao' then '' when coalesce(v->>'mime', v->>'tipo') = 'application/pdf' then '.pdf' else '.jpg' end)) on conflict do nothing;
  return null;
end $$;
create or replace trigger arq_apagar after delete or update of caminho, apagada_em on pneus.lavagem_fotos for each row execute function pneus.tg_arq_apagar('lavagens');
create or replace trigger arq_apagar after delete on pneus.fotos for each row execute function pneus.tg_arq_apagar('pneus');
create or replace trigger arq_apagar after delete on pneus.equip_anexos for each row execute function pneus.tg_arq_apagar('equipamentos');
create or replace trigger arq_apagar after delete on pneus.acid_anexos for each row execute function pneus.tg_arq_apagar('acidentes');
create or replace trigger arq_apagar after delete on frota.anexos for each row execute function pneus.tg_arq_apagar('manutencao');

-- ===== só para a função de servidor (service_role) =====
-- O primeiro argumento não se chama "chave" de propósito: o porteiro de banco-acessos.sql não envolve estas funções.
-- Só fotos de LAVAGEM vencem, 12 meses depois da lavagem. Acidentes, pneus, equipamentos e manutenção não têm prazo.
create or replace function public.arq_fila(sessao text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare u pneus.usuarios := pneus.sessao(sessao); L jsonb;
begin
  if u.id is null or u.trocar then return jsonb_build_object('erro', 'chave'); end if;
  update pneus.lavagem_fotos f set imagem = null, caminho = null, apagada_em = clock_timestamp()
    from pneus.lavagens l where l.id = f.lavagem and f.apagada_em is null and l.situacao <> 'aberta' and l.data < ((now() at time zone 'America/Sao_Paulo')::date - interval '12 months')::date;
  L := coalesce((select jsonb_agg(jsonb_build_object('t', x.t, 'id', x.id, 'tipo', x.tipo, 'destino', x.destino)) from (select * from pneus.arquivos a where a.no_banco limit 10) x), '[]');
  return jsonb_build_object('itens', L, 'apagar', coalesce((select jsonb_agg(y.caminho) from (select z.caminho from pneus.arq_apagar z order by z.quando limit 100) y), '[]'),
    'mais', jsonb_array_length(L) = 10 or (select count(*) > 100 from pneus.arq_apagar));
end $$;

create or replace function public.arq_ler(t text, id text) returns text language sql stable security definer set search_path = '' as $$
  select translate(case $1
    when 'lavagens' then (select encode(f.imagem, 'base64') from pneus.lavagem_fotos f where f.n::text = $2)
    when 'pneus' then (select split_part(f.imagem, ',', 2) from pneus.fotos f where f.id = $2)
    when 'equipamentos' then (select encode(a.arquivo, 'base64') from pneus.equip_anexos a where a.n::text = $2)
    when 'acidentes' then (select encode(a.arquivo, 'base64') from pneus.acid_anexos a where a.n::text = $2)
    when 'manutencao' then (select encode(a.arquivo, 'base64') from frota.anexos a where a.id_anexo = $2) end, E'\n', '')
$$;

-- a cópia foi conferida: libera o espaço no banco. Devolve falso se o registro sumiu no meio do caminho
create or replace function public.arq_movido(t text, id text) returns boolean language plpgsql security definer set search_path = '' as $$
declare d text := (select a.destino from pneus.arquivos a where a.t = $1 and a.id = $2 and (a.no_banco or a.caminho is not null));
begin
  if d is null then return false; end if;
  perform set_config('frota.migrando', '1', true); -- mudança de lugar não é edição: fica fora da auditoria
  case $1
    when 'lavagens' then update pneus.lavagem_fotos f set imagem = null, caminho = d where f.n::text = $2 and f.imagem is not null;
    when 'pneus' then update pneus.fotos f set imagem = null, caminho = d where f.id = $2 and f.imagem is not null;
    when 'equipamentos' then update pneus.equip_anexos a set arquivo = null, caminho = d where a.n::text = $2 and a.arquivo is not null;
    when 'acidentes' then update pneus.acid_anexos a set arquivo = null, caminho = d where a.n::text = $2 and a.arquivo is not null;
    when 'manutencao' then update frota.anexos a set arquivo = null, caminho = d where a.id_anexo = $2 and a.arquivo is not null;
  end case;
  return exists (select from pneus.arquivos a where a.t = $1 and a.id = $2 and a.caminho = d);
end $$;

create or replace function public.arq_apagado(caminhos text[]) returns void language sql security definer set search_path = '' as $$ delete from pneus.arq_apagar a where a.caminho = any ($1) $$;

-- espaço usado, para a tela Acessos
create or replace function pneus.espaco() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare b bigint := 0; n bigint := 0;
begin
  if to_regclass('storage.objects') is not null then execute $x$select coalesce(sum((o.metadata->>'size')::bigint), 0), count(*) from storage.objects o where o.bucket_id = 'arquivos'$x$ into b, n; end if;
  return jsonb_build_object('banco', (select sum(pg_catalog.pg_database_size(d.oid)) from pg_catalog.pg_database d), 'arquivos', b, 'n', n, 'fila', (select count(*) from pneus.arquivos a where a.no_banco));
end $$;

revoke all on pneus.arq_apagar, pneus.arquivos from public, anon, authenticated;
revoke all on function pneus.tg_arq_apagar(), pneus.espaco() from public, anon, authenticated;
revoke all on function public.arq_fila(text), public.arq_ler(text, text), public.arq_movido(text, text), public.arq_apagado(text[]) from public, anon, authenticated;
grant execute on function public.arq_fila(text), public.arq_ler(text, text), public.arq_movido(text, text), public.arq_apagado(text[]) to service_role;
notify pgrst, 'reload schema';

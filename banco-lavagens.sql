-- Módulo de lavagens. Executar depois de banco.sql. Pode ser executado mais de uma vez.
-- As regras valem aqui, no servidor: a tela não consegue concluir uma lavagem incompleta nem apagar histórico.

create table if not exists pneus.lavagens (
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  colecao text not null default 'veiculos' check (colecao = 'veiculos'),
  veiculo text not null,                                  -- cadastro da frota; os dados abaixo são a cópia do dia
  frota text, placa text, tipo_veiculo text, marca text, modelo text, unidade text,
  situacao text not null default 'aberta' check (situacao in ('aberta', 'concluida', 'excluida')),
  data date not null, inicio time, fim time,
  km numeric check (km >= 0), horimetro numeric check (horimetro >= 0),
  km_anterior numeric, horimetro_anterior numeric,        -- com o que foi comparado ao concluir
  responsavel text, motorista text, tipo text check (tipo in ('simples', 'completa', 'especial')),
  observacoes text, justificativa text, motivo_exclusao text,
  criado_em timestamptz not null default clock_timestamp(), criado_por text not null, criado_papel text not null,
  concluido_em timestamptz, concluido_por text, concluido_papel text,
  alterado timestamptz not null default clock_timestamp(),
  foreign key (colecao, veiculo) references pneus.docs (colecao, id)
);
create index if not exists lavagens_veiculo on pneus.lavagens (colecao, veiculo, data);
create index if not exists lavagens_alterado on pneus.lavagens (alterado);
create unique index if not exists lavagens_uma_aberta on pneus.lavagens (veiculo) where situacao = 'aberta';

create table if not exists pneus.lavagem_fotos (          -- foto trocada fica guardada como inativa
  n bigint generated always as identity primary key,
  lavagem text not null references pneus.lavagens (id),
  etapa text not null check (etapa in ('antes', 'depois')),
  imagem bytea not null, origem text not null check (origem in ('camera', 'galeria')),
  ativa boolean not null default true,
  enviada_em timestamptz not null default clock_timestamp(), enviada_por text not null, papel text not null
);
create unique index if not exists lavagem_fotos_ativa on pneus.lavagem_fotos (lavagem, etapa) where ativa;
create index if not exists lavagem_fotos_lavagem on pneus.lavagem_fotos (lavagem);
alter table pneus.lavagem_fotos alter column imagem set storage external;

create table if not exists pneus.lavagem_auditoria (
  n bigint generated always as identity primary key,
  lavagem text not null references pneus.lavagens (id), acao text not null,
  antes jsonb, depois jsonb, por text not null, papel text not null, quando timestamptz not null default clock_timestamp()
);
create index if not exists lavagem_auditoria_lavagem on pneus.lavagem_auditoria (lavagem);

alter table pneus.lavagens enable row level security;
alter table pneus.lavagem_fotos enable row level security;
alter table pneus.lavagem_auditoria enable row level security;

create or replace function pneus.lav_json(l pneus.lavagens) returns jsonb
language sql stable security definer set search_path = '' as $$
  select to_jsonb(l) - 'colecao' || jsonb_build_object(
    'foto_antes', (select f.enviada_em from pneus.lavagem_fotos f where f.lavagem = l.id and f.etapa = 'antes' and f.ativa),
    'foto_depois', (select f.enviada_em from pneus.lavagem_fotos f where f.lavagem = l.id and f.etapa = 'depois' and f.ativa))
$$;

-- Leva KM e horímetro para o cadastro do veículo e, dele, para os pneus. "velho" desfaz um KM corrigido ou excluído.
create or replace function pneus.lav_veiculo(vid text, velho numeric, novo numeric, volta numeric, dia date, hor numeric, p text) returns void
language plpgsql security definer set search_path = '' as $$
declare v jsonb; n jsonb; atual numeric; reg jsonb;
begin
  select d.dados into v from pneus.docs d where d.colecao = 'veiculos' and d.id = vid for update;
  if v is null then return; end if;
  n := v; atual := (v->>'odo')::numeric; reg := case when jsonb_typeof(v->'log') = 'array' then v->'log' else '[]'::jsonb end;
  if velho is not null and atual = velho then
    reg := coalesce((select jsonb_agg(e order by o) from jsonb_array_elements(reg) with ordinality x(e, o) where not (e->>'d' = dia::text and (e->>'odo')::numeric = velho)), '[]'::jsonb);
    atual := greatest((select max((e->>'odo')::numeric) from jsonb_array_elements(reg) e), volta);
  elsif velho is not null and novo < atual then novo := null;
  end if;
  if novo is not null and (atual is null or novo > atual) then
    atual := novo;
    reg := coalesce((select jsonb_agg(e order by e->>'d') from jsonb_array_elements(reg) e where e->>'d' <> dia::text and (e->>'odo')::numeric <= novo), '[]'::jsonb) || jsonb_build_object('d', dia::text, 'odo', novo);
    if jsonb_array_length(reg) > 40 then reg := (select jsonb_agg(e order by o) from jsonb_array_elements(reg) with ordinality x(e, o) where o > jsonb_array_length(reg) - 40); end if;
  end if;
  n := n || jsonb_build_object('odo', atual, 'log', reg, 'hor', hor);
  if n is distinct from v then
    insert into pneus.historico (colecao, id, dados, papel) values ('veiculos', vid, v, p);
    update pneus.docs d set dados = n, alterado = clock_timestamp() where d.colecao = 'veiculos' and d.id = vid;
  end if;
  -- pneu montado sem ponto de partida passa a contar o km daqui
  if atual is not null then
    with m as (select d.id, d.dados from pneus.docs d where d.colecao = 'pneus' and d.dados->>'vid' = lav_veiculo.vid and d.dados->>'status' = 'montado' and ((d.dados->>'odo') is null or (velho is not null and (d.dados->>'odo')::numeric = velho and velho <> atual)) for update),
         h as (insert into pneus.historico (colecao, id, dados, papel) select 'pneus', m.id, m.dados, p from m)
    update pneus.docs d set dados = d.dados || jsonb_build_object('odo', atual), alterado = clock_timestamp() from m where d.colecao = 'pneus' and d.id = m.id;
  end if;
end $$;

create or replace function public.ler_lavagens(chave text, desde timestamptz default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object('agora', now(), 'itens', coalesce((select jsonb_agg(pneus.lav_json(l)) from pneus.lavagens l where desde is null or l.alterado > desde - interval '15 seconds'), '[]'::jsonb));
end $$;

-- acao: salvar, concluir ou excluir. Devolve o registro como ficou.
create or replace function public.gravar_lavagem(chave text, id text, acao text, dados jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); l pneus.lavagens; a pneus.lavagens; v jsonb; u pneus.lavagens; ult date; falta text[] := '{}'; nome text; feito text;
  agora timestamp := clock_timestamp() at time zone 'America/Sao_Paulo';
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if acao is null or acao not in ('salvar', 'concluir', 'excluir') or jsonb_typeof(dados) is distinct from 'object' or length(dados::text) > 20000 then return jsonb_build_object('erro', 'dados'); end if;
  select * into l from pneus.lavagens x where x.id = id for update;
  if not found then
    if acao <> 'salvar' then return jsonb_build_object('erro', 'dados'); end if;
    select d.dados into v from pneus.docs d where d.colecao = 'veiculos' and d.id = dados->>'veiculo' and d.dados is not null;
    if v is null then return jsonb_build_object('erro', 'dados'); end if;
    begin
      insert into pneus.lavagens (id, veiculo, frota, placa, tipo_veiculo, marca, modelo, unidade, data, inicio, criado_por, criado_papel)
      values (id, dados->>'veiculo', v->>'frota', v->>'placa', v->>'tipo', v->>'marca', v->>'modelo', v->>'unid', agora::date, date_trunc('minute', agora)::time, quem, p) returning * into l;
    exception when unique_violation then return jsonb_build_object('erro', 'aberta'); end;
    feito := 'criada'; a := null;
  else a := l; end if;

  if l.situacao = 'excluida' then return jsonb_build_object('erro', 'permissao'); end if;
  if l.situacao = 'concluida' and p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;

  if acao = 'excluir' then
    if length(trim(coalesce(dados->>'motivo', ''))) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
    if l.situacao = 'concluida' and not exists (select from pneus.lavagens x where x.veiculo = l.veiculo and x.situacao = 'concluida' and x.concluido_em > l.concluido_em) then perform pneus.lav_veiculo(l.veiculo, l.km, null, l.km_anterior, l.data, l.horimetro_anterior, p); end if;
    l.situacao := 'excluida'; l.motivo_exclusao := left(trim(dados->>'motivo'), 500); feito := 'excluída';
  else
    begin
      if dados ? 'inicio' then l.inicio := nullif(dados->>'inicio', '')::time; end if;
      if dados ? 'fim' then l.fim := nullif(dados->>'fim', '')::time; end if;
      if dados ? 'km' then l.km := round((dados->>'km')::numeric); end if;
      if dados ? 'horimetro' then l.horimetro := round((dados->>'horimetro')::numeric, 1); end if;
      if dados ? 'tipo' then l.tipo := nullif(dados->>'tipo', ''); end if;
    exception when others then return jsonb_build_object('erro', 'dados'); end;
    if l.km < 0 or l.horimetro < 0 or l.km > 9999999 or l.horimetro > 999999 or l.tipo not in ('simples', 'completa', 'especial') then return jsonb_build_object('erro', 'dados'); end if;
    if dados ? 'responsavel' then l.responsavel := nullif(left(trim(dados->>'responsavel'), 80), ''); end if;
    if dados ? 'motorista' then l.motorista := nullif(left(trim(dados->>'motorista'), 80), ''); end if;
    if dados ? 'observacoes' then l.observacoes := nullif(left(trim(dados->>'observacoes'), 1000), ''); end if;
    if dados ? 'justificativa' then l.justificativa := nullif(left(trim(dados->>'justificativa'), 500), ''); end if;

    if acao = 'concluir' or l.situacao = 'concluida' then
      if l.situacao = 'aberta' then
        l.fim := coalesce(l.fim, date_trunc('minute', agora)::time);
        -- último registro: a última lavagem concluída ou, se for mais novo, o hodômetro do cadastro
        select * into u from pneus.lavagens x where x.veiculo = l.veiculo and x.situacao = 'concluida' order by x.concluido_em desc limit 1;
        select d.dados into v from pneus.docs d where d.colecao = 'veiculos' and d.id = l.veiculo;
        ult := (select max(e->>'d')::date from jsonb_array_elements(case when jsonb_typeof(v->'log') = 'array' then v->'log' else '[]'::jsonb end) e);
        l.km_anterior := case when u.id is null or ult > u.data then coalesce((v->>'odo')::numeric, u.km) else u.km end;
        l.horimetro_anterior := coalesce(u.horimetro, (v->>'hor')::numeric);
      end if;
      foreach nome in array array['inicio', 'fim', 'km', 'horimetro', 'responsavel', 'motorista', 'tipo'] loop if to_jsonb(l)->>nome is null then falta := falta || nome; end if; end loop;
      foreach nome in array array['antes', 'depois'] loop if not exists (select from pneus.lavagem_fotos f where f.lavagem = l.id and f.etapa = nome and f.ativa) then falta := falta || ('foto_' || nome); end if; end loop;
      if cardinality(falta) > 0 then return jsonb_build_object('erro', 'falta', 'campos', to_jsonb(falta)); end if;
      if (l.km < l.km_anterior or l.horimetro < l.horimetro_anterior) and length(coalesce(l.justificativa, '')) < 5 then return jsonb_build_object('erro', 'reducao', 'km', l.km_anterior, 'horimetro', l.horimetro_anterior); end if;
      if l.situacao = 'aberta' then
        l.situacao := 'concluida'; l.concluido_em := clock_timestamp(); l.concluido_por := quem; l.concluido_papel := p; feito := 'concluída';
        perform pneus.lav_veiculo(l.veiculo, null, l.km, null, l.data, l.horimetro, p);
      elsif (l.km <> a.km or l.horimetro <> a.horimetro) and not exists (select from pneus.lavagens x where x.veiculo = l.veiculo and x.situacao = 'concluida' and x.concluido_em > l.concluido_em) then
        perform pneus.lav_veiculo(l.veiculo, a.km, l.km, l.km_anterior, l.data, l.horimetro, p);
      end if;
    end if;
  end if;

  if feito is null and l is not distinct from a then return jsonb_build_object('item', pneus.lav_json(l)); end if;
  l.alterado := clock_timestamp();
  update pneus.lavagens x set situacao = l.situacao, inicio = l.inicio, fim = l.fim, km = l.km, horimetro = l.horimetro, km_anterior = l.km_anterior, horimetro_anterior = l.horimetro_anterior,
    responsavel = l.responsavel, motorista = l.motorista, tipo = l.tipo, observacoes = l.observacoes, justificativa = l.justificativa, motivo_exclusao = l.motivo_exclusao,
    concluido_em = l.concluido_em, concluido_por = l.concluido_por, concluido_papel = l.concluido_papel, alterado = l.alterado where x.id = l.id;
  insert into pneus.lavagem_auditoria (lavagem, acao, antes, depois, por, papel)
  select l.id, coalesce(feito, case when l.situacao = 'concluida' then 'corrigida' else 'alterada' end), jsonb_object_agg(n.key, o.value), jsonb_object_agg(n.key, n.value), quem, p
  from jsonb_each(to_jsonb(l) - 'alterado' - 'colecao') n left join jsonb_each(case when a.id is null then '{}'::jsonb else to_jsonb(a) end) o on o.key = n.key where n.value is distinct from coalesce(o.value, 'null'::jsonb);
  return jsonb_build_object('item', pneus.lav_json(l));
end $$;

-- Só entra foto em lavagem aberta. Depois de concluída, ninguém troca nem apaga.
create or replace function public.foto_lavagem(chave text, lavagem text, etapa text, imagem text, origem text, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); l pneus.lavagens; b bytea; troca boolean;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if etapa is null or etapa not in ('antes', 'depois') or origem is null or origem not in ('camera', 'galeria') or imagem is null or length(imagem) > 400000 or imagem !~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$' then return jsonb_build_object('erro', 'dados'); end if;
  begin b := decode(substr(imagem, 24), 'base64'); exception when others then return jsonb_build_object('erro', 'dados'); end;
  if substr(b, 1, 3) <> '\xffd8ff'::bytea then return jsonb_build_object('erro', 'dados'); end if;
  select * into l from pneus.lavagens x where x.id = lavagem for update;
  if not found then return jsonb_build_object('erro', 'dados'); end if;
  if l.situacao <> 'aberta' then return jsonb_build_object('erro', 'permissao'); end if;
  if etapa = 'depois' and not exists (select from pneus.lavagem_fotos f where f.lavagem = l.id and f.etapa = 'antes' and f.ativa) then return jsonb_build_object('erro', 'ordem'); end if;
  update pneus.lavagem_fotos f set ativa = false where f.lavagem = l.id and f.etapa = etapa and f.ativa; troca := found;
  insert into pneus.lavagem_fotos (lavagem, etapa, imagem, origem, enviada_por, papel) values (l.id, etapa, b, origem, quem, p);
  insert into pneus.lavagem_auditoria (lavagem, acao, por, papel) values (l.id, 'foto ' || etapa || case when troca then ' trocada' else ' enviada' end, quem, p);
  update pneus.lavagens x set alterado = clock_timestamp() where x.id = l.id returning * into l;
  return jsonb_build_object('item', pneus.lav_json(l));
end $$;

-- Fotos do registro; a auditoria vai só para o gestor.
create or replace function public.ver_lavagem(chave text, id text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object(
    'fotos', coalesce((select jsonb_object_agg(f.etapa, jsonb_build_object('img', 'data:image/jpeg;base64,' || translate(encode(f.imagem, 'base64'), E'\n', ''), 'caminho', f.caminho, 'apagada', f.apagada_em, 'em', f.enviada_em, 'por', f.enviada_por, 'origem', f.origem)) from pneus.lavagem_fotos f where f.lavagem = id and f.ativa), '{}'::jsonb),
    'auditoria', case when p = 'gestor' then coalesce((select jsonb_agg(jsonb_build_object('acao', x.acao, 'antes', x.antes, 'depois', x.depois, 'por', x.por, 'papel', x.papel, 'quando', x.quando) order by x.n) from pneus.lavagem_auditoria x where x.lavagem = id), '[]'::jsonb) end);
end $$;

revoke all on all functions in schema pneus from public;
revoke all on function public.ler_lavagens(text, timestamptz), public.gravar_lavagem(text, text, text, jsonb, text), public.foto_lavagem(text, text, text, text, text, text), public.ver_lavagem(text, text) from public;
do $$ begin
  if exists (select from pg_roles where rolname = 'anon') then
    revoke all on all functions in schema pneus from anon, authenticated;
    grant execute on function public.ler_lavagens(text, timestamptz), public.gravar_lavagem(text, text, text, jsonb, text), public.foto_lavagem(text, text, text, text, text, text), public.ver_lavagem(text, text) to anon, authenticated;
  end if;
end $$;

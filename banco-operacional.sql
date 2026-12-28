-- Módulo Controle Operacional: fichas de controle de coleta. Executar depois de banco.sql e banco-lavagens.sql. Pode ser executado mais de uma vez.
-- Uma ficha por saída do caminhão, com as viagens dentro. A leitura é por período: são centenas de fichas por mês.

create table if not exists pneus.fichas (
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  situacao text not null default 'pendente' check (situacao in ('pendente', 'fechada', 'excluida')),
  origem text not null default 'ficha' check (origem in ('ficha', 'planilha')),
  data date not null, servico text not null check (servico in ('dom', 'dif', 'rsi', 'rst', 'sel', 'out')),
  turno text check (turno in ('D', 'N')), unidade text, setor text,
  frota text not null, vid text,                          -- vid: veículo do cadastro; caminhão de fora fica só com o prefixo
  motorista text, substituto text, coletores text[] not null default '{}',
  saida time, chegada time, ref_ini time, ref_fim time,
  km_ini numeric check (km_ini >= 0), km_fim numeric check (km_fim >= 0), hor_ini numeric check (hor_ini >= 0), hor_fim numeric check (hor_fim >= 0),
  viagens jsonb not null default '[]',                    -- i/f início e fim no setor, b balança, d descarga: h hora e k km; t tíquete, p peso em kg, g grupo do resíduo
  ocorrencias text, cabine_limpa boolean, cabine_hora time, objetos boolean, objetos_quais text,
  justificativa text, nota text, motivo_exclusao text, levou boolean not null default false, -- levou: atualizou o hodômetro do cadastro
  criado_em timestamptz not null default clock_timestamp(), criado_por text not null, fechado_em timestamptz, fechado_por text,
  alterado timestamptz not null default clock_timestamp()
);
create index if not exists fichas_data on pneus.fichas (data);
create index if not exists fichas_alterado on pneus.fichas (alterado);
create index if not exists fichas_viagens on pneus.fichas using gin (viagens jsonb_path_ops);
drop index if exists pneus.fichas_unica;
create unique index fichas_unica on pneus.fichas (frota, data, saida, km_ini) where situacao <> 'excluida';

create table if not exists pneus.ficha_auditoria (
  n bigint generated always as identity primary key, ficha text not null references pneus.fichas (id), acao text not null,
  antes jsonb, depois jsonb, por text not null, papel text not null, quando timestamptz not null default clock_timestamp()
);
create index if not exists ficha_auditoria_ficha on pneus.ficha_auditoria (ficha);
alter table pneus.fichas enable row level security;
alter table pneus.ficha_auditoria enable row level security;

create or replace function pneus.ficha_json(f pneus.fichas) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_strip_nulls(to_jsonb(f) - 'criado_em' - 'fechado_em' - 'levou') $$;

-- Confere e padroniza os dados que chegam da tela ou da planilha. Qualquer valor fora do formato derruba a gravação.
create or replace function pneus.ficha_le(f pneus.fichas, d jsonb) returns pneus.fichas language plpgsql stable set search_path = '' as $$
declare k text; x jsonb; y jsonb; o jsonb; lista jsonb := '[]'; n numeric;
begin
  if d ? 'data' then f.data := (d->>'data')::date; if f.data < '2020-01-01' or f.data > (now() at time zone 'America/Sao_Paulo')::date + 1 then raise exception 'data'; end if; end if;
  if d ? 'servico' then f.servico := d->>'servico'; end if;
  if d ? 'turno' then f.turno := nullif(d->>'turno', ''); end if;
  if d ? 'unidade' then f.unidade := nullif(left(trim(d->>'unidade'), 60), ''); end if;
  if d ? 'setor' then f.setor := nullif(left(upper(replace(trim(d->>'setor'), '/', '-')), 20), ''); end if;
  if d ? 'frota' then f.frota := nullif(left(upper(trim(d->>'frota')), 20), ''); end if;
  if d ? 'motorista' then f.motorista := nullif(left(trim(d->>'motorista'), 60), ''); end if;
  if d ? 'substituto' then f.substituto := nullif(left(trim(d->>'substituto'), 60), ''); end if;
  if d ? 'coletores' then f.coletores := coalesce((select array_agg(left(trim(e), 60) order by o1) from jsonb_array_elements_text(d->'coletores') with ordinality z(e, o1) where trim(e) <> '' and o1 <= 8), '{}'); end if;
  if d ? 'saida' then f.saida := nullif(d->>'saida', '')::time; end if;
  if d ? 'chegada' then f.chegada := nullif(d->>'chegada', '')::time; end if;
  if d ? 'ref_ini' then f.ref_ini := nullif(d->>'ref_ini', '')::time; end if;
  if d ? 'ref_fim' then f.ref_fim := nullif(d->>'ref_fim', '')::time; end if;
  if d ? 'km_ini' then f.km_ini := round((d->>'km_ini')::numeric); end if;
  if d ? 'km_fim' then f.km_fim := round((d->>'km_fim')::numeric); end if;
  if d ? 'hor_ini' then f.hor_ini := round((d->>'hor_ini')::numeric, 1); end if;
  if d ? 'hor_fim' then f.hor_fim := round((d->>'hor_fim')::numeric, 1); end if;
  if greatest(f.km_ini, f.km_fim) > 9999999 or greatest(f.hor_ini, f.hor_fim) > 999999 then raise exception 'numero'; end if;
  if d ? 'ocorrencias' then f.ocorrencias := nullif(left(trim(d->>'ocorrencias'), 1500), ''); end if;
  if d ? 'cabine_limpa' then f.cabine_limpa := (d->>'cabine_limpa')::boolean; end if;
  if d ? 'cabine_hora' then f.cabine_hora := nullif(d->>'cabine_hora', '')::time; end if;
  if d ? 'objetos' then f.objetos := (d->>'objetos')::boolean; end if;
  if d ? 'objetos_quais' then f.objetos_quais := nullif(left(trim(d->>'objetos_quais'), 300), ''); end if;
  if d ? 'justificativa' then f.justificativa := nullif(left(trim(d->>'justificativa'), 500), ''); end if;
  if d ? 'nota' then f.nota := nullif(left(trim(d->>'nota'), 500), ''); end if;
  if d ? 'viagens' then
    if jsonb_typeof(d->'viagens') <> 'array' or jsonb_array_length(d->'viagens') > 12 then raise exception 'viagens'; end if;
    for x in select e from jsonb_array_elements(d->'viagens') e loop
      o := '{}';
      foreach k in array array['ih', 'fh', 'bh', 'dh'] loop if nullif(x->>k, '') is not null then o := o || jsonb_build_object(k, to_char((x->>k)::time, 'HH24:MI')); end if; end loop;
      foreach k in array array['ik', 'fk', 'bk', 'dk', 'p'] loop if nullif(x->>k, '') is not null then n := round((x->>k)::numeric); if n < 0 or n > 9999999 then raise exception 'numero'; end if; o := o || jsonb_build_object(k, n); end if; end loop;
      if nullif(trim(x->>'t'), '') is not null then o := o || jsonb_build_object('t', left(upper(trim(x->>'t')), 20)); end if;
      if nullif(trim(x->>'g'), '') is not null then o := o || jsonb_build_object('g', left(upper(trim(x->>'g')), 10)); end if;
      if o <> '{}' then lista := lista || o; end if;
    end loop;
    f.viagens := lista;
  end if;
  select v.id into f.vid from pneus.docs v where v.colecao = 'veiculos' and v.dados is not null and upper(trim(v.dados->>'frota')) = f.frota limit 1;
  return f;
end $$;

-- O serviço e o caminhão têm que ser do mesmo centro de custo. Devolve o motivo da recusa, ou nulo quando está certo.
create or replace function pneus.ficha_centro(f pneus.fichas) returns text language plpgsql stable set search_path = '' as $$
declare cc text; s text := case f.servico when 'dom' then 'cc2' when 'dif' then 'cc1' when 'rsi' then 'cc3' when 'rst' then 'cc3' when 'sel' then 'cc5' end; n text;
begin
  if f.vid is null then return format('O caminhão %s não está no cadastro de veículos. Corrija o prefixo ou cadastre o caminhão com o centro de custo dele.', f.frota); end if;
  select nullif(d.dados->>'cc', '') into cc from pneus.docs d where d.colecao = 'veiculos' and d.id = f.vid;
  if cc is null then return format('O caminhão %s está sem centro de custo. Informe o centro no cadastro dele, em Veículos, para poder salvar.', f.frota); end if;
  if cc = s or (s is null and cc not in ('cc1', 'cc2', 'cc3', 'cc5')) then return null; end if;
  select c.nome into n from pneus.est_centros c where c.id = cc;
  return format('O caminhão %s é do centro de custo %s, que não é o do serviço escolhido. Corrija o serviço ou o prefixo para poder salvar.', f.frota, coalesce(n, cc));
end $$;

create or replace function public.ler_fichas(chave text, de date, ate date, desde timestamptz default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if pneus.papel_de(chave) is null then return jsonb_build_object('erro', 'chave'); end if;
  if de is null or ate is null or ate - de not between 0 and 190 then return jsonb_build_object('erro', 'periodo'); end if;
  -- a ficha que mudou de data também vai na atualização, para sair da tela onde estava
  return jsonb_build_object('agora', now(), 'itens', coalesce((select jsonb_agg(pneus.ficha_json(f)) from pneus.fichas f
    where case when desde is null then f.data between de and ate and f.situacao <> 'excluida' else f.alterado > desde - interval '15 seconds' end), '[]'::jsonb));
end $$;

-- Totais por mês e serviço dos últimos 12 meses, setores usados e última leitura de cada caminhão.
create or replace function public.resumo_fichas(chave text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if pneus.papel_de(chave) is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object(
    'meses', coalesce((select jsonb_agg(to_jsonb(m)) from (select to_char(f.data, 'YYYY-MM') as mes, f.servico, count(*) as fichas, coalesce(sum(jsonb_array_length(f.viagens)), 0) as viagens,
        coalesce(sum((select sum((e->>'p')::numeric) from jsonb_array_elements(f.viagens) e)), 0) as peso, coalesce(sum(f.km_fim - f.km_ini) filter (where f.km_fim - f.km_ini between 0 and 500), 0) as km
      from pneus.fichas f where f.situacao <> 'excluida' and f.data >= date_trunc('month', current_date) - interval '11 months' group by 1, 2) m), '[]'::jsonb),
    'setores', coalesce((select jsonb_agg(jsonb_build_object('s', x.setor, 'v', x.servico)) from (select distinct f.setor, f.servico from pneus.fichas f where f.situacao <> 'excluida' and f.setor is not null) x), '[]'::jsonb),
    'pendentes', coalesce((select jsonb_agg(pneus.ficha_json(f) order by f.data) from pneus.fichas f where f.situacao = 'pendente'), '[]'::jsonb),
    'ult', coalesce((select jsonb_object_agg(u.frota, jsonb_build_object('d', u.data, 'km', u.km_fim, 'hor', u.hor_fim)) from (select distinct on (f.frota) f.frota, f.data, f.km_fim, f.hor_fim from pneus.fichas f where f.situacao = 'fechada' and f.km_fim is not null order by f.frota, f.data desc, f.saida desc nulls last) u), '{}'::jsonb));
end $$;

-- Leva KM e horímetro da ficha para o cadastro, só quando a ficha é o registro mais novo do veículo.
create or replace function pneus.ficha_odo(f pneus.fichas, p text) returns boolean language plpgsql security definer set search_path = '' as $$
declare v jsonb; ult date; dia date;
begin
  select d.dados into v from pneus.docs d where d.colecao = 'veiculos' and d.id = f.vid;
  if v is null or f.km_fim is null then return false; end if;
  dia := f.data + case when f.chegada < f.saida then 1 else 0 end;
  ult := (select max(e->>'d')::date from jsonb_array_elements(case when jsonb_typeof(v->'log') = 'array' then v->'log' else '[]'::jsonb end) e);
  if dia < ult or f.km_fim <= (v->>'odo')::numeric then return false; end if;
  perform pneus.lav_veiculo(f.vid, null, f.km_fim, null, dia, greatest(f.hor_fim, (v->>'hor')::numeric), p);
  return true;
end $$;

-- acao: salvar (fica pendente, pode completar depois), fechar ou excluir. Ficha fechada só o gestor corrige.
create or replace function public.gravar_ficha(chave text, id text, acao text, dados jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); f pneus.fichas; a pneus.fichas; v jsonb; falta text[] := '{}'; k text; r record; feito text; motivos text[] := '{}'; dia date;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if id is null or id !~ '^[A-Za-z0-9_-]{1,80}$' or acao is null or acao not in ('salvar', 'fechar', 'excluir') or jsonb_typeof(dados) is distinct from 'object' or length(dados::text) > 30000 then return jsonb_build_object('erro', 'dados'); end if;
  select * into f from pneus.fichas x where x.id = id for update;
  if not found then
    if acao = 'excluir' then return jsonb_build_object('erro', 'dados'); end if;
    f.id := id; f.situacao := 'pendente'; f.origem := 'ficha'; f.coletores := '{}'; f.viagens := '[]'; f.levou := false; f.criado_em := clock_timestamp(); f.criado_por := quem; feito := 'criada'; a := null;
  else a := f; end if;
  if f.situacao = 'excluida' or (f.situacao = 'fechada' and p <> 'gestor') then return jsonb_build_object('erro', 'permissao'); end if;

  if acao = 'excluir' then
    if length(trim(coalesce(dados->>'motivo', ''))) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
    f.situacao := 'excluida'; f.motivo_exclusao := left(trim(dados->>'motivo'), 500); feito := 'excluída';
  else
    begin f := pneus.ficha_le(f, dados - 'nota'); exception when others then return jsonb_build_object('erro', 'dados'); end;
    if f.data is null or f.frota is null or f.servico is null or f.servico not in ('dom', 'dif', 'rsi', 'rst', 'sel', 'out') or f.turno not in ('D', 'N') then return jsonb_build_object('erro', 'falta', 'campos', to_jsonb(array['data', 'frota', 'servico'])); end if;
    k := pneus.ficha_centro(f); if k is not null then return jsonb_build_object('erro', 'centro', 'motivo', k); end if;
    if exists (select from pneus.fichas x where x.id <> f.id and x.situacao <> 'excluida' and x.frota = f.frota and x.data = f.data and x.saida = f.saida and x.km_ini = f.km_ini) then return jsonb_build_object('erro', 'repetida'); end if;
    if acao = 'fechar' or f.situacao = 'fechada' then
      foreach k in array array['turno', 'setor', 'motorista', 'saida', 'chegada', 'km_ini', 'km_fim'] loop if to_jsonb(f)->>k is null then falta := falta || k; end if; end loop;
      if jsonb_array_length(f.viagens) = 0 then falta := falta || 'viagens'::text; end if;
      if cardinality(falta) > 0 then return jsonb_build_object('erro', 'falta', 'campos', to_jsonb(falta)); end if;
      if length(coalesce(f.justificativa, '')) < 5 then
        if f.km_fim < f.km_ini then motivos := motivos || 'O KM de chegada é menor que o de saída'::text; elsif f.km_fim - f.km_ini > 500 then motivos := motivos || 'O caminhão rodou mais de 500 km'::text; end if;
        if f.hor_fim < f.hor_ini then motivos := motivos || 'O horímetro de chegada é menor que o de saída'::text; elsif f.hor_fim - f.hor_ini > 30 then motivos := motivos || 'O horímetro subiu mais de 30 horas'::text; end if;
        for r in select e->>'t' as t, x.frota, x.data from jsonb_array_elements(f.viagens) e join pneus.fichas x on x.id <> f.id and x.situacao <> 'excluida' and x.viagens @> jsonb_build_array(jsonb_build_object('t', e->>'t')) where e->>'t' ~ '^\d{4,}$' limit 3 loop
          motivos := motivos || format('O tíquete %s já está na ficha do %s de %s', r.t, r.frota, to_char(r.data, 'DD/MM/YYYY')); end loop;
        if cardinality(motivos) > 0 then return jsonb_build_object('erro', 'conferir', 'motivos', to_jsonb(motivos)); end if;
      end if;
      if f.situacao = 'pendente' then f.situacao := 'fechada'; f.fechado_em := clock_timestamp(); f.fechado_por := quem; feito := case when feito is null then 'fechada' else 'criada e fechada' end; end if;
    end if;
  end if;
  if feito is null and f is not distinct from a then return jsonb_build_object('item', pneus.ficha_json(f)); end if;

  -- hodômetro do cadastro: desfaz o que esta ficha levou, se ainda for o valor atual, e leva o novo
  if a.levou and (f.situacao = 'excluida' or f.km_fim is distinct from a.km_fim or f.hor_fim is distinct from a.hor_fim or f.vid is distinct from a.vid or f.data is distinct from a.data) then
    dia := a.data + case when a.chegada < a.saida then 1 else 0 end;
    select d.dados into v from pneus.docs d where d.colecao = 'veiculos' and d.id = a.vid;
    if (v->>'odo')::numeric = a.km_fim then perform pneus.lav_veiculo(a.vid, a.km_fim, null, a.km_ini, dia, case when (v->>'hor')::numeric = a.hor_fim then a.hor_ini else (v->>'hor')::numeric end, p); end if;
    f.levou := false;
  end if;
  if f.situacao = 'fechada' and f.origem = 'ficha' and not f.levou then f.levou := pneus.ficha_odo(f, p); end if;

  f.alterado := clock_timestamp();
  begin
    if a.id is null then insert into pneus.fichas select f.*; else
      update pneus.fichas x set (situacao, data, servico, turno, unidade, setor, frota, vid, motorista, substituto, coletores, saida, chegada, ref_ini, ref_fim, km_ini, km_fim, hor_ini, hor_fim, viagens, ocorrencias, cabine_limpa, cabine_hora, objetos, objetos_quais, justificativa, motivo_exclusao, levou, fechado_em, fechado_por, alterado)
        = (f.situacao, f.data, f.servico, f.turno, f.unidade, f.setor, f.frota, f.vid, f.motorista, f.substituto, f.coletores, f.saida, f.chegada, f.ref_ini, f.ref_fim, f.km_ini, f.km_fim, f.hor_ini, f.hor_fim, f.viagens, f.ocorrencias, f.cabine_limpa, f.cabine_hora, f.objetos, f.objetos_quais, f.justificativa, f.motivo_exclusao, f.levou, f.fechado_em, f.fechado_por, f.alterado) where x.id = f.id;
    end if;
  exception when unique_violation then raise exception 'ficha repetida' using errcode = 'FR002'; end;
  insert into pneus.ficha_auditoria (ficha, acao, antes, depois, por, papel)
  select f.id, coalesce(feito, case when f.situacao = 'fechada' then 'corrigida' else 'alterada' end), jsonb_object_agg(n.key, o.value), jsonb_object_agg(n.key, n.value), quem, p
  from jsonb_each(to_jsonb(f) - 'alterado' - 'levou') n left join jsonb_each(case when a.id is null then '{}'::jsonb else to_jsonb(a) end) o on o.key = n.key where n.value is distinct from coalesce(o.value, 'null'::jsonb);
  return jsonb_build_object('item', pneus.ficha_json(f));
exception when sqlstate 'FR002' then return jsonb_build_object('erro', 'repetida'); -- tudo o que foi feito acima volta atrás
end $$;

-- Importação da planilha: só o gestor. Repetir a mesma planilha não duplica, e não mexe no hodômetro nem no que foi lançado ou corrigido à mão.
create or replace function public.importar_fichas(chave text, dados jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); d jsonb; f pneus.fichas; a pneus.fichas; novas int := 0; atual int := 0; iguais int := 0; mantidas int := 0; ruins jsonb := '[]';
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if jsonb_typeof(dados) is distinct from 'array' or jsonb_array_length(dados) > 400 then return jsonb_build_object('erro', 'dados'); end if;
  for d in select e from jsonb_array_elements(dados) e loop
    begin
      select * into a from pneus.fichas x where x.id = d->>'id' for update;
      if a.id is not null and (a.origem <> 'planilha' or a.situacao = 'excluida' or exists (select from pneus.ficha_auditoria u where u.ficha = a.id and u.acao not in ('importada', 'reimportada'))) then mantidas := mantidas + 1; continue; end if;
      f := a;
      if a.id is null then f.id := d->>'id'; f.origem := 'planilha'; f.coletores := '{}'; f.viagens := '[]'; f.levou := false; f.criado_em := clock_timestamp(); f.criado_por := quem; end if;
      f := pneus.ficha_le(f, d);
      f.situacao := case when f.km_fim is null or f.chegada is null or f.saida is null or f.km_ini is null or jsonb_array_length(f.viagens) = 0 then 'pendente' else 'fechada' end;
      if f is not distinct from a then iguais := iguais + 1; continue; end if;
      f.alterado := clock_timestamp(); if f.situacao = 'fechada' then f.fechado_em := coalesce(f.fechado_em, f.alterado); f.fechado_por := coalesce(f.fechado_por, quem); end if;
      if a.id is null then insert into pneus.fichas select f.*; novas := novas + 1;
      else update pneus.fichas x set (situacao, data, servico, turno, unidade, setor, frota, vid, motorista, substituto, coletores, saida, chegada, km_ini, km_fim, hor_ini, hor_fim, viagens, nota, fechado_em, fechado_por, alterado)
        = (f.situacao, f.data, f.servico, f.turno, f.unidade, f.setor, f.frota, f.vid, f.motorista, f.substituto, f.coletores, f.saida, f.chegada, f.km_ini, f.km_fim, f.hor_ini, f.hor_fim, f.viagens, f.nota, f.fechado_em, f.fechado_por, f.alterado) where x.id = f.id; atual := atual + 1; end if;
      insert into pneus.ficha_auditoria (ficha, acao, por, papel) values (f.id, case when a.id is null then 'importada' else 'reimportada' end, quem, p);
    exception when unique_violation then mantidas := mantidas + 1;
      when others then ruins := ruins || jsonb_build_object('id', d->>'id', 'erro', sqlerrm);
    end;
  end loop;
  return jsonb_build_object('novas', novas, 'atualizadas', atual, 'iguais', iguais, 'mantidas', mantidas, 'recusadas', ruins);
end $$;

create or replace function public.auditoria_ficha(chave text, id text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if pneus.papel_de(chave) is distinct from 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  return jsonb_build_object('itens', coalesce((select jsonb_agg(jsonb_build_object('acao', x.acao, 'antes', x.antes, 'depois', x.depois, 'por', x.por, 'papel', x.papel, 'quando', x.quando) order by x.n) from pneus.ficha_auditoria x where x.ficha = auditoria_ficha.id), '[]'::jsonb));
end $$;

revoke all on all functions in schema pneus from public;
revoke all on function public.ler_fichas(text, date, date, timestamptz), public.resumo_fichas(text), public.gravar_ficha(text, text, text, jsonb, text), public.importar_fichas(text, jsonb, text), public.auditoria_ficha(text, text) from public;
do $$ begin
  if exists (select from pg_roles where rolname = 'anon') then
    revoke all on all functions in schema pneus from anon, authenticated;
    revoke all on pneus.fichas, pneus.ficha_auditoria from anon, authenticated;
    grant execute on function public.ler_fichas(text, date, date, timestamptz), public.resumo_fichas(text), public.gravar_ficha(text, text, text, jsonb, text), public.importar_fichas(text, jsonb, text), public.auditoria_ficha(text, text) to anon, authenticated;
  end if;
end $$;

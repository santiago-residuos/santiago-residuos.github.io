-- Módulo de escala de trabalho 5x2 (Manutenção e Lavador) e escala DSR da coleta. Executar depois de banco.sql. Pode ser executado mais de uma vez.
-- Só o gestor altera. O inspetor consulta, sem ver justificativas nem o motivo das ausências.

create table if not exists pneus.colaboradores (
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  matricula text,                                         -- nula só no que veio da planilha, até o gestor informar
  nome text not null,
  inicio date not null,
  vig jsonb not null check (jsonb_typeof(vig) = 'array' and jsonb_array_length(vig) > 0), -- função, equipe, horário, ciclo e situação, cada um com a data em que passou a valer
  base jsonb not null default '{}',                       -- programação oficial importada: {"2027": "365 letras"}; T trabalho, D folga, H feriado. Nunca é alterada
  segue text references pneus.colaboradores (id),         -- de quem a escala foi copiada
  substitui text references pneus.colaboradores (id),
  excluido boolean not null default false,
  criado_em timestamptz not null default clock_timestamp(), criado_por text not null,
  alterado timestamptz not null default clock_timestamp()
);
-- manut: escala de Manutenção e Lavador; op: escala DSR da coleta (grupos A a F, diurno e noturno). Uma pessoa fica em uma das duas
alter table pneus.colaboradores add column if not exists area text not null default 'manut';
do $$ begin
  if not exists (select from pg_constraint where conname = 'colaboradores_area') then alter table pneus.colaboradores add constraint colaboradores_area check (area in ('manut', 'op')); end if;
end $$;
create unique index if not exists colaboradores_matricula on pneus.colaboradores (lower(matricula)) where not excluido;
create index if not exists colaboradores_alterado on pneus.colaboradores (alterado);
create index if not exists colaboradores_segue on pneus.colaboradores (segue);
create index if not exists colaboradores_substitui on pneus.colaboradores (substitui);

create table if not exists pneus.escala_ajustes (         -- mudança em um dia; a programação original fica intacta
  id bigint generated always as identity primary key,
  lote text not null check (lote ~ '^[A-Za-z0-9_-]{1,80}$'),
  colaborador text not null references pneus.colaboradores (id),
  data date not null, tipo text not null check (tipo in ('trabalho', 'folga', 'ausencia')),
  motivo text, ini text, fim text, justificativa text not null,
  criado_em timestamptz not null default clock_timestamp(), criado_por text not null,
  anulado_em timestamptz, anulado_por text, anulado_motivo text,
  alterado timestamptz not null default clock_timestamp()
);
create unique index if not exists escala_ajustes_dia on pneus.escala_ajustes (colaborador, data) where anulado_em is null;
create index if not exists escala_ajustes_alterado on pneus.escala_ajustes (alterado);
create index if not exists escala_ajustes_lote on pneus.escala_ajustes (lote);

create table if not exists pneus.escala_auditoria (
  n bigint generated always as identity primary key,
  colaborador text not null references pneus.colaboradores (id), acao text not null,
  antes jsonb, depois jsonb, motivo text, por text not null, quando timestamptz not null default clock_timestamp()
);
create index if not exists escala_auditoria_colaborador on pneus.escala_auditoria (colaborador);

alter table pneus.colaboradores enable row level security;
alter table pneus.escala_ajustes enable row level security;
alter table pneus.escala_auditoria enable row level security;

create or replace function pneus.esc_ajuste_json(a pneus.escala_ajustes, p text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when p = 'gestor' then to_jsonb(a) else to_jsonb(a) - 'motivo' - 'justificativa' - 'anulado_motivo' - 'criado_por' - 'anulado_por' end
$$;

-- o que vale para o colaborador em um dia (nulo antes do início)
create or replace function pneus.esc_vig_em(vig jsonb, d date) returns jsonb
language sql immutable security definer set search_path = '' as $$
  select v from jsonb_array_elements(vig) v where (v->>'de')::date <= d order by v->>'de' desc limit 1
$$;

-- Coleta: a escala é do grupo. Domingo é sempre DSR; o segundo DSR anda um dia por semana, de segunda a sábado,
-- e quem folga no sábado folga na segunda da semana seguinte. Na semana de 14/12/2026 o Grupo C folga na quarta.
create or replace function pneus.esc_grupo(g text) returns jsonb
language sql immutable security definer set search_path = '' as $$
  select case when g ~ '^Grupo [A-F]$' then jsonb_build_object('t', 'rodizio', 'p', 1, 'd', ascii(right(g, 1)) - 64, 'ref', '2026-12-14') when g = 'Sábado fixo' then '{"t": "fixa", "dias": [0, 6]}'::jsonb end
$$;

-- folga pela programação, sem os ajustes; nulo quando a pessoa não está ativa no dia
create or replace function pneus.esc_folga(c pneus.colaboradores, d date) returns boolean
language plpgsql immutable security definer set search_path = '' as $$
declare v jsonb := pneus.esc_vig_em(c.vig, d); k jsonb; w int := extract(dow from d); p int; n int;
begin
  if v is null or not (v->>'ativo')::boolean then return null; end if;
  if not coalesce((v->>'calc')::boolean, false) and c.base ? extract(year from d)::text then return substr(c.base->>(extract(year from d)::text), extract(doy from d)::int, 1) = 'D'; end if;
  k := v->'ciclo';
  if k->>'t' = 'fixa' then return k->'dias' @> to_jsonb(w); end if;
  p := coalesce((k->>'p')::int, 3); n := 7 - p; -- p: primeiro dia do rodízio (1 segunda, 3 quarta, 4 quinta), que segue até sábado
  return w = 0 or w = p + ((((k->>'d')::int - p + ((d - (extract(isodow from d)::int - 1)) - (k->>'ref')::date) / 7) % n) + n) % n;
end $$;

-- confere e limpa função, equipe, horários e ciclo; nulo se algo não serve
create or replace function pneus.esc_limpa(d jsonb) returns jsonb
language plpgsql immutable security definer set search_path = '' as $$
declare r jsonb := jsonb_build_object('ativo', coalesce(d->'ativo' <> 'false'::jsonb, true)); c text; t text; k jsonb := d->'ciclo'; ref date;
begin
  foreach c in array array['funcao', 'equipe', 'turno'] loop
    t := nullif(left(trim(d->>c), 60), ''); if t is null and c <> 'turno' then return null; end if; r := r || jsonb_build_object(c, coalesce(t, ''));
  end loop;
  if coalesce(d->>'ini', '') || coalesce(d->>'fim', '') || coalesce(d->>'sini', '') || coalesce(d->>'sfim', '') = '' then
    if d->>'area' is distinct from 'op' then return null; end if; -- na coleta o horário é opcional: valem 8h24 por dia
  else foreach c in array array['ini', 'fim', 'sini', 'sfim'] loop
    if coalesce(d->>c, '') !~ '^([01]\d|2[0-3]):[0-5]\d$' then return null; end if; r := r || jsonb_build_object(c, d->>c);
  end loop; end if;
  if d->>'ini' = d->>'fim' or d->>'sini' = d->>'sfim' then return null; end if;
  if k->>'t' = 'rodizio' then
    if coalesce(k->>'d', '') !~ '^[1-6]$' or coalesce(k->>'p', '3') !~ '^[134]$' or (k->>'d')::int < coalesce((k->>'p')::int, 3) then return null; end if;
    begin ref := (k->>'ref')::date; exception when others then return null; end;
    if ref is null or extract(isodow from ref) <> 1 then return null; end if;
    k := jsonb_build_object('t', 'rodizio', 'd', (k->>'d')::int, 'ref', ref) || case when k->>'p' in ('1', '4') then jsonb_build_object('p', (k->>'p')::int) else '{}' end;
  elsif k->>'t' = 'fixa' then
    if jsonb_typeof(k->'dias') is distinct from 'array' or jsonb_array_length(k->'dias') <> 2 or k->'dias'->0 = k->'dias'->1 or exists (select from jsonb_array_elements_text(k->'dias') x where x !~ '^[0-6]$') then return null; end if;
    k := jsonb_build_object('t', 'fixa', 'dias', (select jsonb_agg(x::int order by x::int) from jsonb_array_elements_text(k->'dias') x));
  else return null; end if;
  return r || jsonb_build_object('ciclo', k);
end $$;

-- leitura de uma das duas escalas
create or replace function pneus.esc_ler(chave text, desde timestamptz, area text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object('agora', now(),
    'itens', coalesce((select jsonb_agg(to_jsonb(c) - 'criado_por') from pneus.colaboradores c where c.area = area and (desde is null or c.alterado > desde - interval '15 seconds')), '[]'::jsonb),
    'ajustes', coalesce((select jsonb_agg(pneus.esc_ajuste_json(a, p)) from pneus.escala_ajustes a join pneus.colaboradores c on c.id = a.colaborador and c.area = area where (desde is null and a.anulado_em is null) or a.alterado > desde - interval '15 seconds'), '[]'::jsonb));
end $$;
create or replace function public.ler_escala(chave text, desde timestamptz default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$ begin return pneus.esc_ler(chave, desde, 'manut'); end $$;
create or replace function public.ler_escala_op(chave text, desde timestamptz default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$ begin return pneus.esc_ler(chave, desde, 'op'); end $$;

-- o que mudou para um colaborador, no formato da leitura
create or replace function pneus.esc_volta(ids text[]) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('itens', coalesce((select jsonb_agg(to_jsonb(c) - 'criado_por') from pneus.colaboradores c where c.id = any (ids)), '[]'::jsonb),
    'ajustes', coalesce((select jsonb_agg(to_jsonb(a)) from pneus.escala_ajustes a where a.colaborador = any (ids) and (a.anulado_em is null or a.alterado > now() - interval '1 minute')), '[]'::jsonb))
$$;

-- Cadastro e edição. O que muda em função, equipe, horário, escala ou situação vale a partir de dados.de;
-- o que valia antes continua no histórico do colaborador.
create or replace function public.gravar_colaborador(chave text, id text, dados jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); a pneus.colaboradores; o pneus.colaboradores; c pneus.colaboradores;
  mat text := trim(coalesce(dados->>'matricula', '')); nm text := left(regexp_replace(trim(coalesce(dados->>'nome', '')), '\s+', ' ', 'g'), 120); mot text := left(trim(coalesce(dados->>'motivo', '')), 500);
  ini date; de date; n jsonb; u jsonb; nv jsonb; novo boolean; ar text;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if jsonb_typeof(dados) is distinct from 'object' or length(dados::text) > 20000 then return jsonb_build_object('erro', 'dados'); end if;
  if mat !~ '^[A-Za-z0-9./-]{1,20}$' then return jsonb_build_object('erro', 'matricula'); end if;
  if length(nm) < 2 then return jsonb_build_object('erro', 'nome'); end if;
  begin ini := (dados->>'inicio')::date; de := coalesce((dados->>'de')::date, ini); exception when others then return jsonb_build_object('erro', 'data'); end;
  if ini is null or ini < '2000-01-01' or ini > current_date + 1100 or de > current_date + 1100 then return jsonb_build_object('erro', 'data'); end if;
  select * into a from pneus.colaboradores x where x.id = id for update; novo := not found;
  ar := case when not novo then a.area when dados->>'area' = 'op' then 'op' else 'manut' end; dados := dados || jsonb_build_object('area', ar);
  if ar = 'op' then -- os DSR são os do grupo, nunca os que o aparelho mandar
    if coalesce(dados->>'turno', '') not in ('Diurno', 'Noturno') or pneus.esc_grupo(dados->>'equipe') is null then return jsonb_build_object('erro', 'grupo'); end if;
    dados := (dados - 'copia') || jsonb_build_object('ciclo', pneus.esc_grupo(dados->>'equipe'));
  end if;
  n := pneus.esc_limpa(dados); if n is null then return jsonb_build_object('erro', 'dados'); end if;
  if exists (select from pneus.colaboradores x where lower(x.matricula) = lower(mat) and not x.excluido and x.id <> id) then return jsonb_build_object('erro', 'repetida'); end if;

  if novo then
    if dados->>'copia' is not null then
      select * into o from pneus.colaboradores x where x.id = dados->>'copia' and x.area = ar and not x.excluido;
      if not found then return jsonb_build_object('erro', 'copia'); end if;
      u := coalesce(pneus.esc_vig_em(o.vig, ini), o.vig->0);
      n := n || jsonb_build_object('ciclo', u->'ciclo', 'calc', coalesce((u->>'calc')::boolean, false));
    end if;
    insert into pneus.colaboradores (id, area, matricula, nome, inicio, vig, base, segue, criado_por)
    values (id, ar, mat, nm, ini, jsonb_build_array(jsonb_build_object('de', ini) || n), coalesce(o.base, '{}'), o.id, quem) returning * into c;
    if o.id is not null then
      insert into pneus.escala_ajustes (lote, colaborador, data, tipo, ini, fim, justificativa, criado_por)
      select 'copia-' || id, id, x.data, x.tipo, x.ini, x.fim, 'Copiado de ' || o.nome || ': ' || x.justificativa, quem from pneus.escala_ajustes x where x.colaborador = o.id and x.anulado_em is null and x.tipo <> 'ausencia' and x.data >= ini;
    end if;
    insert into pneus.escala_auditoria (colaborador, acao, depois, motivo, por) values (id, 'cadastrado', n || jsonb_build_object('matricula', mat, 'nome', nm, 'inicio', ini, 'copia', o.nome), nullif(mot, ''), quem);
    return pneus.esc_volta(array[id]);
  end if;

  if a.excluido then return jsonb_build_object('erro', 'dados'); end if;
  nv := a.vig;
  if ini <> a.inicio then
    if jsonb_array_length(nv) > 1 and ini >= (nv->1->>'de')::date then return jsonb_build_object('erro', 'data'); end if;
    nv := jsonb_set(nv, '{0,de}', to_jsonb(ini));
  end if;
  de := greatest(de, ini); u := pneus.esc_vig_em(nv, de);
  if (u - 'de' - 'calc') is distinct from n then
    if length(mot) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
    n := n || jsonb_build_object('de', de, 'calc', ar = 'manut' and (coalesce((u->>'calc')::boolean, false) or u->'ciclo' is distinct from n->'ciclo'));
    nv := (select coalesce(jsonb_agg(v order by v->>'de'), '[]'::jsonb) from jsonb_array_elements(nv) v where (v->>'de')::date < de) || jsonb_build_array(n);
  end if;
  if nv = a.vig and nm = a.nome and mat is not distinct from a.matricula and ini = a.inicio then return pneus.esc_volta(array[id]); end if;
  update pneus.colaboradores x set matricula = mat, nome = nm, inicio = ini, vig = nv, alterado = clock_timestamp() where x.id = id;
  insert into pneus.escala_auditoria (colaborador, acao, antes, depois, motivo, por)
  values (id, case when nv <> a.vig and (u->>'ativo') is distinct from (n->>'ativo') then case when n->'ativo' = 'true'::jsonb then 'reativado' else 'inativado' end else 'cadastro alterado' end,
    u || jsonb_build_object('matricula', a.matricula, 'nome', a.nome, 'inicio', a.inicio), n || jsonb_build_object('de', de, 'matricula', mat, 'nome', nm, 'inicio', ini), nullif(mot, ''), quem);
  return pneus.esc_volta(array[id]);
end $$;

-- Quem sai fica inativo a partir da data, com tudo o que já tinha; quem entra assume a mesma escala dali em diante.
create or replace function public.substituir_colaborador(chave text, sai text, id text, matricula text, nome text, data date, motivo text, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); a pneus.colaboradores; u jsonb; mat text := trim(coalesce(matricula, '')); nm text := left(regexp_replace(trim(coalesce(nome, '')), '\s+', ' ', 'g'), 120); mot text := left(trim(coalesce(motivo, '')), 500);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if mat !~ '^[A-Za-z0-9./-]{1,20}$' then return jsonb_build_object('erro', 'matricula'); end if;
  if length(nm) < 2 then return jsonb_build_object('erro', 'nome'); end if;
  if length(mot) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  select * into a from pneus.colaboradores x where x.id = sai and not x.excluido for update;
  if not found then return jsonb_build_object('erro', 'dados'); end if;
  if exists (select from pneus.colaboradores x where x.id = id) then return case when exists (select from pneus.colaboradores x where x.id = id and x.substitui = sai) then pneus.esc_volta(array[sai, id]) else jsonb_build_object('erro', 'dados') end; end if;
  if data is null or data <= a.inicio or data > current_date + 1100 then return jsonb_build_object('erro', 'data'); end if;
  u := pneus.esc_vig_em(a.vig, data);
  if not (u->>'ativo')::boolean then return jsonb_build_object('erro', 'inativo'); end if;
  if exists (select from pneus.colaboradores x where lower(x.matricula) = lower(mat) and not x.excluido) then return jsonb_build_object('erro', 'repetida'); end if;
  insert into pneus.colaboradores (id, area, matricula, nome, inicio, vig, base, segue, substitui, criado_por)
  values (id, a.area, mat, nm, data, jsonb_build_array(u || jsonb_build_object('de', data)), a.base, a.segue, sai, quem);
  insert into pneus.escala_ajustes (lote, colaborador, data, tipo, ini, fim, justificativa, criado_por)
  select 'subst-' || id, id, x.data, x.tipo, x.ini, x.fim, 'Herdado de ' || a.nome || ': ' || x.justificativa, quem from pneus.escala_ajustes x where x.colaborador = sai and x.anulado_em is null and x.tipo <> 'ausencia' and x.data >= substituir_colaborador.data;
  update pneus.colaboradores x set alterado = clock_timestamp(),
    vig = (select coalesce(jsonb_agg(v order by v->>'de'), '[]'::jsonb) from jsonb_array_elements(x.vig) v where (v->>'de')::date < data) || jsonb_build_array(u || jsonb_build_object('de', data, 'ativo', false)) where x.id = sai;
  update pneus.colaboradores x set segue = id, alterado = clock_timestamp() where x.segue = sai;
  insert into pneus.escala_auditoria (colaborador, acao, depois, motivo, por) values
    (sai, 'substituído', jsonb_build_object('entra', nm, 'de', data), mot, quem), (id, 'cadastrado no lugar de outro', jsonb_build_object('sai', a.nome, 'de', data, 'matricula', mat, 'nome', nm), mot, quem);
  return pneus.esc_volta(array[sai, id] || array(select x.id from pneus.colaboradores x where x.segue = id));
end $$;

-- Ajustes de dias, todos ou nenhum. itens: [{"c": id, "data": "...", "tipo": "...", "motivo", "ini", "fim"}]
-- Repetir o mesmo lote não duplica.
create or replace function public.ajustar_escala(chave text, lote text, itens jsonb, justificativa text, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); mot text := left(trim(coalesce(justificativa, '')), 500); i jsonb; c pneus.colaboradores; at pneus.escala_ajustes; d date; t text; f boolean; tem boolean; ids text[];
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if length(mot) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  if jsonb_typeof(itens) is distinct from 'array' or jsonb_array_length(itens) not between 1 and 800 then return jsonb_build_object('erro', 'dados'); end if;
  ids := array(select distinct x->>'c' from jsonb_array_elements(itens) x order by 1);
  perform 1 from pneus.colaboradores x where x.id = any (ids) order by x.id for update;
  if exists (select from pneus.escala_ajustes x where x.lote = lote) then return pneus.esc_volta(ids); end if;
  if (select count(distinct (x->>'c', x->>'data')) from jsonb_array_elements(itens) x) < jsonb_array_length(itens) then return jsonb_build_object('erro', 'dia'); end if;
  begin
    for i in select x from jsonb_array_elements(itens) x loop
      select * into c from pneus.colaboradores x where x.id = i->>'c' and not x.excluido;
      if not found then raise exception 'dados' using errcode = 'P0001'; end if;
      begin d := (i->>'data')::date; exception when others then raise exception 'data' using errcode = 'P0001'; end;
      t := i->>'tipo'; f := pneus.esc_folga(c, d);
      if d is null or d > current_date + 1100 then raise exception 'data' using errcode = 'P0001'; end if;
      if f is null then raise exception 'inativo' using errcode = 'P0001'; end if;
      if coalesce(t, '') not in ('trabalho', 'folga', 'ausencia') or (t = 'ausencia' and coalesce(i->>'motivo', '') not in ('falta', 'atestado', 'ferias', 'licenca', 'suspensao', 'outro'))
        or ((i->>'ini') is null) <> ((i->>'fim') is null) or ((i->>'ini') is not null and (t <> 'trabalho' or (i->>'ini') !~ '^([01]\d|2[0-3]):[0-5]\d$' or (i->>'fim') !~ '^([01]\d|2[0-3]):[0-5]\d$' or i->>'ini' = i->>'fim')) then raise exception 'dados' using errcode = 'P0001'; end if;
      select * into at from pneus.escala_ajustes x where x.colaborador = c.id and x.data = d and x.anulado_em is null; tem := found;
      if t = 'folga' and ((tem and at.tipo = 'folga') or (not tem and f)) then raise exception 'folga' using errcode = 'P0001'; end if;
      if t = 'ausencia' and ((tem and at.tipo <> 'trabalho') or (not tem and f)) then raise exception 'ausencia' using errcode = 'P0001'; end if;
      if tem then update pneus.escala_ajustes x set anulado_em = clock_timestamp(), anulado_por = quem, anulado_motivo = 'Trocado por outro ajuste', alterado = clock_timestamp() where x.id = at.id; end if;
      insert into pneus.escala_ajustes (lote, colaborador, data, tipo, motivo, ini, fim, justificativa, criado_por) values (lote, c.id, d, t, case when t = 'ausencia' then i->>'motivo' end, i->>'ini', i->>'fim', mot, quem);
    end loop;
  exception when sqlstate 'P0001' then return jsonb_build_object('erro', sqlerrm, 'nome', c.nome, 'data', d); -- desfaz o lote inteiro
  end;
  insert into pneus.escala_auditoria (colaborador, acao, depois, motivo, por)
  select x.colaborador, 'escala ajustada', jsonb_build_object('dias', jsonb_agg(jsonb_strip_nulls(jsonb_build_object('data', x.data, 'tipo', x.tipo, 'motivo', x.motivo, 'ini', x.ini, 'fim', x.fim)) order by x.data)), mot, quem from pneus.escala_ajustes x where x.lote = lote group by x.colaborador;
  return pneus.esc_volta(ids);
end $$;

create or replace function public.anular_ajuste(chave text, id bigint, motivo text, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); mot text := left(trim(coalesce(motivo, '')), 500); a pneus.escala_ajustes; ids text[];
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if length(mot) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  select * into a from pneus.escala_ajustes x where x.id = id; if not found then return jsonb_build_object('erro', 'dados'); end if;
  -- o que foi lançado junto (troca de folga, férias, dupla com a mesma escala) é desfeito junto; copiado de outro colaborador, só o dia
  with m as (update pneus.escala_ajustes x set anulado_em = clock_timestamp(), anulado_por = quem, anulado_motivo = mot, alterado = clock_timestamp()
    where x.anulado_em is null and (x.id = id or (x.lote = a.lote and a.lote !~ '^(copia|subst)-')) returning x.colaborador, x.data),
  g as (select m.colaborador, jsonb_agg(jsonb_build_object('data', m.data) order by m.data) dias from m group by m.colaborador),
  h as (insert into pneus.escala_auditoria (colaborador, acao, depois, motivo, por) select g.colaborador, 'ajuste desfeito', jsonb_build_object('dias', g.dias), mot, quem from g returning colaborador)
  select array_agg(h.colaborador) into ids from h;
  return pneus.esc_volta(coalesce(ids, array[a.colaborador]));
end $$;

-- Exclusão de cadastro feito por engano: some das telas, mas o registro e o histórico continuam no banco.
create or replace function public.excluir_colaborador(chave text, id text, motivo text, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); mot text := left(trim(coalesce(motivo, '')), 500);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if length(mot) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  update pneus.colaboradores x set excluido = true, alterado = clock_timestamp() where x.id = id and not x.excluido;
  if found then insert into pneus.escala_auditoria (colaborador, acao, motivo, por) values (id, 'excluído', mot, quem); end if;
  return pneus.esc_volta(array[id]);
end $$;

create or replace function pneus.esc_historico(chave text, colaborador text, area text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  return jsonb_build_object('itens', coalesce((select jsonb_agg(to_jsonb(x) order by x.n desc) from (select h.*, c.nome from pneus.escala_auditoria h join pneus.colaboradores c on c.id = h.colaborador where c.area = area and (colaborador is null or h.colaborador = colaborador) order by h.n desc limit 300) x), '[]'::jsonb));
end $$;
create or replace function public.historico_escala(chave text, colaborador text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$ begin return pneus.esc_historico(chave, colaborador, 'manut'); end $$;
create or replace function public.historico_escala_op(chave text, colaborador text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$ begin return pneus.esc_historico(chave, colaborador, 'op'); end $$;

revoke all on all functions in schema pneus from public;
revoke all on function public.ler_escala(text, timestamptz), public.ler_escala_op(text, timestamptz), public.gravar_colaborador(text, text, jsonb, text), public.substituir_colaborador(text, text, text, text, text, date, text, text), public.ajustar_escala(text, text, jsonb, text, text), public.anular_ajuste(text, bigint, text, text), public.excluir_colaborador(text, text, text, text), public.historico_escala(text, text), public.historico_escala_op(text, text) from public;
do $$ begin
  if exists (select from pg_roles where rolname = 'anon') then
    revoke all on all functions in schema pneus from anon, authenticated;
    grant execute on function public.ler_escala(text, timestamptz), public.ler_escala_op(text, timestamptz), public.gravar_colaborador(text, text, jsonb, text), public.substituir_colaborador(text, text, text, text, text, date, text, text), public.ajustar_escala(text, text, jsonb, text, text), public.anular_ajuste(text, bigint, text, text), public.excluir_colaborador(text, text, text, text), public.historico_escala(text, text), public.historico_escala_op(text, text) to anon, authenticated;
  end if;
end $$;

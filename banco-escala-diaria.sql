-- Módulo Operacional: escala diária da coleta. Executar depois de banco-escala.sql e banco-estoque.sql. Pode ser executado mais de uma vez.
-- Uma escala por data e turno. As pessoas são guardadas pela matrícula. Quem está de DSR só entra com justificativa e o nome de quem autorizou.

create table if not exists pneus.escala_diaria (
  data date not null, turno text not null check (turno in ('Diurno', 'Noturno')),
  frentes jsonb not null default '[]',                    -- [{id, setor, veiculo, subst, mot: matrícula, col: [matrículas]}]
  sit jsonb not null default '{}',                        -- {falta: [matrículas], ..., outros: [{p: matrícula, m: motivo}]}
  aut jsonb not null default '{}',                        -- {matrícula: {m: DSR ou ausência, j: justificativa, a: quem autorizou, por, quando}}
  nomes jsonb not null default '{}',                      -- {matrícula: nome}, como estava no dia
  versao int not null default 1, criado_em timestamptz not null default clock_timestamp(), criado_por text not null,
  alterado timestamptz not null default clock_timestamp(), alterado_por text not null,
  primary key (data, turno)
);
create table if not exists pneus.escala_diaria_historico (
  n bigint generated always as identity primary key, data date not null, turno text not null, versao int not null,
  dados jsonb not null, por text not null, papel text not null, quando timestamptz not null default clock_timestamp()
);
create index if not exists escala_diaria_historico_dia on pneus.escala_diaria_historico (data, turno);
alter table pneus.escala_diaria enable row level security;
alter table pneus.escala_diaria_historico enable row level security;

-- quem pode ser escalado: a escala DSR operacional e os coletores e motoristas ativos do cadastro que ainda não têm grupo.
-- fora: DSR ou ausência no dia, contando os ajustes da escala DSR; nulo quando a pessoa pode trabalhar
create or replace function pneus.dia_pessoas(d date) returns table (mat text, nome text, funcao text, ativo boolean, grupo boolean, fora text)
language sql stable security definer set search_path = '' as $$
  select c.matricula, c.nome, v->>'funcao', coalesce((v->>'ativo')::boolean, false), true,
    case when a.tipo = 'ausencia' then 'ausência' when a.tipo = 'folga' then 'DSR' when a.tipo = 'trabalho' then null when pneus.esc_folga(c, d) then 'DSR' end
  from pneus.colaboradores c cross join lateral (select coalesce(pneus.esc_vig_em(c.vig, d), c.vig->0) v) w
    left join pneus.escala_ajustes a on a.colaborador = c.id and a.data = d and a.anulado_em is null
  where c.area = 'op' and not c.excluido and c.matricula is not null
  union all
  select e.matricula, e.nome, e.funcao, e.ativo, false, null from pneus.est_colaboradores e
  where e.matricula is not null and e.funcao ~* '^(coletor|motorista colet)' and not exists (select from pneus.colaboradores c where c.area = 'op' and not c.excluido and lower(c.matricula) = lower(e.matricula))
$$;

create or replace function pneus.dia_json(x pneus.escala_diaria) returns jsonb
language sql stable security definer set search_path = '' as $$ select to_jsonb(x) - 'criado_em' - 'criado_por' $$;

create or replace function public.ler_diaria(chave text, data date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
begin
  if pneus.papel_de(chave) is null then return jsonb_build_object('erro', 'chave'); end if;
  if data is null then return jsonb_build_object('erro', 'data'); end if;
  return jsonb_build_object('data', data,
    'escalas', coalesce((select jsonb_agg(pneus.dia_json(x)) from pneus.escala_diaria x where x.data = data), '[]'::jsonb),
    'anteriores', coalesce((select jsonb_object_agg(q.turno, q.d) from (select x.turno, max(x.data) d from pneus.escala_diaria x where x.data < data and x.frentes <> '[]'::jsonb group by 1) q), '{}'::jsonb),
    'pessoas', coalesce((select jsonb_agg(jsonb_build_object('mat', p.mat, 'nome', p.nome, 'funcao', p.funcao)) from pneus.dia_pessoas(data) p where not p.grupo and p.ativo), '[]'::jsonb));
end $$;

create or replace function public.gravar_diaria(chave text, data date, turno text, versao int, dados jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); a pneus.escala_diaria; r pneus.escala_diaria; f jsonb; k text; x jsonb; m text; t text;
  fr jsonb := '[]'; si jsonb := '{}'; au jsonb := '{}'; col jsonb; trab text[] := '{}'; todos text[] := '{}'; mot text; faltam jsonb := '[]'; v record; ja jsonb; ps jsonb;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if turno is null or turno not in ('Diurno', 'Noturno') or jsonb_typeof(dados) is distinct from 'object' or length(dados::text) > 200000 then return jsonb_build_object('erro', 'dados'); end if;
  if data is null or data < '2026-01-01' or data > current_date + 60 then return jsonb_build_object('erro', 'data'); end if;
  perform pg_advisory_xact_lock(740030, data - date '2000-01-01'); -- os dois turnos do dia são gravados um de cada vez, para a mesma pessoa não entrar nos dois
  select * into a from pneus.escala_diaria e where e.data = data and e.turno = turno;
  if coalesce(a.versao, 0) <> coalesce(versao, 0) then return jsonb_build_object('erro', 'versao', 'item', case when a.data is not null then pneus.dia_json(a) end); end if;
  if jsonb_typeof(coalesce(dados->'frentes', '[]')) <> 'array' or jsonb_typeof(coalesce(dados->'sit', '{}')) <> 'object' or jsonb_typeof(coalesce(dados->'aut', '{}')) <> 'object' or jsonb_array_length(coalesce(dados->'frentes', '[]')) > 60 then return jsonb_build_object('erro', 'dados'); end if;
  for f in select y from jsonb_array_elements(coalesce(dados->'frentes', '[]')) y loop
    t := left(regexp_replace(trim(coalesce(f->>'setor', '')), '\s+', ' ', 'g'), 40); if t = '' then return jsonb_build_object('erro', 'setor'); end if;
    if coalesce(f->>'id', '') !~ '^[A-Za-z0-9_-]{1,40}$' or jsonb_typeof(coalesce(f->'col', '[]')) <> 'array' or jsonb_array_length(coalesce(f->'col', '[]')) > 12 then return jsonb_build_object('erro', 'dados'); end if;
    mot := nullif(trim(coalesce(f->>'mot', '')), ''); col := coalesce(f->'col', '[]');
    if mot is not null then trab := trab || mot; end if; trab := trab || array(select jsonb_array_elements_text(col));
    fr := fr || jsonb_build_array(jsonb_build_object('id', f->>'id', 'setor', t, 'veiculo', upper(left(trim(coalesce(f->>'veiculo', '')), 20)), 'subst', upper(left(trim(coalesce(f->>'subst', '')), 20)), 'mot', mot, 'col', col));
  end loop;
  todos := trab;
  for k, x in select * from jsonb_each(coalesce(dados->'sit', '{}')) loop
    if k not in ('falta', 'atestado', 'afastado', 'programada', 'troca', 'reclusao', 'demitido', 'reserva', 'outros') or jsonb_typeof(x) <> 'array' or jsonb_array_length(x) > 300 then return jsonb_build_object('erro', 'dados'); end if;
    if k = 'outros' then
      if exists (select from jsonb_array_elements(x) y where length(trim(coalesce(y->>'m', ''))) < 3) then return jsonb_build_object('erro', 'motivo'); end if;
      x := (select coalesce(jsonb_agg(jsonb_build_object('p', y->>'p', 'm', left(trim(y->>'m'), 120))), '[]') from jsonb_array_elements(x) y); todos := todos || array(select coalesce(y->>'p', '') from jsonb_array_elements(x) y);
    else todos := todos || array(select jsonb_array_elements_text(x)); if k = 'reserva' then trab := trab || array(select jsonb_array_elements_text(x)); end if; end if;
    if x <> '[]'::jsonb then si := si || jsonb_build_object(k, x); end if;
  end loop;
  select y into m from unnest(todos) y group by y having count(*) > 1 limit 1;
  if m is not null then return jsonb_build_object('erro', 'repetida', 'pessoa', m); end if;
  ps := (select coalesce(jsonb_object_agg(q.mat, to_jsonb(q)), '{}') from pneus.dia_pessoas(data) q);
  -- só quem existe; quem já estava nesta escala continua valendo, mesmo que tenha saído da empresa depois
  select y into m from unnest(todos) y where not coalesce((ps->y->>'ativo')::boolean, false) and not coalesce(a.nomes, '{}') ? y limit 1;
  if m is not null then return jsonb_build_object('erro', 'pessoa', 'pessoa', m); end if;
  select y, e.turno into v from pneus.escala_diaria e cross join lateral (select jsonb_array_elements_text(z->'col' || case when z->>'mot' is null then '[]' else jsonb_build_array(z->>'mot') end) y from jsonb_array_elements(e.frentes) z union all select jsonb_array_elements_text(coalesce(e.sit->'reserva', '[]'))) o where e.data = data and e.turno <> turno and y = any (trab) limit 1;
  if found then return jsonb_build_object('erro', 'outro_turno', 'pessoa', v.y); end if;
  -- DSR e ausência: só com justificativa e o nome de quem autorizou
  for v in select y mat, ps->y->>'nome' nome, ps->y->>'fora' fora from unnest(trab) y where ps->y->>'fora' is not null loop
    x := dados->'aut'->v.mat; ja := a.aut->v.mat;
    if length(trim(coalesce(x->>'j', ''))) < 5 or length(trim(coalesce(x->>'a', ''))) < 3 then faltam := faltam || jsonb_build_array(jsonb_build_object('mat', v.mat, 'nome', v.nome, 'm', v.fora)); continue; end if;
    x := jsonb_build_object('m', v.fora, 'j', left(trim(x->>'j'), 500), 'a', left(trim(x->>'a'), 80));
    au := au || jsonb_build_object(v.mat, case when ja - 'por' - 'quando' = x then ja else x || jsonb_build_object('por', quem, 'quando', now()) end);
  end loop;
  if faltam <> '[]'::jsonb then return jsonb_build_object('erro', 'dsr', 'pessoas', faltam); end if;
  x := (select coalesce(jsonb_object_agg(y, coalesce(ps->y->>'nome', a.nomes->>y)), '{}') from unnest(todos) y);
  insert into pneus.escala_diaria as e (data, turno, frentes, sit, aut, nomes, criado_por, alterado_por) values (data, turno, fr, si, au, x, quem, quem)
  on conflict on constraint escala_diaria_pkey do update set frentes = excluded.frentes, sit = excluded.sit, aut = excluded.aut, nomes = excluded.nomes, versao = e.versao + 1, alterado = clock_timestamp(), alterado_por = quem returning * into r;
  insert into pneus.escala_diaria_historico (data, turno, versao, dados, por, papel) values (data, turno, r.versao, jsonb_build_object('frentes', fr, 'sit', si, 'aut', au, 'nomes', x), quem, p);
  return jsonb_build_object('item', pneus.dia_json(r));
end $$;

create or replace function public.historico_diaria(chave text, data date, turno text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
begin
  if pneus.papel_de(chave) is distinct from 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  return jsonb_build_object('itens', coalesce((select jsonb_agg(jsonb_build_object('versao', h.versao, 'dados', h.dados, 'por', h.por, 'quando', h.quando) order by h.n) from pneus.escala_diaria_historico h where h.data = data and h.turno = turno), '[]'::jsonb));
end $$;

revoke all on pneus.escala_diaria, pneus.escala_diaria_historico from public, anon, authenticated;
revoke all on function pneus.dia_pessoas(date), pneus.dia_json(pneus.escala_diaria) from public, anon, authenticated;
revoke all on function public.ler_diaria(text, date), public.gravar_diaria(text, date, text, int, jsonb, text), public.historico_diaria(text, date, text) from public;
grant execute on function public.ler_diaria(text, date), public.gravar_diaria(text, date, text, int, jsonb, text), public.historico_diaria(text, date, text) to anon, authenticated;
notify pgrst, 'reload schema';

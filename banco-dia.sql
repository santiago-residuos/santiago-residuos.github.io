-- Frequência, painel do dia e custo por tonelada. Executar depois de banco-escala-diaria.sql, banco-operacional.sql e banco-frota-gestao.sql,
-- e sempre rodar banco-acessos.sql em seguida. Pode ser executado mais de uma vez.

-- correções da frequência: cada linha é uma correção; vale a última. cod nulo volta ao que vem da escala
create table if not exists pneus.frequencia_ajustes (
  n bigint generated always as identity primary key, data date not null, mat text not null,
  cod text check (cod in ('P', 'T', 'D', 'F', 'A', 'E', 'V', 'G', 'L', 'S', 'R', 'O')),
  obs text not null, por text not null, quando timestamptz not null default clock_timestamp()
);
create index if not exists frequencia_ajustes_dia on pneus.frequencia_ajustes (data, mat, n desc);
alter table pneus.frequencia_ajustes enable row level security;

create or replace function pneus.mat_n(m text) returns text language sql immutable set search_path = '' as $$ select nullif(ltrim(lower(regexp_replace(coalesce(m, ''), '[^A-Za-z0-9]', '', 'g')), '0'), '') $$;

-- P presente, T trabalhou no DSR, D DSR, F falta, A atestado, E afastado, V férias, G folga programada, L licença, S suspensão, R auxílio reclusão, O outros,
-- X demitido, ? sem lugar na escala salva, vazio sem escala no dia, - fora do quadro
-- o: de onde veio (c correção, e escala diária, f ficha de coleta, d escala DSR); w: ficha de coleta que contradiz a situação
create or replace function pneus.freq_dias(de date, ate date) returns table (mat text, nome text, funcao text, turno text, grupo text, data date, cod text, o text, x text, w text)
language sql stable security definer set search_path = '' set jit = off as $$
  with d as materialized (select g::date dia from generate_series(de, ate, interval '1 day') g),
  esc as materialized (select e.* from pneus.escala_diaria e where e.data between de and ate),
  lug as materialized (select distinct on (l.data, l.m) l.* from (
      select e.data, pneus.mat_n(f->>'mot') m, 'setor' k, 'Setor ' || (f->>'setor') || ', motorista, turno ' || lower(e.turno) x from esc e, jsonb_array_elements(e.frentes) f where f->>'mot' is not null
      union all select e.data, pneus.mat_n(c), 'setor', 'Setor ' || (f->>'setor') || ', coletor, turno ' || lower(e.turno) from esc e, jsonb_array_elements(e.frentes) f, jsonb_array_elements_text(f->'col') c
      union all select e.data, pneus.mat_n(case when s.key = 'outros' then y->>'p' else y #>> '{}' end), s.key, case when s.key = 'outros' then y->>'m' when s.key = 'reserva' then 'Reserva, turno ' || lower(e.turno) end from esc e, jsonb_each(e.sit) s, jsonb_array_elements(s.value) y) l
    order by l.data, l.m, case when l.k in ('setor', 'reserva') then 0 when l.k = 'troca' then 1 else 2 end),
  fi as materialized (select z.data, z.m, min('Ficha do ' || z.frota || coalesce(', setor ' || z.setor, '')) x from (
      select f.data, f.frota, f.setor, pneus.mat_n(u) m from pneus.fichas f, unnest(array[f.motorista, f.substituto] || f.coletores) u where f.situacao <> 'excluida' and f.data between de and ate) z where z.m is not null group by 1, 2),
  aj as materialized (select distinct on (a.data, a.mat) a.data, a.mat, a.cod, a.obs from pneus.frequencia_ajustes a where a.data between de and ate order by a.data, a.mat, a.n desc),
  pe as materialized (
    select c.matricula mat, c.nome, c.id, c, c.vig from pneus.colaboradores c where c.area = 'op' and not c.excluido and c.matricula is not null
    union all select e.matricula, e.nome, null, null, jsonb_build_array(jsonb_build_object('funcao', e.funcao, 'ativo', e.ativo, 'turno', '', 'equipe', '')) from pneus.est_colaboradores e
      where e.matricula is not null and e.funcao ~* '^(coletor|motorista colet)' and not exists (select from pneus.colaboradores c where c.area = 'op' and not c.excluido and lower(c.matricula) = lower(e.matricula))),
  b as (select p.mat, p.nome, p.id, d.dia, coalesce((select y from jsonb_array_elements(p.vig) y where p.id is not null and (y->>'de')::date <= d.dia order by y->>'de' desc limit 1), case when p.id is null then p.vig->0 end) v, p.vig->0 v0,
      s.tipo, s.motivo, s.id is not null tem, l.k, l.x lx, f.x fx, a.cod acod, a.obs,
      case when p.id is not null and s.id is null then pneus.esc_folga(p.c, d.dia) end folga
    from pe p cross join d left join pneus.escala_ajustes s on s.colaborador = p.id and s.data = d.dia and s.anulado_em is null
      left join lug l on l.data = d.dia and l.m = pneus.mat_n(p.mat) left join fi f on f.data = d.dia and f.m = pneus.mat_n(p.mat) left join aj a on a.data = d.dia and a.mat = p.mat),
  r as (select b.*, coalesce(b.tipo = 'folga' or b.folga, false) dsr,
      case when b.acod is not null then 'c' when b.k is not null then 'e' when b.tipo = 'ausencia' then 'd' when b.fx is not null then 'f' when b.tipo = 'folga' or b.folga then 'd' end org from b)
  select r.mat, r.nome, coalesce(r.v, r.v0)->>'funcao', coalesce(coalesce(r.v, r.v0)->>'turno', ''), coalesce(coalesce(r.v, r.v0)->>'equipe', ''), r.dia, q.cod, r.org,
    case r.org when 'c' then r.obs when 'e' then r.lx when 'f' then r.fx end,
    case when r.fx is not null and q.cod in ('D', 'F', 'A', 'E', 'V', 'G', 'L', 'S', 'R', 'X') then r.fx end
  from r cross join lateral (select case r.org when 'c' then r.acod
    when 'e' then case r.k when 'falta' then 'F' when 'atestado' then 'A' when 'afastado' then 'E' when 'programada' then 'G' when 'reclusao' then 'R' when 'demitido' then 'X' when 'outros' then 'O' else case when r.dsr then 'T' else 'P' end end
    when 'f' then case when r.dsr then 'T' else 'P' end
    when 'd' then case when r.tipo = 'ausencia' then case r.motivo when 'falta' then 'F' when 'atestado' then 'A' when 'ferias' then 'V' when 'licenca' then 'L' when 'suspensao' then 'S' else 'O' end else 'D' end
    else case when r.v is null or not coalesce((r.v->>'ativo')::boolean, false) then '-' when exists (select from esc where esc.data = r.dia and esc.turno = r.v->>'turno') then '?' else '' end end cod) q
$$;

create or replace function public.ler_frequencia(chave text, de date, ate date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
begin
  if pneus.papel_de(chave) is null then return jsonb_build_object('erro', 'chave'); end if;
  if de is null or ate is null or ate - de not between 0 and 40 or de < '2026-01-01' then return jsonb_build_object('erro', 'periodo'); end if;
  return jsonb_build_object('de', de, 'ate', ate,
    'escalas', coalesce((select jsonb_agg(jsonb_build_array(e.data, e.turno) order by e.data, e.turno) from pneus.escala_diaria e where e.data between de and ate), '[]'::jsonb),
    'pessoas', coalesce((select jsonb_agg(z.j order by z.nome) from (select q.nome, jsonb_build_object('m', q.mat, 'n', q.nome, 'f', (array_agg(q.funcao order by q.data desc))[1], 't', (array_agg(q.turno order by q.data desc))[1], 'g', (array_agg(q.grupo order by q.data desc))[1],
        'c', jsonb_agg(q.cod order by q.data), 'x', coalesce(jsonb_object_agg(q.data, jsonb_strip_nulls(jsonb_build_object('o', q.o, 'x', q.x, 'w', q.w))) filter (where q.x is not null or q.w is not null), '{}'::jsonb)) j
      from pneus.freq_dias(de, ate) q group by q.mat, q.nome having bool_or(q.cod <> '-')) z), '[]'::jsonb));
end $$;

create or replace function public.corrigir_frequencia(chave text, data date, mat text, cod text, obs text, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare quem text := left(trim(coalesce(usuario, '')), 80); m text; r record;
begin
  if pneus.papel_de(chave) is null then return jsonb_build_object('erro', 'chave'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if data is null or data < '2026-01-01' or data > (now() at time zone 'America/Sao_Paulo')::date then return jsonb_build_object('erro', 'data'); end if;
  if length(trim(coalesce(obs, ''))) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  if nullif(cod, '') is not null and cod not in ('P', 'T', 'D', 'F', 'A', 'E', 'V', 'G', 'L', 'S', 'R', 'O') then return jsonb_build_object('erro', 'dados'); end if;
  select p.mat into m from pneus.dia_pessoas(data) p where p.mat = mat limit 1;
  if m is null then return jsonb_build_object('erro', 'pessoa'); end if;
  insert into pneus.frequencia_ajustes (data, mat, cod, obs, por) values (data, m, nullif(cod, ''), left(trim(obs), 300), quem);
  select q.cod, jsonb_strip_nulls(jsonb_build_object('o', q.o, 'x', q.x, 'w', q.w)) d into r from pneus.freq_dias(data, data) q where q.mat = m;
  return jsonb_build_object('cod', r.cod, 'x', r.d);
end $$;

create or replace function public.historico_frequencia(chave text, data date, mat text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
begin
  if pneus.papel_de(chave) is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object('itens', coalesce((select jsonb_agg(jsonb_build_object('cod', a.cod, 'obs', a.obs, 'por', a.por, 'quando', a.quando) order by a.n desc) from pneus.frequencia_ajustes a where a.data = data and a.mat = mat), '[]'::jsonb));
end $$;

-- o dia em uma tela: a escala dos dois turnos, as fichas lançadas e os caminhões parados. As fichas só vão para quem vê o Controle Operacional, e a escala completa só para quem vê a Escala diária
create or replace function public.ler_dia(chave text, data date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare u pneus.usuarios := pneus.sessao(chave); op boolean; di boolean;
begin
  if pneus.papel_de(chave) is null then return jsonb_build_object('erro', 'chave'); end if;
  if data is null then return jsonb_build_object('erro', 'data'); end if;
  op := pneus.pode(u, 'operacional', 'ver'); di := pneus.pode(u, 'diaria', 'ver');
  return jsonb_build_object('data', data,
    'escalas', coalesce((select jsonb_agg(jsonb_build_object('turno', e.turno, 'frentes', e.frentes, 'nomes', e.nomes, 'por', e.alterado_por, 'alterado', e.alterado, 'sit', case when di then e.sit end) order by e.turno) from pneus.escala_diaria e where e.data = data), '[]'::jsonb),
    'fichas', case when op then coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'situacao', f.situacao, 'servico', f.servico, 'turno', f.turno, 'setor', f.setor, 'frota', f.frota, 'motorista', f.motorista, 'saida', to_char(f.saida, 'HH24:MI'), 'chegada', to_char(f.chegada, 'HH24:MI'),
        'km', case when f.km_fim - f.km_ini between 0 and 500 then f.km_fim - f.km_ini end, 'viagens', jsonb_array_length(f.viagens), 'kg', (select coalesce(sum((v->>'p')::numeric), 0) from jsonb_array_elements(f.viagens) v)) order by f.saida nulls last) from pneus.fichas f where f.data = data and f.situacao <> 'excluida'), '[]'::jsonb) end,
    'media', case when op then (select round(avg(z.kg)) from (select f.data, sum((select coalesce(sum((v->>'p')::numeric), 0) from jsonb_array_elements(f.viagens) v)) kg from pneus.fichas f where f.situacao <> 'excluida' and f.data in (data - 7, data - 14, data - 21, data - 28) group by 1) z where z.kg > 0) end,
    'parados', coalesce((select jsonb_agg(jsonb_build_object('frota', v.prefixo, 'status', v.status, 'motivo', v.parado_motivo) order by v.prefixo) from frota.veiculos v where v.ativo and v.status not in ('Operando', 'Desmobilizado')), '[]'::jsonb),
    'pessoas', case when di then (select jsonb_build_object('ativos', count(*) filter (where p.ativo and p.grupo), 'dsr', count(*) filter (where p.ativo and p.fora = 'DSR'), 'aus', count(*) filter (where p.ativo and p.fora = 'ausência')) from pneus.dia_pessoas(data) p) end,
    'venc', case when pneus.pode(u, 'vencimentos', 'ver') then pneus.venc_dia(data) end);
end $$;

-- Custo por tonelada: peso das fichas e custos já lançados (abastecimento, OS, pneus e materiais do estoque), por caminhão.
-- Abastecimento sem preço usa o da última compra do Estoque até a data. Não entram salários, seguro, aluguel nem depreciação.
create or replace function pneus.preco_comb(produto text, dia date) returns numeric language sql stable security definer set search_path = '' as $$
  select m.custo from pneus.est_movimentos m join pneus.est_produtos p on p.id = m.produto
  where m.tipo = 'entrada' and p.nome ~* preco_comb.produto and upper(p.unidade) in ('L', 'LT', 'LITRO', 'LITROS') and m.custo > 0 and not exists (select from pneus.est_movimentos x where x.estorna = m.id)
  order by (m.data <= preco_comb.dia) desc, case when m.data <= preco_comb.dia then m.data end desc, m.data, m.n desc limit 1 $$;

create or replace function public.custo_tonelada(chave text, de date, ate date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare r jsonb;
begin
  if pneus.papel_de(chave) is distinct from 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if de is null or ate is null or ate - de not between 0 and 190 then return jsonb_build_object('erro', 'periodo'); end if;
  with v as materialized (select d.id, coalesce(nullif(trim(d.dados->>'frota'), ''), d.dados->>'placa') frota, nullif(d.dados->>'cc', '') cc from pneus.docs d where d.colecao = 'veiculos' and d.dados is not null),
  f as (select coalesce(v.id, 'x-' || f.frota) k, max(f.frota) frota, coalesce(v.cc, case f.servico when 'dom' then 'cc2' when 'dif' then 'cc1' when 'rsi' then 'cc3' when 'rst' then 'cc3' when 'sel' then 'cc5' end) cc, count(*) fichas, sum(jsonb_array_length(f.viagens)) viagens,
      sum((select coalesce(sum((y->>'p')::numeric), 0) from jsonb_array_elements(f.viagens) y)) kg, coalesce(sum(f.km_fim - f.km_ini) filter (where f.km_fim - f.km_ini between 0 and 500), 0) km
    from pneus.fichas f left join v on v.id = f.vid where f.situacao <> 'excluida' and f.data between de and ate group by 1, 3),
  p as materialized (select g.data, pneus.preco_comb('diesel', g.data) d, pneus.preco_comb('arla', g.data) a from (select distinct x.data from frota.abastecimentos x where x.anulado_em is null and x.data between de and ate) g),
  ab as materialized (select x.id_veiculo k, x.data, x.litros_diesel l, x.preco_diesel = 0 and x.litros_diesel > 0 est, round(x.litros_diesel * coalesce(nullif(x.preco_diesel, 0), p.d, 0) + x.litros_arla * coalesce(nullif(x.preco_arla, 0), p.a, 0) + x.valor_aditivo, 2) val from frota.abastecimentos x join p using (data) where x.anulado_em is null),
  c as (
    select ab.k, v.cc, 'comb' g, ab.val from ab left join v on v.id = ab.k
    union all select x.id_veiculo, coalesce(v.cc, x.id_centro), case x.grupo when 'Peças' then 'pecas' when 'Mão de obra' then 'mo' when 'Terceiros' then 'terc' else 'pneus' end, x.valor from frota.vw_custos x left join v on v.id = x.id_veiculo where x.grupo <> 'Combustível' and x.data between de and ate
    union all select m.veiculo, coalesce(v.cc, m.centro), 'mat', m.total from pneus.est_movimentos m join pneus.est_produtos q on q.id = m.produto left join v on v.id = m.veiculo
      where m.tipo = 'saida' and m.data between de and ate and (m.veiculo is not null or m.centro is not null) and not (q.nome ~* 'diesel|arla' and upper(q.unidade) in ('L', 'LT', 'LITRO', 'LITROS'))
        and not exists (select from pneus.est_movimentos z where z.estorna = m.id) and not exists (select from frota.os_itens_pecas i where i.id_movimento = m.id)),
  cs as (select coalesce(c.k, 'c-' || coalesce(c.cc, '')) k, c.cc, jsonb_object_agg(c.g, c.val) c, sum(c.val) tot from (select c.k, c.cc, c.g, sum(c.val) val from c group by 1, 2, 3) c group by 1, 2),
  li as (select ab.k, sum(ab.l) l from ab group by 1)
  select jsonb_build_object('linhas', coalesce((select jsonb_agg(jsonb_build_object('k', coalesce(f.k, cs.k), 'frota', coalesce(v.frota, f.frota), 'cc', coalesce(f.cc, cs.cc), 'fichas', coalesce(f.fichas, 0), 'viagens', coalesce(f.viagens, 0), 'kg', coalesce(f.kg, 0), 'km', coalesce(f.km, 0), 'litros', coalesce(li.l, 0), 'c', coalesce(cs.c, '{}'), 'total', coalesce(cs.tot, 0)))
      from f full join cs on cs.k = f.k and cs.cc is not distinct from f.cc left join v on v.id = coalesce(f.k, cs.k) left join li on li.k = coalesce(f.k, cs.k)), '[]'),
    'comb', (select jsonb_build_object('de', min(ab.data), 'ate', max(ab.data), 'n', count(*), 'sem_preco', count(*) filter (where ab.est)) from ab),
    'comb_geral', (select jsonb_build_object('de', min(x.data), 'ate', max(x.data)) from frota.abastecimentos x where x.anulado_em is null),
    'preco', (select to_jsonb(p.d) from p order by p.data desc limit 1)) into r;
  return r;
end $$;

revoke all on pneus.frequencia_ajustes from public, anon, authenticated;
revoke all on all functions in schema pneus from public, anon, authenticated;
revoke all on function public.ler_frequencia(text, date, date), public.corrigir_frequencia(text, date, text, text, text, text), public.historico_frequencia(text, date, text), public.ler_dia(text, date), public.custo_tonelada(text, date, date) from public;
grant execute on function public.ler_frequencia(text, date, date), public.corrigir_frequencia(text, date, text, text, text, text), public.historico_frequencia(text, date, text), public.ler_dia(text, date), public.custo_tonelada(text, date, date) to anon, authenticated;

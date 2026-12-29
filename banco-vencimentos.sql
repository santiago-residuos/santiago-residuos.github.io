-- Vencimentos: CNH, cronotacógrafo, CA de EPI, calibração, documentos e revisão preventiva em uma lista só.
-- Executar depois de banco-dia.sql, e sempre rodar banco-acessos.sql em seguida. Pode ser executado mais de uma vez.

-- validade da CNH (alvo: pessoa do cadastro) e do CA (alvo: número do CA). Cada linha é um lançamento; vale o último. O número da CNH não é guardado
create table if not exists pneus.vencimentos (
  n bigint generated always as identity primary key, tipo text not null check (tipo in ('cnh', 'ca')), alvo text not null, validade date, categoria text check (categoria ~ '^[A-E]{1,2}$'),
  por text not null, quando timestamptz not null default clock_timestamp()
);
create index if not exists vencimentos_alvo on pneus.vencimentos (tipo, alvo, n desc);
alter table pneus.vencimentos enable row level security;

-- sit: vencido, perto (dentro do aviso), ok, sem (sem data lançada). aviso: 60 dias para CNH, cronotacógrafo e CA, 30 para o resto; a preventiva usa o aviso da Manutenção
create or replace function pneus.venc_lista() returns table (g text, id text, nome text, sub text, validade date, dias int, sit text, cat text, extra jsonb)
language sql stable security definer set search_path = '' set jit = off as $$
  with u as materialized (select distinct on (v.tipo, v.alvo) v.* from pneus.vencimentos v order by v.tipo, v.alvo, v.n desc),
  ve as materialized (select v.id_veiculo, v.prefixo, v.placa from frota.veiculos v where v.ativo and v.status <> 'Desmobilizado'),
  ev as materialized (select distinct on (e.equipamento, e.evento) e.equipamento, e.evento, e.dados from pneus.equip_eventos e where e.anulado_em is null and e.dados ? 'resultado' order by e.equipamento, e.evento, e.data desc, e.criado_em desc),
  eq as materialized (select q.id, q.tipo, q.codigo, q.veiculo, c.k, e.dados->>'resultado' res, pneus.est_data(e.dados->>'validade') val from pneus.equipamentos q
    cross join lateral unnest(case q.tipo when 'compressor' then array['exame_externo', 'exame_interno', 'valvula', 'manometro'] when 'cronotacografo' then array['verificacao'] else array['calibracao'] end) c(k)
    left join ev e on e.equipamento = q.id and e.evento = c.k where q.situacao = 'ativo'),
  dv as materialized (select distinct on (d.id_veiculo, d.tipo) d.* from frota.veiculo_documentos d where d.ativo order by d.id_veiculo, d.tipo, d.vencimento desc nulls last),
  l as (
    select 'cnh' g, p.id, p.nome, concat_ws(', ', p.matricula, p.funcao) sub, u.validade, 60 av, u.categoria cat, null::jsonb extra, false ruim from pneus.est_colaboradores p left join u on u.tipo = 'cnh' and u.alvo = p.id
      where p.ativo and (p.funcao ~* 'motorista' or u.validade is not null or exists (select from pneus.colaboradores c where c.area = 'op' and not c.excluido and pneus.est_mat(c.matricula) = pneus.est_mat(p.matricula) and pneus.esc_vig_em(c.vig, pneus.est_hoje())->>'funcao' ~* 'motorista'))
    union all select 'crono', v.id_veiculo, coalesce(nullif(v.prefixo, ''), v.placa), nullif(v.placa, ''), coalesce(q.val, d.vencimento), 60, null, jsonb_strip_nulls(jsonb_build_object('eq', q.id, 'res', q.res)), coalesce(q.res = 'reprovado', false)
      from ve v left join lateral (select x.* from eq x where x.tipo = 'cronotacografo' and x.veiculo = v.id_veiculo limit 1) q on true left join dv d on d.id_veiculo = v.id_veiculo and d.tipo = 'Tacógrafo'
    union all select 'ca', c.ca, 'CA ' || c.ca, c.itens, u.validade, 60, null, jsonb_build_object('saldo', c.saldo), false
      from (select trim(p.ca) ca, string_agg(p.nome, ' | ' order by p.nome) itens, sum(p.saldo) saldo from pneus.est_produtos p where p.ativo and nullif(trim(p.ca), '') is not null group by 1) c left join u on u.tipo = 'ca' and u.alvo = c.ca
    union all select 'calib', q.id || ':' || q.k, q.codigo, q.k, q.val, 30, null, jsonb_strip_nulls(jsonb_build_object('eq', q.id, 'res', q.res)), coalesce(q.res = 'reprovado', false) from eq q where q.tipo <> 'cronotacografo'
    union all select 'doc', d.id_documento, coalesce(nullif(v.prefixo, ''), v.placa), d.tipo, d.vencimento, 30, null, null, false from dv d join ve v on v.id_veiculo = d.id_veiculo where d.tipo <> 'Tacógrafo')
  select l.g, l.id, l.nome, l.sub, l.validade, l.validade - pneus.est_hoje(), case when l.ruim or l.validade < pneus.est_hoje() then 'vencido' when l.validade is null then 'sem' when l.validade - pneus.est_hoje() <= l.av then 'perto' else 'ok' end, l.cat, l.extra from l
  union all select 'prev', p.id_plano || ':' || p.id_veiculo, p.prefixo, p.nome, p.vence_em, p.falta_dias, case p.situacao when 'Vencida' then 'vencido' when 'Próxima' then 'perto' when 'Sem dados' then 'sem' else 'ok' end, null,
    jsonb_strip_nulls(jsonb_build_object('km', round(p.falta_km), 'h', round(p.falta_h), 'v', p.id_veiculo)) from frota.vw_preventivas p
$$;

create or replace function public.ler_vencimentos(chave text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
begin
  if pneus.papel_de(chave) is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object('hoje', pneus.est_hoje(), 'itens', coalesce((select jsonb_agg(jsonb_strip_nulls(to_jsonb(l)) order by l.nome, l.sub) from pneus.venc_lista() l), '[]'),
    'sem_ca', coalesce((select jsonb_agg(p.nome order by p.nome) from pneus.est_produtos p where p.ativo and p.categoria ~* 'epi' and nullif(trim(p.ca), '') is null), '[]'));
end $$;

-- itens: [{tipo, alvo, validade, categoria}]; validade vazia tira a data. Grava tudo ou nada
create or replace function public.gravar_vencimentos(chave text, itens jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare quem text := left(trim(coalesce(usuario, '')), 80); x jsonb; d date; c text; k int := 0;
begin
  if pneus.papel_de(chave) is null then return jsonb_build_object('erro', 'chave'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if jsonb_typeof(itens) is distinct from 'array' or jsonb_array_length(itens) not between 1 and 500 then return jsonb_build_object('erro', 'dados'); end if;
  for x in select * from jsonb_array_elements(itens) loop
    d := pneus.est_data(x->>'validade'); c := nullif(upper(trim(coalesce(x->>'categoria', ''))), '');
    if (nullif(x->>'validade', '') is not null and d is null) or d < '2015-01-01' or d > pneus.est_hoje() + 4000 then return jsonb_build_object('erro', 'validade', 'alvo', x->>'alvo'); end if;
    if c is not null and (x->>'tipo' <> 'cnh' or c not in ('A', 'B', 'C', 'D', 'E', 'AB', 'AC', 'AD', 'AE')) then return jsonb_build_object('erro', 'dados', 'alvo', x->>'alvo'); end if;
    if not coalesce(case x->>'tipo' when 'cnh' then exists (select from pneus.est_colaboradores p where p.id = x->>'alvo') when 'ca' then exists (select from pneus.est_produtos p where trim(p.ca) = x->>'alvo') end, false) then return jsonb_build_object('erro', 'dados', 'alvo', x->>'alvo'); end if;
  end loop;
  for x in select * from jsonb_array_elements(itens) loop
    insert into pneus.vencimentos (tipo, alvo, validade, categoria, por) values (x->>'tipo', x->>'alvo', pneus.est_data(x->>'validade'), nullif(upper(trim(coalesce(x->>'categoria', ''))), ''), quem); k := k + 1;
  end loop;
  return jsonb_build_object('ok', true, 'n', k);
end $$;

-- o que o Painel do dia avisa: motorista com CNH vencida na data, e caminhão com cronotacógrafo ou revisão vencida
create or replace function pneus.venc_dia(dia date) returns jsonb language sql stable security definer set search_path = '' as $$
  with l as materialized (select * from pneus.venc_lista())
  select jsonb_build_object('cnh', coalesce((select jsonb_object_agg(p.matricula, l.validade) from l join pneus.est_colaboradores p on p.id = l.id where l.g = 'cnh' and l.validade < venc_dia.dia and p.matricula is not null), '{}'),
    'crono', coalesce((select jsonb_agg(l.nome) from l where l.g = 'crono' and (l.validade < venc_dia.dia or l.extra->>'res' = 'reprovado')), '[]'),
    'prev', coalesce((select jsonb_object_agg(z.nome, z.p) from (select l.nome, jsonb_agg(l.sub order by l.sub) p from l where l.g = 'prev' and l.sit = 'vencido' and l.nome is not null group by 1) z), '{}'),
    'vencidos', (select count(*) from l where l.sit = 'vencido'), 'perto', (select count(*) from l where l.sit = 'perto')) $$;

revoke all on pneus.vencimentos from public, anon, authenticated;
revoke all on all functions in schema pneus from public, anon, authenticated;
revoke all on function public.ler_vencimentos(text), public.gravar_vencimentos(text, jsonb, text) from public;
grant execute on function public.ler_vencimentos(text), public.gravar_vencimentos(text, jsonb, text) to anon, authenticated;

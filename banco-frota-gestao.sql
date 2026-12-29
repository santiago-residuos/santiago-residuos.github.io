-- Manutenção diesel e pneus, gestão: abastecimento, lotes de recapagem, indicadores, custos e importação.
-- Executar depois de banco-frota-telas.sql. Pode ser executado mais de uma vez. As fórmulas são as aprovadas na Fase 1.

insert into frota.parametros values ('tanque', '{}') on conflict do nothing; -- {diesel, arla: produto do estoque, local, setor}: com isso o abastecimento interno dá baixa sozinho

-- ===== Preventiva feita: guarda se foi dentro do prazo, porque a última execução é sobrescrita =====
create table if not exists frota.preventiva_execucoes (
  id_os text primary key references frota.os, id_plano text not null references frota.planos_preventiva, id_veiculo text not null references frota.veiculos,
  vencia_em date, feita_em date not null            -- vencia_em vazio: foi feita antes de vencer
);
create index if not exists preventiva_execucoes_feita on frota.preventiva_execucoes (feita_em);
create index if not exists preventiva_execucoes_plano on frota.preventiva_execucoes (id_plano, id_veiculo);
alter table frota.preventiva_execucoes enable row level security;
create or replace trigger z_audita after insert or update or delete on frota.preventiva_execucoes for each row execute function frota.tg_audita('id_os');
create or replace trigger a_exclui before delete on frota.preventiva_execucoes for each row execute function frota.tg_exclui();

-- dia em que o plano venceu: o primeiro entre a data, o km e as horas; vazio se nada venceu até o momento pedido
create or replace function frota.venceu_em(p text, v text, d date, km numeric, h numeric, ate timestamptz) returns date language sql stable security definer set search_path = '' as $$
  select least(case when d + x.intervalo_dias < frota.dia(ate) then d + x.intervalo_dias end,
    (select frota.dia(min(l.data_hora)) from frota.contadores_leitura l where l.id_veiculo = v and l.anulada_em is null and frota.dia(l.data_hora) >= d and l.data_hora <= ate and l.km_total >= km + x.intervalo_km),
    (select frota.dia(min(l.data_hora)) from frota.contadores_leitura l where l.id_veiculo = v and l.anulada_em is null and frota.dia(l.data_hora) >= d and l.data_hora <= ate and l.h_total >= frota.vence_h(x, h)))
  from frota.planos_preventiva x where x.id_plano = p $$;
create or replace function frota.tg_execucao() returns trigger language plpgsql security definer set search_path = '' as $$
declare b frota.plano_veiculo;
begin
  if new.status <> 'Encerrada' or old.status = 'Encerrada' or new.id_plano is null or new.id_veiculo is null then return null; end if;
  select * into b from frota.plano_veiculo x where x.id_plano = new.id_plano and x.id_veiculo = new.id_veiculo;
  if found and frota.dia(new.concluida_em) >= b.ultima_data then -- sem execução anterior não há prazo para comparar
    insert into frota.preventiva_execucoes values (new.id_os, new.id_plano, new.id_veiculo, frota.venceu_em(new.id_plano, new.id_veiculo, b.ultima_data, b.ultimo_km, b.ultima_h, new.concluida_em), frota.dia(new.concluida_em)) on conflict do nothing; end if;
  return null;
end $$;
create or replace trigger a_execucao after update of status on frota.os for each row execute function frota.tg_execucao(); -- roda antes do gatilho "depois", que troca a última execução

-- o valor da compra corrigido depois acompanha a primeira vida
create or replace function frota.tg_pneu_valor() returns trigger language plpgsql security definer set search_path = '' as $$
begin update frota.pneu_vidas z set custo = new.valor_compra where z.id_pneu = new.id_pneu and z.custo = old.valor_compra and z.vida = (select min(y.vida) from frota.pneu_vidas y where y.id_pneu = new.id_pneu); return null; end $$;
create or replace trigger valor_compra after update of valor_compra on frota.pneus for each row when (new.valor_compra <> old.valor_compra) execute function frota.tg_pneu_valor();

-- ===== Custos: uma linha por lançamento, cada um em um só grupo. Base do painel e do rateio para Financeiro e Compras =====
-- Pneu e recapagem entram quando o pneu é montado pela primeira vez naquela vida, no veículo que o recebeu; a carga inicial (Implantação) não entra.
create or replace view frota.vw_custos with (security_invoker = true) as
  select 'peca-' || i.id_item as id, 'Peças' as grupo, m.data, i.custo_total::numeric(14,2) as valor, o.id_veiculo, o.id_centro, o.id_os, null::text as id_fornecedor, null::text as nf, p.nome as descricao
    from frota.os_itens_pecas i join frota.os o using (id_os) join pneus.est_movimentos m on m.id = i.id_movimento join pneus.est_produtos p on p.id = i.id_produto where i.status = 'Baixada'
  union all select 'mo-' || i.id_apontamento, 'Mão de obra', frota.dia(i.inicio), i.custo, o.id_veiculo, coalesce(o.id_centro, (select v.id_centro from frota.veiculos v where v.id_veiculo = o.id_veiculo)), o.id_os, null, null, u.nome from frota.os_mao_obra i join frota.os o using (id_os) join frota.usuarios_perfis u on u.id_usuario = i.id_tecnico where i.fim is not null
  union all select 'ter-' || i.id_servico, case when o.tipo = 'Pneus / Borracharia / Alinhamento' then 'Pneus e recapagens' else 'Terceiros' end, i.data, i.valor, o.id_veiculo, coalesce(o.id_centro, (select v.id_centro from frota.veiculos v where v.id_veiculo = o.id_veiculo)), o.id_os, i.id_fornecedor, i.nf, i.descricao from frota.os_servicos_terceiros i join frota.os o using (id_os)
  union all select 'con-' || i.id_conserto, 'Pneus e recapagens', i.data, i.custo, o.id_veiculo, coalesce(o.id_centro, (select v.id_centro from frota.veiculos v where v.id_veiculo = o.id_veiculo)), o.id_os, i.id_fornecedor, i.nf, i.tipo || ' no pneu ' || p.numero_fogo from frota.pneu_consertos i join frota.os o using (id_os) join frota.pneus p using (id_pneu)
  union all select 'vida-' || z.id_pneu || '-' || z.vida, 'Pneus e recapagens', frota.dia(m.data_entrada), z.custo, m.id_veiculo, v.id_centro, m.id_os, z.id_fornecedor, z.nf, case when z.vida = 1 then 'Pneu ' else z.vida || 'ª vida do pneu ' end || p.numero_fogo
    from frota.pneu_vidas z join frota.pneus p using (id_pneu) join lateral (select x.* from frota.pneu_movimentacoes x where x.id_pneu = z.id_pneu and x.vida = z.vida order by x.data_entrada limit 1) m on m.tipo <> 'Implantação' join frota.veiculos v on v.id_veiculo = m.id_veiculo where z.custo > 0
  union all select 'abast-' || a.id_abastecimento, 'Combustível', a.data, a.valor_total, a.id_veiculo, coalesce(a.id_centro, v.id_centro), a.id_os, a.id_fornecedor, a.documento, 'Abastecimento ' || lower(a.tipo) from frota.abastecimentos a join frota.veiculos v using (id_veiculo) where a.anulado_em is null;

-- Notas fiscais lançadas no módulo, para conferir com o Financeiro. Uma linha por fornecedor e nota
create or replace view frota.vw_notas with (security_invoker = true) as
  select x.id_fornecedor, f.empresa as fornecedor, f.cnpj, x.nf, min(x.data) as data, sum(x.valor)::numeric(14,2) as valor, count(*) as lancamentos, string_agg(distinct x.origem, ', ') as origem from (
    select i.id_fornecedor, trim(i.nf) as nf, i.data, i.valor, 'Serviço de terceiros' as origem from frota.os_servicos_terceiros i
    union all select i.id_fornecedor, trim(i.nf), i.data, i.custo, 'Conserto de pneu' from frota.pneu_consertos i
    union all select p.id_fornecedor, trim(p.nf), p.data_compra, p.valor_compra, 'Compra de pneu' from frota.pneus p
    union all select l.id_fornecedor, trim(l.nf), i.data_retorno, i.custo, 'Recapagem' from frota.pneu_recapagens_itens i join frota.pneu_recapagens_lotes l using (id_lote) where i.resultado = 'Aprovada'
    union all select a.id_fornecedor, trim(a.documento), a.data, a.valor_total, 'Abastecimento' from frota.abastecimentos a where a.tipo = 'Externo' and a.anulado_em is null) x
  join pneus.est_fornecedores f on f.id = x.id_fornecedor where x.nf is not null and x.nf <> '' and x.data is not null group by x.id_fornecedor, f.empresa, f.cnpj, x.nf;

-- Lavagens e lubrificação: contrato de leitura para somar ao veículo sem misturar com a OS
create or replace view frota.vw_lavagens with (security_invoker = true) as
  select l.id as id_lavagem, l.veiculo as id_veiculo, l.data, l.km, l.horimetro from pneus.lavagens l where l.situacao = 'concluida';

-- ===== Indicadores por veículo =====
create or replace function frota.horas(r tstzmultirange) returns numeric language sql immutable set search_path = '' as $$ select coalesce(sum(extract(epoch from upper(x) - lower(x))) / 3600, 0)::numeric from unnest(r) x $$;
-- antes desta data não havia controle; contar 100% de disponibilidade ali seria inventar
create or replace function frota.inicio_dados() returns timestamptz language sql stable security definer set search_path = '' as $$
  select coalesce((select (valor #>> '{}')::timestamptz from frota.parametros where nome = 'em_uso_desde'), (select min(data_hora) from frota.contadores_leitura where origem not in ('implantacao', 'lavagem') and anulada_em is null)) $$;
-- uma linha por veículo com somas; a tela junta as linhas conforme o filtro e divide no fim
create or replace function frota.ind_veiculo(ini date, fim date, completo boolean default true) returns setof jsonb language sql stable security definer set search_path = '' as $$
  with j as materialized (select greatest(ini::timestamp at time zone 'America/Sao_Paulo', frota.inicio_dados()) t0, least((fim + 1)::timestamp at time zone 'America/Sao_Paulo', clock_timestamp()) t1),
  saiu as (select a.id_registro id, max(a.data_hora) em from frota.audit_log a where a.entidade = 'veiculos' and (a.valor_novo->>'status' = 'Desmobilizado' or a.valor_novo->>'ativo' = 'false') group by 1),
  v as (select x.id_veiculo, greatest(j.t0, coalesce(x.em_frota_desde::timestamp at time zone 'America/Sao_Paulo', x.criado_em)) a, case when x.ativo and x.status <> 'Desmobilizado' then j.t1 else least(j.t1, coalesce(s.em, j.t0)) end b from frota.veiculos x cross join j left join saiu s on s.id = x.id_veiculo),
  w as (select id_veiculo, a, b, case when b > a then tstzmultirange(tstzrange(a, b)) else '{}'::tstzmultirange end r from v),
  par as (select id_veiculo, range_agg(q) r from (
      select o.id_veiculo, tstzrange(o.parada_inicio, greatest(o.parada_inicio, coalesce(o.parada_fim, clock_timestamp()))) q from frota.os o where o.para_veiculo and o.parada_inicio is not null and o.status <> 'Cancelada' and o.id_veiculo is not null
      union all select y.id, tstzrange(y.em, coalesce(y.ate, clock_timestamp())) from (select a.id_registro id, a.data_hora em, lead(a.data_hora) over (partition by a.id_registro order by a.id) ate, a.valor_novo->>'parado_motivo' motivo from frota.audit_log a where a.entidade = 'veiculos' and a.valor_novo ? 'parado_motivo') y where y.motivo is not null) z group by 1),
  eta as (select t.id_os, t.para, tstzrange(t.em, greatest(t.em, coalesce(lead(t.em) over (partition by t.id_os order by t.em, t.id), clock_timestamp()))) q from frota.os_transicoes t),
  rep as (select o.id_veiculo, o.id_os, range_agg(e.q) r from eta e join frota.os o using (id_os) where e.para in ('Triagem/Diagnóstico', 'Em Execução', 'Em Teste/Qualidade') and o.status <> 'Cancelada' and o.id_veiculo is not null group by 1, 2),
  repv as (select id_veiculo, range_agg(q) r from rep, unnest(r) q group by 1),
  osv as (select o.id_veiculo, count(*) filter (where o.tipo like 'Corretiva%') falhas, count(*) filter (where o.tipo = 'Preventiva') n_prev, count(*) filter (where o.tipo not in ('Preventiva') and o.tipo not like 'Corretiva%') n_outras from frota.os o, j where o.status <> 'Cancelada' and o.aberta_em >= j.t0 and o.aberta_em < j.t1 group by 1),
  mt as (select o.id_veiculo, count(*) n, sum(frota.horas(r.r)) h from frota.os o join rep r using (id_os) cross join j where o.tipo like 'Corretiva%' and o.status = 'Encerrada' and o.concluida_em >= j.t0 and o.concluida_em < j.t1 group by 1),
  cu as (select c.id_veiculo, coalesce(sum(c.valor) filter (where c.grupo = 'Peças'), 0) pecas, coalesce(sum(c.valor) filter (where c.grupo = 'Mão de obra'), 0) mo, coalesce(sum(c.valor) filter (where c.grupo = 'Terceiros'), 0) terceiros, coalesce(sum(c.valor) filter (where c.grupo = 'Pneus e recapagens'), 0) pneus, coalesce(sum(c.valor) filter (where c.grupo = 'Combustível'), 0) comb,
      coalesce(sum(c.valor) filter (where o.tipo = 'Preventiva' and c.grupo <> 'Combustível'), 0) c_prev, coalesce(sum(c.valor) filter (where o.tipo like 'Corretiva%' and c.grupo <> 'Combustível'), 0) c_corr from frota.vw_custos c left join frota.os o on o.id_os = c.id_os where c.data between ini and fim and c.id_veiculo is not null group by 1),
  co as (select x.id_veiculo, sum(x.km) filter (where x.litros > 0) c_km, sum(x.litros) filter (where x.km > 0) c_l, sum(x.horas) filter (where x.litros > 0) c_h, sum(x.litros) filter (where x.horas > 0) c_lh, sum(x.arla) filter (where v.tanque_arla_l > 0) c_arla, sum(x.litros) filter (where v.tanque_arla_l > 0) c_larla, sum(x.valor) c_valor from frota.vw_consumo x join frota.veiculos v using (id_veiculo) where completo and frota.dia(x.data_hora) between ini and fim group by 1),
  pv as (select q.id_veiculo, count(*) previstas, count(*) filter (where q.ok) feitas from (
      select e.id_veiculo, e.vencia_em is null or e.feita_em <= e.vencia_em ok from frota.preventiva_execucoes e where e.feita_em between ini and fim
      union all select e.id_veiculo, false from frota.preventiva_execucoes e where e.feita_em > fim and e.vencia_em <= fim
      union all select p.id_veiculo, false from frota.plano_veiculo p join frota.planos_preventiva y using (id_plano) join frota.veiculos z on z.id_veiculo = p.id_veiculo where p.ativo and y.ativo and z.ativo and z.status <> 'Desmobilizado' and frota.venceu_em(p.id_plano, p.id_veiculo, p.ultima_data, p.ultimo_km, p.ultima_h, clock_timestamp()) <= fim) q where completo group by 1)
  select jsonb_strip_nulls(jsonb_build_object('v', w.id_veiculo, 'hc', round(frota.horas(w.r), 2), 'hi', round(frota.horas(coalesce(par.r, '{}') * w.r), 2), 'hr', round(frota.horas(coalesce(repv.r, '{}') * coalesce(par.r, '{}') * w.r), 2), 'ho', hz.h - ha.h, 'km', kz.k - ka.k,
    'falhas', osv.falhas, 'n_prev', osv.n_prev, 'n_outras', osv.n_outras, 'mt_n', mt.n, 'mt_h', round(mt.h, 2), 'pecas', cu.pecas, 'mo', cu.mo, 'terceiros', cu.terceiros, 'pneus', cu.pneus, 'comb', cu.comb, 'c_prev', cu.c_prev, 'c_corr', cu.c_corr,
    'c_km', co.c_km, 'c_l', co.c_l, 'c_h', co.c_h, 'c_lh', co.c_lh, 'c_arla', co.c_arla, 'c_larla', co.c_larla, 'c_valor', co.c_valor, 'previstas', pv.previstas, 'feitas', pv.feitas))
  from w left join par using (id_veiculo) left join repv using (id_veiculo) left join osv using (id_veiculo) left join mt using (id_veiculo) left join cu using (id_veiculo) left join co using (id_veiculo) left join pv using (id_veiculo)
  left join lateral (select l.km_total k, l.data_hora from frota.contadores_leitura l where l.id_veiculo = w.id_veiculo and l.anulada_em is null and l.km_total is not null and l.data_hora <= w.b order by l.data_hora desc, l.criado_em desc limit 1) kz on w.b > w.a and kz.data_hora > w.a
  left join lateral (select l.km_total k from frota.contadores_leitura l where l.id_veiculo = w.id_veiculo and l.anulada_em is null and l.km_total is not null order by l.data_hora > w.a, case when l.data_hora <= w.a then l.data_hora end desc nulls last, l.data_hora limit 1) ka on true
  left join lateral (select l.h_total h, l.data_hora from frota.contadores_leitura l where l.id_veiculo = w.id_veiculo and l.anulada_em is null and l.h_total is not null and l.data_hora <= w.b order by l.data_hora desc, l.criado_em desc limit 1) hz on w.b > w.a and hz.data_hora > w.a
  left join lateral (select l.h_total h from frota.contadores_leitura l where l.id_veiculo = w.id_veiculo and l.anulada_em is null and l.h_total is not null order by l.data_hora > w.a, case when l.data_hora <= w.a then l.data_hora end desc nulls last, l.data_hora limit 1) ha on true
$$;

-- ===== Consultas das telas =====
create or replace function frota.lote_json(l frota.pneu_recapagens_lotes) returns jsonb language sql stable security definer set search_path = '' as $$
  select to_jsonb(l) || jsonb_build_object('fornecedor', (select f.empresa from pneus.est_fornecedores f where f.id = l.id_fornecedor), 'cnpj', (select f.cnpj from pneus.est_fornecedores f where f.id = l.id_fornecedor), 'os', (select o.numero from frota.os o where o.id_os = l.id_os),
    'itens', (select jsonb_agg((case when frota.ve_custo() then to_jsonb(i) else to_jsonb(i) - 'custo' end) || jsonb_build_object('fogo', p.numero_fogo, 'marca', p.marca, 'modelo', p.modelo, 'medida', p.medida, 'dot', p.dot, 'status', p.status) order by p.numero_fogo) from frota.pneu_recapagens_itens i join frota.pneus p using (id_pneu) where i.id_lote = l.id_lote)) $$;

create or replace function frota.ver_gestao(o_que text, id text, u frota.usuarios_perfis) returns jsonb language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare r jsonb; c boolean := frota.ve_custo(); f jsonb; ini date; fim date; dias int;
begin
  if o_que in ('abastecimentos', 'painel', 'custos') then
    f := id::jsonb; ini := (f->>'ini')::date; fim := least((f->>'fim')::date, pneus.est_hoje()); if ini is null or fim is null or ini > fim then perform frota.falha('Escolha um período válido.'); end if;
    if fim - ini > 1100 then perform frota.falha('O período vai até 3 anos.'); end if; end if;
  if o_que = 'abastecimentos' then
    return jsonb_build_object('linhas', coalesce((select jsonb_agg((case when c or x.id_usuario = u.id_usuario then to_jsonb(x) else to_jsonb(x) - 'preco_diesel' - 'preco_arla' - 'valor_aditivo' - 'valor_total' end) - 'id_leitura' - 'criado_em' || jsonb_build_object('fornecedor', g.empresa, 'motorista', m.nome, 'km', l.odometro_km, 'h', l.horimetro_h, 'km_l', y.km_l, 'l_h', y.l_h, 'arla_pct', y.arla_pct, 'custo_km', case when c then y.custo_km end) order by x.data_hora desc)
        from frota.abastecimentos x left join frota.contadores_leitura l using (id_leitura) left join frota.vw_consumo y using (id_abastecimento) left join pneus.est_fornecedores g on g.id = x.id_fornecedor left join pneus.est_colaboradores m on m.id = x.id_motorista where x.data between ini and fim and (u.perfil <> 'Motorista' or x.id_usuario = u.id_usuario)), '[]'),
      'avulsos', case when u.perfil = 'Motorista' then '[]' else coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em' || jsonb_build_object('nome', coalesce(i.nome, 'Código ' || x.codigo), 'sem_cadastro', i.nome is null, 'tipo', 'Interno', 'alertas', '[]'::jsonb) order by x.data_hora desc) from frota.abast_avulsos x left join frota.abast_itens i using (codigo) where x.data between ini and fim), '[]') end,
      'consumo', case when u.perfil = 'Motorista' then '[]' else coalesce((select jsonb_agg(to_jsonb(z)) from (select y.id_veiculo v, sum(y.km) filter (where y.litros > 0) km, sum(y.litros) filter (where y.km > 0) l, sum(y.horas) filter (where y.litros > 0) h, sum(y.litros) filter (where y.horas > 0) lh, sum(y.arla) arla, sum(y.litros) lt, case when c then sum(y.valor) filter (where y.km > 0) end valor from frota.vw_consumo y where frota.dia(y.data_hora) between ini and fim group by 1) z), '[]') end);
  elsif o_que = 'lotes' then return jsonb_build_object('linhas', coalesce((select jsonb_agg(frota.lote_json(l) order by l.data_envio desc, l.numero desc) from (select * from frota.pneu_recapagens_lotes y order by y.data_envio desc limit 300) l), '[]'));
  elsif o_que = 'consertos' then
    return jsonb_build_object('linhas', coalesce((select jsonb_agg((case when c then to_jsonb(x) else to_jsonb(x) - 'custo' end) || jsonb_build_object('fogo', p.numero_fogo, 'numero', o.numero, 'v', o.id_veiculo, 'fornecedor', g.empresa, 'n', x.n, 'total', x.total) order by x.data desc, x.n desc)
      from (select y.*, row_number() over (partition by y.id_pneu order by y.data, y.id_conserto) n, count(*) over (partition by y.id_pneu) total from frota.pneu_consertos y) x join frota.pneus p using (id_pneu) join frota.os o using (id_os) left join pneus.est_fornecedores g on g.id = x.id_fornecedor), '[]'));
  elsif o_que = 'prontuario' then
    select jsonb_build_object('desde', frota.inicio_dados(), 'ind', (select x from frota.ind_veiculo(pneus.est_hoje() - 364, pneus.est_hoje()) x where x->>'v' = id),
      'os', coalesce((select jsonb_agg(jsonb_build_object('numero', o.numero, 'tipo', o.tipo, 'status', o.status, 'desc', o.descricao, 'em', o.aberta_em, 'fim', o.concluida_em, 'causa', (select x.nome from frota.arvore_falhas x where x.id_falha = o.id_causa_raiz), 'km', (select l.odometro_km from frota.contadores_leitura l where l.id_leitura = coalesce(o.id_leitura_fechamento, o.id_leitura_abertura)),
        'parado', case when o.para_veiculo then round((extract(epoch from coalesce(o.parada_fim, clock_timestamp()) - o.parada_inicio) / 3600)::numeric, 1) end, 'horas', (select sum(m.horas) from frota.os_mao_obra m where m.id_os = o.id_os), 'pecas', (select jsonb_agg(p.nome || ' (' || frota.numero(i.quantidade) || ' ' || p.unidade || ')') from frota.os_itens_pecas i join pneus.est_produtos p on p.id = i.id_produto where i.id_os = o.id_os and i.status = 'Baixada'),
        'terceiros', (select jsonb_agg(s.descricao || ', NF ' || s.nf) from frota.os_servicos_terceiros s where s.id_os = o.id_os), 'custo', case when c then (select sum(k.valor) from frota.vw_custos k where k.id_os = o.id_os) end) order by o.aberta_em desc) from frota.os o where o.id_veiculo = v.id_veiculo), '[]'),
      'planos', coalesce((select jsonb_agg(to_jsonb(p) order by p.nome) from frota.vw_preventivas p where p.id_veiculo = id), '[]'), 'laudos', coalesce((select jsonb_agg(to_jsonb(x) order by x.data desc) from frota.laudos_preditiva x where x.id_veiculo = id), '[]'),
      'docs', case when c then coalesce((select jsonb_agg(to_jsonb(x) order by x.vencimento desc) from frota.veiculo_documentos x where x.id_veiculo = id), '[]') end,
      'trocas', coalesce((select jsonb_agg(to_jsonb(x)) from (select m.data_entrada, m.data_saida, m.posicao, m.tipo, m.destino, m.km_rodado, p.numero_fogo fogo, m.vida from frota.pneu_movimentacoes m join frota.pneus p using (id_pneu) where m.id_veiculo = id order by m.data_entrada desc limit 200) x), '[]'),
      'consumo', coalesce((select jsonb_agg(to_jsonb(x)) from (select to_char(frota.dia(y.data_hora), 'YYYY-MM') mes, sum(y.km) filter (where y.litros > 0) km, sum(y.litros) l, sum(y.arla) arla, case when c then sum(y.valor) end valor from frota.vw_consumo y where y.id_veiculo = id group by 1 order by 1 desc limit 24) x), '[]')) into r from frota.veiculos v where v.id_veiculo = id;
  elsif o_que = 'painel' then
    perform frota.exige(array['Gestor / Engenheiro de Frota', 'PCM'], 'ver o painel'); dias := fim - ini + 1;
    return jsonb_build_object('ini', ini, 'fim', fim, 'desde', frota.dia(frota.inicio_dados()), 'veic', coalesce((select jsonb_agg(x) from frota.ind_veiculo(ini, fim) x), '[]'), 'antes', case when ini - dias >= frota.dia(frota.inicio_dados()) then (select jsonb_agg(x) from frota.ind_veiculo(ini - dias, ini - 1) x) end,
      'cad', coalesce((select jsonb_agg(jsonb_build_object('v', x.id_veiculo, 'prefixo', x.prefixo, 'placa', x.placa, 'unidade', x.unidade, 'cc', x.id_centro, 'categoria', x.categoria, 'modelo', x.modelo, 'arla', x.tanque_arla_l > 0, 'fora', not x.ativo or x.status = 'Desmobilizado', 'l_min', x.km_l_min, 'l_max', x.km_l_max) order by x.prefixo) from frota.veiculos x), '[]'),
      'meses', coalesce((select jsonb_agg(x || jsonb_build_object('mes', to_char(m, 'YYYY-MM'))) from generate_series(date_trunc('month', greatest(fim - 334, frota.dia(frota.inicio_dados()))), fim, interval '1 month') m, frota.ind_veiculo(m::date, least(fim, (m + interval '1 month - 1 day')::date), false) x), '[]'),
      'falhas', coalesce((select jsonb_agg(to_jsonb(z)) from (select o.id_veiculo v, coalesce(s1.nome, 'Sem defeito informado') sis, count(*) n, coalesce(sum((select sum(k.valor) from frota.vw_custos k where k.id_os = o.id_os and k.grupo <> 'Combustível')), 0) custo from frota.os o left join frota.arvore_falhas s4 on s4.id_falha = o.id_falha or (o.id_falha is null and o.id_causa_raiz <> 'causa-programada' and s4.id_falha = (select y.id_pai from frota.arvore_falhas y where y.id_falha = o.id_causa_raiz))
          left join frota.arvore_falhas s3 on s3.id_falha = s4.id_pai left join frota.arvore_falhas s2 on s2.id_falha = s3.id_pai left join frota.arvore_falhas s1 on s1.id_falha = s2.id_pai where o.tipo like 'Corretiva%' and o.status <> 'Cancelada' and frota.dia(o.aberta_em) between ini and fim group by 1, 2) z), '[]'),
      'backlog', coalesce((select jsonb_agg(jsonb_build_object('v', o.id_veiculo, 'os', o.id_os, 'est', o.hh_estimado, 'ap', (select coalesce(sum(m.horas), 0) from frota.os_mao_obra m where m.id_os = o.id_os))) from frota.os o where o.status not in ('Encerrada', 'Cancelada')), '[]'),
      'equipe', (select jsonb_build_object('n', count(*), 'sem', count(*) filter (where x.jornada_semanal is null), 'h', sum(x.jornada_semanal), 'prod', frota.par('produtividade_pct')) from frota.usuarios_perfis x where x.ativo and x.perfil in ('Mecânico / Técnico', 'Borracheiro / Técnico de Pneus') and x.id_usuario not like 'link-%'),
      -- uma linha por pneu e vida, com tudo o que ele já custou e rodou; o período vale só para consertos, recapagens e sucatas
      'pneus', coalesce((select jsonb_agg(to_jsonb(z)) from (select p.id_pneu p, p.numero_fogo fogo, p.marca, p.modelo, p.medida, coalesce(z.marca_banda, case when z.vida = 1 then 'Original' end) banda, coalesce(z.desenho, p.desenho) desenho, z.vida, z.vida = p.vida_atual atual, z.vida = min(z.vida) over (partition by p.id_pneu) primeira, k.id_veiculo v, l.eixo, l.funcao, p.status, p.valor_compra compra, z.custo, z.sulco_inicial s0,
          (select min(s.menor) from (select s.menor from frota.pneu_inspecoes_sulco s where s.id_pneu = p.id_pneu and s.vida = z.vida order by s.data_hora desc limit 1) s) sulco, (select coalesce(sum(n.custo), 0) from frota.pneu_consertos n where n.id_pneu = p.id_pneu and n.vida = z.vida) consertos,
          (select coalesce(round(sum(t.valor / q.n), 2), 0) from frota.os_servicos_terceiros t join frota.os o using (id_os) join lateral (select count(distinct m.id_pneu) n, bool_or(m.id_pneu = p.id_pneu and m.vida = z.vida) meu from frota.pneu_movimentacoes m where m.id_os = o.id_os) q on q.meu where o.tipo = 'Pneus / Borracharia / Alinhamento') servicos,
          case when z.vida = p.vida_atual then k.km_parcial_vida else z.km_anterior + coalesce((select sum(m.km_rodado) from frota.pneu_movimentacoes m where m.id_pneu = p.id_pneu and m.vida = z.vida and m.data_saida is not null), 0) end km, k.km_total_carcaca km_total
        from frota.pneus p join frota.pneu_vidas z using (id_pneu) join frota.vw_pneu_km k on k.id_pneu = p.id_pneu left join frota.veiculo_posicoes_layout l on l.id_veiculo = k.id_veiculo and l.posicao = k.posicao) z), '[]'),
      'rodou', coalesce((select jsonb_agg(to_jsonb(z)) from (select m.id_pneu p, m.id_veiculo v, sum(coalesce(m.km_rodado, case when m.roda then greatest(0, k.km_total - m.km_entrada) else 0 end)) km from frota.pneu_movimentacoes m left join frota.vw_contador_atual k on k.id_veiculo = m.id_veiculo group by 1, 2) z where z.km > 0), '[]'),
      'consertos', coalesce((select jsonb_agg(jsonb_build_object('p', x.id_pneu, 'v', o.id_veiculo, 'tipo', x.tipo, 'custo', x.custo, 'vida', x.vida)) from frota.pneu_consertos x join frota.os o using (id_os) where x.data between ini and fim), '[]'),
      'recap', coalesce((select jsonb_agg(jsonb_build_object('p', x.id_pneu, 'marca', p.marca, 'forn', g.empresa, 'ok', x.resultado = 'Aprovada', 'motivo', x.motivo_recusa, 'vida', x.vida_enviada)) from frota.pneu_recapagens_itens x join frota.pneu_recapagens_lotes l using (id_lote) join frota.pneus p using (id_pneu) join pneus.est_fornecedores g on g.id = l.id_fornecedor where x.data_retorno between ini and fim), '[]'),
      'fora', (select count(*) from frota.pneu_recapagens_itens x where x.resultado is null),
      'sucatas', coalesce((select jsonb_agg(jsonb_build_object('p', x.id_pneu, 'motivo', x.motivo, 'prejuizo', x.prejuizo_total, 'vida', x.vida, 'v', (select m.id_veiculo from frota.pneu_movimentacoes m where m.id_pneu = x.id_pneu order by m.data_entrada desc limit 1))) from frota.pneu_sucateamentos x where x.status = 'Aprovado' and x.data between ini and fim), '[]'));
  elsif o_que = 'custos' then
    perform frota.exige(array['Gestor / Engenheiro de Frota', 'PCM'], 'ver os custos');
    return jsonb_build_object('linhas', coalesce((select jsonb_agg(to_jsonb(x) - 'id' || jsonb_build_object('numero', o.numero) order by x.data desc) from frota.vw_custos x left join frota.os o using (id_os) where x.data between ini and fim), '[]'), 'notas', coalesce((select jsonb_agg(to_jsonb(x) order by x.data desc) from frota.vw_notas x where x.data between ini and fim), '[]'));
  end if;
  return r;
end $$;

-- ===== Gravação =====
-- baixa do tanque próprio pelo custo médio; sem saldo o abastecimento vale do mesmo jeito e fica o aviso
create or replace function frota.baixa_tanque(ab text, qual text, litros numeric, v text, dt date) returns pneus.est_movimentos language plpgsql security definer set search_path = '' as $$
declare t jsonb := (select valor from frota.parametros where nome = 'tanque'); r pneus.est_movimentos;
begin
  if litros is null or litros <= 0 or t->>qual is null then return null; end if;
  r.id := 'ab-' || qual || '-' || ab; r.lote := 'ab-' || ab; r.tipo := 'saida'; r.sinal := -1; r.produto := t->>qual; r.local := t->>'local'; r.data := dt; r.quantidade := litros; r.cliente := t->>'setor'; r.veiculo := v; r.responsavel := coalesce(frota.eu('nome'), 'Sistema');
  r.centro := (select x.id_centro from frota.veiculos x where x.id_veiculo = v); r.descricao := 'Abastecimento'; r.por := r.responsavel; r.papel := 'gestor';
  begin perform pneus.est_lanca(r); exception when sqlstate 'P0001' then return null; end;
  perform pneus.est_avisa(); select * into r from pneus.est_movimentos x where x.id = 'ab-' || qual || '-' || ab; return r;
end $$;
create or replace function frota.estorna_mov(mov text, motivo text) returns void language plpgsql security definer set search_path = '' as $$
declare o pneus.est_movimentos; r pneus.est_movimentos;
begin
  select * into o from pneus.est_movimentos x where x.id = mov; if not found or exists (select from pneus.est_movimentos x where x.estorna = mov) then return; end if;
  r := o; r.n := null; r.seq := null; r.id := 'x-' || left(mov, 80); r.lote := r.id; r.tipo := 'estorno'; r.sinal := -o.sinal; r.data := pneus.est_hoje(); r.estorna := mov; r.motivo := 'Estorno'; r.justificativa := left(trim(motivo), 500); r.por := coalesce(frota.eu('nome'), 'Sistema'); r.papel := 'gestor'; r.origem := null; r.criado_em := null;
  perform pneus.est_lanca(r); perform pneus.est_avisa();
end $$;
create or replace function frota.tg_abast_fixo() returns trigger language plpgsql set search_path = '' as $$
declare livres text[] := array['valor_total', 'id_movimento', 'alertas', 'anulado_em', 'anulado_motivo', 'id_centro']; -- valor_total é calculado e chega vazio aqui
begin if old.id_leitura is null and old.lido is not null then livres := livres || array['id_leitura', 'tanque_cheio', 'lido']; end if; -- a planilha importada de novo pode completar o hodômetro que faltou
  if (to_jsonb(new) - livres) <> (to_jsonb(old) - livres) or old.anulado_em is not null then perform frota.falha('Abastecimento gravado não é alterado. Anule e lance outro.'); end if; return new; end $$;
create or replace trigger fixo before update on frota.abastecimentos for each row execute function frota.tg_abast_fixo();
-- veículo mudou de centro de custo: o combustível já lançado fica no centro antigo, e a OS aberta que estava sem centro recebe o novo
create or replace function frota.tg_centro() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.id_centro is not null then update frota.abastecimentos a set id_centro = old.id_centro where a.id_veiculo = new.id_veiculo and a.id_centro is null and a.anulado_em is null; end if;
  if new.id_centro is not null then update frota.os o set id_centro = new.id_centro where o.id_veiculo = new.id_veiculo and o.id_centro is null and o.status not in ('Encerrada', 'Cancelada'); end if;
  return null;
end $$;
create or replace trigger centro after update of id_centro on frota.veiculos for each row when (old.id_centro is distinct from new.id_centro) execute function frota.tg_centro();

create or replace function frota.executa_gestao(op text, acao text, d jsonb, em timestamptz) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare plan text[] := array['PCM', 'Gestor / Engenheiro de Frota']; borr text[] := array['PCM', 'Gestor / Engenheiro de Frota', 'Borracheiro / Técnico de Pneus']; id text := coalesce(d->>'id', op); v text := d->>'id_veiculo'; just text := nullif(trim(coalesce(d->>'justificativa', '')), '');
  l frota.contadores_leitura; a frota.abastecimentos; m pneus.est_movimentos; x jsonb; r jsonb := '{}'; av text[]; pm numeric; pa numeric; lo frota.pneu_recapagens_lotes; i frota.pneu_recapagens_itens; n int; o frota.os; t text;
begin
  case acao
  when 'abastecer' then
    perform frota.exige(plan || array['Almoxarife', 'Motorista'], 'lançar abastecimento');
    d := jsonb_strip_nulls((select jsonb_object_agg(e.key, case when e.value = '""' then 'null' else e.value end) from jsonb_each(d) e));
    if d->>'tipo' = 'Externo' and (d->>'id_fornecedor' is null or d->>'documento' is null) then perform frota.falha('No posto, informe o posto e o número da nota ou cupom.'); end if;
    if coalesce((d->>'litros_diesel')::numeric, 0) + coalesce((d->>'litros_arla')::numeric, 0) <= 0 then perform frota.falha('Informe os litros de diesel ou de Arla.'); end if;
    if d->>'tipo' = 'Externo' and ((d->>'litros_diesel')::numeric > 0 and coalesce((d->>'preco_diesel')::numeric, 0) = 0 or (d->>'litros_arla')::numeric > 0 and coalesce((d->>'preco_arla')::numeric, 0) = 0) then perform frota.falha('No posto, informe o preço por litro.'); end if;
    if d->>'documento' is not null and exists (select from frota.abastecimentos y where y.id_veiculo = v and y.data = frota.dia(em) and y.anulado_em is null and frota.norma(y.documento) = frota.norma(d->>'documento') and y.valor_total = round(coalesce((d->>'litros_diesel')::numeric, 0) * coalesce((d->>'preco_diesel')::numeric, 0) + coalesce((d->>'litros_arla')::numeric, 0) * coalesce((d->>'preco_arla')::numeric, 0) + coalesce((d->>'valor_aditivo')::numeric, 0), 2)) then perform frota.falha('Este abastecimento já foi lançado: mesmo veículo, dia, valor e documento.'); end if;
    if v like 'av-%' then -- item só de abastecimento: guarda os litros e mais nada
      if not exists (select from frota.abast_itens y where y.codigo = substr(v, 4)) then perform frota.falha('Item não encontrado.'); end if;
      insert into frota.abast_avulsos (id_abastecimento, codigo, data_hora, data, litros_diesel, litros_arla, documento, justificativa, id_usuario) values (id, substr(v, 4), em, frota.dia(em), coalesce((d->>'litros_diesel')::numeric, 0), coalesce((d->>'litros_arla')::numeric, 0), d->>'documento', just, frota.eu('id'));
      return jsonb_build_object('id', id, 'alertas', '[]'::jsonb); end if;
    l := frota.ler_painel(v, (d->>'km')::numeric, (d->>'h')::numeric, 'abastecimento', em, just);
    if d->>'tipo' = 'Interno' then -- preço do tanque próprio: o informado ou o custo médio do estoque
      pm := (select p.medio from pneus.est_produtos p join frota.parametros q on q.nome = 'tanque' and q.valor->>'diesel' = p.id); pa := (select p.medio from pneus.est_produtos p join frota.parametros q on q.nome = 'tanque' and q.valor->>'arla' = p.id); end if;
    insert into frota.abastecimentos (id_abastecimento, id_veiculo, id_leitura, data_hora, data, tipo, id_fornecedor, documento, id_motorista, litros_diesel, preco_diesel, litros_arla, preco_arla, litros_aditivo, valor_aditivo, tanque_cheio, justificativa)
    values (id, v, l.id_leitura, em, frota.dia(em), d->>'tipo', case when d->>'tipo' = 'Externo' then d->>'id_fornecedor' end, d->>'documento', coalesce(d->>'id_motorista', (select z.id_colaborador from frota.usuarios_perfis z where z.id_usuario = frota.eu('id') and z.perfil = 'Motorista')),
      coalesce((d->>'litros_diesel')::numeric, 0), coalesce((d->>'preco_diesel')::numeric, pm, 0), coalesce((d->>'litros_arla')::numeric, 0), coalesce((d->>'preco_arla')::numeric, pa, 0), coalesce((d->>'litros_aditivo')::numeric, 0), coalesce((d->>'valor_aditivo')::numeric, 0), coalesce((d->>'tanque_cheio')::boolean, true), just) returning * into a;
    av := a.alertas;
    if a.tipo = 'Interno' then
      m := frota.baixa_tanque(id, 'diesel', a.litros_diesel, v, a.data); if m.id is null and a.litros_diesel > 0 and pm is not null then av := av || 'Sem saldo de diesel no estoque para dar baixa'::text; end if;
      if (frota.baixa_tanque(id, 'arla', a.litros_arla, v, a.data)).id is null and a.litros_arla > 0 and pa is not null then av := av || 'Sem saldo de Arla no estoque para dar baixa'::text; end if;
      if m.id is not null or av <> a.alertas then update frota.abastecimentos z set id_movimento = m.id, alertas = av where z.id_abastecimento = id; end if; end if;
    r := jsonb_build_object('id', id, 'alertas', to_jsonb(av), 'km_l', (select y.km_l from frota.vw_consumo y where y.id_abastecimento = id));
  when 'abastecimento_anular' then
    perform frota.exige(array['Gestor / Engenheiro de Frota'], 'anular abastecimento'); if length(trim(coalesce(d->>'motivo', ''))) < 10 then perform frota.falha('Explique o motivo com pelo menos 10 letras.'); end if;
    update frota.abast_avulsos z set anulado_em = clock_timestamp(), anulado_motivo = trim(d->>'motivo') where z.id_abastecimento = id and z.anulado_em is null; if found then return r; end if;
    update frota.abastecimentos z set anulado_em = clock_timestamp(), anulado_motivo = trim(d->>'motivo') where z.id_abastecimento = id returning * into a; if not found then perform frota.falha('Abastecimento não encontrado.'); end if;
    perform set_config('frota.interno', '1', true); update frota.contadores_leitura z set anulada_em = clock_timestamp(), anulada_motivo = 'Abastecimento anulado: ' || trim(d->>'motivo') where z.id_leitura = a.id_leitura and z.anulada_em is null; perform set_config('frota.interno', '', true);
    perform frota.estorna_mov('ab-diesel-' || id, d->>'motivo'); perform frota.estorna_mov('ab-arla-' || id, d->>'motivo');
  when 'abast_item' then
    perform frota.exige(plan, 'cadastrar item de abastecimento');
    if exists (select from frota.veiculos z where z.ativo and frota.norma(z.prefixo) = frota.norma(d->>'codigo')) then perform frota.falha('Este código já é de um veículo da frota.'); end if;
    insert into frota.abast_itens (codigo, nome) values (trim(d->>'codigo'), trim(d->>'nome')) on conflict (codigo) do update set nome = excluded.nome;
  when 'tanque' then
    perform frota.exige(plan, 'configurar o tanque');
    if (nullif(d->>'diesel', '') is not null or nullif(d->>'arla', '') is not null) and (nullif(d->>'local', '') is null or nullif(d->>'setor', '') is null) then perform frota.falha('Escolha de qual local sai e para qual setor.'); end if;
    if exists (select from jsonb_each_text(d) e where e.key in ('diesel', 'arla') and e.value <> '' and not exists (select from pneus.est_produtos p where p.id = e.value)) then perform frota.falha('Produto não encontrado.'); end if;
    update frota.parametros z set valor = coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each_text(d) e where e.key in ('diesel', 'arla', 'local', 'setor') and e.value <> ''), '{}') where z.nome = 'tanque';

  when 'lote_enviar' then
    if (d->>'data_envio')::date > pneus.est_hoje() then perform frota.falha('A data de envio está no futuro.'); end if;
    t := frota.enviar_recapagem(jsonb_strip_nulls(d - 'id') || jsonb_build_object('id_lote', id)); r := jsonb_build_object('id', t, 'numero', (select z.numero from frota.pneu_recapagens_lotes z where z.id_lote = t));
  when 'lote_retorno' then
    perform frota.exige(borr, 'lançar retorno de recapagem'); if coalesce(jsonb_array_length(d->'itens'), 0) = 0 then perform frota.falha('Lance o resultado de ao menos uma carcaça.'); end if;
    if (d->>'data_retorno')::date is null or (d->>'data_retorno')::date > pneus.est_hoje() then perform frota.falha('A data do retorno não pode ser no futuro.'); end if;
    if nullif(d->>'nf', '') is not null then update frota.pneu_recapagens_lotes z set nf = d->>'nf' where z.id_lote = id; end if;
    for x in select y from jsonb_array_elements(d->'itens') y loop
      select * into i from frota.pneu_recapagens_itens z where z.id_item = x->>'id_item' and z.id_lote = id for update; if not found then perform frota.falha('Carcaça não encontrada neste lote.'); end if;
      select z.numero_fogo into t from frota.pneus z where z.id_pneu = i.id_pneu;
      if x->>'resultado' = 'Aprovada' and ((x->>'sulco_inicial')::numeric is null or (x->>'custo')::numeric is null) then perform frota.falha(format('Pneu %s: informe o sulco novo e o custo da recapagem.', t)); end if;
      if x->>'resultado' = 'Recusada' and length(trim(coalesce(x->>'motivo_recusa', ''))) < 3 then perform frota.falha(format('Pneu %s: informe o motivo da recusa.', t)); end if;
      update frota.pneu_recapagens_itens z set resultado = x->>'resultado', data_retorno = (d->>'data_retorno')::date, custo = case when x->>'resultado' = 'Aprovada' then (x->>'custo')::numeric end, desenho = nullif(x->>'desenho', ''), marca_banda = nullif(x->>'marca_banda', ''), sulco_inicial = case when x->>'resultado' = 'Aprovada' then (x->>'sulco_inicial')::numeric end,
        garantia_meses = (x->>'garantia_meses')::int, garantia_km = (x->>'garantia_km')::numeric, motivo_recusa = case when x->>'resultado' = 'Recusada' then trim(x->>'motivo_recusa') end where z.id_item = i.id_item; end loop;
    select * into lo from frota.pneu_recapagens_lotes z where z.id_lote = id; r := jsonb_build_object('status', lo.status);
    if lo.status = 'Concluído' then -- a OS do lote anda junto; quem não pode encerrar deixa pronta para o PCM
      foreach t in array array['Triagem/Diagnóstico', 'Em Execução', 'Em Teste/Qualidade', 'Encerrada'] loop
        select * into o from frota.os z where z.id_os = lo.id_os;
        continue when o.status in ('Encerrada', 'Cancelada') or array_position(array['Aberta', 'Triagem/Diagnóstico', 'Aguardando Peça/Aprovação', 'Em Execução', 'Em Teste/Qualidade', 'Encerrada'], o.status) >= array_position(array['Aberta', 'Triagem/Diagnóstico', 'Aguardando Peça/Aprovação', 'Em Execução', 'Em Teste/Qualidade', 'Encerrada'], t) or (t = 'Encerrada' and (not frota.sou(plan) or exists (select from frota.os_mao_obra z where z.id_os = o.id_os and z.fim is null) or exists (select from frota.os_itens_pecas z where z.id_os = o.id_os and z.status = 'Solicitada')));
        update frota.os z set status = t, status_em = greatest(clock_timestamp(), z.status_em), teste_ok = case when t = 'Encerrada' then true else z.teste_ok end, teste_por = case when t = 'Encerrada' then frota.eu('id') else z.teste_por end where z.id_os = o.id_os; end loop; end if;

  when 'importar' then
    perform frota.exige(plan, 'importar planilhas'); n := coalesce(jsonb_array_length(d->'linhas'), 0);
    if n = 0 then perform frota.falha('A planilha não tem linhas para importar.'); end if; if n > 2000 then perform frota.falha('Importe até 2.000 linhas por vez.'); end if;
    begin
      r := frota.importa(op, d->>'tipo', d->'linhas', em);
      if coalesce((d->>'simular')::boolean, true) then raise exception using errcode = 'FR002', message = r::text; end if; -- a conferência grava tudo, vê o resultado e desfaz
    exception when sqlstate 'FR002' then r := sqlerrm::jsonb || '{"simulado": true}'; end;
  else perform frota.falha('Operação desconhecida.');
  end case;
  return r;
end $$;

-- Separa as leituras de painel que fazem sentido das digitadas errado: fica com a sequência mais longa que só cresce e cabe no tempo passado.
-- hh = horas já conferidas: nenhum caminhão faz média acima de 45 km por hora de motor ligado.
-- Avanço de até 2 (repetiram o número ou somaram 1 só para liberar a bomba) quase não pesa; as mais novas pesam um pouco mais. ancora = o 1º valor já estava no sistema
create or replace function frota.cadeia(t timestamptz[], x numeric[], ancora boolean, por_dia numeric, folga numeric, teto_h boolean, hh numeric[] default null) returns boolean[] language plpgsql immutable set search_path = '' as $$
declare n int := coalesce(array_length(x, 1), 0); p numeric[] := '{}'; de int[] := '{}'; r boolean[] := array_fill(false, array[greatest(n, 1)]); i int; j int; w numeric; b numeric; bj int; dd numeric; dx numeric; m int;
begin
  for i in 1..n loop
    p[i] := 0; de[i] := 0; continue when x[i] is null;
    w := 1 + 0.5 * i / n; if i = 1 and ancora then w := 2.5; end if; b := w; bj := 0;
    for j in 1..i - 1 loop
      continue when x[j] is null or x[j] > x[i]; dx := x[i] - x[j]; dd := extract(epoch from t[i] - t[j]) / 86400;
      continue when dx > folga + por_dia * dd or teto_h and dx > 1 + 24 * dd or hh[i] - hh[j] > 2 and dx > 45 * (hh[i] - hh[j]);
      dx := p[j] + (case when dx <= 2 then 0.1 else w end); if dx > b then b := dx; bj := j; end if;
    end loop;
    p[i] := b; de[i] := bj; if m is null or b >= p[m] then m := i; end if;
  end loop;
  while m > 0 loop r[m] := true; m := de[m]; end loop; return r;
end $$;

-- planilha da bomba (CTA Plus): todo litro entra; hodômetro e horímetro só quando fazem sentido. A mesma planilha pode ser importada de novo: o que já entrou é pulado
create or replace function frota.importa_bomba(op text, linhas jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare g record; L jsonb[]; x jsonb; ts timestamptz[]; ks numeric[]; hs numeric[]; ka record; ha record; ok_k boolean[]; ok_h boolean[]; n int; i int; j int; v text; dt timestamptz; ch boolean; km numeric; h numeric; km_ant numeric; dif boolean; lr frota.contadores_leitura; a frota.abastecimentos; lid jsonb; mot text; seq int := 0;
  er jsonb := '[]'; av jsonb := '[]'; ok int := 0; rep int := 0; com int := 0; sem jsonb; t text; lit numeric := 0;
begin
  for x in select y from jsonb_array_elements(linhas) y loop
    t := case when coalesce(x->>'veiculo', '') !~ '^[A-Za-z0-9._-]{1,20}$' then 'Código do veículo inválido.' when x->>'data_hora' is null then 'Informe a data.' when (x->>'data_hora')::timestamptz > clock_timestamp() + interval '5 minutes' then 'A data está no futuro.' when coalesce((x->>'litros')::numeric, 0) <= 0 then 'Sem litros.' when nullif(x->>'doc', '') is null then 'Sem o encerrante da bomba.' end;
    if t is not null then er := er || jsonb_build_object('linha', (x->>'linha')::int, 'erro', t); end if; end loop;
  if er <> '[]' then linhas := coalesce((select jsonb_agg(y) from jsonb_array_elements(linhas) y where not er @> jsonb_build_array(jsonb_build_object('linha', (y->>'linha')::int))), '[]'); end if;
  for g in select y->>'veiculo' cod, array_agg(y order by (y->>'data_hora')::timestamptz, (y->>'linha')::int) l from jsonb_array_elements(linhas) y group by 1 order by 1 loop
    L := g.l; n := array_length(L, 1); v := null;
    if not exists (select from frota.abast_itens z where z.codigo = g.cod) then select z.id_veiculo into v from frota.veiculos z where z.ativo and (frota.norma(z.prefixo) = frota.norma(g.cod) or frota.norma(z.placa) = frota.norma(g.cod)) order by frota.norma(z.prefixo) = frota.norma(g.cod) desc limit 1; end if;
    if v is null then -- item só de abastecimento, ou código ainda sem cadastro
      foreach x in array L loop
        seq := seq + 1; dt := (x->>'data_hora')::timestamptz;
        if exists (select from frota.abast_avulsos z where z.codigo = g.cod and z.documento = x->>'doc' and z.data_hora = dt) then rep := rep + 1; continue; end if;
        insert into frota.abast_avulsos (id_abastecimento, codigo, data_hora, data, litros_diesel, litros_arla, documento, lido, id_usuario) values (op || '-' || seq, g.cod, dt, frota.dia(dt), case when x->>'produto' = 'arla' then 0 else (x->>'litros')::numeric end, case when x->>'produto' = 'arla' then (x->>'litros')::numeric else 0 end, x->>'doc', jsonb_strip_nulls(jsonb_build_object('km', x->'km', 'h', x->'h', 'frentista', x->'frentista')), frota.eu('id'));
        ok := ok + 1; lit := lit + (x->>'litros')::numeric;
      end loop; continue; end if;
    select array_agg((y->>'data_hora')::timestamptz order by o), array_agg((y->>'km')::numeric order by o), array_agg((y->>'h')::numeric order by o) into ts, ks, hs from unnest(L) with ordinality z(y, o);
    select c.data_hora t, c.odometro_km x into ka from frota.contadores_leitura c where c.id_veiculo = v and c.anulada_em is null and c.odometro_km is not null and c.data_hora < ts[1] order by c.data_hora desc, c.criado_em desc limit 1;
    select c.data_hora t, c.horimetro_h x into ha from frota.contadores_leitura c where c.id_veiculo = v and c.anulada_em is null and c.horimetro_h is not null and c.data_hora < ts[1] order by c.data_hora desc, c.criado_em desc limit 1;
    ok_h := frota.cadeia(coalesce(ha.t, ts[1]) || ts, ha.x || hs, ha.x is not null, 20, 4, true);
    ok_k := frota.cadeia(coalesce(ka.t, ts[1]) || ts, ka.x || ks, ka.x is not null, 300, 100, false, (select array_agg(case when ok_h[y.o] and (y.o > 1 or ha.t = ka.t) then y.z end order by y.o) from unnest(ha.x || hs) with ordinality y(z, o)));
    if ka.x is not null and not ok_k[1] then ok_k := array_fill(false, array[n + 1]); av := av || jsonb_build_object('linha', (L[1]->>'linha')::int, 'v', g.cod, 'aviso', format('O hodômetro que já estava no sistema (%s km) não combina com a planilha. Se ele estiver errado, anule a leitura e importe de novo.', frota.numero(ka.x))); end if;
    if ha.x is not null and not ok_h[1] then ok_h := array_fill(false, array[n + 1]); av := av || jsonb_build_object('linha', (L[1]->>'linha')::int, 'v', g.cod, 'aviso', format('O horímetro que já estava no sistema (%s h) não combina com a planilha. Se ele estiver errado, anule a leitura e importe de novo.', frota.numero(ha.x))); end if;
    km_ant := ka.x;
    for i in 1..n loop
      x := L[i]; seq := seq + 1; dt := ts[i]; dif := x->>'produto' = 'arla'; km := case when ok_k[i + 1] then ks[i] end; h := case when ok_h[i + 1] then hs[i] end;
      -- tanque cheio: hodômetro bom, que andou, e volume que não é só um complemento. Abastecimento em partes conta na última
      j := i + 1; while j <= n and L[j]->>'produto' = 'arla' loop j := j + 1; end loop;
      ch := km is not null and not dif and (km_ant is null or km - km_ant > 2 or i > 1 and ks[i - 1] >= km - 2 and dt - ts[i - 1] < interval '3 hours') and ((x->>'litros')::numeric >= 15 or i > 1 and dt - ts[i - 1] < interval '3 hours') and not (j <= n and ts[j] - dt < interval '3 hours' and ks[j] - km between 0 and 2);
      mot := concat_ws(' e ', case when ks[i] is not null and km is null then frota.numero(ks[i]) || ' km' end, case when hs[i] is not null and h is null then frota.numero(hs[i]) || ' h' end); if km is not null then km_ant := km; end if;
      a := null; select * into a from frota.abastecimentos z where z.documento = x->>'doc' and z.data_hora = dt and z.id_veiculo = v order by z.anulado_em is not null limit 1;
      if a.id_abastecimento is not null and (a.anulado_em is not null or a.id_leitura is not null or km is null and h is null) then rep := rep + 1; continue; end if;
      lr := null; t := null;
      if km is not null or h is not null then begin lr := frota.ler_painel(v, km, h, 'abastecimento', dt); com := com + 1; exception when sqlstate 'FR001' then t := sqlerrm; mot := concat_ws(' e ', frota.numero(ks[i]) || ' km', frota.numero(hs[i]) || ' h'); ch := false; end; end if;
      lid := jsonb_strip_nulls(jsonb_build_object('km', x->'km', 'h', x->'h', 'frentista', x->'frentista', 'fora', nullif(mot, '')));
      if mot <> '' then av := av || jsonb_build_object('linha', (x->>'linha')::int, 'v', g.cod, 'aviso', mot || coalesce(' não aceito: ' || t, ' não combina com as outras leituras e ficou de fora')); end if;
      if a.id_abastecimento is not null then
        rep := rep + 1; if lr.id_leitura is not null then update frota.abastecimentos z set id_leitura = lr.id_leitura, tanque_cheio = ch, lido = lid where z.id_abastecimento = a.id_abastecimento; end if;
      else
        insert into frota.abastecimentos (id_abastecimento, id_veiculo, id_leitura, data_hora, data, tipo, documento, litros_diesel, preco_diesel, litros_arla, preco_arla, tanque_cheio, lido)
          values (op || '-' || seq, v, lr.id_leitura, dt, frota.dia(dt), 'Interno', x->>'doc', case when dif then 0 else (x->>'litros')::numeric end, coalesce((select p.medio from pneus.est_produtos p join frota.parametros q on q.nome = 'tanque' and q.valor->>'diesel' = p.id), 0),
            case when dif then (x->>'litros')::numeric else 0 end, coalesce((select p.medio from pneus.est_produtos p join frota.parametros q on q.nome = 'tanque' and q.valor->>'arla' = p.id), 0), ch, lid) returning * into a;
        perform frota.baixa_tanque(a.id_abastecimento, 'diesel', a.litros_diesel, v, a.data), frota.baixa_tanque(a.id_abastecimento, 'arla', a.litros_arla, v, a.data);
        update frota.abast_avulsos z set anulado_em = clock_timestamp(), anulado_motivo = 'Passou para o veículo cadastrado' where z.codigo = g.cod and z.documento = x->>'doc' and z.data_hora = dt and z.anulado_em is null;
        ok := ok + 1; lit := lit + (x->>'litros')::numeric;
      end if;
    end loop;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object('codigo', y.codigo, 'n', y.n, 'l', y.l) order by y.codigo), '[]') into sem from (select z.codigo, count(*) n, sum(z.litros_diesel + z.litros_arla) l from frota.abast_avulsos z where z.anulado_em is null and not exists (select from frota.abast_itens i where i.codigo = z.codigo) group by 1) y;
  return jsonb_build_object('ok_linhas', ok, 'novos', ok, 'repetidos', rep, 'leituras', com, 'litros', lit, 'avisos', av, 'sem_cadastro', sem, 'erros', er);
end $$;

-- cada linha vale sozinha: a que tem erro fica de fora e volta com o motivo
create or replace function frota.importa(op text, tipo text, linhas jsonb, em timestamptz) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare x jsonb; k int; p text; v text; r jsonb; er jsonb := '[]'; ok int := 0; novo int := 0; c text; co text; dt timestamptz; km numeric; ps frota.veiculo_posicoes_layout; pn frota.pneus; nova boolean;
begin
  if tipo = 'bomba' then return frota.importa_bomba(op, linhas); end if;
  if tipo not in ('veiculos', 'pneus', 'abastecimentos') then perform frota.falha('Tipo de planilha desconhecido.'); end if;
  for x, k in select y.l, y.o from jsonb_array_elements(linhas) with ordinality y(l, o) order by case when tipo = 'abastecimentos' then y.l->>'data_hora' end, y.o loop
    begin
      nova := true;
      if nullif(x->>'veiculo', '') is not null then
        select z.id_veiculo into v from frota.veiculos z where z.ativo and (frota.norma(z.placa) = frota.norma(x->>'veiculo') or frota.norma(z.prefixo) = frota.norma(x->>'veiculo')) order by frota.norma(z.placa) = frota.norma(x->>'veiculo') desc nulls last limit 1; if not found then perform frota.falha(format('Veículo %s não está cadastrado.', x->>'veiculo')); end if; else v := null; end if;
      if nullif(x->>'centro', '') is not null then x := x || jsonb_build_object('id_centro', (select z.id from pneus.est_centros z where pneus.est_chave(z.nome) = pneus.est_chave(x->>'centro') limit 1)); if x->>'id_centro' is null then perform frota.falha(format('Centro de custo %s não está cadastrado.', x->>'centro')); end if; end if;
      if nullif(x->>'fornecedor', '') is not null then x := x || jsonb_build_object('id_fornecedor', (select z.id from pneus.est_fornecedores z where pneus.est_chave(z.empresa) = pneus.est_chave(x->>'fornecedor') limit 1)); if x->>'id_fornecedor' is null then perform frota.falha(format('Fornecedor %s não está cadastrado.', x->>'fornecedor')); end if; end if;
      if tipo = 'veiculos' then
        select z.id_veiculo into v from frota.veiculos z where frota.norma(z.placa) = frota.norma(x->>'placa') or frota.norma(z.prefixo) = frota.norma(x->>'prefixo') order by frota.norma(z.placa) = frota.norma(x->>'placa') desc nulls last limit 1;
        nova := v is null; if nova then x := jsonb_build_object('eixos', '4x2') || x; if frota.norma(x->>'prefixo') is null then x := x || jsonb_build_object('prefixo', x->>'placa'); end if; end if;
        perform frota.executa(op || '-' || k, 'veiculo', x || jsonb_build_object('id', coalesce(v, frota.novo_id())), em);
      elsif tipo = 'pneus' then
        if frota.norma(x->>'numero_fogo') is null then perform frota.falha('Informe o número de fogo.'); end if; if x->>'medida' is null or x->>'marca' is null then perform frota.falha('Informe marca e medida.'); end if;
        p := frota.cadastrar_pneu(jsonb_strip_nulls(x - 'veiculo' - 'posicao' - 'sulco' - 'psi')); select * into pn from frota.pneus z where z.id_pneu = p;
        if v is not null then
          if x->>'posicao' is null then perform frota.falha('Informe a posição do pneu no veículo.'); end if;
          select * into ps from frota.veiculo_posicoes_layout z where z.id_veiculo = v and upper(z.posicao) = upper(x->>'posicao'); if not found then perform frota.falha(format('O veículo não tem a posição %s. Ele tem: %s.', x->>'posicao', (select string_agg(z.posicao, ', ' order by z.eixo = 0, z.ordem) from frota.veiculo_posicoes_layout z where z.id_veiculo = v))); end if;
          if exists (select from frota.pneu_movimentacoes z where z.id_veiculo = v and z.posicao = ps.posicao and z.data_saida is null) then perform frota.falha(format('A posição %s já tem pneu montado.', ps.posicao)); end if;
          select z.km_total into km from frota.vw_contador_atual z where z.id_veiculo = v; if km is null then perform frota.falha('Lance o hodômetro do veículo antes de montar pneus nele.'); end if;
          insert into frota.pneu_movimentacoes (lote, id_pneu, vida, tipo, id_veiculo, posicao, data_entrada, km_entrada, roda) values (op, p, pn.vida_atual, 'Implantação', v, ps.posicao, em, km, ps.funcao <> 'Estepe');
          perform frota.por_status(p, 'Em Uso (Rodando)'); end if;
        if (x->>'sulco')::numeric is not null then insert into frota.pneu_inspecoes_sulco (id_pneu, vida, data_hora, centro_interno, origem, observacao) values (p, pn.vida_atual, em, (x->>'sulco')::numeric, 'implantacao', 'Medição única da planilha'); end if;
        if v is not null and (x->>'psi')::numeric is not null then insert into frota.pneu_calibracoes (id_pneu, id_veiculo, posicao, data_hora, psi_encontrada, observacao) values (p, v, ps.posicao, em, (x->>'psi')::numeric, 'Medição da planilha'); end if;
      else
        if v is null then perform frota.falha('Informe o veículo.'); end if; dt := (x->>'data_hora')::timestamptz; if dt is null then perform frota.falha('Informe a data.'); end if; if dt > clock_timestamp() + interval '5 minutes' then perform frota.falha('A data está no futuro.'); end if;
        if nullif(x->>'motorista', '') is not null then x := x || jsonb_build_object('id_motorista', (select z.id from pneus.est_colaboradores z where z.matricula = trim(x->>'motorista') or pneus.est_chave(z.nome) = pneus.est_chave(x->>'motorista') limit 1)); if x->>'id_motorista' is null then perform frota.falha(format('Motorista %s não está cadastrado.', x->>'motorista')); end if; end if;
        perform frota.executa_gestao(op || '-' || k, 'abastecer', x - 'data_hora' || jsonb_build_object('id_veiculo', v), dt);
      end if;
      ok := ok + 1; if nova then novo := novo + 1; end if;
    exception
      when sqlstate 'FR001' then er := er || jsonb_build_object('linha', coalesce((x->>'linha')::int, k), 'erro', sqlerrm);
      when integrity_constraint_violation or data_exception then get stacked diagnostics c = constraint_name, co = column_name; er := er || jsonb_build_object('linha', coalesce((x->>'linha')::int, k), 'erro', frota.traduz(sqlstate, c, co));
    end;
  end loop;
  return jsonb_build_object('ok_linhas', ok, 'novos', novo, 'erros', er);
end $$;

revoke all on all tables in schema frota from public; revoke all on all functions in schema frota from public;
do $$ begin revoke all on all tables in schema frota from anon, authenticated; revoke all on all functions in schema frota from anon, authenticated; exception when undefined_object then null; end $$;

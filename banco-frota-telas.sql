-- Manutenção diesel: funções que as telas chamam. Executar depois de banco-frota-regras.sql. Pode ser executado mais de uma vez.
-- frota_ler: retrato do que o perfil pode ver. frota_ver: detalhe de um registro. frota_fazer: toda gravação. frota_sessao: troca de pessoa no aparelho compartilhado.

create or replace function frota.liga(n text) returns boolean language sql stable set search_path = '' as $$ select coalesce((select valor = 'true' from frota.parametros where nome = n), false) $$;
create or replace function frota.ve_custo() returns boolean language sql stable set search_path = '' as $$ select frota.sou(array['Gestor / Engenheiro de Frota', 'PCM']) $$;

-- ===== Ponte com a Borracharia =====
-- O cadastro de veículos é um só e fica na Borracharia (pneus.docs). Cada veículo gravado lá chega aqui na hora (frota.recebe).
-- Daqui para lá voltam só o hodômetro e o horímetro (frota.espelha). Pneus ficam só na Borracharia.
drop trigger if exists frota_em_uso on pneus.docs;
drop trigger if exists y_espelha on frota.veiculos; drop trigger if exists y_espelha on frota.veiculo_posicoes_layout; drop trigger if exists y_espelha on frota.pneu_parametros_modelo;
do $$ declare t text; begin
  foreach t in array array['pneus', 'pneu_vidas', 'pneu_movimentacoes', 'pneu_inspecoes_sulco', 'pneu_calibracoes', 'pneu_consertos', 'pneu_recapagens_itens', 'pneu_sucateamentos'] loop execute format('drop trigger if exists y_espelha on frota.%I', t); end loop;
end $$;
drop function if exists frota.tg_docs(), frota.acompanha(), frota.espelha_tudo(), frota.tg_limites(), frota.espelha_limites(), frota.tg_espelha_pneu(), frota.espelha_pneu(text), frota.km_pneu_em(text, timestamptz), frota.posicao_antiga(text, text), frota.psi_veiculo(text, boolean);
alter table frota.contadores_leitura drop constraint if exists contadores_leitura_origem_check;
alter table frota.contadores_leitura add constraint contadores_leitura_origem_check check (origem in ('manual', 'os', 'abastecimento', 'checklist', 'pneu', 'calibracao', 'sulco', 'lavagem', 'implantacao', 'troca_painel', 'borracharia'));

drop function if exists frota.espelha(text);
create or replace function frota.espelha(v text, horas boolean) returns void language plpgsql security definer set search_path = '' as $$
declare a jsonb; k record; lg jsonb;
begin
  if frota.eu('migrando') = '1' or frota.eu('ponte') = '1' then return; end if;
  select d.dados into a from pneus.docs d where d.colecao = 'veiculos' and d.id = v; if a is null then return; end if;
  select * into k from frota.vw_contador_atual y where y.id_veiculo = v; if not horas then k.horimetro_h := null; end if;
  if (k.odometro_km is null or (a->>'odo')::numeric is not distinct from k.odometro_km) and (k.horimetro_h is null or (a->>'hor')::numeric is not distinct from k.horimetro_h) then return; end if;
  lg := case when jsonb_typeof(a->'log') = 'array' then a->'log' else '[]' end;
  if k.odometro_km is not null then lg := coalesce((select jsonb_agg(e order by e->>'d') from (select e from jsonb_array_elements(lg) e where e->>'d' < frota.dia(k.km_em)::text order by e->>'d' desc limit 119) z), '[]') || jsonb_build_object('d', frota.dia(k.km_em), 'odo', trim_scale(k.odometro_km)); end if;
  perform set_config('frota.ponte', '1', true);
  update pneus.docs d set dados = a || jsonb_strip_nulls(jsonb_build_object('odo', trim_scale(k.odometro_km), 'hor', trim_scale(k.horimetro_h))) || jsonb_build_object('log', lg), alterado = clock_timestamp() where d.colecao = 'veiculos' and d.id = v;
  perform set_config('frota.ponte', '', true);
end $$;
create or replace function frota.tg_espelha() returns trigger language plpgsql security definer set search_path = '' as $$ begin perform frota.espelha(new.id_veiculo, new.horimetro_h is not null); return null; end $$;
create or replace trigger y_espelha after insert or update on frota.contadores_leitura for each row execute function frota.tg_espelha();

create or replace function frota.recebe(v text, antes jsonb default null) returns void language plpgsql security definer set search_path = '' as $$
declare d jsonb; f jsonb; x frota.veiculos; tem boolean; pre text; pl text; ch text; re text; ex text; est int; a1 int; a2 int; lg jsonb; e jsonb; dt date;
begin
  select y.dados into d from pneus.docs y where y.colecao = 'veiculos' and y.id = v; select * into x from frota.veiculos y where y.id_veiculo = v for update; tem := found;
  perform set_config('frota.ponte', '1', true);
  if d is null then -- excluído lá: sai das listas daqui, o histórico fica, e prefixo e placa ficam livres para outro cadastro
    if tem and x.ativo then update frota.veiculos y set ativo = false, inativo_motivo = 'Excluído na Borracharia', prefixo = x.prefixo || ' (excluído ' || right(v, 6) || ')', placa = null, chassi = null, renavam = null,
      outros = x.outros || jsonb_strip_nulls(jsonb_build_object('placa', x.placa, 'chassi', x.chassi, 'renavam', x.renavam)) where y.id_veiculo = v; end if;
    perform set_config('frota.ponte', '', true); return;
  end if;
  f := case when jsonb_typeof(d->'ficha') = 'object' then d->'ficha' else '{}' end; est := least(4, greatest(0, coalesce((d->>'estepes')::int, 0)));
  pl := nullif(trim(d->>'placa'), ''); ch := nullif(trim(f->>'chassi'), ''); re := nullif(trim(f->>'renavam'), ''); pre := coalesce(nullif(trim(d->>'frota'), ''), pl, v);
  -- repetidos entram mesmo assim, para nenhum veículo ficar de fora
  if exists (select from frota.veiculos y where y.id_veiculo <> v and frota.norma(y.placa) = frota.norma(pl)) then pl := null; end if;
  if exists (select from frota.veiculos y where y.id_veiculo <> v and frota.norma(y.chassi) = frota.norma(ch)) then ch := null; end if;
  if exists (select from frota.veiculos y where y.id_veiculo <> v and frota.norma(y.renavam) = frota.norma(re)) then re := null; end if;
  if exists (select from frota.veiculos y where y.id_veiculo <> v and frota.norma(y.prefixo) = frota.norma(pre)) then pre := pre || ' (' || coalesce(pl, right(v, 6)) || ')'; end if;
  a1 := substring(d->>'ano' from '^\d{4}')::int; a2 := coalesce(substring(d->>'ano' from '/(\d{4})')::int, a1); if a1 not between 1950 and 2100 or a2 not between 1950 and 2100 then a1 := null; a2 := null; end if;
  ex := case d->>'layout' when 'leve' then '4x2 simples' when 'toco' then '4x2' when 'truck' then '6x2' when 'bitruck' then '8x2' when 'semi2' then 'Implemento 2 eixos' when 'semi3' then 'Implemento 3 eixos' else '6x2' end;
  if tem and (ex = '6x2' and x.eixos = '6x4' or ex = '8x2' and x.eixos = '8x4') then ex := x.eixos; end if; -- a tração é detalhe da ficha de manutenção
  if not tem then
    insert into frota.veiculos (id_veiculo, prefixo, placa, chassi, renavam, marca, modelo, ano_fabricacao, ano_modelo, tipo, categoria, eixos, unidade, motor_numero, outros)
    values (v, pre, pl, ch, re, nullif(d->>'marca', ''), nullif(d->>'modelo', ''), a1, a2, nullif(d->>'tipo', ''),
      case when d->>'layout' like 'semi%' then 'Implemento' when d->>'tipo' = 'Cavalo mecânico' then 'Cavalo mecânico' when f->>'pbt' ~ '^\d+(\.\d+)?$' then case when (f->>'pbt')::numeric < 15 then 'Leve' when (f->>'pbt')::numeric < 17 then 'Semipesado' else 'Pesado' end end,
      ex, nullif(d->>'unid', ''), nullif(f->>'motor', ''), jsonb_strip_nulls(f - 'chassi' - 'renavam' - 'motor' || jsonb_build_object('estepes', est)));
  else
    update frota.veiculos y set prefixo = pre, placa = pl, chassi = ch, renavam = re, marca = nullif(d->>'marca', ''), modelo = nullif(d->>'modelo', ''), ano_fabricacao = a1, ano_modelo = a2, tipo = nullif(d->>'tipo', ''), eixos = ex, unidade = nullif(d->>'unid', ''),
      motor_numero = coalesce(nullif(f->>'motor', ''), y.motor_numero), outros = y.outros || jsonb_strip_nulls(f - 'chassi' - 'renavam' - 'motor') || jsonb_build_object('estepes', est), ativo = true, inativo_motivo = null
    where y.id_veiculo = v and (y.prefixo, y.placa, y.chassi, y.renavam, y.marca, y.modelo, y.ano_fabricacao, y.ano_modelo, y.tipo, y.eixos, y.unidade, y.ativo, y.motor_numero, y.outros) is distinct from
      (pre, pl, ch, re, nullif(d->>'marca', ''), nullif(d->>'modelo', ''), a1, a2, nullif(d->>'tipo', ''), ex, nullif(d->>'unid', ''), true, coalesce(nullif(f->>'motor', ''), y.motor_numero), y.outros || jsonb_strip_nulls(f - 'chassi' - 'renavam' - 'motor') || jsonb_build_object('estepes', est));
  end if;
  if d ? 'cc' then update frota.veiculos y set id_centro = (select z.id from pneus.est_centros z where z.id = d->>'cc') where y.id_veiculo = v and y.id_centro is distinct from (select z.id from pneus.est_centros z where z.id = d->>'cc'); end if;
  lg := case when jsonb_typeof(d->'log') = 'array' then d->'log' else '[]' end;
  if lg = '[]' and (d->>'odo')::numeric is distinct from (select k.odometro_km from frota.vw_contador_atual k where k.id_veiculo = v) and d->>'odo' is not null then lg := jsonb_build_array(jsonb_build_object('d', pneus.est_hoje(), 'odo', d->'odo')); end if;
  -- hodômetro corrigido ou desfeito lá: as leituras maiores daquele dia, vindas de lá, deixam de valer aqui
  perform set_config('frota.interno', '1', true);
  update frota.contadores_leitura c set anulada_em = clock_timestamp(), anulada_motivo = 'Corrigido na Borracharia' from jsonb_array_elements(case when jsonb_typeof(antes->'log') = 'array' then antes->'log' else '[]' end) o
    where c.id_veiculo = v and c.anulada_em is null and c.origem in ('borracharia', 'implantacao') and frota.dia(c.data_hora)::text = o->>'d'
      and c.odometro_km > coalesce((select max((n->>'odo')::numeric) from jsonb_array_elements(lg) n where n->>'d' = o->>'d'), (d->>'odo')::numeric);
  perform set_config('frota.interno', '', true);
  for e in select y from jsonb_array_elements(lg) y where y->>'d' is not null and y->>'odo' is not null and not coalesce(antes->'log', '[]') @> jsonb_build_array(y) order by y->>'d', (y->>'odo')::numeric loop
    dt := (e->>'d')::date;
    if not exists (select from frota.contadores_leitura c where c.id_veiculo = v and c.anulada_em is null and frota.dia(c.data_hora) = dt and c.odometro_km = (e->>'odo')::numeric) then
      begin insert into frota.contadores_leitura (id_veiculo, data_hora, odometro_km, origem, justificativa) values (v, case when dt >= pneus.est_hoje() then clock_timestamp() else (dt + time '12:00') at time zone 'America/Sao_Paulo' end, (e->>'odo')::numeric, 'borracharia', 'Lançado na Borracharia');
      exception when others then insert into frota.audit_log (usuario, entidade, id_registro, acao, valor_novo, justificativa) values ('Borracharia', 'contadores_leitura', v, 'editar', e, 'Leitura da Borracharia não aceita: ' || sqlerrm); end;
    end if;
  end loop;
  perform set_config('frota.ponte', '', true); perform frota.espelha(v, false); -- se aqui já havia km maior, ele vale nos dois lados
end $$;
create or replace function frota.tg_recebe() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.colecao <> 'veiculos' or frota.eu('ponte') = '1' then return null; end if;
  begin perform frota.recebe(new.id, case when tg_op = 'UPDATE' then old.dados end);
  exception when others then -- o cadastro nunca se perde por causa desta cópia; a falha fica na auditoria
    perform set_config('frota.ponte', '', true); perform set_config('frota.interno', '', true);
    insert into frota.audit_log (usuario, entidade, id_registro, acao, justificativa) values ('Borracharia', 'veiculos', new.id, 'editar', 'Veículo não atualizado em Manutenção: ' || sqlerrm); end;
  return null;
end $$;
create or replace trigger frota_recebe after insert or update on pneus.docs for each row execute function frota.tg_recebe();
create or replace function frota.tg_lavagem() returns trigger language plpgsql security definer set search_path = '' as $$
declare k numeric := new.km; -- o km da lavagem já chegou pelo cadastro do veículo; aqui entra o horímetro
begin
  if new.situacao <> 'concluida' or old.situacao = 'concluida' and new.horimetro is not distinct from old.horimetro then return null; end if;
  begin
    if old.situacao = 'concluida' then
      perform set_config('frota.interno', '1', true);
      update frota.contadores_leitura c set anulada_em = clock_timestamp(), anulada_motivo = 'Corrigido em Lavagens' where c.id_veiculo = new.veiculo and c.origem = 'lavagem' and c.anulada_em is null and c.horimetro_h = old.horimetro and frota.dia(c.data_hora) = old.data;
      perform set_config('frota.interno', '', true); k := null;
    elsif exists (select from frota.contadores_leitura c where c.id_veiculo = new.veiculo and c.anulada_em is null and c.odometro_km = new.km and frota.dia(c.data_hora) = new.data) then k := null; end if;
    if k is not null or new.horimetro is not null then perform frota.ler_painel(new.veiculo, k, new.horimetro, 'lavagem', least(clock_timestamp(), (new.data + new.fim) at time zone 'America/Sao_Paulo'), new.justificativa); end if;
  exception when others then -- a lavagem não se perde por causa do contador; a recusa fica registrada
    perform set_config('frota.interno', '', true);
    insert into frota.audit_log (usuario, entidade, id_registro, acao, valor_novo, justificativa) values (coalesce(new.concluido_por, 'Lavagem'), 'contadores_leitura', new.veiculo, 'editar', jsonb_build_object('km', new.km, 'horimetro', new.horimetro), 'Leitura da lavagem não aceita: ' || sqlerrm); end;
  return null;
end $$;
create or replace trigger frota_leitura after update on pneus.lavagens for each row execute function frota.tg_lavagem();

-- ===== Leitura =====
create or replace function public.frota_ler(chave text, versao text default null) returns jsonb language plpgsql security definer set search_path = '' set statement_timeout = '18s' as $$
declare u frota.usuarios_perfis; v text; h text := pneus.est_hoje()::text; c boolean; doc boolean; mot boolean; r jsonb;
begin
  u := frota.entrar(chave);
  update frota.parametros x set valor = to_jsonb(h) where x.nome = 'vencimentos_em' and x.valor <> to_jsonb(h); if found then perform frota.verificar_vencimentos(); end if;
  v := concat_ws('.', (select max(a.id) from frota.audit_log a), (select max(m.n) from pneus.est_movimentos m), h, u.id_usuario, md5(u.perfil || u.alterado));
  if v = versao then return jsonb_build_object('igual', true); end if;
  c := frota.ve_custo(); doc := c; mot := u.perfil = 'Motorista';
  r := jsonb_build_object('v', v, 'eu', jsonb_build_object('id', u.id_usuario, 'nome', u.nome, 'perfil', u.perfil, 'pin', u.pin_resumo is not null), 'demo', frota.liga('demonstracao'), 'hoje', h, 'custo', c,
    'par', (select jsonb_object_agg(p.nome, p.valor) from frota.parametros p where p.nome not in ('vencimentos_em', 'em_uso_desde')),
    'veiculos', coalesce((select jsonb_agg((case when doc then to_jsonb(x) else to_jsonb(x) - 'chassi' - 'renavam' - 'outros' - 'motor_numero' end) - 'criado_em' - 'alterado' || jsonb_build_object('estepes', coalesce((x.outros->>'estepes')::int, 0), 'km', k.odometro_km, 'km_total', k.km_total, 'km_em', k.km_em, 'h', k.horimetro_h, 'h_total', k.h_total, 'h_em', k.h_em) order by x.prefixo)
      from frota.veiculos x join frota.vw_contador_atual k using (id_veiculo) where x.ativo), '[]'),
    'checks', coalesce((select jsonb_agg(jsonb_build_object('id_veiculo', x.id_veiculo, 'momento', x.momento, 'em', x.data_hora, 'ruim', x.critico_reprovado) order by x.data_hora) from frota.checklists_diarios x where x.data_hora > clock_timestamp() - interval '36 hours'), '[]'),
    'pessoas', coalesce((select jsonb_agg(jsonb_build_object('id', x.id_usuario, 'nome', x.nome, 'perfil', x.perfil, 'pin', x.pin_resumo is not null) order by x.nome) from frota.usuarios_perfis x where x.ativo), '[]'),
    'os', coalesce((select jsonb_agg(jsonb_build_object('id', o.id_os, 'numero', o.numero, 'v', o.id_veiculo, 'tipo', o.tipo, 'status', o.status, 'status_em', o.status_em, 'pri', o.prioridade, 'origem', o.origem, 'sug', o.sugestao, 'desc', o.descricao, 'em', o.aberta_em, 'para', o.para_veiculo, 'pini', o.parada_inicio, 'hh', o.hh_estimado, 'fim', o.concluida_em, 'ocorr', jsonb_array_length(o.ocorrencias),
        'tec', (select jsonb_agg(distinct m.id_tecnico) from frota.os_mao_obra m where m.id_os = o.id_os), 'pecas', (select count(*) from frota.os_itens_pecas i where i.id_os = o.id_os and i.status = 'Solicitada')) order by o.aberta_em desc)
      from frota.os o where (o.status not in ('Encerrada', 'Cancelada') or o.status_em > clock_timestamp() - interval '60 days') and (not mot or o.id_solicitante = u.id_usuario)), '[]'));
  r := r || jsonb_build_object('fornecedores', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nome', x.empresa, 'tipos', x.tipos) order by x.empresa) from pneus.est_fornecedores x where x.ativo and (not mot or 'Posto' = any (x.tipos))), '[]'));
  if mot then return r; end if;
  return r || jsonb_build_object(
    'posicoes', coalesce((select jsonb_agg(jsonb_build_object('v', l.id_veiculo, 'p', l.posicao, 'e', l.eixo, 'l', l.lado, 'r', l.rodado, 'f', l.funcao, 'g', l.geminado, 'o', l.ordem, 'psi', l.psi_alvo) order by l.id_veiculo, l.eixo = 0, l.ordem) from frota.veiculo_posicoes_layout l join frota.veiculos x using (id_veiculo) where x.ativo), '[]'),
    'pneus', coalesce((select jsonb_agg(jsonb_build_object('id', p.id_pneu, 'lote', case when p.status = 'Em Recapagem' then (select i.id_lote from frota.pneu_recapagens_itens i where i.id_pneu = p.id_pneu and i.resultado is null limit 1) end, 'fogo', p.numero_fogo, 'qr', p.qr_code, 'marca', p.marca, 'modelo', p.modelo, 'medida', p.medida, 'desenho', coalesce(z.desenho, p.desenho), 'banda', z.marca_banda, 'dot', p.dot, 'aq', p.aquisicao, 'vida', p.vida_atual, 'status', p.status, 'unidade', p.unidade, 'v', k.id_veiculo, 'pos', k.posicao, 'desde', m.data_entrada, 'km_pos', k.km_parcial_posicao, 'km_vida', k.km_parcial_vida, 'km_total', k.km_total_carcaca,
        's0', z.sulco_inicial, 'par', g.id_parametro, 'alvo', case when k.id_veiculo is not null then frota.alvo_psi(k.id_veiculo, k.posicao, p.id_pneu) end,
        'sulco', (select jsonb_build_object('m', s.menor, 'em', s.data_hora, 'p', jsonb_build_array(s.ombro_interno, s.centro_interno, s.centro_externo, s.ombro_externo), 'd', s.desgaste) from frota.pneu_inspecoes_sulco s where s.id_pneu = p.id_pneu and s.vida = p.vida_atual order by s.data_hora desc limit 1),
        'psi', (select jsonb_build_object('e', y.psi_encontrada, 'a', y.psi_ajustada, 'alvo', y.psi_alvo, 'dv', y.desvio_pct, 'em', y.data_hora) from frota.pneu_calibracoes y where y.id_pneu = p.id_pneu and y.id_veiculo = k.id_veiculo order by y.data_hora desc limit 1),
        'consertos', (select count(*) from frota.pneu_consertos y where y.id_pneu = p.id_pneu)) order by p.numero_fogo)
      from frota.pneus p join frota.vw_pneu_km k using (id_pneu) left join frota.pneu_vidas z on z.id_pneu = p.id_pneu and z.vida = p.vida_atual left join frota.pneu_movimentacoes m on m.id_movimentacao = k.id_movimentacao cross join lateral frota.regra_pneu(p) g where p.ativo), '[]'),
    'par_pneu', (select jsonb_agg(to_jsonb(x)) from frota.pneu_parametros_modelo x), 'calib', coalesce((select jsonb_agg(to_jsonb(x) - 'prefixo') from frota.vw_calibracao x), '[]'),
    'prev', coalesce((select jsonb_agg(to_jsonb(x) - '{nome,prefixo,medidas,vencida,proxima,km_total,h_total,aviso_km,aviso_h}'::text[]) from frota.vw_preventivas x), '[]'), 'planos', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em' order by x.nome) from frota.planos_preventiva x where x.ativo), '[]'),
    'docs', case when doc then coalesce((select jsonb_agg(to_jsonb(x) order by x.vencimento) from frota.veiculo_documentos x where x.ativo), '[]') else '[]' end,
    'laudos', coalesce((select jsonb_agg(to_jsonb(x) order by x.data desc) from (select * from frota.laudos_preditiva y order by y.data desc limit 200) x), '[]'),
    'falhas', (select jsonb_agg(jsonb_build_array(x.id_falha, x.id_pai, x.nivel, x.nome) order by x.nivel, x.nome) from frota.arvore_falhas x where x.ativo),
    'motoristas', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nome', x.nome) order by x.nome) from pneus.est_colaboradores x where x.ativo and (pneus.est_chave(x.funcao) like '%motorista%' or exists (select from frota.usuarios_perfis y where y.id_colaborador = x.id and y.perfil = 'Motorista'))), '[]'), 'centros', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nome', x.nome) order by x.nome) from pneus.est_centros x where x.ativo), '[]'),
    'locais', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nome', x.local) order by x.local) from pneus.est_locais x where x.ativo), '[]'), 'setores', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nome', x.setor) order by x.setor) from pneus.est_clientes x where x.ativo), '[]'),
    'produtos', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'cod', x.codigo, 'nome', x.nome, 'un', x.unidade, 'saldo', x.saldo) order by x.nome) from pneus.est_produtos x where x.ativo), '[]'),
    'pecas', coalesce((select jsonb_agg(jsonb_build_object('id', i.id_item, 'os', i.id_os, 'prod', i.id_produto, 'q', i.quantidade, 'em', i.criado_em) order by i.criado_em) from frota.os_itens_pecas i where i.status = 'Solicitada'), '[]'),
    'itens_abast', coalesce((select jsonb_agg(jsonb_build_object('codigo', x.codigo, 'nome', x.nome) order by x.nome) from frota.abast_itens x), '[]'),
    'req', coalesce((select jsonb_agg(jsonb_build_object('id', x.id_requisicao, 'prod', x.id_produto, 'q', x.quantidade, 'motivo', x.motivo, 'os', x.id_os, 'status', x.status, 'em', x.criado_em) order by x.criado_em) from frota.requisicoes_compra x where x.status in ('Aberta', 'Em compra')), '[]'),
    'mo', coalesce((select jsonb_agg(jsonb_build_object('id', x.id_apontamento, 'os', x.id_os, 'tec', x.id_tecnico, 'ini', x.inicio)) from frota.os_mao_obra x where x.fim is null), '[]'),
    'sucatas', coalesce((select jsonb_agg((case when c then to_jsonb(x) else to_jsonb(x) - 'prejuizo_borracha' - 'prejuizo_carcaca' - 'prejuizo_total' end)) from frota.pneu_sucateamentos x where x.status = 'Aguardando aprovação'), '[]'),
    'lotes', coalesce((select jsonb_agg(jsonb_build_object('id', x.id_lote, 'numero', x.numero, 'forn', x.id_fornecedor, 'envio', x.data_envio, 'prev', x.previsao_retorno, 'n', (select count(*) from frota.pneu_recapagens_itens i where i.id_lote = x.id_lote and i.resultado is null))) from frota.pneu_recapagens_lotes x where x.status <> 'Concluído'), '[]'));
exception when sqlstate 'FR001' then return jsonb_build_object('erro', sqlerrm, 'acesso', false); end $$;

create or replace function public.frota_ver(chave text, o_que text, id text default null, antes bigint default null) returns jsonb language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare u frota.usuarios_perfis; c boolean; tira text[]; r jsonb; hist jsonb;
begin
  u := frota.entrar(chave); c := frota.ve_custo(); tira := case when c then '{}' else array['valor_hora', 'custo', 'custo_unitario', 'custo_total', 'valor', 'valor_compra', 'prejuizo_borracha', 'prejuizo_carcaca', 'prejuizo_total'] end;
  if u.perfil = 'Motorista' and o_que not in ('os', 'anexo', 'abastecimentos') then perform frota.falha('Seu perfil não permite ver este registro.'); end if;
  if o_que = 'os' then
    if u.perfil = 'Motorista' and not exists (select from frota.os x where x.id_os = id and x.id_solicitante = u.id_usuario) then perform frota.falha('Seu perfil não permite ver esta OS.'); end if;
    select to_jsonb(x) || jsonb_build_object('solicitante', (select y.nome from frota.usuarios_perfis y where y.id_usuario = x.id_solicitante),
      'itens', coalesce((select jsonb_agg(to_jsonb(i) order by i.grupo, i.critico desc, i.item) from frota.os_checklist_itens i where i.id_os = id), '[]'),
      'pecas', coalesce((select jsonb_agg(to_jsonb(i) - tira || jsonb_build_object('nome', p.nome, 'un', p.unidade, 'cod', p.codigo, 'saldo', p.saldo) order by i.criado_em) from frota.os_itens_pecas i join pneus.est_produtos p on p.id = i.id_produto where i.id_os = id), '[]'),
      'mo', coalesce((select jsonb_agg(to_jsonb(i) - tira || jsonb_build_object('nome', p.nome) order by i.inicio) from frota.os_mao_obra i join frota.usuarios_perfis p on p.id_usuario = i.id_tecnico where i.id_os = id), '[]'),
      'terceiros', coalesce((select jsonb_agg(to_jsonb(i) - tira || jsonb_build_object('nome', p.empresa) order by i.data) from frota.os_servicos_terceiros i join pneus.est_fornecedores p on p.id = i.id_fornecedor where i.id_os = id), '[]'),
      'passos', (select jsonb_agg(to_jsonb(i) || jsonb_build_object('nome', p.nome) order by i.em, i.id) from frota.os_transicoes i left join frota.usuarios_perfis p on p.id_usuario = i.id_usuario where i.id_os = id),
      'pneus', coalesce((select jsonb_agg(jsonb_build_object('fogo', p.numero_fogo, 'id', p.id_pneu, 'tipo', m.tipo, 'pos', m.posicao, 'em', m.data_entrada)) from frota.pneu_movimentacoes m join frota.pneus p using (id_pneu) where m.id_os = id), '[]'),
      'anexos', coalesce((select jsonb_agg(jsonb_build_object('id', a.id_anexo, 'nome', a.nome, 'tipo', a.tipo, 'em', a.criado_em)) from frota.anexos a where a.entidade = 'os' and a.id_registro = id or a.entidade = 'checklists_diarios' and a.id_registro in (select k.id_checklist from frota.checklists_diarios k where k.id_os = id)), '[]'),
      'garantias', coalesce((select jsonb_agg(to_jsonb(g) || jsonb_build_object('numero', (select y.numero from frota.os y where y.id_os = g.id_os))) from frota.garantia_vigente(x.id_veiculo) g), '[]')) into r from frota.os x where x.id_os = id;
  elsif o_que = 'veiculo' then
    r := jsonb_build_object('leituras', coalesce((select jsonb_agg(to_jsonb(x)) from (select * from frota.contadores_leitura y where y.id_veiculo = id order by y.data_hora desc, y.criado_em desc limit 80) x), '[]'),
      'os', coalesce((select jsonb_agg(jsonb_build_object('id', x.id_os, 'numero', x.numero, 'tipo', x.tipo, 'status', x.status, 'desc', x.descricao, 'em', x.aberta_em, 'fim', x.concluida_em)) from (select * from frota.os y where y.id_veiculo = id order by y.aberta_em desc limit 100) x), '[]'),
      'checks', coalesce((select jsonb_agg(to_jsonb(x)) from (select y.*, p.nome from frota.checklists_diarios y left join frota.usuarios_perfis p on p.id_usuario = y.id_usuario where y.id_veiculo = id order by y.data_hora desc limit 30) x), '[]'),
      'laudos', coalesce((select jsonb_agg(to_jsonb(x) order by x.data desc) from frota.laudos_preditiva x where x.id_veiculo = id), '[]'),
      'garantias', coalesce((select jsonb_agg(to_jsonb(g) || jsonb_build_object('numero', (select y.numero from frota.os y where y.id_os = g.id_os))) from frota.garantia_vigente(id) g), '[]'),
      'movs', coalesce((select jsonb_agg(to_jsonb(x)) from (select m.id_pneu, p.numero_fogo fogo, m.tipo, m.posicao, m.data_entrada, m.data_saida, m.destino, m.km_rodado, m.alertas from frota.pneu_movimentacoes m join frota.pneus p using (id_pneu) where m.id_veiculo = id order by coalesce(m.data_saida, m.data_entrada) desc limit 80) x), '[]'));
  elsif o_que = 'pneu' then
    select to_jsonb(x) - tira || jsonb_build_object('fornecedor', (select f.empresa from pneus.est_fornecedores f where f.id = x.id_fornecedor),
      'vidas', (select jsonb_agg(to_jsonb(z) - tira || jsonb_build_object('fornecedor', f.empresa, 'km', z.km_anterior + coalesce((select sum(m.km_rodado) from frota.pneu_movimentacoes m where m.id_pneu = id and m.vida = z.vida and m.data_saida is not null), 0) + case when z.vida = x.vida_atual then (select greatest(0, k.km_parcial_posicao) from frota.vw_pneu_km k where k.id_pneu = id) else 0 end) order by z.vida) from frota.pneu_vidas z left join pneus.est_fornecedores f on f.id = z.id_fornecedor where z.id_pneu = id),
      'movs', coalesce((select jsonb_agg(to_jsonb(m) || jsonb_build_object('prefixo', v.prefixo, 'numero', o.numero) order by m.data_entrada desc) from frota.pneu_movimentacoes m join frota.veiculos v using (id_veiculo) left join frota.os o on o.id_os = m.id_os where m.id_pneu = id), '[]'),
      'sulcos', coalesce((select jsonb_agg(to_jsonb(s) order by s.data_hora desc) from frota.pneu_inspecoes_sulco s where s.id_pneu = id), '[]'),
      'calibs', coalesce((select jsonb_agg(to_jsonb(y)) from (select * from frota.pneu_calibracoes s where s.id_pneu = id order by s.data_hora desc limit 60) y), '[]'),
      'consertos', coalesce((select jsonb_agg(to_jsonb(s) - tira order by s.data desc) from frota.pneu_consertos s where s.id_pneu = id), '[]'),
      'recapagens', coalesce((select jsonb_agg(to_jsonb(s) - tira || jsonb_build_object('numero', l.numero, 'envio', l.data_envio) order by l.data_envio desc) from frota.pneu_recapagens_itens s join frota.pneu_recapagens_lotes l using (id_lote) where s.id_pneu = id), '[]'),
      'sucata', (select jsonb_agg(to_jsonb(s) - tira) from frota.pneu_sucateamentos s where s.id_pneu = id),
      'anexos', coalesce((select jsonb_agg(jsonb_build_object('id', a.id_anexo, 'nome', a.nome, 'tipo', a.tipo, 'em', a.criado_em)) from frota.anexos a where a.entidade = 'pneus' and a.id_registro = id), '[]')) into r from frota.pneus x where x.id_pneu = id;
  elsif o_que = 'anexo' then select jsonb_build_object('imagem', 'data:' || a.tipo || ';base64,' || replace(encode(a.arquivo, 'base64'), E'\n', ''), 'caminho', a.caminho, 'tipo', a.tipo) into r from frota.anexos a where a.id_anexo = id and (u.perfil <> 'Motorista' or a.id_usuario = u.id_usuario);
  elsif o_que = 'auditoria' then
    perform frota.exige(array['Gestor / Engenheiro de Frota', 'PCM'], 'ver a auditoria');
    select jsonb_build_object('linhas', coalesce(jsonb_agg(to_jsonb(x)), '[]')) into r from (select * from frota.audit_log a where (antes is null or a.id < antes) and (coalesce(id, '') = '' or a.id_registro = id or a.entidade ilike '%' || id || '%' or a.usuario ilike '%' || id || '%' or a.valor_novo::text ilike '%' || id || '%') order by a.id desc limit 60) x;
  elsif o_que = 'usuarios' then
    perform frota.exige('{}', 'ver os acessos');
    r := jsonb_build_object('linhas', (select jsonb_agg(jsonb_build_object('id', x.id_usuario, 'nome', x.nome, 'perfil', x.perfil, 'ativo', x.ativo, 'pin', x.pin_resumo is not null, 'link', x.chave_resumo is not null, 'valor_hora', x.valor_hora, 'jornada', x.jornada_semanal, 'geral', x.id_usuario like 'link-%') order by x.ativo desc, x.nome) from frota.usuarios_perfis x));
  elsif o_que = 'colaborador' then
    perform frota.exige('{}', 'ver os colaboradores');
    r := jsonb_build_object('linhas', coalesce((select jsonb_agg(to_jsonb(y)) from (select x.id, x.nome, x.matricula, x.funcao from pneus.est_colaboradores x where x.ativo and length(trim(coalesce(id, ''))) >= 2 and (pneus.est_chave(x.nome) like '%' || pneus.est_chave(id) || '%' or x.matricula = trim(id)) and not exists (select from frota.usuarios_perfis p where p.id_colaborador = x.id) order by x.nome limit 8) y), '[]'));
  end if;
  if r is null then r := frota.ver_gestao(o_que, id, u); end if; -- banco-frota-gestao.sql
  if r is null then perform frota.falha('Registro não encontrado.'); end if;
  return r;
exception when sqlstate 'FR001' then return jsonb_build_object('erro', sqlerrm); end $$;

-- ===== Gravação =====
-- grava só os campos permitidos; texto vazio vira "não informado"
create or replace function frota.grava(t text, pk text, id text, d jsonb, campos text[]) returns text language plpgsql security definer set search_path = '' as $$
declare x jsonb; cols text; n int;
begin
  select jsonb_object_agg(e.key, case when e.value = '""' then 'null' else e.value end), string_agg(quote_ident(e.key), ', ') into x, cols from jsonb_each(d) e where e.key = any (campos);
  if x is null then perform frota.falha('Nada para gravar.'); end if;
  id := coalesce(id, frota.novo_id());
  execute format('update frota.%I x set (%s) = (select %s from jsonb_populate_record(null::frota.%I, $1)) where x.%I = $2', t, cols, cols, t, pk) using x, id; get diagnostics n = row_count;
  if n = 0 then execute format('insert into frota.%I (%I, %s) select $2, %s from jsonb_populate_record(null::frota.%I, $1)', t, pk, cols, cols, t) using x, id; end if;
  return id;
end $$;
create or replace function frota.guarda_foto(entidade text, reg text, img text, nome text default 'foto.jpg') returns text language plpgsql security definer set search_path = '' as $$
declare id text := frota.novo_id();
begin
  if img is null or img !~ '^data:image/(jpeg|png);base64,[A-Za-z0-9+/]+=*$' or length(img) > 900000 then perform frota.falha('A foto não pôde ser lida. Tire outra.'); end if;
  insert into frota.anexos (id_anexo, entidade, id_registro, nome, tipo, arquivo, id_usuario) values (id, entidade, reg, nome, substring(img from '^data:([^;]+)'), decode(split_part(img, ',', 2), 'base64'), frota.eu('id')); return id;
end $$;

create or replace function frota.executa(op text, acao text, d jsonb, em timestamptz) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare eu text := frota.eu('id'); v text := d->>'id_veiculo'; os text := d->>'id_os'; p text := d->>'id_pneu'; id text := coalesce(d->>'id', op); just text := nullif(trim(coalesce(d->>'justificativa', '')), ''); km numeric := (d->>'km')::numeric; h numeric := (d->>'h')::numeric; l frota.contadores_leitura; o frota.os; x jsonb; y record; r jsonb := '{}'; al jsonb := '[]'; t text;
  plan text[] := array['PCM', 'Gestor / Engenheiro de Frota']; ofi text[] := array['PCM', 'Gestor / Engenheiro de Frota', 'Mecânico / Técnico', 'Borracheiro / Técnico de Pneus']; borr text[] := array['PCM', 'Gestor / Engenheiro de Frota', 'Borracheiro / Técnico de Pneus'];
begin
  case acao
  when 'leitura' then l := frota.ler_painel(v, km, h, 'manual', em, just); r := jsonb_build_object('id', l.id_leitura);
  when 'troca_painel' then insert into frota.contadores_leitura (id_veiculo, data_hora, odometro_km, horimetro_h, km_painel_antigo, h_painel_antigo, origem, justificativa) values (v, em, km, h, (d->>'km_antigo')::numeric, (d->>'h_antigo')::numeric, 'troca_painel', just);
  when 'anular_leitura' then update frota.contadores_leitura z set anulada_em = clock_timestamp(), anulada_motivo = d->>'motivo' where z.id_leitura = id; if not found then perform frota.falha('Leitura não encontrada.'); end if; select z.id_veiculo into v from frota.contadores_leitura z where z.id_leitura = id;

  when 'veiculo' then
    perform frota.exige(plan, 'cadastrar veículos');
    if d ? 'estepes' then d := d || jsonb_build_object('outros', coalesce((select z.outros from frota.veiculos z where z.id_veiculo = id), '{}') || jsonb_build_object('estepes', (d->>'estepes')::int)); end if;
    r := jsonb_build_object('id', frota.grava('veiculos', 'id_veiculo', id, d, array['prefixo', 'placa', 'chassi', 'renavam', 'marca', 'modelo', 'ano_fabricacao', 'ano_modelo', 'tipo', 'categoria', 'eixos', 'unidade', 'id_centro', 'motor_tipo', 'motor_numero', 'norma_emissoes', 'combustivel', 'tanque_l', 'tanque_arla_l', 'carter_l', 'transmissao', 'pto', 'hidraulico', 'km_l_min', 'km_l_max', 'em_frota_desde', 'outros']));
    if km is not null or h is not null then perform frota.ler_painel(id, km, h, 'manual', em); end if;
  when 'veiculo_situacao' then
    perform frota.exige(plan, 'mudar a situação do veículo'); t := d->>'para';
    if t in ('parar', 'desmobilizar', 'inativar') and length(coalesce(d->>'motivo', '')) < 5 then perform frota.falha('Explique o motivo (mínimo de 5 letras).'); end if;
    if t in ('desmobilizar', 'inativar') and exists (select from frota.pneu_movimentacoes m where m.id_veiculo = v and m.data_saida is null) then perform frota.falha('Retire os pneus do veículo antes.'); end if;
    if t in ('desmobilizar', 'inativar') and exists (select from frota.os z where z.id_veiculo = v and z.status not in ('Encerrada', 'Cancelada')) then perform frota.falha('Encerre ou cancele as OS abertas do veículo antes.'); end if;
    if t = 'parar' then update frota.veiculos z set parado_motivo = d->>'motivo' where z.id_veiculo = v; elsif t = 'liberar' then update frota.veiculos z set parado_motivo = null where z.id_veiculo = v;
    elsif t = 'desmobilizar' then update frota.veiculos z set status = 'Desmobilizado', parado_motivo = d->>'motivo' where z.id_veiculo = v; elsif t = 'reativar' then update frota.veiculos z set status = 'Operando', parado_motivo = null where z.id_veiculo = v;
    elsif t = 'inativar' then update frota.veiculos z set ativo = false, inativo_motivo = d->>'motivo' where z.id_veiculo = v; end if;
    perform frota.situacao_veiculo(v);
  when 'veiculo_excluir' then
    perform frota.exige('{}', 'excluir veículos');
    begin delete from frota.veiculos z where z.id_veiculo = v; exception when foreign_key_violation then perform frota.falha('Este veículo tem histórico e não pode ser excluído. Use a inativação.'); end;
    
  when 'documento' then
    perform frota.exige(plan, 'lançar documentos'); id := frota.grava('veiculo_documentos', 'id_documento', id, d, array['id_veiculo', 'tipo', 'numero', 'emissao', 'vencimento', 'observacao', 'ativo']);
    if d ? 'substitui' then -- renovado: o anterior sai e a OS de renovação ainda não atendida é cancelada
      update frota.veiculo_documentos z set ativo = false where z.id_documento = d->>'substitui' and z.id_documento <> id;
      update frota.os z set status = 'Cancelada', motivo_cancelamento = 'Documento renovado' where z.chave_origem = 'doc:' || (d->>'substitui') and z.status in ('Aberta', 'Triagem/Diagnóstico', 'Aguardando Peça/Aprovação'); end if;
    perform frota.verificar_vencimentos(v);
  when 'plano' then
    perform frota.exige(plan, 'editar planos');
    if num_nonnulls(nullif(d->>'intervalo_km', ''), nullif(d->>'intervalo_h', ''), nullif(d->>'intervalo_dias', '')) = 0 then perform frota.falha('Informe ao menos um intervalo: km, horas ou dias.'); end if;
    id := frota.grava('planos_preventiva', 'id_plano', id, d, array['nome', 'modelo', 'categoria', 'id_veiculo', 'intervalo_km', 'intervalo_h', 'intervalo_dias', 'primeiro_km', 'primeiro_h', 'fonte', 'itens', 'hh_estimado', 'ativo']); r := jsonb_build_object('id', id);
    if coalesce((d->>'aplicar')::boolean, false) then r := r || jsonb_build_object('veiculos', frota.aplicar_plano(id)); end if; perform frota.verificar_vencimentos();
  when 'plano_veiculo' then
    perform frota.exige(plan, 'ajustar planos');
    if (d->>'ultima_data')::date > pneus.est_hoje() then perform frota.falha('A última execução não pode ser no futuro.'); end if;
    insert into frota.plano_veiculo as z values (d->>'id_plano', v, (d->>'ultima_data')::date, (d->>'ultimo_km')::numeric, (d->>'ultima_h')::numeric, coalesce((d->>'ativo')::boolean, true)) on conflict (id_plano, id_veiculo) do update set ultima_data = excluded.ultima_data, ultimo_km = excluded.ultimo_km, ultima_h = excluded.ultima_h, ativo = excluded.ativo;
    perform frota.verificar_vencimentos(v);
  when 'laudo' then
    perform frota.exige(array['PCM', 'Gestor / Engenheiro de Frota', 'Mecânico / Técnico'], 'lançar laudos');
    if (d->>'data')::date > pneus.est_hoje() then perform frota.falha('A data do laudo está no futuro.'); end if;
    insert into frota.laudos_preditiva (id_laudo, id_veiculo, tipo, data, componente, resultado, medidas, id_fornecedor, observacao) values (id, v, d->>'tipo', (d->>'data')::date, nullif(d->>'componente', ''), d->>'resultado', coalesce(d->'medidas', '{}'), nullif(d->>'id_fornecedor', ''), nullif(d->>'observacao', '')) returning id_os into os; r := jsonb_build_object('id_os', os);

  when 'checklist' then
    if km is not null or h is not null then l := frota.ler_painel(v, km, h, 'checklist', em, just); end if;
    insert into frota.checklists_diarios (id_checklist, id_veiculo, id_leitura, id_motorista, momento, data_hora, itens, observacao) values (id, v, l.id_leitura, (select z.id_colaborador from frota.usuarios_perfis z where z.id_usuario = eu), d->>'momento', em, d->'itens', nullif(d->>'observacao', '')) returning id_os into os;
    for x in select z from jsonb_array_elements(coalesce(d->'fotos', '[]')) z loop perform frota.guarda_foto('checklists_diarios', id, x->>'img', coalesce(x->>'item', 'foto')); end loop;
    r := jsonb_build_object('id_os', os, 'numero', (select z.numero from frota.os z where z.id_os = os), 'bloqueado', (select z.critico_reprovado from frota.checklists_diarios z where z.id_checklist = id));
  when 'anomalia' then
    if length(trim(coalesce(d->>'descricao', ''))) < 5 then perform frota.falha('Descreva o problema.'); end if;
    os := frota.abrir_os(v, 'Corretiva Programada', 'manual', null, trim(d->>'descricao'), coalesce((d->>'para')::boolean, false), false, case when coalesce((d->>'para')::boolean, false) then 'Alta' else 'Normal' end, null, em);
    if d ? 'foto' then perform frota.guarda_foto('os', os, d->>'foto'); end if; r := jsonb_build_object('id_os', os, 'numero', (select z.numero from frota.os z where z.id_os = os));

  when 'os_abrir' then
    perform frota.exige(ofi, 'abrir OS'); if length(trim(coalesce(d->>'descricao', ''))) < 5 then perform frota.falha('Descreva o serviço.'); end if;
    if v is null and d->>'tipo' <> 'Pneus / Borracharia / Alinhamento' then perform frota.falha('Escolha o veículo.'); end if;
    if km is not null or h is not null then l := frota.ler_painel(v, km, h, 'os', em, just); end if;
    os := frota.abrir_os(v, d->>'tipo', 'manual', case when d->>'tipo' = 'Preventiva' and nullif(d->>'id_plano', '') is not null then 'plano:' || (d->>'id_plano') end, trim(d->>'descricao'), coalesce((d->>'para')::boolean, false), false, coalesce(d->>'prioridade', 'Normal'), nullif(d->>'id_plano', ''), em);
    update frota.os z set id_leitura_abertura = l.id_leitura where z.id_os = os and l.id_leitura is not null; update frota.os z set hh_estimado = (d->>'hh')::numeric where z.id_os = os and d->>'hh' is not null;
    if d ? 'foto' then perform frota.guarda_foto('os', os, d->>'foto'); end if; r := jsonb_build_object('id_os', os, 'numero', (select z.numero from frota.os z where z.id_os = os));
  when 'os_editar' then perform frota.exige(ofi, 'editar OS'); if not exists (select from frota.os z where z.id_os = id) then perform frota.falha('OS não encontrada.'); end if;
    perform frota.grava('os', 'id_os', id, d, array['descricao', 'prioridade', 'tipo', 'id_falha', 'id_causa_raiz', 'causa_observacao', 'hh_estimado', 'id_centro', 'para_veiculo', 'sugestao']);
  when 'os_status' then
    select * into o from frota.os z where z.id_os = id for update; if not found then perform frota.falha('OS não encontrada.'); end if;
    if o.status = d->>'status' then return jsonb_build_object('id_os', id); end if;
    if km is not null or h is not null then l := frota.ler_painel(o.id_veiculo, km, h, 'os', em, just); end if;
    update frota.os z set status = d->>'status', status_em = greatest(em, z.status_em), motivo_cancelamento = coalesce(d->>'motivo', z.motivo_cancelamento), id_causa_raiz = coalesce(nullif(d->>'id_causa_raiz', ''), z.id_causa_raiz), id_falha = coalesce(nullif(d->>'id_falha', ''), z.id_falha), causa_observacao = coalesce(d->>'causa_observacao', z.causa_observacao),
      teste_ok = coalesce((d->>'teste_ok')::boolean, z.teste_ok), teste_por = case when (d->>'teste_ok')::boolean then eu else z.teste_por end, id_leitura_fechamento = coalesce(l.id_leitura, z.id_leitura_fechamento), concluida_em = case when d->>'status' = 'Encerrada' then coalesce((d->>'concluida_em')::timestamptz, greatest(em, z.status_em)) end where z.id_os = id;
  when 'os_item' then perform frota.exige(ofi, 'preencher o checklist');
    if d ? 'novo' then insert into frota.os_checklist_itens (id_item, id_os, grupo, item, critico) values (id, os, coalesce(nullif(trim(d->>'grupo'), ''), 'Geral'), trim(d->>'novo'), coalesce((d->>'critico')::boolean, false));
    else update frota.os_checklist_itens z set resultado = d->>'resultado', observacao = nullif(d->>'observacao', ''), feito_por = eu, feito_em = em where z.id_item = id; if not found then perform frota.falha('Item não encontrado.'); end if; end if;
  when 'os_peca' then perform frota.exige(ofi || array['Almoxarife'], 'solicitar peças'); select * into o from frota.os z where z.id_os = os;
    insert into frota.os_itens_pecas (id_item, id_os, id_produto, quantidade, recondicionada, garantia_dias, garantia_km, garantia_h, id_usuario) values (id, os, d->>'id_produto', (d->>'quantidade')::numeric, coalesce((d->>'recondicionada')::boolean, false), (d->>'garantia_dias')::int, (d->>'garantia_km')::numeric, (d->>'garantia_h')::numeric, eu);
    r := jsonb_build_object('garantia', (select jsonb_agg(jsonb_build_object('descricao', g.descricao, 'numero', z.numero, 'vence_em', g.vence_em, 'vence_km', g.vence_km)) from frota.garantia_vigente(o.id_veiculo, d->>'id_produto') g join frota.os z on z.id_os = g.id_os));
  when 'os_peca_baixar' then r := frota.baixar_peca(id, d->>'local', d->>'setor'); if r ? 'erro' then r := (r - 'erro') || jsonb_build_object('aviso', r->>'erro'); end if;
  when 'os_peca_cancelar' then perform frota.exige(ofi || array['Almoxarife'], 'cancelar peças'); update frota.os_itens_pecas z set status = 'Cancelada' where z.id_item = id and z.status = 'Solicitada'; if not found then perform frota.falha('Só item ainda não baixado pode ser cancelado. Peça baixada se devolve pelo estorno no Estoque.'); end if;
  when 'mo_iniciar' then perform frota.exige(ofi, 'apontar horas'); select * into o from frota.os z where z.id_os = os;
    if o.status = 'Triagem/Diagnóstico' or o.status = 'Aguardando Peça/Aprovação' then update frota.os z set status = 'Em Execução', status_em = greatest(em, z.status_em) where z.id_os = os; elsif o.status <> 'Em Execução' then perform frota.falha(format('A OS está em "%s". Passe para Em Execução antes de apontar horas.', o.status)); end if;
    insert into frota.os_mao_obra (id_apontamento, id_os, id_tecnico, inicio, atividade) values (id, os, eu, em, nullif(d->>'atividade', ''));
  when 'mo_parar' then update frota.os_mao_obra z set fim = greatest(em, z.inicio + interval '1 minute'), pausa_min = coalesce((d->>'pausa')::int, 0), atividade = coalesce(nullif(d->>'atividade', ''), z.atividade) where z.id_apontamento = id and z.fim is null and (z.id_tecnico = eu or frota.sou(plan)); if not found then perform frota.falha('Apontamento não encontrado ou de outra pessoa.'); end if;
  when 'mo_lancar' then perform frota.exige(ofi, 'apontar horas'); t := coalesce(nullif(d->>'id_tecnico', ''), eu); if t <> eu then perform frota.exige(plan, 'apontar horas de outra pessoa'); end if;
    if (d->>'fim')::timestamptz > clock_timestamp() + interval '5 minutes' then perform frota.falha('O fim do trabalho está no futuro.'); end if; if (d->>'fim')::timestamptz <= (d->>'inicio')::timestamptz then perform frota.falha('O fim precisa ser depois do início.'); end if;
    insert into frota.os_mao_obra (id_apontamento, id_os, id_tecnico, inicio, fim, pausa_min, atividade) values (id, os, t, (d->>'inicio')::timestamptz, (d->>'fim')::timestamptz, coalesce((d->>'pausa')::int, 0), nullif(d->>'atividade', ''));
  when 'terceiro' then perform frota.exige(plan, 'lançar serviço de terceiros'); insert into frota.os_servicos_terceiros (id_servico, id_os, id_fornecedor, data, nf, descricao, valor, garantia_dias, garantia_km) values (id, os, d->>'id_fornecedor', (d->>'data')::date, trim(d->>'nf'), trim(d->>'descricao'), (d->>'valor')::numeric, (d->>'garantia_dias')::int, (d->>'garantia_km')::numeric);
  when 'fornecedor' then perform frota.exige(plan || array['Almoxarife'], 'cadastrar fornecedores'); if length(trim(coalesce(d->>'nome', ''))) < 3 then perform frota.falha('Informe o nome do fornecedor.'); end if;
    insert into pneus.est_fornecedores (id, empresa, cnpj, tipos) values (id, trim(d->>'nome'), nullif(trim(d->>'cnpj'), ''), array(select jsonb_array_elements_text(coalesce(d->'tipos', '[]')))); r := jsonb_build_object('id', id);
  when 'requisicao' then perform frota.exige(plan || array['Almoxarife'], 'mudar requisições'); update frota.requisicoes_compra z set status = d->>'status' where z.id_requisicao = id;
  when 'foto' then perform frota.exige(ofi || array['Almoxarife'], 'anexar fotos'); if d->>'entidade' not in ('os', 'pneus', 'veiculos') then perform frota.falha('Registro inválido.'); end if; r := jsonb_build_object('id', frota.guarda_foto(d->>'entidade', d->>'reg', d->>'img'));

  when 'pneu' then
    if not exists (select from frota.pneus z where z.id_pneu = id) then r := jsonb_build_object('id', frota.cadastrar_pneu(jsonb_strip_nulls((select jsonb_object_agg(e.key, case when e.value = '""' then 'null' else e.value end) from jsonb_each(d) e)) || jsonb_build_object('id_pneu', id)));
    else perform frota.exige(plan, 'editar pneus'); perform frota.grava('pneus', 'id_pneu', id, d, array['numero_fogo', 'qr_code', 'marca', 'modelo', 'medida', 'indice_carga', 'construcao', 'desenho', 'dot', 'id_fornecedor', 'nf', 'data_compra', 'valor_compra', 'garantia_meses', 'garantia_km', 'unidade', 'id_centro']); r := jsonb_build_object('id', id); end if;
  when 'pneu_etiqueta' then perform frota.exige(borr || array['Almoxarife'], 'vincular etiquetas'); update frota.pneus z set qr_code = nullif(trim(d->>'qr_code'), '') where z.id_pneu = p;
  when 'pneu_inativar' then update frota.pneus z set ativo = false, inativo_motivo = d->>'motivo' where z.id_pneu = p;
  when 'pneu_excluir' then perform frota.exige('{}', 'excluir pneus'); begin delete from frota.pneus z where z.id_pneu = p; exception when foreign_key_violation then perform frota.falha('Este pneu tem histórico e não pode ser excluído. Use a inativação ou o sucateamento.'); end;
  when 'pneu_estoque' then perform frota.exige(borr || array['Almoxarife'], 'devolver pneus ao estoque'); select z.status into t from frota.pneus z where z.id_pneu = p for update;
    if t not in ('Em Conserto', 'Aguardando Laudo/Garantia', 'Em Recapagem') then perform frota.falha('Este pneu não está fora do estoque.'); end if;
    if exists (select from frota.pneu_sucateamentos z where z.id_pneu = p and z.status = 'Aguardando aprovação') then perform frota.falha('Há um pedido de sucateamento esperando decisão.'); end if;
    if exists (select from frota.pneu_recapagens_itens z where z.id_pneu = p and z.resultado is null) then perform frota.falha('Este pneu está em um lote de recapagem. Lance o retorno do lote.'); end if; perform frota.por_status(p, frota.status_estoque(p));
  when 'movimentar' then r := frota.movimentar_pneus(d || jsonb_build_object('em', em, 'lote', op));
  when 'sulco' then perform frota.exige(borr || array['Mecânico / Técnico'], 'medir sulcos'); if km is not null then l := frota.ler_painel(v, km, h, 'sulco', em, just); end if;
    for x in select z from jsonb_array_elements(d->'itens') z loop
      insert into frota.pneu_inspecoes_sulco (id_pneu, vida, data_hora, id_leitura, ombro_interno, centro_interno, centro_externo, ombro_externo, desgaste, observacao) select z.id_pneu, z.vida_atual, em, l.id_leitura, (x->>'oi')::numeric, (x->>'ci')::numeric, (x->>'ce')::numeric, (x->>'oe')::numeric, coalesce(x->>'desgaste', 'Regular'), nullif(x->>'obs', '') from frota.pneus z where z.id_pneu = x->>'id_pneu' returning alertas, id_os, id_pneu into y;
      if x ? 'foto' then perform frota.guarda_foto('pneus', x->>'id_pneu', x->>'foto', 'sulco.jpg'); end if; if cardinality(y.alertas) > 0 or y.id_os is not null then al := al || jsonb_build_object('id_pneu', y.id_pneu, 'alertas', to_jsonb(y.alertas), 'numero', (select z.numero from frota.os z where z.id_os = y.id_os)); end if; end loop; r := jsonb_build_object('alertas', al);
  when 'calibracao' then perform frota.exige(borr || array['Mecânico / Técnico'], 'calibrar pneus'); if km is not null then l := frota.ler_painel(v, km, h, 'calibracao', em, just); end if;
    for x in select z from jsonb_array_elements(d->'itens') z loop t := null; if x ? 'foto' then t := frota.guarda_foto('pneus', x->>'id_pneu', x->>'foto', 'calibragem.jpg'); end if;
      insert into frota.pneu_calibracoes (id_pneu, id_veiculo, posicao, data_hora, id_leitura, psi_encontrada, psi_ajustada, termica, itens, id_anexo, observacao) values (x->>'id_pneu', v, '-', em, l.id_leitura, (x->>'enc')::numeric, (x->>'aj')::numeric, coalesce(d->>'termica', 'Frio'), coalesce(x->'itens', '{}'), t, nullif(x->>'obs', '')) returning id_os, id_pneu into y;
      if y.id_os is not null then al := al || jsonb_build_object('id_pneu', y.id_pneu, 'alertas', jsonb_build_array('Perda de pressão repetida'), 'numero', (select z.numero from frota.os z where z.id_os = y.id_os)); end if; end loop; r := jsonb_build_object('alertas', al);
  when 'conserto' then perform frota.exige(borr, 'lançar consertos'); select m.id_veiculo into v from frota.pneu_movimentacoes m where m.id_pneu = p and m.data_saida is null;
    if os is null then os := frota.abrir_os(v, 'Pneus / Borracharia / Alinhamento', 'movimento_pneu', null, 'Conserto do pneu ' || (select z.numero_fogo from frota.pneus z where z.id_pneu = p), false, false, 'Normal', null, em); end if;
    insert into frota.pneu_consertos (id_conserto, id_pneu, vida, id_os, data, tipo, id_fornecedor, nf, custo, observacao) values (id, p, 1, os, frota.dia(em), d->>'tipo', nullif(d->>'id_fornecedor', ''), nullif(d->>'nf', ''), coalesce((d->>'custo')::numeric, 0), nullif(d->>'observacao', ''));
  when 'sucata' then t := frota.guarda_foto('pneus', p, d->>'foto', 'sucata.jpg'); insert into frota.pneu_sucateamentos (id_sucateamento, id_pneu, vida, id_os, data, motivo, laudo, id_anexo, sulco) values (id, p, 1, os, frota.dia(em), d->>'motivo', trim(d->>'laudo'), t, (d->>'sulco')::numeric);
  when 'sucata_decidir' then update frota.pneu_sucateamentos z set status = case when (d->>'aprova')::boolean then 'Aprovado' else 'Recusado' end, observacao = nullif(d->>'observacao', '') where z.id_sucateamento = id; if not found then perform frota.falha('Pedido não encontrado.'); end if;

  when 'par_pneu' then perform frota.exige(plan, 'mudar limites'); perform frota.grava('pneu_parametros_modelo', 'id_parametro', id, d, array['marca', 'modelo', 'medida', 'limite_vidas', 'sulco_novo', 'sulco_retirada', 'sulco_atencao', 'sulco_dif_geminado', 'psi_direcional', 'psi_tracao', 'psi_livre', 'psi_estepe', 'psi_tolerancia_pct', 'psi_critico_pct', 'psi_dif_geminado', 'dias_calibracao', 'recapado_direcional', 'carcaca_pct']);
  when 'par_pneu_excluir' then perform frota.exige('{}', 'excluir limites'); if id = 'geral' then perform frota.falha('A regra geral não pode ser excluída.'); end if; delete from frota.pneu_parametros_modelo z where z.id_parametro = id;
  when 'psi_posicao' then perform frota.exige(plan, 'mudar pressão'); update frota.veiculo_posicoes_layout z set psi_alvo = (d->'psi'->>z.posicao)::numeric where z.id_veiculo = v and d->'psi' ? z.posicao;
  when 'parametros' then perform frota.exige(array['Gestor / Engenheiro de Frota'], 'mudar limites');
    for y in select e.key, e.value from jsonb_each(d->'valores') e where e.key in ('aviso_preventiva_pct', 'aviso_preventiva_dias', 'aviso_documento_dias', 'salto_km_dia', 'salto_h_dia', 'sulco_tolerancia_mm', 'consumo_desvio_pct', 'pressao_quedas', 'pressao_queda_pct', 'pressao_janela_dias', 'produtividade_pct') loop
      if jsonb_typeof(y.value) <> 'number' or y.value::text::numeric < 0 then perform frota.falha('Os limites precisam ser números positivos.'); end if; update frota.parametros z set valor = y.value where z.nome = y.key; end loop; perform frota.verificar_vencimentos();
  when 'os_automatica' then perform frota.exige(array['Gestor / Engenheiro de Frota'], 'ligar ou desligar a abertura automática de OS');
    if jsonb_typeof(d->'ligada') is distinct from 'boolean' then perform frota.falha('Diga se é para ligar ou desligar.'); end if; insert into frota.parametros values ('os_automatica', d->'ligada') on conflict (nome) do update set valor = excluded.valor; r := jsonb_build_object('abertas', frota.verificar_vencimentos());
  when 'checklist_itens' then perform frota.exige(plan, 'mudar o checklist');
    if jsonb_typeof(d->'itens') <> 'array' or jsonb_array_length(d->'itens') = 0 or exists (select from jsonb_array_elements(d->'itens') z where length(trim(coalesce(z->>'item', ''))) < 3) then perform frota.falha('Cada item precisa de um nome.'); end if;
    if not exists (select from jsonb_array_elements(d->'itens') z where (z->>'critico')::boolean) then perform frota.falha('Deixe ao menos um item crítico.'); end if; update frota.parametros z set valor = d->'itens' where z.nome = 'checklist_itens';
  when 'falha' then perform frota.exige(plan, 'mudar a árvore de falhas');
    if d ? 'ativo' then update frota.arvore_falhas z set ativo = (d->>'ativo')::boolean where z.id_falha = id and z.id_falha <> 'causa-programada'; else insert into frota.arvore_falhas (id_falha, id_pai, nivel, nome) values (id, nullif(d->>'id_pai', ''), (d->>'nivel')::int, trim(d->>'nome')); r := jsonb_build_object('id', id); end if;
  else r := frota.executa_gestao(op, acao, d, em); -- banco-frota-gestao.sql
  end case;
  return r;
end $$;

-- erro do banco em português; usado na gravação e na importação
create or replace function frota.traduz(st text, c text, col text) returns text language sql immutable set search_path = '' as $$ select case st
  when '23505' then case c when 'veiculos_prefixo' then 'Já existe um veículo com este prefixo.' when 'veiculos_placa' then 'Esta placa já está cadastrada.' when 'veiculos_chassi' then 'Este chassi já está cadastrado.' when 'veiculos_renavam' then 'Este Renavam já está cadastrado.' when 'pneus_fogo' then 'Este número de fogo já está cadastrado.' when 'pneus_qr' then 'Esta etiqueta já está em outro pneu.'
      when 'abastecimentos_unico' then 'Este abastecimento já foi lançado: mesmo veículo, dia, valor e documento.' when 'recapagem_aberta_unica' then 'Este pneu já está em outro lote.' when 'planos_nome' then 'Já existe um plano com este nome.' when 'os_servicos_nf' then 'Esta nota já foi lançada nesta OS.' when 'sucateamento_unico' then 'Este pneu já tem pedido de sucateamento.' when 'est_fornecedores_unico' then 'Este fornecedor já está cadastrado.' when 'est_fornecedores_cnpj' then 'Este CNPJ já está cadastrado.' when 'pneu_parametros_unico' then 'Já existe limite para esta marca, modelo e medida.' else 'Este registro já existe.' end
  when '23503' then 'Um dos itens escolhidos não existe mais. Atualize a tela e tente de novo.' when '23502' then 'Falta preencher: ' || replace(col, '_', ' ') || '.'
  when '23514' then case when c like '%laudo_check' then 'Escreva o laudo com pelo menos 10 letras.' when c like '%inativo%' or c like 'pneus_check%' then 'Explique o motivo (mínimo de 5 letras).' when c like '%dot%' then 'O DOT tem 4 números: semana e ano, como 2325.' when c like 'pneu_inspecoes_sulco%' then 'Meça ao menos 3 pontos do pneu, de 0 a 40 mm.' when c like '%psi%' then 'Confira a pressão digitada.' when c like '%km_l%' then 'O consumo máximo precisa ser maior que o mínimo.' else 'Um dos valores está fora do permitido (' || c || ').' end
  else 'Um dos números ou datas está inválido.' end $$;

-- o que se lança só na Borracharia. A base de demonstração é fechada em si e continua com pneus aqui
create or replace function frota.so_borracharia(acao text, d jsonb) returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if frota.liga('demonstracao') then return; end if;
  if acao in ('pneu', 'pneu_etiqueta', 'pneu_inativar', 'pneu_excluir', 'pneu_estoque', 'movimentar', 'sulco', 'calibracao', 'conserto', 'sucata', 'sucata_decidir', 'par_pneu', 'par_pneu_excluir', 'psi_posicao', 'lote_enviar', 'lote_retorno') or acao = 'importar' and d->>'tipo' = 'pneus' then perform frota.falha('Pneus são lançados na Borracharia.'); end if;
  if acao = 'veiculo_excluir' or acao = 'importar' and d->>'tipo' = 'veiculos' or acao = 'veiculo_situacao' and d->>'para' = 'inativar' or acao = 'veiculo' and (not exists (select from frota.veiculos v where v.id_veiculo = d->>'id') or d ?| array['prefixo', 'placa', 'chassi', 'renavam', 'marca', 'modelo', 'ano_fabricacao', 'ano_modelo', 'tipo', 'unidade', 'id_centro', 'estepes', 'outros'])
    or acao = 'veiculo' and d ? 'eixos' and not exists (select from frota.veiculos v where v.id_veiculo = d->>'id' and (v.eixos = d->>'eixos' or v.eixos in ('6x2', '6x4') and d->>'eixos' in ('6x2', '6x4') or v.eixos in ('8x2', '8x4') and d->>'eixos' in ('8x2', '8x4'))) then perform frota.falha('O cadastro de veículos é feito na Borracharia.'); end if;
end $$;

create or replace function public.frota_fazer(chave text, id text, acao text, dados jsonb, pin text default null) returns jsonb language plpgsql security definer set search_path = '' set statement_timeout = '40s' as $$
#variable_conflict use_variable
declare u frota.usuarios_perfis; r jsonb; em timestamptz; c text; col text;
begin
  u := frota.entrar(chave);
  if id !~ '^[A-Za-z0-9_-]{8,80}$' or jsonb_typeof(dados) is distinct from 'object' or length(dados::text) > 6000000 then perform frota.falha('O pedido chegou incompleto. Tente de novo.'); end if;
  perform pg_advisory_xact_lock(hashtextextended('frota-op' || id, 0));
  select o.resposta into r from frota.operacoes o where o.id = id and o.id_usuario = u.id_usuario; if found then return r || '{"repetido": true}'; end if;
  if acao = 'meu_pin' then
    if u.id_usuario like 'link-%' and frota.liga('demonstracao') then perform frota.falha('Na demonstração o PIN é 1234.'); end if;
    if coalesce(dados->>'novo', '') !~ '^\d{4,6}$' then perform frota.falha('O PIN tem de 4 a 6 números.'); end if;
    if u.pin_resumo is not null and not frota.confere_pin(u.id_usuario, pin) then return '{"erro": "PIN atual incorreto ou bloqueado por 15 minutos.", "pin": "errado"}'; end if;
    update frota.usuarios_perfis x set pin_resumo = extensions.crypt(dados->>'novo', extensions.gen_salt('bf', 8)), pin_erros = 0, pin_bloqueado_ate = null where x.id_usuario = u.id_usuario; return '{"ok": true}';
  end if;
  perform frota.so_borracharia(acao, dados);
  em := least(clock_timestamp(), coalesce((dados->>'em')::timestamptz, clock_timestamp()));
  if em < clock_timestamp() - interval '60 days' then perform frota.falha('O lançamento é de mais de 60 dias atrás. Confira a data do aparelho.'); end if;
  r := '{"ok": true}'::jsonb || jsonb_strip_nulls(coalesce(frota.executa(id, acao, dados - 'em', em), '{}'));
  insert into frota.operacoes values (id, u.id_usuario, acao, r); return r;
exception
  when sqlstate 'FR001' then return jsonb_build_object('erro', sqlerrm);
  when unique_violation or foreign_key_violation or not_null_violation or check_violation or invalid_text_representation or invalid_datetime_format or datetime_field_overflow or numeric_value_out_of_range then
    get stacked diagnostics c = constraint_name, col = column_name; return jsonb_build_object('erro', frota.traduz(sqlstate, c, col));
end $$;

-- aparelho compartilhado: a pessoa escolhe o nome e digita o PIN; vale 12 horas. Na demonstração troca de perfil sem PIN
create or replace function public.frota_sessao(chave text, pessoa text, pin text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare k text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  perform frota.entrar(chave);
  if not exists (select from frota.usuarios_perfis x where x.id_usuario = pessoa and x.ativo) then perform frota.falha('Pessoa não encontrada.'); end if;
  if not frota.liga('demonstracao') then
    if (select x.pin_resumo is null from frota.usuarios_perfis x where x.id_usuario = pessoa) then return '{"erro": "Esta pessoa ainda não tem PIN. O administrador cria em Ajustes."}'; end if;
    if not frota.confere_pin(pessoa, pin) then return '{"erro": "PIN incorreto. Depois de 5 erros ele fica bloqueado por 15 minutos."}'; end if; end if;
  delete from frota.sessoes s where s.ate < clock_timestamp();
  insert into frota.sessoes values (sha256(convert_to(k, 'UTF8')), pessoa, clock_timestamp() + interval '12 hours');
  return jsonb_build_object('ok', true, 'chave', k);
exception when sqlstate 'FR001' then return jsonb_build_object('erro', sqlerrm); end $$;

create or replace function public.frota_acesso(chave text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare u frota.usuarios_perfis;
begin u := frota.entrar(chave); return jsonb_build_object('id_usuario', u.id_usuario, 'nome', u.nome, 'perfil', u.perfil, 'tem_pin', u.pin_resumo is not null);
exception when sqlstate 'FR001' then return jsonb_build_object('erro', sqlerrm); end $$;

revoke all on all functions in schema frota from public;
revoke all on function public.frota_ler(text, text), public.frota_ver(text, text, text, bigint), public.frota_fazer(text, text, text, jsonb, text), public.frota_sessao(text, text, text) from public;
do $$ begin
  revoke all on all tables in schema frota from anon, authenticated; revoke all on all functions in schema frota from anon, authenticated;
  grant execute on function public.frota_ler(text, text), public.frota_ver(text, text, text, bigint), public.frota_fazer(text, text, text, jsonb, text), public.frota_sessao(text, text, text) to anon, authenticated;
exception when undefined_object then null; end $$;
-- Primeira execução: troca a cópia que versões anteriores faziam (o módulo ainda não aceitava lançamentos) pela ligação direta com a Borracharia. Nas seguintes, só confere os veículos.
do $$ declare i text; begin
  if frota.liga('demonstracao') then return; end if;
  if not frota.liga('em_uso') then
    perform set_config('frota.migrando', '1', true);
    delete from frota.pneu_calibracoes where true; delete from frota.pneu_inspecoes_sulco where true; delete from frota.pneu_movimentacoes where true; delete from frota.pneus where true;
    delete from frota.contadores_leitura where true; delete from frota.veiculo_posicoes_layout where true; delete from frota.veiculos where true;
    update frota.parametros set valor = 'true' where nome = 'em_uso'; insert into frota.parametros values ('em_uso_desde', to_jsonb(clock_timestamp())) on conflict (nome) do nothing;
    delete from frota.parametros where nome in ('demo_link', 'copia_de');
    perform set_config('frota.migrando', '', true);
  end if;
  for i in select d.id from pneus.docs d where d.colecao = 'veiculos' order by d.id loop perform frota.recebe(i); end loop;
end $$;

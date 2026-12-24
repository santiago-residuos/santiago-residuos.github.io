-- Frota fictícia para demonstração e teste. NUNCA executar no banco em uso: ele recusa se já houver veículo cadastrado.
-- Tudo é gravado pelas mesmas operações do sistema, com datas relativas a hoje. Nomes, placas, notas e valores são inventados.
do $$ begin if exists (select from pneus.docs where colecao = 'veiculos') or exists (select from frota.veiculos) or exists (select from pneus.est_produtos) then raise exception 'Este banco já tem dados. A demonstração só entra em banco vazio.'; end if; end $$;
begin;
select frota.assume(u) from frota.usuarios_perfis u where u.id_usuario = 'link-gestor';

insert into pneus.est_locais (id, local) values ('dl1', 'Almoxarifado Central');
insert into pneus.est_clientes (id, setor) values ('ds1', 'Oficina'), ('ds2', 'Borracharia'), ('ds3', 'Operação');
insert into pneus.est_centros (id, nome, tipo) values ('dc1', 'Coleta Norte (demo)', 'CENTRO DE CUSTO'), ('dc2', 'Coleta Sul (demo)', 'CENTRO DE CUSTO'), ('dc3', 'Apoio (demo)', 'CENTRO DE CUSTO');
insert into pneus.est_fornecedores (id, empresa, cnpj, tipos) values ('df1', 'Peças Modelo', '00.000.001/0001-01', '{Peças}'), ('df2', 'Oficina Exemplo', '00.000.002/0001-02', '{Oficina}'), ('df3', 'Recapadora Exemplo', '00.000.003/0001-03', '{Recapadora}'), ('df4', 'Posto Exemplo', '00.000.004/0001-04', '{Posto}'), ('df5', 'Pneus Modelo', '00.000.005/0001-05', '{Pneus}');
insert into pneus.est_colaboradores (id, nome, matricula, funcao, setor) values ('dp1', 'Mecânico Um', '9001', 'Mecânico', 'ds1'), ('dp2', 'Mecânico Dois', '9002', 'Mecânico', 'ds1'), ('dp3', 'Borracheiro Um', '9003', 'Borracheiro', 'ds2'), ('dp4', 'Almoxarife Um', '9004', 'Almoxarife', 'ds1'), ('dp5', 'Planejador Um', '9005', 'PCM', 'ds1'), ('dp6', 'Gestora Um', '9006', 'Gestora de frota', 'ds1'), ('dp7', 'Motorista Um', '9007', 'Motorista', 'ds3'), ('dp8', 'Motorista Dois', '9008', 'Motorista', 'ds3');
insert into frota.usuarios_perfis (id_usuario, nome, id_colaborador, perfil, valor_hora, jornada_semanal) values ('du1', 'Mecânico Um', 'dp1', 'Mecânico / Técnico', 32, 44), ('du2', 'Mecânico Dois', 'dp2', 'Mecânico / Técnico', 28, 44), ('du3', 'Borracheiro Um', 'dp3', 'Borracheiro / Técnico de Pneus', 26, 44), ('du4', 'Almoxarife Um', 'dp4', 'Almoxarife', null, null),
  ('du5', 'Planejador Um', 'dp5', 'PCM', null, null), ('du6', 'Gestora Um', 'dp6', 'Gestor / Engenheiro de Frota', null, null), ('du7', 'Motorista Um', 'dp7', 'Motorista', null, null), ('du8', 'Motorista Dois', 'dp8', 'Motorista', null, null);
insert into pneus.est_produtos (id, codigo, nome, unidade, minimo, categoria, criado_por) values
  ('de01', '9001', 'Óleo de motor 15W40', 'L', 60, 'Combustíveis, Arla e Lubrificantes', 'Demo'), ('de02', '9002', 'Filtro de óleo', 'UN', 6, 'Peças de Veículos', 'Demo'), ('de03', '9003', 'Filtro de combustível', 'UN', 6, 'Peças de Veículos', 'Demo'), ('de04', '9004', 'Filtro separador de água', 'UN', 4, 'Peças de Veículos', 'Demo'),
  ('de05', '9005', 'Filtro de ar primário', 'UN', 4, 'Peças de Veículos', 'Demo'), ('de06', '9006', 'Lona de freio', 'JG', 4, 'Peças de Veículos', 'Demo'), ('de07', '9007', 'Cuíca de freio', 'UN', 3, 'Peças de Veículos', 'Demo'), ('de08', '9008', 'Alternador recondicionado', 'UN', 1, 'Peças de Veículos', 'Demo'), ('de09', '9009', 'Mangueira hidráulica', 'UN', 4, 'Peças de Veículos', 'Demo'), ('de10', '9010', 'Bateria 150 Ah', 'UN', 2, 'Peças de Veículos', 'Demo');
do $$ declare r pneus.est_movimentos; x record; k int := 0; begin
  for x in select * from (values ('de01', 420, 24.90), ('de02', 24, 89.00), ('de03', 24, 74.50), ('de04', 14, 118.00), ('de05', 10, 210.00), ('de06', 10, 385.00), ('de07', 5, 240.00), ('de08', 2, 1450.00), ('de09', 9, 165.00), ('de10', 3, 980.00)) t(p, q, c) loop
    k := k + 1; r := null; r.id := 'demo-ent-' || k; r.lote := 'demo-ent'; r.tipo := 'entrada'; r.sinal := 1; r.produto := x.p; r.local := 'dl1'; r.data := pneus.est_hoje() - 190; r.quantidade := x.q; r.custo := x.c; r.fornecedor := 'df1'; r.nota := '1001'; r.por := 'Demo'; r.papel := 'gestor';
    perform pneus.est_lanca(r); end loop; end $$;

update frota.pneu_parametros_modelo set psi_direcional = 110, psi_tracao = 105, psi_livre = 100, psi_estepe = 110, sulco_novo = 18 where id_parametro = 'geral';
insert into frota.pneu_parametros_modelo (id_parametro, medida, sulco_novo, psi_direcional, psi_tracao, psi_livre, psi_estepe) values ('d17', '215/75 R17.5', 14, 95, 90, 90, 95);

insert into frota.veiculos (id_veiculo, prefixo, placa, chassi, renavam, marca, modelo, ano_fabricacao, ano_modelo, tipo, categoria, eixos, unidade, id_centro, motor_tipo, norma_emissoes, combustivel, tanque_l, tanque_arla_l, carter_l, transmissao, pto, hidraulico, km_l_min, km_l_max, em_frota_desde, outros)
select 'dv' || lpad(n::text, 2, '0'), 'D-' || lpad(n::text, 3, '0'), 'DEM' || (n / 10)::text || chr(65 + n % 10) || lpad(n::text, 2, '0'), 'DEM0000000000' || lpad(n::text, 4, '0'), '9000000' || lpad(n::text, 4, '0'), marca, modelo, 2020 + n % 5, 2021 + n % 5, tipo, cat, eixos, case when n % 2 = 0 then 'Matriz' else 'Filial' end, centro, motor, norma, comb, tq, arla, 19, trans, pto, pto, kmin, kmax, pneus.est_hoje() - 900, '{"estepes": 1}'
from (values (1, 'Marca A', 'Pesado 17t', 'Caminhão compactador', 'Pesado', '4x2', 'dc1', '6 cilindros', 'Euro 6', 'Diesel S10', 275, 40, 'Automática', true, 1.9, 2.6), (2, 'Marca A', 'Pesado 17t', 'Caminhão compactador', 'Pesado', '4x2', 'dc1', '6 cilindros', 'Euro 6', 'Diesel S10', 275, 40, 'Automática', true, 1.9, 2.6),
  (3, 'Marca A', 'Pesado 17t', 'Caminhão compactador', 'Pesado', '4x2', 'dc2', '6 cilindros', 'Euro 5', 'Diesel S10', 275, 40, 'Automatizada', true, 1.9, 2.6), (4, 'Marca A', 'Pesado 17t', 'Caminhão compactador', 'Pesado', '4x2', 'dc2', '6 cilindros', 'Euro 5', 'Diesel S10', 275, 40, 'Automatizada', true, 1.9, 2.6),
  (5, 'Marca B', 'Semipesado 16t', 'Caminhão compactador', 'Semipesado', '4x2', 'dc1', '4 cilindros', 'Euro 5', 'Diesel S10', 210, 30, 'Manual', true, 2.2, 3.0), (6, 'Marca B', 'Semipesado 16t', 'Poliguindaste', 'Semipesado', '4x2', 'dc3', '4 cilindros', 'Euro 5', 'Diesel S10', 210, 30, 'Manual', true, 2.2, 3.0),
  (7, 'Marca B', 'Semipesado 16t', 'Caminhão basculante', 'Semipesado', '4x2', 'dc3', '4 cilindros', 'Euro 5', 'Diesel S500', 210, 30, 'Manual', true, 2.2, 3.0), (8, 'Marca B', 'Leve 11t', 'Coleta seletiva', 'Leve', '4x2', 'dc2', '4 cilindros', 'Euro 6', 'Diesel S10', 150, 25, 'Manual', false, 3.8, 5.2),
  (9, 'Marca C', 'Truck 24t', 'Roll-on roll-off', 'Pesado', '6x2', 'dc3', '6 cilindros', 'Euro 6', 'Diesel S10', 300, 50, 'Automatizada', true, 1.7, 2.4), (10, 'Marca C', 'Furgão', 'Utilitário', 'Leve', '4x2 simples', 'dc3', '4 cilindros', 'Euro 6', 'Diesel S10', 80, 15, 'Manual', false, 8.0, 11.0),
  (11, 'Marca D', 'Caixa 30 m³', 'Semirreboque', 'Implemento', 'Implemento 2 eixos', 'dc3', null, null, null, null, null, null, false, null, null)) t(n, marca, modelo, tipo, cat, eixos, centro, motor, norma, comb, tq, arla, trans, pto, kmin, kmax);
insert into pneus.docs (colecao, id, dados) select 'veiculos', v.id_veiculo, jsonb_build_object('id', v.id_veiculo, 'frota', v.prefixo, 'placa', v.placa, 'tipo', v.tipo, 'marca', v.marca, 'modelo', v.modelo, 'layout', case v.eixos when '4x2' then 'toco' when '6x2' then 'truck' when '4x2 simples' then 'leve' else 'semi2' end, 'estepes', 1, 'log', '[]'::jsonb) from frota.veiculos v;

create function frota.demo_t(d int, h numeric) returns timestamptz language sql stable set search_path = '' as $$ select least(clock_timestamp(), ((pneus.est_hoje() - d)::timestamp + h * interval '1 hour') at time zone 'America/Sao_Paulo') $$;
create function frota.demo_causa(t text) returns text language sql stable set search_path = '' as $$ select id_falha from frota.arvore_falhas where nivel = 5 and id_falha = 'f' || md5(t) $$;
create function frota.demo_fecha(o text, em timestamptz, horas numeric, causa text default null, espera numeric default 0, tec text default 'du1') returns void language plpgsql set search_path = '' as $$
#variable_conflict use_variable
declare a timestamptz := em; begin
  update frota.os set status = 'Triagem/Diagnóstico', status_em = a where id_os = o; a := a + interval '20 minutes';
  if espera > 0 then update frota.os set status = 'Aguardando Peça/Aprovação', status_em = a where id_os = o; a := a + espera * interval '1 hour'; end if;
  while exists (select from frota.os_mao_obra m where m.id_tecnico = tec and tstzrange(m.inicio, m.fim) && tstzrange(a, a + horas * interval '1 hour')) loop -- técnico ocupado: começa quando ele terminar
    a := (select max(m.fim) from frota.os_mao_obra m where m.id_tecnico = tec and tstzrange(m.inicio, m.fim) && tstzrange(a, a + horas * interval '1 hour')); end loop;
  update frota.os set status = 'Em Execução', status_em = a where id_os = o;
  insert into frota.os_mao_obra (id_os, id_tecnico, inicio, fim, atividade) values (o, tec, a, a + horas * interval '1 hour', 'Execução'); a := a + horas * interval '1 hour';
  update frota.os_checklist_itens set resultado = 'Conforme', feito_por = tec, feito_em = a where id_os = o;
  update frota.os set status = 'Em Teste/Qualidade', status_em = a where id_os = o; a := a + interval '15 minutes';
  update frota.os set status = 'Encerrada', status_em = a, teste_ok = true, id_causa_raiz = coalesce(causa, id_causa_raiz) where id_os = o; end $$;

-- pneus: 1ª a 5ª vida. As recapagens antigas passam pelo lote, com envio, retorno e custo
do $$ declare n int := 0; v record; p text; vd int; l text; k int; pos record; it text; med text; s0 numeric; f text; begin
  for v in select * from frota.veiculos order by id_veiculo loop
    med := case when v.categoria = 'Leve' then '215/75 R17.5' else '275/80 R22.5' end; s0 := case when v.categoria = 'Leve' then 14 else 18 end;
    for pos in select * from frota.veiculo_posicoes_layout y where y.id_veiculo = v.id_veiculo order by ordem loop
      n := n + 1; p := 'dt' || lpad(n::text, 3, '0'); vd := case when pos.funcao in ('Direcional', 'Estepe') then 1 else 1 + (right(v.id_veiculo, 2)::int + (pos.ordem - 1) / 2) % 5 end;
      perform frota.cadastrar_pneu(jsonb_build_object('id_pneu', p, 'numero_fogo', 'DF' || lpad(n::text, 4, '0'), 'qr_code', 'PNEU-DF' || lpad(n::text, 4, '0'), 'marca', (array['Marca P', 'Marca Q', 'Marca R'])[1 + n % 3], 'modelo', case when pos.funcao = 'Direcional' then 'Liso' else 'Misto' end, 'medida', med, 'construcao', 'Radial',
        'desenho', case when pos.funcao = 'Direcional' then 'Direcional/Liso' else 'Misto' end, 'dot', '1' || (n % 10) || (24 - vd), 'aquisicao', 'Novo', 'id_fornecedor', 'df5', 'nf', '20' || lpad(n::text, 3, '0'), 'data_compra', pneus.est_hoje() - 200 - vd * 250, 'valor_compra', case when v.categoria = 'Leve' then 1150 else 2450 end + (n % 5) * 60, 'garantia_meses', 60, 'sulco_inicial', s0));
      for k in 2..vd loop
        l := frota.enviar_recapagem(jsonb_build_object('id_fornecedor', 'df3', 'data_envio', pneus.est_hoje() - 200 - (vd - k) * 250 - 20, 'previsao_retorno', pneus.est_hoje() - 200 - (vd - k) * 250 - 8, 'nf', 'R' || n || k, 'pneus', jsonb_build_array(p)));
        update frota.pneu_recapagens_itens set resultado = 'Aprovada', data_retorno = pneus.est_hoje() - 200 - (vd - k) * 250 - 7, custo = 640 + k * 15, desenho = 'Misto', marca_banda = 'Banda Modelo', sulco_inicial = s0 - 1, garantia_meses = 12 where id_lote = l and id_pneu = p;
        select id_os into f from frota.pneu_recapagens_lotes where id_lote = l; perform frota.demo_fecha(f, frota.demo_t(200 + (vd - k) * 250 + 7, 9), 1, null, 0, 'du3');
        perform set_config('frota.interno', '1', true); update frota.pneu_vidas set km_anterior = 42000 - k * 1500 where id_pneu = p and vida = k - 1; update frota.pneus set km_anterior = km_anterior + 42000 - k * 1500 where id_pneu = p; perform set_config('frota.interno', '', true);
      end loop;
    end loop;
  end loop;
  for k in 1..8 loop -- estoque
    n := n + 1; perform frota.cadastrar_pneu(jsonb_build_object('id_pneu', 'dt' || lpad(n::text, 3, '0'), 'numero_fogo', 'DF' || lpad(n::text, 4, '0'), 'marca', 'Marca P', 'medida', case when k > 6 then '215/75 R17.5' else '275/80 R22.5' end, 'desenho', 'Misto', 'dot', '2026', 'aquisicao', case when k = 6 then 'Carcaça' else 'Novo' end, 'id_fornecedor', 'df5', 'nf', '21' || k, 'data_compra', pneus.est_hoje() - 60, 'valor_compra', case when k = 6 then 420 else 2500 end, 'sulco_inicial', case when k = 6 then 4 when k > 6 then 14 else 18 end));
  end loop;
end $$;

-- 180 dias de operação
do $$ declare v record; d int; km numeric; h numeric; kmd numeric; o text; q numeric; m record; ini numeric; i int; kl numeric; lt text; rs jsonb; s numeric; psi numeric; r numeric; begin
  for v in select x.*, right(x.id_veiculo, 2)::int n from frota.veiculos x order by id_veiculo loop
    ini := 20000 + v.n * 7300; kmd := case when v.categoria = 'Implemento' then 60 when v.n = 10 then 140 else 70 + v.n * 6 end; km := ini; h := 3000 + v.n * 410;
    rs := frota.movimentar_pneus(jsonb_build_object('em', frota.demo_t(180, 6), 'leituras', jsonb_build_object(v.id_veiculo, km), 'itens', (select jsonb_agg(jsonb_build_object('id_pneu', t.id_pneu, 'id_veiculo', v.id_veiculo, 'posicao', l.posicao)) from (select y.posicao, row_number() over (order by z.id_veiculo, y.ordem) rn, z.id_veiculo from frota.veiculos z join frota.veiculo_posicoes_layout y using (id_veiculo)) l join frota.pneus t on t.id_pneu = 'dt' || lpad(l.rn::text, 3, '0') where l.id_veiculo = v.id_veiculo)));
    perform frota.demo_fecha(rs->>'id_os', frota.demo_t(180, 7), 2, null, 0, 'du3');
    for d in reverse 179..0 loop
      if v.n = 4 and d < 6 then exit; end if; -- parado aguardando peça
      km := km + round(kmd * (0.85 + 0.3 * ((d * 7 + v.n * 3) % 10) / 10.0)); h := h + 6 + (d + v.n) % 3;
      if v.categoria <> 'Implemento' and d % 2 = 1 then
        kl := (v.km_l_min + v.km_l_max) / 2 * (0.95 + ((d + v.n) % 9) / 80.0); if v.n = 3 and d = 21 then kl := kl * 0.45; end if; -- consumo fora da faixa
        lt := (frota.ler_painel(v.id_veiculo, km, h, 'abastecimento', frota.demo_t(d, 17))).id_leitura; q := round(least(v.tanque_l, 2 * kmd / kl), 1);
        insert into frota.abastecimentos (id_veiculo, id_leitura, tipo, id_fornecedor, documento, id_motorista, litros_diesel, preco_diesel, litros_arla, preco_arla) values (v.id_veiculo, lt, case when d % 4 = 1 then 'Interno' else 'Externo' end, case when d % 4 = 1 then null else 'df4' end, 'NF' || v.n || d, 'dp' || (7 + v.n % 2), q, 5.98 + (180 - d) * 0.002, round(q * 0.045, 1), 3.4);
      elsif v.categoria = 'Implemento' and d % 7 = 0 then perform frota.ler_painel(v.id_veiculo, km, null, 'manual', frota.demo_t(d, 17)); end if;
      if (d + v.n) % 7 = 0 and not (v.n in (6, 7) and d < 9) then -- calibração semanal; dois veículos atrasados
        for m in select x.*, l.funcao, frota.alvo_psi(x.id_veiculo, x.posicao, x.id_pneu) alvo from frota.pneu_movimentacoes x join frota.veiculo_posicoes_layout l using (id_veiculo, posicao) where x.id_veiculo = v.id_veiculo and x.data_saida is null and x.roda loop
          psi := m.alvo - ((d / 7 + right(m.id_pneu, 2)::int) % 4); if m.id_veiculo = 'dv02' and m.posicao = 'TEI' and d < 25 then psi := m.alvo * 0.82; end if; -- microvazamento
          insert into frota.pneu_calibracoes (id_pneu, id_veiculo, posicao, data_hora, psi_encontrada, psi_ajustada, itens) values (m.id_pneu, m.id_veiculo, m.posicao, frota.demo_t(d, 6), psi, m.alvo, '{"valvula": true, "tampa": true, "pedra": false, "corte": false}');
        end loop; end if;
      if (d + v.n) % 30 = 0 then
        for m in select x.*, z.sulco_inicial s0, k.km_parcial_vida kv from frota.pneu_movimentacoes x join frota.pneus p using (id_pneu) join frota.pneu_vidas z on z.id_pneu = p.id_pneu and z.vida = p.vida_atual join frota.vw_pneu_km k on k.id_pneu = p.id_pneu where x.id_veiculo = v.id_veiculo and x.data_saida is null and x.roda loop
          r := case when v.n in (1, 5) then 1500 else 2600 + right(m.id_pneu, 2)::int * 23 end; if m.id_veiculo = 'dv08' and m.posicao = 'TDE' then r := r / 2.2; end if;
          s := greatest(1.8, round(m.s0 - m.kv / r, 1));
          insert into frota.pneu_inspecoes_sulco (id_pneu, vida, data_hora, ombro_interno, centro_interno, centro_externo, ombro_externo, desgaste) values (m.id_pneu, m.vida, frota.demo_t(d, 17.5), s + 0.1, s + 0.2, s + 0.2, s, case when m.id_veiculo = 'dv03' and m.posicao = 'DE' and d < 40 then 'Unilateral' else 'Regular' end);
        end loop; end if;
      if v.categoria <> 'Implemento' and d % 3 = 0 and not (v.n = 6 and d = 0) then
        insert into frota.checklists_diarios (id_veiculo, id_motorista, momento, data_hora, itens) select v.id_veiculo, 'dp' || (7 + v.n % 2), 'Saída', frota.demo_t(d, 5.5), jsonb_agg(jsonb_build_object('item', c->>'item', 'resultado', case when c->>'item' = 'Espelhos e câmera de ré' and d = 30 then 'Não Conforme' else 'Conforme' end)) from frota.parametros g, jsonb_array_elements(g.valor) c where g.nome = 'checklist_itens'; end if;
    end loop;
  end loop;
end $$;

-- oficina: histórico, preventivas e o que está aberto hoje
insert into frota.planos_preventiva (id_plano, nome, categoria, intervalo_km, intervalo_h, intervalo_dias, hh_estimado, itens) values
  ('dpl1', 'Troca de óleo e filtros', null, 10000, 500, 180, 3, '[{"grupo":"Motor","item":"Trocar óleo do motor","critico":true},{"grupo":"Motor","item":"Trocar filtro de óleo","critico":true},{"grupo":"Combustível","item":"Trocar filtros de combustível e separador","critico":true},{"grupo":"Ar","item":"Verificar filtro de ar primário e secundário"},{"grupo":"Pós-tratamento","item":"Verificar filtro de Arla, SCR, DPF e EGR"}]'),
  ('dpl2', 'Freios e suspensão', null, 15000, null, 120, 4, '[{"grupo":"Freios","item":"Medir lonas e tambores","critico":true},{"grupo":"Freios","item":"Testar cuícas, válvulas e secador","critico":true},{"grupo":"Suspensão","item":"Verificar molas, buchas e amortecedores"}]'),
  ('dpl3', 'Hidráulico e PTO', 'Pesado', null, 1000, 365, 2, '[{"grupo":"Hidráulico","item":"Verificar mangueiras, bomba e cilindros","critico":true},{"grupo":"PTO","item":"Testar acionamento da tomada de força"}]');
do $$ declare v record; o text; i text; pl text; d int; x record; begin
  for v in select y.*, right(y.id_veiculo, 2)::int n from frota.veiculos y where y.categoria <> 'Implemento' order by 1 loop
    foreach pl in array array['dpl1', 'dpl2'] loop
      d := case pl when 'dpl1' then 8 + v.n * 7 else 20 + v.n * 11 end; -- idades diferentes: em dia, perto e vencida
      o := frota.abrir_os(v.id_veiculo, 'Preventiva', 'preventiva', 'plano:' || pl, (select nome from frota.planos_preventiva where id_plano = pl), true, false, 'Normal', pl, frota.demo_t(d, 7));
      if pl = 'dpl1' then for x in select * from (values ('de01', 18), ('de02', 1), ('de03', 1)) t(p, q) loop
        insert into frota.os_itens_pecas (id_os, id_produto, quantidade, garantia_dias, garantia_km) values (o, x.p, x.q, case when x.p <> 'de01' then 90 end, case when x.p <> 'de01' then 10000 end) returning id_item into i; perform frota.baixar_peca(i, 'dl1', 'ds1', pneus.est_hoje() - d); end loop; end if;
      perform frota.demo_fecha(o, frota.demo_t(d, 7.5), 3, null, 0, case when v.n % 2 = 0 then 'du1' else 'du2' end);
    end loop;
  end loop;
  for x in select * from (values ('dv01', 150, 'Corretiva Programada', 'Vazamento de ar na cuíca traseira', 'Freios|Ar comprimido|Cuíca|Vazamento de ar|Diafragma furado', 'de07', 1, 2.0, 3), ('dv03', 133, 'Corretiva Emergencial (Socorro)', 'Mangueira do compactador rompida em rota', 'Hidráulico e PTO|Circuito hidráulico|Mangueira hidráulica|Vazamento de óleo|Atrito ou ressecamento', 'de09', 1, 2.5, 6), ('dv03', 71, 'Corretiva Emergencial (Socorro)', 'Mangueira hidráulica com vazamento', 'Hidráulico e PTO|Circuito hidráulico|Mangueira hidráulica|Vazamento de óleo|Atrito ou ressecamento', 'de09', 1, 2.0, 0),
      ('dv05', 98, 'Corretiva Programada', 'Lonas no limite', 'Freios|Roda|Lona ou pastilha|Baixa eficiência de frenagem|Desgaste natural', 'de06', 2, 4.0, 20), ('dv02', 64, 'Corretiva Emergencial (Socorro)', 'Não dá partida', 'Elétrico|Carga e partida|Bateria|Não dá partida|Fim de vida útil', 'de10', 1, 1.0, 2), ('dv07', 46, 'Corretiva Programada', 'Bateria não carrega', 'Elétrico|Carga e partida|Alternador|Bateria não carrega|Desgaste natural', 'de08', 1, 3.0, 26)) t(v, d, tipo, txt, causa, peca, q, hh, espera) loop
    o := frota.abrir_os(x.v, x.tipo, 'manual', null, x.txt, true, false, 'Alta', null, frota.demo_t(x.d, 8)); insert into frota.os_itens_pecas (id_os, id_produto, quantidade, garantia_dias, garantia_km, recondicionada) values (o, x.peca, x.q, 180, 20000, x.peca = 'de08') returning id_item into i; perform frota.baixar_peca(i, 'dl1', 'ds1', pneus.est_hoje() - x.d);
    perform frota.demo_fecha(o, frota.demo_t(x.d, 8.5), x.hh, frota.demo_causa(x.causa), x.espera, 'du1');
  end loop;
  o := frota.abrir_os('dv09', 'Corretiva Programada', 'manual', null, 'Folga no cardã', true, false, 'Normal', null, frota.demo_t(53, 8)); insert into frota.os_servicos_terceiros (id_os, id_fornecedor, data, nf, descricao, valor, garantia_dias, garantia_km) values (o, 'df2', pneus.est_hoje() - 53, '5501', 'Troca de cruzetas e balanceamento do cardã', 1850, 90, 15000); perform frota.demo_fecha(o, frota.demo_t(53, 9), 6, frota.demo_causa('Transmissão|Cardã|Cruzeta|Vibração|Falta de lubrificação'));
  o := frota.abrir_os('dv04', 'Corretiva Programada', 'manual', null, 'Lonas e cuícas do eixo traseiro', true, false, 'Alta', null, frota.demo_t(5, 8)); update frota.os set status = 'Triagem/Diagnóstico', status_em = frota.demo_t(5, 9) where id_os = o; update frota.os set status = 'Aguardando Peça/Aprovação', status_em = frota.demo_t(5, 10), hh_estimado = 6 where id_os = o;
  insert into frota.os_itens_pecas (id_os, id_produto, quantidade) values (o, 'de07', 6) returning id_item into i; perform frota.baixar_peca(i, 'dl1', 'ds1'); -- sem saldo: vira requisição de compra
end $$;
insert into frota.veiculo_documentos (id_veiculo, tipo, numero, emissao, vencimento) select id_veiculo, t, 'D' || right(id_veiculo, 2) || left(t, 1), pneus.est_hoje() - 340, pneus.est_hoje() + (right(id_veiculo, 2)::int * 23 + length(t) * 5) - 45 from frota.veiculos, unnest(array['CRLV', 'Tacógrafo', 'Seguro']) t where categoria <> 'Implemento';
insert into frota.laudos_preditiva (id_veiculo, tipo, data, componente, resultado, medidas, id_fornecedor) values ('dv01', 'Análise de óleo', pneus.est_hoje() - 30, 'Motor', 'Normal', '{"ferro_ppm": 28, "silicio_ppm": 9, "agua_pct": 0.05}', 'df2'), ('dv05', 'Análise de óleo', pneus.est_hoje() - 12, 'Motor', 'Crítico', '{"ferro_ppm": 142, "silicio_ppm": 38, "agua_pct": 0.3}', 'df2'), ('dv02', 'Bateria', pneus.est_hoje() - 60, 'Bateria', 'Atenção', '{"tensao_v": 12.1}', null);
insert into frota.checklists_diarios (id_veiculo, id_motorista, momento, data_hora, itens) select 'dv06', 'dp7', 'Saída', frota.demo_t(0, 5.5), jsonb_agg(jsonb_build_object('item', c->>'item', 'resultado', case when c->>'item' = 'Freios' then 'Não Conforme' else 'Conforme' end, 'obs', case when c->>'item' = 'Freios' then 'Pedal baixo' end)) from frota.parametros g, jsonb_array_elements(g.valor) c where g.nome = 'checklist_itens';

-- borracharia: rodízio, transferência, conserto, lote em andamento, lote atrasado e sucata
do $$ declare rs jsonb; k jsonb; a text; b text; e text; g text; l text; an text; s text; kmx numeric; begin
  select km_total into kmx from frota.vw_contador_atual where id_veiculo = 'dv01'; select id_pneu into a from frota.pneu_movimentacoes where id_veiculo = 'dv01' and posicao = 'DE' and data_saida is null; select id_pneu into b from frota.pneu_movimentacoes where id_veiculo = 'dv01' and posicao = 'DD' and data_saida is null;
  rs := frota.movimentar_pneus(jsonb_build_object('leituras', jsonb_build_object('dv01', kmx), 'itens', jsonb_build_array(jsonb_build_object('id_pneu', a, 'id_veiculo', 'dv01', 'posicao', 'DD'), jsonb_build_object('id_pneu', b, 'id_veiculo', 'dv01', 'posicao', 'DE'))));
  select odometro_km into kmx from frota.vw_contador_atual where id_veiculo = 'dv05'; select id_pneu into e from frota.pneu_movimentacoes where id_veiculo = 'dv05' and posicao = 'TEE' and data_saida is null; select id_pneu into g from frota.pneu_movimentacoes where id_veiculo = 'dv05' and posicao = 'TEI' and data_saida is null; select id_pneu into s from frota.pneus where numero_fogo = (select max(numero_fogo) from frota.pneus where medida like '275%' and aquisicao = 'Novo' and status = 'Estoque (Novo)');
  rs := frota.movimentar_pneus(jsonb_build_object('leituras', jsonb_build_object('dv05', kmx), 'itens', jsonb_build_array(jsonb_build_object('id_pneu', e, 'destino', 'Conserto', 'motivo', 'Prego na banda'), jsonb_build_object('id_pneu', s, 'id_veiculo', 'dv05', 'posicao', 'TEE'))));
  insert into frota.pneu_consertos (id_pneu, vida, id_os, data, tipo, custo) values (e, 1, rs->>'id_os', pneus.est_hoje(), 'Vulcanização', 120);
  l := frota.enviar_recapagem(jsonb_build_object('id_fornecedor', 'df3', 'data_envio', pneus.est_hoje() - 25, 'previsao_retorno', pneus.est_hoje() - 10, 'nf', 'R900', 'pneus', (select jsonb_agg(id_pneu) from (select id_pneu from frota.pneus where aquisicao = 'Carcaça') z))); -- atrasado
  -- estouro de um pneu de estepe, com foto e aprovação
  select id_pneu into a from frota.pneu_movimentacoes where id_veiculo = 'dv02' and posicao = 'EST' and data_saida is null; select odometro_km into kmx from frota.vw_contador_atual where id_veiculo = 'dv02';
  rs := frota.movimentar_pneus(jsonb_build_object('leituras', jsonb_build_object('dv02', kmx), 'itens', jsonb_build_array(jsonb_build_object('id_pneu', a, 'destino', 'Sucata', 'motivo', 'Corte lateral'))));
  insert into frota.anexos (entidade, id_registro, nome, tipo, arquivo) values ('pneus', a, 'foto-demo.gif', 'image/gif', decode('47494638396101000100800000000000ffffff21f90401000000002c00000000010001000002024401003b', 'hex')) returning id_anexo into an;
  insert into frota.pneu_sucateamentos (id_pneu, vida, id_os, data, motivo, laudo, id_anexo) values (a, 1, rs->>'id_os', pneus.est_hoje(), 'Corte lateral', 'Corte de 12 cm no costado, sem recuperação.', an); update frota.pneu_sucateamentos set status = 'Aprovado' where id_pneu = a;
end $$;

-- [complemento da Fase 4] pode ser executado sozinho na demonstração já criada
do $$ declare r pneus.est_movimentos; begin
  perform frota.assume(u) from frota.usuarios_perfis u where u.id_usuario = 'link-gestor';
  if exists (select from pneus.est_produtos where id = 'de11') then return; end if;
  perform set_config('frota.migrando', '1', true); update frota.pneu_movimentacoes m set tipo = 'Implantação' where m.tipo = 'Montagem' and m.data_entrada = (select min(x.data_entrada) from frota.pneu_movimentacoes x); perform set_config('frota.migrando', '', true); -- a primeira montagem é a carga inicial da frota
  insert into pneus.est_produtos (id, codigo, nome, unidade, minimo, categoria, criado_por) values ('de11', '9011', 'Diesel S10 (tanque próprio)', 'L', 2000, 'Combustíveis, Arla e Lubrificantes', 'Demo'), ('de12', '9012', 'Arla 32 (tanque próprio)', 'L', 200, 'Combustíveis, Arla e Lubrificantes', 'Demo');
  r.lote := 'demo-tanque'; r.tipo := 'entrada'; r.sinal := 1; r.local := 'dl1'; r.data := pneus.est_hoje() - 10; r.fornecedor := 'df4'; r.nota := '1002'; r.por := 'Demo'; r.papel := 'gestor';
  r.id := 'demo-tq-1'; r.produto := 'de11'; r.quantidade := 9000; r.custo := 5.92; perform pneus.est_lanca(r); r.id := 'demo-tq-2'; r.produto := 'de12'; r.quantidade := 900; r.custo := 3.10; r.total := null; perform pneus.est_lanca(r);
  update frota.parametros set valor = '{"diesel": "de11", "arla": "de12", "local": "dl1", "setor": "ds3"}' where nome = 'tanque';
  insert into frota.preventiva_execucoes select o.id_os, o.id_plano, o.id_veiculo, case when hashtext(o.id_veiculo || o.id_plano) % 4 = 0 then frota.dia(o.concluida_em) - 6 end, frota.dia(o.concluida_em) from frota.os o where o.id_plano is not null and o.status = 'Encerrada' on conflict do nothing; -- uma parte feita com atraso
end $$;
-- [fim do complemento]
select frota.verificar_vencimentos();
update frota.usuarios_perfis set pin_resumo = extensions.crypt('1234', extensions.gen_salt('bf', 6)); -- PIN de todos na demonstração: 1234
update frota.parametros set valor = 'true' where nome in ('em_uso', 'demonstracao'); delete from frota.parametros where nome = 'em_uso_desde';
drop function frota.demo_t(int, numeric); drop function frota.demo_causa(text); drop function frota.demo_fecha(text, timestamptz, numeric, text, numeric, text);
commit;

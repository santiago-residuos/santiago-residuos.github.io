-- Manutenção diesel e pneus: travas, disparos de OS, auditoria, operações e migração. Executar depois de banco-frota.sql. Pode ser executado mais de uma vez.
-- Erro de regra usa o código FR001 e a mensagem já vai pronta para a tela.

create or replace function frota.falha(m text) returns void language plpgsql set search_path = '' as $$ begin raise exception '%', m using errcode = 'FR001'; end $$;
create or replace function frota.par(n text) returns numeric language sql stable set search_path = '' as $$ select (valor #>> '{}')::numeric from frota.parametros where nome = n $$;

-- ===== Quem está gravando =====
-- entrar() confere o link e guarda a pessoa na transação; as travas e a auditoria leem daqui
create or replace function frota.eu(k text) returns text language sql stable set search_path = '' as $$ select nullif(current_setting('frota.' || k, true), '') $$;
create or replace function frota.sou(perfis text[]) returns boolean language sql stable set search_path = '' as $$ select coalesce(frota.eu('perfil') = any (perfis || array['Administrador']), false) $$;
create or replace function frota.exige(perfis text[], o_que text) returns void language plpgsql stable set search_path = '' as $$
begin if not frota.sou(perfis) then perform frota.falha('Seu perfil não permite ' || o_que || '.'); end if; end $$;
create or replace function frota.assume(u frota.usuarios_perfis) returns void language plpgsql set search_path = '' as $$
begin perform set_config('frota.id', u.id_usuario, true), set_config('frota.nome', u.nome, true), set_config('frota.perfil', u.perfil, true); end $$;
create or replace function frota.entrar(chave text) returns frota.usuarios_perfis language plpgsql security definer set search_path = '' as $$
declare u frota.usuarios_perfis; p text;
begin
  select * into u from frota.usuarios_perfis x where x.chave_resumo = sha256(convert_to(coalesce(chave, ''), 'UTF8')) and x.ativo;
  if not found then select x.* into u from frota.sessoes s join frota.usuarios_perfis x using (id_usuario) where s.resumo = sha256(convert_to(coalesce(chave, ''), 'UTF8')) and s.ate > clock_timestamp() and x.ativo; end if;
  if not found then -- os dois links antigos continuam valendo
    p := pneus.papel_de(chave);
    select * into u from frota.usuarios_perfis x where x.id_usuario = 'link-' || p and x.ativo;
    if not found then perform frota.falha('Link inválido ou desativado. Peça um novo ao gestor.'); end if;
  end if;
  perform frota.assume(u); return u;
end $$;
insert into frota.usuarios_perfis (id_usuario, nome, perfil) values ('link-gestor', 'Gestor (link geral)', 'Administrador'), ('link-inspetor', 'Inspetor (link geral)', 'Borracheiro / Técnico de Pneus') on conflict do nothing;

-- ===== Auditoria =====
create or replace function frota.numero(v numeric) returns text language sql immutable set search_path = '' as $$ select rtrim(translate(to_char(v, 'FM999,999,999,990.9'), ',.', '.,'), ',') $$; -- 12.345,6 nas mensagens
create or replace function frota.tg_audita() returns trigger language plpgsql security definer set search_path = '' as $$
declare a jsonb; n jsonb; fora text[] := array['chave_resumo', 'pin_resumo', 'pin_erros', 'pin_bloqueado_ate', 'arquivo', 'alterado']; id text; ac text; c text;
begin
  if frota.eu('migrando') = '1' then return null; end if;
  if tg_op <> 'INSERT' then a := to_jsonb(old) - fora; end if;
  if tg_op <> 'DELETE' then n := to_jsonb(new) - fora; end if;
  if tg_op = 'UPDATE' and a = n then
    if to_jsonb(old)->'chave_resumo' is not distinct from to_jsonb(new)->'chave_resumo' and to_jsonb(old)->'pin_resumo' is not distinct from to_jsonb(new)->'pin_resumo' then return null; end if;
    n := n || '{"acesso": "link ou PIN trocado"}';
  end if;
  foreach c in array tg_argv loop id := concat_ws(' ', id, coalesce(n, a)->>c); end loop;
  ac := case when tg_op = 'DELETE' then 'excluir' when tg_table_name = 'pneu_movimentacoes' then 'movimentação' when tg_table_name = 'pneu_sucateamentos' then 'sucateamento'
    when tg_op = 'INSERT' then 'criar' when a->>'status' is distinct from n->>'status' then 'status' else 'editar' end;
  insert into frota.audit_log (id_usuario, usuario, perfil, entidade, id_registro, acao, valor_anterior, valor_novo, justificativa)
  values (frota.eu('id'), coalesce(frota.eu('nome'), 'Sistema'), frota.eu('perfil'), tg_table_name, id, ac,
    case when tg_op = 'UPDATE' then (select jsonb_object_agg(e.key, e.value) from jsonb_each(a) e where e.value is distinct from n->e.key) else a end,
    case when tg_op = 'UPDATE' then (select jsonb_object_agg(e.key, e.value) from jsonb_each(n) e where e.value is distinct from a->e.key) else n end,
    coalesce(n->>'justificativa', n->>'anulada_motivo', n->>'motivo_cancelamento', n->>'inativo_motivo'));
  return null;
end $$;
do $$ declare r record; begin
  for r in select c.relname t, (select string_agg(quote_literal(a.attname), ', ' order by k.o) from pg_constraint p, unnest(p.conkey) with ordinality k(n, o), pg_attribute a where p.conrelid = c.oid and p.contype = 'p' and a.attrelid = c.oid and a.attnum = k.n) pk
    from pg_class c where c.relnamespace = 'frota'::regnamespace and c.relkind = 'r' and c.relname not in ('audit_log', 'os_transicoes', 'operacoes', 'sessoes') loop
    execute format('create or replace trigger z_audita after insert or update or delete on frota.%I for each row execute function frota.tg_audita(%s)', r.t, r.pk);
  end loop;
  foreach r.t in array array['audit_log', 'os_transicoes'] loop
    execute format('create or replace trigger imutavel before update or delete on frota.%I for each row execute function pneus.est_imutavel()', r.t);
    execute format('create or replace trigger imutavel_t before truncate on frota.%I for each statement execute function pneus.est_imutavel()', r.t);
  end loop;
end $$;

-- exclusão de fato: só administrador, e as chaves estrangeiras barram o que já tem histórico
create or replace function frota.tg_exclui() returns trigger language plpgsql security definer set search_path = '' as $$
begin if frota.eu('migrando') is distinct from '1' and pg_trigger_depth() < 2 then perform frota.exige('{}', 'excluir registros'); end if; return old; end $$; -- dentro de outro gatilho é o próprio sistema refazendo as posições
do $$ declare t text; begin
  for t in select c.relname from pg_class c where c.relnamespace = 'frota'::regnamespace and c.relkind = 'r' and c.relname not in ('audit_log', 'os_transicoes', 'operacoes', 'sessoes') loop
    execute format('create or replace trigger a_exclui before delete on frota.%I for each row execute function frota.tg_exclui()', t); end loop;
end $$;
create or replace function frota.tg_alterado() returns trigger language plpgsql set search_path = '' as $$ begin new.alterado := clock_timestamp(); return new; end $$;
create or replace trigger alterado before update on frota.veiculos for each row execute function frota.tg_alterado();
create or replace trigger alterado before update on frota.pneus for each row execute function frota.tg_alterado();
create or replace trigger alterado before update on frota.usuarios_perfis for each row execute function frota.tg_alterado();

-- ===== Veículo e posições =====
create or replace function frota.tg_layout() returns trigger language plpgsql security definer set search_path = '' as $$
declare d text; i int := 0; k text; pre text; f text; n int := 0; est int := least(4, greatest(0, coalesce((new.outros->>'estepes')::int, 0))); reb boolean := new.eixos like 'Implemento%'; duplos int := 0;
begin
  if tg_op = 'UPDATE' then
    if new.eixos = old.eixos and new.outros->'estepes' is not distinct from old.outros->'estepes' then return null; end if;
    if exists (select from frota.pneu_movimentacoes m where m.id_veiculo = new.id_veiculo) then perform frota.falha('Este veículo já tem histórico de pneus. A configuração de eixos não pode mudar.'); end if;
    delete from frota.veiculo_posicoes_layout where id_veiculo = new.id_veiculo;
  end if;
  k := case new.eixos when '4x2 simples' then 'SS' when '4x2' then 'SD' when '6x2' then 'SDD' when '6x4' then 'SDD' when '8x2' then 'SSDD' when '8x4' then 'SSDD' when 'Implemento 2 eixos' then 'DD' else 'DDD' end;
  foreach d in array string_to_array(k, null) loop
    i := i + 1;
    f := case when reb then 'Livre' when i = 1 or (i = 2 and k like 'SSD%') then 'Direcional' when d = 'D' and duplos = 1 and new.eixos in ('6x2', '8x2') then 'Livre' else 'Tração' end;
    if d = 'S' then
      pre := case when f = 'Direcional' then 'D' else 'T' end || case when f = 'Direcional' and i > 1 then i::text else '' end;
      insert into frota.veiculo_posicoes_layout values (new.id_veiculo, pre || 'E', i, 'Esquerdo', 'Simples', f, null, n + 1), (new.id_veiculo, pre || 'D', i, 'Direito', 'Simples', f, null, n + 2); n := n + 2;
    else
      duplos := duplos + 1; pre := case when reb then 'R' else 'T' end || case when duplos > 1 or reb then duplos::text else '' end; -- TEE no 1º eixo duplo, T2EE no 2º, R1EE no implemento
      insert into frota.veiculo_posicoes_layout values
        (new.id_veiculo, pre || 'EE', i, 'Esquerdo', 'Externo', f, pre || 'EI', n + 1), (new.id_veiculo, pre || 'EI', i, 'Esquerdo', 'Interno', f, pre || 'EE', n + 2),
        (new.id_veiculo, pre || 'DI', i, 'Direito', 'Interno', f, pre || 'DE', n + 3), (new.id_veiculo, pre || 'DE', i, 'Direito', 'Externo', f, pre || 'DI', n + 4); n := n + 4;
    end if;
  end loop;
  for i in 1..est loop insert into frota.veiculo_posicoes_layout values (new.id_veiculo, 'EST' || case when i > 1 then i::text else '' end, 0, 'Estepe', 'Estepe', 'Estepe', null, n + i); end loop;
  return null;
end $$;
create or replace trigger layout after insert or update on frota.veiculos for each row execute function frota.tg_layout();

create or replace function frota.situacao_veiculo(v text) returns void language plpgsql security definer set search_path = '' as $$
declare s text;
begin
  select case when x.parado_motivo is not null then 'Parado / Indisponível' else coalesce((
      select case when o.status = 'Aberta' then 'Parado / Indisponível' when o.status = 'Aguardando Peça/Aprovação' then 'Aguardando Peça' when o.tipo like 'Corretiva%' then 'Em Manutenção Corretiva' else 'Em Manutenção Preventiva' end
      from frota.os o where o.id_veiculo = v and o.para_veiculo and not o.sugestao and o.status not in ('Encerrada', 'Cancelada')
      order by case when o.status = 'Aberta' then 1 when o.status = 'Aguardando Peça/Aprovação' then 2 when o.tipo like 'Corretiva%' then 3 else 4 end limit 1), 'Operando') end
  into s from frota.veiculos x where x.id_veiculo = v;
  update frota.veiculos x set status = s where x.id_veiculo = v and x.status not in (s, 'Desmobilizado');
end $$;

-- ===== Contadores =====
create or replace function frota.tg_leitura() returns trigger language plpgsql security definer set search_path = '' as $$
declare a frota.contadores_leitura; ak frota.contadores_leitura; ah frota.contadores_leitura; p frota.contadores_leitura; mig boolean := coalesce(frota.eu('migrando') = '1', false); q numeric;
begin
  if tg_op = 'UPDATE' then
    if old.anulada_em is not null or (to_jsonb(new) - 'anulada_em' - 'anulada_motivo') <> (to_jsonb(old) - 'anulada_em' - 'anulada_motivo') then perform frota.falha('Leitura gravada não é alterada. Anule e lance outra.'); end if;
    if frota.eu('interno') is distinct from '1' then perform frota.exige('{}', 'anular leitura de contador'); end if;
    if length(trim(coalesce(new.anulada_motivo, ''))) < 10 then perform frota.falha('Explique por que a leitura está sendo anulada (mínimo de 10 letras).'); end if;
    if old.origem = 'troca_painel' and exists (select from frota.contadores_leitura x where x.id_veiculo = old.id_veiculo and x.trecho = old.trecho and x.id_leitura <> old.id_leitura and x.anulada_em is null) then perform frota.falha('Há leituras depois da troca de painel. Anule-as antes.'); end if;
    return new;
  end if;
  perform 1 from frota.veiculos x where x.id_veiculo = new.id_veiculo for update;
  if not found then perform frota.falha('Veículo não encontrado.'); end if;
  if new.data_hora > clock_timestamp() + interval '5 minutes' then perform frota.falha('A data da leitura está no futuro.'); end if;
  new.id_usuario := coalesce(new.id_usuario, frota.eu('id'));
  select * into a from frota.contadores_leitura x where x.id_veiculo = new.id_veiculo and x.anulada_em is null and x.data_hora <= new.data_hora order by x.data_hora desc, x.criado_em desc limit 1;
  select * into ak from frota.contadores_leitura x where x.id_veiculo = new.id_veiculo and x.anulada_em is null and x.data_hora <= new.data_hora and x.odometro_km is not null order by x.data_hora desc, x.criado_em desc limit 1;
  select * into ah from frota.contadores_leitura x where x.id_veiculo = new.id_veiculo and x.anulada_em is null and x.data_hora <= new.data_hora and x.horimetro_h is not null order by x.data_hora desc, x.criado_em desc limit 1;
  if new.origem = 'troca_painel' then
    perform frota.exige('{}', 'registrar troca de painel');
    if length(trim(coalesce(new.justificativa, ''))) < 10 then perform frota.falha('Troca de painel exige justificativa (mínimo de 10 letras).'); end if;
    if exists (select from frota.contadores_leitura x where x.id_veiculo = new.id_veiculo and x.anulada_em is null and x.data_hora > new.data_hora) then perform frota.falha('Já existe leitura depois desta data. A troca de painel precisa ser a mais recente.'); end if;
    if new.km_painel_antigo < ak.odometro_km or new.h_painel_antigo < ah.horimetro_h then perform frota.falha('A última marcação do painel antigo não pode ser menor que a leitura anterior.'); end if;
    new.trecho := coalesce(a.trecho, 0) + 1;
    new.km_total := case when new.odometro_km is not null then coalesce(ak.km_total + coalesce(new.km_painel_antigo, ak.odometro_km) - ak.odometro_km, new.odometro_km) end;
    new.h_total := case when new.horimetro_h is not null then coalesce(ah.h_total + coalesce(new.h_painel_antigo, ah.horimetro_h) - ah.horimetro_h, new.horimetro_h) end;
    return new;
  end if;
  new.trecho := coalesce(a.trecho, (select min(x.trecho) from frota.contadores_leitura x where x.id_veiculo = new.id_veiculo and x.anulada_em is null), 1);
  if new.odometro_km is not null then
    if ak.trecho = new.trecho and new.odometro_km < ak.odometro_km then perform frota.falha(format('O hodômetro informado (%s km) é menor que o de %s (%s km).', frota.numero(new.odometro_km), to_char(ak.data_hora at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), frota.numero(ak.odometro_km))); end if;
    select * into p from frota.contadores_leitura x where x.id_veiculo = new.id_veiculo and x.anulada_em is null and x.data_hora > new.data_hora and x.odometro_km is not null and x.trecho = new.trecho order by x.data_hora, x.criado_em limit 1;
    if found and new.odometro_km > p.odometro_km then perform frota.falha(format('Em %s o hodômetro já marcava %s km. A leitura informada (%s km) é maior.', to_char(p.data_hora at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), frota.numero(p.odometro_km), frota.numero(new.odometro_km))); end if;
    q := (new.odometro_km - ak.odometro_km) / greatest(1, extract(epoch from new.data_hora - ak.data_hora) / 86400);
    if not mig and ak.trecho = new.trecho and q > frota.par('salto_km_dia') and length(trim(coalesce(new.justificativa, ''))) < 10 then perform frota.falha(format('Salto de %s km desde a última leitura. Confira o número ou justifique.', frota.numero(new.odometro_km - ak.odometro_km))); end if;
    new.km_total := case when ak.id_leitura is not null then ak.km_total + new.odometro_km - ak.odometro_km when p.id_leitura is not null then p.km_total - p.odometro_km + new.odometro_km else new.odometro_km end;
  end if;
  if new.horimetro_h is not null then
    if ah.trecho = new.trecho and new.horimetro_h < ah.horimetro_h then perform frota.falha(format('O horímetro informado (%s h) é menor que o de %s (%s h).', frota.numero(new.horimetro_h), to_char(ah.data_hora at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), frota.numero(ah.horimetro_h))); end if;
    p := null; select * into p from frota.contadores_leitura x where x.id_veiculo = new.id_veiculo and x.anulada_em is null and x.data_hora > new.data_hora and x.horimetro_h is not null and x.trecho = new.trecho order by x.data_hora, x.criado_em limit 1;
    if found and new.horimetro_h > p.horimetro_h then perform frota.falha(format('Em %s o horímetro já marcava %s h. A leitura informada (%s h) é maior.', to_char(p.data_hora at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), frota.numero(p.horimetro_h), frota.numero(new.horimetro_h))); end if;
    if not mig and ah.trecho = new.trecho and (new.horimetro_h - ah.horimetro_h) > 1 + frota.par('salto_h_dia') / 24 * extract(epoch from new.data_hora - ah.data_hora) / 3600 and length(trim(coalesce(new.justificativa, ''))) < 10 then perform frota.falha('O horímetro avançou mais horas do que se passaram. Confira o número ou justifique.'); end if;
    new.h_total := case when ah.id_leitura is not null then ah.h_total + new.horimetro_h - ah.horimetro_h when p.id_leitura is not null then p.h_total - p.horimetro_h + new.horimetro_h else new.horimetro_h end;
  end if;
  return new;
end $$;
create or replace trigger regra before insert or update on frota.contadores_leitura for each row execute function frota.tg_leitura();

create or replace view frota.vw_contador_atual with (security_invoker = true) as
  select v.id_veiculo, k.odometro_km, k.km_total, k.data_hora as km_em, h.horimetro_h, h.h_total, h.data_hora as h_em from frota.veiculos v
  left join lateral (select x.* from frota.contadores_leitura x where x.id_veiculo = v.id_veiculo and x.anulada_em is null and x.odometro_km is not null order by x.data_hora desc, x.criado_em desc limit 1) k on true
  left join lateral (select x.* from frota.contadores_leitura x where x.id_veiculo = v.id_veiculo and x.anulada_em is null and x.horimetro_h is not null order by x.data_hora desc, x.criado_em desc limit 1) h on true;

create or replace function frota.ler_painel(v text, km numeric, h numeric, origem text, em timestamptz default null, just text default null) returns frota.contadores_leitura
language plpgsql security definer set search_path = '' as $$
declare r frota.contadores_leitura;
begin
  if km is null and h is null then perform frota.falha('Informe o hodômetro ou o horímetro.'); end if;
  insert into frota.contadores_leitura (id_veiculo, data_hora, odometro_km, horimetro_h, origem, justificativa) values (v, coalesce(em, clock_timestamp()), km, h, origem, just) returning * into r;
  return r;
end $$;

-- ===== OS =====
create or replace function frota.abrir_os(v text, tipo text, origem text, chave text, descricao text, para boolean default false, sugestao boolean default false, prioridade text default 'Normal', plano text default null, em timestamptz default null) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare o frota.os; novo text; p frota.planos_preventiva;
begin
  if chave is not null then
    perform pg_advisory_xact_lock(hashtextextended('frota-os' || coalesce(v, '') || chave, 0));
    select * into o from frota.os x where x.id_veiculo is not distinct from v and x.chave_origem = chave and x.status not in ('Encerrada', 'Cancelada');
    if found then
      update frota.os x set ocorrencias = x.ocorrencias || jsonb_build_object('em', coalesce(em, clock_timestamp()), 'texto', descricao), sugestao = x.sugestao and sugestao, para_veiculo = x.para_veiculo or para,
        parada_inicio = case when para then coalesce(x.parada_inicio, em, clock_timestamp()) else x.parada_inicio end where x.id_os = o.id_os;
      return o.id_os;
    end if;
  end if;
  if plano is not null then select * into p from frota.planos_preventiva x where x.id_plano = plano; end if;
  insert into frota.os (numero, id_veiculo, tipo, origem, chave_origem, descricao, para_veiculo, sugestao, prioridade, id_plano, hh_estimado, aberta_em, status_em, id_solicitante)
  values ('', v, tipo, origem, chave, descricao, para, sugestao, prioridade, plano, p.hh_estimado, coalesce(em, clock_timestamp()), coalesce(em, clock_timestamp()), (select x.id_usuario from frota.usuarios_perfis x where x.id_usuario = frota.eu('id'))) returning id_os into novo;
  insert into frota.os_checklist_itens (id_os, grupo, item, critico) select novo, coalesce(i->>'grupo', 'Geral'), i->>'item', coalesce((i->>'critico')::boolean, false) from jsonb_array_elements(p.itens) i on conflict do nothing;
  return novo;
end $$;

create or replace function frota.tg_os() returns trigger language plpgsql security definer set search_path = '' as $$
declare ano text; ok boolean; fim text[] := array['Encerrada', 'Cancelada'];
begin
  if tg_op = 'INSERT' then
    if new.status <> 'Aberta' then perform frota.falha('Toda OS começa como Aberta.'); end if;
    if new.aberta_em > clock_timestamp() + interval '5 minutes' then perform frota.falha('A data de abertura está no futuro.'); end if;
    perform pg_advisory_xact_lock(740030); ano := to_char(new.aberta_em at time zone 'America/Sao_Paulo', 'YYYY');
    new.numero := 'OS-' || ano || '-' || lpad((select coalesce(max(right(x.numero, 6)::int), 0) + 1 from frota.os x where x.numero like 'OS-' || ano || '-%')::text, 6, '0');
    new.id_centro := coalesce(new.id_centro, (select x.id_centro from frota.veiculos x where x.id_veiculo = new.id_veiculo)); new.status_em := new.aberta_em;
  else
    if old.status = any (fim) then perform frota.falha(format('A %s está %s e não aceita alteração.', old.numero, lower(old.status))); end if;
    new.numero := old.numero; new.alterado := clock_timestamp();
    if new.id_veiculo is distinct from old.id_veiculo then perform frota.falha('O veículo da OS não pode ser trocado. Cancele e abra outra.'); end if;
  end if;
  if new.para_veiculo then new.parada_inicio := coalesce(new.parada_inicio, new.aberta_em); end if;
  if new.id_falha is not null and not exists (select from frota.arvore_falhas x where x.id_falha = new.id_falha and x.nivel = 4) then perform frota.falha('Escolha a falha no nível Defeito/Sintoma.'); end if;
  if new.id_causa_raiz is not null and not exists (select from frota.arvore_falhas x where x.id_falha = new.id_causa_raiz and x.nivel = 5) then perform frota.falha('Escolha a causa no nível Causa Raiz.'); end if;
  if tg_op = 'UPDATE' and new.status <> old.status then
    if new.status_em = old.status_em then new.status_em := clock_timestamp(); end if;
    if new.status_em < old.status_em or new.status_em > clock_timestamp() + interval '5 minutes' then perform frota.falha('A hora da mudança precisa ser depois da etapa anterior e não pode estar no futuro.'); end if;
    ok := case old.status when 'Aberta' then new.status in ('Triagem/Diagnóstico', 'Cancelada') when 'Triagem/Diagnóstico' then new.status in ('Aguardando Peça/Aprovação', 'Em Execução', 'Cancelada')
      when 'Aguardando Peça/Aprovação' then new.status in ('Triagem/Diagnóstico', 'Em Execução', 'Cancelada') when 'Em Execução' then new.status in ('Aguardando Peça/Aprovação', 'Em Teste/Qualidade') when 'Em Teste/Qualidade' then new.status in ('Em Execução', 'Encerrada') end;
    if not coalesce(ok, false) then perform frota.falha(format('A OS não pode passar de %s para %s.', old.status, new.status)); end if;
    if new.status = any (fim) then perform frota.exige(array['PCM', 'Gestor / Engenheiro de Frota'], 'encerrar ou cancelar OS'); else perform frota.exige(array['PCM', 'Gestor / Engenheiro de Frota', 'Mecânico / Técnico', 'Borracheiro / Técnico de Pneus'], 'movimentar OS'); end if;
    new.sugestao := false;
    if new.status = 'Encerrada' then
      if new.id_causa_raiz is null and (new.tipo in ('Preventiva', 'Preditiva', 'Melhoria/Adequação', 'Revisão Legal') or new.origem in ('movimento_pneu', 'recapagem')) then new.id_causa_raiz := 'causa-programada'; end if;
      if new.id_causa_raiz is null then perform frota.falha('Informe a causa raiz para encerrar.'); end if;
      new.concluida_em := coalesce(new.concluida_em, new.status_em);
      if new.teste_ok is distinct from true then perform frota.falha('Confirme o teste operacional para encerrar.'); end if;
      if exists (select from frota.os_checklist_itens x where x.id_os = new.id_os and x.critico and x.resultado in ('Pendente', 'Não Conforme')) then perform frota.falha('Há item crítico do checklist pendente ou não conforme.'); end if;
      if exists (select from frota.os_itens_pecas x where x.id_os = new.id_os and x.status = 'Solicitada') then perform frota.falha('Há peça solicitada sem baixa. Baixe ou cancele o item.'); end if;
      if exists (select from frota.os_mao_obra x where x.id_os = new.id_os and x.fim is null) then perform frota.falha('Há apontamento de horas em aberto.'); end if;
    end if;
    if new.status = 'Cancelada' and length(trim(coalesce(new.motivo_cancelamento, ''))) < 5 then perform frota.falha('Informe o motivo do cancelamento.'); end if;
    if new.status = any (fim) and new.para_veiculo then new.parada_fim := greatest(new.parada_inicio, coalesce(new.parada_fim, new.status_em)); end if;
  end if;
  return new;
end $$;
create or replace trigger regra before insert or update on frota.os for each row execute function frota.tg_os();
create or replace function frota.tg_os_depois() returns trigger language plpgsql security definer set search_path = '' as $$
declare k record;
begin
  if tg_op = 'INSERT' or new.status <> old.status then
    insert into frota.os_transicoes (id_os, de, para, em, id_usuario) values (new.id_os, case when tg_op = 'UPDATE' then old.status end, new.status, new.status_em, frota.eu('id'));
    if tg_op = 'UPDATE' and new.status = 'Encerrada' and new.id_plano is not null and new.id_veiculo is not null then
      select (select x.km_total from frota.contadores_leitura x where x.id_veiculo = new.id_veiculo and x.anulada_em is null and x.km_total is not null and x.data_hora <= new.concluida_em order by x.data_hora desc limit 1) km,
             (select x.h_total from frota.contadores_leitura x where x.id_veiculo = new.id_veiculo and x.anulada_em is null and x.h_total is not null and x.data_hora <= new.concluida_em order by x.data_hora desc limit 1) h into k;
      insert into frota.plano_veiculo as t values (new.id_plano, new.id_veiculo, frota.dia(new.concluida_em), k.km, k.h) on conflict (id_plano, id_veiculo) do update set ultima_data = excluded.ultima_data, ultimo_km = excluded.ultimo_km, ultima_h = excluded.ultima_h;
    end if;
  end if;
  if new.id_veiculo is not null then perform frota.situacao_veiculo(new.id_veiculo); end if;
  return null;
end $$;
create or replace trigger depois after insert or update on frota.os for each row execute function frota.tg_os_depois();

create or replace function frota.tg_os_filho() returns trigger language plpgsql security definer set search_path = '' as $$
declare s text; r jsonb := to_jsonb(coalesce(new, old));
begin
  select x.status into s from frota.os x where x.id_os = r->>'id_os' for share;
  if s in ('Encerrada', 'Cancelada') and not (tg_table_name = 'os_itens_pecas' and tg_op = 'UPDATE' and r->>'status' = 'Devolvida') then perform frota.falha('A OS já foi encerrada ou cancelada e não aceita novos lançamentos.'); end if;
  return coalesce(new, old);
end $$;
do $$ declare t text; begin foreach t in array array['os_checklist_itens', 'os_itens_pecas', 'os_mao_obra', 'os_servicos_terceiros'] loop
  execute format('create or replace trigger b_os_aberta before insert or update or delete on frota.%I for each row execute function frota.tg_os_filho()', t); end loop; end $$;

create or replace function frota.tg_mao_obra() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('frota-tec' || new.id_tecnico, 0));
  if new.valor_hora = 0 then new.valor_hora := coalesce((select x.valor_hora from frota.usuarios_perfis x where x.id_usuario = new.id_tecnico), 0); end if;
  if exists (select from frota.os_mao_obra x where x.id_tecnico = new.id_tecnico and x.id_apontamento <> new.id_apontamento and tstzrange(x.inicio, x.fim) && tstzrange(new.inicio, new.fim)) then perform frota.falha('Este técnico já tem horas apontadas nesse intervalo.'); end if;
  return new;
end $$;
create or replace trigger regra before insert or update on frota.os_mao_obra for each row execute function frota.tg_mao_obra();

-- ===== Peças, serviços e garantia =====
create or replace function frota.tg_garantia() returns trigger language plpgsql security definer set search_path = '' as $$
declare o frota.os; k record; r jsonb := to_jsonb(new); dias int := (r->>'garantia_dias')::int; km numeric := (r->>'garantia_km')::numeric; h numeric := (r->>'garantia_h')::numeric; ini date;
begin
  if tg_table_name = 'os_itens_pecas' then
    if new.status = 'Devolvida' then update frota.garantias_pecas_servicos x set cancelada = true where x.id_item_peca = r->>'id_item' and not x.cancelada; return null; end if;
    if new.status <> 'Baixada' or (tg_op = 'UPDATE' and old.status = 'Baixada') then return null; end if;
  end if;
  if num_nonnulls(dias, km, h) = 0 then return null; end if;
  select * into o from frota.os x where x.id_os = r->>'id_os'; if o.id_veiculo is null then return null; end if;
  select * into k from frota.vw_contador_atual x where x.id_veiculo = o.id_veiculo; ini := coalesce((r->>'data')::date, (select x.data from pneus.est_movimentos x where x.id = r->>'id_movimento'), pneus.est_hoje());
  if num_nonnulls(ini + dias, k.km_total + km, k.h_total + h) = 0 then return null; end if;
  insert into frota.garantias_pecas_servicos (id_veiculo, id_os, tipo, descricao, id_produto, id_fornecedor, id_item_peca, id_servico, inicio, vence_em, vence_km, vence_h)
  values (o.id_veiculo, o.id_os, case when r ? 'id_item' then 'Peça' else 'Serviço' end, coalesce(r->>'descricao', (select x.nome from pneus.est_produtos x where x.id = r->>'id_produto')), r->>'id_produto', r->>'id_fornecedor', r->>'id_item', r->>'id_servico', ini, ini + dias, k.km_total + km, k.h_total + h);
  return null;
end $$;
create or replace trigger garantia after insert or update of status on frota.os_itens_pecas for each row execute function frota.tg_garantia();
create or replace trigger garantia after insert on frota.os_servicos_terceiros for each row execute function frota.tg_garantia();
-- garantias que ainda cobrem o veículo; com produto, só as daquele item (é o alerta ao lançar a peça de novo)
create or replace function frota.garantia_vigente(v text, produto text default null) returns setof frota.garantias_pecas_servicos language sql stable security definer set search_path = '' as $$
  select g.* from frota.garantias_pecas_servicos g left join frota.vw_contador_atual k on k.id_veiculo = g.id_veiculo
  where g.id_veiculo = v and not g.cancelada and (produto is null or g.id_produto = produto) and coalesce(g.vence_em >= pneus.est_hoje(), true) and coalesce(g.vence_km >= k.km_total, true) and coalesce(g.vence_h >= k.h_total, true) $$;

-- baixa no estoque atual; sem saldo, não baixa e abre a requisição de compra
create or replace function frota.baixar_peca(item text, local text, setor text, em date default null) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare i frota.os_itens_pecas; o frota.os; r pneus.est_movimentos; p pneus.est_produtos; g jsonb;
begin
  perform frota.exige(array['Almoxarife', 'PCM', 'Gestor / Engenheiro de Frota'], 'baixar peças');
  select * into i from frota.os_itens_pecas x where x.id_item = item for update; if not found then perform frota.falha('Item não encontrado.'); end if;
  if i.status = 'Baixada' then return jsonb_build_object('ok', true, 'movimento', i.id_movimento); end if;
  if i.status <> 'Solicitada' then perform frota.falha('Este item foi cancelado ou devolvido.'); end if;
  select * into o from frota.os x where x.id_os = i.id_os;
  if o.id_centro is null then perform frota.falha('A OS está sem centro de custo.'); end if;
  g := (select jsonb_agg(jsonb_build_object('descricao', x.descricao, 'os', y.numero, 'vence_em', x.vence_em, 'vence_km', x.vence_km)) from frota.garantia_vigente(o.id_veiculo, i.id_produto) x join frota.os y on y.id_os = x.id_os);
  r.id := 'os-' || i.id_item; r.lote := r.id; r.tipo := 'saida'; r.sinal := -1; r.produto := i.id_produto; r.local := local; r.data := coalesce(em, pneus.est_hoje()); r.quantidade := i.quantidade; r.cliente := setor;
  r.veiculo := o.id_veiculo; r.responsavel := coalesce(frota.eu('nome'), 'Sistema'); r.os := o.numero; r.centro := o.id_centro; r.por := r.responsavel; r.papel := 'gestor';
  begin perform pneus.est_lanca(r);
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'saldo' then perform frota.falha(case sqlerrm when 'inativo' then 'Este produto está inativo.' else 'Produto não encontrado.' end); end if;
    insert into frota.requisicoes_compra (id_produto, quantidade, motivo, id_os, id_usuario) values (i.id_produto, i.quantidade, 'Falta para OS', i.id_os, frota.eu('id')) on conflict do nothing;
    return jsonb_build_object('erro', 'Saldo insuficiente. A requisição de compra foi aberta.', 'requisicao', true, 'garantia', g);
  end;
  select * into r from pneus.est_movimentos x where x.id = 'os-' || i.id_item;
  update frota.os_itens_pecas x set status = 'Baixada', id_movimento = r.id, custo_unitario = r.custo, custo_total = r.total where x.id_item = item;
  select * into p from pneus.est_produtos x where x.id = i.id_produto;
  if p.saldo < p.minimo then insert into frota.requisicoes_compra (id_produto, quantidade, motivo, id_usuario) values (p.id, p.minimo - p.saldo, 'Estoque mínimo', frota.eu('id')) on conflict do nothing; end if;
  perform pneus.est_avisa();
  return jsonb_build_object('ok', true, 'movimento', r.id, 'garantia', g);
end $$;
-- estorno feito no Estoque devolve a peça também na OS
create or replace function frota.tg_estorno() returns trigger language plpgsql security definer set search_path = '' as $$
begin update frota.os_itens_pecas x set status = 'Devolvida' where x.id_movimento = new.estorna and x.status = 'Baixada'; return null; end $$;
create or replace trigger frota_estorno after insert on pneus.est_movimentos for each row when (new.tipo = 'estorno') execute function frota.tg_estorno();

-- ===== Preventivas e documentos =====
create or replace view frota.vw_preventivas with (security_invoker = true) as
  select y.*, case when y.vencida then 'Vencida' when y.proxima then 'Próxima' when y.medidas = 0 then 'Sem dados' else 'Em dia' end as situacao from (
    select p.id_plano, p.nome, v.id_veiculo, v.prefixo, pv.ultima_data, pv.ultimo_km + p.intervalo_km as vence_km, pv.ultima_h + p.intervalo_h as vence_h, pv.ultima_data + p.intervalo_dias as vence_em,
      pv.ultimo_km + p.intervalo_km - k.km_total as falta_km, pv.ultima_h + p.intervalo_h - k.h_total as falta_h, pv.ultima_data + p.intervalo_dias - pneus.est_hoje() as falta_dias,
      num_nonnulls(pv.ultimo_km + p.intervalo_km - k.km_total, pv.ultima_h + p.intervalo_h - k.h_total, pv.ultima_data + p.intervalo_dias) as medidas,
      coalesce(pv.ultimo_km + p.intervalo_km <= k.km_total, false) or coalesce(pv.ultima_h + p.intervalo_h <= k.h_total, false) or coalesce(pv.ultima_data + p.intervalo_dias < pneus.est_hoje(), false) as vencida,
      coalesce(pv.ultimo_km + p.intervalo_km - k.km_total <= p.intervalo_km * frota.par('aviso_preventiva_pct') / 100, false) or coalesce(pv.ultima_h + p.intervalo_h - k.h_total <= p.intervalo_h * frota.par('aviso_preventiva_pct') / 100, false)
        or coalesce(pv.ultima_data + p.intervalo_dias - pneus.est_hoje() <= frota.par('aviso_preventiva_dias'), false) as proxima
    from frota.plano_veiculo pv join frota.planos_preventiva p using (id_plano) join frota.veiculos v on v.id_veiculo = pv.id_veiculo left join frota.vw_contador_atual k on k.id_veiculo = v.id_veiculo
    where pv.ativo and p.ativo and v.ativo and v.status <> 'Desmobilizado') y;

-- liga o plano aos veículos a que se aplica, contando de hoje; a última execução real pode ser ajustada depois
create or replace function frota.aplicar_plano(plano text) returns int language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  perform frota.exige(array['PCM', 'Gestor / Engenheiro de Frota'], 'aplicar planos');
  insert into frota.plano_veiculo select p.id_plano, v.id_veiculo, pneus.est_hoje(), k.km_total, k.h_total from frota.planos_preventiva p join frota.veiculos v on v.ativo and (p.id_veiculo is null or p.id_veiculo = v.id_veiculo)
    and (p.categoria is null or p.categoria = v.categoria) and (p.modelo is null or pneus.est_chave(p.modelo) = pneus.est_chave(v.modelo)) join frota.vw_contador_atual k on k.id_veiculo = v.id_veiculo where p.id_plano = plano and p.ativo on conflict do nothing;
  get diagnostics n = row_count; return n;
end $$;

create or replace function frota.verificar_vencimentos(v text default null) returns int language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0; sug boolean; ch text;
begin
  for r in select x.id_veiculo, 'Preventiva' tipo, 'preventiva' origem, 'plano:' || x.id_plano ch, x.id_plano plano, x.situacao <> 'Vencida' sug, x.nome || case when x.situacao = 'Vencida' then ': vencida' else ': perto do vencimento' end txt
      from frota.vw_preventivas x where x.situacao in ('Vencida', 'Próxima') and (v is null or x.id_veiculo = v)
    union all select d.id_veiculo, 'Revisão Legal', 'documento', 'doc:' || d.id_documento, null, d.vencimento >= pneus.est_hoje(), d.tipo || case when d.vencimento < pneus.est_hoje() then ' vencido em ' else ' vence em ' end || to_char(d.vencimento, 'DD/MM/YYYY')
      from frota.veiculo_documentos d join frota.veiculos w on w.id_veiculo = d.id_veiculo and w.ativo and w.status <> 'Desmobilizado' where d.ativo and d.vencimento <= pneus.est_hoje() + frota.par('aviso_documento_dias')::int and (v is null or d.id_veiculo = v) loop
    -- já aberta: só mexe se deixou de ser sugestão
    if not exists (select from frota.os o where o.id_veiculo = r.id_veiculo and o.chave_origem = r.ch and o.status not in ('Encerrada', 'Cancelada') and (not o.sugestao or r.sug)) then
      perform frota.abrir_os(r.id_veiculo, r.tipo, r.origem, r.ch, r.txt, false, r.sug, case when r.sug then 'Normal' else 'Alta' end, r.plano); n := n + 1; end if;
  end loop;
  return n;
end $$;
create or replace function frota.tg_leitura_depois() returns trigger language plpgsql security definer set search_path = '' as $$
begin if frota.eu('migrando') is distinct from '1' then perform frota.verificar_vencimentos(new.id_veiculo); end if; return null; end $$;
create or replace trigger depois after insert on frota.contadores_leitura for each row execute function frota.tg_leitura_depois();

create or replace function frota.tg_laudo() returns trigger language plpgsql security definer set search_path = '' as $$
begin if new.resultado = 'Crítico' and new.id_os is null then new.id_os := frota.abrir_os(new.id_veiculo, 'Preditiva', 'preditiva', 'laudo:' || new.tipo || coalesce(new.componente, ''), new.tipo || ' com resultado crítico' || coalesce(': ' || new.componente, ''), false, false, 'Alta'); end if; return new; end $$;
create or replace trigger regra before insert on frota.laudos_preditiva for each row execute function frota.tg_laudo();

-- ===== Checklist diário =====
insert into frota.parametros values ('checklist_itens', '[
  {"item":"Freios","critico":true},{"item":"Direção","critico":true},{"item":"Vazamento de óleo, água ou combustível","critico":true},{"item":"Pneus e rodas","critico":true},{"item":"Luzes e sinalização","critico":true},{"item":"Cinto de segurança","critico":true},
  {"item":"Nível do óleo do motor","critico":false},{"item":"Nível do líquido de arrefecimento","critico":false},{"item":"Nível de Arla 32","critico":false},{"item":"Painel sem alerta aceso","critico":false},{"item":"Limpador e para-brisa","critico":false},
  {"item":"Espelhos e câmera de ré","critico":false},{"item":"Extintor, triângulo e macaco","critico":false},{"item":"Sistema hidráulico e PTO","critico":false},{"item":"Documentos do veículo","critico":false}]') on conflict do nothing;
create or replace function frota.tg_checklist() returns trigger language plpgsql security definer set search_path = '' as $$
declare cat jsonb := (select valor from frota.parametros where nome = 'checklist_itens'); ruins text;
begin
  if exists (select from jsonb_array_elements(new.itens) i where coalesce(i->>'resultado', '') not in ('Conforme', 'Não Conforme', 'Não se aplica') or coalesce(i->>'item', '') = '') then perform frota.falha('Responda todos os itens do checklist.'); end if;
  if exists (select from jsonb_array_elements(cat) c where (c->>'critico')::boolean and not exists (select from jsonb_array_elements(new.itens) i where i->>'item' = c->>'item')) then perform frota.falha('Faltou responder um item crítico do checklist.'); end if;
  -- quem diz se o item é crítico é o cadastro, não o aparelho
  new.itens := (select jsonb_agg(i || jsonb_build_object('critico', coalesce((select (c->>'critico')::boolean from jsonb_array_elements(cat) c where c->>'item' = i->>'item'), false)) order by o) from jsonb_array_elements(new.itens) with ordinality t(i, o));
  ruins := (select string_agg(i->>'item', ', ') from jsonb_array_elements(new.itens) i where (i->>'critico')::boolean and i->>'resultado' = 'Não Conforme'); new.critico_reprovado := ruins is not null; new.id_usuario := coalesce(new.id_usuario, frota.eu('id'));
  if ruins is not null then new.id_os := frota.abrir_os(new.id_veiculo, 'Corretiva Emergencial (Socorro)', 'checklist', 'checklist', 'Checklist de ' || lower(new.momento) || ' reprovado: ' || ruins, true, false, 'Imediata', null, new.data_hora); end if;
  return new;
end $$;
create or replace trigger regra before insert on frota.checklists_diarios for each row execute function frota.tg_checklist();

-- ===== Abastecimento =====
create or replace view frota.vw_consumo with (security_invoker = true) as -- um trecho por tanque cheio; parcial soma ao trecho seguinte
  select t.*, case when km > 0 and litros > 0 then round(km / litros, 2) end as km_l, case when horas > 0 then round(litros / horas, 2) end as l_h, case when litros > 0 then round(arla / litros * 100, 2) end as arla_pct, case when km > 0 then round(valor / km, 4) end as custo_km from (
    select c.id_abastecimento, c.id_veiculo, c.data_hora, c.km_total - a.km_total as km, c.h_total - a.h_total as horas, s.litros, s.arla, s.valor from (
      select b.*, l.km_total, l.h_total, lag(b.data_hora) over w as cheio_antes from frota.abastecimentos b join frota.contadores_leitura l using (id_leitura) where b.tanque_cheio and b.litros_diesel > 0 and b.anulado_em is null window w as (partition by b.id_veiculo order by b.data_hora)) c
    join lateral (select l.km_total, l.h_total from frota.abastecimentos b join frota.contadores_leitura l using (id_leitura) where b.id_veiculo = c.id_veiculo and b.data_hora = c.cheio_antes and b.tanque_cheio and b.anulado_em is null limit 1) a on true
    join lateral (select sum(b.litros_diesel) litros, sum(b.litros_arla) arla, sum(b.valor_total) valor from frota.abastecimentos b where b.id_veiculo = c.id_veiculo and b.data_hora > c.cheio_antes and b.data_hora <= c.data_hora and b.anulado_em is null) s on true) t;
create or replace function frota.tg_abastecimento() returns trigger language plpgsql security definer set search_path = '' as $$
declare v frota.veiculos; l frota.contadores_leitura; a record; lt numeric; m numeric; d numeric := frota.par('consumo_desvio_pct') / 100; j boolean := length(trim(coalesce(new.justificativa, ''))) >= 10;
begin
  select * into v from frota.veiculos x where x.id_veiculo = new.id_veiculo; select * into l from frota.contadores_leitura x where x.id_leitura = new.id_leitura;
  if l.id_veiculo is distinct from new.id_veiculo or l.anulada_em is not null then perform frota.falha('A leitura não é deste veículo.'); end if;
  new.data_hora := l.data_hora; new.data := frota.dia(l.data_hora); new.id_usuario := coalesce(new.id_usuario, frota.eu('id')); new.alertas := '{}';
  if v.tanque_l < new.litros_diesel then if not j then perform frota.falha(format('%s litros passam da capacidade do tanque (%s litros). Confira ou justifique.', trim_scale(new.litros_diesel), trim_scale(v.tanque_l))); end if; new.alertas := new.alertas || 'Volume acima do tanque'::text; end if;
  if v.tanque_arla_l < new.litros_arla then if not j then perform frota.falha('O volume de Arla passa da capacidade do tanque. Confira ou justifique.'); end if; new.alertas := new.alertas || 'Arla acima do tanque'::text; end if;
  if new.tanque_cheio and new.litros_diesel > 0 then
    select b.data_hora, x.km_total into a from frota.abastecimentos b join frota.contadores_leitura x using (id_leitura) where b.id_veiculo = new.id_veiculo and b.tanque_cheio and b.litros_diesel > 0 and b.anulado_em is null and b.data_hora < new.data_hora order by b.data_hora desc limit 1;
    if a.km_total is not null and l.km_total is not null then
      lt := new.litros_diesel + coalesce((select sum(b.litros_diesel) from frota.abastecimentos b where b.id_veiculo = new.id_veiculo and b.data_hora > a.data_hora and b.data_hora < new.data_hora and b.anulado_em is null), 0); m := (l.km_total - a.km_total) / lt;
      if m < v.km_l_min * (1 - d) then new.alertas := new.alertas || format('Consumo de %s km/L, abaixo do esperado', replace(round(m, 2)::text, '.', ','))::text; elsif m > v.km_l_max * (1 + d) then new.alertas := new.alertas || format('Consumo de %s km/L, acima do esperado', replace(round(m, 2)::text, '.', ','))::text; end if;
    end if;
  end if;
  return new;
end $$;
create or replace trigger regra before insert on frota.abastecimentos for each row execute function frota.tg_abastecimento();

-- ===== Pneus =====
insert into frota.pneu_parametros_modelo (id_parametro) values ('geral') on conflict do nothing;
create or replace function frota.regra_pneu(p frota.pneus) returns frota.pneu_parametros_modelo language sql stable security definer set search_path = '' as $$
  select x.* from frota.pneu_parametros_modelo x where (x.marca is null or frota.norma(x.marca) = frota.norma(p.marca)) and (x.modelo is null or frota.norma(x.modelo) = frota.norma(p.modelo)) and (x.medida is null or frota.norma(x.medida) = frota.norma(p.medida))
  order by (x.modelo is not null) desc, (x.marca is not null) desc, (x.medida is not null) desc limit 1 $$;

create or replace view frota.vw_pneu_km with (security_invoker = true) as
  select p.id_pneu, p.numero_fogo, p.vida_atual, m.id_veiculo, m.posicao, m.id_movimentacao,
    case when m.id_movimentacao is not null then coalesce(a.km, 0) end as km_parcial_posicao,
    coalesce(v.km_anterior, 0) + coalesce(f.vida, 0) + coalesce(a.km, 0) as km_parcial_vida, p.km_anterior + coalesce(f.total, 0) + coalesce(a.km, 0) as km_total_carcaca
  from frota.pneus p left join frota.pneu_vidas v on v.id_pneu = p.id_pneu and v.vida = p.vida_atual left join frota.pneu_movimentacoes m on m.id_pneu = p.id_pneu and m.data_saida is null
  left join frota.vw_contador_atual k on k.id_veiculo = m.id_veiculo left join lateral (select case when m.roda then greatest(0, k.km_total - m.km_entrada) else 0 end km) a on true
  left join lateral (select sum(x.km_rodado) total, sum(x.km_rodado) filter (where x.vida = p.vida_atual) vida from frota.pneu_movimentacoes x where x.id_pneu = p.id_pneu and x.data_saida is not null) f on true;

create or replace function frota.status_estoque(p text) returns text language sql stable security definer set search_path = '' as $$
  select case when k.km_parcial_vida > 0 then 'Estoque (Meia-Vida)' when k.vida_atual > 1 then 'Estoque (Recapado)' else 'Estoque (Novo)' end from frota.vw_pneu_km k where k.id_pneu = p $$;

-- situação, vida e km anterior só mudam pelas operações abaixo, que ligam frota.interno
create or replace function frota.tg_pneu() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if frota.eu('migrando') = '1' or frota.eu('interno') = '1' then return new; end if;
  if tg_op = 'INSERT' then perform frota.falha('Cadastre o pneu pela operação de cadastro.'); end if;
  if new.status <> old.status or new.vida_atual <> old.vida_atual or new.km_anterior <> old.km_anterior then perform frota.falha('Situação, vida e km do pneu mudam por movimentação, recapagem ou sucateamento.'); end if;
  if not new.ativo and old.ativo then perform frota.exige(array['PCM', 'Gestor / Engenheiro de Frota'], 'inativar pneus');
    if old.status = 'Em Uso (Rodando)' then perform frota.falha('Retire o pneu do veículo antes de inativar.'); end if; end if;
  return new;
end $$;
create or replace trigger regra before insert or update on frota.pneus for each row execute function frota.tg_pneu();
create or replace function frota.por_status(p text, s text) returns void language plpgsql security definer set search_path = '' as $$
declare antes text := coalesce(frota.eu('interno'), '');
begin perform set_config('frota.interno', '1', true); update frota.pneus x set status = s where x.id_pneu = p and x.status <> s; perform set_config('frota.interno', antes, true); end $$;

create or replace function frota.cadastrar_pneu(d jsonb) returns text language plpgsql security definer set search_path = '' as $$
declare p frota.pneus; r frota.pneu_parametros_modelo;
begin
  perform frota.exige(array['PCM', 'Gestor / Engenheiro de Frota', 'Borracheiro / Técnico de Pneus', 'Almoxarife'], 'cadastrar pneus');
  p := jsonb_populate_record(null::frota.pneus, d - 'status'); p.id_pneu := coalesce(p.id_pneu, frota.novo_id()); p.vida_atual := coalesce(p.vida_atual, 1); p.valor_compra := coalesce(p.valor_compra, 0); p.km_anterior := coalesce(p.km_anterior, 0); p.ativo := true; p.aquisicao := coalesce(p.aquisicao, 'Novo');
  if frota.norma(p.numero_fogo) is null then perform frota.falha('Informe o número de fogo.'); end if;
  if exists (select from frota.pneus x where frota.norma(x.numero_fogo) = frota.norma(p.numero_fogo)) then perform frota.falha(format('O número de fogo %s já está cadastrado.', p.numero_fogo)); end if;
  if (d->>'sulco_inicial')::numeric is null then perform frota.falha('Informe o sulco inicial em mm.'); end if;
  if p.aquisicao = 'Novo' and p.vida_atual > 1 then perform frota.falha('Pneu novo começa na 1ª vida.'); end if;
  r := frota.regra_pneu(p); if p.vida_atual > r.limite_vidas then perform frota.falha(format('O limite é de %s vidas.', r.limite_vidas)); end if;
  p.status := case when p.aquisicao = 'Carcaça' or p.km_anterior > 0 then 'Estoque (Meia-Vida)' when p.vida_atual > 1 then 'Estoque (Recapado)' else 'Estoque (Novo)' end; p.criado_em := clock_timestamp(); p.alterado := p.criado_em;
  perform set_config('frota.interno', '1', true); insert into frota.pneus values (p.*); perform set_config('frota.interno', '', true);
  insert into frota.pneu_vidas (id_pneu, vida, data_inicio, sulco_inicial, custo, desenho, marca_banda, id_fornecedor, nf, garantia_meses, garantia_km, km_anterior)
  values (p.id_pneu, p.vida_atual, coalesce(p.data_compra, pneus.est_hoje()), (d->>'sulco_inicial')::numeric, p.valor_compra, p.desenho, d->>'marca_banda', p.id_fornecedor, p.nf, p.garantia_meses, p.garantia_km, coalesce((d->>'km_vida')::numeric, 0));
  return p.id_pneu;
end $$;

-- d: {em, id_os, justificativa, leituras: {veículo: km}, itens: [{id_pneu, id_veiculo, posicao} ou {id_pneu, destino, motivo}]}
-- Tudo ou nada: primeiro saem todos os pneus citados, depois entram. É isso que permite o rodízio em lote.
create or replace function frota.movimentar_pneus(d jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare em timestamptz := coalesce((d->>'em')::timestamptz, clock_timestamp()); lote text := coalesce(d->>'lote', frota.novo_id()); just text := nullif(trim(coalesce(d->>'justificativa', '')), ''); i jsonb; p frota.pneus; o frota.pneu_movimentacoes; ls jsonb := '{}'; l frota.contadores_leitura; os text := d->>'id_os'; v text; ps frota.veiculo_posicoes_layout;
  r frota.pneu_parametros_modelo; al text[]; x record; tp text; ini text; saida jsonb := '[]'; avisos text[] := '{}';
begin
  perform frota.exige(array['PCM', 'Gestor / Engenheiro de Frota', 'Borracheiro / Técnico de Pneus'], 'movimentar pneus');
  if exists (select from frota.pneu_movimentacoes m where m.lote = lote) then return jsonb_build_object('ok', true, 'repetido', true); end if; -- reenvio da fila offline
  if coalesce(jsonb_array_length(d->'itens'), 0) = 0 then perform frota.falha('Escolha ao menos um pneu.'); end if;
  if (select count(*) <> count(distinct y->>'id_pneu') from jsonb_array_elements(d->'itens') y) then perform frota.falha('O mesmo pneu aparece duas vezes.'); end if;
  if (select count(*) <> count(distinct (y->>'id_veiculo', y->>'posicao')) from jsonb_array_elements(d->'itens') y where y ? 'posicao') then perform frota.falha('A mesma posição foi escolhida para dois pneus.'); end if;
  perform 1 from frota.pneus y where y.id_pneu in (select z->>'id_pneu' from jsonb_array_elements(d->'itens') z) order by y.id_pneu for update;
  -- uma leitura por veículo envolvido
  for v in select distinct w from (select y->>'id_veiculo' w from jsonb_array_elements(d->'itens') y union select m.id_veiculo from frota.pneu_movimentacoes m where m.data_saida is null and m.id_pneu in (select z->>'id_pneu' from jsonb_array_elements(d->'itens') z)) q where w is not null order by w loop
    if (d->'leituras'->>v)::numeric is null then perform frota.falha('Informe o hodômetro de cada veículo envolvido.'); end if;
    l := frota.ler_painel(v, (d->'leituras'->>v)::numeric, null, 'pneu', em, just); ls := ls || jsonb_build_object(v, jsonb_build_object('id', l.id_leitura, 'km', l.km_total)); ini := coalesce(ini, v);
  end loop;
  if os is null then os := frota.abrir_os(ini, 'Pneus / Borracharia / Alinhamento', 'movimento_pneu', null, 'Movimentação de pneus lançada sem OS', false, false, 'Normal', null, em);
  elsif not exists (select from frota.os y where y.id_os = os and y.status not in ('Encerrada', 'Cancelada')) then perform frota.falha('A OS informada não existe ou já foi encerrada.'); end if;
  for i in select y from jsonb_array_elements(d->'itens') y loop -- saídas
    select * into p from frota.pneus y where y.id_pneu = i->>'id_pneu'; if not found then perform frota.falha('Pneu não encontrado.'); end if;
    o := null; select * into o from frota.pneu_movimentacoes m where m.id_pneu = p.id_pneu and m.data_saida is null;
    if o.id_movimentacao is null and not (i ? 'posicao') and p.status = 'Sucateado / Descartado' then perform frota.falha(format('O pneu %s já foi sucateado.', p.numero_fogo)); end if;
    if o.id_movimentacao is null and i ? 'posicao' and (p.status not like 'Estoque%' or not p.ativo) then perform frota.falha(format('O pneu %s está em "%s" e não pode ser montado.', p.numero_fogo, p.status)); end if;
    if o.id_movimentacao is not null then
      if o.id_veiculo = i->>'id_veiculo' and o.posicao = i->>'posicao' then perform frota.falha(format('O pneu %s já está nessa posição.', p.numero_fogo)); end if;
      if not (i ? 'posicao') and coalesce(i->>'destino', '') not in ('Estoque', 'Conserto', 'Recapagem', 'Sucata', 'Laudo/Garantia') then perform frota.falha('Escolha o destino do pneu retirado.'); end if;
      update frota.pneu_movimentacoes m set data_saida = greatest(em, o.data_entrada), id_leitura_saida = ls->o.id_veiculo->>'id', km_saida = (ls->o.id_veiculo->>'km')::numeric, id_os_saida = os,
        destino = case when i ? 'posicao' then case when i->>'id_veiculo' = o.id_veiculo then 'Outra posição' else 'Outro veículo' end else i->>'destino' end, motivo_saida = i->>'motivo' where m.id_movimentacao = o.id_movimentacao;
      if em < o.data_entrada then perform frota.falha('A data é anterior à montagem do pneu.'); end if;
      saida := saida || jsonb_build_object('p', p.id_pneu, 'v', o.id_veiculo);
    end if;
    if not (i ? 'posicao') then
      perform frota.por_status(p.id_pneu, case i->>'destino' when 'Estoque' then frota.status_estoque(p.id_pneu) when 'Conserto' then 'Em Conserto' when 'Recapagem' then 'Em Recapagem' else 'Aguardando Laudo/Garantia' end);
    end if;
  end loop;
  for i in select y from jsonb_array_elements(d->'itens') y where y ? 'posicao' loop -- entradas
    select * into p from frota.pneus y where y.id_pneu = i->>'id_pneu'; r := frota.regra_pneu(p); al := '{}';
    select * into ps from frota.veiculo_posicoes_layout y where y.id_veiculo = i->>'id_veiculo' and y.posicao = i->>'posicao';
    if not found then perform frota.falha(format('O veículo não tem a posição %s. O limite de pneus dele é %s.', i->>'posicao', (select count(*) from frota.veiculo_posicoes_layout y where y.id_veiculo = i->>'id_veiculo' and y.funcao <> 'Estepe'))); end if;
    select q.numero_fogo into x from frota.pneu_movimentacoes m join frota.pneus q using (id_pneu) where m.id_veiculo = i->>'id_veiculo' and m.posicao = i->>'posicao' and m.data_saida is null;
    if found then perform frota.falha(format('A posição %s já está ocupada pelo pneu %s.', i->>'posicao', x.numero_fogo)); end if;
    if ps.funcao = 'Direcional' and p.vida_atual > 1 then
      if r.recapado_direcional = 'Bloquear' or exists (select from frota.veiculos y where y.id_veiculo = i->>'id_veiculo' and pneus.est_chave(y.tipo) like '%onibus%') then perform frota.falha(format('O pneu %s é recapado e não pode ir no eixo direcional.', p.numero_fogo)); end if;
      if r.recapado_direcional = 'Avisar' then if length(coalesce(just, '')) < 10 then perform frota.falha(format('O pneu %s é recapado. Para montar no eixo direcional, justifique.', p.numero_fogo)); end if; al := al || 'Recapado no eixo direcional'::text; end if;
    end if;
    tp := coalesce((select case when y->>'v' = i->>'id_veiculo' then 'Rodízio' else 'Transferência' end from jsonb_array_elements(saida) y where y->>'p' = p.id_pneu), 'Montagem');
    if ps.funcao <> 'Estepe' then
      for x in select q.numero_fogo, q.medida, coalesce(vd.desenho, q.desenho) desenho from frota.pneu_movimentacoes m join frota.pneus q using (id_pneu) join frota.pneu_vidas vd on vd.id_pneu = q.id_pneu and vd.vida = q.vida_atual join frota.veiculo_posicoes_layout y on y.id_veiculo = m.id_veiculo and y.posicao = m.posicao where m.id_veiculo = i->>'id_veiculo' and m.data_saida is null and y.eixo = ps.eixo loop
        if frota.norma(x.medida) <> frota.norma(p.medida) then perform frota.falha(format('Medidas diferentes no mesmo eixo: pneu %s (%s) e pneu %s (%s).', p.numero_fogo, p.medida, x.numero_fogo, x.medida)); end if;
        if x.desenho <> coalesce((select vd.desenho from frota.pneu_vidas vd where vd.id_pneu = p.id_pneu and vd.vida = p.vida_atual), p.desenho) then al := al || format('Desenho diferente do pneu %s no mesmo eixo', x.numero_fogo)::text; end if;
      end loop;
    end if;
    insert into frota.pneu_movimentacoes (lote, id_pneu, vida, tipo, id_veiculo, posicao, id_os, data_entrada, id_leitura_entrada, km_entrada, roda, alertas, justificativa, id_usuario)
    values (lote, p.id_pneu, p.vida_atual, tp, i->>'id_veiculo', i->>'posicao', os, em, ls->(i->>'id_veiculo')->>'id', (ls->(i->>'id_veiculo')->>'km')::numeric, ps.funcao <> 'Estepe', al, just, frota.eu('id'));
    perform frota.por_status(p.id_pneu, 'Em Uso (Rodando)'); avisos := avisos || al;
  end loop;
  return jsonb_build_object('ok', true, 'lote', lote, 'id_os', os, 'avisos', to_jsonb(avisos));
end $$;

create or replace function frota.tg_sulco() returns trigger language plpgsql security definer set search_path = '' as $$
declare p frota.pneus; r frota.pneu_parametros_modelo; m frota.pneu_movimentacoes; a frota.pneu_inspecoes_sulco; b frota.pneu_inspecoes_sulco; s0 numeric; mn numeric; t numeric := frota.par('sulco_tolerancia_mm'); g record; dif numeric;
begin
  new.id_usuario := coalesce(new.id_usuario, frota.eu('id')); if new.origem = 'implantacao' then return new; end if;
  select * into p from frota.pneus x where x.id_pneu = new.id_pneu for update; r := frota.regra_pneu(p); new.vida := coalesce(new.vida, p.vida_atual); new.alertas := '{}'; if new.data_hora > clock_timestamp() + interval '5 minutes' then perform frota.falha('A data da medição está no futuro.'); end if;
  select * into m from frota.pneu_movimentacoes x where x.id_pneu = p.id_pneu and x.data_entrada <= new.data_hora and coalesce(x.data_saida > new.data_hora, true) order by x.data_entrada desc limit 1;
  new.id_veiculo := m.id_veiculo; new.posicao := m.posicao; mn := least(new.ombro_interno, new.centro_interno, new.centro_externo, new.ombro_externo);
  select * into a from frota.pneu_inspecoes_sulco x where x.id_pneu = p.id_pneu and x.vida = new.vida and x.data_hora <= new.data_hora order by x.data_hora desc limit 1;
  select x.sulco_inicial into s0 from frota.pneu_vidas x where x.id_pneu = p.id_pneu and x.vida = new.vida;
  if a.origem = 'inspecao' then dif := greatest(new.ombro_interno - a.ombro_interno, new.centro_interno - a.centro_interno, new.centro_externo - a.centro_externo, new.ombro_externo - a.ombro_externo);
  else dif := case when a.id_inspecao is not null then mn - a.menor else greatest(new.ombro_interno, new.centro_interno, new.centro_externo, new.ombro_externo) - s0 end; end if;
  if dif > t then perform frota.falha(format('O pneu %s está com sulco %s mm maior que a medição anterior. Confira os números.', p.numero_fogo, replace(dif::text, '.', ','))); end if;
  if dif > 0 then new.alertas := new.alertas || 'Sulco um pouco maior que o anterior'::text; end if;
  select * into b from frota.pneu_inspecoes_sulco x where x.id_pneu = p.id_pneu and x.vida = new.vida and x.data_hora > new.data_hora order by x.data_hora limit 1;
  if b.menor - mn > t then perform frota.falha(format('Já existe medição mais nova do pneu %s com sulco maior.', p.numero_fogo)); end if;
  if mn < 1.6 then new.alertas := new.alertas || 'Abaixo do mínimo legal de 1,6 mm'::text; elsif mn <= r.sulco_retirada then new.alertas := new.alertas || 'No ponto de retirada'::text; elsif mn <= r.sulco_atencao then new.alertas := new.alertas || 'Planejar retirada para recapagem'::text; end if;
  if m.id_movimentacao is not null and m.data_saida is null then
    select q.numero_fogo, s.menor into g from frota.veiculo_posicoes_layout l join frota.pneu_movimentacoes x on x.id_veiculo = l.id_veiculo and x.posicao = l.geminado and x.data_saida is null join frota.pneus q on q.id_pneu = x.id_pneu
      join lateral (select z.menor from frota.pneu_inspecoes_sulco z where z.id_pneu = q.id_pneu and z.vida = q.vida_atual order by z.data_hora desc limit 1) s on true where l.id_veiculo = m.id_veiculo and l.posicao = m.posicao;
    if abs(g.menor - mn) > r.sulco_dif_geminado then new.alertas := new.alertas || format('Diferença de %s mm para o geminado %s', replace(abs(g.menor - mn)::text, '.', ','), g.numero_fogo)::text; end if;
    if new.desgaste = 'Bolha / Corte' then new.id_os := coalesce(new.id_os, frota.abrir_os(m.id_veiculo, 'Pneus / Borracharia / Alinhamento', 'avaria_pneu', 'avaria:' || p.id_pneu, format('Pneu %s em %s com bolha ou corte: retirada imediata', p.numero_fogo, m.posicao), false, false, 'Imediata', null, new.data_hora));
    elsif new.desgaste <> 'Regular' then new.id_os := coalesce(new.id_os, frota.abrir_os(m.id_veiculo, 'Pneus / Borracharia / Alinhamento', 'desgaste', 'desgaste', format('Desgaste %s no pneu %s em %s: verificar alinhamento, cambagem, amortecedores e suspensão', lower(new.desgaste), p.numero_fogo, m.posicao), false, true, 'Normal', null, new.data_hora)); end if;
  end if;
  return new;
end $$;
create or replace trigger regra before insert on frota.pneu_inspecoes_sulco for each row execute function frota.tg_sulco();

create or replace function frota.alvo_psi(v text, pos text, p text) returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(l.psi_alvo, case l.funcao when 'Direcional' then r.psi_direcional when 'Tração' then r.psi_tracao when 'Livre' then r.psi_livre else r.psi_estepe end) from frota.veiculo_posicoes_layout l, frota.pneus q, lateral frota.regra_pneu(q) r where l.id_veiculo = v and l.posicao = pos and q.id_pneu = p $$;
create or replace function frota.tg_calibracao() returns trigger language plpgsql security definer set search_path = '' as $$
declare m frota.pneu_movimentacoes; n int; fogo text;
begin
  if frota.eu('migrando') = '1' then return new; end if;
  select * into m from frota.pneu_movimentacoes x where x.id_pneu = new.id_pneu and x.data_entrada <= new.data_hora and coalesce(x.data_saida > new.data_hora, true) order by x.data_entrada desc limit 1;
  if m.id_movimentacao is null then perform frota.falha('A calibração é lançada com o pneu montado.'); end if;
  if new.data_hora > clock_timestamp() + interval '5 minutes' then perform frota.falha('A data da calibração está no futuro.'); end if;
  new.id_veiculo := m.id_veiculo; new.posicao := m.posicao; new.id_usuario := coalesce(new.id_usuario, frota.eu('id')); new.psi_alvo := coalesce(new.psi_alvo, frota.alvo_psi(m.id_veiculo, m.posicao, new.id_pneu));
  if new.psi_alvo is null then return new; end if;
  -- queda em relação ao que ficou na calibração anterior
  select count(*) into n from (select z.e, z.ajuste from (select x.data_hora, x.psi_encontrada e, coalesce(lag(coalesce(x.psi_ajustada, x.psi_encontrada)) over (order by x.data_hora), x.psi_alvo) ajuste
      from (select c.data_hora, c.psi_encontrada, c.psi_ajustada, c.psi_alvo from frota.pneu_calibracoes c where c.id_pneu = new.id_pneu union all select new.data_hora, new.psi_encontrada, new.psi_ajustada, new.psi_alvo) x) z
    where z.data_hora between new.data_hora - make_interval(days => frota.par('pressao_janela_dias')::int) and new.data_hora) q where (q.ajuste - q.e) / nullif(q.ajuste, 0) * 100 > frota.par('pressao_queda_pct');
  if n >= frota.par('pressao_quedas') then select x.numero_fogo into fogo from frota.pneus x where x.id_pneu = new.id_pneu;
    new.id_os := coalesce(new.id_os, frota.abrir_os(m.id_veiculo, 'Pneus / Borracharia / Alinhamento', 'pressao', 'pressao:' || new.id_pneu, format('Pneu %s em %s perdeu pressão %s vezes em 30 dias: procurar microvazamento ou furo', fogo, m.posicao, n), false, true, 'Alta', null, new.data_hora)); end if;
  return new;
end $$;
create or replace trigger regra before insert on frota.pneu_calibracoes for each row execute function frota.tg_calibracao();
create or replace view frota.vw_calibracao with (security_invoker = true) as -- um veículo está em dia quando todos os rodantes foram aferidos no prazo
  select v.id_veiculo, v.prefixo, count(*) as rodantes, count(*) filter (where c.em is not null) as aferidos, case when count(c.em) = count(*) then min(c.em) end as desde, min(r.dias_calibracao) as prazo,
    case when count(c.em) < count(*) or pneus.est_hoje() - frota.dia(min(c.em)) > min(r.dias_calibracao) then 'Atrasada' when pneus.est_hoje() - frota.dia(min(c.em)) >= min(r.dias_calibracao) - 2 then 'Vencendo' else 'Em dia' end as situacao
  from frota.veiculos v join frota.pneu_movimentacoes m on m.id_veiculo = v.id_veiculo and m.data_saida is null and m.roda join frota.pneus p on p.id_pneu = m.id_pneu cross join lateral frota.regra_pneu(p) r
  left join lateral (select max(x.data_hora) em from frota.pneu_calibracoes x where x.id_pneu = m.id_pneu and x.id_veiculo = v.id_veiculo) c on true where v.ativo and v.status <> 'Desmobilizado' group by v.id_veiculo, v.prefixo;

create or replace function frota.tg_conserto() returns trigger language plpgsql security definer set search_path = '' as $$
declare s text;
begin
  select x.vida_atual, x.status into new.vida, s from frota.pneus x where x.id_pneu = new.id_pneu; new.id_usuario := coalesce(new.id_usuario, frota.eu('id'));
  if s = 'Sucateado / Descartado' then perform frota.falha('Pneu sucateado não recebe conserto.'); end if;
  if s = 'Em Conserto' then perform frota.por_status(new.id_pneu, frota.status_estoque(new.id_pneu)); end if;
  return new;
end $$;
create or replace trigger regra before insert on frota.pneu_consertos for each row execute function frota.tg_conserto();

-- d: {id_fornecedor, data_envio, previsao_retorno, nf, observacao, pneus: [id]}
create or replace function frota.enviar_recapagem(d jsonb) returns text language plpgsql security definer set search_path = '' as $$
declare l text := coalesce(d->>'id_lote', frota.novo_id()); dt date := coalesce((d->>'data_envio')::date, pneus.est_hoje()); ano text := to_char(dt, 'YYYY'); o text; p frota.pneus; i text; r frota.pneu_parametros_modelo;
begin
  perform frota.exige(array['PCM', 'Gestor / Engenheiro de Frota', 'Borracheiro / Técnico de Pneus'], 'enviar pneus para recapagem');
  if exists (select from frota.pneu_recapagens_lotes x where x.id_lote = l) then return l; end if;
  if coalesce(jsonb_array_length(d->'pneus'), 0) = 0 then perform frota.falha('Escolha as carcaças do lote.'); end if;
  if not exists (select from pneus.est_fornecedores x where x.id = d->>'id_fornecedor') then perform frota.falha('Escolha a recapadora.'); end if;
  if (d->>'previsao_retorno')::date is null or (d->>'previsao_retorno')::date < dt then perform frota.falha('Informe a previsão de retorno, igual ou depois do envio.'); end if;
  o := coalesce(d->>'id_os', frota.abrir_os(null, 'Pneus / Borracharia / Alinhamento', 'recapagem', null, format('Lote de recapagem com %s carcaças', jsonb_array_length(d->'pneus')), false, false, 'Normal', null, least(clock_timestamp(), (dt + time '08:00') at time zone 'America/Sao_Paulo')));
  perform pg_advisory_xact_lock(740031);
  insert into frota.pneu_recapagens_lotes (id_lote, numero, id_fornecedor, id_os, data_envio, previsao_retorno, nf, observacao)
  values (l, 'RC-' || ano || '-' || lpad((select coalesce(max(right(x.numero, 4)::int), 0) + 1 from frota.pneu_recapagens_lotes x where x.numero like 'RC-' || ano || '-%')::text, 4, '0'), d->>'id_fornecedor', o, dt, (d->>'previsao_retorno')::date, d->>'nf', d->>'observacao');
  for i in select jsonb_array_elements_text(d->'pneus') loop
    select * into p from frota.pneus x where x.id_pneu = i for update; if not found then perform frota.falha('Pneu não encontrado.'); end if; r := frota.regra_pneu(p);
    if p.status not like 'Estoque%' and p.status <> 'Em Recapagem' then perform frota.falha(format('O pneu %s está em "%s" e não pode ir para recapagem.', p.numero_fogo, p.status)); end if;
    if p.vida_atual >= r.limite_vidas then perform frota.falha(format('O pneu %s já está na %sª vida, o limite.', p.numero_fogo, p.vida_atual)); end if;
    if exists (select from frota.pneu_recapagens_itens x where x.id_pneu = i and x.resultado is null) then perform frota.falha(format('O pneu %s já está em outro lote.', p.numero_fogo)); end if;
    insert into frota.pneu_recapagens_itens (id_lote, id_pneu, vida_enviada) values (l, i, p.vida_atual); perform frota.por_status(i, 'Em Recapagem');
  end loop;
  return l;
end $$;
create or replace function frota.tg_recapagem() returns trigger language plpgsql security definer set search_path = '' as $$
declare f text; n text; antes text := coalesce(frota.eu('interno'), '');
begin
  if old.resultado is not null then perform frota.falha('O resultado desta carcaça já foi lançado.'); end if;
  if new.resultado is null then return new; end if;
  perform frota.exige(array['PCM', 'Gestor / Engenheiro de Frota', 'Borracheiro / Técnico de Pneus'], 'lançar retorno de recapagem');
  select x.id_fornecedor, x.nf into f, n from frota.pneu_recapagens_lotes x where x.id_lote = new.id_lote and x.data_envio <= new.data_retorno; if not found then perform frota.falha('O retorno não pode ser antes do envio.'); end if;
  if new.resultado = 'Aprovada' then -- vida nova: km parcial da vida recomeça porque passa a contar pela nova linha
    update frota.pneu_vidas x set data_fim = new.data_retorno where x.id_pneu = new.id_pneu and x.vida = new.vida_enviada;
    insert into frota.pneu_vidas (id_pneu, vida, data_inicio, sulco_inicial, custo, desenho, marca_banda, id_fornecedor, nf, garantia_meses, garantia_km) values (new.id_pneu, new.vida_enviada + 1, new.data_retorno, new.sulco_inicial, new.custo, new.desenho, new.marca_banda, f, n, new.garantia_meses, new.garantia_km);
    perform set_config('frota.interno', '1', true); update frota.pneus x set vida_atual = new.vida_enviada + 1, status = 'Estoque (Recapado)' where x.id_pneu = new.id_pneu; perform set_config('frota.interno', antes, true);
  else perform frota.por_status(new.id_pneu, 'Aguardando Laudo/Garantia'); end if;
  return new;
end $$;
create or replace trigger regra before update on frota.pneu_recapagens_itens for each row execute function frota.tg_recapagem();
create or replace function frota.tg_recapagem_lote() returns trigger language plpgsql security definer set search_path = '' as $$
begin update frota.pneu_recapagens_lotes l set status = case when exists (select from frota.pneu_recapagens_itens x where x.id_lote = l.id_lote and x.resultado is null) then 'Retorno parcial' else 'Concluído' end where l.id_lote = new.id_lote; return null; end $$;
create or replace trigger depois after update on frota.pneu_recapagens_itens for each row execute function frota.tg_recapagem_lote();

create or replace function frota.tg_sucata() returns trigger language plpgsql security definer set search_path = '' as $$
declare p frota.pneus; r frota.pneu_parametros_modelo; vd frota.pneu_vidas; pc numeric; primeira boolean;
begin
  if tg_op = 'UPDATE' then
    if old.status <> 'Aguardando aprovação' then perform frota.falha('Este sucateamento já foi decidido.'); end if;
    if new.status = old.status then return new; end if;
    perform frota.exige(array['Gestor / Engenheiro de Frota'], 'aprovar sucateamento'); new.aprovado_por := frota.eu('id'); new.aprovado_em := clock_timestamp();
    perform frota.por_status(new.id_pneu, case when new.status = 'Aprovado' then 'Sucateado / Descartado' else frota.status_estoque(new.id_pneu) end); return new;
  end if;
  perform frota.exige(array['PCM', 'Gestor / Engenheiro de Frota', 'Borracheiro / Técnico de Pneus'], 'pedir sucateamento');
  select * into p from frota.pneus x where x.id_pneu = new.id_pneu for update; r := frota.regra_pneu(p);
  if p.status = 'Em Uso (Rodando)' then perform frota.falha('Retire o pneu do veículo antes de sucatear.'); end if; if p.status in ('Sucateado / Descartado', 'Em Recapagem') then perform frota.falha(format('O pneu %s está em "%s".', p.numero_fogo, p.status)); end if;
  if not exists (select from frota.anexos x where x.id_anexo = new.id_anexo and x.id_registro = new.id_pneu and x.tipo like 'image/%') then perform frota.falha('Anexe a foto do pneu.'); end if;
  new.status := 'Aguardando aprovação'; new.aprovado_por := null; new.vida := p.vida_atual; new.id_solicitante := frota.eu('id'); select * into vd from frota.pneu_vidas x where x.id_pneu = p.id_pneu and x.vida = p.vida_atual;
  new.sulco := coalesce(new.sulco, (select x.menor from frota.pneu_inspecoes_sulco x where x.id_pneu = p.id_pneu and x.vida = p.vida_atual order by x.data_hora desc limit 1), vd.sulco_inicial); new.km_total := (select k.km_total_carcaca from frota.vw_pneu_km k where k.id_pneu = p.id_pneu);
  if new.motivo = 'Fim de vida útil / 5 vidas' then new.prejuizo_borracha := 0; new.prejuizo_carcaca := 0;
  else -- no preço de compra, a parte da carcaça fica separada da parte da banda
    pc := case when p.aquisicao = 'Carcaça' then 1 else r.carcaca_pct / 100 end; primeira := p.vida_atual = (select min(x.vida) from frota.pneu_vidas x where x.id_pneu = p.id_pneu);
    new.prejuizo_borracha := round(coalesce(vd.custo * case when primeira then 1 - pc else 1 end * least(1, greatest(0, new.sulco - r.sulco_retirada) / nullif(vd.sulco_inicial - r.sulco_retirada, 0)), 0), 2);
    new.prejuizo_carcaca := round(coalesce(p.valor_compra * pc * (r.limite_vidas - p.vida_atual) / nullif(r.limite_vidas - 1, 0), 0), 2);
  end if;
  perform frota.por_status(p.id_pneu, 'Aguardando Laudo/Garantia'); return new;
end $$;
create or replace trigger regra before insert or update on frota.pneu_sucateamentos for each row execute function frota.tg_sucata();

-- ===== Árvore de falhas padrão =====
do $$ declare t text; c text[]; pai text; id text; k int; begin
  insert into frota.arvore_falhas values ('s-geral', null, 1, 'Geral'), ('ss-geral', 's-geral', 2, 'Manutenção programada'), ('c-geral', 'ss-geral', 3, 'Veículo'), ('d-geral', 'c-geral', 4, 'Sem falha'), ('causa-programada', 'd-geral', 5, 'Execução programada') on conflict do nothing;
  foreach t in array array[
    'Motor|Lubrificação|Óleo e filtro|Baixa pressão de óleo|Troca fora do prazo', 'Motor|Lubrificação|Óleo e filtro|Vazamento de óleo|Junta ou retentor gasto', 'Motor|Admissão de ar|Filtro de ar|Perda de potência|Filtro saturado', 'Motor|Admissão de ar|Turbocompressor|Ruído ou fumaça|Lubrificação deficiente',
    'Alimentação|Combustível|Filtro separador|Falha de partida|Água no diesel', 'Alimentação|Combustível|Bico injetor|Marcha lenta irregular|Combustível contaminado', 'Alimentação|Combustível|Bomba de alta pressão|Motor sem força|Desgaste natural',
    'Pós-tratamento|SCR|Bomba de Arla|Luz de emissões acesa|Arla fora de especificação', 'Pós-tratamento|DPF|Filtro de partículas|Regeneração frequente|Uso severo em baixa rotação', 'Pós-tratamento|EGR|Válvula EGR|Falha de emissões|Acúmulo de fuligem',
    'Arrefecimento|Circuito de água|Radiador|Superaquecimento|Colmeia obstruída', 'Arrefecimento|Circuito de água|Mangueira|Vazamento de água|Desgaste natural', 'Arrefecimento|Ventilação|Correia e ventilador|Superaquecimento|Correia gasta',
    'Freios|Ar comprimido|Cuíca|Vazamento de ar|Diafragma furado', 'Freios|Ar comprimido|Secador de ar|Água no sistema|Cartucho vencido', 'Freios|Roda|Lona ou pastilha|Baixa eficiência de frenagem|Desgaste natural', 'Freios|Roda|Tambor ou disco|Trepidação ao frear|Superaquecimento', 'Freios|Ar comprimido|Compressor de ar|Demora para carregar|Desgaste natural',
    'Transmissão|Embreagem|Disco e platô|Embreagem patinando|Operação inadequada', 'Transmissão|Câmbio|Sincronizador|Dificuldade de engate|Óleo fora do prazo', 'Transmissão|Diferencial|Coroa e pinhão|Ruído no eixo|Óleo fora do prazo', 'Transmissão|Cardã|Cruzeta|Vibração|Falta de lubrificação',
    'Suspensão|Molas|Feixe de molas|Mola quebrada|Excesso de carga', 'Suspensão|Amortecimento|Amortecedor|Instabilidade|Desgaste natural', 'Suspensão|Articulações|Bucha e pino|Folga|Falta de lubrificação', 'Direção|Hidráulica|Caixa de direção|Direção pesada|Vazamento interno', 'Direção|Barras|Terminal de direção|Folga na direção|Desgaste natural',
    'Elétrico|Carga e partida|Bateria|Não dá partida|Fim de vida útil', 'Elétrico|Carga e partida|Alternador|Bateria não carrega|Desgaste natural', 'Elétrico|Carga e partida|Motor de partida|Não dá partida|Desgaste natural', 'Elétrico|Iluminação|Lâmpada e chicote|Luz apagada|Mau contato',
    'Hidráulico e PTO|Tomada de força|PTO|Não aciona|Desgaste interno', 'Hidráulico e PTO|Circuito hidráulico|Mangueira hidráulica|Vazamento de óleo|Atrito ou ressecamento', 'Hidráulico e PTO|Circuito hidráulico|Bomba hidráulica|Movimento lento|Óleo contaminado', 'Hidráulico e PTO|Atuadores|Cilindro|Vazamento de óleo|Vedação gasta',
    'Pneus e rodas|Pneu|Banda de rodagem|Desgaste irregular|Desalinhamento', 'Pneus e rodas|Pneu|Banda de rodagem|Desgaste irregular|Pressão incorreta', 'Pneus e rodas|Pneu|Carcaça|Corte ou bolha|Impacto', 'Pneus e rodas|Pneu|Câmara, válvula e talão|Perda de pressão|Válvula danificada', 'Pneus e rodas|Pneu|Câmara, válvula e talão|Perda de pressão|Perfuração', 'Pneus e rodas|Roda|Aro e parafusos|Parafuso solto|Falta de reaperto',
    'Carroceria e implemento|Compactador|Placa e cilindros|Não compacta|Baixa pressão hidráulica', 'Carroceria e implemento|Estrutura|Chassi e solda|Trinca|Fadiga'] loop
    c := string_to_array(t, '|'); pai := null;
    for k in 1..5 loop id := 'f' || md5(array_to_string(c[1:k], '|')); insert into frota.arvore_falhas values (id, pai, k, c[k]) on conflict do nothing; pai := id; end loop;
  end loop;
end $$;
create or replace function frota.tg_arvore() returns trigger language plpgsql security definer set search_path = '' as $$
begin if new.id_pai is not null and not exists (select from frota.arvore_falhas x where x.id_falha = new.id_pai and x.nivel = new.nivel - 1) then perform frota.falha('A falha precisa ficar um nível abaixo do item pai.'); end if; return new; end $$;
create or replace trigger regra before insert or update on frota.arvore_falhas for each row execute function frota.tg_arvore();

-- ===== Acesso: funções que o site pode chamar =====
create or replace function public.frota_acesso(chave text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare u frota.usuarios_perfis; h text := pneus.est_hoje()::text;
begin
  u := frota.entrar(chave);
  update frota.parametros x set valor = to_jsonb(h) where x.nome = 'vencimentos_em' and x.valor <> to_jsonb(h); -- a primeira entrada do dia confere os vencimentos por data
  if found then perform frota.verificar_vencimentos(); end if;
  return jsonb_build_object('id_usuario', u.id_usuario, 'nome', u.nome, 'perfil', u.perfil, 'tem_pin', u.pin_resumo is not null);
exception when sqlstate 'FR001' then return jsonb_build_object('erro', sqlerrm); end $$;
insert into frota.parametros values ('vencimentos_em', '""') on conflict do nothing;

-- cadastra ou edita uma pessoa. novo_link = true devolve o link, que só aparece nesta resposta
create or replace function public.frota_usuario(chave text, dados jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u frota.usuarios_perfis; id text := coalesce(dados->>'id_usuario', frota.novo_id()); k text; pin text := dados->>'pin';
begin
  perform frota.entrar(chave); perform frota.exige('{}', 'cadastrar pessoas');
  if pin is not null and pin !~ '^\d{4,6}$' then perform frota.falha('O PIN tem de 4 a 6 números.'); end if;
  if id like 'link-%' and (dados ? 'perfil' or coalesce((dados->>'novo_link')::boolean, false)) then perform frota.falha('Os links gerais são trocados na configuração do banco.'); end if;
  insert into frota.usuarios_perfis (id_usuario, nome, perfil, id_colaborador, valor_hora, jornada_semanal) select id, coalesce(dados->>'nome', c.nome), dados->>'perfil', c.id, (dados->>'valor_hora')::numeric, (dados->>'jornada_semanal')::numeric from (select 1) z left join pneus.est_colaboradores c on c.id = dados->>'id_colaborador'
    where not exists (select from frota.usuarios_perfis x where x.id_usuario = id);
  if not found then update frota.usuarios_perfis x set nome = coalesce(dados->>'nome', x.nome), perfil = coalesce(dados->>'perfil', x.perfil), valor_hora = coalesce((dados->>'valor_hora')::numeric, x.valor_hora), jornada_semanal = coalesce((dados->>'jornada_semanal')::numeric, x.jornada_semanal), ativo = coalesce((dados->>'ativo')::boolean, x.ativo) where x.id_usuario = id; end if;
  if coalesce((dados->>'novo_link')::boolean, false) then k := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); update frota.usuarios_perfis x set chave_resumo = sha256(convert_to(k, 'UTF8')) where x.id_usuario = id; end if;
  if pin is not null then update frota.usuarios_perfis x set pin_resumo = extensions.crypt(pin, extensions.gen_salt('bf', 8)), pin_erros = 0, pin_bloqueado_ate = null where x.id_usuario = id; end if;
  select * into u from frota.usuarios_perfis x where x.id_usuario = id;
  return jsonb_strip_nulls(jsonb_build_object('ok', true, 'id_usuario', id, 'nome', u.nome, 'perfil', u.perfil, 'chave', k));
exception when sqlstate 'FR001' then return jsonb_build_object('erro', sqlerrm);
  when unique_violation then return jsonb_build_object('erro', 'Esta pessoa já tem acesso cadastrado.'); when not_null_violation or check_violation then return jsonb_build_object('erro', 'Informe nome e perfil válidos.'); end $$;

-- 5 erros seguidos bloqueiam o PIN por 15 minutos
create or replace function frota.confere_pin(u text, pin text) returns boolean language plpgsql security definer set search_path = '' as $$
declare x frota.usuarios_perfis; ok boolean;
begin
  select * into x from frota.usuarios_perfis y where y.id_usuario = u and y.ativo for update;
  if x.pin_resumo is null or x.pin_bloqueado_ate > clock_timestamp() then return false; end if;
  ok := x.pin_resumo = extensions.crypt(coalesce(pin, ''), x.pin_resumo);
  update frota.usuarios_perfis y set pin_erros = case when ok then 0 when x.pin_erros >= 4 then 0 else x.pin_erros + 1 end, pin_bloqueado_ate = case when not ok and x.pin_erros >= 4 then clock_timestamp() + interval '15 minutes' end where y.id_usuario = u;
  return ok;
end $$;

-- ===== Migração dos cadastros atuais =====
-- Refaz a cópia do zero enquanto o módulo novo não tiver uso; depois disso recusa. Não altera nada nas tabelas atuais.
create or replace function frota.migrar() returns jsonb language plpgsql security definer set search_path = '' as $$
declare d jsonb; f jsonb; x jsonb; c jsonb := (select y.dados from pneus.docs y where y.colecao = 'config' and y.dados is not null limit 1); rec jsonb := '[]'; vid text; nv int := 0; np int := 0; nl int := 0; ni int := 0; pos text; k numeric; em timestamptz; vida int; l record; r jsonb;
begin
  perform pg_advisory_xact_lock(740032);
  if exists (select from frota.os) or exists (select from frota.abastecimentos) or exists (select from frota.checklists_diarios) or exists (select from frota.pneu_movimentacoes where tipo <> 'Implantação') or exists (select from frota.plano_veiculo) or exists (select from frota.contadores_leitura where origem not in ('implantacao', 'lavagem')) then
    perform frota.falha('O módulo já está em uso. A migração não pode ser refeita.'); end if;
  perform set_config('frota.migrando', '1', true);
  delete from frota.pneu_calibracoes where true; delete from frota.pneu_inspecoes_sulco where true; delete from frota.pneu_movimentacoes where true; delete from frota.pneus where true; delete from frota.contadores_leitura where true; delete from frota.veiculo_documentos where true; delete from frota.veiculos where true;
  if c is not null then -- limites já usados na Borracharia; pressão e vidas seguem os valores aprovados na Fase 1
    update frota.pneu_parametros_modelo y set sulco_retirada = (c->>'retirada')::numeric, sulco_atencao = (c->>'atencao')::numeric, sulco_dif_geminado = (c->>'difDuplo')::numeric, dias_calibracao = (c->>'diasInsp')::int, sulco_novo = (c->>'sulcoRecap')::numeric where y.id_parametro = 'geral' and (c->>'atencao')::numeric > (c->>'retirada')::numeric and (c->>'retirada')::numeric >= 1.6;
  end if;
  for vid, d in select y.id, y.dados from pneus.docs y where y.colecao = 'veiculos' and y.dados is not null order by y.id loop
    f := case when jsonb_typeof(d->'ficha') = 'object' then d->'ficha' else '{}' end;
    begin
      insert into frota.veiculos (id_veiculo, prefixo, placa, chassi, renavam, marca, modelo, ano_fabricacao, ano_modelo, tipo, categoria, eixos, unidade, motor_numero, outros)
      values (vid, coalesce(nullif(trim(d->>'frota'), ''), d->>'placa', vid), nullif(trim(d->>'placa'), ''), nullif(trim(f->>'chassi'), ''), nullif(trim(f->>'renavam'), ''), nullif(d->>'marca', ''), nullif(d->>'modelo', ''),
        substring(d->>'ano' from '^\d{4}')::int, coalesce(substring(d->>'ano' from '/(\d{4})'), substring(d->>'ano' from '^\d{4}'))::int, d->>'tipo',
        case when d->>'layout' like 'semi%' then 'Implemento' when d->>'tipo' = 'Cavalo mecânico' then 'Cavalo mecânico' when f->>'pbt' ~ '^\d+(\.\d+)?$' then case when (f->>'pbt')::numeric < 15 then 'Leve' when (f->>'pbt')::numeric < 17 then 'Semipesado' else 'Pesado' end end,
        case d->>'layout' when 'leve' then '4x2 simples' when 'toco' then '4x2' when 'truck' then '6x2' when 'bitruck' then '8x2' when 'semi2' then 'Implemento 2 eixos' when 'semi3' then 'Implemento 3 eixos' else '6x2' end, nullif(d->>'unid', ''), nullif(f->>'motor', ''),
        jsonb_strip_nulls(f - 'chassi' - 'renavam' - 'motor' || jsonb_build_object('estepes', coalesce((d->>'estepes')::int, 0)))); nv := nv + 1;
      update frota.veiculo_posicoes_layout y set psi_alvo = nullif((d->>case when y.funcao = 'Direcional' then 'psiD' else 'psiT' end)::numeric, 0) where y.id_veiculo = vid and y.funcao <> 'Estepe';
    exception when others then rec := rec || jsonb_build_object('veiculo', d->>'frota', 'motivo', sqlerrm); continue; end;
    for x in select y from jsonb_array_elements(case when jsonb_typeof(d->'log') = 'array' then d->'log' else '[]' end) y order by y->>'d', (y->>'odo')::numeric loop
      begin insert into frota.contadores_leitura (id_leitura, id_veiculo, data_hora, odometro_km, origem) values ('imp-' || vid || '-' || (x->>'d'), vid, ((x->>'d')::date + time '00:01') at time zone 'America/Sao_Paulo', (x->>'odo')::numeric, 'implantacao'); nl := nl + 1;
      exception when others then rec := rec || jsonb_build_object('leitura', d->>'frota', 'motivo', sqlerrm); end;
    end loop;
    if d->>'odo' is not null and not exists (select from frota.contadores_leitura y where y.id_veiculo = vid) then
      insert into frota.contadores_leitura (id_leitura, id_veiculo, data_hora, odometro_km, origem) values ('imp-' || vid, vid, date_trunc('day', clock_timestamp()), (d->>'odo')::numeric, 'implantacao'); nl := nl + 1; end if;
    for l in select y.id, y.data, y.horimetro from pneus.lavagens y where y.veiculo = vid and y.situacao = 'concluida' and y.horimetro is not null order by y.data, y.concluido_em loop
      begin insert into frota.contadores_leitura (id_leitura, id_veiculo, data_hora, horimetro_h, origem) values ('lav-' || l.id, vid, (l.data + time '00:02') at time zone 'America/Sao_Paulo', l.horimetro, 'lavagem'); nl := nl + 1;
      exception when others then rec := rec || jsonb_build_object('leitura', d->>'frota', 'motivo', sqlerrm); end;
    end loop;
  end loop;
  for d in select y.dados || jsonb_build_object('id', y.id) from pneus.docs y where y.colecao = 'pneus' and y.dados is not null order by y.id loop
    begin
      vida := coalesce((d->>'life')::int, 0) + 1; em := ((coalesce((select min(y->>'d') from jsonb_array_elements(d->'ev') y), pneus.est_hoje()::text))::date + time '00:03') at time zone 'America/Sao_Paulo';
      insert into frota.pneus (id_pneu, numero_fogo, qr_code, marca, modelo, medida, dot, aquisicao, data_compra, valor_compra, vida_atual, km_anterior, status, unidade)
      values (d->>'id', d->>'fogo', nullif(d->>'rfid', ''), coalesce(nullif(d->>'marca', ''), 'Não informada'), nullif(d->>'modelo', ''), coalesce(nullif(d->>'medida', ''), 'Não informada'), case when d->>'dot' ~ '^(0[1-9]|[1-4][0-9]|5[0-3])[0-9]{2}$' then d->>'dot' end,
        case when vida > 1 and not exists (select from jsonb_array_elements(d->'ev') y where y->>'t' = 'recapagem') then 'Recapado' else 'Novo' end, frota.dia(em), coalesce((select (y->>'c')::numeric from jsonb_array_elements(d->'ev') y where y->>'t' = 'compra' limit 1), 0), vida, coalesce((d->>'km')::numeric, 0),
        case d->>'status' when 'montado' then 'Em Uso (Rodando)' when 'recapagem' then 'Em Recapagem' when 'manutencao' then 'Em Conserto' when 'sucata' then 'Sucateado / Descartado' else case when coalesce((d->>'km')::numeric, 0) > coalesce((d->>'lifeKm')::numeric, 0) then 'Estoque (Meia-Vida)' when vida > 1 then 'Estoque (Recapado)' else 'Estoque (Novo)' end end, nullif(d->>'unid', ''));
      insert into frota.pneu_vidas (id_pneu, vida, data_inicio, sulco_inicial, custo, km_anterior) values (d->>'id', vida, frota.dia(em), nullif((d->>'treadNew')::numeric, 0),
        coalesce((select (y->>'c')::numeric from jsonb_array_elements(d->'ev') y where y->>'t' = case when vida > 1 then 'recapagem' else 'compra' end order by y->>'d' desc limit 1), 0), greatest(0, coalesce((d->>'km')::numeric, 0) - coalesce((d->>'lifeKm')::numeric, 0)));
      if d->>'status' = 'montado' then
        pos := case d->>'pos' when '1E' then 'DE' when '1D' then 'DD' else null end;
        if pos is null then select y.posicao into pos from frota.veiculo_posicoes_layout y where y.id_veiculo = d->>'vid' and case when d->>'pos' like 'EST%' then y.posicao = case when d->>'pos' = 'EST1' then 'EST' else d->>'pos' end
          else y.eixo = left(d->>'pos', 1)::int and case substr(d->>'pos', 2) when 'E' then y.lado = 'Esquerdo' and y.rodado = 'Simples' when 'D' then y.lado = 'Direito' and y.rodado = 'Simples' when 'EE' then y.lado = 'Esquerdo' and y.rodado = 'Externo' when 'EI' then y.lado = 'Esquerdo' and y.rodado = 'Interno' when 'DI' then y.lado = 'Direito' and y.rodado = 'Interno' else y.lado = 'Direito' and y.rodado = 'Externo' end end; end if;
        -- o km já rodado está em km_anterior; daqui em diante conta a partir do hodômetro da última conta
        insert into frota.pneu_movimentacoes (lote, id_pneu, vida, tipo, id_veiculo, posicao, data_entrada, km_entrada, roda)
        values ('implantacao', d->>'id', vida, 'Implantação', d->>'vid', pos, ((coalesce((select max(y->>'d') from jsonb_array_elements(d->'ev') y where y->>'t' in ('montagem', 'rodízio')), frota.dia(em)::text))::date + time '00:03') at time zone 'America/Sao_Paulo', (d->>'odo')::numeric, pos not like 'EST%');
      end if; np := np + 1;
      for x, k in select y.v, y.o from jsonb_array_elements(case when jsonb_typeof(d->'rd') = 'array' then d->'rd' else '[]' end) with ordinality y(v, o) where (y.v->>'km')::numeric >= coalesce((d->>'lifeKm')::numeric, 0) order by y.o loop
        if x->>'tread' is not null then insert into frota.pneu_inspecoes_sulco (id_pneu, vida, data_hora, id_veiculo, posicao, centro_interno, origem, observacao) values (d->>'id', vida, ((x->>'d')::date + time '00:04') at time zone 'America/Sao_Paulo' + k * interval '1 second', (select y.id_veiculo from frota.veiculos y where y.id_veiculo = x->>'v'), case when x->>'p' = d->>'pos' then pos end, (x->>'tread')::numeric, 'implantacao', 'Medição única do sistema anterior'); ni := ni + 1; end if;
        if x->>'psi' is not null and x->>'v' = d->>'vid' and pos is not null then insert into frota.pneu_calibracoes (id_pneu, id_veiculo, posicao, data_hora, psi_alvo, psi_encontrada, observacao) values (d->>'id', d->>'vid', pos, ((x->>'d')::date + time '00:04') at time zone 'America/Sao_Paulo' + k * interval '1 second', frota.alvo_psi(d->>'vid', pos, d->>'id'), (x->>'psi')::numeric, 'Implantação'); ni := ni + 1; end if;
      end loop;
    exception when others then rec := rec || jsonb_build_object('pneu', d->>'fogo', 'motivo', sqlerrm); end;
  end loop;
  perform set_config('frota.migrando', '', true);
  r := jsonb_build_object('veiculos', nv, 'leituras', nl, 'pneus', np, 'medicoes', ni, 'recusados', rec);
  insert into frota.audit_log (id_usuario, usuario, perfil, entidade, id_registro, acao, valor_novo) values (frota.eu('id'), coalesce(frota.eu('nome'), 'Sistema'), frota.eu('perfil'), 'base', 'migracao', 'migração', r);
  return r;
end $$;

revoke all on all tables in schema frota from public; revoke all on all functions in schema frota from public;
revoke all on function public.frota_acesso(text), public.frota_usuario(text, jsonb) from public;
do $$ begin
  revoke all on all tables in schema frota from anon, authenticated; revoke all on all functions in schema frota from anon, authenticated;
  grant execute on function public.frota_acesso(text), public.frota_usuario(text, jsonb) to anon, authenticated;
exception when undefined_object then null; end $$;

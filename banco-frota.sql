-- Manutenção diesel e pneus: tabelas. Executar depois de banco.sql e dos demais banco-*.sql. Pode ser executado mais de uma vez.
-- Continua em banco-frota-regras.sql (travas, disparos de OS, auditoria e operações).
-- Texto entre aspas simples nos checks é o que a tela mostra. Coluna vazia em veículo quer dizer "não informado".

create schema if not exists frota;
revoke all on schema frota from public;
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create or replace function frota.novo_id() returns text language sql volatile set search_path = '' as $$ select replace(gen_random_uuid()::text, '-', '') $$;
-- placa, chassi, número de fogo: sem espaço, hífen, ponto nem diferença de maiúsculas
create or replace function frota.norma(t text) returns text language sql immutable set search_path = '' as $$ select nullif(upper(regexp_replace(coalesce(t, ''), '[^A-Za-z0-9]', '', 'g')), '') $$;
create or replace function frota.dia(t timestamptz) returns date language sql stable set search_path = '' as $$ select (t at time zone 'America/Sao_Paulo')::date $$;

-- ===== Núcleo =====

-- fornecedor é um cadastro só, o do estoque; aqui ganha CNPJ e o tipo de serviço
alter table pneus.est_fornecedores add column if not exists cnpj text, add column if not exists tipos text[] not null default '{}';
create unique index if not exists est_fornecedores_cnpj on pneus.est_fornecedores (frota.norma(cnpj)) where cnpj is not null;
create or replace view frota.fornecedores with (security_invoker = true) as
  select id as id_fornecedor, empresa as nome, codigo, cnpj, tipos, email, endereco, fone, ativo from pneus.est_fornecedores;

create table if not exists frota.usuarios_perfis (
  id_usuario text primary key default frota.novo_id(),
  nome text not null check (length(trim(nome)) >= 3),
  id_colaborador text unique references pneus.est_colaboradores (id),
  perfil text not null check (perfil in ('Administrador', 'Gestor / Engenheiro de Frota', 'PCM', 'Mecânico / Técnico', 'Borracheiro / Técnico de Pneus', 'Almoxarife', 'Motorista')),
  chave_resumo bytea unique,                       -- só o resumo do link pessoal; o link aparece uma única vez
  pin_resumo text, pin_erros int not null default 0, pin_bloqueado_ate timestamptz,
  valor_hora numeric(10,2) check (valor_hora >= 0), jornada_semanal numeric(5,2) check (jornada_semanal > 0),
  ativo boolean not null default true, criado_em timestamptz not null default clock_timestamp(), alterado timestamptz not null default clock_timestamp()
);

create table if not exists frota.audit_log (
  id bigint generated always as identity primary key,
  data_hora timestamptz not null default clock_timestamp(),
  id_usuario text, usuario text not null, perfil text,
  entidade text not null, id_registro text not null,
  acao text not null check (acao in ('criar', 'editar', 'excluir', 'status', 'movimentação', 'sucateamento', 'migração')),
  valor_anterior jsonb, valor_novo jsonb, justificativa text
);
create index if not exists audit_log_registro on frota.audit_log (entidade, id_registro);
create index if not exists audit_log_data on frota.audit_log (data_hora);

create table if not exists frota.parametros (nome text primary key, valor jsonb not null); -- limites ajustáveis pelo gestor
insert into frota.parametros values
  ('aviso_preventiva_pct', '10'), ('aviso_preventiva_dias', '7'), ('aviso_documento_dias', '30'),
  ('salto_km_dia', '1500'), ('salto_h_dia', '24'), ('sulco_tolerancia_mm', '0.5'), ('consumo_desvio_pct', '20'),
  ('pressao_quedas', '3'), ('pressao_queda_pct', '10'), ('pressao_janela_dias', '30'), ('produtividade_pct', '80')
on conflict do nothing;

create table if not exists frota.veiculos (
  id_veiculo text primary key default frota.novo_id(),
  prefixo text not null, placa text, chassi text, renavam text,
  marca text, modelo text, ano_fabricacao int check (ano_fabricacao between 1950 and 2100), ano_modelo int check (ano_modelo between 1950 and 2100),
  tipo text,                                       -- compactador, poliguindaste...
  categoria text check (categoria in ('Leve', 'Semipesado', 'Pesado', 'Cavalo mecânico', 'Implemento')),
  eixos text not null check (eixos in ('4x2 simples', '4x2', '6x2', '6x4', '8x2', '8x4', 'Implemento 2 eixos', 'Implemento 3 eixos')),
  unidade text, id_centro text references pneus.est_centros (id),
  motor_tipo text, motor_numero text, norma_emissoes text check (norma_emissoes in ('Euro 5', 'Euro 6')),
  combustivel text check (combustivel in ('Diesel S10', 'Diesel S500')),
  tanque_l numeric(8,2) check (tanque_l > 0), tanque_arla_l numeric(8,2) check (tanque_arla_l > 0), carter_l numeric(6,2) check (carter_l > 0),
  transmissao text check (transmissao in ('Manual', 'Automatizada', 'Automática')), pto boolean, hidraulico boolean,
  km_l_min numeric(6,2) check (km_l_min > 0), km_l_max numeric(6,2) check (km_l_max >= km_l_min),
  status text not null default 'Operando' check (status in ('Operando', 'Em Manutenção Preventiva', 'Em Manutenção Corretiva', 'Aguardando Peça', 'Parado / Indisponível', 'Desmobilizado')),
  parado_motivo text,                              -- parada sem OS: administrativa, sinistro, documento
  em_frota_desde date, outros jsonb not null default '{}', -- outros: PBT, CMT, carroceria e demais dados do documento
  ativo boolean not null default true, inativo_motivo text,
  criado_em timestamptz not null default clock_timestamp(), alterado timestamptz not null default clock_timestamp(),
  check (ativo or inativo_motivo is not null)
);
create unique index if not exists veiculos_prefixo on frota.veiculos (frota.norma(prefixo));
create unique index if not exists veiculos_placa on frota.veiculos (frota.norma(placa)) where placa is not null;
create unique index if not exists veiculos_chassi on frota.veiculos (frota.norma(chassi)) where chassi is not null;
create unique index if not exists veiculos_renavam on frota.veiculos (frota.norma(renavam)) where renavam is not null;

create table if not exists frota.veiculo_documentos (
  id_documento text primary key default frota.novo_id(), id_veiculo text not null references frota.veiculos,
  tipo text not null check (tipo in ('CRLV', 'Tacógrafo', 'Seguro', 'Laudo', 'Garantia', 'Outro')),
  numero text, emissao date, vencimento date not null, observacao text, ativo boolean not null default true, check (emissao is null or vencimento >= emissao)
);
create index if not exists veiculo_documentos_veiculo on frota.veiculo_documentos (id_veiculo);

-- fonte única de km e horas. *_total segue somando quando o painel é trocado; é ele que alimenta pneus e preventivas
create table if not exists frota.contadores_leitura (
  id_leitura text primary key default frota.novo_id(), id_veiculo text not null references frota.veiculos,
  data_hora timestamptz not null default clock_timestamp(),
  odometro_km numeric(10,1) check (odometro_km >= 0), horimetro_h numeric(9,1) check (horimetro_h >= 0),
  origem text not null check (origem in ('manual', 'os', 'abastecimento', 'checklist', 'pneu', 'calibracao', 'sulco', 'lavagem', 'implantacao', 'troca_painel')),
  trecho int not null default 1, km_total numeric(12,1), h_total numeric(11,1),
  km_painel_antigo numeric(10,1), h_painel_antigo numeric(9,1), -- última marcação do painel retirado
  justificativa text, id_usuario text,
  anulada_em timestamptz, anulada_motivo text, criado_em timestamptz not null default clock_timestamp(),
  check (num_nonnulls(odometro_km, horimetro_h) >= 1), check ((anulada_em is null) = (anulada_motivo is null))
);
create index if not exists contadores_veiculo on frota.contadores_leitura (id_veiculo, data_hora desc) where anulada_em is null;

-- ===== Planos e árvore de falhas =====

create table if not exists frota.planos_preventiva (
  id_plano text primary key default frota.novo_id(), nome text not null,
  modelo text, categoria text, id_veiculo text references frota.veiculos, -- a quem se aplica; tudo vazio = toda a frota
  intervalo_km numeric(9,0) check (intervalo_km > 0), intervalo_h numeric(8,0) check (intervalo_h > 0), intervalo_dias int check (intervalo_dias > 0),
  itens jsonb not null default '[]' check (jsonb_typeof(itens) = 'array'), -- [{grupo, item, critico}]
  hh_estimado numeric(6,2) not null default 1 check (hh_estimado >= 0),
  ativo boolean not null default true, criado_em timestamptz not null default clock_timestamp(),
  check (num_nonnulls(intervalo_km, intervalo_h, intervalo_dias) >= 1)
);
create unique index if not exists planos_nome on frota.planos_preventiva (pneus.est_chave(nome));
create index if not exists planos_veiculo on frota.planos_preventiva (id_veiculo);

create table if not exists frota.plano_veiculo (     -- última execução; o vencimento é calculado em frota.vw_preventivas
  id_plano text not null references frota.planos_preventiva, id_veiculo text not null references frota.veiculos,
  ultima_data date not null, ultimo_km numeric(12,1), ultima_h numeric(11,1), ativo boolean not null default true,
  primary key (id_plano, id_veiculo)
);
create index if not exists plano_veiculo_veiculo on frota.plano_veiculo (id_veiculo);

create table if not exists frota.arvore_falhas (
  id_falha text primary key default frota.novo_id(), id_pai text references frota.arvore_falhas,
  nivel int not null check (nivel between 1 and 5), -- 1 Sistema, 2 Subsistema, 3 Componente, 4 Defeito/Sintoma, 5 Causa Raiz
  nome text not null, ativo boolean not null default true, check ((nivel = 1) = (id_pai is null))
);
create unique index if not exists arvore_falhas_nome on frota.arvore_falhas (coalesce(id_pai, ''), pneus.est_chave(nome));

-- ===== Ordem de serviço =====

create table if not exists frota.os (
  id_os text primary key default frota.novo_id(), numero text not null unique,
  id_veiculo text references frota.veiculos,       -- vazio só em lote de recapagem ou serviço em pneu fora de veículo
  tipo text not null check (tipo in ('Preventiva', 'Corretiva Programada', 'Corretiva Emergencial (Socorro)', 'Preditiva', 'Melhoria/Adequação', 'Revisão Legal', 'Pneus / Borracharia / Alinhamento')),
  status text not null default 'Aberta' check (status in ('Aberta', 'Triagem/Diagnóstico', 'Aguardando Peça/Aprovação', 'Em Execução', 'Em Teste/Qualidade', 'Encerrada', 'Cancelada')),
  status_em timestamptz not null default clock_timestamp(),
  prioridade text not null default 'Normal' check (prioridade in ('Baixa', 'Normal', 'Alta', 'Imediata')),
  origem text not null default 'manual' check (origem in ('manual', 'checklist', 'preventiva', 'documento', 'preditiva', 'desgaste', 'avaria_pneu', 'pressao', 'movimento_pneu', 'recapagem')),
  chave_origem text,                               -- evita duas OS abertas pelo mesmo motivo no mesmo veículo
  sugestao boolean not null default false,         -- o PCM ainda precisa aceitar
  descricao text not null, ocorrencias jsonb not null default '[]',
  aberta_em timestamptz not null default clock_timestamp(),
  para_veiculo boolean not null default false, parada_inicio timestamptz, parada_fim timestamptz,
  id_leitura_abertura text references frota.contadores_leitura, id_leitura_fechamento text references frota.contadores_leitura,
  hh_estimado numeric(7,2) check (hh_estimado >= 0), id_centro text references pneus.est_centros (id),
  id_plano text references frota.planos_preventiva, id_falha text references frota.arvore_falhas, id_causa_raiz text references frota.arvore_falhas, causa_observacao text,
  concluida_em timestamptz, teste_ok boolean, teste_por text references frota.usuarios_perfis,
  motivo_cancelamento text, id_solicitante text references frota.usuarios_perfis,
  criado_em timestamptz not null default clock_timestamp(), alterado timestamptz not null default clock_timestamp(),
  check (id_veiculo is not null or tipo = 'Pneus / Borracharia / Alinhamento'),
  check (parada_fim is null or parada_fim >= parada_inicio), check (concluida_em is null or concluida_em >= aberta_em),
  check (status <> 'Cancelada' or length(trim(motivo_cancelamento)) >= 5),
  check (status <> 'Encerrada' or (id_causa_raiz is not null and concluida_em is not null and teste_ok is true))
);
create unique index if not exists os_origem_aberta on frota.os (coalesce(id_veiculo, ''), chave_origem) where chave_origem is not null and status not in ('Encerrada', 'Cancelada');
create index if not exists os_veiculo on frota.os (id_veiculo, aberta_em desc);
create index if not exists os_status on frota.os (status) where status not in ('Encerrada', 'Cancelada');

create table if not exists frota.os_transicoes (
  id bigint generated always as identity primary key, id_os text not null references frota.os, de text, para text not null, em timestamptz not null, id_usuario text, observacao text
);
create index if not exists os_transicoes_os on frota.os_transicoes (id_os, em);

create table if not exists frota.os_checklist_itens (
  id_item text primary key default frota.novo_id(), id_os text not null references frota.os,
  grupo text not null, item text not null, critico boolean not null default false,
  resultado text not null default 'Pendente' check (resultado in ('Pendente', 'Conforme', 'Não Conforme', 'Não se aplica')),
  observacao text, feito_por text references frota.usuarios_perfis, feito_em timestamptz, unique (id_os, grupo, item)
);
create table if not exists frota.os_itens_pecas (  -- a baixa é um movimento do estoque, com custo médio e saldo protegido
  id_item text primary key default frota.novo_id(), id_os text not null references frota.os,
  id_produto text not null references pneus.est_produtos (id), quantidade numeric(14,4) not null check (quantidade > 0),
  status text not null default 'Solicitada' check (status in ('Solicitada', 'Baixada', 'Devolvida', 'Cancelada')),
  custo_unitario numeric(16,6), custo_total numeric(18,4), id_movimento text unique references pneus.est_movimentos (id),
  recondicionada boolean not null default false, garantia_dias int check (garantia_dias > 0), garantia_km numeric(9,0) check (garantia_km > 0), garantia_h numeric(8,0) check (garantia_h > 0),
  id_usuario text, criado_em timestamptz not null default clock_timestamp(), check (status not in ('Baixada', 'Devolvida') or id_movimento is not null)
);
create index if not exists os_itens_pecas_os on frota.os_itens_pecas (id_os);
create index if not exists os_itens_pecas_produto on frota.os_itens_pecas (id_produto);
create table if not exists frota.os_mao_obra (
  id_apontamento text primary key default frota.novo_id(), id_os text not null references frota.os, id_tecnico text not null references frota.usuarios_perfis,
  inicio timestamptz not null, fim timestamptz, pausa_min int not null default 0 check (pausa_min >= 0), valor_hora numeric(10,2) not null default 0 check (valor_hora >= 0),
  horas numeric(8,2) generated always as (round((extract(epoch from fim - inicio) / 3600 - pausa_min / 60.0)::numeric, 2)) stored,
  custo numeric(12,2) generated always as (round((extract(epoch from fim - inicio) / 3600 - pausa_min / 60.0)::numeric * valor_hora, 2)) stored,
  atividade text, check (fim is null or extract(epoch from fim - inicio) > pausa_min * 60)
);
create index if not exists os_mao_obra_os on frota.os_mao_obra (id_os);
create index if not exists os_mao_obra_tecnico on frota.os_mao_obra (id_tecnico, inicio);
create table if not exists frota.os_servicos_terceiros (
  id_servico text primary key default frota.novo_id(), id_os text not null references frota.os, id_fornecedor text not null references pneus.est_fornecedores (id),
  data date not null, nf text not null, descricao text not null, valor numeric(12,2) not null check (valor >= 0),
  garantia_dias int check (garantia_dias > 0), garantia_km numeric(9,0) check (garantia_km > 0), criado_em timestamptz not null default clock_timestamp()
);
create unique index if not exists os_servicos_nf on frota.os_servicos_terceiros (id_fornecedor, frota.norma(nf), id_os, data, valor);
create index if not exists os_servicos_os on frota.os_servicos_terceiros (id_os);

create table if not exists frota.garantias_pecas_servicos (
  id_garantia text primary key default frota.novo_id(), id_veiculo text not null references frota.veiculos, id_os text not null references frota.os,
  tipo text not null check (tipo in ('Peça', 'Serviço')), descricao text not null,
  id_produto text references pneus.est_produtos (id), id_fornecedor text references pneus.est_fornecedores (id),
  id_item_peca text unique references frota.os_itens_pecas, id_servico text unique references frota.os_servicos_terceiros,
  inicio date not null, vence_em date, vence_km numeric(12,1), vence_h numeric(11,1), cancelada boolean not null default false,
  check (num_nonnulls(vence_em, vence_km, vence_h) >= 1)
);
create index if not exists garantias_veiculo on frota.garantias_pecas_servicos (id_veiculo, id_produto);
create index if not exists garantias_os on frota.garantias_pecas_servicos (id_os);

create table if not exists frota.requisicoes_compra (
  id_requisicao text primary key default frota.novo_id(), id_produto text not null references pneus.est_produtos (id), quantidade numeric(14,4) not null check (quantidade > 0),
  motivo text not null check (motivo in ('Falta para OS', 'Estoque mínimo', 'Manual')), id_os text references frota.os,
  status text not null default 'Aberta' check (status in ('Aberta', 'Em compra', 'Atendida', 'Cancelada')), id_usuario text, criado_em timestamptz not null default clock_timestamp()
);
create unique index if not exists requisicoes_aberta on frota.requisicoes_compra (id_produto, motivo, coalesce(id_os, '')) where status in ('Aberta', 'Em compra');

create table if not exists frota.anexos (           -- foto, laudo ou nota de qualquer registro
  id_anexo text primary key default frota.novo_id(), entidade text not null, id_registro text not null, nome text not null, tipo text not null,
  arquivo bytea, caminho text, id_usuario text, criado_em timestamptz not null default clock_timestamp(),
  check (num_nonnulls(arquivo, caminho) = 1), check (octet_length(arquivo) <= 5242880)
);
create index if not exists anexos_registro on frota.anexos (entidade, id_registro);

create table if not exists frota.laudos_preditiva (
  id_laudo text primary key default frota.novo_id(), id_veiculo text not null references frota.veiculos,
  tipo text not null check (tipo in ('Análise de óleo', 'Termografia', 'Bateria', 'Alternador')), data date not null, componente text,
  resultado text not null check (resultado in ('Normal', 'Atenção', 'Crítico')), medidas jsonb not null default '{}', -- ferro, silício, água, temperatura, tensão...
  id_fornecedor text references pneus.est_fornecedores (id), id_leitura text references frota.contadores_leitura, id_os text references frota.os, observacao text
);
create index if not exists laudos_veiculo on frota.laudos_preditiva (id_veiculo, data);

-- ===== Abastecimento e checklist =====

create table if not exists frota.abastecimentos (
  id_abastecimento text primary key default frota.novo_id(), id_veiculo text not null references frota.veiculos, id_os text references frota.os,
  id_leitura text not null references frota.contadores_leitura, data_hora timestamptz not null, data date not null,
  tipo text not null check (tipo in ('Interno', 'Externo')), id_fornecedor text references pneus.est_fornecedores (id), documento text,
  id_motorista text references pneus.est_colaboradores (id), id_movimento text unique references pneus.est_movimentos (id),
  litros_diesel numeric(9,3) not null default 0 check (litros_diesel >= 0), preco_diesel numeric(9,4) not null default 0 check (preco_diesel >= 0),
  litros_arla numeric(9,3) not null default 0 check (litros_arla >= 0), preco_arla numeric(9,4) not null default 0 check (preco_arla >= 0),
  litros_aditivo numeric(9,3) not null default 0 check (litros_aditivo >= 0), valor_aditivo numeric(10,2) not null default 0 check (valor_aditivo >= 0),
  valor_total numeric(12,2) generated always as (round(litros_diesel * preco_diesel + litros_arla * preco_arla + valor_aditivo, 2)) stored,
  tanque_cheio boolean not null default true, justificativa text, alertas text[] not null default '{}', id_usuario text, criado_em timestamptz not null default clock_timestamp(),
  check (litros_diesel + litros_arla > 0), check (tipo = 'Interno' or (id_fornecedor is not null and documento is not null))
);
alter table frota.abastecimentos add column if not exists anulado_em timestamptz, add column if not exists anulado_motivo text; -- anulado fica no histórico e sai das contas
drop index if exists frota.abastecimentos_unico;
create unique index abastecimentos_unico on frota.abastecimentos (id_veiculo, data, round(litros_diesel * preco_diesel + litros_arla * preco_arla + valor_aditivo, 2), coalesce(frota.norma(documento), id_leitura)) where anulado_em is null;
create index if not exists abastecimentos_veiculo on frota.abastecimentos (id_veiculo, data_hora);
-- vindo da bomba: sem leitura quando o painel foi digitado errado; "lido" guarda o que veio na planilha e o motivo
alter table frota.abastecimentos alter column id_leitura drop not null, add column if not exists lido jsonb,
  add column if not exists id_centro text references pneus.est_centros (id); -- vazio = vale o centro atual do veículo; é preenchido com o antigo quando o veículo muda de centro
create index if not exists abastecimentos_documento on frota.abastecimentos (documento, data_hora);
-- o que abastece e não é veículo da frota (equipamento, galão) ou ainda não tem cadastro. Não se liga a mais nada do sistema
create table if not exists frota.abast_itens (codigo text primary key check (codigo ~ '^[A-Za-z0-9._-]{1,20}$'), nome text not null check (length(trim(nome)) between 2 and 60), criado_em timestamptz not null default clock_timestamp());
create table if not exists frota.abast_avulsos (
  id_abastecimento text primary key default frota.novo_id(), codigo text not null, data_hora timestamptz not null, data date not null, litros_diesel numeric(9,3) not null default 0 check (litros_diesel >= 0), litros_arla numeric(9,3) not null default 0 check (litros_arla >= 0),
  documento text, lido jsonb, justificativa text, id_usuario text, criado_em timestamptz not null default clock_timestamp(), anulado_em timestamptz, anulado_motivo text, check (litros_diesel + litros_arla > 0)
);
create index if not exists abast_avulsos_data on frota.abast_avulsos (data);
create unique index if not exists abast_avulsos_unico on frota.abast_avulsos (codigo, documento, data_hora) where anulado_em is null;

create table if not exists frota.checklists_diarios (
  id_checklist text primary key default frota.novo_id(), id_veiculo text not null references frota.veiculos, id_leitura text references frota.contadores_leitura,
  id_motorista text references pneus.est_colaboradores (id), id_usuario text,
  momento text not null check (momento in ('Saída', 'Chegada')), data_hora timestamptz not null default clock_timestamp(),
  itens jsonb not null check (jsonb_typeof(itens) = 'array' and jsonb_array_length(itens) > 0), -- [{item, critico, resultado, obs}]
  critico_reprovado boolean not null default false, id_os text references frota.os, observacao text
);
create index if not exists checklists_veiculo on frota.checklists_diarios (id_veiculo, data_hora desc);

-- ===== Pneus =====

create table if not exists frota.pneu_parametros_modelo ( -- a linha mais específica vale: modelo, depois marca, depois medida, depois a geral
  id_parametro text primary key default frota.novo_id(), marca text, modelo text, medida text,
  limite_vidas int not null default 5 check (limite_vidas between 1 and 5), sulco_novo numeric(4,1) check (sulco_novo > 0),
  sulco_retirada numeric(4,1) not null default 3 check (sulco_retirada >= 1.6), sulco_atencao numeric(4,1) not null default 5, sulco_dif_geminado numeric(4,1) not null default 3,
  psi_direcional numeric(5,1), psi_tracao numeric(5,1), psi_livre numeric(5,1), psi_estepe numeric(5,1),
  psi_tolerancia_pct numeric(4,1) not null default 5, psi_critico_pct numeric(4,1) not null default 10, psi_dif_geminado numeric(4,1) not null default 5, dias_calibracao int not null default 7 check (dias_calibracao > 0),
  recapado_direcional text not null default 'Avisar' check (recapado_direcional in ('Permitir', 'Avisar', 'Bloquear')),
  carcaca_pct numeric(4,1) not null default 30 check (carcaca_pct between 0 and 100),
  check (sulco_atencao > sulco_retirada), check (psi_critico_pct > psi_tolerancia_pct)
);
create unique index if not exists pneu_parametros_unico on frota.pneu_parametros_modelo (coalesce(frota.norma(marca), ''), coalesce(frota.norma(modelo), ''), coalesce(frota.norma(medida), ''));

create table if not exists frota.veiculo_posicoes_layout ( -- as linhas daqui são o limite de pneus do veículo
  id_veiculo text not null references frota.veiculos on delete cascade, posicao text not null,
  eixo int not null, lado text not null check (lado in ('Esquerdo', 'Direito', 'Estepe')), rodado text not null check (rodado in ('Simples', 'Externo', 'Interno', 'Estepe')),
  funcao text not null check (funcao in ('Direcional', 'Tração', 'Livre', 'Estepe')), geminado text, ordem int not null, psi_alvo numeric(5,1) check (psi_alvo > 0),
  primary key (id_veiculo, posicao)
);

create table if not exists frota.pneus (
  id_pneu text primary key default frota.novo_id(), numero_fogo text not null check (frota.norma(numero_fogo) is not null), qr_code text,
  marca text not null, modelo text, medida text not null, indice_carga text, construcao text check (construcao in ('Radial', 'Diagonal')),
  desenho text check (desenho in ('Direcional/Liso', 'Tração/Borrachudo', 'Misto')), dot text check (dot ~ '^(0[1-9]|[1-4][0-9]|5[0-3])[0-9]{2}$'), -- semana e ano
  aquisicao text not null check (aquisicao in ('Novo', 'Recapado', 'Carcaça')),
  id_fornecedor text references pneus.est_fornecedores (id), nf text, data_compra date, valor_compra numeric(10,2) not null default 0 check (valor_compra >= 0),
  garantia_meses int check (garantia_meses > 0), garantia_km numeric(9,0) check (garantia_km > 0),
  vida_atual int not null default 1 check (vida_atual between 1 and 5), km_anterior numeric(10,1) not null default 0 check (km_anterior >= 0), -- rodado antes de entrar no sistema
  status text not null default 'Estoque (Novo)' check (status in ('Em Uso (Rodando)', 'Estoque (Novo)', 'Estoque (Recapado)', 'Estoque (Meia-Vida)', 'Em Conserto', 'Em Recapagem', 'Aguardando Laudo/Garantia', 'Sucateado / Descartado')),
  unidade text, id_centro text references pneus.est_centros (id), ativo boolean not null default true, inativo_motivo text,
  criado_em timestamptz not null default clock_timestamp(), alterado timestamptz not null default clock_timestamp(), check (ativo or length(trim(inativo_motivo)) >= 5)
);
create unique index if not exists pneus_fogo on frota.pneus (frota.norma(numero_fogo));
create unique index if not exists pneus_qr on frota.pneus (qr_code) where qr_code is not null;
create index if not exists pneus_status on frota.pneus (status);

create table if not exists frota.pneu_vidas (
  id_pneu text not null references frota.pneus on delete cascade, vida int not null check (vida between 1 and 5),
  data_inicio date not null, data_fim date, sulco_inicial numeric(4,1) check (sulco_inicial > 0), custo numeric(10,2) not null default 0 check (custo >= 0),
  desenho text, marca_banda text, id_fornecedor text references pneus.est_fornecedores (id), nf text, garantia_meses int, garantia_km numeric(9,0),
  km_anterior numeric(10,1) not null default 0 check (km_anterior >= 0), -- rodado nesta vida antes de entrar no sistema
  primary key (id_pneu, vida)
);

create table if not exists frota.pneu_movimentacoes ( -- cada linha é uma permanência em uma posição; sem saída = montado agora
  id_movimentacao text primary key default frota.novo_id(), lote text not null, id_pneu text not null references frota.pneus, vida int not null,
  tipo text not null check (tipo in ('Montagem', 'Rodízio', 'Transferência', 'Implantação')),
  id_veiculo text not null, posicao text not null, id_os text references frota.os,
  data_entrada timestamptz not null, id_leitura_entrada text references frota.contadores_leitura, km_entrada numeric(12,1),
  data_saida timestamptz, id_leitura_saida text references frota.contadores_leitura, km_saida numeric(12,1), id_os_saida text references frota.os,
  destino text check (destino in ('Outra posição', 'Outro veículo', 'Estoque', 'Conserto', 'Recapagem', 'Sucata', 'Laudo/Garantia')), motivo_saida text,
  roda boolean not null,                            -- falso no estepe: não soma km
  km_rodado numeric(12,1) generated always as (case when roda then km_saida - km_entrada else 0 end) stored,
  alertas text[] not null default '{}', justificativa text, id_usuario text, criado_em timestamptz not null default clock_timestamp(),
  foreign key (id_veiculo, posicao) references frota.veiculo_posicoes_layout, foreign key (id_pneu, vida) references frota.pneu_vidas,
  check (tipo = 'Implantação' or id_os is not null), check ((data_saida is null) = (destino is null)), check (data_saida >= data_entrada), check (km_saida >= km_entrada)
);
create unique index if not exists pneu_montado_unico on frota.pneu_movimentacoes (id_pneu) where data_saida is null;
create unique index if not exists posicao_ocupada_unica on frota.pneu_movimentacoes (id_veiculo, posicao) where data_saida is null;
create index if not exists pneu_mov_pneu on frota.pneu_movimentacoes (id_pneu, data_entrada);
create index if not exists pneu_mov_os on frota.pneu_movimentacoes (id_os);

create table if not exists frota.pneu_inspecoes_sulco (
  id_inspecao text primary key default frota.novo_id(), id_pneu text not null references frota.pneus, vida int not null, data_hora timestamptz not null default clock_timestamp(),
  id_veiculo text references frota.veiculos, posicao text, id_leitura text references frota.contadores_leitura, id_os text references frota.os,
  ombro_interno numeric(4,1) check (ombro_interno between 0 and 40), centro_interno numeric(4,1) check (centro_interno between 0 and 40),
  centro_externo numeric(4,1) check (centro_externo between 0 and 40), ombro_externo numeric(4,1) check (ombro_externo between 0 and 40),
  menor numeric(4,1) generated always as (least(ombro_interno, centro_interno, centro_externo, ombro_externo)) stored,
  desgaste text not null default 'Regular' check (desgaste in ('Regular', 'Central', 'Ombros', 'Unilateral', 'Escamado / Dente de serra', 'Bolha / Corte')),
  origem text not null default 'inspecao' check (origem in ('inspecao', 'implantacao')), alertas text[] not null default '{}', observacao text, id_usuario text,
  foreign key (id_pneu, vida) references frota.pneu_vidas,
  check (num_nonnulls(ombro_interno, centro_interno, centro_externo, ombro_externo) >= case when origem = 'implantacao' then 1 else 3 end)
);
create index if not exists pneu_sulco_pneu on frota.pneu_inspecoes_sulco (id_pneu, vida, data_hora);

create table if not exists frota.pneu_calibracoes (
  id_calibracao text primary key default frota.novo_id(), id_pneu text not null references frota.pneus, id_veiculo text not null references frota.veiculos, posicao text not null,
  id_leitura text references frota.contadores_leitura, id_os text references frota.os, data_hora timestamptz not null default clock_timestamp(),
  psi_alvo numeric(5,1) check (psi_alvo > 0), psi_encontrada numeric(5,1) not null check (psi_encontrada between 0 and 200), psi_ajustada numeric(5,1) check (psi_ajustada between 0 and 200),
  desvio_pct numeric(6,1) generated always as (round((psi_encontrada - psi_alvo) / psi_alvo * 100, 1)) stored,
  termica text not null default 'Frio' check (termica in ('Frio', 'Quente')), itens jsonb not null default '{}', -- valvula, tampa, pedra, corte
  id_anexo text references frota.anexos, observacao text, id_usuario text
);
create index if not exists pneu_calib_pneu on frota.pneu_calibracoes (id_pneu, data_hora);
create index if not exists pneu_calib_veiculo on frota.pneu_calibracoes (id_veiculo, data_hora);

create table if not exists frota.pneu_consertos (
  id_conserto text primary key default frota.novo_id(), id_pneu text not null references frota.pneus, vida int not null, id_os text not null references frota.os, data date not null,
  tipo text not null check (tipo in ('Manchão', 'Vulcanização', 'Troca de válvula', 'Remendo', 'Outro')), id_fornecedor text references pneus.est_fornecedores (id), nf text,
  custo numeric(10,2) not null check (custo >= 0), observacao text, id_usuario text, foreign key (id_pneu, vida) references frota.pneu_vidas
);
create index if not exists pneu_consertos_pneu on frota.pneu_consertos (id_pneu);

create table if not exists frota.pneu_recapagens_lotes (
  id_lote text primary key default frota.novo_id(), numero text not null unique, id_fornecedor text not null references pneus.est_fornecedores (id), id_os text not null references frota.os,
  data_envio date not null, previsao_retorno date not null, nf text, status text not null default 'Enviado' check (status in ('Enviado', 'Retorno parcial', 'Concluído')), observacao text, check (previsao_retorno >= data_envio)
);
create table if not exists frota.pneu_recapagens_itens (
  id_item text primary key default frota.novo_id(), id_lote text not null references frota.pneu_recapagens_lotes, id_pneu text not null references frota.pneus, vida_enviada int not null,
  resultado text check (resultado in ('Aprovada', 'Recusada')), data_retorno date, custo numeric(10,2) check (custo >= 0), desenho text, marca_banda text,
  sulco_inicial numeric(4,1) check (sulco_inicial > 0), garantia_meses int, garantia_km numeric(9,0), motivo_recusa text, unique (id_lote, id_pneu),
  check ((resultado is null) = (data_retorno is null)), check (resultado <> 'Aprovada' or (custo is not null and sulco_inicial is not null)), check (resultado <> 'Recusada' or length(trim(motivo_recusa)) >= 3)
);
create unique index if not exists recapagem_aberta_unica on frota.pneu_recapagens_itens (id_pneu) where resultado is null;

create table if not exists frota.pneu_sucateamentos (
  id_sucateamento text primary key default frota.novo_id(), id_pneu text not null references frota.pneus, vida int not null, id_os text references frota.os, data date not null,
  motivo text not null check (motivo in ('Fim de vida útil / 5 vidas', 'Corte lateral', 'Estouro', 'Bolha/Separação', 'Rodou murcho', 'Desgaste irregular irreversível', 'Recusa na recapagem', 'DOT vencido')),
  laudo text not null check (length(trim(laudo)) >= 10), id_anexo text not null references frota.anexos, sulco numeric(4,1), km_total numeric(12,1),
  prejuizo_borracha numeric(10,2) not null default 0, prejuizo_carcaca numeric(10,2) not null default 0,
  prejuizo_total numeric(10,2) generated always as (prejuizo_borracha + prejuizo_carcaca) stored,
  status text not null default 'Aguardando aprovação' check (status in ('Aguardando aprovação', 'Aprovado', 'Recusado')), id_solicitante text, aprovado_por text references frota.usuarios_perfis, aprovado_em timestamptz, observacao text,
  check ((status = 'Aguardando aprovação') = (aprovado_por is null))
);
create unique index if not exists sucateamento_unico on frota.pneu_sucateamentos (id_pneu) where status <> 'Recusado';

-- ===== Apoio às telas =====
create table if not exists frota.operacoes (id text primary key check (id ~ '^[A-Za-z0-9_-]{8,80}$'), id_usuario text not null, acao text not null, resposta jsonb not null, em timestamptz not null default clock_timestamp()); -- a mesma operação reenviada pela fila sem internet não grava duas vezes
create table if not exists frota.sessoes (resumo bytea primary key, id_usuario text not null references frota.usuarios_perfis, ate timestamptz not null); -- pessoa que entrou com PIN num aparelho compartilhado
insert into frota.parametros values ('em_uso', 'false'), ('demonstracao', 'false') on conflict do nothing;

create index if not exists sessoes_usuario on frota.sessoes (id_usuario);
create index if not exists pneu_sulco_veiculo on frota.pneu_inspecoes_sulco (id_veiculo);
-- nada é acessível de fora: a entrada é só pelas funções de public
do $$ declare t text; begin
  for t in select c.relname from pg_class c where c.relnamespace = 'frota'::regnamespace and c.relkind = 'r' loop execute format('alter table frota.%I enable row level security', t); end loop;
end $$;
revoke all on all tables in schema frota from public;

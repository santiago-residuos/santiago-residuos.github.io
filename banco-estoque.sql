-- Módulo de controle de estoque. Executar depois de banco.sql. Pode ser executado mais de uma vez.
-- Modelado a partir da planilha CONTROLE DE ESTOQUE; o nome da aba e da coluna de origem está ao lado de cada tabela e campo.
-- Movimentos e auditoria só aceitam inclusão: um lançamento errado é estornado por outro lançamento, nunca alterado nem apagado.

-- texto comparável: sem acento, sem diferença de caixa e com um espaço só
create or replace function pneus.est_chave(t text) returns text
language sql immutable set search_path = '' as $$
  select nullif(trim(regexp_replace(translate(lower(coalesce(t, '')), 'áàâãäéèêëíìîïóòôõöúùûüçñ', 'aaaaaeeeeiiiiooooouuuucn'), '\s+', ' ', 'g')), '')
$$;

create table if not exists pneus.est_locais (             -- aba "Cadastro de Locais" (lista de Entradas, Saidas e Estoque)
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  local text not null, responsavel text,
  ativo boolean not null default true, criado_em timestamptz not null default clock_timestamp(), alterado timestamptz not null default clock_timestamp()
);
create unique index if not exists est_locais_unico on pneus.est_locais (pneus.est_chave(local));

create table if not exists pneus.est_fornecedores (       -- aba "Cadastro de Fornecedores" (lista de Entradas)
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  empresa text not null, codigo text, email text, endereco text, fone text,
  ativo boolean not null default true, criado_em timestamptz not null default clock_timestamp(), alterado timestamptz not null default clock_timestamp()
);
create unique index if not exists est_fornecedores_unico on pneus.est_fornecedores (pneus.est_chave(empresa));

create table if not exists pneus.est_clientes (           -- aba "Cadastro de Clientes": os setores que retiram material (lista de Saidas)
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  setor text not null, codigo text, responsavel text, endereco text, fone text,
  ativo boolean not null default true, criado_em timestamptz not null default clock_timestamp(), alterado timestamptz not null default clock_timestamp()
);
create unique index if not exists est_clientes_unico on pneus.est_clientes (pneus.est_chave(setor));

create table if not exists pneus.est_produtos (           -- aba "Cadastro de Produtos" (lista de Entradas e Saidas)
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  codigo text not null, nome text not null, unidade text not null, minimo numeric(14,4) check (minimo >= 0),
  categoria text, endereco text,                          -- não existem na planilha: preenchidos no sistema
  saldo numeric(14,4) not null default 0 check (saldo >= 0), medio numeric(16,6) not null default 0 check (medio >= 0),
  ativo boolean not null default true, criado_em timestamptz not null default clock_timestamp(), criado_por text not null, alterado timestamptz not null default clock_timestamp()
);
create unique index if not exists est_produtos_codigo on pneus.est_produtos (lower(codigo));
create unique index if not exists est_produtos_nome on pneus.est_produtos (pneus.est_chave(nome));
create index if not exists est_produtos_alterado on pneus.est_produtos (alterado);
create index if not exists est_produtos_categoria on pneus.est_produtos (categoria);

create table if not exists pneus.est_saldos (             -- saldo por local; o próprio banco recusa saldo negativo
  produto text not null references pneus.est_produtos (id), local text not null references pneus.est_locais (id),
  quantidade numeric(14,4) not null default 0 check (quantidade >= 0), primary key (produto, local)
);
create index if not exists est_saldos_local on pneus.est_saldos (local);

create sequence if not exists pneus.est_mov_n;
create table if not exists pneus.est_movimentos (         -- abas "Entradas" e "Saidas", mais ajustes e estornos: o Kardex
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,90}$'),
  n bigint not null unique, lote text not null,           -- lote: o que foi lançado junto
  tipo text not null check (tipo in ('entrada', 'saida', 'ajuste', 'estorno')), sinal smallint not null check (sinal in (1, -1)),
  produto text not null references pneus.est_produtos (id), local text not null references pneus.est_locais (id),
  data date not null, quantidade numeric(14,4) not null check (quantidade > 0),
  custo numeric(16,6) not null check (custo >= 0), total numeric(18,4) not null, -- Custo Unitário e Custo Total
  fornecedor text references pneus.est_fornecedores (id), nota text, lote_fab text, validade date, descricao text,
  seq bigint, cliente text references pneus.est_clientes (id), equipamento text, colecao text not null default 'veiculos' check (colecao = 'veiculos'), veiculo text,
  responsavel text, os text, motivo text, justificativa text,
  estorna text unique references pneus.est_movimentos (id),
  saldo_antes numeric(14,4) not null, saldo_depois numeric(14,4) not null, medio_antes numeric(16,6) not null, medio_depois numeric(16,6) not null,
  origem text not null default 'sistema' check (origem in ('sistema', 'planilha')), base text, -- base: reconhece a mesma linha numa nova importação
  por text not null, papel text not null, criado_em timestamptz not null default clock_timestamp(),
  foreign key (colecao, veiculo) references pneus.docs (colecao, id),
  check (tipo <> 'entrada' or (fornecedor is not null and nota is not null)), check (tipo <> 'saida' or (cliente is not null and responsavel is not null)),
  check (tipo <> 'ajuste' or (motivo is not null and justificativa is not null)), check ((tipo = 'estorno') = (estorna is not null))
);
create index if not exists est_movimentos_produto on pneus.est_movimentos (produto, n);
create index if not exists est_movimentos_data on pneus.est_movimentos (data);
create index if not exists est_movimentos_criado on pneus.est_movimentos (criado_em);
create index if not exists est_movimentos_lote on pneus.est_movimentos (lote);
create index if not exists est_movimentos_base on pneus.est_movimentos (base);
create index if not exists est_movimentos_fornecedor on pneus.est_movimentos (fornecedor, nota);
create index if not exists est_movimentos_cliente on pneus.est_movimentos (cliente);
create index if not exists est_movimentos_local on pneus.est_movimentos (local);
create index if not exists est_movimentos_veiculo on pneus.est_movimentos (colecao, veiculo);

create table if not exists pneus.est_auditoria (
  n bigint generated always as identity primary key, quando timestamptz not null default clock_timestamp(),
  tabela text not null, item text not null, nome text, acao text not null, antes jsonb, depois jsonb, por text not null, papel text not null
);
create index if not exists est_auditoria_item on pneus.est_auditoria (tabela, item);

-- EPI (produtos cuja categoria começa com "EPI"): quem recebe, CA, periodicidade de troca em dias e baixas de uso
create or replace function pneus.est_epi(categoria text) returns boolean language sql immutable set search_path = '' as $$ select coalesce(pneus.est_chave(categoria) like 'epi%', false) $$;
create table if not exists pneus.est_colaboradores (
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  nome text not null, matricula text, funcao text, setor text references pneus.est_clientes (id),
  ativo boolean not null default true, criado_em timestamptz not null default clock_timestamp(), alterado timestamptz not null default clock_timestamp()
);
create unique index if not exists est_colaboradores_unico on pneus.est_colaboradores (pneus.est_chave(nome), coalesce(lower(matricula), ''));
create unique index if not exists est_colaboradores_matricula on pneus.est_colaboradores (lower(matricula)) where matricula is not null;
alter table pneus.est_colaboradores add column if not exists admissao date, add column if not exists treino date, add column if not exists instrutor text, add column if not exists riscos text, -- treino: orientação e treinamento sobre o uso do EPI
  add column if not exists tam_calcado text, add column if not exists tam_luva text, add column if not exists tam_roupa text, add column if not exists obs text;
create index if not exists est_colaboradores_setor on pneus.est_colaboradores (setor);
alter table pneus.est_produtos add column if not exists ca text, add column if not exists troca int check (troca between 1 and 3650);
-- ca e troca do movimento guardam o que valia no dia da entrega, como saiu no comprovante
alter table pneus.est_movimentos add column if not exists colaborador text references pneus.est_colaboradores (id), add column if not exists ca text, add column if not exists troca int, add column if not exists epi_motivo text;
create index if not exists est_movimentos_colaborador on pneus.est_movimentos (colaborador);
create table if not exists pneus.est_epi_baixas (         -- EPI que saiu de uso sem reposição do mesmo item; por_mov: a entrega que o substituiu
  mov text not null references pneus.est_movimentos (id), por_mov text not null default '', motivo text not null, por text not null, criado_em timestamptz not null default clock_timestamp(),
  primary key (mov, por_mov)
);

-- centros de custo: cada produto tem o seu; a categoria guarda o centro padrão dos produtos dela
create table if not exists pneus.est_centros (
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  nome text not null, descricao text, tipo text, ativo boolean not null default true, criado_em timestamptz not null default clock_timestamp(), alterado timestamptz not null default clock_timestamp()
);
create unique index if not exists est_centros_unico on pneus.est_centros (pneus.est_chave(nome));
create table if not exists pneus.est_categorias (
  id text primary key, nome text not null, centro text references pneus.est_centros (id), alterado timestamptz not null default clock_timestamp()  -- id: 'g' + md5 da chave do nome
);
create index if not exists est_categorias_centro on pneus.est_categorias (centro);
alter table pneus.est_produtos add column if not exists centro text references pneus.est_centros (id);
alter table pneus.est_movimentos add column if not exists centro text references pneus.est_centros (id); -- o que valia no dia do lançamento
create index if not exists est_produtos_centro on pneus.est_produtos (centro);
create index if not exists est_movimentos_centro on pneus.est_movimentos (centro);
create or replace function pneus.est_centro_de(categoria text) returns text language sql stable set search_path = '' as $$ select x.centro from pneus.est_categorias x where x.id = 'g' || md5(pneus.est_chave(categoria)) $$;

create or replace function pneus.est_imutavel() returns trigger language plpgsql set search_path = '' as $$
begin raise exception 'Registro permanente: % não aceita alteração nem exclusão.', tg_table_name; end $$;
do $$ declare t text; begin
  foreach t in array array['est_movimentos', 'est_auditoria', 'est_epi_baixas'] loop
    execute format('drop trigger if exists imutavel on pneus.%I', t); execute format('drop trigger if exists imutavel_t on pneus.%I', t);
    execute format('create trigger imutavel before update or delete on pneus.%I for each row execute function pneus.est_imutavel()', t);
    execute format('create trigger imutavel_t before truncate on pneus.%I for each statement execute function pneus.est_imutavel()', t);
  end loop;
  foreach t in array array['est_locais', 'est_fornecedores', 'est_clientes', 'est_produtos', 'est_saldos', 'est_movimentos', 'est_auditoria', 'est_colaboradores', 'est_epi_baixas', 'est_centros', 'est_categorias'] loop
    execute format('alter table pneus.%I enable row level security', t);
  end loop;
end $$;

-- avisa as telas abertas de que algo mudou; o aviso não leva nenhum dado
create or replace function pneus.est_avisa() returns void language plpgsql security definer set search_path = '' as $$
begin perform realtime.send('{}'::jsonb, 'mudou', 'estoque', false); exception when others then null; end $$;

create or replace function pneus.est_hoje() returns date language sql stable set search_path = '' as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;
create or replace function pneus.est_num(t text) returns numeric language sql immutable set search_path = '' as $$ select case when t ~ '^-?\d{1,9}(\.\d{1,12})?$' then t::numeric end $$;
create or replace function pneus.est_txt(t text, n int default 200) returns text language sql immutable set search_path = '' as $$ select nullif(left(trim(coalesce(t, '')), n), '') $$;
create or replace function pneus.est_data(t text) returns date language plpgsql immutable set search_path = '' as $$
begin return case when t ~ '^\d{4}-\d\d-\d\d$' then t::date end; exception when others then return null; end $$;
create or replace function pneus.est_base(m pneus.est_movimentos) returns text language sql stable set search_path = '' as $$
  select case m.tipo when 'entrada' then concat_ws('|', 'E', m.data, m.produto, m.nota, m.fornecedor, trim_scale(m.quantidade), trim_scale(m.custo))
    when 'saida' then concat_ws('|', 'S', m.seq, m.data, m.produto, m.cliente, trim_scale(m.quantidade)) end
$$;

create or replace function pneus.est_produto_json(x pneus.est_produtos, p text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select to_jsonb(x) - 'criado_por' - 'criado_em' - case when p = 'gestor' then '' else 'medio' end
    || jsonb_build_object('locais', coalesce((select jsonb_object_agg(s.local, s.quantidade) from pneus.est_saldos s where s.produto = x.id and s.quantidade > 0), '{}'::jsonb))
$$;

create or replace function public.ler_estoque(chave text, desde timestamptz default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare p text := pneus.papel_de(chave); d timestamptz := coalesce(desde - interval '15 seconds', '-infinity');
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object('agora', now(),
    'produtos', coalesce((select jsonb_agg(pneus.est_produto_json(x, p)) from pneus.est_produtos x where x.alterado > d), '[]'::jsonb),
    'locais', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em') from pneus.est_locais x where x.alterado > d), '[]'::jsonb),
    'fornecedores', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em') from pneus.est_fornecedores x where p = 'gestor' and x.alterado > d), '[]'::jsonb),
    'colaboradores', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em') from pneus.est_colaboradores x where p = 'gestor' and x.alterado > d), '[]'::jsonb),
    'centros', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em') from pneus.est_centros x where x.alterado > d), '[]'::jsonb),
    'categorias', coalesce((select jsonb_agg(to_jsonb(x)) from pneus.est_categorias x where p = 'gestor' and x.alterado > d), '[]'::jsonb),
    'baixas', coalesce((select jsonb_agg(to_jsonb(x)) from pneus.est_epi_baixas x where p = 'gestor' and x.criado_em > d), '[]'::jsonb),
    'clientes', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em') from pneus.est_clientes x where p = 'gestor' and x.alterado > d), '[]'::jsonb),
    'movimentos', coalesce((select jsonb_agg(jsonb_strip_nulls(to_jsonb(x) - 'colecao' - 'base') order by x.n) from pneus.est_movimentos x where p = 'gestor' and x.criado_em > d), '[]'::jsonb));
end $$;

-- a resposta de quem gravou: o que mudou nesta transação
create or replace function pneus.est_volta(ini timestamptz, extra jsonb default '{}') returns jsonb
language sql stable security definer set search_path = '' as $$
  select extra || jsonb_build_object(
    'produtos', coalesce((select jsonb_agg(pneus.est_produto_json(x, 'gestor')) from pneus.est_produtos x where x.alterado >= ini), '[]'::jsonb),
    'locais', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em') from pneus.est_locais x where x.alterado >= ini), '[]'::jsonb),
    'fornecedores', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em') from pneus.est_fornecedores x where x.alterado >= ini), '[]'::jsonb),
    'colaboradores', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em') from pneus.est_colaboradores x where x.alterado >= ini), '[]'::jsonb),
    'centros', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em') from pneus.est_centros x where x.alterado >= ini), '[]'::jsonb),
    'categorias', coalesce((select jsonb_agg(to_jsonb(x)) from pneus.est_categorias x where x.alterado >= ini), '[]'::jsonb),
    'baixas', coalesce((select jsonb_agg(to_jsonb(x)) from pneus.est_epi_baixas x where x.criado_em >= ini), '[]'::jsonb),
    'clientes', coalesce((select jsonb_agg(to_jsonb(x) - 'criado_em') from pneus.est_clientes x where x.alterado >= ini), '[]'::jsonb),
    'movimentos', coalesce((select jsonb_agg(jsonb_strip_nulls(to_jsonb(x) - 'colecao' - 'base') order by x.n) from pneus.est_movimentos x where x.criado_em >= ini), '[]'::jsonb))
$$;

-- Um movimento: trava o produto, confere o saldo, recalcula o custo médio e grava o Kardex e a auditoria.
-- Duas baixas ao mesmo tempo entram em fila nesta trava; a segunda já enxerga o saldo que a primeira deixou.
create or replace function pneus.est_lanca(r pneus.est_movimentos) returns void
language plpgsql security definer set search_path = '' as $$
declare pr pneus.est_produtos; s numeric; novo numeric;
begin
  select * into pr from pneus.est_produtos x where x.id = r.produto for update;
  if not found then raise exception 'produto' using errcode = 'P0001'; end if;
  if not pr.ativo and r.tipo <> 'estorno' then raise exception 'inativo' using errcode = 'P0001', detail = jsonb_build_object('nome', pr.nome)::text; end if;
  insert into pneus.est_saldos (produto, local) values (r.produto, r.local) on conflict do nothing;
  select x.quantidade into s from pneus.est_saldos x where x.produto = r.produto and x.local = r.local for update;
  if r.sinal = -1 and s < r.quantidade then raise exception 'saldo' using errcode = 'P0001', detail = jsonb_build_object('nome', pr.nome, 'unidade', pr.unidade, 'saldo', trim_scale(s), 'pedido', trim_scale(r.quantidade))::text; end if;
  r.centro := coalesce(r.centro, pr.centro); r.custo := coalesce(r.custo, pr.medio); r.total := round(r.quantidade * r.custo, 4); novo := pr.saldo + r.sinal * r.quantidade;
  r.saldo_antes := pr.saldo; r.medio_antes := pr.medio; r.saldo_depois := novo;
  r.medio_depois := case when r.sinal = 1 then round((pr.saldo * pr.medio + r.quantidade * r.custo) / novo, 6)
    when r.tipo = 'estorno' and novo > 0 then greatest(0, round((pr.saldo * pr.medio - r.quantidade * r.custo) / novo, 6)) else pr.medio end;
  r.n := nextval('pneus.est_mov_n'); r.criado_em := clock_timestamp(); r.colecao := 'veiculos'; r.origem := coalesce(r.origem, 'sistema');
  if r.tipo = 'saida' and r.seq is null then perform pg_advisory_xact_lock(740021); r.seq := (select coalesce(max(x.seq), 0) + 1 from pneus.est_movimentos x); end if;
  r.base := pneus.est_base(r);
  insert into pneus.est_movimentos values (r.*);
  update pneus.est_saldos x set quantidade = x.quantidade + r.sinal * r.quantidade where x.produto = r.produto and x.local = r.local;
  update pneus.est_produtos x set saldo = novo, medio = r.medio_depois, alterado = clock_timestamp() where x.id = r.produto;
  insert into pneus.est_auditoria (tabela, item, nome, acao, antes, depois, por, papel) values ('movimentos', r.id, pr.nome, r.tipo,
    jsonb_build_object('saldo', pr.saldo, 'medio', pr.medio), jsonb_strip_nulls(to_jsonb(r) - 'colecao' - 'base' - 'n' - 'por' - 'papel' - 'criado_em' - 'saldo_antes' - 'saldo_depois' - 'medio_antes' - 'medio_depois') || jsonb_build_object('saldo', novo, 'medio', r.medio_depois), r.por, r.papel);
end $$;

create or replace function pneus.est_quem(usuario text) returns text language sql immutable set search_path = '' as $$ select case when length(trim(coalesce(usuario, ''))) >= 3 then left(trim(usuario), 80) end $$;

-- itens: entrada e saída [{produto, quantidade, custo, lote_fab, validade}]; ajuste [{produto, contado, visto}]
-- Tudo ou nada. Repetir o mesmo lote não duplica.
create or replace function public.movimentar_estoque(chave text, lote text, tipo text, cab jsonb, itens jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  p text := pneus.papel_de(chave); quem text := pneus.est_quem(usuario); ini timestamptz := clock_timestamp(); r pneus.est_movimentos; b pneus.est_movimentos; i jsonb; k int := 0; q numeric; s numeric; m text; det text; colab text := nullif(cab->>'colaborador', ''); pe pneus.est_produtos; eid text;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if quem is null then return jsonb_build_object('erro', 'usuario'); end if;
  if coalesce(lote, '') !~ '^[A-Za-z0-9_-]{8,80}$' or coalesce(tipo, '') not in ('entrada', 'saida', 'ajuste') or jsonb_typeof(cab) is distinct from 'object' or jsonb_typeof(itens) is distinct from 'array' or jsonb_array_length(itens) not between 1 and 200 then return jsonb_build_object('erro', 'dados'); end if;
  perform pg_advisory_xact_lock(hashtextextended('est' || lote, 0));
  if exists (select from pneus.est_movimentos x where x.lote = lote) then
    return pneus.est_volta(coalesce((select min(x.criado_em) from pneus.est_movimentos x where x.lote = lote), ini)); end if;
  b.lote := lote; b.tipo := tipo; b.por := quem; b.papel := p; b.data := pneus.est_data(cab->>'data'); b.local := cab->>'local'; b.descricao := pneus.est_txt(cab->>'descricao', 500);
  if b.data is null or b.data < '2000-01-01' or b.data > pneus.est_hoje() then return jsonb_build_object('erro', 'data'); end if;
  if not exists (select from pneus.est_locais x where x.id = b.local and x.ativo) then return jsonb_build_object('erro', 'local'); end if;
  if tipo = 'entrada' then
    b.sinal := 1; b.fornecedor := cab->>'fornecedor'; b.nota := pneus.est_txt(cab->>'nota', 60);
    if not exists (select from pneus.est_fornecedores x where x.id = b.fornecedor and x.ativo) then return jsonb_build_object('erro', 'fornecedor'); end if;
    if b.nota is null then return jsonb_build_object('erro', 'nota'); end if;
  elsif tipo = 'saida' then
    b.sinal := -1; b.cliente := cab->>'cliente'; b.veiculo := nullif(cab->>'veiculo', ''); b.equipamento := pneus.est_txt(cab->>'equipamento', 120); b.responsavel := pneus.est_txt(cab->>'responsavel', 120); b.os := pneus.est_txt(cab->>'os', 60);
    if not exists (select from pneus.est_clientes x where x.id = b.cliente and x.ativo) then return jsonb_build_object('erro', 'cliente'); end if;
    if length(coalesce(b.responsavel, '')) < 3 then return jsonb_build_object('erro', 'responsavel'); end if;
    if b.veiculo is not null and not exists (select from pneus.docs x where x.colecao = 'veiculos' and x.id = b.veiculo) then return jsonb_build_object('erro', 'veiculo'); end if;
    b.centro := nullif(cab->>'centro', ''); -- vazio: o do cadastro de cada produto
    if b.centro is not null and not exists (select from pneus.est_centros x where x.id = b.centro and x.ativo) then return jsonb_build_object('erro', 'centro'); end if;
    if b.veiculo is not null and b.os is null then return jsonb_build_object('erro', 'os'); end if;
    if exists (select from pneus.est_produtos x where x.id in (select y->>'produto' from jsonb_array_elements(itens) y) and pneus.est_epi(x.categoria)) then -- EPI só sai para uma pessoa identificada
      if not exists (select from pneus.est_colaboradores x where x.id = colab and x.ativo) then return jsonb_build_object('erro', 'colaborador'); end if;
      if pneus.est_txt(cab->>'epi_motivo', 60) is null then return jsonb_build_object('erro', 'epi_motivo'); end if;
    end if;
  else
    b.motivo := pneus.est_txt(cab->>'motivo', 80); b.justificativa := pneus.est_txt(cab->>'justificativa', 500);
    if b.motivo is null or length(coalesce(b.justificativa, '')) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  end if;
  perform 1 from pneus.est_produtos x where x.id in (select y->>'produto' from jsonb_array_elements(itens) y) order by x.id for update; -- sempre na mesma ordem, para duas gravações não travarem uma à outra
  begin
    for i in select x from jsonb_array_elements(itens) x loop
      k := k + 1; r := b; r.id := lote || '-' || k; r.produto := i->>'produto';
      if tipo = 'ajuste' then
        q := pneus.est_num(i->>'contado'); s := coalesce((select x.quantidade from pneus.est_saldos x where x.produto = r.produto and x.local = r.local), 0);
        if q is null or q < 0 then raise exception 'quantidade' using errcode = 'P0001'; end if;
        if s is distinct from pneus.est_num(i->>'visto') then raise exception 'mudou' using errcode = 'P0001', detail = jsonb_build_object('nome', (select x.nome from pneus.est_produtos x where x.id = r.produto), 'saldo', trim_scale(s))::text; end if;
        if q = s then raise exception 'igual' using errcode = 'P0001'; end if;
        r.sinal := sign(q - s); r.quantidade := abs(q - s); if r.sinal = 1 then r.custo := pneus.est_num(i->>'custo'); end if;
      else
        r.quantidade := round(pneus.est_num(i->>'quantidade'), 4); if coalesce(r.quantidade, 0) <= 0 then raise exception 'quantidade' using errcode = 'P0001'; end if;
      end if;
      if tipo = 'entrada' then
        r.custo := pneus.est_num(i->>'custo'); r.lote_fab := pneus.est_txt(i->>'lote_fab', 60); r.validade := pneus.est_data(i->>'validade');
        if r.custo is null or r.custo < 0 then raise exception 'custo' using errcode = 'P0001'; end if;
        if not coalesce((cab->>'repete')::boolean, false) and exists (select from pneus.est_movimentos x where x.fornecedor = r.fornecedor and x.nota = r.nota and x.produto = r.produto and x.tipo = 'entrada' and x.lote <> lote and not exists (select from pneus.est_movimentos y where y.estorna = x.id)) then
          raise exception 'nota_repetida' using errcode = 'P0001', detail = jsonb_build_object('nome', (select x.nome from pneus.est_produtos x where x.id = r.produto))::text; end if;
      end if;
      if tipo = 'saida' then
        select * into pe from pneus.est_produtos x where x.id = r.produto;
        if pneus.est_epi(pe.categoria) then r.colaborador := colab; r.ca := pe.ca; r.troca := pe.troca; r.epi_motivo := pneus.est_txt(cab->>'epi_motivo', 60); eid := r.id; end if;
      end if;
      perform pneus.est_lanca(r);
    end loop;
    if eid is not null and jsonb_typeof(cab->'substitui') = 'array' then
      insert into pneus.est_epi_baixas (mov, por_mov, motivo, por) select x.id, eid, 'Substituído por outro modelo ou tamanho', quem from pneus.est_movimentos x where x.tipo = 'saida' and x.colaborador = colab and x.lote <> lote and x.id in (select jsonb_array_elements_text(cab->'substitui'));
    end if;
  exception when sqlstate 'P0001' then get stacked diagnostics m = message_text, det = pg_exception_detail; return jsonb_build_object('erro', m, 'item', k) || coalesce(nullif(det, '')::jsonb, '{}'::jsonb); -- nada do lote fica gravado
  end;
  perform pneus.est_avisa(); return pneus.est_volta(ini);
end $$;

-- lançamento contrário, com o mesmo custo; o original continua no Kardex
create or replace function public.estornar_estoque(chave text, id text, motivo text, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := pneus.est_quem(usuario); ini timestamptz := clock_timestamp(); o pneus.est_movimentos; r pneus.est_movimentos; m text; det text;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if quem is null then return jsonb_build_object('erro', 'usuario'); end if;
  if length(trim(coalesce(motivo, ''))) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  select * into o from pneus.est_movimentos x where x.id = id; if not found then return jsonb_build_object('erro', 'dados'); end if;
  if o.tipo <> 'saida' then return jsonb_build_object('erro', 'so_saida'); end if; -- estornar entrada ou ajuste recalcularia o custo médio
  perform 1 from pneus.est_produtos x where x.id = o.produto for update;
  if exists (select from pneus.est_movimentos x where x.estorna = id) then return jsonb_build_object('erro', 'estornado'); end if;
  r.id := 'x-' || left(id, 80); r.lote := r.id; r.tipo := 'estorno'; r.sinal := -o.sinal; r.produto := o.produto; r.local := o.local; r.data := pneus.est_hoje(); r.quantidade := o.quantidade; r.custo := o.custo;
  r.fornecedor := o.fornecedor; r.nota := o.nota; r.cliente := o.cliente; r.equipamento := o.equipamento; r.veiculo := o.veiculo; r.responsavel := o.responsavel; r.os := o.os; r.colaborador := o.colaborador; r.ca := o.ca; r.centro := o.centro;
  r.estorna := id; r.motivo := 'Estorno'; r.justificativa := left(trim(motivo), 500); r.por := quem; r.papel := p;
  begin perform pneus.est_lanca(r);
  exception when sqlstate 'P0001' then get stacked diagnostics m = message_text, det = pg_exception_detail; return jsonb_build_object('erro', m) || coalesce(nullif(det, '')::jsonb, '{}'::jsonb); end;
  perform pneus.est_avisa(); return pneus.est_volta(ini);
end $$;

-- EPI devolvido, perdido ou que a pessoa não usa mais: sai do controle de trocas
create or replace function public.encerrar_epi(chave text, mov text, motivo text, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := pneus.est_quem(usuario); ini timestamptz := clock_timestamp(); o pneus.est_movimentos;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if quem is null then return jsonb_build_object('erro', 'usuario'); end if;
  if length(trim(coalesce(motivo, ''))) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  select * into o from pneus.est_movimentos x where x.id = mov; if not found or o.tipo <> 'saida' or o.colaborador is null then return jsonb_build_object('erro', 'dados'); end if;
  insert into pneus.est_epi_baixas (mov, motivo, por) values (mov, left(trim(motivo), 200), quem) on conflict do nothing;
  if found then insert into pneus.est_auditoria (tabela, item, nome, acao, depois, por, papel) values ('epi', mov, (select x.nome from pneus.est_produtos x where x.id = o.produto), 'EPI fora de uso', jsonb_build_object('colaborador', o.colaborador, 'motivo', left(trim(motivo), 200)), quem, p); end if;
  perform pneus.est_avisa(); return pneus.est_volta(ini);
end $$;

-- centro de custo por categoria: vale para os produtos sem centro e para os que seguiam o centro anterior da categoria; todos = true troca também as exceções
create or replace function public.centro_categorias(chave text, itens jsonb, todos boolean, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := pneus.est_quem(usuario); ini timestamptz := clock_timestamp(); i jsonb; c text; z text; k text; velho text;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if quem is null then return jsonb_build_object('erro', 'usuario'); end if;
  if jsonb_typeof(itens) is distinct from 'array' or jsonb_array_length(itens) not between 1 and 500 then return jsonb_build_object('erro', 'dados'); end if;
  if exists (select from jsonb_array_elements(itens) y where pneus.est_txt(y->>'categoria') is null) then return jsonb_build_object('erro', 'dados'); end if;
  if exists (select from jsonb_array_elements(itens) y where not exists (select from pneus.est_centros x where x.id = y->>'centro' and x.ativo)) then return jsonb_build_object('erro', 'centro'); end if;
  perform pg_advisory_xact_lock(740023);
  for i in select y from jsonb_array_elements(itens) y loop
    c := pneus.est_txt(i->>'categoria'); z := i->>'centro'; k := 'g' || md5(pneus.est_chave(c)); velho := null;
    select x.centro into velho from pneus.est_categorias x where x.id = k;
    insert into pneus.est_categorias (id, nome, centro) values (k, c, z) on conflict (id) do update set nome = excluded.nome, centro = excluded.centro, alterado = clock_timestamp();
    if velho is distinct from z then insert into pneus.est_auditoria (tabela, item, nome, acao, antes, depois, por, papel) values ('categorias', k, c, 'centro da categoria', jsonb_build_object('centro', velho), jsonb_build_object('centro', z), quem, p); end if;
    with a as (select x.id, x.nome, x.centro from pneus.est_produtos x where pneus.est_chave(x.categoria) = pneus.est_chave(c) and x.centro is distinct from z and (coalesce(todos, false) or x.centro is null or x.centro = velho) order by x.id for update),
      u as (update pneus.est_produtos x set centro = z, alterado = clock_timestamp() from a where x.id = a.id returning x.id)
    insert into pneus.est_auditoria (tabela, item, nome, acao, antes, depois, por, papel) select 'produtos', a.id, a.nome, 'alterado', jsonb_build_object('centro', a.centro), jsonb_build_object('centro', z), quem, p from a join u using (id);
  end loop;
  perform pneus.est_avisa(); return pneus.est_volta(ini);
end $$;

-- próximo código automático: a planilha tem a coluna Código, mas vazia
create or replace function pneus.est_codigo() returns text language sql volatile security definer set search_path = '' as $$
  select case when n < 10000 then lpad(n::text, 4, '0') else n::text end from (select coalesce(max(codigo::bigint), 0) + 1 n from pneus.est_produtos where codigo ~ '^\d{1,9}$') x
$$;

-- Cadastros. itens: [{id, campos...}]; campo ausente fica como está.
create or replace function public.gravar_estoque(chave text, tabela text, itens jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  p text := pneus.papel_de(chave); quem text := pneus.est_quem(usuario); ini timestamptz := clock_timestamp(); i jsonb; a jsonb; n jsonb; k text; nome text; x jsonb; c text; m text; det text;
  campos text[] := case tabela when 'produtos' then array['codigo', 'nome', 'unidade', 'categoria', 'endereco', 'ca', 'centro'] when 'centros' then array['nome', 'descricao', 'tipo'] when 'colaboradores' then array['nome', 'matricula', 'funcao', 'setor', 'admissao', 'treino', 'instrutor', 'riscos', 'tam_calcado', 'tam_luva', 'tam_roupa', 'obs'] when 'fornecedores' then array['empresa', 'codigo', 'email', 'endereco', 'fone'] when 'clientes' then array['setor', 'codigo', 'responsavel', 'endereco', 'fone'] when 'locais' then array['local', 'responsavel'] end;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if quem is null then return jsonb_build_object('erro', 'usuario'); end if;
  if campos is null or jsonb_typeof(itens) is distinct from 'array' or jsonb_array_length(itens) not between 1 and 2000 then return jsonb_build_object('erro', 'dados'); end if;
  if tabela = 'produtos' then perform pg_advisory_xact_lock(740022); end if;
  begin
    for i in select y from jsonb_array_elements(itens) y loop
      k := i->>'id'; if coalesce(k, '') !~ '^[A-Za-z0-9_-]{1,80}$' then raise exception 'dados' using errcode = 'P0001'; end if;
      execute format('select to_jsonb(t) from pneus.%I t where t.id = $1 for update', 'est_' || tabela) into a using k;
      n := coalesce(a, jsonb_build_object('ativo', true));
      foreach c in array campos loop if i ? c then n := n || jsonb_build_object(c, regexp_replace(pneus.est_txt(i->>c), '\s+', ' ', 'g')); end if; end loop;
      if i ? 'ativo' then n := n || jsonb_build_object('ativo', i->'ativo' = 'true'::jsonb); end if;
      if tabela = 'produtos' then
        if i ? 'minimo' then
          if i->>'minimo' is not null and coalesce(pneus.est_num(i->>'minimo'), -1) < 0 then raise exception 'minimo' using errcode = 'P0001'; end if;
          n := n || jsonb_build_object('minimo', pneus.est_num(i->>'minimo')); end if;
        if i ? 'troca' then
          if i->>'troca' is not null and (i->>'troca' !~ '^\d{1,4}$' or (i->>'troca')::int not between 1 and 3650) then raise exception 'troca' using errcode = 'P0001'; end if;
          n := n || jsonb_build_object('troca', (i->>'troca')::int); end if;
        n := n || jsonb_build_object('unidade', upper(n->>'unidade'), 'codigo', upper(coalesce(n->>'codigo', case when a is null then pneus.est_codigo() end)));
        if n->>'codigo' is null or n->>'codigo' !~ '^[A-Z0-9./_-]{1,30}$' then raise exception 'codigo' using errcode = 'P0001'; end if;
        if n->>'centro' is null and a is null then n := n || jsonb_build_object('centro', pneus.est_centro_de(n->>'categoria')); end if;
        if n->>'centro' is null and (a is null or i ? 'centro') or n->>'centro' is distinct from a->>'centro' and not exists (select from pneus.est_centros z where z.id = n->>'centro' and z.ativo) then raise exception 'centro' using errcode = 'P0001'; end if;
        if n->>'unidade' is null then raise exception 'unidade' using errcode = 'P0001'; end if;
        if a is not null and not (n->>'ativo')::boolean and (a->>'saldo')::numeric > 0 then raise exception 'com_saldo' using errcode = 'P0001'; end if;
      end if;
      if tabela = 'colaboradores' and n->>'setor' is not null and not exists (select from pneus.est_clientes z where z.id = n->>'setor') then raise exception 'cliente' using errcode = 'P0001'; end if;
      if tabela = 'colaboradores' and exists (select from unnest(array['admissao', 'treino']) z where n->>z is not null and coalesce(pneus.est_data(n->>z), 'infinity'::date) > pneus.est_hoje()) then raise exception 'data' using errcode = 'P0001'; end if;
      nome := n->>(case tabela when 'produtos' then 'nome' else campos[1] end); if length(coalesce(nome, '')) < 2 then raise exception 'nome' using errcode = 'P0001'; end if;
      if n = a then continue; end if;
      begin
        if tabela = 'produtos' then
          insert into pneus.est_produtos (id, codigo, nome, unidade, minimo, categoria, endereco, ca, troca, centro, ativo, criado_por) values (k, n->>'codigo', nome, n->>'unidade', (n->>'minimo')::numeric, n->>'categoria', n->>'endereco', n->>'ca', (n->>'troca')::int, n->>'centro', (n->>'ativo')::boolean, quem)
          on conflict (id) do update set codigo = excluded.codigo, nome = excluded.nome, unidade = excluded.unidade, minimo = excluded.minimo, categoria = excluded.categoria, endereco = excluded.endereco, ca = excluded.ca, troca = excluded.troca, centro = excluded.centro, ativo = excluded.ativo, alterado = clock_timestamp();
        elsif tabela = 'colaboradores' then
          insert into pneus.est_colaboradores (id, nome, matricula, funcao, setor, admissao, treino, instrutor, riscos, tam_calcado, tam_luva, tam_roupa, obs, ativo)
          values (k, nome, n->>'matricula', n->>'funcao', n->>'setor', (n->>'admissao')::date, (n->>'treino')::date, n->>'instrutor', n->>'riscos', n->>'tam_calcado', n->>'tam_luva', n->>'tam_roupa', n->>'obs', (n->>'ativo')::boolean)
          on conflict (id) do update set nome = excluded.nome, matricula = excluded.matricula, funcao = excluded.funcao, setor = excluded.setor, admissao = excluded.admissao, treino = excluded.treino, instrutor = excluded.instrutor, riscos = excluded.riscos,
            tam_calcado = excluded.tam_calcado, tam_luva = excluded.tam_luva, tam_roupa = excluded.tam_roupa, obs = excluded.obs, ativo = excluded.ativo, alterado = clock_timestamp();
        elsif tabela = 'centros' then
          insert into pneus.est_centros (id, nome, descricao, tipo, ativo) values (k, nome, n->>'descricao', n->>'tipo', (n->>'ativo')::boolean)
          on conflict (id) do update set nome = excluded.nome, descricao = excluded.descricao, tipo = excluded.tipo, ativo = excluded.ativo, alterado = clock_timestamp();
        elsif tabela = 'fornecedores' then
          insert into pneus.est_fornecedores (id, empresa, codigo, email, endereco, fone, ativo) values (k, nome, n->>'codigo', n->>'email', n->>'endereco', n->>'fone', (n->>'ativo')::boolean)
          on conflict (id) do update set empresa = excluded.empresa, codigo = excluded.codigo, email = excluded.email, endereco = excluded.endereco, fone = excluded.fone, ativo = excluded.ativo, alterado = clock_timestamp();
        elsif tabela = 'clientes' then
          insert into pneus.est_clientes (id, setor, codigo, responsavel, endereco, fone, ativo) values (k, nome, n->>'codigo', n->>'responsavel', n->>'endereco', n->>'fone', (n->>'ativo')::boolean)
          on conflict (id) do update set setor = excluded.setor, codigo = excluded.codigo, responsavel = excluded.responsavel, endereco = excluded.endereco, fone = excluded.fone, ativo = excluded.ativo, alterado = clock_timestamp();
        else
          insert into pneus.est_locais (id, local, responsavel, ativo) values (k, nome, n->>'responsavel', (n->>'ativo')::boolean)
          on conflict (id) do update set local = excluded.local, responsavel = excluded.responsavel, ativo = excluded.ativo, alterado = clock_timestamp();
        end if;
      exception when unique_violation then get stacked diagnostics m = constraint_name;
        raise exception '%', case m when 'est_produtos_codigo' then 'codigo_repetido' when 'est_colaboradores_matricula' then 'matricula_repetida' else 'nome_repetido' end using errcode = 'P0001', detail = jsonb_build_object('nome', case m when 'est_produtos_codigo' then n->>'codigo' when 'est_colaboradores_matricula' then n->>'matricula' else nome end)::text; end;
      x := n - 'criado_em' - 'criado_por' - 'alterado' - 'saldo' - 'medio';
      insert into pneus.est_auditoria (tabela, item, nome, acao, antes, depois, por, papel) values (tabela, k, nome, case when a is null then 'cadastrado' when a->'ativo' <> n->'ativo' then case when n->'ativo' = 'true'::jsonb then 'reativado' else 'inativado' end else 'alterado' end, a - 'criado_em' - 'criado_por' - 'alterado' - 'saldo' - 'medio', x, quem, p);
    end loop;
  exception when sqlstate 'P0001' then get stacked diagnostics m = message_text, det = pg_exception_detail; return jsonb_build_object('erro', m) || coalesce(nullif(det, '')::jsonb, '{}'::jsonb);
  end;
  perform pneus.est_avisa(); return pneus.est_volta(ini);
end $$;

-- usado enquanto a pessoa digita; a garantia final são os índices únicos
create or replace function public.checar_estoque(chave text, campo text, valor text, id text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); de text;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  select x.codigo || ', ' || x.nome || case when x.ativo then '' else ' (inativo)' end into de from pneus.est_produtos x where x.id <> coalesce(id, '') and case campo when 'codigo' then lower(x.codigo) = lower(trim(valor)) else pneus.est_chave(x.nome) = pneus.est_chave(valor) end limit 1;
  return jsonb_build_object('livre', de is null, 'de', de, 'proximo', pneus.est_codigo());
end $$;

-- Importação da planilha, tudo ou nada. Linha que já entrou é reconhecida e pulada, então dá para importar a mesma planilha de novo depois de preenchida.
-- Cadastro que já existe só recebe o que está em branco.
create or replace function public.importar_estoque(chave text, dados jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  p text := pneus.papel_de(chave); quem text := pneus.est_quem(usuario); ini timestamptz := clock_timestamp(); i jsonb; j jsonb; k int := 0; r pneus.est_movimentos; m text; det text; lt text := 'imp-' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS');
  loc0 text; pend jsonb := '[]'; resto jsonb; cont jsonb := jsonb_build_object('produtos', 0, 'fornecedores', 0, 'clientes', 0, 'locais', 0, 'entradas', 0, 'saidas', 0, 'repetidas', 0); ja jsonb := '{}'; ocor jsonb := '{}'; o int; s numeric; ok boolean; eid text;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if quem is null then return jsonb_build_object('erro', 'usuario'); end if;
  if jsonb_typeof(dados) is distinct from 'object' or length(dados::text) > 20000000 then return jsonb_build_object('erro', 'dados'); end if;
  perform pg_advisory_xact_lock(740020); perform pg_advisory_xact_lock(740022); perform pg_advisory_xact_lock(740021);
  begin
    for i in select x from jsonb_array_elements(coalesce(dados->'locais', '[]')) x where pneus.est_chave(x->>'local') is not null loop
      update pneus.est_locais x set responsavel = pneus.est_txt(i->>'responsavel'), alterado = clock_timestamp() where pneus.est_chave(x.local) = pneus.est_chave(i->>'local') and x.responsavel is null and pneus.est_txt(i->>'responsavel') is not null;
      insert into pneus.est_locais (id, local, responsavel) values ('l' || md5(pneus.est_chave(i->>'local')), pneus.est_txt(i->>'local'), pneus.est_txt(i->>'responsavel')) on conflict do nothing returning id into eid;
      if found then cont := jsonb_set(cont, '{locais}', to_jsonb((cont->>'locais')::int + 1)); insert into pneus.est_auditoria (tabela, item, nome, acao, depois, por, papel) values ('locais', eid, i->>'local', 'importado da planilha', i, quem, p); end if;
    end loop;
    for i in select x from jsonb_array_elements(coalesce(dados->'fornecedores', '[]')) x where pneus.est_chave(x->>'empresa') is not null loop
      insert into pneus.est_fornecedores (id, empresa, codigo, email, endereco, fone) values ('f' || md5(pneus.est_chave(i->>'empresa')), pneus.est_txt(i->>'empresa'), pneus.est_txt(i->>'codigo'), pneus.est_txt(i->>'email'), pneus.est_txt(i->>'endereco'), pneus.est_txt(i->>'fone')) on conflict do nothing returning id into eid;
      if found then cont := jsonb_set(cont, '{fornecedores}', to_jsonb((cont->>'fornecedores')::int + 1)); insert into pneus.est_auditoria (tabela, item, nome, acao, depois, por, papel) values ('fornecedores', eid, i->>'empresa', 'importado da planilha', i, quem, p);
      else update pneus.est_fornecedores x set codigo = coalesce(x.codigo, pneus.est_txt(i->>'codigo')), email = coalesce(x.email, pneus.est_txt(i->>'email')), endereco = coalesce(x.endereco, pneus.est_txt(i->>'endereco')), fone = coalesce(x.fone, pneus.est_txt(i->>'fone')), alterado = clock_timestamp() where pneus.est_chave(x.empresa) = pneus.est_chave(i->>'empresa')
        and ((x.codigo is null and pneus.est_txt(i->>'codigo') is not null) or (x.email is null and pneus.est_txt(i->>'email') is not null) or (x.endereco is null and pneus.est_txt(i->>'endereco') is not null) or (x.fone is null and pneus.est_txt(i->>'fone') is not null)); end if;
    end loop;
    for i in select x from jsonb_array_elements(coalesce(dados->'clientes', '[]')) x where pneus.est_chave(x->>'setor') is not null loop
      insert into pneus.est_clientes (id, setor, codigo, responsavel, endereco, fone) values ('s' || md5(pneus.est_chave(i->>'setor')), pneus.est_txt(i->>'setor'), pneus.est_txt(i->>'codigo'), pneus.est_txt(i->>'responsavel'), pneus.est_txt(i->>'endereco'), pneus.est_txt(i->>'fone')) on conflict do nothing returning id into eid;
      if found then cont := jsonb_set(cont, '{clientes}', to_jsonb((cont->>'clientes')::int + 1)); insert into pneus.est_auditoria (tabela, item, nome, acao, depois, por, papel) values ('clientes', eid, i->>'setor', 'importado da planilha', i, quem, p); end if;
    end loop;
    for i in select x from jsonb_array_elements(coalesce(dados->'produtos', '[]')) x where pneus.est_chave(x->>'nome') is not null loop
      select to_jsonb(x) into j from pneus.est_produtos x where pneus.est_chave(x.nome) = pneus.est_chave(i->>'nome');
      if j is null then
        if pneus.est_txt(i->>'unidade') is null then raise exception 'unidade' using errcode = 'P0001', detail = jsonb_build_object('nome', i->>'nome')::text; end if;
        eid := 'p' || md5(pneus.est_chave(i->>'nome'));
        begin insert into pneus.est_produtos (id, codigo, nome, unidade, minimo, categoria, endereco, centro, criado_por) values (eid, upper(coalesce(pneus.est_txt(i->>'codigo', 30), pneus.est_codigo())), regexp_replace(pneus.est_txt(i->>'nome'), '\s+', ' ', 'g'), upper(pneus.est_txt(i->>'unidade', 10)), pneus.est_num(i->>'minimo'), pneus.est_txt(i->>'categoria', 60), pneus.est_txt(i->>'endereco', 60), pneus.est_centro_de(i->>'categoria'), quem);
        exception when unique_violation then raise exception 'codigo_repetido' using errcode = 'P0001', detail = jsonb_build_object('nome', i->>'codigo')::text; end;
        cont := jsonb_set(cont, '{produtos}', to_jsonb((cont->>'produtos')::int + 1)); insert into pneus.est_auditoria (tabela, item, nome, acao, depois, por, papel) select 'produtos', x.id, x.nome, 'importado da planilha', jsonb_strip_nulls(jsonb_build_object('codigo', x.codigo, 'nome', x.nome, 'unidade', x.unidade, 'minimo', x.minimo, 'categoria', x.categoria, 'endereco', x.endereco)), quem, p from pneus.est_produtos x where x.id = eid;
      elsif (j->>'minimo' is null and pneus.est_num(i->>'minimo') is not null) or (j->>'categoria' is null and pneus.est_txt(i->>'categoria') is not null) or (j->>'endereco' is null and pneus.est_txt(i->>'endereco') is not null) then
        update pneus.est_produtos x set minimo = coalesce(x.minimo, pneus.est_num(i->>'minimo')), categoria = coalesce(x.categoria, pneus.est_txt(i->>'categoria', 60)), endereco = coalesce(x.endereco, pneus.est_txt(i->>'endereco', 60)), alterado = clock_timestamp() where x.id = j->>'id';
        insert into pneus.est_auditoria (tabela, item, nome, acao, antes, depois, por, papel) select 'produtos', x.id, x.nome, 'completado pela planilha', jsonb_build_object('minimo', j->'minimo', 'categoria', j->'categoria', 'endereco', j->'endereco'), jsonb_build_object('minimo', x.minimo, 'categoria', x.categoria, 'endereco', x.endereco), quem, p from pneus.est_produtos x where x.id = j->>'id';
      end if;
    end loop;
    loc0 := (select x.id from pneus.est_locais x where x.ativo order by x.criado_em limit 1);
    select coalesce(jsonb_object_agg(x.base, x.c), '{}') into ja from (select y.base, count(*) c from pneus.est_movimentos y where y.base is not null group by y.base) x;
    -- em ordem de data, entradas antes das saídas; saída lançada antes da entrada correspondente espera por ela
    for i in select x from (select e || '{"t":"entrada"}' x, 0 t, o from jsonb_array_elements(coalesce(dados->'entradas', '[]')) with ordinality z(e, o) union all select e || '{"t":"saida"}', 1, o from jsonb_array_elements(coalesce(dados->'saidas', '[]')) with ordinality z(e, o)) q order by x->>'data', t, o loop
      r := null; k := k + 1; r.tipo := i->>'t'; r.id := lt || '-' || k; r.lote := lt; r.origem := 'planilha'; r.por := quem; r.papel := p; r.data := pneus.est_data(i->>'data'); r.quantidade := round(pneus.est_num(i->>'quantidade'), 4); r.descricao := pneus.est_txt(i->>'descricao', 500);
      r.produto := (select x.id from pneus.est_produtos x where pneus.est_chave(x.nome) = pneus.est_chave(i->>'produto')); r.local := coalesce((select x.id from pneus.est_locais x where pneus.est_chave(x.local) = pneus.est_chave(i->>'local')), case when pneus.est_chave(i->>'local') is null then loc0 end);
      if r.data is null or coalesce(r.quantidade, 0) <= 0 or r.produto is null or r.local is null then raise exception 'linha' using errcode = 'P0001', detail = jsonb_build_object('nome', i->>'produto', 'linha', i->'linha', 'aba', r.tipo)::text; end if;
      if r.tipo = 'entrada' then
        r.sinal := 1; r.custo := round(pneus.est_num(i->>'custo'), 6); r.nota := coalesce(pneus.est_txt(i->>'nota', 60), 'S/N'); r.lote_fab := pneus.est_txt(i->>'lote_fab', 60); r.validade := pneus.est_data(i->>'validade'); r.fornecedor := (select x.id from pneus.est_fornecedores x where pneus.est_chave(x.empresa) = pneus.est_chave(i->>'fornecedor'));
        if r.custo is null or r.fornecedor is null then raise exception 'linha' using errcode = 'P0001', detail = jsonb_build_object('nome', i->>'produto', 'linha', i->'linha', 'aba', r.tipo)::text; end if;
      else
        r.sinal := -1; r.seq := pneus.est_num(i->>'seq'); r.equipamento := pneus.est_txt(i->>'equipamento', 120); r.os := pneus.est_txt(i->>'os', 60); r.responsavel := coalesce(pneus.est_txt(i->>'responsavel', 120), 'Não informado na planilha'); r.cliente := (select x.id from pneus.est_clientes x where pneus.est_chave(x.setor) = pneus.est_chave(i->>'cliente'));
        r.veiculo := (select x.id from pneus.docs x where x.colecao = 'veiculos' and x.dados is not null and pneus.est_chave(i->>'equipamento') in (pneus.est_chave(x.dados->>'frota'), pneus.est_chave(x.dados->>'placa')) limit 1);
        if r.cliente is null then raise exception 'linha' using errcode = 'P0001', detail = jsonb_build_object('nome', i->>'produto', 'linha', i->'linha', 'aba', r.tipo)::text; end if;
      end if;
      m := pneus.est_base(r); o := coalesce((ocor->>m)::int, 0) + 1; ocor := ocor || jsonb_build_object(m, o);
      if o <= coalesce((ja->>m)::int, 0) then cont := jsonb_set(cont, '{repetidas}', to_jsonb((cont->>'repetidas')::int + 1)); continue; end if;
      s := coalesce((select x.quantidade from pneus.est_saldos x where x.produto = r.produto and x.local = r.local), 0);
      if r.tipo = 'saida' and s < r.quantidade then pend := pend || jsonb_build_array(to_jsonb(r)); continue; end if;
      perform pneus.est_lanca(r); cont := jsonb_set(cont, array[case r.tipo when 'entrada' then 'entradas' else 'saidas' end], to_jsonb((cont->>(case r.tipo when 'entrada' then 'entradas' else 'saidas' end))::int + 1));
      if r.tipo = 'entrada' and pend <> '[]' then
        resto := '[]';
        for j in select x from jsonb_array_elements(pend) x loop
          ok := j->>'produto' = r.produto and j->>'local' = r.local and (select x.quantidade from pneus.est_saldos x where x.produto = r.produto and x.local = r.local) >= (j->>'quantidade')::numeric;
          if ok then perform pneus.est_lanca(jsonb_populate_record(null::pneus.est_movimentos, j)); cont := jsonb_set(cont, '{saidas}', to_jsonb((cont->>'saidas')::int + 1)); else resto := resto || jsonb_build_array(j); end if;
        end loop; pend := resto;
      end if;
    end loop;
    if pend <> '[]' then raise exception 'saldo' using errcode = 'P0001', detail = (select jsonb_build_object('nome', x.nome, 'unidade', x.unidade, 'saldo', trim_scale(x.saldo), 'pedido', pend->0->'quantidade', 'quantas', jsonb_array_length(pend)) from pneus.est_produtos x where x.id = pend->0->>'produto')::text; end if;
  exception when sqlstate 'P0001' then get stacked diagnostics m = message_text, det = pg_exception_detail; return jsonb_build_object('erro', m) || coalesce(nullif(det, '')::jsonb, '{}'::jsonb); -- nada da planilha fica gravado
  end;
  perform pneus.est_avisa(); return pneus.est_volta(ini, jsonb_build_object('conta', cont));
end $$;

create or replace function public.auditoria_estoque(chave text, antes_de bigint default null, item text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  return jsonb_build_object('itens', coalesce((select jsonb_agg(to_jsonb(x) order by x.n desc) from (select * from pneus.est_auditoria a where (antes_de is null or a.n < antes_de) and (item is null or a.item = item or a.depois->>'produto' = item) order by a.n desc limit 200) x), '[]'::jsonb));
end $$;

revoke all on all functions in schema pneus from public;
revoke all on all tables in schema pneus from public;
do $$ declare f text; begin
  foreach f in array array['ler_estoque(text, timestamptz)', 'movimentar_estoque(text, text, text, jsonb, jsonb, text)', 'estornar_estoque(text, text, text, text)', 'gravar_estoque(text, text, jsonb, text)', 'checar_estoque(text, text, text, text)', 'importar_estoque(text, jsonb, text)', 'auditoria_estoque(text, bigint, text)', 'encerrar_epi(text, text, text, text)', 'centro_categorias(text, jsonb, boolean, text)'] loop
    execute 'revoke all on function public.' || f || ' from public';
    if exists (select from pg_roles where rolname = 'anon') then execute 'grant execute on function public.' || f || ' to anon, authenticated'; end if;
  end loop;
  if exists (select from pg_roles where rolname = 'anon') then revoke all on all functions in schema pneus from anon, authenticated; end if;
end $$;

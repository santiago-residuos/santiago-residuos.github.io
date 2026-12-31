-- Módulo de equipamentos de medição. Executar depois de banco.sql. Pode ser executado mais de uma vez.
-- Registros de calibração, conferência e ocorrência não são alterados: um erro é anulado, com motivo, e continua guardado.

create table if not exists pneus.equipamentos (
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  tipo text not null check (tipo in ('manometro', 'torquimetro', 'compressor', 'cronotacografo')),
  codigo text not null,                                   -- identificação gravada ou etiquetada no equipamento
  colecao text not null default 'veiculos' check (colecao = 'veiculos'),
  veiculo text,                                           -- só no cronotacógrafo
  situacao text not null default 'ativo' check (situacao in ('ativo', 'fora', 'baixado')),
  dados jsonb not null default '{}',                      -- fabricante, série, faixa, prazos
  criado_em timestamptz not null default clock_timestamp(), criado_por text not null,
  alterado timestamptz not null default clock_timestamp(),
  check ((tipo = 'cronotacografo') = (veiculo is not null)),
  foreign key (colecao, veiculo) references pneus.docs (colecao, id)
);
create index if not exists equipamentos_alterado on pneus.equipamentos (alterado);
create index if not exists equipamentos_fk_veiculo on pneus.equipamentos (colecao, veiculo);
create unique index if not exists equipamentos_codigo on pneus.equipamentos (lower(codigo)) where situacao <> 'baixado';
create unique index if not exists equipamentos_veiculo on pneus.equipamentos (veiculo) where situacao <> 'baixado';

create table if not exists pneus.equip_eventos (
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  equipamento text not null references pneus.equipamentos (id),
  evento text not null, data date not null, dados jsonb not null default '{}',
  criado_em timestamptz not null default clock_timestamp(), criado_por text not null, papel text not null,
  anulado_em timestamptz, anulado_por text, anulado_motivo text,
  alterado timestamptz not null default clock_timestamp()
);
create index if not exists equip_eventos_equipamento on pneus.equip_eventos (equipamento, data);
create index if not exists equip_eventos_alterado on pneus.equip_eventos (alterado);

create table if not exists pneus.equip_anexos (           -- certificado em PDF ou foto
  n bigint generated always as identity primary key,
  evento text not null references pneus.equip_eventos (id),
  nome text not null, tipo text not null check (tipo in ('image/jpeg', 'application/pdf')), arquivo bytea not null,
  enviado_em timestamptz not null default clock_timestamp(), enviado_por text not null, papel text not null
);
create index if not exists equip_anexos_evento on pneus.equip_anexos (evento);
alter table pneus.equip_anexos alter column arquivo set storage external;

create table if not exists pneus.equip_auditoria (        -- mudanças no cadastro
  n bigint generated always as identity primary key,
  equipamento text not null references pneus.equipamentos (id), acao text not null,
  antes jsonb, depois jsonb, por text not null, papel text not null, quando timestamptz not null default clock_timestamp()
);
create index if not exists equip_auditoria_equipamento on pneus.equip_auditoria (equipamento);

alter table pneus.equipamentos enable row level security;
alter table pneus.equip_eventos enable row level security;
alter table pneus.equip_anexos enable row level security;
alter table pneus.equip_auditoria enable row level security;

create or replace function pneus.eq_evento_json(e pneus.equip_eventos, p text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select to_jsonb(e) || jsonb_build_object('dados', case when p = 'gestor' then e.dados else e.dados - 'custo' end,
    'anexos', coalesce((select jsonb_agg(jsonb_build_object('n', a.n, 'nome', a.nome, 'tipo', a.tipo) order by a.n) from pneus.equip_anexos a where a.evento = e.id), '[]'::jsonb))
$$;

-- fica só com as chaves previstas, com texto aparado e número de verdade; devolve nulo se algo não serve
create or replace function pneus.eq_limpa(d jsonb, textos text[], numeros text[]) returns jsonb
language plpgsql immutable security definer set search_path = '' as $$
declare r jsonb := '{}'; c text; t text;
begin
  foreach c in array textos loop
    t := nullif(left(trim(d->>c), 1000), ''); if t is not null then r := r || jsonb_build_object(c, t); end if;
  end loop;
  foreach c in array numeros loop
    t := nullif(trim(d->>c), ''); if t is null then continue; end if;
    if t !~ '^-?\d{1,9}(\.\d{1,6})?$' then return null; end if;
    r := r || jsonb_build_object(c, t::numeric);
  end loop;
  return r;
end $$;

create or replace function public.ler_equipamentos(chave text, desde timestamptz default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object('agora', now(),
    'itens', coalesce((select jsonb_agg(to_jsonb(q) - 'colecao') from pneus.equipamentos q where desde is null or q.alterado > desde - interval '15 seconds'), '[]'::jsonb),
    'eventos', coalesce((select jsonb_agg(pneus.eq_evento_json(e, p)) from pneus.equip_eventos e where desde is null or e.alterado > desde - interval '15 seconds'), '[]'::jsonb));
end $$;

-- Cadastro: só o gestor.
create or replace function public.gravar_equipamento(chave text, id text, dados jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); q pneus.equipamentos; a pneus.equipamentos; n jsonb; pz jsonb; cod text; sit text; restr text;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if jsonb_typeof(dados) is distinct from 'object' or length(dados::text) > 20000 then return jsonb_build_object('erro', 'dados'); end if;
  select * into a from pneus.equipamentos x where x.id = id for update;
  cod := left(trim(coalesce(dados->>'codigo', '')), 40); sit := coalesce(dados->>'situacao', 'ativo');
  if cod = '' or sit not in ('ativo', 'fora', 'baixado') then return jsonb_build_object('erro', 'dados'); end if;
  if a.id is not null and a.tipo is distinct from dados->>'tipo' then return jsonb_build_object('erro', 'dados'); end if;
  if coalesce(dados->>'tipo', '') not in ('manometro', 'torquimetro', 'compressor', 'cronotacografo') then return jsonb_build_object('erro', 'dados'); end if;
  if dados->>'tipo' = 'cronotacografo' and not exists (select from pneus.docs d where d.colecao = 'veiculos' and d.id = dados->>'veiculo' and (d.dados is not null or d.id = a.veiculo)) then return jsonb_build_object('erro', 'veiculo'); end if;
  n := pneus.eq_limpa(dados, array['fabricante', 'modelo', 'serie', 'unidade', 'local', 'responsavel', 'un', 'registro', 'observacoes', 'motivo'], array['faixa_min', 'faixa_max', 'resolucao', 'tolerancia', 'ciclos_max', 'pmta', 'volume']);
  pz := pneus.eq_limpa(case when jsonb_typeof(dados->'prazos') = 'object' then dados->'prazos' else '{}'::jsonb end, '{}', array['calibracao', 'verificacao', 'exame_externo', 'exame_interno', 'valvula', 'manometro', 'preventiva', 'conferencia']);
  if n is null or pz is null or exists (select from jsonb_each_text(pz) z where z.value::numeric < 0 or z.value::numeric > 365) or (n->>'ciclos_max')::numeric < 1 or (n->>'tolerancia')::numeric <= 0 or (n->>'pmta')::numeric <= 0 or (n->>'volume')::numeric <= 0 then return jsonb_build_object('erro', 'dados'); end if;
  if (pz->>'verificacao')::numeric > 24 or (pz->>'verificacao')::numeric = 0 then return jsonb_build_object('erro', 'validade'); end if;
  if sit <> 'ativo' and length(coalesce(n->>'motivo', '')) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  if sit = 'ativo' then n := n - 'motivo'; end if;
  n := n || jsonb_build_object('prazos', pz);
  begin
    insert into pneus.equipamentos as t (id, tipo, codigo, veiculo, situacao, dados, criado_por)
    values (id, dados->>'tipo', cod, case when dados->>'tipo' = 'cronotacografo' then dados->>'veiculo' end, sit, n, quem)
    on conflict on constraint equipamentos_pkey do update set codigo = excluded.codigo, veiculo = excluded.veiculo, situacao = excluded.situacao, dados = excluded.dados, alterado = clock_timestamp() returning * into q;
  exception when unique_violation then
    get stacked diagnostics restr = constraint_name;
    return jsonb_build_object('erro', case when restr = 'equipamentos_veiculo' then 'repetido' else 'codigo' end);
  end;
  insert into pneus.equip_auditoria (equipamento, acao, antes, depois, por, papel)
  select q.id, case when a.id is null then 'cadastrado' when a.situacao <> q.situacao then 'situação alterada' else 'cadastro alterado' end, jsonb_object_agg(k.key, o.value), jsonb_object_agg(k.key, k.value), quem, p
  from (select key from jsonb_object_keys(coalesce(a.dados, '{}') || q.dados) key union select unnest(array['codigo', 'veiculo', 'situacao'])) c(key)
  cross join lateral (select c.key, coalesce((q.dados || jsonb_build_object('codigo', q.codigo, 'veiculo', q.veiculo, 'situacao', q.situacao))->c.key, 'null') as value) k
  cross join lateral (select case when a.id is null then 'null'::jsonb else coalesce((a.dados || jsonb_build_object('codigo', a.codigo, 'veiculo', a.veiculo, 'situacao', a.situacao))->c.key, 'null') end as value) o
  where k.value is distinct from o.value having count(*) > 0;
  return jsonb_build_object('item', to_jsonb(q) - 'colecao');
end $$;

-- Registro de um acontecimento. O inspetor lança conferência, ocorrência e uso; o resto é do gestor.
-- Repetir o mesmo id devolve o que já foi gravado, para uma nova tentativa depois de queda de sinal não duplicar.
create or replace function public.registrar_equipamento(chave text, id text, equipamento text, evento text, data date, dados jsonb, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); q pneus.equipamentos; e pneus.equip_eventos; n jsonb; it jsonb; formal boolean; val date; res text;
  dia date := (clock_timestamp() at time zone 'America/Sao_Paulo')::date;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if jsonb_typeof(dados) is distinct from 'object' or length(dados::text) > 20000 or evento is null then return jsonb_build_object('erro', 'dados'); end if;
  select * into q from pneus.equipamentos x where x.id = equipamento for update;
  if not found then return jsonb_build_object('erro', 'dados'); end if;
  select * into e from pneus.equip_eventos x where x.id = id;
  if found then return case when e.equipamento = q.id then jsonb_build_object('item', pneus.eq_evento_json(e, p)) else jsonb_build_object('erro', 'dados') end; end if;
  if q.situacao = 'baixado' then return jsonb_build_object('erro', 'baixado'); end if;
  formal := evento = any (case q.tipo when 'compressor' then array['exame_externo', 'exame_interno', 'valvula', 'manometro', 'preventiva'] when 'cronotacografo' then array['verificacao'] else array['calibracao'] end);
  if not formal and evento not in ('conferencia', 'ocorrencia', 'manutencao', 'liberacao') and not (evento = 'uso' and q.tipo = 'torquimetro') then return jsonb_build_object('erro', 'dados'); end if;
  if p <> 'gestor' and evento not in ('conferencia', 'ocorrencia', 'uso') then return jsonb_build_object('erro', 'permissao'); end if;
  if data is null or data > dia or data < '2000-01-01' or (p <> 'gestor' and data < dia - 7) then return jsonb_build_object('erro', 'data'); end if;
  n := pneus.eq_limpa(dados, array['empresa', 'documento', 'resultado', 'rbc', 'tecnico', 'lacre', 'motivo', 'obs', 'validade'], array['erro', 'incerteza', 'limite', 'custo', 'qtd']);
  if n is null or (n->>'custo')::numeric < 0 or (n->>'incerteza')::numeric < 0 or (n->>'limite')::numeric <= 0 then return jsonb_build_object('erro', 'dados'); end if;

  if formal then
    res := coalesce(n->>'resultado', '');
    if res not in ('aprovado', 'restricao', 'reprovado') then return jsonb_build_object('erro', 'resultado'); end if;
    if length(coalesce(n->>'empresa', '')) < 3 or (evento <> 'preventiva' and n->>'documento' is null) or (evento like 'exame%' and length(coalesce(n->>'tecnico', '')) < 3) then return jsonb_build_object('erro', 'falta'); end if;
    if res <> 'aprovado' and length(coalesce(n->>'obs', '')) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
    if res = 'aprovado' and abs((n->>'erro')::numeric) + coalesce((n->>'incerteza')::numeric, 0) > (n->>'limite')::numeric then return jsonb_build_object('erro', 'criterio'); end if;
    if res = 'reprovado' then n := n - 'validade';
    else
      begin val := (n->>'validade')::date; exception when others then return jsonb_build_object('erro', 'validade'); end;
      if val is null or val <= data or val > data + interval '30 years' or (evento = 'verificacao' and val > data + interval '2 years') then return jsonb_build_object('erro', 'validade'); end if;
    end if;
  else n := n - 'validade' - 'resultado'; end if;

  if evento = 'conferencia' then
    it := dados->'itens';
    if jsonb_typeof(it) is distinct from 'object' or it = '{}'::jsonb or (select count(*) from jsonb_object_keys(it)) > 20 or exists (select from jsonb_each_text(it) i where i.key !~ '^[a-z_]{1,30}$' or i.value is null or i.value not in ('ok', 'problema', 'na')) then return jsonb_build_object('erro', 'itens'); end if;
    if exists (select from jsonb_each_text(it) i where i.value = 'problema') and length(coalesce(n->>'obs', '')) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
    n := n || jsonb_build_object('itens', it);
  elsif evento = 'ocorrencia' then
    if coalesce(n->>'motivo', '') not in ('queda', 'sobrecarga', 'lacre', 'reparo', 'leitura', 'dano', 'outro') or length(coalesce(n->>'obs', '')) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
    -- estas situações derrubam a calibração ou o certificado até uma nova aprovação
    if (q.tipo in ('manometro', 'torquimetro') and n->>'motivo' in ('queda', 'sobrecarga', 'reparo')) or (q.tipo = 'cronotacografo' and n->>'motivo' in ('lacre', 'reparo')) then n := n || '{"invalida": true}'; end if;
  elsif evento in ('liberacao', 'manutencao') then
    if length(coalesce(n->>'obs', '')) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  elsif evento = 'uso' then
    if (n->>'qtd')::numeric is null or (n->>'qtd')::numeric not between 1 and 100000 or (n->>'qtd')::numeric % 1 <> 0 then return jsonb_build_object('erro', 'dados'); end if;
  end if;
  if evento in ('conferencia', 'ocorrencia') and dados->'parar' = 'true'::jsonb then n := n || '{"parar": true}'; end if;

  insert into pneus.equip_eventos (id, equipamento, evento, data, dados, criado_por, papel) values (id, q.id, evento, data, n, quem, p) returning * into e;
  return jsonb_build_object('item', pneus.eq_evento_json(e, p));
end $$;

create or replace function public.anular_equipamento(chave text, id text, motivo text, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); e pneus.equip_eventos;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if length(trim(coalesce(motivo, ''))) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
  update pneus.equip_eventos x set anulado_em = clock_timestamp(), anulado_por = quem, anulado_motivo = left(trim(motivo), 500), alterado = clock_timestamp() where x.id = id and x.anulado_em is null;
  select * into e from pneus.equip_eventos x where x.id = id;
  if not found then return jsonb_build_object('erro', 'dados'); end if;
  return jsonb_build_object('item', pneus.eq_evento_json(e, p));
end $$;

-- Anexo: PDF ou foto, até 3 MB e 5 por registro. O inspetor só anexa em conferência e ocorrência.
create or replace function public.anexar_equipamento(chave text, evento text, nome text, arquivo text, usuario text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); e pneus.equip_eventos; b bytea; t text := substring(arquivo from '^data:(image/jpeg|application/pdf);base64,');
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if t is null or length(arquivo) > 4300000 then return jsonb_build_object('erro', 'arquivo'); end if;
  begin b := decode(substr(arquivo, position(',' in arquivo) + 1), 'base64'); exception when others then return jsonb_build_object('erro', 'arquivo'); end;
  if (t = 'image/jpeg' and substr(b, 1, 3) <> '\xffd8ff'::bytea) or (t = 'application/pdf' and substr(b, 1, 5) <> '\x255044462d'::bytea) then return jsonb_build_object('erro', 'arquivo'); end if;
  select * into e from pneus.equip_eventos x where x.id = evento for update;
  if not found or e.anulado_em is not null then return jsonb_build_object('erro', 'dados'); end if;
  if p <> 'gestor' and e.evento not in ('conferencia', 'ocorrencia') then return jsonb_build_object('erro', 'permissao'); end if;
  if (select count(*) from pneus.equip_anexos x where x.evento = e.id) >= 5 then return jsonb_build_object('erro', 'limite'); end if;
  insert into pneus.equip_anexos (evento, nome, tipo, arquivo, enviado_por, papel) values (e.id, coalesce(nullif(left(trim(nome), 120), ''), 'anexo'), t, b, quem, p);
  update pneus.equip_eventos x set alterado = clock_timestamp() where x.id = e.id returning * into e;
  return jsonb_build_object('item', pneus.eq_evento_json(e, p));
end $$;

create or replace function public.ver_anexo_equipamento(chave text, n bigint) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  return coalesce((select jsonb_build_object('nome', a.nome, 'tipo', a.tipo, 'arquivo', translate(encode(a.arquivo, 'base64'), E'\n', ''), 'caminho', a.caminho) from pneus.equip_anexos a where a.n = n), jsonb_build_object('erro', 'dados'));
end $$;

create or replace function public.auditoria_equipamento(chave text, id text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if p <> 'gestor' then return jsonb_build_object('erro', 'permissao'); end if;
  return jsonb_build_object('itens', coalesce((select jsonb_agg(to_jsonb(x) - 'n' - 'equipamento' order by x.n desc) from pneus.equip_auditoria x where x.equipamento = id), '[]'::jsonb));
end $$;

revoke all on all functions in schema pneus from public;
revoke all on function public.ler_equipamentos(text, timestamptz), public.gravar_equipamento(text, text, jsonb, text), public.registrar_equipamento(text, text, text, text, date, jsonb, text), public.anular_equipamento(text, text, text, text), public.anexar_equipamento(text, text, text, text, text), public.ver_anexo_equipamento(text, bigint), public.auditoria_equipamento(text, text) from public;
do $$ begin
  if exists (select from pg_roles where rolname = 'anon') then
    revoke all on all functions in schema pneus from anon, authenticated;
    grant execute on function public.ler_equipamentos(text, timestamptz), public.gravar_equipamento(text, text, jsonb, text), public.registrar_equipamento(text, text, text, text, date, jsonb, text), public.anular_equipamento(text, text, text, text), public.anexar_equipamento(text, text, text, text, text), public.ver_anexo_equipamento(text, bigint), public.auditoria_equipamento(text, text) to anon, authenticated;
  end if;
end $$;

-- Acidentes de trânsito sem vítima: ocorrência, dados do terceiro, documentos e fotos dos danos.
-- Executar depois de banco-vencimentos.sql, e sempre rodar banco-acessos.sql em seguida. Pode ser executado mais de uma vez.
-- Telefone e nome do terceiro, CNH, CRLV e boletim só aparecem para quem edita, para a gestão e para quem registrou; cada abertura fica no histórico.

create table if not exists pneus.acidentes (
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,80}$'),
  situacao text not null default 'aberto' check (situacao in ('aberto', 'encerrado', 'excluido')),
  data date not null, hora time not null, veiculo text not null, frota text, placa text, -- frota e placa como estavam no dia
  motorista text not null, local text not null, descricao text not null, bo text,         -- bo: número do boletim
  terceiro boolean not null default true, t_nome text, t_telefone text, t_placa text, t_modelo text, -- terceiro: falso quando não houve outro veículo
  conclusao text, encerrado_em timestamptz, encerrado_por text, motivo_exclusao text,
  criado_em timestamptz not null default clock_timestamp(), criado_por text not null, alterado timestamptz not null default clock_timestamp()
);
create index if not exists acidentes_alterado on pneus.acidentes (alterado);
create table if not exists pneus.acid_anexos (
  n bigint generated always as identity primary key, acidente text not null references pneus.acidentes (id),
  tipo text not null check (tipo in ('bo', 'cnh', 't_cnh', 't_crlv', 'foto_t', 'foto_n')), -- t_: do terceiro; foto_t e foto_n: danos no veículo do terceiro e no nosso
  nome text not null, mime text not null check (mime in ('image/jpeg', 'application/pdf')), arquivo bytea not null,
  por text not null, quando timestamptz not null default clock_timestamp()
);
create index if not exists acid_anexos_acidente on pneus.acid_anexos (acidente);
alter table pneus.acid_anexos alter column arquivo set storage external;
create table if not exists pneus.acid_auditoria (
  n bigint generated always as identity primary key, acidente text not null references pneus.acidentes (id), acao text not null,
  antes jsonb, depois jsonb, por text not null, quando timestamptz not null default clock_timestamp()
);
create index if not exists acid_auditoria_acidente on pneus.acid_auditoria (acidente);
alter table pneus.acidentes enable row level security;
alter table pneus.acid_anexos enable row level security;
alter table pneus.acid_auditoria enable row level security;

-- dados que só servem para a RAT e a Comunicação de Sinistro, com quem conferiu
alter table pneus.acidentes add column if not exists ficha jsonb, add column if not exists conferido_em timestamptz, add column if not exists conferido_por text;

create or replace function pneus.acid_json(a pneus.acidentes, p text) returns jsonb language sql stable security definer set search_path = '' as $$
  select case when p = 'gestor' or a.criado_por = pneus.quem() then to_jsonb(a) || jsonb_build_object('tudo', true)
      else to_jsonb(a) - '{t_nome,t_telefone,t_placa,conclusao,motivo_exclusao,ficha}'::text[] || jsonb_build_object('tudo', false, 'falta_t', a.terceiro and (a.t_nome is null or a.t_telefone is null or a.t_placa is null)) end
    || jsonb_build_object('hora', to_char(a.hora, 'HH24:MI'), 'anexos', coalesce((select jsonb_agg(jsonb_build_object('n', x.n, 'tipo', x.tipo, 'mime', x.mime) order by x.n) from pneus.acid_anexos x where x.acidente = a.id), '[]'))
$$;

create or replace function public.ler_acidentes(chave text, desde timestamptz default null) returns jsonb language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object('agora', now(),
    'itens', coalesce((select jsonb_agg(pneus.acid_json(a, p)) from pneus.acidentes a where case when desde is null then a.situacao <> 'excluido' else a.alterado > desde - interval '15 seconds' end), '[]'))
    || case when desde is null then jsonb_build_object('motoristas', coalesce((select jsonb_agg(distinct c.nome) from pneus.est_colaboradores c where c.ativo and c.funcao ~* 'motorista'), '[]')) else '{}' end;
end $$;

create or replace function public.gravar_acidente(chave text, id text, acao text, dados jsonb, usuario text) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); a pneus.acidentes; r pneus.acidentes; v jsonb; novo boolean; x text := left(trim(coalesce(dados->>'motivo', '')), 1000);
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if id is null or id !~ '^[A-Za-z0-9_-]{1,80}$' or jsonb_typeof(dados) is distinct from 'object' or acao is null or acao not in ('salvar', 'encerrar', 'reabrir', 'excluir') then return jsonb_build_object('erro', 'dados'); end if;
  select * into a from pneus.acidentes y where y.id = id for update; novo := not found;
  if a.situacao = 'excluido' or novo and acao <> 'salvar' then return jsonb_build_object('erro', 'dados'); end if;
  r := a;
  if acao = 'salvar' then
    if a.situacao = 'encerrado' then return jsonb_build_object('erro', 'encerrado'); end if;
    if dados->'sem_vitima' is distinct from 'true' then return jsonb_build_object('erro', 'vitima'); end if;
    r.data := pneus.est_data(dados->>'data'); if coalesce(dados->>'hora', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' then return jsonb_build_object('erro', 'data'); end if; r.hora := (dados->>'hora')::time;
    if r.data is null or r.data < date '2015-01-01' or (r.data + r.hora) at time zone 'America/Sao_Paulo' > now() + interval '5 minutes' then return jsonb_build_object('erro', 'data'); end if;
    if novo or a.veiculo is distinct from dados->>'veiculo' then
      select d.dados into v from pneus.docs d where d.colecao = 'veiculos' and d.id = dados->>'veiculo'; if v is null then return jsonb_build_object('erro', 'veiculo'); end if;
      r.veiculo := dados->>'veiculo'; r.frota := v->>'frota'; r.placa := v->>'placa';
    end if;
    r.motorista := left(regexp_replace(trim(coalesce(dados->>'motorista', '')), '\s+', ' ', 'g'), 80); r.local := left(trim(coalesce(dados->>'local', '')), 200); r.descricao := left(trim(coalesce(dados->>'descricao', '')), 3000); r.bo := nullif(left(trim(dados->>'bo'), 40), '');
    if length(r.motorista) < 3 or length(r.local) < 3 or length(r.descricao) < 10 then return jsonb_build_object('erro', 'falta'); end if;
    r.terceiro := dados->'terceiro' is distinct from 'false'; r.t_nome := null; r.t_telefone := null; r.t_placa := null; r.t_modelo := null;
    if r.terceiro then
      r.t_nome := nullif(left(trim(dados->>'t_nome'), 80), ''); r.t_telefone := nullif(regexp_replace(coalesce(dados->>'t_telefone', ''), '\D', '', 'g'), ''); r.t_placa := nullif(upper(regexp_replace(coalesce(dados->>'t_placa', ''), '[^A-Za-z0-9]', '', 'g')), ''); r.t_modelo := nullif(left(trim(dados->>'t_modelo'), 80), '');
      if r.t_telefone !~ '^\d{10,13}$' then return jsonb_build_object('erro', 'telefone'); end if; if r.t_placa !~ '^[A-Z0-9]{5,8}$' then return jsonb_build_object('erro', 'placa'); end if;
    elsif exists (select from pneus.acid_anexos y where y.acidente = id and y.tipo in ('t_cnh', 't_crlv', 'foto_t')) then return jsonb_build_object('erro', 'tem_terceiro'); end if;
  else
    if acao <> 'excluir' and a.situacao <> (case acao when 'encerrar' then 'aberto' else 'encerrado' end) then return jsonb_build_object('item', pneus.acid_json(a, p)); end if;
    if length(x) < 5 then return jsonb_build_object('erro', 'motivo'); end if;
    if acao = 'encerrar' then r.situacao := 'encerrado'; r.conclusao := x; r.encerrado_em := clock_timestamp(); r.encerrado_por := quem;
    elsif acao = 'reabrir' then r.situacao := 'aberto'; r.encerrado_em := null; r.encerrado_por := null;
    else r.situacao := 'excluido'; r.motivo_exclusao := x; end if;
  end if;
  if acao = 'salvar' then r.conferido_em := null; r.conferido_por := null; end if; -- mudou o registro: os documentos precisam ser conferidos de novo
  r.alterado := clock_timestamp();
  if novo then r.id := id; r.situacao := 'aberto'; r.criado_em := clock_timestamp(); r.criado_por := quem; insert into pneus.acidentes select r.*;
  else update pneus.acidentes y set situacao = r.situacao, data = r.data, hora = r.hora, veiculo = r.veiculo, frota = r.frota, placa = r.placa, motorista = r.motorista, local = r.local, descricao = r.descricao, bo = r.bo, terceiro = r.terceiro, t_nome = r.t_nome, t_telefone = r.t_telefone, t_placa = r.t_placa, t_modelo = r.t_modelo,
    conclusao = r.conclusao, encerrado_em = r.encerrado_em, encerrado_por = r.encerrado_por, motivo_exclusao = r.motivo_exclusao, conferido_em = r.conferido_em, conferido_por = r.conferido_por, alterado = r.alterado where y.id = id; end if;
  insert into pneus.acid_auditoria (acidente, acao, antes, depois, por) values (id, case when novo then 'registrou' when acao = 'salvar' then 'corrigiu' when acao = 'encerrar' then 'encerrou' when acao = 'reabrir' then 'reabriu: ' || x else 'excluiu: ' || x end, case when not novo then to_jsonb(a) end, to_jsonb(r), quem);
  return jsonb_build_object('item', pneus.acid_json(r, p));
end $$;

-- foto ou PDF, até 3 MB; 3 arquivos por documento e 8 fotos de cada veículo
create or replace function public.anexar_acidente(chave text, id text, tipo text, nome text, arquivo text, usuario text) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); a pneus.acidentes; b bytea; t text := substring(arquivo from '^data:(image/jpeg|application/pdf);base64,');
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if; if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if tipo is null or tipo not in ('bo', 'cnh', 't_cnh', 't_crlv', 'foto_t', 'foto_n') then return jsonb_build_object('erro', 'dados'); end if;
  if t is null or length(arquivo) > 4300000 or tipo like 'foto%' and t <> 'image/jpeg' then return jsonb_build_object('erro', 'arquivo'); end if;
  begin b := decode(substr(arquivo, position(',' in arquivo) + 1), 'base64'); exception when others then return jsonb_build_object('erro', 'arquivo'); end;
  if t = 'image/jpeg' and substr(b, 1, 3) <> '\xffd8ff'::bytea or t = 'application/pdf' and substr(b, 1, 5) <> '\x255044462d'::bytea then return jsonb_build_object('erro', 'arquivo'); end if;
  select * into a from pneus.acidentes y where y.id = id for update;
  if not found or a.situacao = 'excluido' then return jsonb_build_object('erro', 'dados'); end if; if a.situacao = 'encerrado' then return jsonb_build_object('erro', 'encerrado'); end if;
  if not a.terceiro and tipo in ('t_cnh', 't_crlv', 'foto_t') then return jsonb_build_object('erro', 'dados'); end if;
  if (select count(*) from pneus.acid_anexos y where y.acidente = id and y.tipo = tipo) >= (case when tipo like 'foto%' then 8 else 3 end) then return jsonb_build_object('erro', 'limite'); end if;
  insert into pneus.acid_anexos (acidente, tipo, nome, mime, arquivo, por) values (id, tipo, coalesce(nullif(left(trim(nome), 120), ''), 'anexo'), t, b, quem);
  insert into pneus.acid_auditoria (acidente, acao, por) values (id, 'anexou ' || tipo, quem);
  update pneus.acidentes y set alterado = clock_timestamp() where y.id = id returning * into a;
  return jsonb_build_object('item', pneus.acid_json(a, p));
end $$;

-- arquivo enviado por engano sai de verdade, porque pode ser documento de outra pessoa; fica só a linha no histórico
create or replace function public.tirar_anexo_acidente(chave text, n bigint, usuario text) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); a pneus.acidentes; x pneus.acid_anexos;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if; if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  select * into x from pneus.acid_anexos y where y.n = n; if not found then return jsonb_build_object('erro', 'dados'); end if;
  select * into a from pneus.acidentes y where y.id = x.acidente for update; if a.situacao <> 'aberto' then return jsonb_build_object('erro', 'encerrado'); end if;
  delete from pneus.acid_anexos y where y.n = n;
  insert into pneus.acid_auditoria (acidente, acao, por) values (a.id, 'retirou ' || x.tipo, quem);
  update pneus.acidentes y set alterado = clock_timestamp() where y.id = a.id returning * into a;
  return jsonb_build_object('item', pneus.acid_json(a, p));
end $$;

create or replace function public.ver_anexo_acidente(chave text, n bigint, usuario text) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); a pneus.acidentes; x pneus.acid_anexos;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  select * into x from pneus.acid_anexos y where y.n = n; if not found then return jsonb_build_object('erro', 'dados'); end if; select * into a from pneus.acidentes y where y.id = x.acidente;
  if a.situacao = 'excluido' then return jsonb_build_object('erro', 'dados'); end if;
  if x.tipo not like 'foto%' then
    if p <> 'gestor' and a.criado_por is distinct from pneus.quem() then return jsonb_build_object('erro', 'permissao'); end if;
    insert into pneus.acid_auditoria (acidente, acao, por) values (a.id, 'abriu ' || x.tipo, quem);
  end if;
  return jsonb_build_object('nome', x.nome, 'mime', x.mime, 'arquivo', translate(encode(x.arquivo, 'base64'), E'\n', ''), 'caminho', x.caminho);
end $$;

-- o que o sistema já sabe e entra sozinho na RAT e no Sinistro. Só para quem pode completar o registro (o porteiro confere)
create or replace function public.ler_ficha_acidente(chave text, id text) returns jsonb language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); a pneus.acidentes;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if;
  select * into a from pneus.acidentes y where y.id = id and y.situacao <> 'excluido'; if not found then return jsonb_build_object('erro', 'dados'); end if;
  if p <> 'gestor' and a.criado_por is distinct from pneus.quem() then return jsonb_build_object('erro', 'permissao'); end if;
  return jsonb_build_object(
    'veiculo', (select jsonb_build_object('marca', v.marca, 'modelo', v.modelo, 'tipo', v.tipo, 'ano', coalesce(v.ano_fabricacao, v.ano_modelo), 'chassi', v.chassi, 'renavam', v.renavam) from frota.veiculos v where v.prefixo = a.frota or v.placa = a.placa order by v.prefixo = a.frota desc, v.ativo desc limit 1),
    'motorista', (select jsonb_build_object('cargo', c.funcao, 'matricula', c.matricula, 'admissao', c.admissao, 'cnh', (select x.validade from pneus.vencimentos x where x.tipo = 'cnh' and x.alvo = c.id order by x.n desc limit 1)) from pneus.est_colaboradores c where upper(trim(c.nome)) = upper(trim(a.motorista)) order by c.ativo desc limit 1),
    'anteriores', coalesce((select jsonb_agg(jsonb_build_object('data', y.data, 'culpa', upper(trim(y.ficha->>'culpa')) = upper(trim(a.motorista))) order by y.data) from pneus.acidentes y where y.id <> a.id and y.situacao <> 'excluido' and upper(trim(y.motorista)) = upper(trim(a.motorista)) and y.data + y.hora < a.data + a.hora), '[]'),
    'equipe', coalesce((select jsonb_agg(jsonb_build_array(c.nome, c.matricula, c.funcao) order by c.nome) from pneus.est_colaboradores c where c.ativo), '[]'),
    'ultima', (select jsonb_build_object('unidade', y.ficha->>'unidade', 'setor', y.ficha->>'setor', 's_apolice', y.ficha->>'s_apolice', 's_tel', y.ficha->>'s_tel', 'p2_nome', y.ficha->>'p2_nome', 'p3_nome', y.ficha->>'p3_nome') from pneus.acidentes y where y.conferido_em is not null and y.id <> a.id and y.situacao <> 'excluido' order by y.conferido_em desc limit 1));
end $$;

-- guarda a ficha; com "confirma", libera os documentos. Vale também para acidente encerrado, porque não muda a ocorrência
create or replace function public.conferir_acidente(chave text, id text, ficha jsonb, confirma boolean, usuario text) returns jsonb language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare p text := pneus.papel_de(chave); quem text := left(trim(coalesce(usuario, '')), 80); a pneus.acidentes;
begin
  if p is null then return jsonb_build_object('erro', 'chave'); end if; if length(quem) < 3 then return jsonb_build_object('erro', 'usuario'); end if;
  if jsonb_typeof(ficha) is distinct from 'object' or length(ficha::text) > 20000 or exists (select from jsonb_each(ficha) k where k.key !~ '^[a-z0-9_]{1,20}$' or jsonb_typeof(k.value) <> 'string' or length(k.value #>> '{}') > 1000 or k.key ~ 'pontos$' and k.value #>> '{}' !~ '^\d{0,3}$') then return jsonb_build_object('erro', 'dados'); end if;
  select * into a from pneus.acidentes y where y.id = id for update; if not found or a.situacao = 'excluido' then return jsonb_build_object('erro', 'dados'); end if;
  if p <> 'gestor' and a.criado_por is distinct from pneus.quem() then return jsonb_build_object('erro', 'permissao'); end if;
  update pneus.acidentes y set ficha = conferir_acidente.ficha, conferido_em = case when confirma then clock_timestamp() end, conferido_por = case when confirma then quem end, alterado = clock_timestamp() where y.id = id returning * into a;
  insert into pneus.acid_auditoria (acidente, acao, por) values (id, case when confirma then 'conferiu os dados da RAT e do Sinistro' else 'salvou o rascunho da RAT e do Sinistro' end, quem);
  return jsonb_build_object('item', pneus.acid_json(a, p));
end $$;

create or replace function public.auditoria_acidente(chave text, id text) returns jsonb language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_variable
begin
  if pneus.papel_de(chave) is null then return jsonb_build_object('erro', 'chave'); end if;
  return jsonb_build_object('itens', coalesce((select jsonb_agg(jsonb_build_object('acao', x.acao, 'por', x.por, 'quando', x.quando,
    'campos', (select jsonb_agg(k.key) from jsonb_each(x.depois) k where x.antes is not null and x.antes->k.key is distinct from k.value and k.key not in ('alterado', 'encerrado_em', 'encerrado_por', 'situacao', 'conclusao', 'motivo_exclusao', 'placa', 'frota', 'ficha', 'conferido_em', 'conferido_por'))) order by x.n desc) from pneus.acid_auditoria x where x.acidente = id), '[]'));
end $$;

revoke all on pneus.acidentes, pneus.acid_anexos, pneus.acid_auditoria from public, anon, authenticated;
revoke all on all functions in schema pneus from public, anon, authenticated;
revoke all on function public.ler_acidentes(text, timestamptz), public.gravar_acidente(text, text, text, jsonb, text), public.anexar_acidente(text, text, text, text, text, text), public.tirar_anexo_acidente(text, bigint, text), public.ver_anexo_acidente(text, bigint, text), public.auditoria_acidente(text, text), public.ler_ficha_acidente(text, text), public.conferir_acidente(text, text, jsonb, boolean, text) from public;
grant execute on function public.ler_acidentes(text, timestamptz), public.gravar_acidente(text, text, text, jsonb, text), public.anexar_acidente(text, text, text, text, text, text), public.tirar_anexo_acidente(text, bigint, text), public.ver_anexo_acidente(text, bigint, text), public.auditoria_acidente(text, text), public.ler_ficha_acidente(text, text), public.conferir_acidente(text, text, jsonb, boolean, text) to anon, authenticated;

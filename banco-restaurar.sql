-- Volta uma cópia de segurança (tela Acessos) para um banco com as mesmas tabelas. TROCA todo o conteúdo delas: use em um projeto novo, depois de rodar os outros banco-*.sql.
-- Uso: gunzip -k santiago-copia-AAAA-MM-DD.json.gz && psql "$CONEXAO" -v arquivo="$PWD/santiago-copia-AAAA-MM-DD.json" -f banco-restaurar.sql
-- As senhas não fazem parte da cópia: depois de restaurar, defina a do acesso principal no banco e crie senhas provisórias para os outros em Acessos.
\set ON_ERROR_STOP on
begin;
create temp table copia_txt (n bigint generated always as identity, l text) on commit drop;
\set cmd '\\copy copia_txt (l) from ' :'arquivo' ' with (format csv, delimiter E''\\x01'', quote E''\\x02'')'
:cmd
set local session_replication_role = replica; -- sem gatilhos nem conferência de vínculos durante a carga
do $$ declare c jsonb := (select string_agg(l, '' order by n) from copia_txt)::jsonb->'tabelas'; t text; v jsonb; r regclass; cols text; s text; begin
  if c is null then raise exception 'O arquivo não é uma cópia do sistema.'; end if;
  for t, v in select * from jsonb_each(c) loop
    r := to_regclass(t); if r is null then raise exception 'Falta a tabela %. Rode os outros banco-*.sql antes.', t; end if;
    if t = 'pneus.usuarios' then select coalesce(jsonb_agg(x || '{"senha":"!","trocar":true}'), '[]') into v from jsonb_array_elements(v) x; end if;
    execute format('delete from %s', r);
    select string_agg(quote_ident(attname), ',' order by attnum) into cols from pg_attribute where attrelid = r and attnum > 0 and not attisdropped and attgenerated = '';
    execute format('insert into %s (%s) overriding system value select %s from jsonb_populate_recordset(null::%s, $1)', r, cols, cols, r) using v;
    for s in select attname from pg_attribute where attrelid = r and attnum > 0 and not attisdropped and pg_get_serial_sequence(t, attname) is not null loop
      execute format('select setval(%L, coalesce((select max(%I) from %s), 0) + 1, false)', pg_get_serial_sequence(t, s), s, r); end loop;
  end loop;
end $$;
commit;

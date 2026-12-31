-- o que o Supabase já traz pronto e o Postgres comum não tem
do $$ declare r text; begin foreach r in array array['anon', 'authenticated', 'service_role'] loop if not exists (select from pg_roles where rolname = r) then execute format('create role %I', r); end if; end loop; end $$;
create schema extensions; create extension pgcrypto schema extensions; grant usage on schema extensions to anon, authenticated, service_role;
create schema storage;
create table storage.buckets (id text primary key, name text, public boolean, file_size_limit bigint);
create table storage.objects (bucket_id text, name text, metadata jsonb, primary key (bucket_id, name));

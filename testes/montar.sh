#!/bin/bash
# Monta do zero um banco de ensaio, só neste computador e só com dados inventados. Nunca toca no banco real.
# Uso: bash testes/montar.sh [nome-do-banco]
set -euo pipefail
DB=${1:-ensaio}; [[ $DB =~ ^ensaio[a-z0-9_]*$ ]] || { echo "O nome do banco de ensaio precisa começar com 'ensaio'."; exit 1; }
RAIZ=$(cd "$(dirname "$0")/.." && pwd); BIN=$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1); DADOS=/var/lib/postgresql/ensaio-santiago
export PGHOST=/tmp PGPORT=5498 PGUSER=postgres
[ -n "$BIN" ] || { echo 'Falta o PostgreSQL: apt-get install -y postgresql'; exit 1; }
como() { if [ "$(id -u)" = 0 ]; then su postgres -c "$1"; else bash -c "$1"; fi; }
if ! psql -d postgres -qAtc 'select 1' >/dev/null 2>&1; then
  como "[ -f $DADOS/PG_VERSION ] || $BIN/initdb -D $DADOS -A trust -U postgres" >/dev/null
  como "$BIN/pg_ctl -D $DADOS -o '-p 5498 -k /tmp -c listen_addresses=' -l $DADOS/log -w start" >/dev/null
fi
psql -d postgres -q -c "drop database if exists $DB" -c "create database $DB" 2>&1 | grep -v NOTICE || true
Q=(psql -d "$DB" -q -v ON_ERROR_STOP=1); export PGOPTIONS='-c client_min_messages=warning'
"${Q[@]}" -f "$RAIZ/testes/supabase-simulado.sql"
for f in banco banco-lavagens banco-equipamentos banco-escala banco-estoque banco-escala-diaria banco-frota banco-frota-regras banco-frota-telas banco-frota-gestao banco-frota-demo banco-operacional banco-acessos banco-dia banco-vencimentos banco-acidentes banco-arquivos banco-acessos; do
  "${Q[@]}" -f "$RAIZ/$f.sql" >/dev/null || { echo "Falhou em $f.sql"; exit 1; }
done
"${Q[@]}" -f "$RAIZ/testes/semente.sql" >/dev/null
echo "Banco $DB pronto."

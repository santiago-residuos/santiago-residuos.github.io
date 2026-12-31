#!/bin/bash
# Roda todos os testes em bancos de ensaio separados. Uso: bash testes/rodar.sh [permissoes arquivos acidentes telas]
cd "$(dirname "$0")/.."; L=(${@:-permissoes arquivos acidentes telas}); bash testes/montar.sh ensaio || exit 1
for i in "${!L[@]}"; do psql -h /tmp -p 5498 -U postgres -d postgres -q -c "drop database if exists ensaio_${L[$i]}" -c "create database ensaio_${L[$i]} template ensaio" 2>/dev/null || exit 1; done
D=$(mktemp -d); P=(); for i in "${!L[@]}"; do DB=ensaio_${L[$i]} PORTA=$((8290 + i)) node "testes/${L[$i]}.mjs" >"$D/${L[$i]}" 2>&1 & P+=($!); done
R=0; for i in "${!L[@]}"; do wait "${P[$i]}" || R=1; echo "== ${L[$i]}: $(grep -c '^ok' "$D/${L[$i]}") certos"; grep -v '^ok' "$D/${L[$i]}"; done; exit $R

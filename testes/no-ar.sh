#!/bin/bash
# Espera a publicação e compara o site no ar com o último commit
cd "$(dirname "$0")/.."; U=https://santiago-residuos.github.io; T=$(mktemp); trap 'rm -f "$T"' EXIT
F=$(git ls-files | grep -vE '^(\.|testes/|README|CLAUDE|LICENSE)'); for t in $(seq 12); do R=; for f in $F; do curl -sf "$U/$f?x=$RANDOM" -o "$T" && git show "HEAD:$f" | cmp -s - "$T" || R="$R $f"; [ -n "$R" ] && [ "$t" -lt 12 ] && break; done; [ -z "$R" ] && { echo "No ar, igual ao repositório ($(echo "$F" | wc -l) arquivos)."; exit 0; }; sleep 10; done
echo "Diferente do repositório:$R"; exit 1

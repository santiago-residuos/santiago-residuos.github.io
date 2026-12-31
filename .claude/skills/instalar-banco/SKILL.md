---
name: instalar-banco
description: Instala no banco real uma mudança dos arquivos banco-*.sql, depois de testar em uma cópia e comparar as funções.
disable-model-invocation: true
---
O banco real tem dados em uso. Pare no primeiro passo que falhar.

1. **Ensaio:** `bash testes/rodar.sh`. O arquivo também precisa poder rodar duas vezes sem erro.
2. **O que mudou:** compare as funções (`md5(prosrc)` de `pg_proc`, esquemas `public`, `pneus` e `frota`) entre um ensaio montado da versão publicada e outro com a mudança. Só o esperado pode diferir.
3. **O real está igual ao publicado?** Leia os mesmos md5 no banco real. Se algo diferir, pare: alguém mudou direto no banco.
4. **Prepare o menor comando possível.** `banco-acessos.sql` embrulha as funções: a original fica em `pneus.` e a de `public` só chama o porteiro. Função existente se altera na versão `pneus.`, com `pg_get_functiondef` e `replace`, conferindo que o trecho aparece exatamente uma vez.
5. Termine com `revoke all on all functions in schema pneus from public, anon, authenticated;`, as permissões das funções novas de `public` e `notify pgrst, 'reload schema';`.
6. **Vai apagar algo?** Mostre antes o que será apagado e peça a confirmação. Avise para deixar o aplicativo aberto: a aprovação expira em poucos minutos.
7. **Instale e confira:** md5 iguais aos do ensaio, `anon` sem acesso às tabelas e sessão falsa recusada.
8. Só depois publique o site.

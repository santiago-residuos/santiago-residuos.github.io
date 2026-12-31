---
name: publicar
description: Testa e publica o site, subindo a versão, conferindo dados pessoais e comparando o que ficou no ar com o repositório.
disable-model-invocation: true
---
Pare no primeiro passo que falhar e diga o que aconteceu.

1. `git status` e `git diff`: leia tudo o que vai sair. Procure nome de pessoa, matrícula, placa e prefixo reais; a trava automática não reconhece esses.
2. Se algum `banco-*.sql` mudou, ele já precisa estar instalado no banco real. Se não estiver, siga antes `.claude/skills/instalar-banco/SKILL.md`.
3. Se mudou `.js` ou `.css`, suba a versão. Exemplo de 58 para 59: `sed -i 's/v=58/v=59/g; s/manut-58/manut-59/g' index.html manutencao/index.html manutencao/sw.js`.
4. `bash testes/rodar.sh`. Só siga com tudo certo. Mudou alguma tela? Abra as imagens que o teste indica e olhe.
5. `node testes/dados-pessoais.mjs`.
6. Faça o commit com uma frase clara em português e `git push origin main`.
7. `bash testes/no-ar.sh`: espera a publicação e compara cada arquivo do ar com o repositório.
8. Responda curto: o que mudou para quem usa, o que não foi testado e o que depende da pessoa.

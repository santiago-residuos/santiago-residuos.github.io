# Sistema de gestão da frota e da operação

Site em JavaScript puro (sem etapa de montagem) no GitHub Pages, com banco Supabase. O `README.md` explica cada arquivo e módulo; leia a parte do módulo antes de mexer nele.

## Este repositório é público
- Nunca grave aqui dado da frota, funcionário, fornecedor, estoque ou acidente, nem senha ou chave. Exemplos e testes usam só dados inventados.
- `node testes/dados-pessoais.mjs` procura CPF, chassi, telefone, e-mail, chave e senha, inclusive dentro de `.docx`. Ele **não** reconhece nome de pessoa, matrícula nem prefixo de veículo: confira isso lendo o diff.
- Modelo de documento só entra em branco, com marcas `{{campo}}`.
- As travas de `.claude/hooks` rodam antes de commit e push. Se barrarem, corrija o conteúdo; não contorne.

## Como publicar
- `git push` em `main` coloca no ar em 1 a 2 minutos. Sem pull request.
- **Banco primeiro, site depois.** Passo a passo em `.claude/skills/instalar-banco/SKILL.md` e `.claude/skills/publicar/SKILL.md`.
- Mudou `.js` ou `.css`? Suba o número da versão (`v=NN` em `index.html` e `manutencao/index.html`, `manut-NN` em `manutencao/sw.js`).

## Banco
- As tabelas ficam fechadas. Tudo entra por funções de `public`, com `chave` como primeiro argumento.
- `pneus.porta` (em `banco-acessos.sql`) decide módulo e ação. Função nova sem regra ali fica fechada. Depois de rodar qualquer `banco-*.sql`, rode `banco-acessos.sql` outra vez.
- Dado pessoal só sai para quem edita, exclui, tem gestão ou fez o registro.
- Tabela nova com arquivo precisa entrar em `pneus.arquivos`, `arq_ler`, `arq_movido` e no gatilho `arq_apagar`.
- Apagar dado real exige o pedido do dono do sistema.

## Regras do negócio
- Só o acesso principal cria usuários e dá autorizações.
- A folga original da escala não muda sem autorização do gestor. Quem está de DSR só é escalado com justificativa e nome de quem autorizou.
- A abertura automática de OS está desligada durante os ajustes. Só religue a pedido.
- Pneus ficam só na Borracharia; Manutenção é uma página separada.

## Testes
- `bash testes/rodar.sh` monta um banco de ensaio neste computador e roda tudo em cerca de 40 segundos. Para uma parte: `bash testes/rodar.sh permissoes telas`.
- Os testes nunca usam o banco real. Não entre no sistema real com a conta de ninguém para testar.

## Jeito de escrever
- Telas e respostas em português simples e curto. Funciona no celular (390 px), claro e escuro, com botões de pelo menos 44 px.

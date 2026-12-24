# Controle de pneus

Sistema web para gestão de pneus de frota: cadastro manual ou por planilha, inspeções de sulco e pressão, rodízio, recapagem, descarte, CPK, alertas e previsão de troca.

## Arquivos

- `index.html`, `style.css`: página e visual
- `marca/`: logotipo e ícones da Santiago logística e serviços
- `model.js`: dados e cálculos
- `indicadores.js`: cálculos do painel
- `lavagens.js`: controle de lavagens (telas, painel e relatórios)
- `equipamentos.js`: controle de manômetros, torquímetros, compressores e cronotacógrafos
- `escala.js`: escala de trabalho 5x2 (calendário, colaboradores, ajustes, Excel e PDF)
- `estoque.js`: controle de estoque (painel, catálogo, Kardex, cadastros, auditoria, importação e exportação)
- `planilha.js`: importação e exportação de planilhas
- `app.js`: telas e gravação
- `nuvem.js`, `config.js`, `banco.sql`, `banco-lavagens.sql`, `banco-equipamentos.sql`, `banco-escala.sql`, `banco-estoque.sql`, `banco-frota.sql`, `banco-frota-regras.sql`, `banco-frota-telas.sql`, `banco-frota-gestao.sql`: banco de dados próprio e acesso por link
- `xlsx.full.min.js`: SheetJS 0.20.3 (licença em `LICENSE-sheetjs.txt`)
- `jspdf.umd.min.js`: jsPDF 4.2.1 (licença em `LICENSE-jspdf.txt`)

## Banco de dados próprio (Supabase)

1. Crie um projeto no Supabase e execute `banco.sql` e depois `banco-lavagens.sql`, `banco-equipamentos.sql`, `banco-escala.sql`, `banco-estoque.sql`, `banco-frota.sql`, `banco-frota-regras.sql`, `banco-frota-telas.sql` e `banco-frota-gestao.sql`, nesta ordem, no SQL Editor. Ele mostra duas chaves uma única vez: `gestor` e `inspetor`.
2. Preencha `config.js` com o endereço do projeto e a chave pública (publishable ou anon). Nunca use a chave secreta.
3. Sirva os arquivos em qualquer hospedagem estática.
4. Abra uma vez em cada aparelho: `https://SEU-SITE/#chave-CHAVE`.

- **Gestor:** acesso completo.
- **Inspetor:** só lança sulco, pressão e hodômetro; não recebe custos, chassi nem RENAVAM.
- **Trocar uma chave:** `select pneus.trocar_chave('inspetor');`. O link antigo para de funcionar na hora.
- **Descarte:** exige foto do pneu ou justificativa com nome; o banco recusa sem isso. As fotos ficam em `pneus.fotos`.
- **Manutenção e pneus:** página própria em `manutencao/` (`nucleo.js`: acesso, dados e fila sem internet; `telas.js`: o que aparece; `painel.js`: indicadores e gráficos; `gestao.js`: abastecimento, lotes, impressão, importação e exportação; `acoes.js`: formulários e botões; `sw.js`: abre sem internet). Esquema `frota`, com tabelas em `banco-frota.sql`, travas, OS automáticas, auditoria e migração em `banco-frota-regras.sql`, as funções das telas em `banco-frota-telas.sql`, e indicadores, custos, abastecimento, lotes e importação em `banco-frota-gestao.sql`. Até o administrador usar Ajustes > Módulo > Colocar em uso, a página só mostra os dados. Antes disso, a cópia do módulo acompanha o que é lançado na Borracharia (`frota.acompanha`). Depois, veículos e pneus são lançados só nela, e gatilhos mantêm a cópia que a Borracharia, Lavagens e Estoque leem (`frota.espelha`, `frota.espelha_pneu`, `frota.espelha_limites`).
- **Borracharia:** fica dentro de Manutenção, com as telas de `app.js` (`#painel`, `#veiculos`, `#pneus`, `#previsao`, `#ajustes`). Com o módulo em uso, os botões de lançar abrem o formulário de Manutenção pelo endereço `manutencao/#faz/<lançamento>/<registro>` (mapa `LEVA` em `app.js` e `FAZ` em `acoes.js`). O modo demonstração está desligado; para religar, defina `window.BANCO_DEMO` em `config.js`.
- **Acesso ao módulo:** link pessoal `manutencao/#chave-...`, sem senha; PIN só para aprovações e aparelho compartilhado. Ao mudar arquivos de `manutencao/`, suba o número da versão em `index.html` e `sw.js`.
- **Indicadores:** cada cartão do Painel traz a fórmula no botão de informação. Sem dado suficiente, mostra "Sem dados" e o que falta, nunca zero. `frota.vw_custos` e `frota.vw_notas` juntam os custos por centro e as notas, prontas para o Financeiro.
- **Demonstração:** `banco-frota-demo.sql` cria uma frota fictícia com 180 dias de histórico. Só roda em banco vazio; não executar no banco em uso.
- **Lavagens:** `pneus.lavagens`, `pneus.lavagem_fotos` e `pneus.lavagem_auditoria`. O banco só conclui com as duas fotos, KM, horímetro e responsáveis. O inspetor lança e conclui; só o gestor corrige ou exclui, com histórico. Nada é apagado de fato.
- **Equipamentos de medição:** `pneus.equipamentos`, `pneus.equip_eventos`, `pneus.equip_anexos` e `pneus.equip_auditoria`. O gestor cadastra e lança calibrações, exames e certificados; o inspetor lança conferências, ocorrências e apertos e não vê custos. Registro errado é anulado com motivo, nunca apagado.
- **Escala de trabalho:** `pneus.colaboradores`, `pneus.escala_ajustes` e `pneus.escala_auditoria`. A programação importada fica em `colaboradores.base` e nunca é alterada; mudanças entram como ajuste, com autor e justificativa. Fora dos anos importados, a folga é calculada pelo rodízio. O inspetor só consulta e não vê motivos de ausência.
- **Estoque:** ver a seção abaixo.
- As versões anteriores de cada registro ficam em `pneus.historico`.

### Estoque

Modelado a partir da planilha CONTROLE DE ESTOQUE. O PostgreSQL foi escolhido porque saldo, custo médio e Kardex dependem de chaves estrangeiras, índices únicos e travas dentro de uma transação.

| Aba da planilha | Tabela | Obrigatórios | Chave única | Alimenta a lista de |
|---|---|---|---|---|
| Cadastro de Produtos | `est_produtos` | Código (automático se vazio), Nome, Unidade | Código; Nome | Produto em Entradas e Saidas |
| Cadastro de Fornecedores | `est_fornecedores` | Empresa | Empresa | Fornecedor em Entradas |
| Cadastro de Locais | `est_locais` | Local | Local | Local em Entradas e Saidas |
| Cadastro de Clientes | `est_clientes` | Setor | Setor | Cliente em Saidas |
| Entradas | `est_movimentos` (`entrada`) | Data, Produto, Local, Nota Fiscal, Fornecedor, Quantidade, Custo Unitário | `id` e `n` | |
| Saidas | `est_movimentos` (`saida`) | Data da Reserva, Produto, Cliente, Quantidade, responsável; OS se houver veículo | `id` e `n`; Seq automático | |
| Estoque, Análise de compras, Auxiliar, Gráfico | calculados | | | |

- `est_saldos` guarda o saldo por local com `check (quantidade >= 0)`. `est_lanca` trava o produto (`for update`), confere o saldo, recalcula o custo médio móvel e grava movimento e auditoria na mesma transação.
- `est_movimentos` e `est_auditoria` recusam `update`, `delete` e `truncate`. Só saída pode ser estornada, uma vez, na quantidade e no custo da baixa; entrada e ajuste se corrigem com ajuste de saldo.
- Situação, como na planilha: saldo abaixo do mínimo é `Abaixo` (Crítico); até 1,3 vez o mínimo é `Limite` (Atenção); acima disso é `OK` (Normal).
- Tempo real: cada gravação publica um aviso vazio no canal `estoque` do Supabase Realtime, e as telas abertas buscam o que mudou. Sem o canal, a leitura continua a cada 12 segundos.
- A importação aceita a planilha original e a exportada pelo sistema, é tudo ou nada e pula linhas que já entraram.
- **Centro de custo** (`est_centros`): obrigatório e escolhido só na saída. O movimento guarda o centro, e o painel e os relatórios somam as saídas por ele. A lista fica em Cadastros, Centros de custo.
- **EPI:** produto cuja categoria começa com "EPI" só sai para um colaborador identificado (`est_colaboradores`), com motivo. A entrega começa pela matrícula, que traz nome, função e setor. A matrícula é obrigatória e única (`est_mat` ignora pontos e zeros à esquerda); nome igual só entra com a confirmação de que é outra pessoa. A saída guarda o CA e a periodicidade do dia e gera o comprovante em PDF para assinatura. A próxima troca é a data da entrega mais a periodicidade do produto (`est_produtos.troca`, em dias). O cadastro da pessoa tem admissão, riscos, treinamento e tamanhos. O estorno da entrega fica na própria tela de EPI. `est_epi_baixas` tira do controle o EPI devolvido ou substituído.
- O inspetor consulta itens e saldos, sem custos nem movimentos.

Dentro do claude.ai o sistema usa o banco do próprio claude.ai e ignora `config.js`.

Não coloque dados reais da frota, nomes de colaboradores nem as chaves neste repositório.

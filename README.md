# Controle de pneus

Sistema web para gestão de pneus de frota: cadastro manual ou por planilha, inspeções de sulco e pressão, rodízio, recapagem, descarte, CPK, alertas e previsão de troca.

## Arquivos

- `index.html`, `style.css`: página e visual
- `marca/`: logotipo e ícones da Santiago logística e serviços
- `model.js`: dados e cálculos
- `indicadores.js`: cálculos do painel
- `lavagens.js`: controle de lavagens (telas, painel e relatórios)
- `equipamentos.js`: controle de manômetros, torquímetros, compressores e cronotacógrafos
- `diaria.js`: escala diária da coleta, por data e turno, com PDF no modelo da folha impressa
- `vencimentos.js`: CNH, cronotacógrafo, CA de EPI, calibração, documentos e revisão preventiva em uma lista, com avisos
- `acidentes.js`: acidentes de trânsito sem vítima, com documentos, dados do terceiro e fotos
- `acidente-docs.js`, `modelos/rat.docx`, `modelos/sinistro.docx`: conferência dos dados e geração da RAT e da Comunicação de Sinistro. Os modelos são os da empresa, em branco, com marcas `{{campo}}`; nunca publique um modelo preenchido
- `dia.js`: painel do dia e frequência do mês, tirada da escala diária e das fichas
- `escala.js`: escala de trabalho 5x2 (calendário, colaboradores, ajustes, Excel e PDF)
- `estoque.js`: controle de estoque (painel, catálogo, Kardex, cadastros, auditoria, importação e exportação)
- `planilha.js`: importação e exportação de planilhas
- `app.js`: telas e gravação
- `nuvem.js`, `config.js`, `banco.sql`, `banco-lavagens.sql`, `banco-equipamentos.sql`, `banco-escala.sql`, `banco-estoque.sql`, `banco-escala-diaria.sql`, `banco-frota.sql`, `banco-frota-regras.sql`, `banco-frota-telas.sql`, `banco-frota-gestao.sql`, `banco-dia.sql`, `banco-vencimentos.sql`, `banco-acidentes.sql`, `banco-arquivos.sql`: banco de dados próprio
- `acesso.js`, `banco-acessos.sql`: entrada por e-mail e senha, autorizações por pessoa e tela Acessos
- `xlsx.full.min.js`: SheetJS 0.20.3 (licença em `LICENSE-sheetjs.txt`)
- `jspdf.umd.min.js`: jsPDF 4.2.1 (licença em `LICENSE-jspdf.txt`)

## Testes

`bash testes/rodar.sh` monta um banco de ensaio com dados inventados (precisa de PostgreSQL, Node e Playwright) e confere permissões, arquivos, acidentes e todas as telas. `node testes/dados-pessoais.mjs` procura dado pessoal e chave antes de publicar. `CLAUDE.md` e `.claude/` têm as regras, as travas e as rotinas usadas pelo Claude neste projeto.

## Banco de dados próprio (Supabase)

1. Crie um projeto no Supabase e execute `banco.sql` e depois `banco-lavagens.sql`, `banco-equipamentos.sql`, `banco-escala.sql`, `banco-estoque.sql`, `banco-escala-diaria.sql`, `banco-frota.sql`, `banco-frota-regras.sql`, `banco-frota-telas.sql`, `banco-frota-gestao.sql`, `banco-operacional.sql`, `banco-acessos.sql`, `banco-dia.sql`, `banco-vencimentos.sql`, `banco-acidentes.sql`, `banco-arquivos.sql` e, por último, `banco-acessos.sql` outra vez, nesta ordem, no SQL Editor. Ele mostra duas chaves uma única vez: `gestor` e `inspetor`.
2. Preencha `config.js` com o endereço do projeto e a chave pública (publishable ou anon). Nunca use a chave secreta.
3. Sirva os arquivos em qualquer hospedagem estática.
4. Crie o acesso principal com uma linha em `pneus.usuarios` (`admin = true`, senha só como hash bcrypt) e a linha `'u-' || id` com perfil Administrador em `frota.usuarios_perfis`. Não guarde esse comando no repositório.

- **Acessos:** existe um só acesso principal; só ele abre a tela Acessos, cria usuários e marca, por módulo, Visualizar, Criar, Editar, Excluir e Gestão (custos, histórico e importação). Na Manutenção vale a função escolhida. O usuário novo recebe senha provisória e cria a própria ao entrar.
- **Quem confere é o banco:** cada função de `public` passa por `pneus.porta`, que valida a sessão, o módulo e a ação, e grava o nome de quem entrou. A tela só esconde o que não é permitido.
- **Depois de executar qualquer outro `banco-*.sql`, execute `banco-acessos.sql` de novo.** Sem isso, as funções recriadas recusam todos os acessos.
- **Descarte:** exige foto do pneu ou justificativa com nome; o banco recusa sem isso. As fotos ficam em `pneus.fotos`.
- **Manutenção:** página própria em `manutencao/`, separada da Borracharia: OS, preventivas, checklist, combustível e indicadores (`nucleo.js`: acesso, dados e fila sem internet; `telas.js`: o que aparece; `painel.js`: indicadores e gráficos; `gestao.js`: abastecimento, impressão, importação e exportação; `acoes.js`: formulários e botões; `sw.js`: abre sem internet). Esquema `frota`, com tabelas em `banco-frota.sql`, travas, OS automáticas e auditoria em `banco-frota-regras.sql`, as funções das telas em `banco-frota-telas.sql`, e indicadores, custos, abastecimento e importação em `banco-frota-gestao.sql`. Plano preventivo com `segue_tabela` conta pelas marcas do manual (10, 20, 30 mil km) e entra sozinho em veículo novo do mesmo modelo (`frota.ligar_planos`). Os planos de fabricante estão em `banco-frota-planos.sql`.
- **Borracharia e cadastro de veículos:** telas de `app.js` (`#painel`, `#veiculos`, `#pneus`, `#previsao`, `#ajustes`). O cadastro de veículos é um só e fica aqui, em `pneus.docs`. O gatilho `frota_recebe` leva cada veículo gravado para Manutenção (`frota.recebe`), e `frota.espelha` traz de volta o hodômetro e o horímetro lançados lá. Pneus ficam só na Borracharia; o banco recusa em Manutenção o que é de pneu ou de cadastro (`frota.so_borracharia`).
- **Acesso ao módulo:** o mesmo e-mail e senha do sistema, com a função definida em Acessos. Ao mudar arquivos de `manutencao/`, suba o número da versão em `index.html` e `sw.js`.
- **Indicadores:** cada cartão do Painel traz a fórmula no botão de informação. Sem dado suficiente, mostra "Sem dados" e o que falta, nunca zero. `frota.vw_custos` e `frota.vw_notas` juntam os custos por centro e as notas, prontas para o Financeiro.
- **Demonstração:** `banco-frota-demo.sql` cria uma frota fictícia com 180 dias de histórico. Só roda em banco vazio; não executar no banco em uso.
- **Lavagens:** `pneus.lavagens`, `pneus.lavagem_fotos` e `pneus.lavagem_auditoria`. O banco só conclui com as duas fotos, KM, horímetro e responsáveis. O inspetor lança e conclui; só o gestor corrige ou exclui, com histórico. Nada é apagado de fato.
- **Equipamentos de medição:** `pneus.equipamentos`, `pneus.equip_eventos`, `pneus.equip_anexos` e `pneus.equip_auditoria`. O gestor cadastra e lança calibrações, exames e certificados; o inspetor lança conferências, ocorrências e apertos e não vê custos. Registro errado é anulado com motivo, nunca apagado.
- **Acidentes:** `pneus.acidentes`, `pneus.acid_anexos` e `pneus.acid_auditoria`. O banco recusa registro sem a confirmação de que não houve vítima. Dados e documentos pessoais só saem para quem edita, exclui ou tem gestão, e para quem registrou; cada abertura de documento fica no histórico. Arquivo retirado é apagado de verdade.
- **Frequência:** `pneus.freq_dias` calcula a situação de cada pessoa em cada dia (correção, escala diária, ficha de coleta e escala DSR, nesta ordem). `pneus.frequencia_ajustes` guarda as correções com motivo e autor, sem mudar as escalas.
- **Custo por tonelada:** `custo_tonelada` divide os custos lançados pelo peso das fichas. Abastecimento sem preço usa a última compra do Estoque.
- **Escala diária:** `pneus.escala_diaria` (uma linha por data e turno) e `pneus.escala_diaria_historico` (cada versão salva). O banco recusa quem está de DSR ou ausente sem justificativa e nome de quem autorizou, e quem já está no outro turno do mesmo dia.
- **Escala de trabalho:** `pneus.colaboradores`, `pneus.escala_ajustes` e `pneus.escala_auditoria`. A programação importada fica em `colaboradores.base` e nunca é alterada; mudanças entram como ajuste, com autor e justificativa. Fora dos anos importados, a folga é calculada pelo rodízio. O inspetor só consulta e não vê motivos de ausência.
- **Estoque:** ver a seção abaixo.
- As versões anteriores de cada registro ficam em `pneus.historico`.

### Fotos e documentos

Os arquivos entram pelo banco e depois saem dele: a função de servidor `arquivos` (`funcoes/arquivos/index.ts`, publicada no Supabase com `verify_jwt` desligado) copia cada um para o depósito fechado `arquivos` do Storage, lê de volta para conferir e só então libera o espaço (`banco-arquivos.sql`). Para abrir, ela chama a mesma função SQL de sempre com a sessão da pessoa, então as permissões e o histórico não mudam. Se a função parar, os arquivos novos esperam no banco e nada se perde. Fotos de lavagem são apagadas 12 meses depois da lavagem; os outros arquivos não têm prazo. Em Acessos aparece o espaço usado.

### Cópia de segurança

O plano gratuito do Supabase não guarda cópias. Em Acessos, o acesso principal baixa todos os dados em um arquivo (`copia_seguranca`), com fotos e documentos e sem senhas, PINs nem sessões. `banco-restaurar.sql` carrega o arquivo em um banco novo; as instruções estão no início dele. O arquivo tem dados pessoais e nunca deve entrar neste repositório.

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

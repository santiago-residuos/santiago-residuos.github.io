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
- `planilha.js`: importação e exportação de planilhas
- `app.js`: telas e gravação
- `nuvem.js`, `config.js`, `banco.sql`, `banco-lavagens.sql`, `banco-equipamentos.sql`, `banco-escala.sql`: banco de dados próprio e acesso por link
- `xlsx.full.min.js`: SheetJS 0.20.3 (licença em `LICENSE-sheetjs.txt`)
- `jspdf.umd.min.js`: jsPDF 4.2.1 (licença em `LICENSE-jspdf.txt`)

## Banco de dados próprio (Supabase)

1. Crie um projeto no Supabase e execute `banco.sql` e depois `banco-lavagens.sql`, `banco-equipamentos.sql` e `banco-escala.sql` no SQL Editor. Ele mostra duas chaves uma única vez: `gestor` e `inspetor`.
2. Preencha `config.js` com o endereço do projeto e a chave pública (publishable ou anon). Nunca use a chave secreta.
3. Sirva os arquivos em qualquer hospedagem estática.
4. Abra uma vez em cada aparelho: `https://SEU-SITE/#chave-CHAVE`.

- **Gestor:** acesso completo.
- **Inspetor:** só lança sulco, pressão e hodômetro; não recebe custos, chassi nem RENAVAM.
- **Trocar uma chave:** `select pneus.trocar_chave('inspetor');`. O link antigo para de funcionar na hora.
- **Descarte:** exige foto do pneu ou justificativa com nome; o banco recusa sem isso. As fotos ficam em `pneus.fotos`.
- **Lavagens:** `pneus.lavagens`, `pneus.lavagem_fotos` e `pneus.lavagem_auditoria`. O banco só conclui com as duas fotos, KM, horímetro e responsáveis. O inspetor lança e conclui; só o gestor corrige ou exclui, com histórico. Nada é apagado de fato.
- **Equipamentos de medição:** `pneus.equipamentos`, `pneus.equip_eventos`, `pneus.equip_anexos` e `pneus.equip_auditoria`. O gestor cadastra e lança calibrações, exames e certificados; o inspetor lança conferências, ocorrências e apertos e não vê custos. Registro errado é anulado com motivo, nunca apagado.
- **Escala de trabalho:** `pneus.colaboradores`, `pneus.escala_ajustes` e `pneus.escala_auditoria`. A programação importada fica em `colaboradores.base` e nunca é alterada; mudanças entram como ajuste, com autor e justificativa. Fora dos anos importados, a folga é calculada pelo rodízio. O inspetor só consulta e não vê motivos de ausência.
- As versões anteriores de cada registro ficam em `pneus.historico`.

Dentro do claude.ai o sistema usa o banco do próprio claude.ai e ignora `config.js`.

Não coloque dados reais da frota, nomes de colaboradores nem as chaves neste repositório.

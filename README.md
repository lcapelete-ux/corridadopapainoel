# 5ª Corrida do Papai Noel — 2027

Site pronto (já compilado). Não precisa de build: basta publicar a pasta raiz.
Todos os caminhos são relativos, então funciona tanto no GitHub Pages quanto no Netlify.

## Publicar no GitHub Pages
1. No GitHub, abra o repositório → **Settings** → **Pages**.
2. Em **Source**, escolha **Deploy from a branch**.
3. Selecione a branch do site e a pasta **/ (root)** → **Save**.
4. Em 1–2 minutos o site fica em `https://lcapelete-ux.github.io/corridadopapainoel/`.

## Publicar no Netlify
1. **Add new site → Import an existing project** → escolha este repositório.
2. Deixe o build command vazio; o `netlify.toml` já define a pasta publicada (`.`).
3. Ou arraste a pasta do projeto em **app.netlify.com/drop**.

## Inscrições (abrir/encerrar)
- Rodar `supabase/setup.sql`, `supabase/admin.sql` e `supabase/inscricoes.sql` no SQL Editor do Supabase (nessa ordem, uma vez).
- No painel (Acesso Restrito Admin → aba **Controle de Inscrições**): abrir/encerrar na hora, limite de inscritos e data/hora de abertura e encerramento.
- A regra também é aplicada no banco (trigger), então ninguém consegue se inscrever fora do período ou acima do limite.

## Preço por lote
- No projeto Supabase do site, execute `supabase/lotes.sql` no SQL Editor depois de `supabase/valor-sobrio.sql` (ou `supabase/tudo.sql`).
- Em **Admin → Controle de Inscrições → Preço por lote**, adicione os lotes, o número final de inscritos de cada um e o preço. Exemplo: até 80 por R$ X; até 150 por R$ Y. O segundo lote começa na 81ª inscrição.
- Clique em **Salvar limite, datas e pagamento**. O preço exibido ao público é atualizado automaticamente a cada 30 segundos e o banco confirma o valor vigente no momento da inscrição. Ao atingir o fim do último lote, as inscrições encerram.
- Sem lotes configurados, continua valendo o preço único.
- Na área pública, o lote que já esgotou aparece **riscado** com a etiqueta "esgotado", o lote atual fica em destaque ("agora", com quantas vagas restam) e, na opção "Com cerveja", o preço do lote anterior aparece riscado ao lado do novo.

## Aviso público dos lotes e foto do kit
- Execute `supabase/mostrar-lotes.sql` no SQL Editor do mesmo projeto Supabase para exibir todas as faixas de preço na área de inscrições.
- No painel **Controle de Inscrições → Foto do kit da corrida**, envie uma imagem JPG, PNG ou WebP de até 5 MB. A foto aparece na área pública de inscrições.

## Data de nascimento e chave Pix
- Execute `supabase/nascimento-pix.sql` no SQL Editor (ou o `supabase/tudo.sql` inteiro).
- A data de nascimento é obrigatória na inscrição; quem não tem 18 anos até o dia da corrida (23/12/2027) não consegue se inscrever, no site e também no banco.
- Em **Controle de Inscrições → 4. Pagamento**, preencha **Chave Pix**: ela aparece em destaque no formulário com o botão **Copiar chave Pix**. O campo de instruções continua para o nome do recebedor e avisos.

## Avisar pagamento depois da inscrição
- Execute `supabase/aviso-pagamento.sql` no SQL Editor (ou o `supabase/tudo.sql` inteiro).
- Na área de inscrição aparece sempre o botão **Já me inscrevi: avisar que paguei ou enviar comprovante**. A pessoa digita o WhatsApp usado na inscrição e envia o comprovante ou marca "Já paguei" (com a conta de quem pagou). Funciona mesmo com as inscrições encerradas.
- No painel, a linha da pessoa mostra "🔔 Avisou em ..." e o novo comprovante em "Ver Comprovante". Você confere na conta e clica em **Confirmar pago**.
- O WhatsApp (com DDD) é obrigatório no formulário e também no banco. O endereço do comprovante só é aceito se for do armazenamento do projeto.

## Contador de visitas (relatório no painel)
- Execute `supabase/visitas.sql` no SQL Editor (ou o `supabase/tudo.sql` inteiro).
- O site registra uma visita por aba aberta, por dia, com um código aleatório e anônimo (sem nome, telefone ou IP), a origem (Instagram, WhatsApp, direto etc.) e o aparelho (celular ou computador).
- No painel, a aba **📊 Visitas** mostra hoje, ontem, o período (7/30/90 dias), um gráfico por dia, a origem dos visitantes e o aparelho, com **Baixar planilha (CSV)** e **Baixar PDF**.
- Quem entra no painel como admin deixa de ser contado naquele aparelho.

## Financeiro (despesas e receitas)
- Execute `supabase/financeiro.sql` no SQL Editor (ou o `supabase/tudo.sql` inteiro).
- No painel, aba **💰 Financeiro**: lançar despesas e receitas com categoria, fornecedor/quem pagou, valor, data e situação (**Pago / A pagar** ou **Recebido / A receber**). Clique na situação para alternar.
- A receita das inscrições entra sozinha (pagas = recebido; a confirmar = a receber).
- Marcelo, wilson e fernando veem e lançam; só o marcelo apaga. Cartões com saldo atual e saldo previsto, filtros, despesas por categoria e relatório em **CSV** e **PDF** (respeitam os filtros).


## Inscrições que falharam
- Rode `supabase/tentativas.sql` (já incluso no `tudo.sql`). Ele cria a tabela `registration_attempts` e amplia a pasta `comprovantes` (até 10 MB; JPG, PNG, WEBP, HEIC e PDF).
- O comprovante não trava mais a inscrição: as fotos são reduzidas para JPG antes do envio. Se o envio falhar mesmo assim, a inscrição é gravada e a pessoa é avisada para mandar o comprovante pelo botão "Já me inscrevi".
- Toda falha fica registrada. No painel, aba Inscrições, o cartão **"Tentativas com erro"** mostra nome, WhatsApp, etapa, motivo e um botão para chamar a pessoa. Se ela se inscrever depois, a tentativa aparece como "Conseguiu se inscrever depois".
- `supabase/diagnostico-inscricoes.sql` (só leitura) mostra o status das inscrições, a configuração da pasta e os comprovantes enviados sem inscrição correspondente.

## Backup das inscrições
- No painel, aba Inscrições, o botão **💾 Baixar backup** gera um Excel (`backup-corrida-AAAA-MM-DD_HHhMM.xlsx`) com 4 abas: Inscrições, Resumo, Financeiro e Dados originais (todas as colunas do banco, para restaurar se precisar).
- A biblioteca do Excel (`assets/xlsx-0.18.5.full.min.js`, SheetJS) só é baixada no clique. Se não carregar, o botão baixa um CSV.
- Faça um backup por semana e guarde no Drive. O arquivo tem telefones e e-mails: não coloque no repositório.

## Segurança
- `supabase/seguranca.sql` (já incluso no `tudo.sql`) tira a permissão de chamar pela internet as funções internas (gatilhos) e deixa o relatório de visitas só para quem está logado.
- No Supabase, ative também: Authentication → Sign In / Providers → Email → **Prevent use of leaked passwords**.

## Proteção do Reset
- `supabase/protecao-reset.sql` (já aplicado e incluso no `tudo.sql`):
  - O banco recusa apagar mais de 3 inscrições de uma vez, a não ser pela função `zerar_inscricoes`, que confere a senha do marcelo no próprio Supabase.
  - Toda inscrição apagada vai antes para a tabela `registrations_lixeira`. O comando para recuperar está no fim do arquivo.
- No painel, o botão **Reset inscrições** pede a frase "APAGAR TUDO" e a senha do marcelo, e baixa o backup em Excel antes de apagar. Sem o backup, nada é apagado.

## Consultar minha inscrição
- Rode `supabase/consulta-inscricao.sql` (já incluso no `tudo.sql`; precisa do `protecao-reset.sql` antes).
- No formulário, o botão **🔎 Consultar minha inscrição** pede o WhatsApp e mostra cada inscrição daquele número: ✅ pagamento confirmado, ⏳ aguardando confirmação (com ou sem comprovante) ou ⌛ expirada.
- "Expirada" é a inscrição que o admin apagou pelo painel (fica na lixeira). As apagadas pelo Reset anual não aparecem como expiradas.
- A consulta mostra só o primeiro nome e a inicial do sobrenome. A busca usa os 8 últimos dígitos do celular, então funciona mesmo se a pessoa digitou o número com um 9 a mais ou a menos.

## Relatório por idade
- Painel → aba **🎂 Idades**: idade de cada inscrito no dia da corrida (23/12/2026), por faixa (18–24, 25–29, 30–34, 35–39, 40–44, 45–49, 50–59, 60+), com barras de pagos e aguardando, idade média e mediana, faixa com mais gente, mais novo e mais velho.
- Filtros: Todos, Só pagos, Só aguardando. O botão **PDF** baixa o relatório.
- Usa os dados já carregados no painel; não precisa de SQL.

## Corrigir nome ou transferir inscrição
- Rode `supabase/editar-inscricao.sql` (já incluso no `tudo.sql`).
- No painel, aba Inscrições, embaixo do nome de cada inscrito há o link **✏️ editar / transferir** (os três admins veem).
  - **Corrigir dados**: arruma erro de digitação em nome, WhatsApp, e-mail ou nascimento. Pagamento e comprovante continuam.
  - **Transferir**: passa a vaga para outra pessoa (novos dados, 18+ e aceite do regulamento marcado). O pagamento já feito vale para a nova pessoa e fica como "Conta de: nome antigo".
- Cada alteração é guardada em `registration_changes` (quem fez, quando, antes e depois) e aparece no histórico da própria janela.

## Aviso de últimas vagas (ao abrir o site)

Quando o site abre, aparece um aviso em tela cheia "🔥 Últimas vagas" com o **número real** de vagas restantes (limite − inscritos, vindo de `inscricoes_status`; inclui as vagas externas se `vagas-externas.sql` estiver instalado).

- Aparece **uma vez por visita**, logo depois da tela de abertura, e só enquanto as inscrições estão abertas e ainda há vaga.
- Com 10 vagas ou menos o título muda para "🚨 Acabando! 🚨".
- Mostra a barra de % lotado, os dias até a largada e o valor do lote atual.
- O botão "Garantir minha vaga" fecha o aviso e leva direto ao formulário. Fecha também com ×, Esc ou clicando fora.

## Lista de espera (depois das vagas esgotarem)

Quando as vagas acabam, a tela de "Vagas esgotadas" mostra um formulário de lista de espera com **só nome e celular**, avisando que entramos em contato caso apareça vaga. São **10 vagas de espera**: ao preencher as 10 a lista encerra de vez ("Lista de espera encerrada").

- Rode `supabase/lista-espera.sql` no SQL Editor do Supabase (também está no `tudo.sql`).
- Só abre quando o motivo do encerramento é o limite de vagas; se uma vaga reabrir (inscrição removida), o formulário some e a inscrição normal volta.
- O mesmo celular não entra duas vezes (compara os 8 últimos dígitos).
- A trava de 10 é no banco, então não passa nem com duas pessoas entrando juntas.
- No painel, aba **⏳ Espera**: lista na ordem de chegada, botão WhatsApp e, só para o marcelo, "Remover".

## Liberar vaga da lista de espera (link especial)

Fluxo: o admin libera a pessoa da lista de espera e ela se inscreve sozinha, com o Pix, mesmo com as vagas esgotadas.

1. No painel, aba **⏳ Espera**, clique em **Liberar vaga** na pessoa (dá para **desfazer** até ela se inscrever).
2. Clique em **📋 Copiar link especial** e mande para ela, ou use o botão **WhatsApp** da linha, que já leva a mensagem pronta com o link.
3. Ela abre o link, digita o celular e, se foi liberada, aparece o formulário normal com o valor do último lote, a chave Pix e o botão de copiar. Se ainda não foi, ela vê a posição na fila.
4. Depois que ela se inscreve, a linha mostra "já se inscreveu" e a vaga não pode ser usada de novo.

- O mesmo botão "Já está na lista de espera?" aparece na tela de vagas esgotadas do site, sem precisar do link.
- Rode `supabase/lista-espera-liberar.sql` no SQL Editor (também está no `tudo.sql`). Ele reescreve a trava `registrations_guard()`: se rodar de novo o `aviso-pagamento.sql`, rode este arquivo logo depois.
- A liberação só vale com as vagas esgotadas e para o celular que está na lista (compara os 8 últimos dígitos). O valor é o do último lote.

## Inscrição extra feita pelo admin e etiquetas

- No painel, aba de inscrições, o botão **➕ Inscrição extra** cadastra alguém direto, **mesmo com as vagas esgotadas ou encerradas**. Pede nome, sobrenome, WhatsApp, nascimento (18+), e-mail opcional, valor opcional (se vazio usa o valor do lote) e a situação do pagamento: Pendente, Já pago ou Isento (cortesia). Se a pessoa estava na lista de espera, a vaga dela fica marcada como usada.
- Só o admin logado consegue: a trava do banco só abre a exceção para a função `admin_inscrever` chamada por usuário autenticado. Visitante continua barrado.
- **Etiquetas:** o admin cria etiquetas com nome e cor (ex.: "Sem kit") e aplica nas inscrições pelo link **🏷️ etiquetas** embaixo do nome, ou já no cadastro da inscrição extra. Só o marcelo apaga uma etiqueta.
- SQLs, nesta ordem (ou rode o `tudo.sql`): `lista-espera.sql`, `lista-espera-liberar.sql`, `admin-inscricao.sql`, `etiquetas.sql`. O `admin-inscricao.sql` reescreve a trava `registrations_guard()`.

## Filtro das inscrições no painel

Acima da tabela de inscrições há o filtro **Todos / ✅ Pagos / ⏳ Não pagos / 🕒 Em espera**, cada um com a contagem. "Não pagos" são as inscrições com pagamento pendente (isentos ficam só em "Todos"). "Em espera" mostra a lista de espera (a mesma da aba ⏳ Espera) no lugar da tabela. Não precisa de SQL novo.

## Admin aumenta as vagas da lista de espera

Na aba **⏳ Espera** (ou no filtro "Em espera" das inscrições) há o campo **Vagas na lista de espera** (padrão 10), com **Salvar**, **+5** e **+10**. Aumentando o número, a lista reabre sozinha para novas pessoas; diminuindo, ninguém é removido, só fecha para novas entradas. Aceita de 1 a 500. Rode `supabase/lista-espera-limite.sql` no SQL Editor (também está no `tudo.sql`).

## Convite secreto de inscrição

O admin cria um link que só quem recebeu consegue usar, para a pessoa se inscrever **mesmo com as vagas esgotadas ou as inscrições encerradas**.

1. No painel, aba **🔗 Convite**: preencha "Para quem" (opcional), "Quantas pessoas podem usar" (padrão 1) e "Vence em quantos dias" (opcional) e clique em **Criar convite**.
2. Use **Copiar link** ou **WhatsApp** (já vai com a mensagem pronta). O link tem um código longo e aleatório, impossível de adivinhar.
3. Quem abre o link vê o formulário normal com o valor atual e a chave Pix. Convite usado, vencido ou cancelado mostra um aviso.
4. Na lista dá para **Cancelar/Reativar** o convite; só o marcelo **apaga**.

Rode `supabase/convite.sql` no SQL Editor (também está no `tudo.sql`, depois do `admin-inscricao.sql`). Ele reescreve a trava `registrations_guard()`: se rodar de novo `aviso-pagamento.sql`, `lista-espera-liberar.sql` ou `admin-inscricao.sql`, rode o `convite.sql` logo depois. O código do convite nunca fica gravado na inscrição; o banco só registra qual convite foi usado.

## Encerrar a lista de espera

Na aba **⏳ Espera** (ou no filtro "Em espera") há o botão **Encerrar lista de espera** / **Reabrir lista de espera**. Encerrada, ninguém novo entra: o site mostra "A lista de espera foi encerrada pelo organizador". Quem já está na lista continua nela, pode consultar o celular e você ainda pode liberar as vagas. Rode `supabase/lista-espera-encerrar.sql` (também está no `tudo.sql`, depois do `lista-espera-limite.sql`).

## Inscrição cortesia (fora do financeiro)

No **➕ Inscrição extra**, escolha **Pagamento: 🎁 Cortesia**. A inscrição entra na lista (mesmo com as vagas esgotadas) com valor R$ 0 e a marca "🎁 Cortesia", e **não é somada no financeiro**: não vira receita, não aparece como "a receber" e não entra na conta de custo por atleta (o card mostra "(sem N cortesias)"). Há também o filtro **🎁 Cortesias** na lista. Rode `supabase/cortesia.sql` no SQL Editor (também está no `tudo.sql`, depois do `admin-inscricao.sql`); ele só troca a função `admin_inscrever`, não mexe na trava.

**Para quem já está inscrito:** na lista, embaixo do nome, aparece **🎁 tornar cortesia** (ou **↩ tirar cortesia**). Tornar cortesia zera o valor e tira do financeiro (se estava paga, o pagamento é desmarcado e aparece um aviso de reembolso). Tirar cortesia volta para pendente com o valor de antes. Isentos comuns (sóbrio grátis) não mostram o botão. Rode `supabase/cortesia-marcar.sql` (depois do `cortesia.sql`; também está no `tudo.sql`).

## Painel de controle em página separada

O painel agora fica em **`/admin/`** (ex.: `https://SEU-SITE/admin/`), fora da página de inscrição. O link "Acesso Restrito Admin" no rodapé do site leva até lá.

- **Tela de login própria:** usuário + senha, botão de mostrar senha, mensagem clara de senha errada. O login fica salvo: ao reabrir `/admin/` no mesmo aparelho, o painel abre direto (até clicar em **Sair**).
- **Menu lateral** (no celular vira uma barra de abas no topo): Visão geral, Inscrições, Lista de espera, Convites, Financeiro, Idades, Visitas, Controle de inscrições e Galeria.
- **Visão geral (nova):** contagem regressiva para a largada, inscritos/vagas, receita confirmada, valor a receber, % de pagamentos, gráfico de inscrições por dia (7/14/30 dias), situação dos pagamentos, modalidade, últimas inscrições e atalhos. Clicar num card abre a lista já filtrada.
- A página `/admin/` não é indexada pelo Google (`noindex`) e não conta como visita do site.

Não precisa rodar nada no Supabase para isso.

## Página de inscrição para convidados

O link do **🔗 Convite** agora abre uma página só de inscrição: **`/inscricao/?convite=...`**. Ela mostra a data, a concentração e o local, e logo abaixo o formulário com o aviso do convite, sem o resto do site. Links de convite antigos (`/?convite=...` ou `/admin/?convite=...`) também abrem essa página. O link especial da lista de espera continua indo para o site normal.

## Cidade obrigatória no formulário

O formulário de inscrição pede **"Cidade onde mora (obrigatório)"**, logo abaixo do WhatsApp. A cidade aparece no painel embaixo do nome (📍), no backup em Excel (coluna "Cidade") e na Visão geral (card **Cidades**, com as que mais têm inscritos). Rode `supabase/cidade.sql` no SQL Editor (também está no `tudo.sql`). Enquanto o SQL não for rodado, a inscrição continua funcionando normalmente, só que a cidade não fica salva.

## Dashboard dos bares (aba Financeiro)

No fim da aba **Financeiro** há um quadro para cada um dos 6 bares (o 6º pode ser renomeado no ✏️).
Cada quadro mostra garrafas, valor unitário (ou médio, se houver preços diferentes) e o total do bar.
Você lança garrafa, caixa, lata ou outro, com quantidade e valor unitário, e marca o bar como
**pago**. O painel guarda quem marcou e quando. No topo aparecem o total, o que já foi pago, o que
falta pagar, as garrafas e um gráfico por bar (verde = pago, vermelho = a pagar).
No topo do Financeiro, **📄 Gerar relatório completo** baixa um PDF único com saldo, preço unitário, garrafas, caixas e
total de cada bar, todos os gastos, receitas e custo por pessoa. O botão **📄 PDF só dos bares** gera o resumo por bar com a situação, o gráfico, o detalhe
de cada bar e o total pago e a pagar.

Na **caixa**, o valor unitário é o preço de UMA garrafa: o total é caixas × 24 garrafas × valor da
garrafa (dá para trocar o 24 no campo "garr./cx"). As garrafas da caixa entram na contagem de garrafas.

Os bares entram sozinhos no financeiro: cada bar com gasto vira uma despesa automática em
"Cerveja/chopp", paga ou a pagar conforme a marcação do quadro, e conta nos totais, no custo por
atleta, no PDF, na planilha e no backup. Não lance o mesmo gasto à mão, senão conta em dobro (o
painel avisa quando encontra um lançamento manual com nome de bar).

Para ativar, rode `supabase/bares.sql` e depois `supabase/bares-pago.sql` no SQL Editor (podem rodar
de novo sem problema). Qualquer admin lança, renomeia e marca pago; só o marcelo apaga lançamentos.

O aviso "200 vagas preenchidas" não abre mais como popup quando o site carrega.
Ele continua só como seção da página, logo abaixo da contagem regressiva.

## Virada para 2027 (5ª edição)

O site fala da 5ª Corrida (23/12/2027, 18h30), com contagem regressiva e inscrições fechadas. Enquanto
`supabase/temporada-2027.sql` não for rodado, o site mostra "Inscrições 2027 em breve" mesmo que o
painel esteja como aberta. Esse arquivo fecha as inscrições no banco, cancela os convites de 2026,
confere os 18 anos em 23/12/2027 e não apaga nada.

Os dados de 2026 continuam no painel e os PDFs deles (sorteio, idades, bares) seguem saindo como 4ª edição.

Para abrir 2027: baixe o backup, zere as inscrições de 2026 (**Reset inscrições**, senha do marcelo),
revise vagas, lotes, preço e foto do kit, e então coloque as inscrições como abertas no painel. Sem zerar, os
inscritos de 2026 ocupam as vagas. O financeiro, os bares e a lista de espera de 2026 não são apagados
pelo reset. O roteiro mostrado é o de 2026 até o de 2027 ser definido.

## Pré-inscrição 2027 (só para quem está na lista de 2026)

Página `/pre-2027/`: a pessoa digita o WhatsApp com DDD e, se o número estiver na lista de 2026, preenche a
pré-inscrição (sem pagamento). Os dados de 2026 já vêm preenchidos e podem
ser editados; a cidade é obrigatória (botões com as cidades da região ou digitada). Nascimento e e-mail aparecem
mascarados, porque qualquer um pode digitar o número de outra pessoa. O link não aparece no site; é copiado na aba **Inscritos 2027** do painel, que
também mostra a lista, gera PDF e planilha, fecha o link e libera um número novo para quem trocou de celular.

Rode `supabase/pre-inscricao-2027.sql` antes de zerar as inscrições de 2026: ele guarda uma cópia dos números.
Usa tabelas próprias (`lista_2026`, `preinscricoes_2027`) e não altera as inscrições nem as travas. Um número usado
por duas pessoas em 2026 vale para duas. A lista de espera de 2026 não entra.

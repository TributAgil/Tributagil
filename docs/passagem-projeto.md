# TributÁgil: documento de passagem

Atualizado em 10/12/2026. Este arquivo resume o objetivo do projeto, o estado atual, o que deu certo, o que deu errado
e o que falta fazer, para quem for continuar o trabalho.

> Sem segredos: este documento não traz chaves, senhas nem dados de clientes. Os segredos ficam nas variáveis da
> Vercel e no banco (schema `privado`).

---

## 0. Resumo em 6 linhas

1. O TributÁgil analisa documentos de cobrança tributária e calcula prescrição, decadência e prescrição intercorrente.
   A IA lê os documentos; os prazos são calculados por código.
2. A partir da análise, gera peças em Word com o timbre do escritório, acompanha prazos numa carteira com calendário
   e produz um relatório em linguagem simples para o cliente.
3. Está em produção (https://tributagil-woad.vercel.app), com tudo deste ciclo publicado (último deploy: PR #6,
   10/12/2026).
4. Passou por três rodadas de segurança. A última fechou a possibilidade de salvar uma análise sem pagar e o acesso
   ao banco sem login.
5. **Urgente, só o dono pode fazer:** apagar uma chave antiga do Gemini que ficou no histórico público do GitHub e
   tornar o repositório privado.
6. Próximo grande passo: pagamento sozinho (PIX ou cartão), seguindo as regras de segurança já escritas.

---

## 1. Objetivo do projeto

Plataforma para **advogados tributaristas** que atuam com **execução fiscal e cobrança de dívida ativa**. Slogan:
"Da decadência à prescrição, o TributÁgil é a sua solução."

O que ela resolve:
- **Triagem rápida e segura.** Em vez de horas contando prazos em autos de centenas de páginas, o advogado sobe os
  documentos e recebe um parecer com as datas, a fonte de cada uma e o fundamento legal.
- **Primeira peça pronta.** Exceção de pré-executividade ou pedido de revisão, em Word, com o modelo do escritório e
  marcações do que precisa ser conferido.
- **Carteira viva.** O caso que hoje não prescreveu vira peça quando o prazo vencer, com o calendário avisando.
- **Venda para o cliente.** O relatório em linguagem simples mostra quanto da dívida pode cair e a estimativa de
  honorários de sucumbência.

Princípios:
- a IA extrai e o código calcula;
- na dúvida, o sistema bloqueia e explica, em vez de presumir;
- tudo é minuta, e quem revisa e assina é o advogado.

---

## 2. Como funciona (arquitetura)

| Camada | Tecnologia |
|---|---|
| Interface | React + Vite + Tailwind (SPA; as telas mudam por estado, sem rotas de URL) |
| Servidor | Funções da Vercel em `api/*.js` (Node); arquivos com `_` são módulos internos, não endpoints |
| Banco, login e arquivos | Supabase (Postgres com RLS, Auth com hCaptcha, Storage privado) |
| IA | Google Gemini: análise, extração e figuras no `gemini-3.5-flash`; o Lu no `gemini-3.5-flash-lite`; modelo de reserva para sobrecarga |
| E-mail de suporte | Resend (só texto) |
| Erros | Sentry (opcional, por loader) |
| Documentos Word | docx-templates + JSZip; modelos em `templates/pecas/` |

Fluxo principal:
1. **Envio e cobrança:** o usuário envia os documentos (PDF ou imagem, até 12 MB), que vão para a pasta dele no
   Storage. O `/api/gemini` cobra 1 crédito (idempotente, com estorno automático se falhar).
2. **Análise em duas fases:** a IA extrai a tabela de eventos, e o parecer sai pelos módulos CDCT, decadência,
   prescrição, intercorrente e compensação. A intercorrente é recalculada em código e conferida.
3. **Salvamento:** o navegador salva a análise. O banco só aceita se houver crédito cobrado (extrato
   `creditos_cobrancas`).
4. **Peça:** `/api/gerar-peca` lê os documentos de novo (extração estruturada). Os motores em código
   (`api/_motor-*.js`) decidem cada tese, e a peça é renderizada em Word. O editor permite revisar por tópicos,
   montar figuras e salvar versões; o Lu propõe alterações que o advogado aceita ou recusa.
5. **Carteira:** os marcos de prazo são gravados a cada peça gerada ou cálculo, e viram calendário, agenda e avisos
   dentro da plataforma.

---

## 3. Onde está cada coisa

**Endereços**
- Produção: https://tributagil-woad.vercel.app
- Preview do branch de trabalho: https://tributagil-git-claude-affect-731181-luanlucas835-4794s-projects.vercel.app
- Repositório: `TributAgil/Tributagil` (ainda **público**; ver pendências). Branch de trabalho:
  `claude/affectionate-goldberg-v2pf32`. Tudo vai para a main por PR.
- Supabase: projeto `jegowovgiqckhtlrrfxv`. Vercel: projeto `tributagil`.

**Variáveis da Vercel em uso** (valores só no painel)
- `GEMINI_API_KEY`, `GEMINI_MODEL`, `GEMINI_MODEL_LU`, `GEMINI_MODEL_RESERVA`, `GEMINI_TEMPERATURE`
- `SUPABASE_RPC_SEGREDO`: o mesmo valor fica em `privado.segredos` e protege as funções de crédito, estorno e rate
  limit.
- `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`, `VITE_HCAPTCHA_SITEKEY`, `VITE_SENTRY_LOADER_SRC` (públicas)
- `RESEND_API_KEY` (e opcionais de e-mail de contato)
- **Sem uso, podem ser apagadas:** `DATAJUD_API_KEY`, `CRON_SECRET`, `GEMINI_EMBEDDING_MODEL`.

**Documentação**
| Arquivo | O quê |
|---|---|
| `README.md` | Referência técnica completa (estrutura, SQL, decisões) |
| `docs/guia-tributagil-advogados.md` | Tudo o que a plataforma faz, em termos jurídicos |
| `docs/guia-tributagil-linguagem-simples.md` | O mesmo, para leigos, com dicionário |
| `docs/seguranca-checklist.md` | Os 14 ataques comuns: proteção, correções e regras para o pagamento |
| `docs/sql/*.sql` | Todas as migrações de banco, com a data em que foram aplicadas |
| `templates/pecas/REVISAO_JURIDICA.md` | O que a advogada responsável precisa revisar nos textos das peças |

**Arquivos centrais**
| Arquivo | Papel |
|---|---|
| `api/gemini.js` + `api/_motor-tributagil.js` + `api/_motor-prazos.js` | Análise (cobrança, IA, parecer, intercorrente em código) |
| `api/gerar-peca.js` + `api/_motor-peca.js` + `api/_motor-teses-novas.js` | Decisão das teses e geração das peças |
| `api/_pecas-extras.js`, `_replica.js`, `_pecas-processuais.js`, `_feriados.js` | Peças no modelo genérico (réplica, embargos, agravo, reconhecimento) e calendário forense |
| `api/lu-peca.js` | Lu: "Pedir ao Lu" e "Conversar com o Lu" |
| `api/_blindagem-ia.js` | Regras de segurança anexadas a toda instrução da IA |
| `api/_carteira.js` + `src/lib/carteiraModelo.js` + `src/pages/Carteira.jsx` | Marcos de prazo, calendário e filtros |
| `src/lib/relatorioCliente.js` + `src/components/RelatorioCliente.jsx` | Relatório para o cliente |
| `src/pages/ResultadoAnalise.jsx`, `src/components/ModalGerarPeca.jsx`, `src/components/EditorPeca.jsx` | Telas principais |

---

## 4. Estado atual

### Em produção
1. **Conta e créditos:**
   - 3 créditos grátis por conta nova e 1 crédito por análise;
   - estorno automático se a análise falhar;
   - pedido de estorno em até 5 dias;
   - histórico com busca, exportação e exclusão (LGPD).
2. **Análise:** parecer com conclusões, linha do tempo, raciocínio, recomendações e anotações. Downloads em Word,
   texto e PDF.
3. **Peças:**
   - exceção de pré-executividade (prescrição ordinária, decadência e intercorrente);
   - revisão de débito (prescrição e decadência);
   - teses adicionais: ilegitimidade do sócio, nulidade da CDA e cobrança indevida;
   - réplica à manifestação da Fazenda, embargos à execução, agravo de instrumento e pedido de reconhecimento da
     intercorrente;
   - prazos com feriados nacionais e da Justiça Federal e a suspensão de 20/12 a 20/01.
4. **Editor e Lu:**
   - edição por tópicos, figuras localizadas nos documentos e 3 versões salvas;
   - "Pedir ao Lu" (propostas com aceitar ou recusar) e "Conversar com o Lu" (no editor e no resultado, citando
     arquivo e página);
   - limite diário de 1.000.000 de créditos do Lu, equivalentes a US$ 1,00.
5. **Carteira e prazos:**
   - fases do caso;
   - calendário do mês, agenda de 90 dias e avisos dentro da plataforma (sem e-mail);
   - filtros por situação, busca, fase e tese;
   - contador no painel.
6. **Relatório para o cliente:** timbre, linguagem simples, valores informados pelo escritório, honorários do art.
   85, § 3º, do CPC (em escada) e saída em PDF, Word ou texto.
7. **Navegação:** botões "Início" e "Carteira e prazos" no histórico; "Conversar com o Lu" no canto esquerdo.

### Banco (migrações aplicadas)
`consumo_lu`, `pecas_salvas`, `seguranca_rpcs` (fase 1, 25/11), `carteira` e `pecas_extras` (25/11), fase 2
(26/11), remoção das funções de alerta por e-mail (26/11), `seguranca_fase3` e `seguranca_fase3b` (10/12). A tabela
do DataJud foi criada e apagada em 26/11.

### Qualidade
- 474 testes automáticos passando (`npx vitest run --config vitest.pecas.config.js`), incluindo:
  - 34 casos fictícios com gabarito;
  - 8 testes de regressão de segurança.
- CI no GitHub verifica que a chave de administrador do Supabase nunca aparece em `api/`, testa o isolamento entre
  usuários e limpa arquivos órfãos.

### Uso
- Nenhuma análise real em produção desde 26/11/2026.
- O registro de idempotência mostra 15 análises que falharam e foram estornadas até 26/11. As causas não foram
  investigadas; provavelmente sobrecarga do Gemini.

---

## 5. O que deu certo

1. **"A IA lê, o código calcula."** A tese e os prazos são decididos por motores em código, com bloqueio na dúvida.
   Isso deu previsibilidade e permitiu testar contra casos fictícios com gabarito. Ao longo do caminho, os testes
   pegaram erros jurídicos reais (ver o item 7 da próxima seção).
2. **Entregas em ciclos curtos e verificados.** Branch → preview → teste do dono → PR → main, sempre com testes,
   build e conferência visual (computador e celular) antes de subir. Seis PRs publicados sem incidente.
3. **Migrações de banco testadas em produção sem risco.** Cada mudança foi ensaiada numa transação desfeita no fim
   (`begin … rollback`), com ataques simulados, antes de ser aplicada de verdade.
4. **Custo da IA sob controle.** A combinação "C" usa Flash na análise e Flash-Lite no Lu, com créditos calculados
   pelo preço de cada modelo e reserva para sobrecarga.
5. **Avisos dentro da plataforma.** O calendário com agenda substituiu o e-mail, como o dono pediu, e ficou mais
   útil.
6. **Critério conservador nos prazos processuais.** Feriado incerto não é descontado: o prazo calculado nunca passa
   do real e o que falta vira `[CONFIRMAR]`.
7. **Segurança tratada de forma proativa.** Três falhas reais foram encontradas e fechadas antes de qualquer sinal de
   abuso: crédito criado de graça, análise sem pagamento e banco acessível sem login.
8. **Documentação para cada público.** Há guia técnico, guia para leigos, roteiro de vídeo de venda, checklist de
   segurança e este documento.

---

## 6. O que deu errado (e como ficou)

1. **Falha de crédito (fases 1 e 2, 25 e 26/11).** Um usuário logado conseguia chamar as funções de estorno direto
   pela API e ganhar crédito. **Resolvido:** essas funções exigem o segredo do servidor, e as versões antigas foram
   apagadas.
2. **Análise salva sem pagar (10/12).** O navegador gravava a análise direto no banco, então dava para criar uma
   "análise" sem crédito e usar peças e o Lu de graça. **Resolvido:** extrato de cobranças com gatilho no banco.
3. **Banco acessível sem login (10/12).** O papel sem login tinha permissão nas tabelas; o RLS segurava, mas sem
   segunda barreira. A função de rate limit era aberta. **Resolvido:** permissões fechadas e rate limit com segredo.
4. **Chave do Gemini no histórico de um repositório público. PENDENTE.** O commit `6859236` (27/08/2026) versionou
   um `tributagil/.env` com `VITE_GEMINI_API_KEY`. Precisa apagar a chave no Google e tornar o repositório privado.
   A sessão do Claude não consegue alterar a visibilidade (o acesso ao GitHub bloqueia mudanças de configuração).
5. **Endpoints esquecidos.** O chat antigo do Lu (`/api/lu` e `/api/indexar-caso`) saiu das telas, mas ficou no ar
   gastando IA. **Resolvido:** removido em 10/12.
6. **Recursos que não serviam ao dono:**
   - aviso de prazo por e-mail (cron diário): substituído pelo calendário dentro da plataforma;
   - acompanhamento pelo DataJud (CNJ): a API foi integrada e testada, mas é lenta (30 a 50 s por consulta) e
     recusa por sobrecarga (429). Foi cancelado a pedido e desfeito no código, no banco e na rede.

   Lição: validar a necessidade e a fonte de dados antes de construir.
7. **Erro jurídico pego nos testes.** A primeira versão da réplica listava como prescrito um período que já tinha
   sido interrompido pelo ajuizamento. **Resolvido:** a réplica só usa créditos com prescrição consumada.
8. **Ajustes de tela apontados pelo dono:**
   - o botão do Lu desabilitado confundia;
   - o chat existia só no editor da peça;
   - o "Conversar com o Lu" cobria o botão de ajuda;
   - grades sobravam na tela do celular.

   Todos foram corrigidos.
9. **Limitações do ambiente de desenvolvimento:**
   - o proxy da sessão não alcança as URLs da Vercel (testes de tela feitos com ambiente local simulado);
   - não permite alterar configurações do GitHub;
   - um reinício do container apagou as dependências;
   - o `vitest` não está no `package.json`;
   - o ESLint do projeto está quebrado (erro na configuração, anterior a este ciclo).

---

## 7. Pendências

### A. Ações do dono (urgentes)
1. **Apagar a chave antiga do Gemini** no Google AI Studio ou no Google Cloud. Se a chave atual for a mesma, criar
   uma nova e cadastrá-la na Vercel como **Sensitive** (hoje `GEMINI_API_KEY` está como "Encrypted").
2. **Tornar o repositório privado:** GitHub → Settings → Danger Zone → Change visibility.
3. **Supabase → Authentication:**
   - desligar "Allow new users to sign up", enquanto as contas forem criadas pela administração;
   - ligar Captcha (hCaptcha);
   - ligar a proteção contra senhas vazadas;
   - definir a senha mínima em 8 caracteres.
4. **Vercel:** apagar as variáveis sem uso (`DATAJUD_API_KEY`, `CRON_SECRET`).
5. **Revisão jurídica** das minutas novas (`templates/pecas/REVISAO_JURIDICA.md`). Pontos principais:
   - contagem padrão dos embargos (dias corridos ou úteis);
   - a frase sobre honorários no relatório.
6. **Testar uma análise real em produção.** É a primeira depois da regra de cobrança. Se uma análise paga não
   aparecer no histórico, a causa é essa regra; os registros da Vercel mostram o motivo.

### B. Próximos desenvolvimentos (ordem sugerida)
1. **Pagamento sozinho (PIX ou cartão):** decidir a empresa (Mercado Pago, Asaas ou Stripe) e o modelo (pacotes,
   assinatura ou os dois). Seguir "Regras para o pagamento" em `docs/seguranca-checklist.md`: preço só no servidor,
   crédito só pelo webhook assinado, um pagamento credita uma vez.
2. **Autos completos:** aceitar PDFs grandes do PJe (hoje o limite é 12 MB) e localizar CDA, citação e despachos
   automaticamente.
3. **Escritório com vários usuários:** sócio, associado e estagiário, com casos atribuídos e revisão antes do
   protocolo.
4. **Base de jurisprudência viva:** data da última atualização e alerta de tema novo do STJ ou do STF.
5. **Valores do relatório para o cliente gravados no banco.** Hoje ficam só no navegador de quem digitou.
6. **Investigar as falhas de análise** registradas até 26/11.

### C. Dívida técnica
- Pôr `vitest` (3.2.4) nas `devDependencies` e arrumar a configuração do ESLint.
- Resquícios do chat antigo no banco, sem uso:
  - tabelas `documento_chunks` e `legislacao_chunks`;
  - colunas `documentos_caso.indexado` e `analises.perguntas_lu_disponiveis`;
  - coluna `marcos_prazo.alertado_em`.

  Podem ser apagados num momento calmo, junto com a seção correspondente do README.
- O README é longo e mistura histórico com referência. Vale separar o histórico das decisões num arquivo próprio.

---

## 8. Como trabalhar no projeto

**Comandos**
```bash
yarn install                       # dependências (yarn.lock)
npm install --no-save vitest@3.2.4 # o vitest não está no package.json (ver dívida técnica)
npx vitest run --config vitest.pecas.config.js   # todos os testes
npx vite build                     # build
node scripts/checar-sem-service-role-em-api.mjs  # verificação de CI
```

**Regras do projeto**
- Nunca usar a chave de administrador do Supabase em `api/`. O servidor lê o banco com o token do próprio usuário,
  e o CI bloqueia.
- Nada secreto em variável `VITE_`, porque elas vão para o navegador.
- Toda instrução nova para a IA passa por `comBlindagem()` (há teste).
- Os textos das peças não usam travessão (regra J01). O que o sistema não sabe vira `[PREENCHER]` ou `[CONFIRMAR]`.
- Prazos e teses são decididos em código, nunca pela IA.
- Mudança no banco:
  1. escrever o SQL em `docs/sql/`;
  2. ensaiar numa transação desfeita no fim;
  3. aplicar;
  4. anotar a data no arquivo.

  Mudança que depende de código novo vai em duas fases (antes e depois do deploy).
- Deploy: branch de trabalho → preview → teste do dono → PR → main, só com autorização do dono.

---

## 9. Histórico de entregas

| PR | Data | Conteúdo |
|---|---|---|
| #1 | 31/08/2026 | Créditos de análise, histórico versionado, antifraude e estorno por erro |
| #2 | 30/10/2026 | Editor da peça com o Lu (tópicos, figuras, peça salva, Pedir ao Lu e Conversar) |
| #3 | 30/10/2026 | Créditos do Lu: 1.000.000 por dia = US$ 1,00 |
| #4 | 26/11/2026 | Segurança das funções de crédito, modelos por uso, carteira com calendário, réplica, novas teses e peças, relatório para o cliente |
| #5 | 26/11/2026 | Feriados no cálculo dos prazos processuais |
| #6 | 10/12/2026 | Revisão dos 14 ataques comuns, remoção do chat antigo e guias do TributÁgil |

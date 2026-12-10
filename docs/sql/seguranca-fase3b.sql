-- docs/sql/seguranca-fase3b.sql
--
-- Segunda parte de docs/sql/seguranca-fase3.sql. Rodar SÓ DEPOIS que o código com o rate limit pelo segredo
-- (api/_ratelimit.js manda p_segredo) e sem o chat antigo do Lu (api/lu.js e api/indexar-caso.js removidos) estiver
-- em produção.
--
-- 1. Fecha a assinatura antiga de rate_limit_checar (sem segredo) para quem chama de fora; ela continua existindo
--    porque a nova (com segredo) a usa por dentro.
-- 2. Fecha as funções que ficaram sem uso: as do chat antigo do Lu (busca por trechos e cota de perguntas), a de salvar
--    análise versionada (o navegador grava direto, com a cobrança conferida pelo gatilho) e a de dados do advogado
--    (substituída pelo cadastro do escritório).
--
-- É idempotente. APLICADO em produção em 10/12/2026 (migration seguranca_fase3b), logo depois do deploy do PR #6.

begin;

revoke execute on function public.rate_limit_checar(text, integer, integer) from public, anon, authenticated;

revoke execute on function public.buscar_documento_chunks(uuid, vector, integer) from public, anon, authenticated;
revoke execute on function public.inserir_documento_chunks_lote(uuid, text, text, jsonb) from public, anon, authenticated;
revoke execute on function public.decrementar_pergunta_lu(uuid) from public, anon, authenticated;
revoke execute on function public.buscar_legislacao_chunks(vector, integer) from public, anon, authenticated;
revoke execute on function public.salvar_analise_versionada(uuid, text, text, jsonb, jsonb) from public, anon, authenticated;
revoke execute on function public.atualizar_dados_advogado(text, text) from public, anon, authenticated;

commit;

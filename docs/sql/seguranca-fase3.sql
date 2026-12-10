-- docs/sql/seguranca-fase3.sql
--
-- Reforço de segurança de 10/12/2026 (revisão dos 14 ataques comuns em sistemas feitos com IA; ver
-- docs/seguranca-checklist.md). Compatível com o código que já está em produção: pode ser aplicado antes do deploy.
--
-- 1. "Abrir teu banco de dados": o papel anon (sem login) perde acesso a todas as tabelas; ninguém tem TRUNCATE,
--    TRIGGER ou REFERENCES; tabelas que só o servidor ou as RPCs escrevem perdem INSERT/UPDATE/DELETE direto.
-- 2. "Premium sem pagar": o navegador só consegue salvar uma análise se houver um crédito COBRADO pelo servidor e
--    ainda não usado (extrato creditos_cobrancas, alimentado por consumir_credito; estornos anulam a cobrança).
--    Antes, qualquer usuário logado podia inserir uma "análise" sem pagar e, a partir dela, gerar peças e usar o Lu.
-- 3. "Mudar o preço" / "Comprar -1": as colunas que o navegador pode gravar em `analises` ficam limitadas (não dá
--    para mexer em perguntas_lu_disponiveis, created_at, id).
-- 4. Rate limit: nova assinatura de rate_limit_checar com o segredo do servidor (o anon chamava a função direto e
--    podia "envenenar" o limite de outra pessoa). A assinatura antiga é fechada na fase 3b, depois do deploy.
--
-- É idempotente. APLICADO em produção em 10/12/2026 (migration seguranca_fase3).

begin;

-- ---- 1. Permissões das tabelas ---------------------------------------------------------------------------------
do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('revoke all on public.%I from anon', t.tablename);
    execute format('revoke truncate, trigger, references on public.%I from authenticated', t.tablename);
  end loop;
end $$;

-- só o servidor/RPCs escrevem
revoke insert, update, delete on public.perfis, public.consumo_lu, public.idempotencia_analises,
  public.rate_limit_baldes, public.pecas_versoes, public.documento_chunks, public.legislacao_chunks
  from authenticated;
revoke select on public.idempotencia_analises, public.rate_limit_baldes from authenticated;
revoke update, delete on public.documentos_caso from authenticated;
revoke delete on public.casos from authenticated;

-- análises: o navegador cria (com cobrança, abaixo), anota e apaga; nada além disso
revoke insert, update on public.analises from authenticated;
grant insert (user_id, caso_id, versao, titulo, resumo, payload, resultado) on public.analises to authenticated;
grant update (observacoes, observacoes_em) on public.analises to authenticated;

-- funções: nada executável sem login, exceto o rate limit (protegido pelo segredo)
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as assinatura from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.prokind = 'f'
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
       and p.proname <> 'rate_limit_checar'
  loop
    execute format('revoke execute on function %s from anon, public', f.assinatura);
  end loop;
end $$;

-- ---- 2. Extrato de cobranças: 1 crédito cobrado = 1 análise salva -----------------------------------------------
create table if not exists public.creditos_cobrancas (
  id           bigint generated always as identity primary key,
  user_id      uuid not null references auth.users(id) on delete cascade,
  criada_em    timestamptz not null default now(),
  usada_em     timestamptz,
  analise_id   uuid,            -- sem FK de propósito: apagar a análise NÃO devolve a cobrança
  estornada_em timestamptz
);
create index if not exists creditos_cobrancas_livres_idx on public.creditos_cobrancas (user_id, criada_em)
  where usada_em is null and estornada_em is null;
alter table public.creditos_cobrancas enable row level security;
drop policy if exists "creditos_cobrancas: leitura própria" on public.creditos_cobrancas;
create policy "creditos_cobrancas: leitura própria" on public.creditos_cobrancas for select to authenticated
  using (auth.uid() = user_id);
revoke all on public.creditos_cobrancas from anon;
revoke insert, update, delete, truncate, trigger, references on public.creditos_cobrancas from authenticated;

-- consumir_credito: igual a antes + registra a cobrança
create or replace function public.consumir_credito()
returns table (creditos_restantes integer, plano text)
language plpgsql security definer set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_perfil  public.perfis%rowtype;
begin
  if v_user_id is null then raise exception 'NAO_AUTENTICADO'; end if;
  select * into v_perfil from public.perfis where id = v_user_id for update;
  if not found then raise exception 'PERFIL_NAO_ENCONTRADO'; end if;
  if (v_perfil.creditos_bonus + v_perfil.creditos_disponiveis) <= 0 then raise exception 'SEM_CREDITOS'; end if;
  if v_perfil.creditos_bonus > 0 then
    update public.perfis set creditos_bonus = creditos_bonus - 1, updated_at = now() where id = v_user_id;
  else
    update public.perfis set creditos_disponiveis = creditos_disponiveis - 1, updated_at = now() where id = v_user_id;
  end if;
  insert into public.creditos_cobrancas (user_id) values (v_user_id);
  select * into v_perfil from public.perfis where id = v_user_id;
  return query select (v_perfil.creditos_disponiveis + v_perfil.creditos_bonus), v_perfil.plano;
end;
$$;

-- anula a cobrança livre mais recente de um usuário (chamada pelos estornos)
create or replace function public.anular_cobranca_livre(p_user uuid)
returns void
language sql security definer set search_path = public
as $$
  update public.creditos_cobrancas set estornada_em = now()
   where id = (select id from public.creditos_cobrancas
                where user_id = p_user and usada_em is null and estornada_em is null
                order by criada_em desc limit 1);
$$;
revoke execute on function public.anular_cobranca_livre(uuid) from public, anon, authenticated;

create or replace function public.idempotencia_falhar_e_estornar(p_chave text, p_segredo text)
returns table (estornado boolean)
language plpgsql security definer set search_path = public
as $$
declare
  v_user   uuid := auth.uid();
  v_chave  text := left(coalesce(p_chave, ''), 200);
  v_linhas integer;
begin
  if not privado.servidor_autorizado(p_segredo) then raise exception 'NAO_AUTORIZADO'; end if;
  if v_user is null then raise exception 'NAO_AUTENTICADO'; end if;
  update public.idempotencia_analises set status = 'falhou'
   where chave = v_chave and usuario_id = v_user and status = 'debitado';
  get diagnostics v_linhas = row_count;
  if v_linhas = 0 then return query select false; return; end if;
  update public.perfis set creditos_bonus = creditos_bonus + 1, updated_at = now() where id = v_user;
  perform public.anular_cobranca_livre(v_user);
  return query select true;
end;
$$;

create or replace function public.idempotencia_estornar_presos(p_limite_minutos integer default 10)
returns table (chave text, usuario_id uuid)
language plpgsql security definer set search_path = public
as $$
declare
  r record;
begin
  for r in
    update public.idempotencia_analises i set status = 'falhou'
     where i.status = 'debitado'
       and i.debitado_em < clock_timestamp() - (greatest(coalesce(p_limite_minutos, 10), 1) || ' minutes')::interval
    returning i.chave, i.usuario_id
  loop
    update public.perfis set creditos_bonus = creditos_bonus + 1, updated_at = now() where id = r.usuario_id;
    perform public.anular_cobranca_livre(r.usuario_id);
    chave := r.chave;
    usuario_id := r.usuario_id;
    return next;
  end loop;
end;
$$;
revoke execute on function public.idempotencia_estornar_presos(integer) from public, anon, authenticated;

-- toda análise criada por um usuário (API do Supabase) consome uma cobrança livre; o servidor (service_role) e o
-- SQL do painel não passam por aqui
create or replace function public.exigir_cobranca_analise()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_papel text := coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '');
  v_id    bigint;
begin
  if v_papel not in ('anon', 'authenticated') then return new; end if;
  if auth.uid() is null or new.user_id is distinct from auth.uid() then
    raise exception 'NAO_AUTORIZADO' using errcode = '42501';
  end if;
  select id into v_id from public.creditos_cobrancas
   where user_id = auth.uid() and usada_em is null and estornada_em is null
   order by criada_em limit 1
   for update skip locked;
  if v_id is null then
    raise exception 'ANALISE_SEM_CREDITO: a análise só é salva depois de um crédito cobrado pelo servidor'
      using errcode = '42501';
  end if;
  update public.creditos_cobrancas set usada_em = now(), analise_id = new.id where id = v_id;
  return new;
end;
$$;
revoke execute on function public.exigir_cobranca_analise() from public, anon, authenticated;
drop trigger if exists analises_exige_cobranca on public.analises;
create trigger analises_exige_cobranca before insert on public.analises
  for each row execute function public.exigir_cobranca_analise();

-- ---- 3. Rate limit com o segredo do servidor ---------------------------------------------------------------------
create or replace function public.rate_limit_checar(p_chave text, p_limite integer, p_janela_ms integer, p_segredo text)
returns table (ok boolean, retry_ms bigint)
language plpgsql security definer set search_path = public
as $$
begin
  if not privado.servidor_autorizado(p_segredo) then raise exception 'NAO_AUTORIZADO'; end if;
  return query select * from public.rate_limit_checar(p_chave, p_limite, p_janela_ms);
end;
$$;
grant execute on function public.rate_limit_checar(text, integer, integer, text) to anon, authenticated;

commit;

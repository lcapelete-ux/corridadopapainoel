-- Registro de tentativas de inscrição que FALHARAM (para o admin chamar a pessoa no WhatsApp).
-- Pode rodar de novo sem problema. Não depende dos outros arquivos.

create table if not exists public.registration_attempts (
  id         bigint generated always as identity primary key,
  criado_em  timestamptz not null default now(),
  nome       text,
  telefone   text,
  etapa      text,     -- 'comprovante' (seguiu sem ele) ou 'inscricao' (não foi gravada)
  erro       text,
  navegador  text
);
alter table public.registration_attempts enable row level security;

drop policy if exists "admin le tentativas" on public.registration_attempts;
create policy "admin le tentativas" on public.registration_attempts
  for select to authenticated using (true);

drop policy if exists "marcelo apaga tentativas" on public.registration_attempts;
create policy "marcelo apaga tentativas" on public.registration_attempts
  for delete to authenticated using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');

-- O site chama esta função quando algo dá errado (o público não lê nada da tabela).
create or replace function public.registrar_tentativa(
  p_nome text, p_telefone text, p_etapa text, p_erro text, p_navegador text default null)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  insert into public.registration_attempts (nome, telefone, etapa, erro, navegador)
  values (left(coalesce(p_nome, ''), 120),
          left(regexp_replace(coalesce(p_telefone, ''), '\D', '', 'g'), 20),
          left(coalesce(p_etapa, ''), 40),
          left(coalesce(p_erro, ''), 500),
          left(coalesce(p_navegador, ''), 200));
end $$;
revoke all on function public.registrar_tentativa(text, text, text, text, text) from public;
grant execute on function public.registrar_tentativa(text, text, text, text, text) to anon, authenticated;

-- Aceita também 'image/jpg' e 'image/heif' e fotos de até 10 MB na pasta de comprovantes.
update storage.buckets
   set file_size_limit = 10485760,
       allowed_mime_types = array['image/jpeg','image/jpg','image/png','image/webp','image/heic','image/heif','application/pdf']
 where id = 'comprovantes';

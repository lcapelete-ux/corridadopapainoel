-- Bares: tipo "garrafa" nos lançamentos e marcação de PAGO por bar.
-- Rode DEPOIS do bares.sql (ou rode o tudo.sql inteiro). Pode rodar de novo sem problema.

alter table public.bar_lancamentos drop constraint if exists bar_lancamentos_tipo_check;
alter table public.bar_lancamentos add constraint bar_lancamentos_tipo_check
  check (tipo in ('garrafa','caixa','lata','outro'));

alter table public.bares add column if not exists pago boolean not null default false;
alter table public.bares add column if not exists pago_em timestamptz;
alter table public.bares add column if not exists pago_por text;

-- Preenche data e quem marcou como pago automaticamente.
create or replace function public.bares_pago_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if new.pago is distinct from old.pago then
    if new.pago then new.pago_em := now(); new.pago_por := coalesce(auth.jwt() ->> 'email', 'sql');
    else new.pago_em := null; new.pago_por := null; end if;
  else
    new.pago_em := old.pago_em; new.pago_por := old.pago_por;
  end if;
  return new;
end $$;
drop trigger if exists bares_pago_guard on public.bares;
create trigger bares_pago_guard before update on public.bares
  for each row execute function public.bares_pago_guard();

grant update (nome, pago) on public.bares to authenticated;
notify pgrst, 'reload schema';

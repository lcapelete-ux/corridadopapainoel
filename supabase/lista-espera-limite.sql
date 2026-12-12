-- Admin escolhe quantas vagas tem a lista de espera (padrão 10). Pode rodar de novo sem problema.
-- Rode DEPOIS do lista-espera.sql (ou rode o tudo.sql inteiro).

create table if not exists public.waitlist_config (
  id     int primary key check (id = 1),
  limite int not null default 10 check (limite between 1 and 500)
);
insert into public.waitlist_config (id, limite) values (1, 10) on conflict (id) do nothing;

alter table public.waitlist_config enable row level security;
revoke all on public.waitlist_config from anon, authenticated;
grant select, insert, update on public.waitlist_config to authenticated;
drop policy if exists "admin le limite espera" on public.waitlist_config;
create policy "admin le limite espera" on public.waitlist_config for select to authenticated using (true);
drop policy if exists "admin cria limite espera" on public.waitlist_config;
create policy "admin cria limite espera" on public.waitlist_config for insert to authenticated with check (id = 1);
drop policy if exists "admin muda limite espera" on public.waitlist_config;
create policy "admin muda limite espera" on public.waitlist_config for update to authenticated using (id = 1) with check (id = 1);

-- A função que o resto do sistema usa passa a ler o número escolhido pelo admin.
create or replace function public.lista_espera_limite() returns int
language sql stable security definer set search_path = public as $$
  select coalesce((select limite from public.waitlist_config where id = 1), 10)
$$;
revoke all on function public.lista_espera_limite() from public;
grant execute on function public.lista_espera_limite() to anon, authenticated;

notify pgrst, 'reload schema';

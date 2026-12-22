-- Consumo nos bares do percurso: o que cada bar serviu (caixa, lata ou outro),
-- quantidade e valor unitário. Pode rodar de novo sem problema.
-- Quem vê e lança: usuários logados no painel. Só o marcelo apaga lançamentos.

create table if not exists public.bares (
  id     int  primary key check (id between 1 and 12),
  nome   text not null check (char_length(btrim(nome)) between 1 and 60),
  ordem  int  not null default 0
);
insert into public.bares (id, nome, ordem) values
  (1, 'Bar do Denilson', 1), (2, 'Bar Alvorada', 2), (3, 'Bar do Amauri', 3),
  (4, 'Bar Bela Vista', 4), (5, 'Braca''s Beer', 5), (6, '6º bar', 6)
on conflict (id) do nothing;

create table if not exists public.bar_lancamentos (
  id               bigint generated always as identity primary key,
  bar_id           int     not null references public.bares(id) on delete cascade,
  tipo             text    not null check (tipo in ('caixa','lata','outro')),
  descricao        text    check (descricao is null or char_length(descricao) <= 80),
  quantidade       numeric(10,2) not null check (quantidade > 0 and quantidade < 100000),
  valor_unit       numeric(10,2) not null check (valor_unit >= 0 and valor_unit < 1000000),
  latas_por_caixa  int     check (latas_por_caixa is null or latas_por_caixa between 1 and 100),
  criado_por       text    default (auth.jwt() ->> 'email'),
  criado_em        timestamptz not null default now()
);

alter table public.bares enable row level security;
alter table public.bar_lancamentos enable row level security;

drop policy if exists "admin le bares" on public.bares;
create policy "admin le bares" on public.bares for select to authenticated using (true);
drop policy if exists "admin renomeia bares" on public.bares;
create policy "admin renomeia bares" on public.bares for update to authenticated using (true) with check (true);

drop policy if exists "admin le consumo" on public.bar_lancamentos;
create policy "admin le consumo" on public.bar_lancamentos for select to authenticated using (true);
drop policy if exists "admin lanca consumo" on public.bar_lancamentos;
create policy "admin lanca consumo" on public.bar_lancamentos for insert to authenticated with check (true);
drop policy if exists "marcelo apaga consumo" on public.bar_lancamentos;
create policy "marcelo apaga consumo" on public.bar_lancamentos for delete to authenticated
  using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');

revoke all on public.bares, public.bar_lancamentos from anon;
grant select, update (nome) on public.bares to authenticated;
grant select, insert, delete on public.bar_lancamentos to authenticated;
notify pgrst, 'reload schema';

-- Etiquetas para as inscrições (ex.: "Sem kit", "Cortesia", "Staff"). O admin cria e aplica pelo painel.
-- Pode rodar de novo sem problema. Rode junto com os outros ou depois (não depende do admin-inscricao.sql).

create table if not exists public.etiquetas (
  id         bigint generated always as identity primary key,
  nome       text not null check (char_length(btrim(nome)) between 1 and 30),
  cor        text not null default '#6b7280' check (cor ~ '^#[0-9a-fA-F]{6}$'),
  criada_por text,
  criada_em  timestamptz not null default now()
);
create unique index if not exists etiquetas_nome_uniq on public.etiquetas (lower(btrim(nome)));

create table if not exists public.inscricao_etiquetas (
  inscricao_id bigint not null references public.registrations(id) on delete cascade,
  etiqueta_id  bigint not null references public.etiquetas(id) on delete cascade,
  primary key (inscricao_id, etiqueta_id)
);

alter table public.etiquetas enable row level security;
alter table public.inscricao_etiquetas enable row level security;
revoke all on public.etiquetas, public.inscricao_etiquetas from anon, authenticated;
grant select, insert, delete on public.etiquetas to authenticated;
grant select, insert, delete on public.inscricao_etiquetas to authenticated;

drop policy if exists "admin le etiquetas" on public.etiquetas;
create policy "admin le etiquetas" on public.etiquetas for select to authenticated using (true);
drop policy if exists "admin cria etiquetas" on public.etiquetas;
create policy "admin cria etiquetas" on public.etiquetas for insert to authenticated with check (true);
drop policy if exists "marcelo apaga etiquetas" on public.etiquetas;
create policy "marcelo apaga etiquetas" on public.etiquetas
  for delete to authenticated using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');

drop policy if exists "admin le etiquetas das inscricoes" on public.inscricao_etiquetas;
create policy "admin le etiquetas das inscricoes" on public.inscricao_etiquetas for select to authenticated using (true);
drop policy if exists "admin poe etiqueta" on public.inscricao_etiquetas;
create policy "admin poe etiqueta" on public.inscricao_etiquetas for insert to authenticated with check (true);
drop policy if exists "admin tira etiqueta" on public.inscricao_etiquetas;
create policy "admin tira etiqueta" on public.inscricao_etiquetas for delete to authenticated using (true);

-- Preenche o autor da etiqueta com o e-mail de quem está logado.
create or replace function public.etiquetas_autor() returns trigger
language plpgsql security definer set search_path = public as $$
begin new.criada_por := coalesce(auth.jwt() ->> 'email', 'sql'); return new; end $$;
revoke all on function public.etiquetas_autor() from public, anon, authenticated;
drop trigger if exists etiquetas_autor on public.etiquetas;
create trigger etiquetas_autor before insert on public.etiquetas
  for each row execute function public.etiquetas_autor();

notify pgrst, 'reload schema';

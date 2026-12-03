-- Lista de espera: depois que as vagas esgotam, abre 10 vagas de espera (só nome e telefone).
-- Preencheu as 10, encerra de vez. Pode rodar de novo sem problema.
-- Só funciona quando inscricoes_status() diz que o motivo é "limite" (vagas esgotadas).

create table if not exists public.waitlist (
  id         bigint generated always as identity primary key,
  name       text not null check (char_length(btrim(name)) between 2 and 80),
  phone      text not null check (phone ~ '^[0-9]{10,15}$'),
  created_at timestamptz not null default now()
);
create unique index if not exists waitlist_phone8_uniq on public.waitlist (right(phone, 8));

alter table public.waitlist enable row level security;
revoke all on public.waitlist from anon, authenticated;
grant select, delete on public.waitlist to authenticated;

drop policy if exists "admin le espera" on public.waitlist;
create policy "admin le espera" on public.waitlist
  for select to authenticated using (true);
drop policy if exists "marcelo apaga espera" on public.waitlist;
create policy "marcelo apaga espera" on public.waitlist
  for delete to authenticated using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');

-- Quantidade de vagas de espera (muda aqui se um dia quiser outro número).
create or replace function public.lista_espera_limite() returns int
language sql immutable as $$ select 10 $$;

-- Situação pública: aberta só quando as inscrições esgotaram e ainda há vaga de espera.
create or replace function public.lista_espera_status()
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare n int; lim int := public.lista_espera_limite(); esgotou boolean;
begin
  select count(*) into n from public.waitlist;
  esgotou := coalesce(public.inscricoes_status() ->> 'motivo', '') = 'limite';
  return jsonb_build_object(
    'esgotou', esgotou,
    'aberta', esgotou and n < lim,
    'total', n, 'limite', lim, 'restam', greatest(lim - n, 0));
end $$;
revoke all on function public.lista_espera_status() from public;
grant execute on function public.lista_espera_status() to anon, authenticated;

-- Entrar na lista de espera.
create or replace function public.entrar_lista_espera(p_name text, p_phone text)
returns jsonb language plpgsql security definer set search_path = public
as $$
declare nm text := btrim(coalesce(p_name, '')); ph text := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');
        lim int := public.lista_espera_limite(); n int; pos int; ja bigint;
begin
  if char_length(nm) < 2 or char_length(nm) > 80 then
    raise exception 'Informe seu nome.';
  end if;
  if ph !~ '^[0-9]{10,15}$' then
    raise exception 'Informe o celular com DDD.';
  end if;
  if coalesce(public.inscricoes_status() ->> 'motivo', '') <> 'limite' then
    raise exception 'A lista de espera só abre quando as vagas esgotam.';
  end if;

  perform pg_advisory_xact_lock(7710001);  -- evita passar de 10 se duas pessoas entrarem juntas

  select id into ja from public.waitlist where right(phone, 8) = right(ph, 8);
  if ja is not null then
    select count(*) into pos from public.waitlist where id <= ja;
    return jsonb_build_object('ok', true, 'ja_estava', true, 'posicao', pos);
  end if;

  select count(*) into n from public.waitlist;
  if n >= lim then
    raise exception 'Lista de espera encerrada.';
  end if;

  insert into public.waitlist (name, phone) values (nm, ph);
  return jsonb_build_object('ok', true, 'ja_estava', false, 'posicao', n + 1, 'restam', lim - n - 1);
end $$;
revoke all on function public.entrar_lista_espera(text, text) from public;
grant execute on function public.entrar_lista_espera(text, text) to anon, authenticated;

notify pgrst, 'reload schema';

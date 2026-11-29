-- Proteção contra apagar inscrições por engano (pode rodar quantas vezes quiser).
-- 1) Lixeira: toda inscrição apagada é guardada aqui antes.
create table if not exists public.registrations_lixeira (
  id bigint generated always as identity primary key,
  apagado_em timestamptz not null default now(),
  apagado_por text,
  inscricao_id bigint,
  dados jsonb not null
);
alter table public.registrations_lixeira enable row level security;
drop policy if exists "marcelo ve lixeira" on public.registrations_lixeira;
create policy "marcelo ve lixeira" on public.registrations_lixeira
  for select to authenticated using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');
revoke insert, update, delete on public.registrations_lixeira from anon, authenticated;

-- 2) Gatilho: guarda na lixeira e barra apagão sem a senha.
create or replace function public.registrations_delete_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare n int;
begin
  select count(*) into n from velhas;
  if n > 3 and coalesce(current_setting('corrida.reset_ok', true), '') <> 'sim' then
    raise exception 'Apagar várias inscrições de uma vez exige a senha do marcelo (botão Reset do painel).' using errcode = '42501';
  end if;
  insert into public.registrations_lixeira (apagado_por, inscricao_id, dados)
  select coalesce(auth.jwt() ->> 'email', 'sql'), v.id, to_jsonb(v) from velhas v;
  return null;
end $$;
revoke execute on function public.registrations_delete_guard() from public, anon, authenticated;
drop trigger if exists registrations_delete_guard on public.registrations;
create trigger registrations_delete_guard after delete on public.registrations
  referencing old table as velhas for each statement execute function public.registrations_delete_guard();

-- 3) Zerar inscrições: só o marcelo, conferindo a senha dele no próprio banco.
create or replace function public.zerar_inscricoes(p_senha text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare ok boolean; n int;
begin
  if coalesce(auth.jwt() ->> 'email', '') <> 'marcelo@corridanoel.com' then
    raise exception 'Só o marcelo pode zerar as inscrições.' using errcode = '42501';
  end if;
  select u.encrypted_password = extensions.crypt(coalesce(p_senha, ''), u.encrypted_password) into ok
    from auth.users u where u.email = 'marcelo@corridanoel.com';
  if not coalesce(ok, false) then
    perform pg_sleep(1);
    raise exception 'Senha incorreta.' using errcode = '28P01';
  end if;
  perform set_config('corrida.reset_ok', 'sim', true);
  delete from public.registrations where id > 0;
  get diagnostics n = row_count;
  perform set_config('corrida.reset_ok', '', true);
  return jsonb_build_object('apagadas', n);
end $$;
revoke execute on function public.zerar_inscricoes(text) from public, anon;
grant execute on function public.zerar_inscricoes(text) to authenticated;

-- Para recuperar o que está na lixeira (rode só se precisar, as 3 linhas juntas):
-- alter table public.registrations disable trigger user;
-- insert into public.registrations overriding system value select (jsonb_populate_record(null::public.registrations, dados)).* from (select distinct on (inscricao_id) dados, inscricao_id from public.registrations_lixeira where inscricao_id not in (select id from public.registrations) order by inscricao_id, apagado_em desc) x;
-- alter table public.registrations enable trigger user;

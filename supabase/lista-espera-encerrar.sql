-- O admin pode ENCERRAR a lista de espera (e reabrir depois) pelo painel.
-- Rode DEPOIS de lista-espera.sql e lista-espera-limite.sql (ou rode o tudo.sql inteiro).
-- Pode rodar de novo sem problema.

alter table public.waitlist_config add column if not exists encerrada boolean not null default false;

create or replace function public.lista_espera_status()
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare n int; lim int := public.lista_espera_limite(); esgotou boolean; enc boolean;
begin
  select count(*) into n from public.waitlist;
  select coalesce(encerrada, false) into enc from public.waitlist_config where id = 1;
  enc := coalesce(enc, false);
  esgotou := coalesce(public.inscricoes_status() ->> 'motivo', '') = 'limite';
  return jsonb_build_object(
    'esgotou', esgotou,
    'aberta', esgotou and n < lim and not enc, 'encerrada', enc,
    'total', n, 'limite', lim, 'restam', greatest(lim - n, 0));
end $$;
revoke all on function public.lista_espera_status() from public;
grant execute on function public.lista_espera_status() to anon, authenticated;

create or replace function public.entrar_lista_espera(p_name text, p_phone text)
returns jsonb language plpgsql security definer set search_path = public
as $$
declare nm text := btrim(coalesce(p_name, '')); ph text := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');
        lim int := public.lista_espera_limite(); n int; pos int; ja bigint; enc boolean;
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

  select coalesce(encerrada, false) into enc from public.waitlist_config where id = 1;
  if coalesce(enc, false) then
    raise exception 'Lista de espera encerrada.';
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

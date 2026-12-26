-- Virada para a 5ª Corrida do Papai Noel (23/12/2027).
-- Rode DEPOIS de todos os outros (ou rode o tudo.sql inteiro). Pode rodar de novo sem problema.
-- NÃO apaga nenhuma inscrição, pagamento ou lançamento de 2026.
--   1) Fecha as inscrições e cancela os convites secretos de 2026 (só na primeira vez que roda).
--   2) "Encerrada" no painel passa a valer mais que "vagas esgotadas", para não abrir lista de espera.
--   3) A idade mínima de 18 anos passa a ser conferida em 23/12/2027.

alter table public.registration_settings add column if not exists edicao int;

do $$
begin
  if exists (select 1 from public.registration_settings where id = 1 and edicao is distinct from 2027) then
    update public.registration_settings
       set edicao = 2027, manual_status = 'encerrada', opens_at = null, closes_at = null, updated_at = now()
     where id = 1;
    if to_regclass('public.convites') is not null then
      update public.convites set ativo = false where ativo;
    end if;
  end if;
end $$;

alter table public.registration_settings
  add column if not exists offline_registrations integer not null default 0
  check (offline_registrations >= 0);

create or replace function public.inscricoes_status()
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare s public.registration_settings; n integer; online_count integer; ok boolean; why text;
        next_lot jsonb; lot_number integer; last_end integer; effective_limit integer;
begin
  select * into s from public.registration_settings where id = 1;
  select count(*) into online_count from public.registrations;
  n := online_count + coalesce(s.offline_registrations,0);
  if s.id is null then
    return jsonb_build_object('aberta', false, 'motivo', 'sem_config', 'total', n);
  end if;
  if jsonb_array_length(s.price_lots) > 0 then
    last_end := (s.price_lots->(jsonb_array_length(s.price_lots)-1)->>'ate')::integer;
    select value, ordinality::integer into next_lot, lot_number
      from jsonb_array_elements(s.price_lots) with ordinality
      where (value->>'ate')::integer > n order by ordinality limit 1;
  end if;
  effective_limit := case when last_end is null then s.max_registrations
    when s.max_registrations is null then last_end
    else least(s.max_registrations,last_end) end;
  if s.manual_status = 'encerrada' then
    ok := false; why := 'manual';
  elsif effective_limit is not null and n >= effective_limit then
    ok := false; why := 'limite';
  elsif s.manual_status = 'aberta' then
    ok := true; why := 'manual';
  elsif s.opens_at is null and s.closes_at is null then
    ok := false; why := 'sem_agenda';
  elsif s.opens_at is not null and now() < s.opens_at then
    ok := false; why := 'antes';
  elsif s.closes_at is not null and now() >= s.closes_at then
    ok := false; why := 'depois';
  else
    ok := true; why := 'agenda';
  end if;
  return jsonb_build_object(
    'aberta', ok, 'motivo', why, 'modo', s.manual_status, 'edicao', s.edicao,
    'total', n, 'total_online', online_count,
    'total_externo', coalesce(s.offline_registrations,0), 'limite', effective_limit,
    'abre_em', s.opens_at, 'fecha_em', s.closes_at,
    'valor', coalesce((next_lot->>'preco')::numeric,s.price),
    'lote', lot_number, 'limite_lote', (next_lot->>'ate')::integer,
    'valor_sobrio', s.sober_price, 'pagamento', s.payment_info,
    'permite_isento', s.allow_sober);
end $$;
revoke all on function public.inscricoes_status() from public;
grant execute on function public.inscricoes_status() to anon, authenticated;

-- Troca a data da corrida dentro das travas que já estão instaladas (inscrição e edição).
do $$
declare f record;
begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.prokind = 'f' and p.prosrc like '%date ''2026-12-23''%' loop
    execute replace(replace(pg_get_functiondef(f.oid), 'date ''2026-12-23''', 'date ''2027-12-23'''), '(23/12/2026)', '(23/12/2027)');
  end loop;
end $$;

notify pgrst, 'reload schema';

-- Conferência: deve mostrar aberta = false, motivo = manual, edicao = 2027
select public.inscricoes_status() ->> 'aberta' as aberta, public.inscricoes_status() ->> 'motivo' as motivo,
       public.inscricoes_status() ->> 'edicao' as edicao;

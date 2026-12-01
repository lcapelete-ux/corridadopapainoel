-- Vagas realmente confirmadas fora do site entram na barra, nos lotes e no limite.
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
  if effective_limit is not null and n >= effective_limit then
    ok := false; why := 'limite';
  elsif s.manual_status = 'encerrada' then
    ok := false; why := 'manual';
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
    'aberta', ok, 'motivo', why, 'modo', s.manual_status,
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


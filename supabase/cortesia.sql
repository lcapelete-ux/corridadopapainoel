-- Inscrição CORTESIA feita pelo admin: entra na lista de inscritos, mas NÃO é somada no financeiro
-- (valor R$ 0, não conta como receita nem como "a receber", e não entra na conta de custo por atleta).
-- Rode DEPOIS do admin-inscricao.sql (ou rode o tudo.sql inteiro). Pode rodar de novo sem problema.
-- Só troca a função admin_inscrever; não mexe na trava de inscrição.

alter table public.registrations add column if not exists cortesia boolean not null default false;

create or replace function public.admin_inscrever(
  p_first text, p_last text, p_phone text, p_email text, p_birth date,
  p_amount numeric default null, p_status text default 'pendente')
returns jsonb language plpgsql security definer set search_path = public
as $$
declare ph text := regexp_replace(coalesce(p_phone,''), '\D', '', 'g'); novo bigint; cort boolean := (p_status = 'cortesia');
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'authenticated' then
    raise exception 'Só o admin logado pode fazer inscrição extra.';
  end if;
  if char_length(btrim(coalesce(p_first,''))) < 2 or char_length(btrim(coalesce(p_last,''))) < 2 then
    raise exception 'Digite nome e sobrenome.';
  end if;
  if p_amount is not null and (p_amount < 0 or p_amount > 100000) then
    raise exception 'Valor inválido.';
  end if;
  perform set_config('corrida.admin_ok', 'sim', true);
  insert into public.registrations
    (first_name, last_name, phone, email, birth_date, modality, amount, payment_status, accepted_rules, criada_por, cortesia)
  values
    (btrim(p_first), btrim(p_last), ph, nullif(btrim(coalesce(p_email,'')), ''), p_birth, 'cerveja',
     case when cort then null else p_amount end,
     case when cort then 'isento' else coalesce(nullif(p_status,''), 'pendente') end,
     true, coalesce(auth.jwt() ->> 'email', 'admin'), cort)
  returning id into novo;
  perform set_config('corrida.admin_ok', '', true);
  -- Se a pessoa estava na lista de espera, a vaga dela fica marcada como usada.
  update public.waitlist set usada_em = now()
   where usada_em is null and right(phone, 8) = right(ph, 8);
  return jsonb_build_object('ok', true, 'id', novo);
end $$;
revoke all on function public.admin_inscrever(text, text, text, text, date, numeric, text) from public, anon;
grant execute on function public.admin_inscrever(text, text, text, text, date, numeric, text) to authenticated;
notify pgrst, 'reload schema';

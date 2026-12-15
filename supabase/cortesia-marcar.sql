-- O admin marca (ou desmarca) uma inscrição JÁ EXISTENTE como cortesia, pelo painel.
-- Cortesia = valor R$ 0, fora do financeiro. Ao desmarcar, volta a "pendente" com o valor de antes.
-- Rode DEPOIS do cortesia.sql (ou rode o tudo.sql inteiro). Pode rodar de novo sem problema.
-- Reescreve só a trava de pagamento (registrations_pay_guard); a trava de inscrição não muda.

alter table public.registrations add column if not exists cortesia boolean not null default false;
alter table public.registrations add column if not exists valor_original numeric;

create or replace function public.registrations_pay_guard()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  -- "isento" é permanente, exceto quando o admin desfaz uma cortesia (admin_cortesia liga o aviso).
  if old.payment_status = 'isento' and coalesce(current_setting('corrida.cortesia_ok', true), '') <> 'sim' then
    new.payment_status := 'isento';
  end if;
  if new.payment_status is distinct from old.payment_status then
    if new.payment_status = 'pago' then
      new.paid_at := now(); new.paid_by := coalesce(auth.jwt() ->> 'email', 'sql');
    else
      new.paid_at := null; new.paid_by := null;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists registrations_pay_guard on public.registrations;
create trigger registrations_pay_guard before update on public.registrations
  for each row execute function public.registrations_pay_guard();

create or replace function public.admin_cortesia(p_id bigint, p_cortesia boolean)
returns jsonb language plpgsql security definer set search_path = public
as $$
declare r public.registrations; v numeric;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'authenticated' then
    raise exception 'Só o admin logado pode mudar cortesia.';
  end if;
  select * into r from public.registrations where id = p_id for update;
  if r.id is null then raise exception 'Inscrição não encontrada.'; end if;

  if p_cortesia then
    if r.cortesia then return jsonb_build_object('ok', true, 'cortesia', true); end if;
    if r.payment_status = 'isento' then
      raise exception 'Esta inscrição já é isenta (sem cobrança); não precisa de cortesia.';
    end if;
    perform set_config('corrida.cortesia_ok', 'sim', true);
    update public.registrations
       set cortesia = true, valor_original = r.amount, payment_status = 'isento',
           amount = 0, paid_at = null, paid_by = null
     where id = p_id;
  else
    if not r.cortesia then return jsonb_build_object('ok', true, 'cortesia', false); end if;
    v := coalesce(r.valor_original,
          (select (price_lots->(jsonb_array_length(price_lots)-1)->>'preco')::numeric
             from public.registration_settings where id = 1 and jsonb_array_length(price_lots) > 0),
          (select price from public.registration_settings where id = 1));
    perform set_config('corrida.cortesia_ok', 'sim', true);
    update public.registrations
       set cortesia = false, payment_status = 'pendente', amount = v, valor_original = null,
           paid_at = null, paid_by = null
     where id = p_id;
  end if;
  perform set_config('corrida.cortesia_ok', '', true);
  return jsonb_build_object('ok', true, 'cortesia', p_cortesia);
end $$;
revoke all on function public.admin_cortesia(bigint, boolean) from public, anon;
grant execute on function public.admin_cortesia(bigint, boolean) to authenticated;
notify pgrst, 'reload schema';

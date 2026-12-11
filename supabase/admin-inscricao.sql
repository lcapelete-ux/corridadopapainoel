-- Inscrição extra feita por admin, dentro do painel (mesmo com vagas esgotadas ou encerradas).
-- Rode DEPOIS de lista-espera-liberar.sql (ou rode o tudo.sql inteiro). Pode rodar de novo sem problema.
-- ATENÇÃO: reescreve a trava registrations_guard(). Se rodar de novo o aviso-pagamento.sql ou o
-- lista-espera-liberar.sql, rode este arquivo logo depois.

alter table public.registrations add column if not exists criada_por text;

create or replace function public.admin_inscrever(
  p_first text, p_last text, p_phone text, p_email text, p_birth date,
  p_amount numeric default null, p_status text default 'pendente')
returns jsonb language plpgsql security definer set search_path = public
as $$
declare ph text := regexp_replace(coalesce(p_phone,''), '\D', '', 'g'); novo bigint;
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
    (first_name, last_name, phone, email, birth_date, modality, amount, payment_status, accepted_rules, criada_por)
  values
    (btrim(p_first), btrim(p_last), ph, nullif(btrim(coalesce(p_email,'')), ''), p_birth, 'cerveja',
     p_amount, coalesce(nullif(p_status,''), 'pendente'), true, coalesce(auth.jwt() ->> 'email', 'admin'))
  returning id into novo;
  perform set_config('corrida.admin_ok', '', true);
  -- Se a pessoa estava na lista de espera, a vaga dela fica marcada como usada.
  update public.waitlist set usada_em = now()
   where usada_em is null and right(phone, 8) = right(ph, 8);
  return jsonb_build_object('ok', true, 'id', novo);
end $$;
revoke all on function public.admin_inscrever(text, text, text, text, date, numeric, text) from public, anon;
grant execute on function public.admin_inscrever(text, text, text, text, date, numeric, text) to authenticated;

-- Trava da inscrição: igual à versão atual, com a exceção do admin logado.
create or replace function public.registrations_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare s public.registration_settings; sob boolean; current_price numeric; status jsonb;
        wid bigint; da_espera boolean := false; adm boolean;
begin
  perform pg_advisory_xact_lock(7777);
  -- Inscrição extra feita por admin logado (via admin_inscrever): vale mesmo com vagas esgotadas ou encerradas.
  adm := coalesce(current_setting('corrida.admin_ok', true), '') = 'sim'
         and coalesce(auth.jwt() ->> 'role', '') = 'authenticated';
  status := public.inscricoes_status();
  if not coalesce((status->>'aberta')::boolean,false) then
    -- Única exceção: vagas esgotadas e o celular está na lista de espera, já liberado pelo admin.
    if coalesce(status->>'motivo','') = 'limite' then
      select id into wid from public.waitlist
       where liberada and usada_em is null
         and right(phone, 8) = right(regexp_replace(coalesce(new.phone,''), '\D', '', 'g'), 8)
       order by id limit 1 for update;
      da_espera := wid is not null;
    end if;
    if not da_espera and not adm then
      raise exception 'Inscrições encerradas' using errcode = 'P0001';
    end if;
  end if;
  select * into s from public.registration_settings where id = 1;
  sob := coalesce(new.modality = 'sobrio', new.file_url = 'ISENTO');
  new.modality := case when sob then 'sobrio' else 'cerveja' end;
  if sob and not coalesce(s.allow_sober,true) then
    raise exception 'Inscrição sem cerveja não está disponível' using errcode = 'P0001';
  end if;
  if not coalesce(new.accepted_rules,false) then
    raise exception 'É preciso ter 18 anos ou mais e aceitar o regulamento' using errcode = 'P0001';
  end if;
  -- WhatsApp obrigatório (com DDD) e comprovante só do nosso armazenamento
  if length(regexp_replace(coalesce(new.phone, ''), '\D', '', 'g')) < 10 then
    raise exception 'Informe um WhatsApp válido, com DDD' using errcode = 'P0001';
  end if;
  if new.file_url is not null and new.file_url <> 'ISENTO'
     and new.file_url !~ '^https://[^/]+/storage/v1/object/public/comprovantes/' then
    raise exception 'Comprovante inválido' using errcode = 'P0001';
  end if;
  -- Data de nascimento obrigatória e só maiores de 18 anos até o dia da corrida (23/12/2026)
  if new.birth_date is null then
    raise exception 'Informe a data de nascimento' using errcode = 'P0001';
  end if;
  if new.birth_date < date '1900-01-01' or new.birth_date > current_date then
    raise exception 'Data de nascimento inválida' using errcode = 'P0001';
  end if;
  if (new.birth_date + interval '18 years')::date > date '2026-12-23' then
    raise exception 'Só maiores de 18 anos podem se inscrever' using errcode = 'P0001';
  end if;
  current_price := case when sob then s.sober_price
                        when da_espera or (adm and not coalesce((status->>'aberta')::boolean,false)) then public.espera_valor()
                        else (status->>'valor')::numeric end;
  if not adm and new.amount is not null and new.amount <> current_price then
    raise exception 'O valor do lote mudou; atualize a página e confira o novo preço'
      using errcode = 'P0001';
  end if;
  new.accepted_at := now();
  if adm then
    -- Admin escolhe valor e situação do pagamento; o que não vier usa o valor do lote.
    if new.payment_status is null or new.payment_status not in ('pendente','pago','isento') then new.payment_status := 'pendente'; end if;
    if new.payment_status = 'isento' then new.amount := 0; new.file_url := null;
    else new.amount := coalesce(new.amount, current_price); if new.file_url = 'ISENTO' then new.file_url := null; end if; end if;
    if new.payment_status = 'pago' then
      new.paid_at := now(); new.paid_by := coalesce(auth.jwt() ->> 'email', 'admin');
    else new.paid_at := null; new.paid_by := null; end if;
    if da_espera then update public.waitlist set usada_em = now() where id = wid; end if;
    return new;
  end if;
  if sob and coalesce(s.sober_price,0) = 0 then
    new.payment_status := 'isento'; new.file_url := 'ISENTO'; new.amount := 0;
  else
    new.payment_status := 'pendente'; new.amount := current_price;
    if new.file_url = 'ISENTO' then new.file_url := null; end if;
  end if;
  new.paid_at := null; new.paid_by := null;
  if da_espera then
    update public.waitlist set usada_em = now() where id = wid;
  end if;
  return new;
end $$;
notify pgrst, 'reload schema';

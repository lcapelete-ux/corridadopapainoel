-- Lista de espera: o admin libera a pessoa pelo painel e ela se inscreve com o celular.
-- Rode DEPOIS de lista-espera.sql e dos demais (ou rode o tudo.sql inteiro).
-- Pode rodar de novo sem problema.
-- ATENÇÃO: este arquivo reescreve a trava registrations_guard(). Se você rodar de novo o
-- aviso-pagamento.sql (ou outro arquivo que reescreva a trava), rode este arquivo logo depois.

alter table public.waitlist add column if not exists liberada    boolean not null default false;
alter table public.waitlist add column if not exists liberada_em timestamptz;
alter table public.waitlist add column if not exists usada_em    timestamptz;

-- O admin só pode mudar o "liberada" (nada de nome ou telefone).
revoke update on public.waitlist from anon, authenticated;
grant update (liberada) on public.waitlist to authenticated;
drop policy if exists "admin libera espera" on public.waitlist;
create policy "admin libera espera" on public.waitlist
  for update to authenticated using (usada_em is null) with check (true);

create or replace function public.waitlist_marca_liberada() returns trigger
language plpgsql as $$
begin
  if new.liberada and not coalesce(old.liberada, false) then new.liberada_em := now();
  elsif not new.liberada then new.liberada_em := null; end if;
  return new;
end $$;
drop trigger if exists waitlist_marca_liberada on public.waitlist;
create trigger waitlist_marca_liberada before update on public.waitlist
  for each row execute function public.waitlist_marca_liberada();

-- Valor da vaga liberada: o do último lote (o lote em que as vagas esgotaram).
create or replace function public.espera_valor() returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select (price_lots->(jsonb_array_length(price_lots)-1)->>'preco')::numeric
       from public.registration_settings where id = 1 and jsonb_array_length(price_lots) > 0),
    (select price from public.registration_settings where id = 1));
$$;
revoke all on function public.espera_valor() from public;

-- Consulta pelo celular: a pessoa vê se já foi liberada.
create or replace function public.consultar_lista_espera(p_phone text)
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare ph text := regexp_replace(coalesce(p_phone,''), '\D', '', 'g'); w public.waitlist; pos int;
begin
  if length(ph) < 10 then return jsonb_build_object('ok', false, 'motivo', 'telefone'); end if;
  select * into w from public.waitlist where right(phone, 8) = right(ph, 8);
  if w.id is null then return jsonb_build_object('ok', true, 'na_lista', false); end if;
  select count(*) into pos from public.waitlist where id <= w.id;
  return jsonb_build_object('ok', true, 'na_lista', true, 'posicao', pos,
    'nome', split_part(btrim(w.name), ' ', 1),
    'liberada', w.liberada, 'usada', w.usada_em is not null,
    'valor', case when w.liberada and w.usada_em is null then public.espera_valor() end);
end $$;
revoke all on function public.consultar_lista_espera(text) from public;
grant execute on function public.consultar_lista_espera(text) to anon, authenticated;

-- Trava da inscrição: igual à versão atual, com a exceção da lista de espera liberada.
create or replace function public.registrations_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare s public.registration_settings; sob boolean; current_price numeric; status jsonb;
        wid bigint; da_espera boolean := false;
begin
  perform pg_advisory_xact_lock(7777);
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
    if not da_espera then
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
                        when da_espera then public.espera_valor()
                        else (status->>'valor')::numeric end;
  if new.amount is not null and new.amount <> current_price then
    raise exception 'O valor do lote mudou; atualize a página e confira o novo preço'
      using errcode = 'P0001';
  end if;
  new.accepted_at := now();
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

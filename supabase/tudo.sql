-- CORRIDA DO PAPAI NOEL: configuração completa do Supabase
-- Cole tudo no SQL Editor e clique em Run. Pode rodar de novo sem problema.

-- Corrida do Papai Noel — configuração do banco (rodar uma vez no SQL Editor do Supabase)

-- 1) Tabela de inscrições
create table if not exists public.registrations (
  id          bigint generated always as identity primary key,
  created_at  timestamptz not null default now(),
  first_name  text not null,
  last_name   text not null,
  phone       text,
  email       text,
  file_url    text  -- link do comprovante de pagamento, ou 'ISENTO'
);

alter table public.registrations enable row level security;

-- Público pode SE INSCREVER, mas não pode ler, alterar nem apagar inscrições.
drop policy if exists "publico pode se inscrever" on public.registrations;
create policy "publico pode se inscrever"
  on public.registrations for insert
  to anon, authenticated
  with check (true);

-- 2) Pasta pública de fotos (galeria)
insert into storage.buckets (id, name, public)
values ('gallery', 'gallery', true)
on conflict (id) do update set public = true;

-- Público pode ver/listar as fotos da galeria (envio e exclusão só pelo painel do Supabase).
drop policy if exists "publico ve a galeria" on storage.objects;
create policy "publico ve a galeria"
  on storage.objects for select
  to anon, authenticated
  using (bucket_id = 'gallery');

-- Área restrita: permissões para quem está logado (marcelo, wilson, fernando).
-- Rodar UMA vez no SQL Editor do Supabase, depois de criar os 3 usuários em Authentication > Users.

-- Inscrições: logados podem ver; só o marcelo pode apagar.
drop policy if exists "admin ve inscricoes" on public.registrations;
create policy "admin ve inscricoes" on public.registrations
  for select to authenticated using (true);

drop policy if exists "marcelo apaga inscricoes" on public.registrations;
create policy "marcelo apaga inscricoes" on public.registrations
  for delete to authenticated
  using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');

-- Galeria: logados podem enviar e apagar fotos.
drop policy if exists "admin envia fotos" on storage.objects;
create policy "admin envia fotos" on storage.objects
  for insert to authenticated with check (bucket_id = 'gallery');

drop policy if exists "admin apaga fotos" on storage.objects;
create policy "admin apaga fotos" on storage.objects
  for delete to authenticated using (bucket_id = 'gallery');

-- Controle de inscrições (abrir/encerrar manual, por limite de inscritos e por data/hora)
-- Rodar UMA vez no SQL Editor do Supabase. Pode rodar de novo sem problema.
-- Requer que supabase/setup.sql (tabela registrations) já tenha sido executado.

-- 1) Campo de telefone/e-mail caso a tabela ainda não tenha
alter table public.registrations add column if not exists phone text;
alter table public.registrations add column if not exists email text;

-- 2) Configuração (uma linha só)
create table if not exists public.registration_settings (
  id               int primary key default 1 check (id = 1),
  manual_status    text not null default 'encerrada'
                   check (manual_status in ('aberta','encerrada','auto')),
  max_registrations int check (max_registrations is null or max_registrations > 0),
  opens_at         timestamptz,
  closes_at        timestamptz,
  price            numeric not null default 60,
  payment_info     text,
  allow_sober      boolean not null default true,
  updated_at       timestamptz not null default now()
);
alter table public.registration_settings add column if not exists allow_sober boolean not null default true;
insert into public.registration_settings (id) values (1) on conflict (id) do nothing;

alter table public.registration_settings enable row level security;

-- Só quem está logado no painel lê e altera a configuração.
drop policy if exists "admin le config" on public.registration_settings;
create policy "admin le config" on public.registration_settings
  for select to authenticated using (true);
drop policy if exists "admin altera config" on public.registration_settings;
create policy "admin altera config" on public.registration_settings
  for update to authenticated using (true) with check (id = 1);

-- 3) Status público das inscrições (aberta ou não, quantos inscritos, datas)
create or replace function public.inscricoes_status()
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare s public.registration_settings; n int; ok boolean; why text;
begin
  select * into s from public.registration_settings where id = 1;
  select count(*) into n from public.registrations;
  if s.id is null then
    return jsonb_build_object('aberta', false, 'motivo', 'sem_config', 'total', n);
  end if;

  if s.max_registrations is not null and n >= s.max_registrations then
    ok := false; why := 'limite';
  elsif s.manual_status = 'encerrada' then
    ok := false; why := 'manual';
  elsif s.manual_status = 'aberta' then
    ok := true;  why := 'manual';
  elsif s.opens_at is null and s.closes_at is null then
    ok := false; why := 'sem_agenda';
  elsif s.opens_at is not null and now() < s.opens_at then
    ok := false; why := 'antes';
  elsif s.closes_at is not null and now() >= s.closes_at then
    ok := false; why := 'depois';
  else
    ok := true;  why := 'agenda';
  end if;

  return jsonb_build_object(
    'aberta', ok, 'motivo', why, 'modo', s.manual_status,
    'total', n, 'limite', s.max_registrations,
    'abre_em', s.opens_at, 'fecha_em', s.closes_at,
    'valor', s.price, 'pagamento', s.payment_info,
    'permite_isento', s.allow_sober);
end $$;

grant execute on function public.inscricoes_status() to anon, authenticated;

-- 4) Trava no servidor: impede inscrever fora do período ou acima do limite
create or replace function public.registrations_guard()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  perform pg_advisory_xact_lock(7777);   -- evita passar do limite com cliques simultâneos
  if not coalesce((public.inscricoes_status() ->> 'aberta')::boolean, false) then
    raise exception 'Inscrições encerradas' using errcode = 'P0001';
  end if;
  if new.file_url = 'ISENTO'
     and not coalesce((public.inscricoes_status() ->> 'permite_isento')::boolean, true) then
    raise exception 'Inscrição sem cerveja não está disponível' using errcode = 'P0001';
  end if;
  return new;
end $$;

drop trigger if exists registrations_guard on public.registrations;
create trigger registrations_guard before insert on public.registrations
  for each row execute function public.registrations_guard();

-- Público pode se inscrever (a trava acima decide se está aberto)
drop policy if exists "publico pode se inscrever" on public.registrations;
create policy "publico pode se inscrever" on public.registrations
  for insert to anon, authenticated with check (true);

-- Quem está logado no painel vê as inscrições
drop policy if exists "admin ve inscricoes" on public.registrations;
create policy "admin ve inscricoes" on public.registrations
  for select to authenticated using (true);

-- 5) Pasta dos comprovantes de pagamento (até 5 MB, imagem ou PDF)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('comprovantes', 'comprovantes', true, 5242880,
        array['image/jpeg','image/png','image/webp','image/heic','application/pdf'])
on conflict (id) do update
  set public = true, file_size_limit = 5242880,
      allowed_mime_types = array['image/jpeg','image/png','image/webp','image/heic','application/pdf'];

drop policy if exists "publico envia comprovante" on storage.objects;
create policy "publico envia comprovante" on storage.objects
  for insert to anon, authenticated
  with check (bucket_id = 'comprovantes'
              and coalesce((public.inscricoes_status() ->> 'aberta')::boolean, false));

-- Confirmação de pagamento: o inscrito anexa o comprovante OU marca "já paguei" e o
-- admin confere na conta e marca como PAGO no painel.
-- Para quem JÁ rodou o tudo.sql antes. Pode rodar de novo sem problema.

-- 1) Colunas de pagamento
alter table public.registrations
  add column if not exists payment_status text not null default 'pendente'
    check (payment_status in ('pendente','pago','isento'));
alter table public.registrations add column if not exists paid_at timestamptz;
alter table public.registrations add column if not exists paid_by text;

-- inscrições antigas sem cerveja ficam como "isento"
update public.registrations set payment_status = 'isento' where file_url = 'ISENTO';

-- 2) Admin logado pode marcar pago/pendente. Só a coluna de status pode ser alterada.
revoke update on public.registrations from anon, authenticated;
grant update (payment_status) on public.registrations to authenticated;

drop policy if exists "admin confirma pagamento" on public.registrations;
create policy "admin confirma pagamento" on public.registrations
  for update to authenticated using (true) with check (true);

-- 3) Visitante nunca entra como "pago": o servidor define o status na inscrição
create or replace function public.registrations_guard()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  perform pg_advisory_xact_lock(7777);
  if not coalesce((public.inscricoes_status() ->> 'aberta')::boolean, false) then
    raise exception 'Inscrições encerradas' using errcode = 'P0001';
  end if;
  if new.file_url = 'ISENTO'
     and not coalesce((public.inscricoes_status() ->> 'permite_isento')::boolean, true) then
    raise exception 'Inscrição sem cerveja não está disponível' using errcode = 'P0001';
  end if;
  new.payment_status := case when new.file_url = 'ISENTO' then 'isento' else 'pendente' end;
  new.paid_at := null;
  new.paid_by := null;
  return new;
end $$;

-- 4) Registra quem confirmou e quando
create or replace function public.registrations_pay_guard()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if old.payment_status = 'isento' then
    new.payment_status := 'isento';
  end if;
  if new.payment_status is distinct from old.payment_status then
    if new.payment_status = 'pago' then
      new.paid_at := now();
      new.paid_by := coalesce(auth.jwt() ->> 'email', 'sql');
    else
      new.paid_at := null;
      new.paid_by := null;
    end if;
  end if;
  return new;
end $$;

drop trigger if exists registrations_pay_guard on public.registrations;
create trigger registrations_pay_guard before update on public.registrations
  for each row execute function public.registrations_pay_guard();

-- Nome de quem pagou, quando o Pix saiu de outra conta (sem comprovante)
alter table public.registrations
  add column if not exists payer_name text check (payer_name is null or char_length(payer_name) <= 80);

-- Regulamento: guarda que o inscrito declarou ter 18+ e aceitou o regulamento.
-- Para quem JÁ rodou o tudo.sql antes. Pode rodar de novo sem problema.

alter table public.registrations
  add column if not exists accepted_rules boolean not null default false;
alter table public.registrations
  add column if not exists accepted_at timestamptz;

-- Trava no servidor (versão completa, substitui a anterior)
create or replace function public.registrations_guard()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  perform pg_advisory_xact_lock(7777);
  if not coalesce((public.inscricoes_status() ->> 'aberta')::boolean, false) then
    raise exception 'Inscrições encerradas' using errcode = 'P0001';
  end if;
  if new.file_url = 'ISENTO'
     and not coalesce((public.inscricoes_status() ->> 'permite_isento')::boolean, true) then
    raise exception 'Inscrição sem cerveja não está disponível' using errcode = 'P0001';
  end if;
  if not coalesce(new.accepted_rules, false) then
    raise exception 'É preciso ter 18 anos ou mais e aceitar o regulamento' using errcode = 'P0001';
  end if;
  new.accepted_at := now();
  new.payment_status := case when new.file_url = 'ISENTO' then 'isento' else 'pendente' end;
  new.paid_at := null;
  new.paid_by := null;
  return new;
end $$;

-- ATUALIZAÇÃO COMPLETA das inscrições: valor para quem não vai beber, pagamento,
-- nome de quem pagou e aceite do regulamento. 0 = grátis para quem não vai beber.
-- Requer o controle de inscrições (tabela registration_settings). Pode rodar de novo sem problema.

-- Colunas de pagamento e regulamento (caso ainda não existam)
alter table public.registrations
  add column if not exists payment_status text not null default 'pendente'
    check (payment_status in ('pendente','pago','isento'));
alter table public.registrations add column if not exists paid_at timestamptz;
alter table public.registrations add column if not exists paid_by text;
alter table public.registrations
  add column if not exists payer_name text check (payer_name is null or char_length(payer_name) <= 80);
alter table public.registrations
  add column if not exists accepted_rules boolean not null default false;
alter table public.registrations add column if not exists accepted_at timestamptz;
update public.registrations set payment_status = 'isento'
 where file_url = 'ISENTO' and payment_status = 'pendente';

revoke update on public.registrations from anon, authenticated;
grant update (payment_status) on public.registrations to authenticated;
drop policy if exists "admin confirma pagamento" on public.registrations;
create policy "admin confirma pagamento" on public.registrations
  for update to authenticated using (true) with check (true);

create or replace function public.registrations_pay_guard()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if old.payment_status = 'isento' then new.payment_status := 'isento'; end if;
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

-- Valor para quem não vai beber

alter table public.registration_settings
  add column if not exists sober_price numeric not null default 0 check (sober_price >= 0);
alter table public.registration_settings
  add column if not exists allow_sober boolean not null default true;

-- Modalidade separada do pagamento, e o valor de cada inscrição
alter table public.registrations
  add column if not exists modality text check (modality in ('cerveja','sobrio'));
alter table public.registrations add column if not exists amount numeric;
update public.registrations
   set modality = case when file_url = 'ISENTO' then 'sobrio' else 'cerveja' end
 where modality is null;

-- Status público (inclui o valor para quem não vai beber)
create or replace function public.inscricoes_status()
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare s public.registration_settings; n int; ok boolean; why text;
begin
  select * into s from public.registration_settings where id = 1;
  select count(*) into n from public.registrations;
  if s.id is null then
    return jsonb_build_object('aberta', false, 'motivo', 'sem_config', 'total', n);
  end if;
  if s.max_registrations is not null and n >= s.max_registrations then
    ok := false; why := 'limite';
  elsif s.manual_status = 'encerrada' then
    ok := false; why := 'manual';
  elsif s.manual_status = 'aberta' then
    ok := true;  why := 'manual';
  elsif s.opens_at is null and s.closes_at is null then
    ok := false; why := 'sem_agenda';
  elsif s.opens_at is not null and now() < s.opens_at then
    ok := false; why := 'antes';
  elsif s.closes_at is not null and now() >= s.closes_at then
    ok := false; why := 'depois';
  else
    ok := true;  why := 'agenda';
  end if;
  return jsonb_build_object(
    'aberta', ok, 'motivo', why, 'modo', s.manual_status,
    'total', n, 'limite', s.max_registrations,
    'abre_em', s.opens_at, 'fecha_em', s.closes_at,
    'valor', s.price, 'valor_sobrio', s.sober_price, 'pagamento', s.payment_info,
    'permite_isento', s.allow_sober);
end $$;
grant execute on function public.inscricoes_status() to anon, authenticated;

-- Trava da inscrição (versão completa): define modalidade, valor e status de pagamento
create or replace function public.registrations_guard()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare s public.registration_settings; sob boolean;
begin
  perform pg_advisory_xact_lock(7777);
  if not coalesce((public.inscricoes_status() ->> 'aberta')::boolean, false) then
    raise exception 'Inscrições encerradas' using errcode = 'P0001';
  end if;
  select * into s from public.registration_settings where id = 1;
  sob := coalesce(new.modality = 'sobrio', new.file_url = 'ISENTO');
  new.modality := case when sob then 'sobrio' else 'cerveja' end;
  if sob and not coalesce(s.allow_sober, true) then
    raise exception 'Inscrição sem cerveja não está disponível' using errcode = 'P0001';
  end if;
  if not coalesce(new.accepted_rules, false) then
    raise exception 'É preciso ter 18 anos ou mais e aceitar o regulamento' using errcode = 'P0001';
  end if;
  new.accepted_at := now();
  if sob and coalesce(s.sober_price, 0) = 0 then
    new.payment_status := 'isento'; new.file_url := 'ISENTO'; new.amount := 0;
  else
    new.payment_status := 'pendente';
    new.amount := case when sob then s.sober_price else s.price end;
    if new.file_url = 'ISENTO' then new.file_url := null; end if;
  end if;
  new.paid_at := null;
  new.paid_by := null;
  return new;
end $$;

-- Preço por lotes para a Corrida do Papai Noel.
-- Execute uma vez no SQL Editor do projeto Supabase usado pelo site.
-- Cada item de price_lots tem {"ate":80,"preco":60}. Faixas começam em 1
-- e seguem sem lacunas. Array vazio mantém o preço único existente.
alter table public.registration_settings
  add column if not exists price_lots jsonb not null default '[]'::jsonb;

create or replace function public.valid_price_lots(lots jsonb)
returns boolean language plpgsql immutable set search_path = ''
as $$
declare item jsonb; previous_end integer := 0; current_end integer; current_price numeric;
begin
  if jsonb_typeof(lots) <> 'array' or jsonb_array_length(lots) > 30 then return false; end if;
  for item in select value from jsonb_array_elements(lots) loop
    if jsonb_typeof(item) <> 'object'
      or not (item ? 'ate') or not (item ? 'preco')
      or jsonb_typeof(item->'ate') <> 'number'
      or jsonb_typeof(item->'preco') <> 'number' then return false; end if;
    current_end := (item->>'ate')::integer;
    current_price := (item->>'preco')::numeric;
    if current_end <= previous_end or current_price <= 0 or current_price > 100000 then return false; end if;
    previous_end := current_end;
  end loop;
  return true;
exception when others then return false;
end $$;

alter table public.registration_settings drop constraint if exists registration_settings_price_lots_check;
alter table public.registration_settings
  add constraint registration_settings_price_lots_check check (public.valid_price_lots(price_lots));

create or replace function public.inscricoes_status()
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare s public.registration_settings; n integer; ok boolean; why text;
        next_lot jsonb; lot_number integer; last_end integer; effective_limit integer;
begin
  select * into s from public.registration_settings where id = 1;
  select count(*) into n from public.registrations;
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
    'total', n, 'limite', effective_limit,
    'abre_em', s.opens_at, 'fecha_em', s.closes_at,
    'valor', coalesce((next_lot->>'preco')::numeric,s.price),
    'lote', lot_number, 'limite_lote', (next_lot->>'ate')::integer,
    'valor_sobrio', s.sober_price, 'pagamento', s.payment_info,
    'permite_isento', s.allow_sober);
end $$;
revoke all on function public.inscricoes_status() from public;
grant execute on function public.inscricoes_status() to anon, authenticated;

create or replace function public.registrations_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare s public.registration_settings; sob boolean; current_price numeric; status jsonb;
begin
  perform pg_advisory_xact_lock(7777);
  status := public.inscricoes_status();
  if not coalesce((status->>'aberta')::boolean,false) then
    raise exception 'Inscrições encerradas' using errcode = 'P0001';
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
  current_price := case when sob then s.sober_price else (status->>'valor')::numeric end;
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
  return new;
end $$;

-- Expõe apenas a lista pública de lotes, sem abrir a tabela de configurações.
create or replace function public.inscricoes_lotes()
returns jsonb
language sql stable security definer
set search_path = public
as $$
  select coalesce(
    (select price_lots from public.registration_settings where id = 1),
    '[]'::jsonb
  );
$$;
revoke all on function public.inscricoes_lotes() from public;
grant execute on function public.inscricoes_lotes() to anon, authenticated;

-- Data de nascimento obrigatória (só maiores de 18 anos) e chave Pix com botão de copiar.
-- Requer supabase/lotes.sql já executado (ou rode o tudo.sql inteiro). Pode rodar de novo sem problema.

alter table public.registrations add column if not exists birth_date date;
alter table public.registration_settings
  add column if not exists pix_key text check (pix_key is null or char_length(pix_key) <= 600);

-- Expõe só a chave Pix (para o botão "Copiar" do formulário), sem abrir a tabela de configurações.
create or replace function public.inscricoes_pix()
returns text
language sql stable security definer set search_path = public
as $$
  select nullif(btrim(pix_key), '') from public.registration_settings where id = 1;
$$;
revoke all on function public.inscricoes_pix() from public;
grant execute on function public.inscricoes_pix() to anon, authenticated;

-- Trava da inscrição: mantém todas as regras anteriores (lotes, valor, regulamento)
-- e passa a exigir a data de nascimento de quem tem 18 anos até 23/12/2026.
create or replace function public.registrations_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare s public.registration_settings; sob boolean; current_price numeric; status jsonb;
begin
  perform pg_advisory_xact_lock(7777);
  status := public.inscricoes_status();
  if not coalesce((status->>'aberta')::boolean,false) then
    raise exception 'Inscrições encerradas' using errcode = 'P0001';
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
  current_price := case when sob then s.sober_price else (status->>'valor')::numeric end;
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
  return new;
end $$;

-- Avisar pagamento depois da inscrição (pelo WhatsApp) + WhatsApp obrigatório no banco.
-- Requer supabase/nascimento-pix.sql já executado (ou rode o tudo.sql inteiro). Pode rodar de novo sem problema.

alter table public.registrations add column if not exists payment_notice_at timestamptz;
alter table public.registrations add column if not exists payment_notice text
  check (payment_notice in ('comprovante','declarado'));

-- A pessoa digita o WhatsApp da inscrição e envia o comprovante ou avisa que pagou.
-- Não devolve nenhum dado da inscrição (só ok/motivo) para não expor nomes.
create or replace function public.avisar_pagamento(
  p_phone text, p_file_url text default null, p_payer text default null)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare d text := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'); r public.registrations;
begin
  if length(d) < 10 then
    return jsonb_build_object('ok', false, 'motivo', 'telefone');
  end if;
  if p_file_url is not null
     and p_file_url !~ '^https://[^/]+/storage/v1/object/public/comprovantes/' then
    return jsonb_build_object('ok', false, 'motivo', 'comprovante');
  end if;
  select * into r from public.registrations
   where right(regexp_replace(coalesce(phone, ''), '\D', '', 'g'), 10) = right(d, 10)
     and payment_status = 'pendente'
   order by created_at desc limit 1;
  if not found then
    if exists (select 1 from public.registrations
                where right(regexp_replace(coalesce(phone, ''), '\D', '', 'g'), 10) = right(d, 10)) then
      return jsonb_build_object('ok', false, 'motivo', 'sem_pendencia');
    end if;
    return jsonb_build_object('ok', false, 'motivo', 'nao_encontrado');
  end if;
  update public.registrations
     set file_url = coalesce(p_file_url, file_url),
         payer_name = case when p_file_url is null then coalesce(nullif(btrim(p_payer), ''), payer_name) else payer_name end,
         payment_notice = case when p_file_url is null then 'declarado' else 'comprovante' end,
         payment_notice_at = now()
   where id = r.id;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.avisar_pagamento(text, text, text) from public;
grant execute on function public.avisar_pagamento(text, text, text) to anon, authenticated;

-- Comprovantes enviados depois da inscrição ficam na pasta "pagamentos" e podem ser enviados
-- mesmo com as inscrições encerradas (a pessoa já está inscrita).
drop policy if exists "publico envia comprovante depois" on storage.objects;
create policy "publico envia comprovante depois" on storage.objects
  for insert to anon, authenticated
  with check (bucket_id = 'comprovantes' and name like 'pagamentos/%');

-- Trava da inscrição (versão completa): mantém tudo e exige WhatsApp válido.
create or replace function public.registrations_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare s public.registration_settings; sob boolean; current_price numeric; status jsonb;
begin
  perform pg_advisory_xact_lock(7777);
  status := public.inscricoes_status();
  if not coalesce((status->>'aberta')::boolean,false) then
    raise exception 'Inscrições encerradas' using errcode = 'P0001';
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
  current_price := case when sob then s.sober_price else (status->>'valor')::numeric end;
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
  return new;
end $$;

-- Contador de visitas por dia + relatório no painel do admin.
-- Pode rodar de novo sem problema. Não depende dos outros arquivos.

-- Uma linha por visitante por dia (id aleatório e anônimo, sem nome, telefone ou IP).
create table if not exists public.site_visits (
  day         date        not null,
  visitor     text        not null,
  views       integer     not null default 1,      -- quantas vezes abriu o site no dia
  origem      text        not null default 'direto',
  dispositivo text        not null default 'computador',
  first_at    timestamptz not null default now(),
  last_at     timestamptz not null default now(),
  primary key (day, visitor)
);
alter table public.site_visits enable row level security;
-- Sem políticas de leitura: ninguém lê a tabela direto; só pelas funções abaixo.

-- O site chama esta função uma vez por visita (por aba aberta, por dia).
create or replace function public.registrar_visita(
  p_visitor text, p_origem text default 'direto', p_dispositivo text default 'computador')
returns void
language plpgsql security definer set search_path = public
as $$
declare d date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  if p_visitor is null or length(p_visitor) not between 8 and 64 then
    return;
  end if;
  insert into public.site_visits (day, visitor, origem, dispositivo)
  values (d, p_visitor,
          case when p_origem in ('instagram','whatsapp','facebook','busca','outros','direto')
               then p_origem else 'direto' end,
          case when p_dispositivo = 'celular' then 'celular' else 'computador' end)
  on conflict (day, visitor)
  do update set views = public.site_visits.views + 1, last_at = now();
end $$;
revoke all on function public.registrar_visita(text, text, text) from public;
grant execute on function public.registrar_visita(text, text, text) to anon, authenticated;

-- Relatório: só para quem está logado no painel.
create or replace function public.relatorio_visitas(p_dias integer default 30)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare ini date; fim date := (now() at time zone 'America/Sao_Paulo')::date; res jsonb;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'authenticated' then
    raise exception 'Acesso restrito' using errcode = '42501';
  end if;
  p_dias := least(greatest(coalesce(p_dias, 30), 1), 365);
  ini := fim - (p_dias - 1);
  select jsonb_build_object(
    'dias', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'dia', g.d::date, 'visitantes', coalesce(v.vis, 0), 'visitas', coalesce(v.vws, 0))
               order by g.d), '[]'::jsonb)
        from generate_series(ini::timestamp, fim::timestamp, interval '1 day') as g(d)
        left join (select day, count(*) as vis, sum(views) as vws
                     from public.site_visits where day between ini and fim group by day) v
               on v.day = g.d::date),
    'total_visitantes', (select count(distinct visitor) from public.site_visits where day between ini and fim),
    'total_visitas',    (select coalesce(sum(views), 0)  from public.site_visits where day between ini and fim),
    'origens', (
      select coalesce(jsonb_agg(jsonb_build_object('origem', origem, 'visitantes', n) order by n desc), '[]'::jsonb)
        from (select origem, count(*) as n from public.site_visits
               where day between ini and fim group by origem) o),
    'dispositivos', (
      select coalesce(jsonb_agg(jsonb_build_object('dispositivo', dispositivo, 'visitantes', n) order by n desc), '[]'::jsonb)
        from (select dispositivo, count(*) as n from public.site_visits
               where day between ini and fim group by dispositivo) x),
    'desde', (select min(day) from public.site_visits)
  ) into res;
  return res;
end $$;
revoke all on function public.relatorio_visitas(integer) from public;
grant execute on function public.relatorio_visitas(integer) to authenticated;

-- Financeiro da corrida: lançamento de despesas e receitas, pagas ou não.
-- Pode rodar de novo sem problema. Não depende dos outros arquivos.
-- Quem vê e lança: usuários logados no painel. Só o marcelo apaga.

create table if not exists public.finance_entries (
  id          bigint generated always as identity primary key,
  tipo        text    not null check (tipo in ('receita','despesa')),
  descricao   text    not null check (char_length(btrim(descricao)) between 1 and 120),
  categoria   text    not null default 'Outras' check (char_length(categoria) <= 60),
  parte       text    check (parte is null or char_length(parte) <= 120),   -- fornecedor ou quem pagou
  valor       numeric(12,2) not null check (valor > 0 and valor < 100000000),
  data        date    not null default ((now() at time zone 'America/Sao_Paulo')::date),
  pago        boolean not null default false,
  pago_em     date,
  criado_por  text,
  criado_em   timestamptz not null default now()
);

alter table public.finance_entries enable row level security;

drop policy if exists "admin le financeiro" on public.finance_entries;
create policy "admin le financeiro" on public.finance_entries
  for select to authenticated using (true);

drop policy if exists "admin lanca financeiro" on public.finance_entries;
create policy "admin lanca financeiro" on public.finance_entries
  for insert to authenticated with check (true);

drop policy if exists "admin altera financeiro" on public.finance_entries;
create policy "admin altera financeiro" on public.finance_entries
  for update to authenticated using (true) with check (true);

drop policy if exists "marcelo apaga financeiro" on public.finance_entries;
create policy "marcelo apaga financeiro" on public.finance_entries
  for delete to authenticated
  using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');

-- Preenche quem lançou e a data do pagamento automaticamente.
create or replace function public.finance_entries_guard()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    new.criado_por := coalesce(auth.jwt() ->> 'email', 'sql');
    new.criado_em := now();
  else
    new.criado_por := old.criado_por;
    new.criado_em := old.criado_em;
  end if;
  new.descricao := btrim(new.descricao);
  if new.pago then
    new.pago_em := coalesce(new.pago_em, (now() at time zone 'America/Sao_Paulo')::date);
  else
    new.pago_em := null;
  end if;
  return new;
end $$;

drop trigger if exists finance_entries_guard on public.finance_entries;
create trigger finance_entries_guard before insert or update on public.finance_entries
  for each row execute function public.finance_entries_guard();

-- O público (anon) não acessa nada desta tabela.
revoke all on public.finance_entries from anon;

-- Registro de tentativas de inscrição que FALHARAM (para o admin chamar a pessoa no WhatsApp).
-- Pode rodar de novo sem problema. Não depende dos outros arquivos.

create table if not exists public.registration_attempts (
  id         bigint generated always as identity primary key,
  criado_em  timestamptz not null default now(),
  nome       text,
  telefone   text,
  etapa      text,     -- 'comprovante' (seguiu sem ele) ou 'inscricao' (não foi gravada)
  erro       text,
  navegador  text
);
alter table public.registration_attempts enable row level security;

drop policy if exists "admin le tentativas" on public.registration_attempts;
create policy "admin le tentativas" on public.registration_attempts
  for select to authenticated using (true);

drop policy if exists "marcelo apaga tentativas" on public.registration_attempts;
create policy "marcelo apaga tentativas" on public.registration_attempts
  for delete to authenticated using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');

-- O site chama esta função quando algo dá errado (o público não lê nada da tabela).
create or replace function public.registrar_tentativa(
  p_nome text, p_telefone text, p_etapa text, p_erro text, p_navegador text default null)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  insert into public.registration_attempts (nome, telefone, etapa, erro, navegador)
  values (left(coalesce(p_nome, ''), 120),
          left(regexp_replace(coalesce(p_telefone, ''), '\D', '', 'g'), 20),
          left(coalesce(p_etapa, ''), 40),
          left(coalesce(p_erro, ''), 500),
          left(coalesce(p_navegador, ''), 200));
end $$;
revoke all on function public.registrar_tentativa(text, text, text, text, text) from public;
grant execute on function public.registrar_tentativa(text, text, text, text, text) to anon, authenticated;

-- Aceita também 'image/jpg' e 'image/heif' e fotos de até 10 MB na pasta de comprovantes.
update storage.buckets
   set file_size_limit = 10485760,
       allowed_mime_types = array['image/jpeg','image/jpg','image/png','image/webp','image/heic','image/heif','application/pdf']
 where id = 'comprovantes';

-- ===== seguranca.sql =====
-- Faxina de segurança (pode rodar quantas vezes quiser).
-- Funções de gatilho só rodam dentro do banco: ninguém de fora precisa chamá-las.
revoke execute on function public.registrations_guard() from public, anon, authenticated;
revoke execute on function public.registrations_pay_guard() from public, anon, authenticated;
revoke execute on function public.finance_entries_guard() from public, anon, authenticated;
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
-- Relatório de visitas: só para quem está logado no painel.
revoke execute on function public.relatorio_visitas(integer) from public, anon;
grant execute on function public.relatorio_visitas(integer) to authenticated;

-- ===== protecao-reset.sql =====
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

-- ===== consulta-inscricao.sql =====
-- Consulta pública da inscrição pelo celular (pode rodar quantas vezes quiser).
-- Requer protecao-reset.sql (lixeira).
alter table public.registrations_lixeira add column if not exists motivo text not null default 'removida';

-- A lixeira passa a separar "removida pelo admin" de "reset anual".
create or replace function public.registrations_delete_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare n int; rst boolean := coalesce(current_setting('corrida.reset_ok', true), '') = 'sim';
begin
  select count(*) into n from velhas;
  if n > 3 and not rst then
    raise exception 'Apagar várias inscrições de uma vez exige a senha do marcelo (botão Reset do painel).' using errcode = '42501';
  end if;
  insert into public.registrations_lixeira (apagado_por, inscricao_id, dados, motivo)
  select coalesce(auth.jwt() ->> 'email', 'sql'), v.id, to_jsonb(v), case when rst then 'reset' else 'removida' end from velhas v;
  return null;
end $$;
revoke execute on function public.registrations_delete_guard() from public, anon, authenticated;

create or replace function public.consultar_inscricao(p_phone text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare d text := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'); k text; ativas jsonb; exp jsonb; st jsonb;
begin
  perform pg_sleep(0.3);
  if length(d) < 10 then return jsonb_build_object('ok', false, 'motivo', 'telefone'); end if;
  k := right(d, 8);
  select coalesce(jsonb_agg(jsonb_build_object(
      'nome', initcap(split_part(btrim(r.first_name), ' ', 1)) || coalesce(' ' || upper(left(btrim(r.last_name), 1)) || '.', ''),
      'status', r.payment_status, 'valor', r.amount, 'inscrito_em', r.created_at,
      'confirmado_em', r.paid_at, 'aviso', r.payment_notice, 'aviso_em', r.payment_notice_at,
      'tem_comprovante', r.file_url is not null and r.file_url <> 'ISENTO') order by r.created_at), '[]')
    into ativas from public.registrations r
   where right(regexp_replace(coalesce(r.phone, ''), '\D', '', 'g'), 8) = k;
  select coalesce(jsonb_agg(jsonb_build_object(
      'nome', initcap(split_part(btrim(x.dados->>'first_name'), ' ', 1)) || coalesce(' ' || upper(left(btrim(x.dados->>'last_name'), 1)) || '.', ''),
      'inscrito_em', x.dados->>'created_at', 'removida_em', x.apagado_em) order by x.apagado_em), '[]')
    into exp from (
      select distinct on (l.inscricao_id) l.* from public.registrations_lixeira l
       where l.motivo = 'removida'
         and right(regexp_replace(coalesce(l.dados->>'phone', ''), '\D', '', 'g'), 8) = k
         and l.inscricao_id not in (select id from public.registrations)
         and not exists (select 1 from public.registrations r
                          where right(regexp_replace(coalesce(r.phone, ''), '\D', '', 'g'), 8) = k
                            and lower(split_part(btrim(r.first_name), ' ', 1)) = lower(split_part(btrim(l.dados->>'first_name'), ' ', 1))
                            and r.created_at > l.apagado_em)
       order by l.inscricao_id, l.apagado_em desc) x;
  st := public.inscricoes_status();
  return jsonb_build_object('ok', true, 'ativas', ativas, 'expiradas', exp,
    'aberta', st->'aberta', 'valor_atual', st->'valor', 'lote_atual', st->'lote');
end $$;
revoke execute on function public.consultar_inscricao(text) from public;
grant execute on function public.consultar_inscricao(text) to anon, authenticated;

-- ===== editar-inscricao.sql =====
-- Corrigir dados ou transferir uma inscrição para outra pessoa (pode rodar quantas vezes quiser).
-- Só quem está logado no painel consegue usar. Tudo fica registrado no histórico.

create table if not exists public.registration_changes (
  id bigint generated always as identity primary key,
  criado_em timestamptz not null default now(),
  inscricao_id bigint not null,
  feito_por text,
  tipo text not null check (tipo in ('correcao','transferencia')),
  antes jsonb not null,
  depois jsonb not null,
  motivo text
);
alter table public.registration_changes enable row level security;
drop policy if exists "admin le historico" on public.registration_changes;
create policy "admin le historico" on public.registration_changes
  for select to authenticated using (true);
revoke all on public.registration_changes from anon;
revoke insert, update, delete on public.registration_changes from authenticated;
grant select on public.registration_changes to authenticated;

create or replace function public.editar_inscricao(
  p_id bigint, p_tipo text, p_first text, p_last text, p_phone text,
  p_email text, p_birth date, p_motivo text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r public.registrations;
  f text := btrim(coalesce(p_first, ''));
  l text := btrim(coalesce(p_last, ''));
  ph text := btrim(coalesce(p_phone, ''));
  em text := nullif(btrim(coalesce(p_email, '')), '');
  antes jsonb; depois jsonb; novo_pagador text;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'authenticated' then
    raise exception 'Acesso restrito' using errcode = '42501';
  end if;
  if p_tipo not in ('correcao', 'transferencia') then
    raise exception 'Tipo inválido';
  end if;
  select * into r from public.registrations where id = p_id for update;
  if not found then raise exception 'Inscrição não encontrada'; end if;

  if char_length(f) < 2 or char_length(f) > 60 or char_length(l) < 2 or char_length(l) > 80 then
    raise exception 'Informe nome e sobrenome';
  end if;
  if length(regexp_replace(ph, '\D', '', 'g')) < 10 or length(regexp_replace(ph, '\D', '', 'g')) > 15 then
    raise exception 'Informe um WhatsApp válido, com DDD';
  end if;
  if em is not null and (char_length(em) > 120 or em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then
    raise exception 'E-mail inválido';
  end if;
  if p_birth is null then
    if not (p_tipo = 'correcao' and r.birth_date is null) then
      raise exception 'Informe a data de nascimento';
    end if;
  else
    if p_birth < date '1900-01-01' or p_birth > current_date then
      raise exception 'Data de nascimento inválida';
    end if;
    if (p_birth + interval '18 years')::date > date '2026-12-23' then
      raise exception 'Só maiores de 18 anos podem participar';
    end if;
  end if;
  if f = btrim(r.first_name) and l = btrim(r.last_name) and ph = coalesce(r.phone, '')
     and em is not distinct from r.email and p_birth is not distinct from r.birth_date then
    raise exception 'Nada foi alterado';
  end if;

  antes := jsonb_build_object('first_name', r.first_name, 'last_name', r.last_name, 'phone', r.phone,
    'email', r.email, 'birth_date', r.birth_date, 'payer_name', r.payer_name);

  -- Na transferência, quem já pagou fica registrado como "Conta de: nome antigo".
  novo_pagador := r.payer_name;
  if p_tipo = 'transferencia' and r.payer_name is null
     and (r.payment_status = 'pago' or r.payment_notice is not null
          or coalesce(r.file_url, '') like 'https://%') then
    novo_pagador := left(btrim(r.first_name || ' ' || r.last_name), 80);
  end if;

  update public.registrations set
    first_name = f, last_name = l, phone = ph, email = em, birth_date = p_birth,
    payer_name = novo_pagador,
    accepted_rules = case when p_tipo = 'transferencia' then true else accepted_rules end,
    accepted_at = case when p_tipo = 'transferencia' then now() else accepted_at end
  where id = p_id;

  depois := jsonb_build_object('first_name', f, 'last_name', l, 'phone', ph,
    'email', em, 'birth_date', p_birth, 'payer_name', novo_pagador);
  insert into public.registration_changes (inscricao_id, feito_por, tipo, antes, depois, motivo)
  values (p_id, coalesce(auth.jwt() ->> 'email', 'sql'), p_tipo, antes, depois,
          nullif(left(btrim(coalesce(p_motivo, '')), 200), ''));
  return jsonb_build_object('ok', true, 'tipo', p_tipo);
end $$;
revoke execute on function public.editar_inscricao(bigint, text, text, text, text, text, date, text) from public, anon;
grant execute on function public.editar_inscricao(bigint, text, text, text, text, text, date, text) to authenticated;
-- Faz a API do Supabase enxergar a função nova na hora.
notify pgrst, 'reload schema';

-- ===== lista-espera.sql =====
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

-- ===== lista-espera-liberar.sql =====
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

-- ===== admin-inscricao.sql =====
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

-- ===== etiquetas.sql =====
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

-- ===== lista-espera-limite.sql =====
-- Admin escolhe quantas vagas tem a lista de espera (padrão 10). Pode rodar de novo sem problema.
-- Rode DEPOIS do lista-espera.sql (ou rode o tudo.sql inteiro).

create table if not exists public.waitlist_config (
  id     int primary key check (id = 1),
  limite int not null default 10 check (limite between 1 and 500)
);
insert into public.waitlist_config (id, limite) values (1, 10) on conflict (id) do nothing;

alter table public.waitlist_config enable row level security;
revoke all on public.waitlist_config from anon, authenticated;
grant select, insert, update on public.waitlist_config to authenticated;
drop policy if exists "admin le limite espera" on public.waitlist_config;
create policy "admin le limite espera" on public.waitlist_config for select to authenticated using (true);
drop policy if exists "admin cria limite espera" on public.waitlist_config;
create policy "admin cria limite espera" on public.waitlist_config for insert to authenticated with check (id = 1);
drop policy if exists "admin muda limite espera" on public.waitlist_config;
create policy "admin muda limite espera" on public.waitlist_config for update to authenticated using (id = 1) with check (id = 1);

-- A função que o resto do sistema usa passa a ler o número escolhido pelo admin.
create or replace function public.lista_espera_limite() returns int
language sql stable security definer set search_path = public as $$
  select coalesce((select limite from public.waitlist_config where id = 1), 10)
$$;
revoke all on function public.lista_espera_limite() from public;
grant execute on function public.lista_espera_limite() to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== convite.sql =====
-- Convite secreto: o admin cria um link e envia para quem quiser se inscrever, mesmo com as vagas
-- esgotadas ou as inscrições encerradas. Cada convite tem limite de usos (padrão 1) e pode vencer.
-- Rode DEPOIS de lista-espera-liberar.sql e admin-inscricao.sql (ou rode o tudo.sql inteiro).
-- Pode rodar de novo sem problema.
-- ATENÇÃO: reescreve a trava registrations_guard(). Se rodar de novo aviso-pagamento.sql,
-- lista-espera-liberar.sql ou admin-inscricao.sql, rode este arquivo logo depois.

create table if not exists public.convites (
  id         bigint generated always as identity primary key,
  token      text not null unique default (replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-','')),
  nome       text check (nome is null or char_length(nome) <= 60),
  usos_max   int  not null default 1 check (usos_max between 1 and 500),
  usos       int  not null default 0 check (usos >= 0),
  expira_em  timestamptz,
  ativo      boolean not null default true,
  criado_por text,
  criado_em  timestamptz not null default now()
);

alter table public.registrations add column if not exists convite_token text;
alter table public.registrations add column if not exists convite_id bigint;

alter table public.convites enable row level security;
revoke all on public.convites from anon, authenticated;
grant select, insert, delete on public.convites to authenticated;
grant update (ativo) on public.convites to authenticated;
drop policy if exists "admin le convites" on public.convites;
create policy "admin le convites" on public.convites for select to authenticated using (true);
drop policy if exists "admin cria convites" on public.convites;
create policy "admin cria convites" on public.convites for insert to authenticated with check (true);
drop policy if exists "admin revoga convites" on public.convites;
create policy "admin revoga convites" on public.convites for update to authenticated using (true) with check (true);
drop policy if exists "marcelo apaga convites" on public.convites;
create policy "marcelo apaga convites" on public.convites
  for delete to authenticated using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');

create or replace function public.convites_autor() returns trigger
language plpgsql security definer set search_path = public as $$
begin new.criado_por := coalesce(auth.jwt() ->> 'email', 'sql'); new.usos := 0; return new; end $$;
revoke all on function public.convites_autor() from public, anon, authenticated;
drop trigger if exists convites_autor on public.convites;
create trigger convites_autor before insert on public.convites
  for each row execute function public.convites_autor();

-- A pessoa abre o link e o site confere se o convite vale (sem expor nada além do necessário).
create or replace function public.consultar_convite(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare c public.convites; st jsonb;
begin
  select * into c from public.convites where token = coalesce(p_token, '');
  if c.id is null then return jsonb_build_object('ok', true, 'valido', false, 'motivo', 'invalido'); end if;
  if not c.ativo then return jsonb_build_object('ok', true, 'valido', false, 'motivo', 'revogado'); end if;
  if c.expira_em is not null and c.expira_em <= now() then
    return jsonb_build_object('ok', true, 'valido', false, 'motivo', 'expirado'); end if;
  if c.usos >= c.usos_max then return jsonb_build_object('ok', true, 'valido', false, 'motivo', 'usado'); end if;
  st := public.inscricoes_status();
  return jsonb_build_object('ok', true, 'valido', true, 'nome', c.nome, 'restam', c.usos_max - c.usos,
    'valor', case when coalesce((st->>'aberta')::boolean, false) then (st->>'valor')::numeric
                  else public.espera_valor() end);
end $$;
revoke all on function public.consultar_convite(text) from public;
grant execute on function public.consultar_convite(text) to anon, authenticated;

-- Trava da inscrição: igual à versão atual, com a exceção do convite secreto.
create or replace function public.registrations_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare s public.registration_settings; sob boolean; current_price numeric; status jsonb;
        wid bigint; da_espera boolean := false; adm boolean; cid bigint; conv boolean := false;
begin
  perform pg_advisory_xact_lock(7777);
  -- Inscrição extra feita por admin logado (via admin_inscrever): vale mesmo com vagas esgotadas ou encerradas.
  adm := coalesce(current_setting('corrida.admin_ok', true), '') = 'sim'
         and coalesce(auth.jwt() ->> 'role', '') = 'authenticated';
  -- Convite secreto: vale mesmo com vagas esgotadas ou encerradas. O token nunca fica gravado na inscrição.
  if new.convite_token is not null and not adm then
    select id into cid from public.convites
     where token = new.convite_token and ativo and (expira_em is null or expira_em > now()) and usos < usos_max
     for update;
    if cid is null then
      raise exception 'Convite inválido, vencido ou já utilizado' using errcode = 'P0001';
    end if;
    conv := true;
  end if;
  new.convite_token := null;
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
    if not da_espera and not adm and not conv then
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
                        when da_espera or ((adm or conv) and not coalesce((status->>'aberta')::boolean,false)) then public.espera_valor()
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
  if conv then
    update public.convites set usos = usos + 1 where id = cid;
    new.convite_id := cid;
  end if;
  return new;
end $$;
notify pgrst, 'reload schema';

-- ===== lista-espera-encerrar.sql =====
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

-- ===== cortesia.sql =====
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

-- ===== cortesia-marcar.sql =====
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

-- ===== cidade.sql =====
-- Cidade do inscrito (obrigatória no formulário a partir de agora / 2027).
-- Pode rodar de novo sem problema. Não mexe em nenhuma trava.
alter table public.registrations add column if not exists cidade text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'registrations_cidade_tam') then
    alter table public.registrations add constraint registrations_cidade_tam
      check (cidade is null or char_length(cidade) <= 80) not valid;
  end if;
end $$;
notify pgrst, 'reload schema';


-- ===== bares.sql =====
-- Consumo nos bares do percurso: o que cada bar serviu (caixa, lata ou outro),
-- quantidade e valor unitário. Pode rodar de novo sem problema.
-- Quem vê e lança: usuários logados no painel. Só o marcelo apaga lançamentos.

create table if not exists public.bares (
  id     int  primary key check (id between 1 and 12),
  nome   text not null check (char_length(btrim(nome)) between 1 and 60),
  ordem  int  not null default 0
);
insert into public.bares (id, nome, ordem) values
  (1, 'Bar Serrano', 1), (2, 'Bar Alvorada', 2), (3, 'Bar do Amauri', 3),
  (4, 'Bar Bela Vista', 4), (5, 'Braca''s Beer', 5), (6, '6º bar', 6)
on conflict (id) do nothing;

create table if not exists public.bar_lancamentos (
  id               bigint generated always as identity primary key,
  bar_id           int     not null references public.bares(id) on delete cascade,
  tipo             text    not null check (tipo in ('caixa','lata','outro')),
  descricao        text    check (descricao is null or char_length(descricao) <= 80),
  quantidade       numeric(10,2) not null check (quantidade > 0 and quantidade < 100000),
  valor_unit       numeric(10,2) not null check (valor_unit >= 0 and valor_unit < 1000000),
  latas_por_caixa  int     check (latas_por_caixa is null or latas_por_caixa between 1 and 100),
  criado_por       text    default (auth.jwt() ->> 'email'),
  criado_em        timestamptz not null default now()
);

alter table public.bares enable row level security;
alter table public.bar_lancamentos enable row level security;

drop policy if exists "admin le bares" on public.bares;
create policy "admin le bares" on public.bares for select to authenticated using (true);
drop policy if exists "admin renomeia bares" on public.bares;
create policy "admin renomeia bares" on public.bares for update to authenticated using (true) with check (true);

drop policy if exists "admin le consumo" on public.bar_lancamentos;
create policy "admin le consumo" on public.bar_lancamentos for select to authenticated using (true);
drop policy if exists "admin lanca consumo" on public.bar_lancamentos;
create policy "admin lanca consumo" on public.bar_lancamentos for insert to authenticated with check (true);
drop policy if exists "marcelo apaga consumo" on public.bar_lancamentos;
create policy "marcelo apaga consumo" on public.bar_lancamentos for delete to authenticated
  using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');

revoke all on public.bares, public.bar_lancamentos from anon;
grant select, update (nome) on public.bares to authenticated;
grant select, insert, delete on public.bar_lancamentos to authenticated;
notify pgrst, 'reload schema';


-- ===== bares-pago.sql =====
-- Bares: tipo "garrafa" nos lançamentos e marcação de PAGO por bar.
-- Rode DEPOIS do bares.sql (ou rode o tudo.sql inteiro). Pode rodar de novo sem problema.

alter table public.bar_lancamentos drop constraint if exists bar_lancamentos_tipo_check;
alter table public.bar_lancamentos add constraint bar_lancamentos_tipo_check
  check (tipo in ('garrafa','caixa','lata','outro'));

alter table public.bares add column if not exists pago boolean not null default false;
alter table public.bares add column if not exists pago_em timestamptz;
alter table public.bares add column if not exists pago_por text;

-- Preenche data e quem marcou como pago automaticamente.
create or replace function public.bares_pago_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if new.pago is distinct from old.pago then
    if new.pago then new.pago_em := now(); new.pago_por := coalesce(auth.jwt() ->> 'email', 'sql');
    else new.pago_em := null; new.pago_por := null; end if;
  else
    new.pago_em := old.pago_em; new.pago_por := old.pago_por;
  end if;
  return new;
end $$;
drop trigger if exists bares_pago_guard on public.bares;
create trigger bares_pago_guard before update on public.bares
  for each row execute function public.bares_pago_guard();

grant update (nome, pago) on public.bares to authenticated;
notify pgrst, 'reload schema';


-- ===== temporada-2027.sql =====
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


-- ===== pre-inscricao-2027.sql =====
-- Pré-inscrição 2027, só para quem está na lista de 2026 (conferido pelo WhatsApp com DDD).
-- Tudo em tabelas próprias: não altera inscrições, financeiro, bares nem nenhuma trava existente.
-- Pode rodar de novo sem problema.

-- Compara telefones por DDD + 8 últimos números (ignora +55, zero na frente e o nono dígito).
create or replace function public.tel_chave(t text) returns text
language plpgsql immutable set search_path = '' as $$
declare d text := ltrim(regexp_replace(coalesce(t, ''), '\D', '', 'g'), '0');
begin
  if length(d) in (12, 13) and left(d, 2) = '55' then d := substr(d, 3); end if;
  if length(d) not in (10, 11) then return null; end if;
  return left(d, 2) || right(d, 8);
end $$;

-- Cópia da lista de 2026: continua valendo mesmo depois de zerar as inscrições.
create table if not exists public.lista_2026 (
  id           bigint generated always as identity primary key,
  inscricao_id bigint unique,              -- vazio quando o admin libera um número à mão
  nome         text,
  tel_chave    text not null,
  criado_por   text,
  criado_em    timestamptz not null default now()
);
create index if not exists lista_2026_tel on public.lista_2026 (tel_chave);

-- Dados de 2026 que já vêm preenchidos na página.
alter table public.lista_2026 add column if not exists first_name text;
alter table public.lista_2026 add column if not exists last_name text;
alter table public.lista_2026 add column if not exists email text;
alter table public.lista_2026 add column if not exists cidade text;
alter table public.lista_2026 add column if not exists birth_date date;
alter table public.lista_2026 add column if not exists modality text;

insert into public.lista_2026 (inscricao_id, nome, tel_chave, criado_por, first_name, last_name, email, cidade, birth_date, modality)
select r.id, btrim(concat_ws(' ', r.first_name, r.last_name)), public.tel_chave(r.phone), 'lista 2026',
       btrim(r.first_name), btrim(r.last_name), nullif(btrim(to_jsonb(r) ->> 'email'), ''), nullif(btrim(to_jsonb(r) ->> 'cidade'), ''),
       (to_jsonb(r) ->> 'birth_date')::date, case when to_jsonb(r) ->> 'modality' = 'sobrio' then 'sobrio' else 'cerveja' end
  from public.registrations r
 where r.created_at < timestamptz '2027-01-01 00:00-03' and public.tel_chave(r.phone) is not null
on conflict (inscricao_id) do update
   set first_name = excluded.first_name, last_name = excluded.last_name, email = excluded.email,
       cidade = excluded.cidade, birth_date = excluded.birth_date, modality = excluded.modality
 where lista_2026.first_name is null;

create table if not exists public.preinscricoes_2027 (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  first_name text not null check (char_length(first_name) between 2 and 60),
  last_name  text not null check (char_length(last_name) between 2 and 80),
  phone      text not null,
  tel_chave  text not null,
  email      text check (email is null or char_length(email) <= 120),
  cidade     text not null check (char_length(cidade) between 2 and 80),
  birth_date date not null,
  modality   text not null check (modality in ('cerveja', 'sobrio'))
);
alter table public.preinscricoes_2027 add column if not exists lista_id bigint;
create index if not exists preinscricoes_2027_tel on public.preinscricoes_2027 (tel_chave);

alter table public.registration_settings add column if not exists pre2027_aberta boolean not null default true;

alter table public.lista_2026 enable row level security;
alter table public.preinscricoes_2027 enable row level security;
revoke all on public.lista_2026, public.preinscricoes_2027 from anon, authenticated;
grant select on public.lista_2026 to authenticated;
grant select, delete on public.preinscricoes_2027 to authenticated;
drop policy if exists "admin le lista 2026" on public.lista_2026;
create policy "admin le lista 2026" on public.lista_2026 for select to authenticated using (true);
drop policy if exists "admin le pre 2027" on public.preinscricoes_2027;
create policy "admin le pre 2027" on public.preinscricoes_2027 for select to authenticated using (true);
drop policy if exists "marcelo apaga pre 2027" on public.preinscricoes_2027;
create policy "marcelo apaga pre 2027" on public.preinscricoes_2027
  for delete to authenticated using ((auth.jwt() ->> 'email') = 'marcelo@corridanoel.com');

-- Passo 1 da página: o número está na lista? Devolve os dados de 2026 para preencher o formulário.
-- Nascimento e e-mail saem mascarados, porque qualquer um pode digitar o número de outra pessoa.
create or replace function public.pre2027_consultar(p_phone text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k text := public.tel_chave(p_phone); lib int; fei int; ps jsonb;
begin
  perform pg_sleep(0.3);
  if not coalesce((select pre2027_aberta from public.registration_settings where id = 1), true) then
    return jsonb_build_object('ok', false, 'motivo', 'fechada');
  end if;
  if k is null then return jsonb_build_object('ok', false, 'motivo', 'telefone'); end if;
  select count(*) into lib from public.lista_2026 where tel_chave = k;
  select count(*) into fei from public.preinscricoes_2027 where tel_chave = k;
  if lib = 0 then return jsonb_build_object('ok', false, 'motivo', 'fora_da_lista'); end if;
  if fei >= lib then return jsonb_build_object('ok', false, 'motivo', 'ja_feita', 'feitas', fei); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id,
      'nome', coalesce(l.first_name, split_part(l.nome, ' ', 1), ''),
      'sobrenome', coalesce(l.last_name, btrim(substr(l.nome, length(split_part(l.nome, ' ', 1)) + 1)), ''),
      'cidade', coalesce(l.cidade, ''), 'modalidade', coalesce(l.modality, 'cerveja'),
      'nascimento', '••/••/' || to_char(l.birth_date, 'YYYY'),
      'email', left(l.email, 1) || '•••@' || split_part(l.email, '@', 2)) order by l.id), '[]') into ps
    from public.lista_2026 l
   where l.tel_chave = k
     and not exists (select 1 from public.preinscricoes_2027 p where p.lista_id = l.id
                      or (p.lista_id is null and p.tel_chave = k and lower(p.first_name || ' ' || p.last_name) = lower(l.nome)));
  return jsonb_build_object('ok', true, 'restam', lib - fei, 'feitas', fei, 'pessoas', ps);
end $$;

-- Passo 2: grava. Confere o número de novo no banco; um WhatsApp usado por 2 inscritos em 2026 vale para 2.
-- p_lista = pessoa escolhida na lista de 2026. Nascimento ou e-mail nulos = manter o de 2026.
drop function if exists public.pre2027_inscrever(text, text, text, date, text, text, text);
create or replace function public.pre2027_inscrever(
  p_phone text, p_first text, p_last text, p_birth date, p_cidade text, p_modality text,
  p_email text default null, p_lista bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare st jsonb; k text := public.tel_chave(p_phone); fn text := regexp_replace(btrim(coalesce(p_first, '')), '\s+', ' ', 'g');
        ln text := regexp_replace(btrim(coalesce(p_last, '')), '\s+', ' ', 'g'); ci text := regexp_replace(btrim(coalesce(p_cidade, '')), '\s+', ' ', 'g');
        l public.lista_2026; nasc date := p_birth; em text := p_email;
begin
  perform pg_advisory_xact_lock(7772027);
  st := public.pre2027_consultar(p_phone);
  if not (st ->> 'ok')::boolean then return st; end if;
  if p_lista is not null then
    select * into l from public.lista_2026 where id = p_lista and tel_chave = k;
    if l.id is null then raise exception 'Digite o seu WhatsApp de novo.'; end if;
    if exists (select 1 from public.preinscricoes_2027 where lista_id = l.id) then
      return jsonb_build_object('ok', false, 'motivo', 'ja_feita');
    end if;
    nasc := coalesce(nasc, l.birth_date); em := coalesce(em, l.email);
  end if;
  if char_length(fn) not between 2 and 60 or char_length(ln) not between 2 and 80 then raise exception 'Digite nome e sobrenome.'; end if;
  if char_length(ci) not between 2 and 80 then raise exception 'Informe a cidade.'; end if;
  if coalesce(p_modality, '') not in ('cerveja', 'sobrio') then raise exception 'Escolha com cerveja ou só corrida.'; end if;
  if nasc is null or nasc < date '1900-01-01' or nasc > current_date then raise exception 'Data de nascimento inválida.'; end if;
  if (nasc + interval '18 years')::date > date '2027-12-23' then raise exception 'Só maiores de 18 anos podem participar.'; end if;
  if exists (select 1 from public.preinscricoes_2027
              where tel_chave = k and lower(first_name) = lower(fn) and lower(last_name) = lower(ln)) then
    return jsonb_build_object('ok', false, 'motivo', 'ja_feita');
  end if;
  insert into public.preinscricoes_2027 (first_name, last_name, phone, tel_chave, email, cidade, birth_date, modality, lista_id)
  values (fn, ln, regexp_replace(p_phone, '\D', '', 'g'), k, nullif(btrim(coalesce(em, '')), ''), ci, nasc, p_modality, p_lista);
  return jsonb_build_object('ok', true, 'restam', (st ->> 'restam')::int - 1);
end $$;

-- Admin libera um número que não estava na lista (trocou de celular, por exemplo).
create or replace function public.pre2027_liberar(p_phone text, p_nome text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k text := public.tel_chave(p_phone);
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'authenticated' then raise exception 'Só o admin logado pode liberar.'; end if;
  if k is null then raise exception 'Digite o WhatsApp com DDD.'; end if;
  insert into public.lista_2026 (nome, tel_chave, criado_por)
  values (left(nullif(btrim(coalesce(p_nome, '')), ''), 120), k, coalesce(auth.jwt() ->> 'email', 'admin'));
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.pre2027_consultar(text) from public;
revoke all on function public.pre2027_inscrever(text, text, text, date, text, text, text, bigint) from public;
revoke all on function public.pre2027_liberar(text, text) from public, anon;
grant execute on function public.pre2027_consultar(text) to anon, authenticated;
grant execute on function public.pre2027_inscrever(text, text, text, date, text, text, text, bigint) to anon, authenticated;
grant execute on function public.pre2027_liberar(text, text) to authenticated;
notify pgrst, 'reload schema';

-- Conferência: quantos inscritos de 2026 ficaram liberados e quantos estão com telefone sem DDD/errado.
select (select count(*) from public.lista_2026) as liberados,
       (select count(*) from public.registrations r where r.created_at < timestamptz '2027-01-01 00:00-03'
          and public.tel_chave(r.phone) is null) as telefone_invalido;

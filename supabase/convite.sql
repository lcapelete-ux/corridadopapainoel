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

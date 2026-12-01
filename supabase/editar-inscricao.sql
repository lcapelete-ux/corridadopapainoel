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

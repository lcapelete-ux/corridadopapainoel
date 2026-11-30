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

-- DIAGNÓSTICO (só leitura): por que algumas inscrições não estão sendo gravadas?
-- Cole no SQL Editor, clique em Run e mande o resultado (uma linha com um JSON).
select jsonb_build_object(
  'status_publico',         public.inscricoes_status(),
  'inscricoes_total',       (select count(*) from public.registrations),
  'inscricoes_48h',         (select count(*) from public.registrations where created_at > now() - interval '48 hours'),
  'config',                 (select to_jsonb(s) - 'payment_info' - 'pix_key' from public.registration_settings s where id = 1),
  'pasta_comprovantes',     (select jsonb_build_object('limite_bytes', file_size_limit, 'tipos', allowed_mime_types)
                               from storage.buckets where id = 'comprovantes'),
  'comprovantes_sem_inscricao', (
      select coalesce(jsonb_agg(jsonb_build_object('arquivo', o.name, 'quando', o.created_at) order by o.created_at desc), '[]'::jsonb)
        from (select name, created_at from storage.objects o
               where bucket_id = 'comprovantes' and name not like 'pagamentos/%'
                 and not exists (select 1 from public.registrations r where r.file_url like '%/' || o.name)
               order by created_at desc limit 20) o),
  'funcoes', (select coalesce(jsonb_agg(proname order by proname), '[]'::jsonb) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
               where n.nspname = 'public' and proname in ('inscricoes_status','registrations_guard','avisar_pagamento','inscricoes_pix','inscricoes_lotes','registrar_tentativa'))
) as diagnostico;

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

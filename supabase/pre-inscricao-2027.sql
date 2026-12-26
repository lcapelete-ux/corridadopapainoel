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

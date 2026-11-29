-- Faxina de segurança (pode rodar quantas vezes quiser).
-- Funções de gatilho só rodam dentro do banco: ninguém de fora precisa chamá-las.
revoke execute on function public.registrations_guard() from public, anon, authenticated;
revoke execute on function public.registrations_pay_guard() from public, anon, authenticated;
revoke execute on function public.finance_entries_guard() from public, anon, authenticated;
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
-- Relatório de visitas: só para quem está logado no painel.
revoke execute on function public.relatorio_visitas(integer) from public, anon;
grant execute on function public.relatorio_visitas(integer) to authenticated;

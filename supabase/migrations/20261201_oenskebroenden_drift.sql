-- Susanne får Drift (niveau 4) "ligesom Stig" (Christian 1/12). Kørt som data:
--   insert into public.access_levels (email, level) values ('<Susannes mail>', 4) on conflict (email) do update set level = greatest(access_levels.level, 4);
-- Drift (niveau 4) med adgang til Ønskebrønden administrerer den sammen med administratoren:
-- henter fra det gamle regneark, henter som regneark, retter/lukker/sletter andres ønsker.
create or replace function private.wish_mgr() returns boolean
language sql stable security definer set search_path to 'public' as $$
  select private.is_admin() or (private.wish_access() and private.level() >= 4);
$$;
create or replace function public.wish_manager() returns boolean
language sql stable security definer set search_path to 'public' as $$ select private.wish_mgr(); $$;
revoke all on function public.wish_manager() from public, anon;
grant execute on function public.wish_manager() to authenticated;
-- wish_save og wish_done: "private.is_admin()" i ejer-tjekket er erstattet af "private.wish_mgr()"
do $$
declare d text;
begin
  d := pg_get_functiondef('public.wish_save(jsonb)'::regprocedure);
  execute replace(d, 'not private.is_admin()', 'not private.wish_mgr()');
  d := pg_get_functiondef('public.wish_done(uuid,boolean)'::regprocedure);
  execute replace(d, 'or private.is_admin()', 'or private.wish_mgr()');
end $$;
drop policy if exists "oensker slet" on public.wishes;
create policy "oensker slet" on public.wishes for delete
  using ((select private.wish_access()) and (created_by = auth.uid() or (select private.wish_mgr())));

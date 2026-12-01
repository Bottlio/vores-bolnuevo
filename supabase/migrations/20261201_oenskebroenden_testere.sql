-- Testere: udvalgte andelshavere, der kan se Ønskebrønden i testperioden (ud over administratoren).
-- 1/12: Susanne (står for AHbooking og ønskebrønden). Fjern en tester: delete from private.wish_testers where mail = '...';
create table if not exists private.wish_testers (mail text primary key, note text, created_at timestamptz default now());
insert into private.wish_testers (mail, note)
select lower(k.mail), 'Susanne – står for AHbooking og ønskebrønden (Christian 1/12)'
  from public.andel_kontakter k join public.andele a on a.id = k.andel_id
 where a.aktiv and k.navn = 'Susanne Kam Kristensen' and coalesce(k.mail,'') <> ''
on conflict do nothing;
create or replace function private.wish_access() returns boolean
language sql stable security definer set search_path to 'public' as $$
  select private.is_admin()
      or (private.wish_owner_ok() and exists (select 1 from private.wish_testers t where t.mail = lower(auth.jwt()->>'email')));
$$;

-- Telefonnumre fra andelshaverlisten for ens egen andel (vises ud for navnene under Vores andel)
create or replace function public.andel_tlf()
returns table(mail text, tlf text)
language sql stable security definer set search_path to 'public'
as $$
  select lower(k.mail), k.tlf
    from public.andel_kontakter k join public.andele a on a.id = k.andel_id
   where a.aktiv and coalesce(k.tlf,'') <> '' and coalesce(k.mail,'') <> ''
     and k.andel_id in (select m.andel_id from public.members m where m.user_id = auth.uid());
$$;
revoke all on function public.andel_tlf() from public, anon;
grant execute on function public.andel_tlf() to authenticated;

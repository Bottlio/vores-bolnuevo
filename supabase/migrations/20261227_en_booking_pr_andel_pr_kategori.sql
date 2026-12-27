-- Én booking pr. andel ad gangen PR. KATEGORI (cykler for sig, golfsæt for sig) – Christian 27/12 kl. 13.02
-- Kun Drift (niveau 4 i access_levels) er undtaget. Bookinger fra skærmen er ikke omfattet.
create or replace function private.en_booking_pr_andel()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  x record;
  k text;
begin
  if new.andel_id is null or coalesce(new.source, '') = 'skaerm' then return new; end if;
  if auth.uid() is null then return new; end if;
  if exists (select 1 from public.access_levels l join public.members m on lower(m.email) = l.email where m.user_id = auth.uid() and l.level >= 4) then return new; end if;
  select kind into k from public.equipment where id = new.equipment_id;
  select b.starts_at, b.ends_at into x
  from public.equipment_bookings b join public.equipment e on e.id = b.equipment_id
  where b.andel_id = new.andel_id
    and e.kind is not distinct from k
    and b.ends_at > now()
    and not (b.starts_at = new.starts_at and b.ends_at = new.ends_at and b.user_id is not distinct from new.user_id)
  order by b.starts_at
  limit 1;
  if found then
    raise exception 'EN_BOOKING|%|%|%', to_char(x.starts_at at time zone 'Europe/Madrid', 'YYYY-MM-DD"T"HH24:MI'), to_char(x.ends_at at time zone 'Europe/Madrid', 'HH24:MI'), coalesce(k, '')
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;

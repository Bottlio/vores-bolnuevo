-- Én booking pr. andel ad gangen (Finn 21/12, Christian 27/12: "byg det hele").
-- En andel må have én booking, der ikke er slut endnu. Én booking kan rumme flere ting (samme person, samme tidsrum).
-- Drift og administrator (niveau 4+) er undtaget. Bookinger fra skærmen (source = 'skaerm', ingen andel) er ikke omfattet.
create or replace function private.en_booking_pr_andel()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  x record;
begin
  if new.andel_id is null or coalesce(new.source, '') = 'skaerm' then return new; end if;
  if auth.uid() is null or private.level() >= 4 then return new; end if;
  select b.starts_at, b.ends_at into x
  from public.equipment_bookings b
  where b.andel_id = new.andel_id
    and b.ends_at > now()
    and not (b.starts_at = new.starts_at and b.ends_at = new.ends_at and b.user_id is not distinct from new.user_id)
  order by b.starts_at
  limit 1;
  if found then
    raise exception 'EN_BOOKING|%|%', to_char(x.starts_at at time zone 'Europe/Madrid', 'YYYY-MM-DD"T"HH24:MI'), to_char(x.ends_at at time zone 'Europe/Madrid', 'HH24:MI')
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;

drop trigger if exists en_booking_pr_andel on public.equipment_bookings;
create trigger en_booking_pr_andel before insert on public.equipment_bookings
  for each row execute function private.en_booking_pr_andel();

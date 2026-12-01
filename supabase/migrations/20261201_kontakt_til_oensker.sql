-- Når navn/tlf/mail rettes i andelshaverlisten (af personen selv eller af administratoren),
-- følger personens opslag i Ønskebrønden med. Rører ikke "Bekræftet".
create or replace function private.kontakt_til_oensker() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if coalesce(old.mail,'') <> '' and (new.navn, new.tlf, new.mail) is distinct from (old.navn, old.tlf, old.mail) then
    update public.wishes w set name = new.navn, tlf = new.tlf, mail = coalesce(new.mail, w.mail)
     where w.andel_id = old.andel_id and lower(w.mail) = lower(old.mail);
  end if;
  return new;
end $$;
drop trigger if exists kontakt_til_oensker on public.andel_kontakter;
create trigger kontakt_til_oensker after update on public.andel_kontakter
  for each row execute function private.kontakt_til_oensker();

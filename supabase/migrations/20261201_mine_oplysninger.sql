-- "Mine oplysninger" under Vores andel (Christian 1/12: "Enig, og lad os vente med at sende mails").
-- Andelshaveren kan selv rette navn, telefon og by på sin egen linje i andelshaverlisten. Mail kan ikke ændres her endnu.
-- Ens linje findes ud fra login-mailen på en af ens aktive andele.
create or replace function public.my_contact()
returns table (id uuid, andel_id uuid, andel_label text, navn text, mail text, tlf text, bynavn text)
language sql stable security definer set search_path to 'public' as $$
  select k.id, k.andel_id, a.lejlighed || '-' || a.nummer, k.navn, k.mail, k.tlf, k.bynavn
    from public.andel_kontakter k join public.andele a on a.id = k.andel_id
   where a.aktiv and lower(k.mail) = lower(auth.jwt()->>'email')
     and k.andel_id in (select m.andel_id from public.members m where m.user_id = auth.uid())
   order by a.lejlighed, a.nummer;
$$;
revoke all on function public.my_contact() from public, anon;
grant execute on function public.my_contact() to authenticated;

create or replace function public.my_contact_save(p_navn text, p_tlf text, p_bynavn text)
returns int language plpgsql security definer set search_path to 'public' as $$
declare n int; v_navn text := btrim(p_navn); v_tlf text := nullif(btrim(p_tlf), ''); v_by text := nullif(btrim(p_bynavn), '');
begin
  if v_navn is null or char_length(v_navn) < 2 or char_length(v_navn) > 80 then raise exception 'Skriv dit navn'; end if;
  if v_tlf is not null and (char_length(v_tlf) > 20 or v_tlf !~ '^[0-9 +()-]+$') then raise exception 'Telefonnummeret må kun indeholde tal, mellemrum og +'; end if;
  if v_by is not null and char_length(v_by) > 40 then raise exception 'Bynavnet er for langt'; end if;
  update public.andel_kontakter k set navn = v_navn, tlf = v_tlf, bynavn = v_by
   where lower(k.mail) = lower(auth.jwt()->>'email')
     and k.andel_id in (select m.andel_id from public.members m join public.andele a on a.id = m.andel_id where m.user_id = auth.uid() and a.aktiv);
  get diagnostics n = row_count;
  if n = 0 then raise exception 'Dine oplysninger findes ikke i andelshaverlisten. Kontakt administratoren.'; end if;
  -- Egne opslag i Ønskebrønden følger med
  update public.wishes set name = v_navn, tlf = v_tlf where created_by = auth.uid() and source = 'app';
  return n;
end $$;
revoke all on function public.my_contact_save(text, text, text) from public, anon;
grant execute on function public.my_contact_save(text, text, text) to authenticated;

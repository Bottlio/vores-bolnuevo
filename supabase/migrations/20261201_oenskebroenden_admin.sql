-- Ønskebrønden: administratoren kan rette, markere ordnet/sætte tilbage og slette andres opslag (Christian 1/12: "Enig").
-- Retter administratoren en andens opslag, beholdes forfatterens navn, andel, mail og telefon, og "bekræftet" ændres ikke.
create or replace function public.wish_save(p jsonb)
returns uuid language plpgsql security definer set search_path to 'public' as $$
declare
  v_id uuid := nullif(p->>'id','')::uuid;
  v_kind text := p->>'kind';
  v_year int := (p->>'year')::int;
  wf int := nullif(p->>'week_from','')::int;
  wt int := nullif(p->>'week_to','')::int;
  sf int := nullif(p->>'swap_from','')::int;
  st int := nullif(p->>'swap_to','')::int;
  v_andel uuid; v_label text; v_name text; v_mail text; v_tlf text; v_kname text; v_kmail text;
  v_start date; v_owner uuid; v_src text;
begin
  if not private.wish_access() then raise exception 'Ønskebrønden er kun for andelshavere'; end if;
  if v_kind not in ('soeger','saelger_uge','saelger_point','koeber_point') then raise exception 'Vælg hvad du er ude efter'; end if;
  if v_year is null or v_year < extract(year from now())::int or v_year > extract(year from now())::int + 3 then raise exception 'Vælg et år'; end if;

  if v_kind in ('soeger','saelger_uge') then
    if wf is null then raise exception 'Vælg uge'; end if;
    if wt is null then wt := wf; end if;
    if wt < wf then raise exception '"Til og med uge" skal være samme eller senere end "Fra uge"'; end if;
    if coalesce((p->>'apartments')::int,0) < 1 then raise exception 'Vælg antal lejligheder'; end if;
    v_start := private.iso_week_start(v_year, wf);
    if v_start is null or extract(isoyear from v_start)::int <> v_year then raise exception 'Uge % findes ikke i %', wf, v_year; end if;
    if private.iso_week_start(v_year, wt) + 6 < current_date then raise exception 'Den uge er allerede gået'; end if;
    if v_kind = 'saelger_uge' and v_start - current_date >= 84 then
      raise exception 'Der er mere end 12 uger til. Frigiv ugen i bookingsystemet, så får du dine point tilbage.';
    end if;
  else
    if coalesce((p->>'points')::int,0) < 1 then raise exception 'Skriv antal point'; end if;
    wf := null; wt := null;
  end if;
  if v_kind <> 'soeger' then sf := null; st := null; end if;
  if sf is not null and st is null then st := sf; end if;
  if sf is not null and st < sf then raise exception 'Bytte: "Til og med uge" skal være samme eller senere end "Fra uge"'; end if;

  if v_id is not null then
    select created_by, source into v_owner, v_src from public.wishes where id = v_id;
    if not found then raise exception 'Ønsket findes ikke'; end if;
    if v_src = 'regneark' then raise exception 'Opslag fra regnearket rettes i regnearket'; end if;
    if v_owner is distinct from auth.uid() and not private.is_admin() then raise exception 'Du kan kun rette dine egne ønsker'; end if;
  end if;

  if v_id is null or v_owner = auth.uid() then
    select m.andel_id, a.lejlighed || '-' || a.nummer, m.name, m.email
      into v_andel, v_label, v_name, v_mail
      from public.members m join public.andele a on a.id = m.andel_id
     where m.user_id = auth.uid() and a.aktiv
     order by (m.role = 'ejer') desc, (a.lejlighed in ('900','901','999')), m.created_at
     limit 1;
    select coalesce(k.navn, v_name), coalesce(k.mail, v_mail), k.tlf into v_kname, v_kmail, v_tlf
      from public.andel_kontakter k
     where k.andel_id = v_andel and lower(k.mail) = lower(coalesce(auth.jwt()->>'email', v_mail))
     limit 1;
    if found then v_name := v_kname; v_mail := v_kmail; end if;
    if v_mail is null then v_mail := auth.jwt()->>'email'; end if;
  end if;

  if v_id is null then
    insert into public.wishes (created_by, andel_id, andel_label, name, mail, tlf, kind, year, week_from, week_to, apartments, apt, points, swap_from, swap_to, swap_apt, note)
    values (auth.uid(), v_andel, v_label, v_name, v_mail, v_tlf, v_kind, v_year, wf, wt,
      case when v_kind in ('soeger','saelger_uge') then (p->>'apartments')::int end,
      case when v_kind = 'saelger_uge' then nullif(trim(p->>'apt'),'') end,
      case when v_kind in ('saelger_point','koeber_point') then (p->>'points')::int end,
      sf, st, case when sf is not null then nullif(trim(p->>'swap_apt'),'') end,
      nullif(trim(p->>'note'),''))
    returning id into v_id;
  else
    update public.wishes set updated_at = now(), kind = v_kind, year = v_year, week_from = wf, week_to = wt,
      apartments = case when v_kind in ('soeger','saelger_uge') then (p->>'apartments')::int end,
      apt = case when v_kind = 'saelger_uge' then nullif(trim(p->>'apt'),'') end,
      points = case when v_kind in ('saelger_point','koeber_point') then (p->>'points')::int end,
      swap_from = sf, swap_to = st, swap_apt = case when sf is not null then nullif(trim(p->>'swap_apt'),'') end,
      note = nullif(trim(p->>'note'),''),
      andel_id = case when v_owner = auth.uid() then v_andel else andel_id end,
      andel_label = case when v_owner = auth.uid() then v_label else andel_label end,
      name = case when v_owner = auth.uid() then v_name else name end,
      mail = case when v_owner = auth.uid() then v_mail else mail end,
      tlf = case when v_owner = auth.uid() then v_tlf else tlf end
    where id = v_id;
  end if;
  return v_id;
end $$;

create or replace function public.wish_done(p_id uuid, p_done boolean)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not private.wish_access() then raise exception 'Ønskebrønden er kun for andelshavere'; end if;
  update public.wishes set done_at = case when p_done then now() end, updated_at = now()
   where id = p_id and source = 'app' and (created_by = auth.uid() or private.is_admin());
  if not found then raise exception 'Du kan kun markere dine egne ønsker'; end if;
end $$;

-- "Bekræftet" flyttes kun, når forfatteren selv opretter eller retter
create or replace function private.wish_confirm_on_save()
returns trigger language plpgsql as $$
begin
  if new.source = 'app' and (tg_op = 'INSERT' or ((new.kind, new.year, new.week_from, new.week_to, new.apartments, new.apt, new.points, new.swap_from, new.swap_to, new.swap_apt, new.note)
      is distinct from (old.kind, old.year, old.week_from, old.week_to, old.apartments, old.apt, old.points, old.swap_from, old.swap_to, old.swap_apt, old.note)
      and auth.uid() is not distinct from new.created_by)) then
    new.confirmed_at := now(); new.hidden_at := null;
  end if;
  return new;
end $$;

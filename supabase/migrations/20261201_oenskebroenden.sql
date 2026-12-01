-- Ønskebrønden (1/12 2026). Beskrivelse: projektdokumentet claude/oenskebroenden.md
-- Mens den testes: kun administrator (private.wish_access). Senere: alle ejere på aktive andele.

create table if not exists public.wishes (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid not null default auth.uid(),
  andel_id uuid references public.andele(id) on delete set null,
  andel_label text,
  name text,
  mail text,
  tlf text,
  kind text not null check (kind in ('soeger','saelger_uge','saelger_point','koeber_point')),
  year int not null check (year between 2024 and 2100),
  week_from int check (week_from between 1 and 53),
  week_to int check (week_to between 1 and 53),
  apartments int check (apartments between 1 and 40),
  apt text,
  points int check (points between 1 and 100000),
  swap_from int check (swap_from between 1 and 53),
  swap_to int check (swap_to between 1 and 53),
  swap_apt text,
  note text check (char_length(note) <= 500),
  done_at timestamptz
);

alter table public.wishes enable row level security;

-- Hvem må bruge Ønskebrønden. TEST: kun administrator.
-- Når Christian åbner for andelshavere, ændres denne ene funktion til private.wish_owner_ok().
create or replace function private.wish_owner_ok()
returns boolean language sql stable security definer set search_path to 'public' as $$
  select private.is_admin() or exists (
    select 1 from public.members m join public.andele a on a.id = m.andel_id
    where m.user_id = auth.uid() and m.role = 'ejer' and a.aktiv
      and a.lejlighed not in ('900','901','999'));
$$;

create or replace function private.wish_access()
returns boolean language sql stable security definer set search_path to 'public' as $$
  select private.is_admin();
$$;

drop policy if exists "oensker se" on public.wishes;
create policy "oensker se" on public.wishes for select to authenticated
  using ((select private.wish_access()) and (done_at is null or created_by = auth.uid()));

drop policy if exists "oensker slet" on public.wishes;
create policy "oensker slet" on public.wishes for delete to authenticated
  using ((select private.wish_access()) and (created_by = auth.uid() or (select private.is_admin())));
-- Oprettelse og ændring sker kun gennem wish_save / wish_done (ingen insert/update-policy).

create or replace function private.iso_week_start(y int, w int)
returns date language sql immutable as $$ select to_date(y::text || '-' || lpad(w::text,2,'0') || '-1', 'IYYY-IW-ID'); $$;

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
  v_start date;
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

  -- Navn, andel, mail og telefon hentes automatisk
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
      andel_id = v_andel, andel_label = v_label, name = v_name, mail = v_mail, tlf = v_tlf
    where id = v_id and created_by = auth.uid();
    if not found then raise exception 'Du kan kun rette dine egne ønsker'; end if;
  end if;
  return v_id;
end $$;

create or replace function public.wish_done(p_id uuid, p_done boolean)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not private.wish_access() then raise exception 'Ønskebrønden er kun for andelshavere'; end if;
  update public.wishes set done_at = case when p_done then now() end, updated_at = now()
   where id = p_id and created_by = auth.uid();
  if not found then raise exception 'Du kan kun markere dine egne ønsker'; end if;
end $$;

revoke all on function public.wish_save(jsonb) from public, anon;
revoke all on function public.wish_done(uuid, boolean) from public, anon;
grant execute on function public.wish_save(jsonb) to authenticated;
grant execute on function public.wish_done(uuid, boolean) to authenticated;
grant select, delete on public.wishes to authenticated;
revoke all on public.wishes from anon;

-- Appen spørger, om menupunktet skal vises
create or replace function public.wish_can()
returns boolean language sql stable security definer set search_path to 'public' as $$ select private.wish_access(); $$;
revoke all on function public.wish_can() from public, anon;
grant execute on function public.wish_can() to authenticated;

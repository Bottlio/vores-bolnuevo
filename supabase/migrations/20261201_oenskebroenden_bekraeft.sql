-- Ønskebrønden: "Stadig aktuelt?" (Christian 1/12 2026: "ja, enig" – men der må IKKE sendes mails ud endnu)
-- confirmed_at: sidst bekræftet (oprettet, rettet, "Stadig aktuelt" i appen eller "Ja" fra påmindelsen)
-- private.wish_tokens: nøgle pr. ønske til Ja/Nej-knapperne i påmindelsen
-- remind_sent_at: hvornår påmindelsen blev sendt (sættes først, når påmindelser går live)
-- hidden_at: skjult, fordi påmindelsen ikke blev besvaret inden for 14 dage
alter table public.wishes add column if not exists confirmed_at timestamptz;
alter table public.wishes add column if not exists remind_sent_at timestamptz;
-- Nøglen til mail-knapperne ligger i en privat tabel, så andre andelshavere ikke kan se den
create table if not exists private.wish_tokens (wish_id uuid primary key references public.wishes(id) on delete cascade, token uuid not null unique default gen_random_uuid(), created_at timestamptz not null default now());
alter table public.wishes add column if not exists hidden_at timestamptz;
update public.wishes set confirmed_at = coalesce(confirmed_at, created_at) where source = 'app';

-- Opret og ret tæller som bekræftelse
create or replace function private.wish_confirm_on_save()
returns trigger language plpgsql as $$
begin
  if new.source = 'app' and (tg_op = 'INSERT' or (new.kind, new.year, new.week_from, new.week_to, new.apartments, new.apt, new.points, new.swap_from, new.swap_to, new.swap_apt, new.note)
      is distinct from (old.kind, old.year, old.week_from, old.week_to, old.apartments, old.apt, old.points, old.swap_from, old.swap_to, old.swap_apt, old.note)) then
    new.confirmed_at := now(); new.hidden_at := null;
  end if;
  return new;
end $$;
drop trigger if exists wish_confirm_on_save on public.wishes;
create trigger wish_confirm_on_save before insert or update on public.wishes for each row execute function private.wish_confirm_on_save();

-- Skjulte ønsker ses kun af forfatteren
drop policy if exists "oensker se" on public.wishes;
create policy "oensker se" on public.wishes for select to authenticated
  using ((select private.wish_access()) and ((done_at is null and hidden_at is null) or created_by = auth.uid()));

-- "Stadig aktuelt" fra appen (kun eget ønske)
create or replace function public.wish_confirm(p_id uuid)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not private.wish_access() then raise exception 'Ønskebrønden er kun for andelshavere'; end if;
  update public.wishes set confirmed_at = now(), hidden_at = null where id = p_id and created_by = auth.uid();
  if not found then raise exception 'Du kan kun bekræfte dine egne ønsker'; end if;
end $$;
revoke all on function public.wish_confirm(uuid) from public, anon;
grant execute on function public.wish_confirm(uuid) to authenticated;

-- Svar fra knapperne i påmindelses-mailen (uden login – nøglen i linket er adgangen)
create or replace function public.wish_answer(p_token uuid, p_keep boolean)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare w public.wishes;
begin
  select x.* into w from public.wishes x join private.wish_tokens t on t.wish_id = x.id where t.token = p_token and x.source = 'app';
  if not found then return jsonb_build_object('ok', false); end if;
  if p_keep then update public.wishes set confirmed_at = now(), hidden_at = null where id = w.id;
  else update public.wishes set done_at = coalesce(done_at, now()) where id = w.id; end if;
  return jsonb_build_object('ok', true, 'kind', w.kind, 'year', w.year, 'week_from', w.week_from, 'week_to', w.week_to, 'points', w.points, 'keep', p_keep);
end $$;
revoke all on function public.wish_answer(uuid, boolean) from public;
grant execute on function public.wish_answer(uuid, boolean) to anon, authenticated;

-- Hvert ønske fra appen får sin nøgle
create or replace function private.wish_token_new()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if new.source = 'app' then insert into private.wish_tokens (wish_id) values (new.id) on conflict do nothing; end if;
  return new;
end $$;
drop trigger if exists wish_token_new on public.wishes;
create trigger wish_token_new after insert on public.wishes for each row execute function private.wish_token_new();
insert into private.wish_tokens (wish_id) select id from public.wishes where source = 'app' on conflict do nothing;

-- KUN EN PRØVE (sender intet): hvem ville få påmindelsen, og hvilke ønsker ville blive skjult?
-- Regler: påmindelse når et aktivt ønske ikke er bekræftet i 28 dage; skjules 14 dage efter en ubesvaret påmindelse.
create or replace function public.wish_remind_preview()
returns table (handling text, id uuid, name text, andel_label text, kind text, year int, week_from int, week_to int, points int, confirmed_at timestamptz, remind_sent_at timestamptz)
language sql stable security definer set search_path to 'public' as $$
  select case when w.remind_sent_at is not null and w.remind_sent_at > w.confirmed_at and w.remind_sent_at < now() - interval '14 days' then 'skjules'
              else 'påmindelse' end,
         w.id, w.name, w.andel_label, w.kind, w.year, w.week_from, w.week_to, w.points, w.confirmed_at, w.remind_sent_at
    from public.wishes w
   where private.is_admin() and w.source = 'app' and w.done_at is null and w.hidden_at is null
     and w.year >= extract(year from now())::int
     and (w.week_to is null or private.iso_week_start(w.year, coalesce(w.week_to, w.week_from)) + 7 > current_date)
     and ((w.confirmed_at < now() - interval '28 days' and (w.remind_sent_at is null or w.remind_sent_at < w.confirmed_at))
          or (w.remind_sent_at is not null and w.remind_sent_at > w.confirmed_at and w.remind_sent_at < now() - interval '14 days'));
$$;
revoke all on function public.wish_remind_preview() from public, anon;
grant execute on function public.wish_remind_preview() to authenticated;

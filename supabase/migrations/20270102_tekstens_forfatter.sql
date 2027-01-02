-- Navnet under en tekst skal være den, der skrev teksten – ikke den i andelen, der sidst rørte stedet (fx et hjerte).
-- (Christian «ja» 2/1 2027)
alter table public.experiences add column if not exists noted_by uuid;

create or replace function private.exp_stamp()
 returns trigger
 language plpgsql
as $function$
begin
  if tg_op = 'INSERT' then
    if new.rating_score is not null then new.rated_at := now(); end if;
    if coalesce(new.note,'') <> '' then
      new.noted_at := now();
      new.noted_by := coalesce(auth.uid(), new.noted_by, new.updated_by);
    else new.noted_by := null; end if;
    if new.visited then new.visited_at := now(); else new.visited_at := null; end if;
  else
    if new.rating_score is distinct from old.rating_score or new.ratings is distinct from old.ratings then
      new.rated_at := case when new.rating_score is null then null else now() end;
    else new.rated_at := old.rated_at; end if;
    if coalesce(new.note,'') is distinct from coalesce(old.note,'') then
      new.noted_at := case when coalesce(new.note,'') = '' then null else now() end;
      new.noted_by := case when coalesce(new.note,'') = '' then null else coalesce(auth.uid(), new.updated_by) end;
    else
      new.noted_at := old.noted_at;
      -- uden login (vedligehold, genkobling af konto) må forfatteren rettes; brugere kan ikke selv ændre den
      if auth.uid() is not null and coalesce(current_setting('bol.relink', true), '') <> '1' then new.noted_by := old.noted_by; end if;
    end if;
    if new.visited is distinct from old.visited then
      new.visited_at := case when new.visited then now() else null end;
    else new.visited_at := old.visited_at; end if;
  end if;
  return new;
end $function$;

-- forfatteren skal ikke stå som en ændring i aktivitetsloggen, og skal følge med, når en konto kobles igen
do $$
declare d text;
begin
  d := pg_get_functiondef('private.log_change'::regproc);
  if position('''noted_by''' in d) = 0 then
    if position('''noted_at'',' in d) = 0 then raise exception 'log_change ser anderledes ud'; end if;
    execute replace(d, '''noted_at'',', '''noted_at'',''noted_by'',');
  end if;
  d := pg_get_functiondef('private.members_relink'::regproc);
  if position('noted_by' in d) = 0 then
    if position('update public.photos set owner = new.user_id' in d) = 0 then raise exception 'members_relink ser anderledes ud'; end if;
    execute replace(d, 'update public.photos set owner = new.user_id', E'update public.experiences set noted_by = new.user_id where noted_by = old.prev_user_id;\n    update public.photos set owner = new.user_id');
  end if;
end $$;

-- eksisterende tekster: forfatteren fra aktivitetsloggen, ellers det navn, der vises i dag
update public.experiences e set noted_by = coalesce(
  (select l.user_id from public.activity_log l where l.tbl = 'experiences' and l.ref->>'id' = e.id::text and l.changes ? 'note' and l.user_id is not null order by l.at desc limit 1),
  e.updated_by)
where coalesce(trim(e.note), '') <> '' and e.noted_by is null;
-- «Zunder» er skrevet af Annette (bekræftet af Christian 2/1 2027)
update public.experiences set noted_by = '64eaa2b8-75e8-4a6f-a3dd-8473efc4f2b7' where id = '7a46af5b-a090-4b46-87c7-0157372fc003';

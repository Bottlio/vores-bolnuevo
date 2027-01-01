-- Alle med skriveadgang kan ændre rækkefølgen (og dermed forsidebilledet) for billederne på et sted, en by eller et område
-- – også billeder fra andre andele. Kun kolonnen sort ændres; intet andet ved andres billeder (Christian 1/1 2027, ønske fra Claus).
create or replace function public.photos_set_order(p_ids uuid[])
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  n integer;
begin
  if not private.can_write() then raise exception 'Ingen adgang'; end if;
  if p_ids is null or array_length(p_ids, 1) is null then return 0; end if;
  -- alle billeder skal høre til samme sted/by/område
  if (select count(distinct (kind, target)) from public.photos where id = any(p_ids)) > 1 then
    raise exception 'Billederne hører ikke til samme sted';
  end if;
  update public.photos p set sort = x.i - 1
  from unnest(p_ids) with ordinality as x(id, i)
  where p.id = x.id and p.sort is distinct from x.i - 1;
  get diagnostics n = row_count;
  return n;
end;
$$;
revoke all on function public.photos_set_order(uuid[]) from public, anon;
grant execute on function public.photos_set_order(uuid[]) to authenticated;

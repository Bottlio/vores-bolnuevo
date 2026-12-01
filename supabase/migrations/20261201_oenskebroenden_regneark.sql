-- Ønskebrønden: opslag hentet fra det gamle regneark (testperioden). Edge function: oensker-sync.
alter table public.wishes alter column created_by drop not null;
alter table public.wishes add column if not exists source text not null default 'app' check (source in ('app','regneark'));
alter table public.wishes add column if not exists sheet_key text unique;
alter table public.wishes add column if not exists sheet_text text;
alter table public.wishes add column if not exists sheet_andelsnr text;
alter table public.wishes add column if not exists review boolean not null default false;

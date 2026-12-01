-- Regnearksrække uden andelsnr., hvor personen står på flere andele: de mulige andele (fx {201-013,201-044})
alter table public.wishes add column if not exists ah_alt text[];

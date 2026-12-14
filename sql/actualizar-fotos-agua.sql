-- =====================================================================
--  ACTUALIZACIÓN · Foto opcional del agua en el reporte de inundación
--  Supabase (el proyecto del mapa) → SQL Editor → New query
--  → pegar TODO → Run. Se puede correr más de una vez.
-- =====================================================================
begin;

-- 1) columna para la foto: solo guarda el nombre del archivo (por ejemplo 20261214/abc-123.jpg)
alter table public.reportes add column if not exists foto_agua text
  check (foto_agua is null or (char_length(foto_agua) <= 120 and foto_agua ~ '^[0-9]{8}/[0-9a-z-]+\.jpg$'));
grant select (foto_agua) on public.reportes to anon, authenticated;
grant insert (foto_agua) on public.reportes to anon, authenticated;

-- 2) carpeta pública para las fotos del agua: máx. 1 MB, solo JPEG
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('agua', 'agua', true, 1048576, array['image/jpeg'])
on conflict (id) do update set public = true, file_size_limit = 1048576, allowed_mime_types = array['image/jpeg'];

-- cualquiera puede SUBIR fotos a esa carpeta; nadie puede borrarlas ni reemplazarlas desde la web
drop policy if exists "subir fotos del agua" on storage.objects;
create policy "subir fotos del agua" on storage.objects
  for insert to anon, authenticated
  with check (bucket_id = 'agua');

commit;

-- para que el mapa vea la columna nueva enseguida
notify pgrst, 'reload schema';

select 'listo' as resultado;

-- =====================================================================
--  ACTUALIZACIÓN · Foto en los puntos de ayuda (ollas, acopio, refugios)
--  Supabase → SQL Editor → New query → pegar TODO → Run. Se puede correr más de una vez.
--  El horario no necesita cambios: la columna "horario" ya existe en la tabla.
-- =====================================================================
begin;

-- 1) columna para la foto: solo guarda el nombre del archivo (por ejemplo 20261214/abc-123.jpg)
alter table public.puntos add column if not exists foto text
  check (foto is null or (char_length(foto) <= 120 and foto ~ '^[0-9]{8}/[0-9a-z-]+\.jpg$'));

-- 2) carpeta pública para las fotos de los puntos: máx. 1 MB, solo JPEG
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('puntos', 'puntos', true, 1048576, array['image/jpeg'])
on conflict (id) do update set public = true, file_size_limit = 1048576, allowed_mime_types = array['image/jpeg'];

-- cualquiera puede SUBIR fotos a esa carpeta; nadie puede borrarlas ni reemplazarlas desde la web
drop policy if exists "subir fotos de puntos" on storage.objects;
create policy "subir fotos de puntos" on storage.objects
  for insert to anon, authenticated
  with check (bucket_id = 'puntos');

commit;

-- para que el mapa vea la columna nueva enseguida
notify pgrst, 'reload schema';

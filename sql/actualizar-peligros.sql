-- =====================================================================
--  ACTUALIZACIÓN · "Peligro en la calle": tipo de peligro en cada marca
--  Supabase (el proyecto del mapa) → SQL Editor → New query
--  → pegar TODO → Run. Se puede correr más de una vez.
--  Los árboles que ya estaban marcados quedan como "arbol" (árbol caído).
-- =====================================================================
begin;

-- 1) tipo de peligro. Vacío = árbol caído (así siguen los reportes viejos)
alter table public.arboles add column if not exists tipo text
  check (tipo is null or tipo in ('arbol', 'cable', 'desborde', 'inundada', 'pozo', 'otro'));
grant select (tipo) on public.arboles to anon, authenticated;
grant insert (tipo) on public.arboles to anon, authenticated;

-- 2) no repetir la misma marca: ahora cuenta también el tipo
--    (en el mismo lugar se puede marcar un árbol caído y además un cable caído)
create or replace function public.arboles_antes_de_insertar() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  new.created_at := now();
  new.lat := round(new.lat::numeric, 5); new.lng := round(new.lng::numeric, 5);
  if (select count(*) from public.arboles where device_id = new.device_id and created_at > now() - interval '1 minute') >= 6 then
    raise exception 'Esperá un minuto antes de seguir marcando' using errcode = 'P0001';
  end if;
  if (select count(*) from public.arboles where device_id = new.device_id and created_at > now() - interval '1 hour') >= 120 then
    raise exception 'Llegaste al máximo de marcas por hora' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.arboles where device_id = new.device_id and levantado = new.levantado and nivel is not distinct from new.nivel
             and coalesce(tipo, 'arbol') = coalesce(new.tipo, 'arbol')
             and zona = round(new.lat::numeric, 3)::text || ',' || round(new.lng::numeric, 3)::text
             and created_at > now() - interval '6 hours') then
    raise exception 'Ya marcaste este peligro en este lugar hace poco' using errcode = 'P0001';
  end if;
  select id into new.barrio_id from public.barrios_geo
    where ST_Intersects(geom, ST_SetSRID(ST_MakePoint(new.lng, new.lat), 4326)) limit 1;
  return new;
end $$;

commit;

-- para que el mapa vea la columna nueva enseguida
notify pgrst, 'reload schema';

select 'listo' as resultado;

-- MAPA DE EMERGENCIA · Gran Asunción — instalación completa de la base (v2.1)
-- Supabase → SQL Editor → pegar todo → Run (en un proyecto nuevo).
-- Junta el esquema original y todas las actualizaciones hasta la v2.0.
-- Las versiones anteriores, paso a paso, quedan en el historial de GitHub.
-- Requiere las extensiones pg_cron y PostGIS, que Supabase trae incluidas.

-- ================= Esquema base =================
-- =====================================================================
--  Semáforo de barrios · Asunción — base de datos (Supabase / Postgres)
--  Pegá TODO este archivo en Supabase → SQL Editor → New query → Run
-- =====================================================================

-- 1) Tabla de reportes (anónimos)
create table if not exists public.reportes (
  id          bigint generated always as identity primary key,
  created_at  timestamptz not null default now(),
  device_id   text not null check (char_length(device_id) between 8 and 64),
  lat         double precision not null check (lat between -27.50 and -27.10),
  lng         double precision not null check (lng between -56.06 and -55.62),
  barrio_id   text check (barrio_id is null or barrio_id ~ '^07[0-9]{5}$'),
  luz         boolean not null,
  agua        boolean not null,
  senal       boolean not null,              -- true si tiene algo de señal (buena o intermitente)
  senal_nivel smallint not null check (senal_nivel between 0 and 2), -- 0 sin señal · 1 intermitente/débil · 2 buena
  operadora   text not null check (operadora in ('Tigo','Personal','Claro')),
  inundacion  smallint check (inundacion between 0 and 2), -- 0 no hay agua · 1 agua en la calle · 2 agua dentro de la casa
  nota        text check (nota is null or char_length(nota) <= 140),
  sin_luz_desde timestamptz,             -- inicio del corte general si sigue sin luz desde entonces
  recorte     boolean not null default false,  -- volvió la luz y se cortó otra vez
  arbol       smallint check (arbol between 0 and 4)  -- árbol caído: 0 no · 1 vereda · 2 un carril · 3 corta el paso · 4 sobre cables
);
alter table public.reportes add column if not exists sin_luz_desde timestamptz;
alter table public.reportes add column if not exists inundacion smallint check (inundacion between 0 and 2);
alter table public.reportes add column if not exists recorte boolean not null default false;
alter table public.reportes add column if not exists arbol smallint check (arbol between 0 and 4);
create index if not exists reportes_created_idx on public.reportes (created_at desc);
create index if not exists reportes_device_idx  on public.reportes (device_id, created_at desc);

-- 2) Antiabuso: 1 reporte por minuto por dispositivo, hora del servidor,
--    y ubicación redondeada a ~100 m (privacidad)
create or replace function public.reportes_antes_de_insertar()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.reportes where created_at > now() - interval '1 minute') > 400 then
    raise exception 'Demasiados reportes en este momento, probá en un minuto';
  end if;
  if exists (select 1 from public.reportes
             where device_id = new.device_id and created_at > now() - interval '1 minute') then
    raise exception 'Esperá un par de minutos antes de volver a reportar';
  end if;
  new.created_at := now();
  new.senal := new.senal_nivel > 0;
  if new.luz then new.sin_luz_desde := null; new.recorte := false;
  elsif new.sin_luz_desde > now() then new.sin_luz_desde := now();
  elsif new.sin_luz_desde < now() - interval '60 days' then new.sin_luz_desde := null;
  end if;
  new.lat := round(new.lat::numeric, 3);
  new.lng := round(new.lng::numeric, 3);
  new.nota := nullif(btrim(new.nota), '');
  return new;
end $$;
drop trigger if exists reportes_bi on public.reportes;
create trigger reportes_bi before insert on public.reportes
  for each row execute function public.reportes_antes_de_insertar();

-- 3) Permisos: cualquiera puede LEER (datos abiertos) y AGREGAR reportes.
--    Nadie puede editar ni borrar desde la web (solo vos desde el panel).
alter table public.reportes enable row level security;
drop policy if exists "leer publico" on public.reportes;
create policy "leer publico" on public.reportes for select to anon, authenticated using (true);
drop policy if exists "insertar publico" on public.reportes;
create policy "insertar publico" on public.reportes for insert to anon, authenticated with check (true);
grant select, insert on public.reportes to anon, authenticated;

-- 4) Vista: último reporte de cada dispositivo en las últimas 24 h (lo que usa el mapa)
drop view if exists public.ultimos;
create view public.ultimos with (security_invoker = true) as
  select distinct on (device_id)
         id, created_at, device_id, lat, lng, barrio_id, luz, agua, senal, senal_nivel,
         operadora, sin_luz_desde, recorte, arbol
  from public.reportes
  where created_at > now() - interval '24 hours'
  order by device_id, created_at desc;
grant select on public.ultimos to anon, authenticated;

-- 5) Tiempo real: desactivado a propósito. Con miles de personas conectadas sobrecargaba la base;
--    el mapa consulta los reportes nuevos cada 90 s (TIEMPO_REAL: false en config.js).

-- =====================================================================
--  PUNTOS DE AYUDA: locales o vecinos que ofrecen internet, carga, agua…
-- =====================================================================
create table if not exists public.puntos (
  id            bigint generated always as identity primary key,
  created_at    timestamptz not null default now(),
  device_id     text not null check (char_length(device_id) between 8 and 64),
  nombre        text not null check (char_length(btrim(nombre)) between 2 and 80),
  tipos         text[] not null check (cardinality(tipos) between 1 and 10
                  and tipos <@ array['comida','agua','ropa','colchones','acopio','refugio','internet','carga','bano','otro']),
  detalle       text check (detalle is null or char_length(detalle) <= 300),
  horario       text check (horario is null or char_length(horario) <= 80),
  contacto      text check (contacto is null or char_length(contacto) <= 40),
  es_responsable boolean not null default false,   -- lo cargó el propio local
  lat           double precision not null check (lat between -27.50 and -27.10),
  lng           double precision not null check (lng between -56.06 and -55.62),
  barrio_id     text check (barrio_id is null or barrio_id ~ '^07[0-9]{5}$')
);
create index if not exists puntos_created_idx on public.puntos (created_at desc);

-- Confirmaciones: "sigue activo" / "ya no está"
create table if not exists public.puntos_votos (
  id          bigint generated always as identity primary key,
  created_at  timestamptz not null default now(),
  punto_id    bigint not null references public.puntos(id) on delete cascade,
  device_id   text not null check (char_length(device_id) between 8 and 64),
  activo      boolean not null
);
create index if not exists puntos_votos_idx on public.puntos_votos (punto_id, created_at desc);

-- Antiabuso: 1 punto nuevo cada 10 min y 1 voto por punto cada 10 min, por dispositivo
create or replace function public.puntos_antes_de_insertar()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.puntos where device_id = new.device_id and created_at > now() - interval '10 minutes') then
    raise exception 'Esperá unos minutos antes de cargar otro punto';
  end if;
  new.created_at := now();
  new.lat := round(new.lat::numeric, 5);
  new.lng := round(new.lng::numeric, 5);
  new.nombre := btrim(new.nombre);
  new.detalle := nullif(btrim(new.detalle), '');
  new.horario := nullif(btrim(new.horario), '');
  new.contacto := nullif(btrim(new.contacto), '');
  return new;
end $$;
drop trigger if exists puntos_bi on public.puntos;
create trigger puntos_bi before insert on public.puntos for each row execute function public.puntos_antes_de_insertar();

create or replace function public.votos_antes_de_insertar()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.puntos_votos where device_id = new.device_id and punto_id = new.punto_id
             and created_at > now() - interval '10 minutes') then
    raise exception 'Ya confirmaste este punto hace poco';
  end if;
  new.created_at := now();
  return new;
end $$;
drop trigger if exists votos_bi on public.puntos_votos;
create trigger votos_bi before insert on public.puntos_votos for each row execute function public.votos_antes_de_insertar();

alter table public.puntos enable row level security;
alter table public.puntos_votos enable row level security;
drop policy if exists "leer publico" on public.puntos;
create policy "leer publico" on public.puntos for select to anon, authenticated using (true);
drop policy if exists "insertar publico" on public.puntos;
create policy "insertar publico" on public.puntos for insert to anon, authenticated with check (true);
drop policy if exists "leer publico" on public.puntos_votos;
create policy "leer publico" on public.puntos_votos for select to anon, authenticated using (true);
drop policy if exists "insertar publico" on public.puntos_votos;
create policy "insertar publico" on public.puntos_votos for insert to anon, authenticated with check (true);
grant select, insert on public.puntos, public.puntos_votos to anon, authenticated;



-- =====================================================================
--  CONTADORES PÚBLICOS (para mostrar tracción en la app)
-- =====================================================================
create or replace view public.estadisticas with (security_invoker = true) as
select
  (select count(*) from public.reportes)                                                 as reportes,
  (select count(distinct device_id) from public.reportes)                                as vecinos,
  (select count(*) from public.reportes where created_at > now() - interval '1 hour')    as ultima_hora,
  (select count(distinct barrio_id) from public.reportes where barrio_id is not null)    as barrios,
  (select count(*) from public.puntos)                                                   as puntos;
grant select on public.estadisticas to anon, authenticated;

-- =====================================================================
--  CAMBIOS DE ESTADO (progreso en tiempo real)
-- =====================================================================
create or replace view public.cambios with (security_invoker = true) as
with r as (
  select device_id, barrio_id, created_at, luz, agua, senal_nivel, arbol,
         lag(luz)         over w as luz_ant,
         lag(agua)        over w as agua_ant,
         lag(senal_nivel) over w as senal_ant,
         lag(arbol)       over w as arbol_ant
  from public.reportes
  where created_at > now() - interval '48 hours'
  window w as (partition by device_id order by created_at)
)
select created_at, barrio_id, 'luz'::text as servicio,
       case when luz then 'volvio' else 'se_corto' end as cambio
  from r where luz_ant is not null and luz <> luz_ant
union all
select created_at, barrio_id, 'agua',
       case when agua then 'volvio' else 'se_corto' end
  from r where agua_ant is not null and agua <> agua_ant
union all
select created_at, barrio_id, 'senal',
       case when senal_nivel > senal_ant then 'mejoro' else 'empeoro' end
  from r where senal_ant is not null and senal_nivel <> senal_ant
union all
select created_at, barrio_id, 'arbol', 'levantado'
  from r where arbol_ant > 0 and arbol = 0;
grant select on public.cambios to anon, authenticated;

-- 4) Evolución de la ciudad hora por hora (últimas 48 h): liviano, 48 filas
create or replace view public.evolucion with (security_invoker = true) as
  select date_trunc('hour', created_at) as hora,
         count(*)                               as reportes,
         count(*) filter (where not luz)        as sin_luz,
         count(*) filter (where not agua)       as sin_agua
  from public.reportes
  where created_at > now() - interval '48 hours'
  group by 1;
grant select on public.evolucion to anon, authenticated;

-- =====================================================================
--  PRIVACIDAD: los comentarios no son públicos
-- =====================================================================
revoke select on public.reportes from anon, authenticated;
grant select (id, created_at, device_id, lat, lng, barrio_id, luz, agua, senal, senal_nivel,
              operadora, sin_luz_desde, recorte, arbol, inundacion) on public.reportes to anon, authenticated;


-- ================= -- ===================================================================== =================
-- =====================================================================
--  PARCHE 5 · Niveles de urgencia y foto opcional del árbol caído
--  Correr UNA vez en SQL Editor, DESPUÉS del parche 4 y ANTES de subir
--  la versión de la app con FOTOS_ARBOL: true.
-- =====================================================================
begin;

-- 0) niveles de urgencia del árbol: 0 no · 1 vereda · 2 un carril · 3 corta el paso · 4 sobre cables
alter table public.reportes drop constraint if exists reportes_arbol_check;
alter table public.reportes add constraint reportes_arbol_check check (arbol between 0 and 4);

-- 1) columna con la ruta de la foto (dentro del bucket "arboles")
alter table public.reportes add column if not exists foto text
  check (foto is null or foto ~ '^[0-9a-z/_.-]{10,120}$');
grant select (foto) on public.reportes to anon, authenticated;

-- 2) la vista del mapa suma la foto
drop view if exists public.ultimos;
create view public.ultimos with (security_invoker = true) as
  select distinct on (device_id)
         id, created_at, device_id, lat, lng, barrio_id, luz, agua, senal, senal_nivel,
         operadora, sin_luz_desde, recorte, arbol, foto
  from public.reportes
  where created_at > now() - interval '24 hours'
  order by device_id, created_at desc;
grant select on public.ultimos to anon, authenticated;

-- 3) almacenamiento de fotos: público para ver, máx. 1 MB, solo JPEG
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('arboles', 'arboles', true, 1048576, array['image/jpeg'])
on conflict (id) do update set public = true, file_size_limit = 1048576, allowed_mime_types = array['image/jpeg'];

-- cualquiera puede SUBIR fotos a ese bucket; nadie puede borrarlas ni reemplazarlas desde la web
drop policy if exists "subir fotos de arboles" on storage.objects;
create policy "subir fotos de arboles" on storage.objects
  for insert to anon, authenticated
  with check (bucket_id = 'arboles');

commit;


-- ================= -- ===================================================================== =================
-- =====================================================================
--  PARCHE 6 · Ubicación propia del árbol caído
--  Correr UNA vez en SQL Editor, ANTES de subir la versión de la app
--  con UBICACION_ARBOL: true. (Requiere los parches 4 y 5.)
-- =====================================================================
begin;

-- 1) dónde está el árbol, si no es en la cuadra del vecino
alter table public.reportes add column if not exists arbol_lat double precision check (arbol_lat is null or arbol_lat between -27.50 and -27.10);
alter table public.reportes add column if not exists arbol_lng double precision check (arbol_lng is null or arbol_lng between -56.06 and -55.62);
grant select (arbol_lat, arbol_lng) on public.reportes to anon, authenticated;

-- 2) reglas al guardar: igual que antes + ubicación del árbol redondeada a ~10 m
create or replace function public.reportes_antes_de_insertar()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.reportes where created_at > now() - interval '1 minute') > 400 then
    raise exception 'Demasiados reportes en este momento, probá en un minuto';
  end if;
  if exists (select 1 from public.reportes
             where device_id = new.device_id and created_at > now() - interval '1 minute') then
    raise exception 'Esperá un par de minutos antes de volver a reportar';
  end if;
  new.created_at := now();
  new.senal := new.senal_nivel > 0;
  if new.luz then new.sin_luz_desde := null; new.recorte := false;
  elsif new.sin_luz_desde > now() then new.sin_luz_desde := now();
  elsif new.sin_luz_desde < now() - interval '60 days' then new.sin_luz_desde := null;
  end if;
  new.lat := round(new.lat::numeric, 3);
  new.lng := round(new.lng::numeric, 3);
  if coalesce(new.arbol, 0) = 0 then
    new.arbol_lat := null; new.arbol_lng := null;
  else
    new.arbol_lat := round(new.arbol_lat::numeric, 4);
    new.arbol_lng := round(new.arbol_lng::numeric, 4);
  end if;
  new.nota := nullif(btrim(new.nota), '');
  return new;
end $$;

-- 3) la vista del mapa suma la ubicación del árbol
drop view if exists public.ultimos;
create view public.ultimos with (security_invoker = true) as
  select distinct on (device_id)
         id, created_at, device_id, lat, lng, barrio_id, luz, agua, senal, senal_nivel,
         operadora, sin_luz_desde, recorte, arbol, foto, arbol_lat, arbol_lng
  from public.reportes
  where created_at > now() - interval '24 hours'
  order by device_id, created_at desc;
grant select on public.ultimos to anon, authenticated;

commit;


-- ================= Actualización 7 · Contador anónimo de visitas (quién entra, quién vuelve, cuántos en simultáneo) =================
-- PARCHE 7 · Contador anónimo de visitas (quién entra, quién vuelve, cuántos en simultáneo)
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez.
-- Guarda solo: el identificador aleatorio del navegador, un id de la pestaña, la hora del servidor
-- y si era su primera visita. Nada de IP, ubicación ni datos personales. No es público:
-- los vecinos solo pueden insertar, nadie puede leerlo desde la página.

begin;

create table if not exists public.visitas (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  device_id  text not null check (char_length(device_id) between 8 and 64),
  sesion     text not null check (char_length(sesion) between 8 and 64),
  tipo       text not null check (tipo in ('inicio', 'ping')),
  nuevo      boolean not null default false
);
create index if not exists visitas_created_idx on public.visitas (created_at);
create index if not exists visitas_device_idx  on public.visitas (device_id);

alter table public.visitas enable row level security;
drop policy if exists "visitas: insertar" on public.visitas;
create policy "visitas: insertar" on public.visitas for insert to anon with check (true);

-- solo insertar estas columnas (la hora la pone el servidor); sin lectura pública
revoke all on public.visitas from anon, authenticated;
grant insert (device_id, sesion, tipo, nuevo) on public.visitas to anon;

-- freno: máximo 3 registros por minuto por navegador
create or replace function public.visitas_antes_de_insertar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.created_at := now();
  if (select count(*) from public.visitas
      where device_id = new.device_id and created_at > now() - interval '1 minute') >= 3 then
    return null;   -- se descarta en silencio
  end if;
  return new;
end $$;
drop trigger if exists visitas_antes_de_insertar on public.visitas;
create trigger visitas_antes_de_insertar before insert on public.visitas
  for each row execute function public.visitas_antes_de_insertar();

commit;


-- ================= Actualización 8 · Informe en vivo (mapaemergencia.org/informe.html) =================
-- PARCHE 8 · Informe en vivo (mapaemergencia.org/informe.html)
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez.
-- Requiere los parches 4 a 7.
--
-- La base recalcula el informe sola cada 5 minutos (pg_cron) y guarda una copia.
-- La página solo lee esa copia: aunque lo abran miles de personas, no carga la base.
-- Solo publica totales: nada de comentarios, ubicaciones exactas ni identificadores.

begin;

create table if not exists public.informe_cache (
  id          int primary key check (id = 1),
  datos       jsonb not null,
  actualizado timestamptz not null
);
alter table public.informe_cache enable row level security;
revoke all on public.informe_cache from anon, authenticated;

-- cálculo completo (no se puede llamar desde la página)
create or replace function public.informe_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
with t as (
  select device_id, created_at, luz, arbol,
         lag(luz)   over w as luz_ant,
         lag(arbol) over w as arbol_ant
  from public.reportes
  window w as (partition by device_id order by created_at)
),
u as (select distinct on (device_id) * from public.reportes order by device_id, created_at desc),
ua as (select * from u where created_at > now() - interval '24 hours'),
serie as (
  select date_trunc('hour', created_at at time zone 'America/Asuncion') as h,
         count(*) as n,
         round(100.0 * avg(luz::int), 1) as luz_pct,
         count(*) filter (where arbol > 0 and coalesce(arbol_ant, 0) = 0) as arb_n,
         count(*) filter (where arbol_ant > 0 and arbol = 0) as arb_l
  from t where created_at > now() - interval '14 days'
  group by 1
),
v as (select * from public.visitas),
vd as (select device_id, count(distinct sesion) as s,
              count(distinct (created_at at time zone 'America/Asuncion')::date) as d
       from v group by 1),
tramos as (
  select to_timestamp(floor(extract(epoch from created_at) / 300) * 300) as tramo,
         count(distinct sesion) as p
  from v where created_at > now() - interval '14 days'
  group by 1
),
uso_h as (
  select date_trunc('hour', tramo at time zone 'America/Asuncion') as h, max(p) as pico
  from tramos group by 1
)
select jsonb_build_object(
  'stats', jsonb_build_object(
     'reportes',    (select count(*) from public.reportes),
     'vecinos',     (select count(distinct device_id) from public.reportes),
     'ultima_hora', (select count(*) from public.reportes where created_at > now() - interval '1 hour'),
     'barrios',     (select count(distinct barrio_id) from public.reportes where barrio_id is not null),
     'puntos',      (select count(*) from public.puntos)),
  'desde',        (select min(created_at) from public.reportes),
  'vecinos',      (select count(distinct device_id) from public.reportes),
  'reportes',     (select count(*) from public.reportes),
  'actualizaron', (select count(*) from (select 1 from public.reportes group by device_id having count(*) > 1) x),
  'pico_hora',    (select jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n) from serie order by n desc limit 1),
  'activos24',    (select count(*) from ua),
  'luz',          (select round(100.0 * avg(luz::int), 1) from ua),
  'agua',         (select round(100.0 * avg(agua::int), 1) from ua),
  'senal',        (select round(100.0 * avg(senal::int), 1) from ua),
  'luz_volvio',   (select count(*) from t where luz_ant = false and luz = true),
  'recortes',     (select count(*) from t where luz_ant = true and luz = false),
  'arboles', jsonb_build_object(
     'reportados', (select count(*) from t where arbol > 0 and coalesce(arbol_ant, 0) = 0),
     'levantados', (select count(*) from t where arbol_ant > 0 and arbol = 0),
     'vigentes',   (select count(*) from u where arbol > 0),
     'cuadras',    (select count(distinct round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text) from u where arbol > 0),
     'n1', (select count(*) from u where arbol = 1),
     'n2', (select count(*) from u where arbol = 2),
     'n3', (select count(*) from u where arbol = 3),
     'n4', (select count(*) from u where arbol = 4),
     'fotos', (select count(*) from public.reportes where foto is not null)),
  'barrios', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'n', n, 'l', l, 'a', a, 's', s)), '[]'::jsonb) from (
     select barrio_id, count(*) as n, round(100.0 * avg((not luz)::int)) as l, round(100.0 * avg((not agua)::int)) as a, round(100.0 * avg((not senal)::int)) as s
     from ua where barrio_id is not null group by 1 having count(*) >= 3) z),
  'barrios_arb', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'v', v, 'u', uu)), '[]'::jsonb) from (
     select barrio_id, count(*) as v, count(*) filter (where arbol >= 3) as uu
     from u where arbol > 0 and barrio_id is not null group by 1) z),
  'serie', (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n, 'luz', luz_pct, 'an', arb_n, 'al', arb_l) order by h), '[]'::jsonb) from serie),
  'uso', jsonb_build_object(
     'desde',      (select min(created_at) from v),
     'personas',   (select count(*) from vd),
     'nuevas',     (select count(distinct device_id) from v where nuevo),
     'volvieron',  (select count(*) from vd where s >= 2),
     'otro_dia',   (select count(*) from vd where d >= 2),
     'visitas',    (select coalesce(sum(s), 0) from vd),
     'reportaron', (select count(*) from vd where device_id in (select device_id from public.reportes)),
     'ahora',      (select count(distinct sesion) from v where created_at > now() - interval '5 minutes'),
     'p24',        (select count(distinct device_id) from v where created_at > now() - interval '24 hours'),
     'pico',       (select jsonb_build_object('n', p, 't', to_char(tramo at time zone 'America/Asuncion', 'YYYY-MM-DD"T"HH24:MI')) from tramos order by p desc limit 1),
     'serie',      (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'p', pico) order by h), '[]'::jsonb) from uso_h))
);
$$;
revoke all on function public.informe_calcular() from public, anon, authenticated;

-- recalcula y guarda (lo usa el reloj interno; no se puede llamar desde la página)
create or replace function public.informe_refrescar() returns void
language plpgsql security definer set search_path = public as $$
begin
  if pg_try_advisory_xact_lock(7342001) then
    insert into public.informe_cache (id, datos, actualizado) values (1, public.informe_calcular(), now())
      on conflict (id) do update set datos = excluded.datos, actualizado = excluded.actualizado;
  end if;
end $$;
revoke all on function public.informe_refrescar() from public, anon, authenticated;

-- lo que pide la página: la copia guardada (si el reloj se frenara, la recalcula ella)
create or replace function public.informe() returns jsonb
language plpgsql security definer set search_path = public as $$
declare d jsonb; a timestamptz;
begin
  select datos, actualizado into d, a from public.informe_cache where id = 1;
  if a is null or a < now() - interval '20 minutes' then
    perform public.informe_refrescar();
    select datos, actualizado into d, a from public.informe_cache where id = 1;
  end if;
  return coalesce(d, '{}'::jsonb) || jsonb_build_object('actualizado', a);
end $$;
revoke all on function public.informe() from public;
grant execute on function public.informe() to anon, authenticated;

-- contadores de la barra superior del mapa (antes cada visitante los recalculaba)
create or replace function public.estadisticas_rapidas() returns jsonb
language plpgsql security definer set search_path = public as $$
declare d jsonb; a timestamptz;
begin
  select datos -> 'stats', actualizado into d, a from public.informe_cache where id = 1;
  if a is null or a < now() - interval '20 minutes' then
    perform public.informe_refrescar();
    select datos -> 'stats', actualizado into d, a from public.informe_cache where id = 1;
  end if;
  return d;
end $$;
revoke all on function public.estadisticas_rapidas() from public;
grant execute on function public.estadisticas_rapidas() to anon, authenticated;

commit;

-- primera copia
select public.informe_refrescar();

-- reloj interno: recalcula cada 5 minutos.
-- Si SOLO esta parte da error, avisame: el informe igual funciona, se recalcula al abrirlo.
create extension if not exists pg_cron;
select cron.schedule('informe-en-vivo', '*/5 * * * *', 'select public.informe_refrescar()');


-- ================= Actualización 9 · Copia guardada de los "cambios de estado" + árboles confirmados en el informe =================
-- PARCHE 9 · Copia guardada de los "cambios de estado" + árboles confirmados en el informe
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez. Requiere el parche 8.
--
-- Antes, cada visitante que abría el Resumen o tocaba un barrio le pedía a la base recalcular
-- los cambios de las últimas 24 h (160 ms cada vez, decenas de miles de veces).
-- Ahora la base los calcula una vez cada 2 minutos y todos reciben la misma copia.
-- Además, el informe en vivo suma la cifra conservadora de árboles: zonas de ~100 m
-- donde 2 o más vecinos distintos reportaron un árbol caído.

begin;

create table if not exists public.cambios_cache (
  id          int primary key check (id = 1),
  datos       jsonb not null,
  actualizado timestamptz not null
);
alter table public.cambios_cache enable row level security;
revoke all on public.cambios_cache from anon, authenticated;

create or replace function public.cambios_refrescar() returns void
language plpgsql security definer set search_path = public as $$
begin
  if pg_try_advisory_xact_lock(7342002) then
    insert into public.cambios_cache (id, datos, actualizado)
    select 1, coalesce(jsonb_agg(jsonb_build_object('created_at', created_at, 'barrio_id', barrio_id, 'servicio', servicio, 'cambio', cambio) order by created_at desc), '[]'::jsonb), now()
    from (select created_at, barrio_id, servicio, cambio from public.cambios
          where created_at > now() - interval '24 hours' order by created_at desc limit 20000) z
    on conflict (id) do update set datos = excluded.datos, actualizado = excluded.actualizado;
  end if;
end $$;
revoke all on function public.cambios_refrescar() from public, anon, authenticated;

create or replace function public.cambios_rapidos() returns jsonb
language plpgsql security definer set search_path = public as $$
declare d jsonb; a timestamptz;
begin
  select datos, actualizado into d, a from public.cambios_cache where id = 1;
  if a is null or a < now() - interval '10 minutes' then   -- por si el reloj se frenara
    perform public.cambios_refrescar();
    select datos into d from public.cambios_cache where id = 1;
  end if;
  return coalesce(d, '[]'::jsonb);
end $$;
revoke all on function public.cambios_rapidos() from public;
grant execute on function public.cambios_rapidos() to anon, authenticated;

-- informe en vivo: suma árboles confirmados
create or replace function public.informe_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
with t as (
  select device_id, created_at, luz, arbol,
         lag(luz)   over w as luz_ant,
         lag(arbol) over w as arbol_ant
  from public.reportes
  window w as (partition by device_id order by created_at)
),
u as (select distinct on (device_id) * from public.reportes order by device_id, created_at desc),
ua as (select * from u where created_at > now() - interval '24 hours'),
serie as (
  select date_trunc('hour', created_at at time zone 'America/Asuncion') as h,
         count(*) as n,
         round(100.0 * avg(luz::int), 1) as luz_pct,
         count(*) filter (where arbol > 0 and coalesce(arbol_ant, 0) = 0) as arb_n,
         count(*) filter (where arbol_ant > 0 and arbol = 0) as arb_l
  from t where created_at > now() - interval '14 days'
  group by 1
),
v as (select * from public.visitas),
vd as (select device_id, count(distinct sesion) as s,
              count(distinct (created_at at time zone 'America/Asuncion')::date) as d
       from v group by 1),
tramos as (
  select to_timestamp(floor(extract(epoch from created_at) / 300) * 300) as tramo,
         count(distinct sesion) as p
  from v where created_at > now() - interval '14 days'
  group by 1
),
uso_h as (
  select date_trunc('hour', tramo at time zone 'America/Asuncion') as h, max(p) as pico
  from tramos group by 1
)
select jsonb_build_object(
  'stats', jsonb_build_object(
     'reportes',    (select count(*) from public.reportes),
     'vecinos',     (select count(distinct device_id) from public.reportes),
     'ultima_hora', (select count(*) from public.reportes where created_at > now() - interval '1 hour'),
     'barrios',     (select count(distinct barrio_id) from public.reportes where barrio_id is not null),
     'puntos',      (select count(*) from public.puntos)),
  'desde',        (select min(created_at) from public.reportes),
  'vecinos',      (select count(distinct device_id) from public.reportes),
  'reportes',     (select count(*) from public.reportes),
  'actualizaron', (select count(*) from (select 1 from public.reportes group by device_id having count(*) > 1) x),
  'pico_hora',    (select jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n) from serie order by n desc limit 1),
  'activos24',    (select count(*) from ua),
  'luz',          (select round(100.0 * avg(luz::int), 1) from ua),
  'agua',         (select round(100.0 * avg(agua::int), 1) from ua),
  'senal',        (select round(100.0 * avg(senal::int), 1) from ua),
  'luz_volvio',   (select count(*) from t where luz_ant = false and luz = true),
  'recortes',     (select count(*) from t where luz_ant = true and luz = false),
  'arboles', jsonb_build_object(
     'reportados', (select count(*) from t where arbol > 0 and coalesce(arbol_ant, 0) = 0),
     'levantados', (select count(*) from t where arbol_ant > 0 and arbol = 0),
     'vigentes',   (select count(*) from u where arbol > 0),
     'cuadras',    (select count(distinct round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text) from u where arbol > 0),
     -- zonas de ~100 m con árbol reportado por 2 o más vecinos distintos (cifra conservadora)
     'confirmados', (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2) z),
     'conf_urg',    (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2 and max(arbol) >= 3) z),
     'n1', (select count(*) from u where arbol = 1),
     'n2', (select count(*) from u where arbol = 2),
     'n3', (select count(*) from u where arbol = 3),
     'n4', (select count(*) from u where arbol = 4),
     'fotos', (select count(*) from public.reportes where foto is not null)),
  'barrios', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'n', n, 'l', l, 'a', a, 's', s)), '[]'::jsonb) from (
     select barrio_id, count(*) as n, round(100.0 * avg((not luz)::int)) as l, round(100.0 * avg((not agua)::int)) as a, round(100.0 * avg((not senal)::int)) as s
     from ua where barrio_id is not null group by 1 having count(*) >= 3) z),
  'barrios_arb', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'v', v, 'u', uu)), '[]'::jsonb) from (
     select barrio_id, count(*) as v, count(*) filter (where arbol >= 3) as uu
     from u where arbol > 0 and barrio_id is not null group by 1) z),
  'serie', (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n, 'luz', luz_pct, 'an', arb_n, 'al', arb_l) order by h), '[]'::jsonb) from serie),
  'uso', jsonb_build_object(
     'desde',      (select min(created_at) from v),
     'personas',   (select count(*) from vd),
     'nuevas',     (select count(distinct device_id) from v where nuevo),
     'volvieron',  (select count(*) from vd where s >= 2),
     'otro_dia',   (select count(*) from vd where d >= 2),
     'visitas',    (select coalesce(sum(s), 0) from vd),
     'reportaron', (select count(*) from vd where device_id in (select device_id from public.reportes)),
     'ahora',      (select count(distinct sesion) from v where created_at > now() - interval '5 minutes'),
     'p24',        (select count(distinct device_id) from v where created_at > now() - interval '24 hours'),
     'pico',       (select jsonb_build_object('n', p, 't', to_char(tramo at time zone 'America/Asuncion', 'YYYY-MM-DD"T"HH24:MI')) from tramos order by p desc limit 1),
     'serie',      (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'p', pico) order by h), '[]'::jsonb) from uso_h))
);
$$;
revoke all on function public.informe_calcular() from public, anon, authenticated;

commit;

select public.cambios_refrescar();
select public.informe_refrescar();
select cron.schedule('cambios-rapidos', '*/2 * * * *', 'select public.cambios_refrescar()');


-- ================= Actualización 10 · Informe en vivo: barras de urgencia y ranking de barrios con los puntos confirmados =================
-- PARCHE 10 · Informe en vivo: barras de urgencia y ranking de barrios con los puntos confirmados
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez. Requiere el parche 9.
-- Cada punto confirmado (2 o más vecinos) se cuenta una vez, en su nivel más urgente,
-- así las barras suman lo mismo que la cifra principal.

begin;

create or replace function public.informe_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
with t as (
  select device_id, created_at, luz, arbol,
         lag(luz)   over w as luz_ant,
         lag(arbol) over w as arbol_ant
  from public.reportes
  window w as (partition by device_id order by created_at)
),
u as (select distinct on (device_id) * from public.reportes order by device_id, created_at desc),
ua as (select * from u where created_at > now() - interval '24 hours'),
serie as (
  select date_trunc('hour', created_at at time zone 'America/Asuncion') as h,
         count(*) as n,
         round(100.0 * avg(luz::int), 1) as luz_pct,
         count(*) filter (where arbol > 0 and coalesce(arbol_ant, 0) = 0) as arb_n,
         count(*) filter (where arbol_ant > 0 and arbol = 0) as arb_l
  from t where created_at > now() - interval '14 days'
  group by 1
),
v as (select * from public.visitas),
vd as (select device_id, count(distinct sesion) as s,
              count(distinct (created_at at time zone 'America/Asuncion')::date) as d
       from v group by 1),
tramos as (
  select to_timestamp(floor(extract(epoch from created_at) / 300) * 300) as tramo,
         count(distinct sesion) as p
  from v where created_at > now() - interval '14 days'
  group by 1
),
uso_h as (
  select date_trunc('hour', tramo at time zone 'America/Asuncion') as h, max(p) as pico
  from tramos group by 1
)
select jsonb_build_object(
  'stats', jsonb_build_object(
     'reportes',    (select count(*) from public.reportes),
     'vecinos',     (select count(distinct device_id) from public.reportes),
     'ultima_hora', (select count(*) from public.reportes where created_at > now() - interval '1 hour'),
     'barrios',     (select count(distinct barrio_id) from public.reportes where barrio_id is not null),
     'puntos',      (select count(*) from public.puntos),
     -- total de la ciudad, igual que el informe en vivo
     'arb_conf',    (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2) z)),
  'desde',        (select min(created_at) from public.reportes),
  'vecinos',      (select count(distinct device_id) from public.reportes),
  'reportes',     (select count(*) from public.reportes),
  'actualizaron', (select count(*) from (select 1 from public.reportes group by device_id having count(*) > 1) x),
  'pico_hora',    (select jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n) from serie order by n desc limit 1),
  'activos24',    (select count(*) from ua),
  'luz',          (select round(100.0 * avg(luz::int), 1) from ua),
  'agua',         (select round(100.0 * avg(agua::int), 1) from ua),
  'senal',        (select round(100.0 * avg(senal::int), 1) from ua),
  'luz_volvio',   (select count(*) from t where luz_ant = false and luz = true),
  'recortes',     (select count(*) from t where luz_ant = true and luz = false),
  'arboles', jsonb_build_object(
     'reportados', (select count(*) from t where arbol > 0 and coalesce(arbol_ant, 0) = 0),
     'levantados', (select count(*) from t where arbol_ant > 0 and arbol = 0),
     'vigentes',   (select count(*) from u where arbol > 0),
     'cuadras',    (select count(distinct round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text) from u where arbol > 0),
     -- zonas de ~100 m con árbol reportado por 2 o más vecinos distintos (cifra conservadora)
     'confirmados', (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2) z),
     'conf_urg',    (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2 and max(arbol) >= 3) z),
     -- puntos confirmados por su nivel más urgente (suman 'confirmados')
     'conf_niv',    (select jsonb_build_object('n1', count(*) filter (where peor = 1), 'n2', count(*) filter (where peor = 2),
                                               'n3', count(*) filter (where peor = 3), 'n4', count(*) filter (where peor = 4))
                     from (select max(arbol) as peor from u where arbol > 0
                           group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                           having count(*) >= 2) z),
     'n1', (select count(*) from u where arbol = 1),
     'n2', (select count(*) from u where arbol = 2),
     'n3', (select count(*) from u where arbol = 3),
     'n4', (select count(*) from u where arbol = 4),
     'fotos', (select count(*) from public.reportes where foto is not null)),
  'barrios', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'n', n, 'l', l, 'a', a, 's', s)), '[]'::jsonb) from (
     select barrio_id, count(*) as n, round(100.0 * avg((not luz)::int)) as l, round(100.0 * avg((not agua)::int)) as a, round(100.0 * avg((not senal)::int)) as s
     from ua where barrio_id is not null group by 1 having count(*) >= 3) z),
  -- ranking de barrios: puntos confirmados (2 o más vecinos) y cuántos son urgentes
  'barrios_arb', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'v', v, 'u', uu)), '[]'::jsonb) from (
     select barrio_id, count(*) as v, count(*) filter (where peor >= 3) as uu
     from (select min(barrio_id) as barrio_id, max(arbol) as peor from u where arbol > 0
           group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
           having count(*) >= 2) zc
     where barrio_id is not null group by 1) z),
  'serie', (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n, 'luz', luz_pct, 'an', arb_n, 'al', arb_l) order by h), '[]'::jsonb) from serie),
  'uso', jsonb_build_object(
     'desde',      (select min(created_at) from v),
     'personas',   (select count(*) from vd),
     'nuevas',     (select count(distinct device_id) from v where nuevo),
     'volvieron',  (select count(*) from vd where s >= 2),
     'otro_dia',   (select count(*) from vd where d >= 2),
     'visitas',    (select coalesce(sum(s), 0) from vd),
     'reportaron', (select count(*) from vd where device_id in (select device_id from public.reportes)),
     'ahora',      (select count(distinct sesion) from v where created_at > now() - interval '5 minutes'),
     'p24',        (select count(distinct device_id) from v where created_at > now() - interval '24 hours'),
     'pico',       (select jsonb_build_object('n', p, 't', to_char(tramo at time zone 'America/Asuncion', 'YYYY-MM-DD"T"HH24:MI')) from tramos order by p desc limit 1),
     'serie',      (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'p', pico) order by h), '[]'::jsonb) from uso_h))
);
$$;
revoke all on function public.informe_calcular() from public, anon, authenticated;

commit;

select public.informe_refrescar();


-- ================= Actualización 11 · Gran Asunción: la base acepta códigos de barrio de Central (además de Asunción) =================
-- PARCHE 11 · Gran Asunción: la base acepta códigos de barrio de Central (además de Asunción)
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez.
-- Correr ANTES de subir la versión del mapa con el Gran Asunción.
-- Códigos del INE: Asunción "00" + 5 dígitos (7) · Central "11" + 6 dígitos (8).

begin;

do $$
declare c record;
begin
  for c in
    select conrelid::regclass as tabla, conname
    from pg_constraint
    where contype = 'c' and conrelid in ('public.reportes'::regclass, 'public.puntos'::regclass)
      and pg_get_constraintdef(oid) ilike '%barrio_id%'
  loop
    execute format('alter table %s drop constraint %I', c.tabla, c.conname);
  end loop;
end $$;

alter table public.reportes add constraint reportes_barrio_id_check
  check (barrio_id is null or barrio_id ~ '^07[0-9]{5}$');
alter table public.puntos add constraint puntos_barrio_id_check
  check (barrio_id is null or barrio_id ~ '^07[0-9]{5}$');

commit;


-- ================= Actualización 12 · Informe en vivo: señal por operadora (Tigo, Personal, Claro) =================
-- PARCHE 12 · Informe en vivo: señal por operadora (Tigo, Personal, Claro)
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez. Requiere el parche 10.

begin;

create or replace function public.informe_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
with t as (
  select device_id, created_at, luz, arbol,
         lag(luz)   over w as luz_ant,
         lag(arbol) over w as arbol_ant
  from public.reportes
  window w as (partition by device_id order by created_at)
),
u as (select distinct on (device_id) * from public.reportes order by device_id, created_at desc),
ua as (select * from u where created_at > now() - interval '24 hours'),
serie as (
  select date_trunc('hour', created_at at time zone 'America/Asuncion') as h,
         count(*) as n,
         round(100.0 * avg(luz::int), 1) as luz_pct,
         count(*) filter (where arbol > 0 and coalesce(arbol_ant, 0) = 0) as arb_n,
         count(*) filter (where arbol_ant > 0 and arbol = 0) as arb_l
  from t where created_at > now() - interval '14 days'
  group by 1
),
v as (select * from public.visitas),
vd as (select device_id, count(distinct sesion) as s,
              count(distinct (created_at at time zone 'America/Asuncion')::date) as d
       from v group by 1),
tramos as (
  select to_timestamp(floor(extract(epoch from created_at) / 300) * 300) as tramo,
         count(distinct sesion) as p
  from v where created_at > now() - interval '14 days'
  group by 1
),
uso_h as (
  select date_trunc('hour', tramo at time zone 'America/Asuncion') as h, max(p) as pico
  from tramos group by 1
)
select jsonb_build_object(
  'stats', jsonb_build_object(
     'reportes',    (select count(*) from public.reportes),
     'vecinos',     (select count(distinct device_id) from public.reportes),
     'ultima_hora', (select count(*) from public.reportes where created_at > now() - interval '1 hour'),
     'barrios',     (select count(distinct barrio_id) from public.reportes where barrio_id is not null),
     'puntos',      (select count(*) from public.puntos),
     -- total de la ciudad, igual que el informe en vivo
     'arb_conf',    (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2) z)),
  'desde',        (select min(created_at) from public.reportes),
  'vecinos',      (select count(distinct device_id) from public.reportes),
  'reportes',     (select count(*) from public.reportes),
  'actualizaron', (select count(*) from (select 1 from public.reportes group by device_id having count(*) > 1) x),
  'pico_hora',    (select jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n) from serie order by n desc limit 1),
  'activos24',    (select count(*) from ua),
  'luz',          (select round(100.0 * avg(luz::int), 1) from ua),
  'agua',         (select round(100.0 * avg(agua::int), 1) from ua),
  'senal',        (select round(100.0 * avg(senal::int), 1) from ua),
  -- señal por operadora (último reporte de cada vecino en 24 h)
  'operadoras', (select coalesce(jsonb_agg(jsonb_build_object('op', operadora, 'n', n, 'sin', s0, 'va', s1, 'buena', s2) order by n desc), '[]'::jsonb) from (
     select operadora, count(*) as n, count(*) filter (where senal_nivel = 0) as s0,
            count(*) filter (where senal_nivel = 1) as s1, count(*) filter (where senal_nivel = 2) as s2
     from ua where operadora is not null and operadora <> '' group by 1) z),
  'luz_volvio',   (select count(*) from t where luz_ant = false and luz = true),
  'recortes',     (select count(*) from t where luz_ant = true and luz = false),
  'arboles', jsonb_build_object(
     'reportados', (select count(*) from t where arbol > 0 and coalesce(arbol_ant, 0) = 0),
     'levantados', (select count(*) from t where arbol_ant > 0 and arbol = 0),
     'vigentes',   (select count(*) from u where arbol > 0),
     'cuadras',    (select count(distinct round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text) from u where arbol > 0),
     -- zonas de ~100 m con árbol reportado por 2 o más vecinos distintos (cifra conservadora)
     'confirmados', (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2) z),
     'conf_urg',    (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2 and max(arbol) >= 3) z),
     -- puntos confirmados por su nivel más urgente (suman 'confirmados')
     'conf_niv',    (select jsonb_build_object('n1', count(*) filter (where peor = 1), 'n2', count(*) filter (where peor = 2),
                                               'n3', count(*) filter (where peor = 3), 'n4', count(*) filter (where peor = 4))
                     from (select max(arbol) as peor from u where arbol > 0
                           group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                           having count(*) >= 2) z),
     'n1', (select count(*) from u where arbol = 1),
     'n2', (select count(*) from u where arbol = 2),
     'n3', (select count(*) from u where arbol = 3),
     'n4', (select count(*) from u where arbol = 4),
     'fotos', (select count(*) from public.reportes where foto is not null)),
  'barrios', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'n', n, 'l', l, 'a', a, 's', s)), '[]'::jsonb) from (
     select barrio_id, count(*) as n, round(100.0 * avg((not luz)::int)) as l, round(100.0 * avg((not agua)::int)) as a, round(100.0 * avg((not senal)::int)) as s
     from ua where barrio_id is not null group by 1 having count(*) >= 3) z),
  -- ranking de barrios: puntos confirmados (2 o más vecinos) y cuántos son urgentes
  'barrios_arb', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'v', v, 'u', uu)), '[]'::jsonb) from (
     select barrio_id, count(*) as v, count(*) filter (where peor >= 3) as uu
     from (select min(barrio_id) as barrio_id, max(arbol) as peor from u where arbol > 0
           group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
           having count(*) >= 2) zc
     where barrio_id is not null group by 1) z),
  'serie', (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n, 'luz', luz_pct, 'an', arb_n, 'al', arb_l) order by h), '[]'::jsonb) from serie),
  'uso', jsonb_build_object(
     'desde',      (select min(created_at) from v),
     'personas',   (select count(*) from vd),
     'nuevas',     (select count(distinct device_id) from v where nuevo),
     'volvieron',  (select count(*) from vd where s >= 2),
     'otro_dia',   (select count(*) from vd where d >= 2),
     'visitas',    (select coalesce(sum(s), 0) from vd),
     'reportaron', (select count(*) from vd where device_id in (select device_id from public.reportes)),
     'ahora',      (select count(distinct sesion) from v where created_at > now() - interval '5 minutes'),
     'p24',        (select count(distinct device_id) from v where created_at > now() - interval '24 hours'),
     'pico',       (select jsonb_build_object('n', p, 't', to_char(tramo at time zone 'America/Asuncion', 'YYYY-MM-DD"T"HH24:MI')) from tramos order by p desc limit 1),
     'serie',      (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'p', pico) order by h), '[]'::jsonb) from uso_h))
);
$$;
revoke all on function public.informe_calcular() from public, anon, authenticated;

commit;

select public.informe_refrescar();


-- ================= Actualización 13 · Panel técnico (/panel.html) y visitas fuera del informe público =================
-- PARCHE 13 · Panel técnico (/panel.html) y visitas fuera del informe público
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez. Requiere el parche 12.
-- El panel es público (open data) pero no está enlazado desde el mapa.
-- Los datos técnicos se calculan como mucho una vez cada 5 minutos.

begin;

drop table if exists public.panel_clave;
drop function if exists public.panel(text);

create table if not exists public.panel_cache (
  id          int primary key check (id = 1),
  datos       jsonb not null,
  actualizado timestamptz not null
);
alter table public.panel_cache enable row level security;
revoke all on public.panel_cache from anon, authenticated;

-- el informe público ya no muestra datos de visitas
create or replace function public.informe() returns jsonb
language plpgsql security definer set search_path = public as $$
declare d jsonb; a timestamptz;
begin
  select datos, actualizado into d, a from public.informe_cache where id = 1;
  if a is null or a < now() - interval '20 minutes' then
    perform public.informe_refrescar();
    select datos, actualizado into d, a from public.informe_cache where id = 1;
  end if;
  return (coalesce(d, '{}'::jsonb) - 'uso') || jsonb_build_object('actualizado', a);
end $$;
revoke all on function public.informe() from public;
grant execute on function public.informe() to anon, authenticated;

-- datos técnicos (se guardan en panel_cache)
create or replace function public.panel_tecnico() returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  with t as (
    select luz, agua, senal, arbol,
           lag(luz) over w as luz_a, lag(agua) over w as agua_a, lag(senal) over w as senal_a, lag(arbol) over w as arbol_a,
           row_number() over w as nro
    from public.reportes window w as (partition by device_id order by created_at)
  ), upd as (select * from t where nro > 1)
  select jsonb_build_object(
    'act_total',  (select count(*) from upd),
    'act_igual',  (select count(*) from upd where luz = luz_a and agua = agua_a and senal = senal_a and arbol is not distinct from arbol_a),
    'act_arbol',  (select count(*) from upd where luz = luz_a and agua = agua_a and senal = senal_a and arbol is distinct from arbol_a),
    'act_cambio', (select count(*) from upd where luz <> luz_a or agua <> agua_a or senal <> senal_a),
    'sin_barrio', (select count(*) from (select distinct on (device_id) barrio_id from public.reportes order by device_id, created_at desc) z where barrio_id is null),
    'db_tamano',  pg_size_pretty(pg_database_size(current_database())),
    'tablas',     (select jsonb_agg(jsonb_build_object('t', relname, 'filas', n_live_tup, 'tam', pg_size_pretty(pg_total_relation_size(relid))) order by pg_total_relation_size(relid) desc) from pg_stat_user_tables where schemaname = 'public'),
    'cron_ok',    (select count(*) from cron.job_run_details where status = 'succeeded' and start_time > now() - interval '24 hours'),
    'cron_error', (select count(*) from cron.job_run_details where status = 'failed' and start_time > now() - interval '24 hours'),
    'conexiones', (select count(*) from pg_stat_activity where datname = current_database())
  );
$$;
revoke all on function public.panel_tecnico() from public, anon, authenticated;

create or replace function public.panel() returns jsonb
language plpgsql security definer set search_path = public as $$
declare d jsonb; a timestamptz; t jsonb; ta timestamptz;
begin
  select datos, actualizado into t, ta from public.panel_cache where id = 1;
  if ta is null or ta < now() - interval '5 minutes' then
    if pg_try_advisory_xact_lock(7342003) then
      t := public.panel_tecnico(); ta := now();
      insert into public.panel_cache (id, datos, actualizado) values (1, t, ta)
        on conflict (id) do update set datos = excluded.datos, actualizado = excluded.actualizado;
    end if;
  end if;
  select datos, actualizado into d, a from public.informe_cache where id = 1;
  return coalesce(d, '{}'::jsonb) || jsonb_build_object('actualizado', a, 'tecnico', coalesce(t, '{}'::jsonb));
end $$;
revoke all on function public.panel() from public;
grant execute on function public.panel() to anon, authenticated;

commit;


-- ================= Actualización 14 · Gran Asunción en la base: barrios de Central, reportes viejos ubicados y "Por ciudad" en el informe =================
-- PARCHE 14 · Gran Asunción en la base: barrios de Central, reportes viejos ubicados y "Por ciudad" en el informe
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez. Requiere los parches 11 y 12.
-- Puede tardar unos segundos: ubica en su barrio los reportes que se guardaron sin barrio.
-- Usa PostGIS, la extensión de mapas que Supabase trae incluida.

begin;
set local search_path = public, extensions;

create extension if not exists postgis with schema extensions;

create table if not exists public.barrios_geo (
  id     text primary key,
  nombre text not null,
  ciudad text not null,
  geom   extensions.geometry(MultiPolygon, 4326) not null
);
create index if not exists barrios_geo_gix on public.barrios_geo using gist (geom);
alter table public.barrios_geo enable row level security;
revoke all on public.barrios_geo from anon, authenticated;

-- Barrios de Encarnación (© colaboradores de OpenStreetMap, ODbL) y zonas aproximadas de Cambyretá (trazadas sobre el mapa de localidades de SENEPA). Se generan desde barrios.js.
insert into public.barrios_geo (id, nombre, ciudad, geom) values
('0701001','8 de Diciembre','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.9233,-27.28205],[-55.91732,-27.27714],[-55.91724,-27.27723],[-55.91668,-27.27787],[-55.91627,-27.27825],[-55.9159,-27.27867],[-55.91544,-27.27925],[-55.91478,-27.27981],[-55.91444,-27.28],[-55.91401,-27.2803],[-55.91329,-27.28086],[-55.91292,-27.28168],[-55.91267,-27.28239],[-55.91249,-27.28282],[-55.91236,-27.2833],[-55.91225,-27.28388],[-55.91222,-27.28419],[-55.9123,-27.28442],[-55.91248,-27.28473],[-55.91273,-27.28512],[-55.91296,-27.28564],[-55.9133,-27.28603],[-55.9137,-27.28635],[-55.9141,-27.28662],[-55.9144,-27.28696],[-55.91448,-27.28722],[-55.91422,-27.28759],[-55.91391,-27.28793],[-55.91355,-27.2883],[-55.91289,-27.28874],[-55.91114,-27.28958],[-55.91041,-27.28987],[-55.90967,-27.29031],[-55.90907,-27.29082],[-55.90834,-27.29149],[-55.90766,-27.29215],[-55.90682,-27.29291],[-55.90672,-27.29316],[-55.90677,-27.29347],[-55.9071,-27.2942],[-55.90744,-27.29471],[-55.9076,-27.29494],[-55.90766,-27.29508],[-55.9076,-27.29531],[-55.9073,-27.29561],[-55.90573,-27.2964],[-55.90472,-27.29704],[-55.90448,-27.29725],[-55.90442,-27.29731],[-55.9044,-27.29736],[-55.90442,-27.29747],[-55.90456,-27.29757],[-55.90462,-27.29759],[-55.90471,-27.2976],[-55.90479,-27.29756],[-55.905,-27.29743],[-55.90534,-27.2972],[-55.90575,-27.29694],[-55.9061,-27.29673],[-55.90651,-27.29653],[-55.9071,-27.29626],[-55.90749,-27.29606],[-55.90816,-27.29575],[-55.90877,-27.29546],[-55.90928,-27.29523],[-55.90994,-27.29493],[-55.91053,-27.29456],[-55.91071,-27.29445],[-55.91096,-27.29428],[-55.91114,-27.29417],[-55.91138,-27.29408],[-55.91156,-27.29402],[-55.91178,-27.29397],[-55.91203,-27.29397],[-55.91238,-27.29394],[-55.91264,-27.2939],[-55.91289,-27.29385],[-55.91314,-27.29376],[-55.9134,-27.29364],[-55.91367,-27.29357],[-55.9138,-27.29354],[-55.91401,-27.2935],[-55.91427,-27.29343],[-55.9146,-27.29337],[-55.91482,-27.29336],[-55.91507,-27.29334],[-55.91542,-27.29329],[-55.91597,-27.29316],[-55.91652,-27.29308],[-55.91877,-27.29261],[-55.91921,-27.29251],[-55.91949,-27.29244],[-55.9197,-27.29237],[-55.91984,-27.2923],[-55.92016,-27.29195],[-55.92254,-27.28958],[-55.91875,-27.28646],[-55.91964,-27.28559],[-55.92016,-27.28509],[-55.92083,-27.28444],[-55.92105,-27.28423],[-55.9233,-27.28205]]]}'),4326)),3))),
('0701002','Bernardino Caballero','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.85955,-27.32565],[-55.85973,-27.32567],[-55.86085,-27.32577],[-55.86093,-27.32578],[-55.86107,-27.32579],[-55.86233,-27.32591],[-55.86241,-27.32591],[-55.86255,-27.32593],[-55.86377,-27.32602],[-55.86386,-27.32603],[-55.86402,-27.32604],[-55.86524,-27.32615],[-55.86536,-27.32616],[-55.86547,-27.32507],[-55.86557,-27.32402],[-55.86569,-27.32297],[-55.86575,-27.32234],[-55.86579,-27.32191],[-55.86587,-27.32118],[-55.86592,-27.32092],[-55.8659,-27.32078],[-55.86587,-27.32068],[-55.86582,-27.32059],[-55.86578,-27.32056],[-55.86574,-27.32052],[-55.86572,-27.32048],[-55.86572,-27.32042],[-55.86573,-27.32036],[-55.86575,-27.32033],[-55.8658,-27.32028],[-55.86574,-27.32023],[-55.86567,-27.32019],[-55.86557,-27.32015],[-55.86534,-27.32006],[-55.86516,-27.32002],[-55.86473,-27.31993],[-55.8631,-27.31957],[-55.86198,-27.31935],[-55.86181,-27.31932],[-55.86161,-27.31929],[-55.86072,-27.31919],[-55.86065,-27.31915],[-55.86057,-27.31913],[-55.86048,-27.31913],[-55.86041,-27.31916],[-55.86035,-27.31922],[-55.86032,-27.31929],[-55.85546,-27.3202],[-55.85552,-27.32029],[-55.85556,-27.32039],[-55.85562,-27.32049],[-55.85569,-27.32065],[-55.85577,-27.32083],[-55.85639,-27.32206],[-55.85705,-27.32327],[-55.85711,-27.32335],[-55.85717,-27.32344],[-55.85732,-27.32362],[-55.85741,-27.32372],[-55.85753,-27.32384],[-55.85787,-27.32418],[-55.85812,-27.32442],[-55.8582,-27.3245],[-55.85837,-27.32468],[-55.8592,-27.3255],[-55.85935,-27.32561],[-55.85937,-27.32562],[-55.85941,-27.32563],[-55.85951,-27.32565],[-55.85953,-27.32565],[-55.85955,-27.32565]]]}'),4326)),3))),
('0701003','Boquerón','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.85955,-27.32565],[-55.85953,-27.32565],[-55.85951,-27.32565],[-55.85958,-27.32582],[-55.85957,-27.32588],[-55.85956,-27.32589],[-55.85954,-27.32608],[-55.85946,-27.32688],[-55.85945,-27.32695],[-55.85944,-27.32707],[-55.85942,-27.32723],[-55.8593,-27.32844],[-55.85914,-27.32972],[-55.85903,-27.33082],[-55.859,-27.33114],[-55.85889,-27.33225],[-55.85882,-27.3329],[-55.85875,-27.33358],[-55.85859,-27.33493],[-55.8599,-27.33504],[-55.8614,-27.33516],[-55.86289,-27.33529],[-55.86437,-27.33542],[-55.86452,-27.33408],[-55.86466,-27.33273],[-55.86477,-27.33164],[-55.8648,-27.33139],[-55.86492,-27.33025],[-55.86506,-27.32895],[-55.86521,-27.32759],[-55.86535,-27.32628],[-55.86536,-27.32616],[-55.86524,-27.32615],[-55.86402,-27.32604],[-55.86386,-27.32603],[-55.86377,-27.32602],[-55.86255,-27.32593],[-55.86241,-27.32591],[-55.86233,-27.32591],[-55.86107,-27.32579],[-55.86093,-27.32578],[-55.86085,-27.32577],[-55.85973,-27.32567],[-55.85955,-27.32565]]]}'),4326)),3))),
('0701004','Buena Vista','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.85841,-27.35332],[-55.85843,-27.35368],[-55.85851,-27.35591],[-55.85851,-27.3572],[-55.85853,-27.35739],[-55.85853,-27.35748],[-55.85855,-27.35772],[-55.85859,-27.35877],[-55.85864,-27.35974],[-55.85869,-27.36085],[-55.85859,-27.36118],[-55.85872,-27.36273],[-55.8587,-27.36298],[-55.85868,-27.36317],[-55.85864,-27.3634],[-55.85859,-27.36362],[-55.85853,-27.36382],[-55.85847,-27.36397],[-55.85837,-27.36417],[-55.85828,-27.3644],[-55.85814,-27.36462],[-55.85802,-27.36478],[-55.85789,-27.36493],[-55.8577,-27.36513],[-55.85746,-27.36534],[-55.85724,-27.36551],[-55.85704,-27.36564],[-55.8568,-27.36575],[-55.85657,-27.36583],[-55.85631,-27.36591],[-55.856,-27.36599],[-55.85569,-27.36605],[-55.85545,-27.36608],[-55.85542,-27.36608],[-55.85518,-27.36609],[-55.85494,-27.3661],[-55.85467,-27.36607],[-55.85462,-27.36598],[-55.85444,-27.36571],[-55.85424,-27.36536],[-55.85412,-27.36516],[-55.85406,-27.36504],[-55.85388,-27.3647],[-55.85415,-27.36413],[-55.85394,-27.36374],[-55.85378,-27.36349],[-55.85327,-27.36258],[-55.85261,-27.36255],[-55.8524,-27.36222],[-55.85238,-27.36218],[-55.85221,-27.36191],[-55.85213,-27.36179],[-55.85201,-27.36159],[-55.85187,-27.36139],[-55.85161,-27.36097],[-55.8515,-27.36082],[-55.85139,-27.36066],[-55.85127,-27.36048],[-55.85123,-27.36041],[-55.85115,-27.36027],[-55.85099,-27.36003],[-55.85088,-27.35983],[-55.85083,-27.35973],[-55.85079,-27.35964],[-55.85064,-27.35933],[-55.85058,-27.35918],[-55.85049,-27.35886],[-55.85046,-27.35866],[-55.85046,-27.35858],[-55.85046,-27.35852],[-55.85046,-27.35837],[-55.85048,-27.35833],[-55.85049,-27.3583],[-55.8505,-27.35826],[-55.8505,-27.35822],[-55.85055,-27.35812],[-55.8506,-27.35805],[-55.85065,-27.35799],[-55.85071,-27.35792],[-55.85094,-27.35768],[-55.85157,-27.35715],[-55.85224,-27.3566],[-55.85237,-27.35651],[-55.85252,-27.35642],[-55.85261,-27.35637],[-55.85277,-27.35632],[-55.85292,-27.35626],[-55.85305,-27.35622],[-55.85321,-27.35618],[-55.85337,-27.35615],[-55.85357,-27.35611],[-55.85394,-27.35605],[-55.85417,-27.356],[-55.85434,-27.35597],[-55.85441,-27.35596],[-55.85458,-27.35592],[-55.85487,-27.35584],[-55.85493,-27.35582],[-55.85497,-27.3558],[-55.85507,-27.35575],[-55.85521,-27.35566],[-55.8553,-27.35561],[-55.85551,-27.35547],[-55.85597,-27.35515],[-55.85713,-27.35433],[-55.85781,-27.35384],[-55.85791,-27.35375],[-55.85798,-27.35366],[-55.85808,-27.35356],[-55.85817,-27.35348],[-55.85828,-27.35341],[-55.85841,-27.35332]]]}'),4326)),3))),
('0701005','Carlos Antonio López','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.87329,-27.32684],[-55.87345,-27.32685],[-55.87446,-27.32694],[-55.87467,-27.32696],[-55.87476,-27.32699],[-55.87491,-27.32705],[-55.87492,-27.32705],[-55.87527,-27.32711],[-55.87549,-27.32716],[-55.8755,-27.32719],[-55.87553,-27.32721],[-55.87556,-27.32724],[-55.87558,-27.32733],[-55.87557,-27.32744],[-55.87544,-27.32843],[-55.87534,-27.32913],[-55.87506,-27.33106],[-55.87504,-27.33119],[-55.87504,-27.33128],[-55.87489,-27.33243],[-55.87487,-27.33253],[-55.87422,-27.33247],[-55.87272,-27.33234],[-55.87261,-27.33233],[-55.87107,-27.33219],[-55.86958,-27.33209],[-55.86806,-27.33193],[-55.86659,-27.3318],[-55.86477,-27.33164],[-55.8648,-27.33139],[-55.86492,-27.33025],[-55.86506,-27.32895],[-55.86521,-27.32759],[-55.86535,-27.32628],[-55.86536,-27.32616],[-55.86551,-27.32617],[-55.86712,-27.32632],[-55.86717,-27.32632],[-55.86734,-27.32633],[-55.86763,-27.32636],[-55.86799,-27.32639],[-55.86854,-27.32643],[-55.86865,-27.32644],[-55.8688,-27.32645],[-55.8695,-27.32651],[-55.87003,-27.32656],[-55.87015,-27.32657],[-55.87028,-27.32658],[-55.87153,-27.32669],[-55.87164,-27.3267],[-55.87176,-27.3267],[-55.87192,-27.32672],[-55.87304,-27.32681],[-55.87312,-27.32682],[-55.87315,-27.32682],[-55.87329,-27.32684]]]}'),4326)),3))),
('0701006','Catedral','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.86958,-27.33209],[-55.86806,-27.33193],[-55.86659,-27.3318],[-55.86477,-27.33164],[-55.86466,-27.33273],[-55.86452,-27.33408],[-55.86437,-27.33542],[-55.86424,-27.33676],[-55.8641,-27.33811],[-55.86394,-27.33944],[-55.86388,-27.33994],[-55.86386,-27.34014],[-55.86378,-27.34078],[-55.86378,-27.34085],[-55.86377,-27.34101],[-55.8638,-27.34116],[-55.86404,-27.34157],[-55.86471,-27.34276],[-55.86605,-27.34217],[-55.86616,-27.34213],[-55.86728,-27.34164],[-55.86739,-27.34159],[-55.8675,-27.34154],[-55.86816,-27.34125],[-55.86832,-27.34118],[-55.86872,-27.341],[-55.86868,-27.3409],[-55.86865,-27.34084],[-55.86864,-27.34078],[-55.86864,-27.34073],[-55.86873,-27.33986],[-55.86888,-27.33852],[-55.86903,-27.33718],[-55.86917,-27.33582],[-55.86932,-27.33449],[-55.86947,-27.33313],[-55.86958,-27.33209]]]}'),4326)),3))),
('0701007','Circuito Comercial','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.84681,-27.35556],[-55.84613,-27.35576],[-55.84544,-27.35597],[-55.8451,-27.35612],[-55.84491,-27.35624],[-55.84473,-27.35635],[-55.84467,-27.35641],[-55.84464,-27.35648],[-55.84462,-27.35657],[-55.84467,-27.35687],[-55.84507,-27.35728],[-55.84719,-27.35947],[-55.8478,-27.36],[-55.84796,-27.36017],[-55.84806,-27.36028],[-55.84828,-27.36053],[-55.84842,-27.36068],[-55.8486,-27.36088],[-55.84869,-27.36097],[-55.84875,-27.36103],[-55.84916,-27.36147],[-55.85169,-27.36411],[-55.85172,-27.36414],[-55.85175,-27.36407],[-55.85214,-27.36338],[-55.85261,-27.36255],[-55.8524,-27.36222],[-55.85238,-27.36218],[-55.85221,-27.36191],[-55.85213,-27.36179],[-55.85201,-27.36159],[-55.85187,-27.36139],[-55.85161,-27.36097],[-55.8515,-27.36082],[-55.85139,-27.36066],[-55.85127,-27.36048],[-55.85123,-27.36041],[-55.85115,-27.36027],[-55.85099,-27.36003],[-55.85088,-27.35983],[-55.85083,-27.35973],[-55.85079,-27.35964],[-55.85064,-27.35933],[-55.85058,-27.35918],[-55.85049,-27.35886],[-55.85046,-27.35866],[-55.85046,-27.35858],[-55.85046,-27.35852],[-55.85046,-27.35837],[-55.85048,-27.35833],[-55.85049,-27.3583],[-55.8505,-27.35826],[-55.8505,-27.35822],[-55.85049,-27.35819],[-55.85048,-27.35816],[-55.85046,-27.35813],[-55.85044,-27.35811],[-55.85041,-27.35808],[-55.85039,-27.35806],[-55.85036,-27.35805],[-55.85032,-27.35803],[-55.85029,-27.35802],[-55.85026,-27.35802],[-55.85022,-27.35802],[-55.85019,-27.35802],[-55.85016,-27.35801],[-55.85008,-27.35797],[-55.85001,-27.35794],[-55.84996,-27.3579],[-55.84991,-27.35786],[-55.84916,-27.35712],[-55.84858,-27.35655],[-55.84799,-27.35597],[-55.8479,-27.35589],[-55.84768,-27.35568],[-55.84763,-27.35563],[-55.8476,-27.35559],[-55.84757,-27.35552],[-55.84755,-27.35548],[-55.84754,-27.35542],[-55.84755,-27.35535],[-55.84753,-27.35529],[-55.84749,-27.35524],[-55.84744,-27.3552],[-55.84738,-27.35518],[-55.84732,-27.35517],[-55.84725,-27.35517],[-55.84719,-27.3552],[-55.84714,-27.35523],[-55.84711,-27.35528],[-55.84709,-27.35534],[-55.84701,-27.35544],[-55.84691,-27.35551],[-55.84681,-27.35556]]]}'),4326)),3))),
('0701008','Ciudad Nueva','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.85842,-27.34818],[-55.8587,-27.34805],[-55.85871,-27.34853],[-55.85871,-27.34873],[-55.85871,-27.34878],[-55.85871,-27.34883],[-55.8587,-27.34888],[-55.85862,-27.34905],[-55.85859,-27.34913],[-55.85857,-27.34921],[-55.85859,-27.34981],[-55.85859,-27.34996],[-55.85859,-27.35008],[-55.85861,-27.35141],[-55.85861,-27.35229],[-55.85861,-27.35282],[-55.85861,-27.35304],[-55.85841,-27.35314],[-55.85831,-27.35319],[-55.85824,-27.35326],[-55.8581,-27.35341],[-55.85806,-27.35345],[-55.858,-27.35351],[-55.85795,-27.35357],[-55.85787,-27.35365],[-55.8578,-27.35372],[-55.85763,-27.35387],[-55.8574,-27.35403],[-55.85706,-27.35428],[-55.85676,-27.35449],[-55.85629,-27.35481],[-55.85624,-27.35485],[-55.85583,-27.35513],[-55.85546,-27.35539],[-55.85527,-27.35551],[-55.8549,-27.35572],[-55.85483,-27.35574],[-55.85457,-27.35582],[-55.85444,-27.35586],[-55.85421,-27.35591],[-55.8537,-27.35601],[-55.85344,-27.35606],[-55.85337,-27.35607],[-55.85311,-27.35611],[-55.85295,-27.35616],[-55.85257,-27.35628],[-55.85246,-27.35635],[-55.85229,-27.35645],[-55.85214,-27.35655],[-55.8515,-27.35708],[-55.85088,-27.35762],[-55.8506,-27.35787],[-55.85054,-27.35791],[-55.85047,-27.35795],[-55.85039,-27.35798],[-55.85029,-27.35802],[-55.85026,-27.35802],[-55.85022,-27.35802],[-55.85019,-27.35802],[-55.85016,-27.35801],[-55.85008,-27.35797],[-55.85001,-27.35794],[-55.84996,-27.3579],[-55.84991,-27.35786],[-55.84916,-27.35712],[-55.84858,-27.35655],[-55.84799,-27.35597],[-55.8479,-27.35589],[-55.84768,-27.35568],[-55.84763,-27.35563],[-55.8476,-27.35559],[-55.84757,-27.35552],[-55.84755,-27.35548],[-55.84754,-27.35542],[-55.84755,-27.35535],[-55.84757,-27.35527],[-55.8476,-27.35523],[-55.84763,-27.35518],[-55.84807,-27.35483],[-55.84819,-27.35473],[-55.84871,-27.35429],[-55.84889,-27.35411],[-55.84896,-27.35402],[-55.84903,-27.35387],[-55.84906,-27.35375],[-55.84908,-27.35355],[-55.84909,-27.35323],[-55.84908,-27.35308],[-55.84907,-27.35295],[-55.84905,-27.35244],[-55.84905,-27.3523],[-55.84906,-27.3522],[-55.84906,-27.35169],[-55.84905,-27.35154],[-55.84905,-27.35144],[-55.84904,-27.35092],[-55.84904,-27.35078],[-55.84903,-27.35065],[-55.84902,-27.35013],[-55.84902,-27.35001],[-55.84901,-27.34987],[-55.84899,-27.34935],[-55.84899,-27.3492],[-55.84899,-27.34908],[-55.84897,-27.34856],[-55.84896,-27.34843],[-55.85051,-27.34839],[-55.85221,-27.34835],[-55.85344,-27.34832],[-55.85353,-27.34832],[-55.85765,-27.34811],[-55.85771,-27.34809],[-55.85777,-27.34808],[-55.8579,-27.34812],[-55.85842,-27.34818]]]}'),4326)),3))),
('0701009','Fátima','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.81945,-27.37251],[-55.82042,-27.37241],[-55.8217,-27.37232],[-55.82299,-27.37226],[-55.82444,-27.37221],[-55.8253,-27.37229],[-55.82656,-27.37242],[-55.82824,-27.37261],[-55.82949,-27.37269],[-55.83024,-27.37266],[-55.83031,-27.37266],[-55.83123,-27.37269],[-55.83212,-27.37282],[-55.83287,-27.37292],[-55.8343,-27.37312],[-55.83432,-27.37304],[-55.83433,-27.37199],[-55.83435,-27.37192],[-55.83466,-27.37191],[-55.83529,-27.37191],[-55.83548,-27.37192],[-55.83618,-27.37202],[-55.83645,-27.37207],[-55.83657,-27.37207],[-55.83669,-27.37205],[-55.83682,-27.37201],[-55.83695,-27.37196],[-55.83707,-27.37189],[-55.83739,-27.37167],[-55.8379,-27.3711],[-55.83862,-27.37029],[-55.8387,-27.37023],[-55.83878,-27.37018],[-55.83925,-27.36995],[-55.83937,-27.36991],[-55.83947,-27.36987],[-55.83954,-27.36986],[-55.83958,-27.36985],[-55.8401,-27.36981],[-55.84049,-27.36978],[-55.84062,-27.36975],[-55.8407,-27.36974],[-55.84078,-27.3697],[-55.8409,-27.36962],[-55.84154,-27.36917],[-55.84217,-27.36874],[-55.84282,-27.36834],[-55.84306,-27.36816],[-55.84314,-27.36809],[-55.84318,-27.36804],[-55.84331,-27.36789],[-55.84336,-27.36782],[-55.84346,-27.36761],[-55.84348,-27.36756],[-55.84357,-27.36736],[-55.8438,-27.36675],[-55.84417,-27.36602],[-55.84448,-27.36553],[-55.84477,-27.36507],[-55.84496,-27.36476],[-55.84505,-27.36467],[-55.84521,-27.36452],[-55.84613,-27.36373],[-55.84642,-27.36342],[-55.84601,-27.36281],[-55.84567,-27.36228],[-55.84561,-27.3622],[-55.84716,-27.36057],[-55.84727,-27.36045],[-55.84737,-27.36036],[-55.84747,-27.36026],[-55.84757,-27.36018],[-55.8478,-27.36],[-55.84719,-27.35947],[-55.84507,-27.35728],[-55.84467,-27.35687],[-55.84271,-27.35802],[-55.84022,-27.35893],[-55.83976,-27.35908],[-55.83909,-27.35931],[-55.83834,-27.35956],[-55.83756,-27.35982],[-55.83669,-27.36011],[-55.82424,-27.36439],[-55.82402,-27.36439],[-55.82315,-27.36441],[-55.82149,-27.36455],[-55.82124,-27.36463],[-55.82092,-27.36484],[-55.82049,-27.36523],[-55.81912,-27.36586],[-55.81871,-27.36616],[-55.81866,-27.3662],[-55.8184,-27.36658],[-55.81811,-27.36715],[-55.81798,-27.36727],[-55.81791,-27.36734],[-55.81717,-27.36772],[-55.81673,-27.36785],[-55.81652,-27.36794],[-55.81614,-27.36808],[-55.81596,-27.36812],[-55.81581,-27.36803],[-55.81561,-27.36788],[-55.81556,-27.36786],[-55.81548,-27.368],[-55.81542,-27.3682],[-55.81546,-27.36842],[-55.8155,-27.36863],[-55.81559,-27.36889],[-55.81559,-27.36909],[-55.8156,-27.36932],[-55.8156,-27.36958],[-55.81551,-27.36974],[-55.81527,-27.36991],[-55.81496,-27.36996],[-55.81459,-27.37006],[-55.81427,-27.37018],[-55.81395,-27.37035],[-55.81365,-27.37045],[-55.81336,-27.37054],[-55.81283,-27.37081],[-55.81246,-27.37103],[-55.81222,-27.37128],[-55.81204,-27.37161],[-55.8119,-27.37188],[-55.81157,-27.37254],[-55.81306,-27.37457],[-55.81374,-27.37422],[-55.81382,-27.37416],[-55.81405,-27.37409],[-55.81561,-27.37356],[-55.81573,-27.37352],[-55.81674,-27.37303],[-55.8168,-27.373],[-55.81752,-27.37285],[-55.81834,-27.37269],[-55.81932,-27.37254],[-55.81945,-27.37251]]]}'),4326)),3))),
('0701010','Inmaculada Concepción','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.85847,-27.33626],[-55.85832,-27.33761],[-55.85818,-27.33896],[-55.85945,-27.33906],[-55.86096,-27.33919],[-55.86241,-27.33931],[-55.86394,-27.33944],[-55.8641,-27.33811],[-55.86424,-27.33676],[-55.86437,-27.33542],[-55.86289,-27.33529],[-55.8614,-27.33516],[-55.8599,-27.33504],[-55.85859,-27.33493],[-55.85847,-27.33626]]]}'),4326)),3))),
('0701011','Itá Paso','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.93306,-27.27215],[-55.93263,-27.27265],[-55.93214,-27.27318],[-55.93164,-27.27367],[-55.9311,-27.2742],[-55.93054,-27.27466],[-55.92999,-27.27519],[-55.92946,-27.27569],[-55.92894,-27.27618],[-55.92845,-27.27671],[-55.92792,-27.27723],[-55.92787,-27.27727],[-55.92743,-27.27778],[-55.92706,-27.27827],[-55.92699,-27.27837],[-55.92613,-27.2777],[-55.92563,-27.27727],[-55.92511,-27.27685],[-55.92121,-27.27372],[-55.92247,-27.2726],[-55.92313,-27.27195],[-55.92422,-27.27034],[-55.92435,-27.26998],[-55.92437,-27.26954],[-55.92422,-27.26877],[-55.92632,-27.26674],[-55.92758,-27.26775],[-55.92928,-27.26911],[-55.93112,-27.26721],[-55.93292,-27.26863],[-55.93456,-27.27069],[-55.93306,-27.27215]]]}'),4326)),3))),
('0701012','John Kennedy','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.88665,-27.31531],[-55.88615,-27.31444],[-55.88562,-27.31355],[-55.8852,-27.31289],[-55.88433,-27.31143],[-55.88328,-27.31186],[-55.8823,-27.3122],[-55.88126,-27.31255],[-55.88031,-27.31287],[-55.87919,-27.31325],[-55.87902,-27.31331],[-55.87863,-27.31343],[-55.87804,-27.31364],[-55.87795,-27.31365],[-55.87783,-27.31369],[-55.87769,-27.31371],[-55.87754,-27.31373],[-55.87737,-27.31382],[-55.87726,-27.31389],[-55.87695,-27.31409],[-55.8766,-27.31434],[-55.87635,-27.31454],[-55.87615,-27.31474],[-55.87605,-27.31486],[-55.87589,-27.31509],[-55.8758,-27.31522],[-55.87562,-27.31551],[-55.87573,-27.31554],[-55.87613,-27.31569],[-55.87625,-27.31573],[-55.87664,-27.31591],[-55.87674,-27.31597],[-55.87685,-27.31605],[-55.87696,-27.31615],[-55.87705,-27.31625],[-55.87717,-27.31645],[-55.87721,-27.31654],[-55.87726,-27.31668],[-55.87729,-27.31683],[-55.87739,-27.3173],[-55.87759,-27.31723],[-55.87852,-27.31682],[-55.87883,-27.31731],[-55.87892,-27.31739],[-55.88021,-27.31771],[-55.88038,-27.31772],[-55.88055,-27.31769],[-55.88095,-27.31757],[-55.88137,-27.31749],[-55.88252,-27.31729],[-55.88354,-27.3171],[-55.88425,-27.31673],[-55.88501,-27.31633],[-55.88581,-27.3159],[-55.88588,-27.31585],[-55.88665,-27.31531]]]}'),4326)),3))),
('0701013','Juan León Mallorquín','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.85847,-27.33626],[-55.85833,-27.33624],[-55.85729,-27.33635],[-55.85687,-27.33639],[-55.85635,-27.33646],[-55.85604,-27.33649],[-55.856,-27.3365],[-55.85581,-27.33652],[-55.85563,-27.33653],[-55.85537,-27.33654],[-55.85524,-27.33654],[-55.85514,-27.33655],[-55.85487,-27.33655],[-55.85555,-27.33872],[-55.85496,-27.33999],[-55.8546,-27.34064],[-55.85441,-27.34103],[-55.85439,-27.34109],[-55.85436,-27.34115],[-55.85435,-27.34119],[-55.85434,-27.34123],[-55.85433,-27.34128],[-55.85432,-27.34142],[-55.85432,-27.34149],[-55.85431,-27.34156],[-55.8543,-27.34166],[-55.85428,-27.34176],[-55.85425,-27.34185],[-55.85422,-27.34194],[-55.85416,-27.3421],[-55.85413,-27.34218],[-55.85409,-27.34225],[-55.85369,-27.34286],[-55.85364,-27.34294],[-55.8536,-27.34302],[-55.85356,-27.34312],[-55.85348,-27.34341],[-55.85348,-27.34345],[-55.85348,-27.34347],[-55.85349,-27.3435],[-55.8535,-27.34354],[-55.85355,-27.34357],[-55.85358,-27.34362],[-55.85368,-27.34365],[-55.85378,-27.34367],[-55.85404,-27.34372],[-55.85415,-27.34374],[-55.85424,-27.34375],[-55.85433,-27.34376],[-55.85457,-27.34376],[-55.85479,-27.34375],[-55.85504,-27.34373],[-55.85534,-27.34369],[-55.85666,-27.34344],[-55.85769,-27.34327],[-55.85778,-27.34325],[-55.85788,-27.34167],[-55.85795,-27.34104],[-55.858,-27.34035],[-55.85818,-27.33896],[-55.85832,-27.33761],[-55.85847,-27.33626]]]}'),4326)),3))),
('0701014','La Paz','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.8549,-27.32071],[-55.85497,-27.32061],[-55.85511,-27.32044],[-55.85523,-27.32033],[-55.8553,-27.32026],[-55.85536,-27.32023],[-55.85541,-27.32021],[-55.85546,-27.3202],[-55.85552,-27.32029],[-55.85556,-27.32039],[-55.85562,-27.32049],[-55.85569,-27.32065],[-55.85577,-27.32083],[-55.85639,-27.32206],[-55.85705,-27.32327],[-55.85711,-27.32335],[-55.85717,-27.32344],[-55.85732,-27.32362],[-55.85741,-27.32372],[-55.85753,-27.32384],[-55.85787,-27.32418],[-55.85812,-27.32442],[-55.8582,-27.3245],[-55.85837,-27.32468],[-55.8592,-27.3255],[-55.85935,-27.32561],[-55.85937,-27.32562],[-55.85941,-27.32563],[-55.85951,-27.32565],[-55.85958,-27.32582],[-55.85957,-27.32588],[-55.85956,-27.32589],[-55.85954,-27.32608],[-55.85946,-27.32688],[-55.85945,-27.32695],[-55.85944,-27.32707],[-55.85942,-27.32723],[-55.8593,-27.32844],[-55.85914,-27.32972],[-55.85903,-27.33082],[-55.85891,-27.33082],[-55.8577,-27.33071],[-55.85657,-27.3307],[-55.85528,-27.33072],[-55.85518,-27.33039],[-55.85512,-27.33023],[-55.85506,-27.33006],[-55.85501,-27.32996],[-55.85492,-27.3298],[-55.85478,-27.32962],[-55.8542,-27.32894],[-55.85364,-27.32827],[-55.85354,-27.32812],[-55.85347,-27.32799],[-55.85339,-27.32786],[-55.85331,-27.3277],[-55.85324,-27.3276],[-55.8531,-27.32741],[-55.853,-27.32722],[-55.85285,-27.32695],[-55.85264,-27.32648],[-55.8526,-27.32636],[-55.85257,-27.32617],[-55.85258,-27.32602],[-55.8526,-27.32586],[-55.85265,-27.32567],[-55.85271,-27.32545],[-55.85273,-27.32531],[-55.85274,-27.32513],[-55.85265,-27.32446],[-55.85256,-27.32393],[-55.85252,-27.32371],[-55.85251,-27.32359],[-55.85252,-27.3235],[-55.85252,-27.32341],[-55.85254,-27.3233],[-55.85256,-27.32321],[-55.85263,-27.32307],[-55.85267,-27.32298],[-55.85273,-27.32289],[-55.85279,-27.32281],[-55.85286,-27.32273],[-55.85298,-27.32262],[-55.85306,-27.32256],[-55.85315,-27.32249],[-55.85374,-27.32219],[-55.85391,-27.32207],[-55.85406,-27.32195],[-55.8542,-27.32177],[-55.85454,-27.32124],[-55.85466,-27.32106],[-55.8549,-27.32071]]]}'),4326)),3))),
('0701015','La Victoria','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.86404,-27.34157],[-55.86272,-27.34215],[-55.86141,-27.34274],[-55.86053,-27.3431],[-55.86021,-27.34325],[-55.85942,-27.3436],[-55.85903,-27.34288],[-55.85832,-27.34169],[-55.85813,-27.34136],[-55.85795,-27.34104],[-55.858,-27.34035],[-55.85818,-27.33896],[-55.85945,-27.33906],[-55.86096,-27.33919],[-55.86241,-27.33931],[-55.86394,-27.33944],[-55.86388,-27.33994],[-55.86386,-27.34014],[-55.86378,-27.34078],[-55.86378,-27.34085],[-55.86377,-27.34101],[-55.8638,-27.34116],[-55.86404,-27.34157]]]}'),4326)),3))),
('0701016','Los Arrabales','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.91875,-27.28646],[-55.91964,-27.28559],[-55.92016,-27.28509],[-55.92083,-27.28444],[-55.92105,-27.28423],[-55.9233,-27.28205],[-55.9254,-27.28378],[-55.92705,-27.28509],[-55.92391,-27.28827],[-55.92254,-27.28958],[-55.91875,-27.28646]]]}'),4326)),3))),
('0701017','María Auxiliadora','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.88788,-27.31745],[-55.88881,-27.31693],[-55.88913,-27.31681],[-55.88987,-27.31651],[-55.89102,-27.31619],[-55.89111,-27.31617],[-55.89229,-27.31585],[-55.89271,-27.3157],[-55.89325,-27.31548],[-55.89351,-27.31542],[-55.89428,-27.31513],[-55.89438,-27.31509],[-55.89436,-27.31501],[-55.89424,-27.31428],[-55.89421,-27.3141],[-55.89409,-27.31343],[-55.89396,-27.31269],[-55.89369,-27.31114],[-55.89357,-27.31044],[-55.89346,-27.30971],[-55.89332,-27.30885],[-55.89308,-27.30735],[-55.89308,-27.30724],[-55.8931,-27.30713],[-55.89331,-27.30594],[-55.89333,-27.30582],[-55.89331,-27.30569],[-55.89319,-27.30575],[-55.89274,-27.30595],[-55.89233,-27.30622],[-55.89233,-27.30632],[-55.89231,-27.30635],[-55.88776,-27.30931],[-55.88752,-27.30944],[-55.88675,-27.30994],[-55.88638,-27.31019],[-55.88528,-27.31092],[-55.88433,-27.31143],[-55.8852,-27.31289],[-55.88562,-27.31355],[-55.88615,-27.31444],[-55.88665,-27.31531],[-55.88745,-27.3167],[-55.88788,-27.31745]]]}'),4326)),3))),
('0701018','Mboi Ka''e','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.89229,-27.31585],[-55.89271,-27.3157],[-55.89261,-27.31577],[-55.89253,-27.31584],[-55.89248,-27.31591],[-55.89244,-27.31598],[-55.89239,-27.31612],[-55.89237,-27.31628],[-55.89236,-27.31649],[-55.89235,-27.31662],[-55.89233,-27.31677],[-55.89229,-27.31693],[-55.89223,-27.3171],[-55.89217,-27.31721],[-55.89209,-27.31734],[-55.892,-27.31746],[-55.89189,-27.31758],[-55.89178,-27.31769],[-55.89169,-27.31777],[-55.89157,-27.31786],[-55.89143,-27.31795],[-55.89128,-27.31803],[-55.89112,-27.31809],[-55.89081,-27.31818],[-55.89013,-27.31838],[-55.8898,-27.31848],[-55.88969,-27.31848],[-55.88958,-27.31848],[-55.88945,-27.31847],[-55.88933,-27.31843],[-55.88903,-27.31831],[-55.88872,-27.31819],[-55.8886,-27.31815],[-55.88847,-27.31814],[-55.88835,-27.31815],[-55.88824,-27.31817],[-55.88813,-27.31821],[-55.888,-27.31827],[-55.88761,-27.31853],[-55.88714,-27.31884],[-55.88699,-27.31893],[-55.88692,-27.31899],[-55.88691,-27.31901],[-55.88688,-27.31911],[-55.88685,-27.31922],[-55.88678,-27.3197],[-55.88671,-27.32019],[-55.88668,-27.32029],[-55.88665,-27.32039],[-55.88659,-27.32048],[-55.88649,-27.32064],[-55.88638,-27.32076],[-55.88623,-27.32094],[-55.88536,-27.3219],[-55.88526,-27.32201],[-55.88515,-27.32212],[-55.88503,-27.32224],[-55.88495,-27.32231],[-55.88489,-27.32237],[-55.88477,-27.32243],[-55.88464,-27.3225],[-55.8846,-27.32251],[-55.88449,-27.32256],[-55.88424,-27.32262],[-55.88408,-27.32268],[-55.88394,-27.32274],[-55.88387,-27.32276],[-55.8838,-27.32279],[-55.88344,-27.32279],[-55.88335,-27.32275],[-55.88323,-27.32272],[-55.88309,-27.32271],[-55.883,-27.3227],[-55.88279,-27.32268],[-55.88264,-27.32265],[-55.88248,-27.32263],[-55.88234,-27.32259],[-55.8822,-27.32253],[-55.88214,-27.32251],[-55.88201,-27.32245],[-55.88187,-27.32237],[-55.88168,-27.32224],[-55.88152,-27.32211],[-55.8814,-27.32199],[-55.8813,-27.32187],[-55.88121,-27.32174],[-55.88114,-27.32159],[-55.88107,-27.32144],[-55.88104,-27.32133],[-55.88102,-27.32122],[-55.88099,-27.32111],[-55.88095,-27.3209],[-55.88086,-27.32042],[-55.88078,-27.31989],[-55.88076,-27.31981],[-55.88069,-27.31944],[-55.88065,-27.3193],[-55.88061,-27.31921],[-55.88059,-27.31919],[-55.88055,-27.31914],[-55.88046,-27.31906],[-55.88038,-27.319],[-55.88026,-27.31895],[-55.88013,-27.31891],[-55.87998,-27.3189],[-55.87991,-27.3189],[-55.87985,-27.31891],[-55.87918,-27.31898],[-55.87906,-27.31898],[-55.87893,-27.31897],[-55.87881,-27.31895],[-55.8787,-27.31891],[-55.87866,-27.3189],[-55.87853,-27.31886],[-55.8784,-27.31881],[-55.87827,-27.31875],[-55.87817,-27.31869],[-55.87803,-27.31859],[-55.87793,-27.31851],[-55.87784,-27.31842],[-55.87774,-27.31831],[-55.87764,-27.31817],[-55.87758,-27.31806],[-55.87753,-27.31795],[-55.87749,-27.31785],[-55.87746,-27.31773],[-55.87743,-27.31754],[-55.8774,-27.31736],[-55.87739,-27.3173],[-55.87759,-27.31723],[-55.87852,-27.31682],[-55.87883,-27.31731],[-55.87892,-27.31739],[-55.88021,-27.31771],[-55.88038,-27.31772],[-55.88055,-27.31769],[-55.88095,-27.31757],[-55.88137,-27.31749],[-55.88252,-27.31729],[-55.88354,-27.3171],[-55.88425,-27.31673],[-55.88501,-27.31633],[-55.88581,-27.3159],[-55.88588,-27.31585],[-55.88665,-27.31531],[-55.88745,-27.3167],[-55.88788,-27.31745],[-55.88881,-27.31693],[-55.88913,-27.31681],[-55.88987,-27.31651],[-55.89102,-27.31619],[-55.89111,-27.31617],[-55.89229,-27.31585]]]}'),4326)),3))),
('0701019','Obrero','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.86471,-27.34276],[-55.86513,-27.3435],[-55.86535,-27.34389],[-55.86567,-27.3445],[-55.86586,-27.34483],[-55.86584,-27.34484],[-55.8645,-27.34542],[-55.86317,-27.34601],[-55.86195,-27.34653],[-55.86122,-27.34685],[-55.86107,-27.34691],[-55.86103,-27.34693],[-55.86086,-27.347],[-55.85979,-27.34746],[-55.85958,-27.34754],[-55.85948,-27.3476],[-55.85923,-27.34779],[-55.8591,-27.34786],[-55.85895,-27.34793],[-55.85887,-27.34797],[-55.8587,-27.34805],[-55.85868,-27.34787],[-55.85867,-27.34781],[-55.85865,-27.34774],[-55.85861,-27.34763],[-55.85855,-27.34753],[-55.85848,-27.34742],[-55.85844,-27.3473],[-55.85827,-27.34643],[-55.85826,-27.34635],[-55.85811,-27.34563],[-55.85809,-27.34548],[-55.85785,-27.34428],[-55.8578,-27.34377],[-55.85778,-27.34325],[-55.85788,-27.34167],[-55.85795,-27.34104],[-55.85813,-27.34136],[-55.85832,-27.34169],[-55.85903,-27.34288],[-55.85942,-27.3436],[-55.86021,-27.34325],[-55.86053,-27.3431],[-55.86141,-27.34274],[-55.86272,-27.34215],[-55.86404,-27.34157],[-55.86471,-27.34276]]]}'),4326)),3))),
('0701020','Pacú Cuá','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.8587,-27.35736],[-55.85885,-27.35733],[-55.85997,-27.35713],[-55.86199,-27.35669],[-55.8621,-27.35665],[-55.86216,-27.3566],[-55.86289,-27.35599],[-55.86295,-27.35594],[-55.86362,-27.35539],[-55.86402,-27.35491],[-55.8642,-27.3547],[-55.86438,-27.35459],[-55.86445,-27.35455],[-55.86519,-27.35423],[-55.86528,-27.35437],[-55.86539,-27.35431],[-55.86616,-27.35397],[-55.86732,-27.35346],[-55.86733,-27.35352],[-55.86732,-27.35359],[-55.86731,-27.35361],[-55.8673,-27.35367],[-55.86722,-27.35386],[-55.86717,-27.35393],[-55.86709,-27.35404],[-55.86698,-27.35422],[-55.86685,-27.35442],[-55.86666,-27.35477],[-55.86661,-27.35486],[-55.86657,-27.35499],[-55.86653,-27.35509],[-55.8665,-27.35515],[-55.86647,-27.3552],[-55.86643,-27.35523],[-55.86638,-27.35527],[-55.86632,-27.35531],[-55.86626,-27.35535],[-55.86623,-27.35534],[-55.86619,-27.35534],[-55.86615,-27.35534],[-55.86611,-27.35535],[-55.86607,-27.35538],[-55.86603,-27.35541],[-55.86601,-27.35544],[-55.866,-27.35548],[-55.86599,-27.35552],[-55.86599,-27.35557],[-55.86602,-27.35561],[-55.86605,-27.35565],[-55.86607,-27.35571],[-55.86608,-27.35577],[-55.86609,-27.35582],[-55.86608,-27.35605],[-55.86606,-27.35617],[-55.86601,-27.3563],[-55.86577,-27.35681],[-55.86571,-27.35689],[-55.86566,-27.35698],[-55.8656,-27.35704],[-55.86553,-27.3571],[-55.86519,-27.35733],[-55.86507,-27.3574],[-55.865,-27.35746],[-55.86493,-27.35754],[-55.86486,-27.35762],[-55.86481,-27.35771],[-55.86477,-27.35781],[-55.86476,-27.35791],[-55.86476,-27.35801],[-55.86476,-27.35812],[-55.86478,-27.35825],[-55.86488,-27.35875],[-55.86491,-27.35892],[-55.86492,-27.35899],[-55.86493,-27.35907],[-55.86492,-27.35916],[-55.8649,-27.35925],[-55.86486,-27.35932],[-55.86481,-27.35941],[-55.86473,-27.3595],[-55.86466,-27.35957],[-55.86457,-27.35964],[-55.86445,-27.35972],[-55.86434,-27.35976],[-55.86423,-27.35979],[-55.86391,-27.35985],[-55.86378,-27.35991],[-55.86371,-27.35995],[-55.86365,-27.36],[-55.86361,-27.36004],[-55.86357,-27.36008],[-55.86353,-27.36017],[-55.86349,-27.36022],[-55.86343,-27.36031],[-55.86327,-27.3606],[-55.86326,-27.36061],[-55.86253,-27.36215],[-55.86248,-27.36224],[-55.86243,-27.36232],[-55.86236,-27.36239],[-55.8623,-27.36243],[-55.86221,-27.36249],[-55.86214,-27.36253],[-55.86206,-27.36257],[-55.862,-27.36259],[-55.86199,-27.3627],[-55.86194,-27.36275],[-55.86193,-27.3628],[-55.8619,-27.36291],[-55.86189,-27.36296],[-55.86187,-27.36304],[-55.86185,-27.36309],[-55.86186,-27.36323],[-55.86187,-27.36349],[-55.86186,-27.36354],[-55.86185,-27.36358],[-55.86183,-27.36362],[-55.86178,-27.36366],[-55.86171,-27.36374],[-55.86164,-27.36379],[-55.86161,-27.36383],[-55.86159,-27.36389],[-55.86159,-27.36394],[-55.86159,-27.36403],[-55.8616,-27.36414],[-55.8616,-27.36425],[-55.86159,-27.36445],[-55.86158,-27.36451],[-55.86156,-27.36457],[-55.86145,-27.36484],[-55.86141,-27.3649],[-55.86136,-27.36496],[-55.86125,-27.36507],[-55.86122,-27.3651],[-55.86119,-27.36512],[-55.86111,-27.36517],[-55.86056,-27.36548],[-55.86044,-27.36555],[-55.86035,-27.36563],[-55.86032,-27.36568],[-55.86032,-27.36573],[-55.86034,-27.3658],[-55.86038,-27.36588],[-55.86035,-27.3659],[-55.86034,-27.36592],[-55.86027,-27.36596],[-55.86004,-27.36614],[-55.85981,-27.36628],[-55.8595,-27.36649],[-55.85933,-27.36674],[-55.85913,-27.3669],[-55.85903,-27.36695],[-55.85895,-27.36698],[-55.85885,-27.367],[-55.85871,-27.36703],[-55.85858,-27.36706],[-55.85848,-27.36711],[-55.85842,-27.36716],[-55.85839,-27.3672],[-55.85835,-27.36728],[-55.85832,-27.36734],[-55.85829,-27.36737],[-55.85824,-27.36739],[-55.85819,-27.36739],[-55.85808,-27.36739],[-55.85799,-27.36737],[-55.85793,-27.36737],[-55.85786,-27.36737],[-55.85773,-27.3674],[-55.85765,-27.36744],[-55.85746,-27.36751],[-55.85741,-27.36753],[-55.85694,-27.36734],[-55.8557,-27.36678],[-55.85552,-27.36669],[-55.85539,-27.36663],[-55.85529,-27.36658],[-55.85521,-27.36654],[-55.85499,-27.36639],[-55.85484,-27.36626],[-55.85474,-27.36616],[-55.85467,-27.36607],[-55.85494,-27.3661],[-55.85518,-27.36609],[-55.85542,-27.36608],[-55.85545,-27.36608],[-55.85569,-27.36605],[-55.856,-27.36599],[-55.85631,-27.36591],[-55.85657,-27.36583],[-55.8568,-27.36575],[-55.85704,-27.36564],[-55.85724,-27.36551],[-55.85746,-27.36534],[-55.8577,-27.36513],[-55.85789,-27.36493],[-55.85802,-27.36478],[-55.85814,-27.36462],[-55.85828,-27.3644],[-55.85837,-27.36417],[-55.85847,-27.36397],[-55.85853,-27.36382],[-55.85859,-27.36362],[-55.85864,-27.3634],[-55.85868,-27.36317],[-55.8587,-27.36298],[-55.85872,-27.36273],[-55.85859,-27.36118],[-55.85869,-27.36085],[-55.85864,-27.35974],[-55.85859,-27.35877],[-55.85855,-27.35772],[-55.85853,-27.35748],[-55.85853,-27.35739],[-55.8587,-27.35736]]]}'),4326)),3))),
('0701021','Padre Bolik','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.86592,-27.32092],[-55.86587,-27.32118],[-55.86579,-27.32191],[-55.86575,-27.32234],[-55.86569,-27.32297],[-55.86557,-27.32402],[-55.86547,-27.32507],[-55.86536,-27.32616],[-55.86551,-27.32617],[-55.86712,-27.32632],[-55.86717,-27.32632],[-55.86734,-27.32633],[-55.86763,-27.32636],[-55.86799,-27.32639],[-55.86854,-27.32643],[-55.86865,-27.32644],[-55.8688,-27.32645],[-55.8695,-27.32651],[-55.87003,-27.32656],[-55.87015,-27.32657],[-55.87028,-27.32658],[-55.87153,-27.32669],[-55.87164,-27.3267],[-55.87176,-27.3267],[-55.87192,-27.32672],[-55.87304,-27.32681],[-55.87312,-27.32682],[-55.87315,-27.32682],[-55.87317,-27.32672],[-55.8733,-27.3255],[-55.87355,-27.3231],[-55.87357,-27.32296],[-55.87363,-27.32263],[-55.87365,-27.32236],[-55.87366,-27.32225],[-55.87366,-27.32198],[-55.87366,-27.32194],[-55.87366,-27.32192],[-55.87366,-27.32185],[-55.87364,-27.32181],[-55.87362,-27.32178],[-55.87361,-27.32174],[-55.87361,-27.3217],[-55.87352,-27.32159],[-55.87343,-27.32151],[-55.87332,-27.32144],[-55.87294,-27.32123],[-55.87283,-27.32119],[-55.8727,-27.32115],[-55.87236,-27.32111],[-55.87217,-27.32108],[-55.87187,-27.32107],[-55.87172,-27.32106],[-55.87137,-27.32103],[-55.87067,-27.32099],[-55.87046,-27.32099],[-55.86941,-27.32093],[-55.86922,-27.32092],[-55.86902,-27.32091],[-55.86854,-27.32088],[-55.86793,-27.32084],[-55.86774,-27.32082],[-55.86757,-27.32081],[-55.86702,-27.32078],[-55.86668,-27.32076],[-55.86659,-27.32075],[-55.86643,-27.32072],[-55.86632,-27.3207],[-55.86623,-27.32066],[-55.86613,-27.32062],[-55.86602,-27.32059],[-55.86601,-27.3206],[-55.86597,-27.32074],[-55.86592,-27.32092]]]}'),4326)),3))),
('0701022','Poti''y','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.85433,-27.34376],[-55.85424,-27.34377],[-55.85415,-27.34377],[-55.85403,-27.34377],[-55.8538,-27.34376],[-55.85373,-27.34375],[-55.85364,-27.34376],[-55.85355,-27.34376],[-55.8535,-27.34379],[-55.85346,-27.34386],[-55.85344,-27.34391],[-55.85343,-27.34398],[-55.85331,-27.34448],[-55.85326,-27.34464],[-55.85321,-27.34477],[-55.85315,-27.34492],[-55.85307,-27.34509],[-55.85292,-27.34534],[-55.85233,-27.34611],[-55.85225,-27.3462],[-55.85203,-27.34639],[-55.85194,-27.34645],[-55.85166,-27.3466],[-55.85152,-27.34665],[-55.85134,-27.3467],[-55.85119,-27.34673],[-55.85005,-27.34692],[-55.84989,-27.34696],[-55.84977,-27.347],[-55.84965,-27.34705],[-55.84945,-27.34717],[-55.84937,-27.34722],[-55.84917,-27.34741],[-55.84911,-27.34751],[-55.84901,-27.34775],[-55.84899,-27.34785],[-55.84896,-27.34815],[-55.84896,-27.34836],[-55.84896,-27.34843],[-55.85051,-27.34839],[-55.85221,-27.34835],[-55.85344,-27.34832],[-55.85353,-27.34832],[-55.85765,-27.34811],[-55.85771,-27.34809],[-55.85777,-27.34808],[-55.8579,-27.34812],[-55.85842,-27.34818],[-55.8587,-27.34805],[-55.85868,-27.34787],[-55.85867,-27.34781],[-55.85865,-27.34774],[-55.85861,-27.34763],[-55.85855,-27.34753],[-55.85848,-27.34742],[-55.85844,-27.3473],[-55.85827,-27.34643],[-55.85826,-27.34635],[-55.85811,-27.34563],[-55.85809,-27.34548],[-55.85785,-27.34428],[-55.8578,-27.34377],[-55.85778,-27.34325],[-55.85769,-27.34327],[-55.85666,-27.34344],[-55.85534,-27.34369],[-55.85504,-27.34373],[-55.85479,-27.34375],[-55.85457,-27.34376],[-55.85433,-27.34376]]]}'),4326)),3))),
('0701023','Sagrada Familia','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.84799,-27.36015],[-55.84796,-27.36017],[-55.8478,-27.36],[-55.84757,-27.36018],[-55.84747,-27.36026],[-55.84737,-27.36036],[-55.84727,-27.36045],[-55.84716,-27.36057],[-55.84561,-27.3622],[-55.84567,-27.36228],[-55.84601,-27.36281],[-55.84642,-27.36342],[-55.84613,-27.36373],[-55.84521,-27.36452],[-55.84505,-27.36467],[-55.84496,-27.36476],[-55.84477,-27.36507],[-55.84448,-27.36553],[-55.84417,-27.36602],[-55.8438,-27.36675],[-55.84357,-27.36736],[-55.84348,-27.36756],[-55.84346,-27.36761],[-55.84336,-27.36782],[-55.84331,-27.36789],[-55.84318,-27.36804],[-55.84314,-27.36809],[-55.84306,-27.36816],[-55.84282,-27.36834],[-55.84217,-27.36874],[-55.84154,-27.36917],[-55.8409,-27.36962],[-55.84078,-27.3697],[-55.8407,-27.36974],[-55.84062,-27.36975],[-55.84049,-27.36978],[-55.8401,-27.36981],[-55.83958,-27.36985],[-55.83954,-27.36986],[-55.83947,-27.36987],[-55.83937,-27.36991],[-55.83925,-27.36995],[-55.83878,-27.37018],[-55.8387,-27.37023],[-55.83862,-27.37029],[-55.8379,-27.3711],[-55.83739,-27.37167],[-55.83707,-27.37189],[-55.83695,-27.37196],[-55.83682,-27.37201],[-55.83669,-27.37205],[-55.83657,-27.37207],[-55.83645,-27.37207],[-55.83618,-27.37202],[-55.83548,-27.37192],[-55.83529,-27.37191],[-55.83466,-27.37191],[-55.83435,-27.37192],[-55.83433,-27.37199],[-55.83432,-27.37304],[-55.8343,-27.37312],[-55.83504,-27.3735],[-55.83571,-27.37386],[-55.83607,-27.37401],[-55.83655,-27.37409],[-55.83669,-27.37411],[-55.83765,-27.37418],[-55.84127,-27.37451],[-55.84243,-27.37459],[-55.84359,-27.37467],[-55.84431,-27.37476],[-55.84439,-27.37518],[-55.84436,-27.37523],[-55.84433,-27.37528],[-55.84431,-27.37533],[-55.84429,-27.3754],[-55.84429,-27.37547],[-55.8443,-27.37551],[-55.84431,-27.37556],[-55.84432,-27.37561],[-55.84434,-27.37566],[-55.84437,-27.37572],[-55.84444,-27.37577],[-55.84437,-27.37565],[-55.84435,-27.37556],[-55.84435,-27.37547],[-55.84438,-27.37539],[-55.84443,-27.37527],[-55.84453,-27.37515],[-55.84477,-27.37499],[-55.84495,-27.37486],[-55.84505,-27.37479],[-55.8452,-27.37466],[-55.84534,-27.37454],[-55.84542,-27.37442],[-55.84556,-27.37427],[-55.8458,-27.3741],[-55.84601,-27.37397],[-55.84624,-27.37383],[-55.84646,-27.37372],[-55.84681,-27.37358],[-55.84712,-27.37343],[-55.84736,-27.37328],[-55.84763,-27.37316],[-55.84777,-27.3731],[-55.8479,-27.37305],[-55.84795,-27.37304],[-55.84802,-27.37302],[-55.84807,-27.37297],[-55.8481,-27.37291],[-55.84812,-27.3727],[-55.84815,-27.37252],[-55.84817,-27.3724],[-55.84822,-27.3722],[-55.84835,-27.37184],[-55.84844,-27.37166],[-55.84861,-27.37142],[-55.84896,-27.37095],[-55.84901,-27.37085],[-55.84901,-27.37083],[-55.84904,-27.37072],[-55.84918,-27.37036],[-55.84931,-27.37033],[-55.84951,-27.37043],[-55.84969,-27.37041],[-55.84977,-27.37033],[-55.84974,-27.36997],[-55.84989,-27.36991],[-55.85003,-27.36991],[-55.85021,-27.36994],[-55.85036,-27.36997],[-55.85049,-27.36998],[-55.85063,-27.36997],[-55.85079,-27.36994],[-55.85172,-27.36978],[-55.85193,-27.36974],[-55.85208,-27.3697],[-55.85268,-27.36946],[-55.85281,-27.36942],[-55.853,-27.36939],[-55.85316,-27.36936],[-55.85328,-27.36932],[-55.85346,-27.36924],[-55.85375,-27.36909],[-55.85386,-27.36905],[-55.85396,-27.36902],[-55.85418,-27.369],[-55.85437,-27.369],[-55.85452,-27.36897],[-55.85465,-27.36892],[-55.85477,-27.36885],[-55.85486,-27.36878],[-55.85494,-27.3687],[-55.85514,-27.3685],[-55.85542,-27.36822],[-55.85552,-27.36814],[-55.85561,-27.36808],[-55.8557,-27.36805],[-55.85585,-27.36798],[-55.85606,-27.3679],[-55.85641,-27.36771],[-55.85652,-27.36766],[-55.85661,-27.36765],[-55.85686,-27.36768],[-55.85714,-27.36771],[-55.85723,-27.36769],[-55.85729,-27.36766],[-55.85741,-27.36753],[-55.85694,-27.36734],[-55.8557,-27.36678],[-55.85552,-27.36669],[-55.85539,-27.36663],[-55.85529,-27.36658],[-55.85521,-27.36654],[-55.85499,-27.36639],[-55.85484,-27.36626],[-55.85474,-27.36616],[-55.85467,-27.36607],[-55.85437,-27.36601],[-55.85413,-27.36595],[-55.85395,-27.36589],[-55.85375,-27.36581],[-55.85346,-27.36567],[-55.85326,-27.36555],[-55.85307,-27.36541],[-55.85282,-27.36519],[-55.85175,-27.36407],[-55.85138,-27.36368],[-55.84963,-27.36188],[-55.84878,-27.36101],[-55.84872,-27.36095],[-55.84799,-27.36015]]]}'),4326)),3))),
('0701024','San Blas','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.87174,-27.34011],[-55.87157,-27.34009],[-55.87035,-27.33999],[-55.87023,-27.33998],[-55.87011,-27.33997],[-55.86938,-27.33991],[-55.86927,-27.3399],[-55.86885,-27.33987],[-55.86873,-27.33986],[-55.86888,-27.33852],[-55.86903,-27.33718],[-55.86917,-27.33582],[-55.86932,-27.33449],[-55.86947,-27.33313],[-55.86958,-27.33209],[-55.87107,-27.33219],[-55.87261,-27.33233],[-55.87272,-27.33234],[-55.87422,-27.33247],[-55.87487,-27.33253],[-55.87485,-27.33263],[-55.8748,-27.33292],[-55.87476,-27.3331],[-55.8747,-27.33329],[-55.87447,-27.33382],[-55.87441,-27.33392],[-55.874,-27.33454],[-55.87373,-27.33482],[-55.8735,-27.33505],[-55.87302,-27.33544],[-55.87267,-27.33569],[-55.87251,-27.33581],[-55.87235,-27.33592],[-55.87233,-27.33591],[-55.8723,-27.33589],[-55.87223,-27.33588],[-55.87216,-27.33589],[-55.8721,-27.33592],[-55.87207,-27.33593],[-55.87205,-27.33595],[-55.87203,-27.33598],[-55.87201,-27.33601],[-55.87201,-27.33602],[-55.87199,-27.33606],[-55.87199,-27.3361],[-55.872,-27.33614],[-55.87202,-27.33618],[-55.87204,-27.33622],[-55.87208,-27.33625],[-55.87211,-27.33632],[-55.87212,-27.3364],[-55.87212,-27.33651],[-55.8721,-27.33673],[-55.87204,-27.33734],[-55.87203,-27.33744],[-55.87201,-27.33755],[-55.872,-27.33771],[-55.87191,-27.33862],[-55.87175,-27.34001],[-55.87174,-27.34011]]]}'),4326)),3))),
('0701025','San Isidro','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.84431,-27.37476],[-55.84439,-27.37518],[-55.84436,-27.37523],[-55.84433,-27.37528],[-55.84431,-27.37533],[-55.84429,-27.3754],[-55.84429,-27.37547],[-55.8443,-27.37551],[-55.84431,-27.37556],[-55.84432,-27.37561],[-55.84434,-27.37566],[-55.84437,-27.37572],[-55.84444,-27.37577],[-55.84452,-27.37583],[-55.8446,-27.37591],[-55.84464,-27.37595],[-55.84465,-27.376],[-55.84465,-27.37605],[-55.84462,-27.3761],[-55.84459,-27.37613],[-55.84454,-27.37615],[-55.84448,-27.37615],[-55.84438,-27.37612],[-55.84424,-27.37606],[-55.84403,-27.37599],[-55.84384,-27.37592],[-55.84366,-27.37586],[-55.84353,-27.37584],[-55.8434,-27.37583],[-55.8433,-27.37583],[-55.84324,-27.37584],[-55.84321,-27.37584],[-55.8431,-27.37587],[-55.84286,-27.37597],[-55.84275,-27.37604],[-55.84262,-27.37616],[-55.84201,-27.37701],[-55.84115,-27.37813],[-55.84104,-27.37829],[-55.841,-27.37843],[-55.84087,-27.37875],[-55.84056,-27.37958],[-55.84049,-27.3798],[-55.84039,-27.37998],[-55.83996,-27.38082],[-55.83984,-27.381],[-55.83976,-27.38106],[-55.83968,-27.38113],[-55.83955,-27.38121],[-55.83936,-27.38128],[-55.83906,-27.38125],[-55.83894,-27.38137],[-55.83866,-27.3815],[-55.83829,-27.38167],[-55.83814,-27.38196],[-55.83783,-27.3819],[-55.83763,-27.38171],[-55.83739,-27.38171],[-55.83738,-27.38194],[-55.8375,-27.38213],[-55.83736,-27.38237],[-55.83712,-27.38242],[-55.83739,-27.38329],[-55.83742,-27.38342],[-55.83739,-27.38358],[-55.83716,-27.38428],[-55.83691,-27.38485],[-55.8368,-27.3852],[-55.83665,-27.38544],[-55.83651,-27.38571],[-55.83629,-27.38605],[-55.83606,-27.38641],[-55.83556,-27.38693],[-55.83529,-27.3872],[-55.83447,-27.38793],[-55.83409,-27.38825],[-55.83369,-27.38867],[-55.83342,-27.38916],[-55.83332,-27.38939],[-55.83325,-27.38955],[-55.83311,-27.38973],[-55.8329,-27.38987],[-55.83264,-27.38998],[-55.83199,-27.39016],[-55.83155,-27.39026],[-55.83124,-27.39034],[-55.83094,-27.3905],[-55.83065,-27.39064],[-55.83018,-27.39094],[-55.82979,-27.39131],[-55.82952,-27.39161],[-55.82934,-27.39177],[-55.829,-27.39193],[-55.82868,-27.39204],[-55.82817,-27.39218],[-55.82785,-27.3923],[-55.82754,-27.39261],[-55.8274,-27.39286],[-55.82712,-27.39363],[-55.82701,-27.39407],[-55.82662,-27.39513],[-55.82654,-27.39539],[-55.82636,-27.39573],[-55.82623,-27.39585],[-55.82604,-27.39596],[-55.82584,-27.39602],[-55.82561,-27.39607],[-55.82549,-27.39612],[-55.82516,-27.39634],[-55.82499,-27.39651],[-55.82489,-27.39668],[-55.82484,-27.3969],[-55.82484,-27.39698],[-55.82485,-27.3971],[-55.82494,-27.39722],[-55.82519,-27.39735],[-55.82562,-27.39746],[-55.82599,-27.3975],[-55.8267,-27.39749],[-55.82732,-27.39745],[-55.82786,-27.3974],[-55.82839,-27.3974],[-55.82849,-27.39749],[-55.82855,-27.39767],[-55.8284,-27.39824],[-55.82826,-27.39865],[-55.82819,-27.39896],[-55.82798,-27.39936],[-55.82742,-27.4003],[-55.82738,-27.40032],[-55.82719,-27.4007],[-55.82715,-27.40085],[-55.82715,-27.40094],[-55.82716,-27.40111],[-55.82718,-27.40118],[-55.82717,-27.40132],[-55.82712,-27.40141],[-55.82703,-27.4015],[-55.82669,-27.40169],[-55.82647,-27.4018],[-55.82634,-27.40194],[-55.82631,-27.40203],[-55.82627,-27.40213],[-55.8262,-27.40225],[-55.82596,-27.40256],[-55.82584,-27.40274],[-55.82577,-27.40284],[-55.82569,-27.40303],[-55.82566,-27.40312],[-55.82565,-27.40326],[-55.82569,-27.40341],[-55.82574,-27.40352],[-55.82588,-27.40394],[-55.82592,-27.40424],[-55.82593,-27.40443],[-55.82598,-27.40477],[-55.82596,-27.40499],[-55.82591,-27.40516],[-55.82586,-27.40529],[-55.82576,-27.40545],[-55.82566,-27.40571],[-55.82558,-27.4059],[-55.82545,-27.40614],[-55.82534,-27.40634],[-55.8253,-27.40652],[-55.82529,-27.40672],[-55.82529,-27.40698],[-55.82524,-27.40717],[-55.82519,-27.40732],[-55.82511,-27.40746],[-55.82483,-27.40767],[-55.82468,-27.40782],[-55.82458,-27.40798],[-55.82452,-27.40813],[-55.8245,-27.40818],[-55.82449,-27.40821],[-55.82449,-27.40826],[-55.82447,-27.40832],[-55.82448,-27.4084],[-55.82449,-27.40854],[-55.82449,-27.40862],[-55.82447,-27.4087],[-55.82442,-27.40882],[-55.82428,-27.40901],[-55.82408,-27.40917],[-55.82407,-27.40918],[-55.82405,-27.40919],[-55.82399,-27.40924],[-55.82376,-27.40943],[-55.82367,-27.4095],[-55.8236,-27.40957],[-55.82358,-27.40965],[-55.82359,-27.40971],[-55.8236,-27.40981],[-55.82359,-27.4099],[-55.82357,-27.40999],[-55.82353,-27.41009],[-55.82346,-27.41023],[-55.82339,-27.41029],[-55.82328,-27.41034],[-55.82313,-27.41037],[-55.82304,-27.41039],[-55.82298,-27.41043],[-55.82292,-27.4105],[-55.82286,-27.41059],[-55.82276,-27.41067],[-55.82256,-27.41084],[-55.82241,-27.41095],[-55.82215,-27.41105],[-55.8218,-27.41113],[-55.82141,-27.41118],[-55.82065,-27.41124],[-55.82039,-27.41123],[-55.82025,-27.41121],[-55.81857,-27.40526],[-55.81791,-27.40505],[-55.81267,-27.39617],[-55.81147,-27.38186],[-55.81166,-27.37933],[-55.81229,-27.37744],[-55.81306,-27.37457],[-55.81374,-27.37422],[-55.81382,-27.37416],[-55.81405,-27.37409],[-55.81561,-27.37356],[-55.81573,-27.37352],[-55.81674,-27.37303],[-55.8168,-27.373],[-55.81752,-27.37285],[-55.81834,-27.37269],[-55.81932,-27.37254],[-55.81945,-27.37251],[-55.82042,-27.37241],[-55.8217,-27.37232],[-55.82299,-27.37226],[-55.82444,-27.37221],[-55.8253,-27.37229],[-55.82656,-27.37242],[-55.82824,-27.37261],[-55.82949,-27.37269],[-55.83024,-27.37266],[-55.83031,-27.37266],[-55.83123,-27.37269],[-55.83212,-27.37282],[-55.83287,-27.37292],[-55.8343,-27.37312],[-55.83504,-27.3735],[-55.83571,-27.37386],[-55.83607,-27.37401],[-55.83655,-27.37409],[-55.83669,-27.37411],[-55.83765,-27.37418],[-55.84127,-27.37451],[-55.84243,-27.37459],[-55.84359,-27.37467],[-55.84431,-27.37476]]]}'),4326)),3))),
('0701026','San José','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.87174,-27.34011],[-55.87157,-27.34009],[-55.87035,-27.33999],[-55.87023,-27.33998],[-55.87011,-27.33997],[-55.86938,-27.33991],[-55.86927,-27.3399],[-55.86885,-27.33987],[-55.86873,-27.33986],[-55.86864,-27.34073],[-55.86864,-27.34078],[-55.86865,-27.34084],[-55.86868,-27.3409],[-55.86872,-27.341],[-55.86832,-27.34118],[-55.86816,-27.34125],[-55.8675,-27.34154],[-55.86739,-27.34159],[-55.86728,-27.34164],[-55.86616,-27.34213],[-55.86605,-27.34217],[-55.86471,-27.34276],[-55.86513,-27.3435],[-55.86535,-27.34389],[-55.86567,-27.3445],[-55.86586,-27.34483],[-55.8672,-27.34425],[-55.86852,-27.34365],[-55.8686,-27.34361],[-55.86931,-27.34332],[-55.86969,-27.34317],[-55.86987,-27.34308],[-55.86993,-27.34305],[-55.87024,-27.34288],[-55.87061,-27.34263],[-55.87079,-27.34245],[-55.87092,-27.34228],[-55.87108,-27.34208],[-55.87122,-27.34187],[-55.87135,-27.34165],[-55.87141,-27.34148],[-55.87144,-27.34144],[-55.87153,-27.34124],[-55.87159,-27.34101],[-55.87165,-27.34077],[-55.87173,-27.34025],[-55.87173,-27.34022],[-55.87174,-27.34011]]]}'),4326)),3))),
('0701027','San Roque González','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.86732,-27.35346],[-55.86726,-27.35332],[-55.8672,-27.35325],[-55.86716,-27.35317],[-55.86684,-27.35257],[-55.86682,-27.35253],[-55.86681,-27.35248],[-55.86681,-27.35243],[-55.86682,-27.35239],[-55.86686,-27.35232],[-55.86691,-27.35226],[-55.86697,-27.35223],[-55.86704,-27.35221],[-55.86733,-27.35219],[-55.86737,-27.35215],[-55.8674,-27.35212],[-55.86743,-27.35207],[-55.86745,-27.35203],[-55.86746,-27.35198],[-55.86747,-27.35193],[-55.86747,-27.35189],[-55.86748,-27.35182],[-55.86748,-27.35168],[-55.86745,-27.35131],[-55.86744,-27.35115],[-55.86744,-27.35082],[-55.86744,-27.35069],[-55.86746,-27.35036],[-55.86749,-27.3499],[-55.86749,-27.34987],[-55.86755,-27.34942],[-55.86762,-27.34895],[-55.86763,-27.3489],[-55.86774,-27.34841],[-55.8678,-27.34814],[-55.86788,-27.34783],[-55.86801,-27.34739],[-55.86805,-27.34727],[-55.8682,-27.34684],[-55.86831,-27.34654],[-55.86837,-27.34639],[-55.86854,-27.34598],[-55.86857,-27.34591],[-55.8687,-27.34562],[-55.86887,-27.34529],[-55.86897,-27.3451],[-55.86923,-27.34463],[-55.86942,-27.34433],[-55.86966,-27.34394],[-55.86987,-27.34363],[-55.87016,-27.34324],[-55.87061,-27.34263],[-55.87024,-27.34288],[-55.86993,-27.34305],[-55.86987,-27.34308],[-55.86969,-27.34317],[-55.86931,-27.34332],[-55.8686,-27.34361],[-55.86852,-27.34365],[-55.8672,-27.34425],[-55.86586,-27.34483],[-55.86584,-27.34484],[-55.8645,-27.34542],[-55.86317,-27.34601],[-55.86195,-27.34653],[-55.86122,-27.34685],[-55.86107,-27.34691],[-55.86103,-27.34693],[-55.86086,-27.347],[-55.85979,-27.34746],[-55.85958,-27.34754],[-55.85948,-27.3476],[-55.85923,-27.34779],[-55.8591,-27.34786],[-55.85895,-27.34793],[-55.85887,-27.34797],[-55.8587,-27.34805],[-55.85871,-27.34853],[-55.85871,-27.34873],[-55.85871,-27.34878],[-55.85871,-27.34883],[-55.8587,-27.34888],[-55.85862,-27.34905],[-55.85859,-27.34913],[-55.85857,-27.34921],[-55.85859,-27.34981],[-55.85859,-27.34996],[-55.85859,-27.35008],[-55.85861,-27.35141],[-55.85861,-27.35229],[-55.85861,-27.35282],[-55.85861,-27.35304],[-55.85841,-27.35314],[-55.85841,-27.35332],[-55.85843,-27.35368],[-55.85851,-27.35591],[-55.85851,-27.3572],[-55.85853,-27.35739],[-55.8587,-27.35736],[-55.85885,-27.35733],[-55.85997,-27.35713],[-55.86199,-27.35669],[-55.8621,-27.35665],[-55.86216,-27.3566],[-55.86289,-27.35599],[-55.86295,-27.35594],[-55.86362,-27.35539],[-55.86402,-27.35491],[-55.8642,-27.3547],[-55.86438,-27.35459],[-55.86445,-27.35455],[-55.86519,-27.35423],[-55.86528,-27.35437],[-55.86539,-27.35431],[-55.86616,-27.35397],[-55.86732,-27.35346]]]}'),4326)),3))),
('0701028','Santa Cruz','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.9233,-27.28205],[-55.9254,-27.28378],[-55.92705,-27.28509],[-55.93075,-27.28139],[-55.92934,-27.28026],[-55.92832,-27.27944],[-55.92699,-27.27837],[-55.92613,-27.2777],[-55.92563,-27.27727],[-55.92511,-27.27685],[-55.92121,-27.27372],[-55.91996,-27.27484],[-55.91925,-27.27537],[-55.91839,-27.27597],[-55.91786,-27.2765],[-55.91732,-27.27714],[-55.9233,-27.28205]]]}'),4326)),3))),
('0701029','Santa María Santillán','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.80645,-27.25968],[-55.80598,-27.25976],[-55.80528,-27.25987],[-55.80413,-27.26003],[-55.80401,-27.26005],[-55.80391,-27.26007],[-55.80382,-27.26011],[-55.80274,-27.26069],[-55.79925,-27.27061],[-55.7995,-27.27433],[-55.8,-27.27637],[-55.80025,-27.27733],[-55.80044,-27.27816],[-55.80065,-27.27913],[-55.80067,-27.27928],[-55.80061,-27.28008],[-55.80055,-27.28102],[-55.80048,-27.28184],[-55.80043,-27.28252],[-55.8004,-27.28279],[-55.80035,-27.28335],[-55.80028,-27.28384],[-55.80024,-27.2843],[-55.80023,-27.28476],[-55.80022,-27.28529],[-55.80016,-27.28593],[-55.80012,-27.2863],[-55.80006,-27.28676],[-55.80004,-27.28688],[-55.79993,-27.28702],[-55.79952,-27.28733],[-55.79945,-27.2874],[-55.79856,-27.2898],[-55.7982,-27.29036],[-55.79827,-27.29059],[-55.79836,-27.29083],[-55.79856,-27.29121],[-55.79872,-27.29152],[-55.79912,-27.29222],[-55.79962,-27.29354],[-55.79998,-27.29456],[-55.80013,-27.29499],[-55.80015,-27.2952],[-55.80009,-27.29558],[-55.80012,-27.29573],[-55.80026,-27.29588],[-55.80047,-27.29623],[-55.80069,-27.29671],[-55.80078,-27.29694],[-55.80079,-27.29697],[-55.80086,-27.29715],[-55.80093,-27.29735],[-55.80111,-27.2977],[-55.80125,-27.29806],[-55.80135,-27.29831],[-55.80161,-27.299],[-55.80183,-27.29969],[-55.80198,-27.30016],[-55.80221,-27.30082],[-55.80232,-27.30115],[-55.80251,-27.3014],[-55.80257,-27.30146],[-55.80265,-27.30155],[-55.80316,-27.30203],[-55.80374,-27.30261],[-55.8041,-27.30287],[-55.80429,-27.30308],[-55.8051,-27.30381],[-55.80568,-27.30434],[-55.80591,-27.30451],[-55.80612,-27.30451],[-55.80624,-27.30449],[-55.80641,-27.30437],[-55.80656,-27.30426],[-55.80671,-27.30426],[-55.80674,-27.30426],[-55.80692,-27.30426],[-55.80708,-27.30432],[-55.80722,-27.30444],[-55.80737,-27.30476],[-55.80745,-27.30513],[-55.80754,-27.30553],[-55.80762,-27.30576],[-55.80788,-27.30618],[-55.80803,-27.30639],[-55.80844,-27.30677],[-55.80907,-27.3073],[-55.80922,-27.30741],[-55.80988,-27.30794],[-55.81017,-27.30814],[-55.81048,-27.30834],[-55.81086,-27.3085],[-55.81147,-27.30874],[-55.81169,-27.30888],[-55.81212,-27.30912],[-55.8125,-27.30936],[-55.81283,-27.30955],[-55.81306,-27.30967],[-55.81345,-27.30982],[-55.81446,-27.31039],[-55.81461,-27.3105],[-55.8147,-27.31055],[-55.81496,-27.3107],[-55.81668,-27.30907],[-55.82134,-27.30538],[-55.82568,-27.30225],[-55.82887,-27.29933],[-55.83083,-27.2983],[-55.83441,-27.29523],[-55.83535,-27.2946],[-55.83995,-27.29249],[-55.83986,-27.29123],[-55.84132,-27.29081],[-55.84387,-27.29043],[-55.84565,-27.28953],[-55.84977,-27.28886],[-55.85363,-27.2887],[-55.85367,-27.28857],[-55.85374,-27.28848],[-55.85383,-27.28841],[-55.85428,-27.2883],[-55.85452,-27.28821],[-55.85469,-27.2881],[-55.85484,-27.28795],[-55.85511,-27.28755],[-55.8552,-27.28741],[-55.85527,-27.28727],[-55.8553,-27.28712],[-55.85522,-27.28601],[-55.85515,-27.28547],[-55.85514,-27.28529],[-55.85516,-27.28512],[-55.85531,-27.28468],[-55.85536,-27.28437],[-55.85536,-27.2841],[-55.85534,-27.28392],[-55.8553,-27.2838],[-55.85525,-27.28366],[-55.85523,-27.28357],[-55.85524,-27.28347],[-55.85527,-27.28339],[-55.85526,-27.28328],[-55.85523,-27.28318],[-55.85515,-27.28311],[-55.85504,-27.28299],[-55.85498,-27.28291],[-55.85495,-27.28284],[-55.85496,-27.28274],[-55.85503,-27.28264],[-55.85518,-27.28258],[-55.85531,-27.28257],[-55.85542,-27.28248],[-55.85546,-27.28235],[-55.85545,-27.2821],[-55.85543,-27.28193],[-55.85544,-27.28179],[-55.85548,-27.28162],[-55.85553,-27.28145],[-55.85552,-27.28133],[-55.85537,-27.28111],[-55.85531,-27.28102],[-55.85526,-27.28093],[-55.85523,-27.28082],[-55.85514,-27.28071],[-55.85433,-27.28017],[-55.85376,-27.27987],[-55.85332,-27.2796],[-55.85301,-27.27948],[-55.85254,-27.27933],[-55.85178,-27.27895],[-55.85136,-27.27878],[-55.85115,-27.27865],[-55.85046,-27.27804],[-55.84972,-27.27741],[-55.84959,-27.27731],[-55.84947,-27.27722],[-55.84927,-27.27715],[-55.84863,-27.27706],[-55.84806,-27.27699],[-55.84767,-27.27687],[-55.84737,-27.27671],[-55.84713,-27.27665],[-55.84678,-27.27664],[-55.84648,-27.2766],[-55.84618,-27.27662],[-55.84587,-27.2766],[-55.84563,-27.27651],[-55.84531,-27.27634],[-55.84507,-27.27619],[-55.84484,-27.27609],[-55.84409,-27.27577],[-55.84379,-27.27547],[-55.84364,-27.27534],[-55.84348,-27.27532],[-55.84315,-27.27532],[-55.84285,-27.2753],[-55.84256,-27.27517],[-55.84247,-27.27506],[-55.84237,-27.27487],[-55.8422,-27.2747],[-55.84201,-27.27467],[-55.84184,-27.27466],[-55.84169,-27.27469],[-55.84144,-27.27468],[-55.84089,-27.27473],[-55.84075,-27.27478],[-55.84058,-27.27484],[-55.84037,-27.27499],[-55.84013,-27.27518],[-55.83997,-27.2753],[-55.83971,-27.27541],[-55.83954,-27.27549],[-55.83941,-27.2755],[-55.8393,-27.27552],[-55.8392,-27.27559],[-55.83917,-27.27565],[-55.83907,-27.27569],[-55.83896,-27.27574],[-55.83884,-27.27576],[-55.83878,-27.27579],[-55.8387,-27.27578],[-55.83868,-27.27575],[-55.83866,-27.27572],[-55.8386,-27.27571],[-55.83855,-27.27571],[-55.83851,-27.27573],[-55.83847,-27.27569],[-55.83845,-27.27565],[-55.8384,-27.27565],[-55.83834,-27.27561],[-55.83833,-27.27553],[-55.83833,-27.27546],[-55.83824,-27.27542],[-55.83814,-27.27536],[-55.83805,-27.27529],[-55.83802,-27.27516],[-55.83803,-27.27507],[-55.83804,-27.27497],[-55.83798,-27.2749],[-55.83791,-27.27483],[-55.83783,-27.27481],[-55.83778,-27.27481],[-55.83772,-27.27479],[-55.83771,-27.27473],[-55.83768,-27.27467],[-55.83761,-27.27463],[-55.83755,-27.27463],[-55.83749,-27.27468],[-55.83744,-27.27467],[-55.83743,-27.27458],[-55.83748,-27.27451],[-55.83749,-27.27445],[-55.83744,-27.27443],[-55.83739,-27.27441],[-55.83736,-27.27435],[-55.83728,-27.27432],[-55.83723,-27.27433],[-55.83717,-27.2743],[-55.83711,-27.27428],[-55.83707,-27.27423],[-55.83705,-27.27419],[-55.83702,-27.27415],[-55.83694,-27.27413],[-55.83693,-27.27406],[-55.83689,-27.274],[-55.83683,-27.27397],[-55.83678,-27.27392],[-55.83677,-27.27386],[-55.83671,-27.27382],[-55.83663,-27.27382],[-55.83657,-27.27381],[-55.83653,-27.27372],[-55.83651,-27.27367],[-55.83648,-27.27361],[-55.83641,-27.27355],[-55.83636,-27.27351],[-55.83624,-27.27348],[-55.83616,-27.27348],[-55.83609,-27.27346],[-55.83599,-27.2734],[-55.8359,-27.27334],[-55.83583,-27.27325],[-55.83574,-27.27315],[-55.83566,-27.273],[-55.83564,-27.27293],[-55.83565,-27.27284],[-55.83571,-27.27276],[-55.83569,-27.27263],[-55.83563,-27.27258],[-55.83553,-27.27259],[-55.83543,-27.27262],[-55.83535,-27.27261],[-55.83528,-27.27254],[-55.83524,-27.27253],[-55.8352,-27.27256],[-55.83515,-27.27255],[-55.83513,-27.27248],[-55.83508,-27.27246],[-55.83499,-27.27244],[-55.83494,-27.27242],[-55.83484,-27.27227],[-55.83476,-27.27222],[-55.83465,-27.27218],[-55.83455,-27.27214],[-55.83446,-27.27212],[-55.83437,-27.2721],[-55.83423,-27.27208],[-55.83407,-27.27206],[-55.83385,-27.27208],[-55.83374,-27.27211],[-55.83367,-27.27213],[-55.83359,-27.27218],[-55.83347,-27.27228],[-55.83332,-27.27239],[-55.83323,-27.27243],[-55.83305,-27.27247],[-55.83292,-27.27247],[-55.83284,-27.27243],[-55.83272,-27.27241],[-55.83266,-27.27241],[-55.83255,-27.27243],[-55.83247,-27.27243],[-55.83236,-27.27242],[-55.83227,-27.27238],[-55.83224,-27.2723],[-55.83223,-27.2722],[-55.83221,-27.27212],[-55.83214,-27.27206],[-55.83205,-27.27203],[-55.83189,-27.27197],[-55.83185,-27.27193],[-55.83174,-27.27183],[-55.83085,-27.27128],[-55.83018,-27.27097],[-55.82922,-27.27065],[-55.82802,-27.27025],[-55.82679,-27.26989],[-55.82569,-27.26971],[-55.82446,-27.26956],[-55.82345,-27.26944],[-55.821,-27.26921],[-55.82094,-27.26912],[-55.8208,-27.26901],[-55.82058,-27.26891],[-55.82039,-27.26879],[-55.82028,-27.26867],[-55.82017,-27.26852],[-55.82006,-27.26838],[-55.81975,-27.26817],[-55.81967,-27.26808],[-55.81948,-27.26783],[-55.81935,-27.26759],[-55.8193,-27.26751],[-55.81904,-27.26739],[-55.81893,-27.26735],[-55.81858,-27.2673],[-55.81818,-27.26727],[-55.818,-27.26722],[-55.81769,-27.26707],[-55.81749,-27.26697],[-55.81738,-27.26695],[-55.81719,-27.26695],[-55.81702,-27.26697],[-55.81692,-27.26697],[-55.81677,-27.2669],[-55.81658,-27.26675],[-55.81646,-27.26661],[-55.81635,-27.26652],[-55.81622,-27.26644],[-55.81604,-27.26636],[-55.81584,-27.26624],[-55.81573,-27.26613],[-55.81569,-27.26599],[-55.81569,-27.26586],[-55.81576,-27.26575],[-55.81582,-27.26563],[-55.81584,-27.26552],[-55.81579,-27.26541],[-55.81578,-27.26526],[-55.81588,-27.26515],[-55.81596,-27.26499],[-55.81597,-27.26483],[-55.81593,-27.2647],[-55.8158,-27.2646],[-55.81561,-27.26454],[-55.81546,-27.26439],[-55.81533,-27.2642],[-55.81526,-27.26406],[-55.81502,-27.26391],[-55.81489,-27.26383],[-55.81455,-27.26364],[-55.8144,-27.26351],[-55.81434,-27.26342],[-55.81429,-27.26328],[-55.8142,-27.26297],[-55.81417,-27.26284],[-55.81411,-27.26275],[-55.81404,-27.26263],[-55.814,-27.26252],[-55.81401,-27.26234],[-55.81401,-27.26215],[-55.81394,-27.26201],[-55.81382,-27.26186],[-55.81374,-27.26174],[-55.81357,-27.26174],[-55.81345,-27.26176],[-55.81322,-27.26172],[-55.81304,-27.26166],[-55.81283,-27.26158],[-55.81267,-27.26157],[-55.81244,-27.26158],[-55.8122,-27.26163],[-55.81213,-27.26167],[-55.81192,-27.26166],[-55.8117,-27.26161],[-55.81158,-27.26154],[-55.81128,-27.26147],[-55.81099,-27.26145],[-55.81074,-27.26145],[-55.81044,-27.26147],[-55.81028,-27.26147],[-55.81011,-27.26147],[-55.80993,-27.26149],[-55.80987,-27.26153],[-55.80979,-27.26165],[-55.80979,-27.26179],[-55.80971,-27.2619],[-55.8096,-27.26201],[-55.80943,-27.2621],[-55.8092,-27.26211],[-55.80909,-27.26205],[-55.80898,-27.2619],[-55.80885,-27.2618],[-55.80883,-27.26166],[-55.80881,-27.26154],[-55.80871,-27.26139],[-55.80856,-27.26131],[-55.80854,-27.2612],[-55.80853,-27.26111],[-55.80852,-27.261],[-55.80842,-27.26092],[-55.80828,-27.26093],[-55.80813,-27.26095],[-55.80775,-27.26092],[-55.80765,-27.26082],[-55.80755,-27.26064],[-55.80744,-27.26038],[-55.80739,-27.2602],[-55.80733,-27.26008],[-55.80715,-27.25995],[-55.80693,-27.25985],[-55.80675,-27.25974],[-55.80645,-27.25968]]]}'),4326)),3))),
('0701030','Santa Rosa','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.87341,-27.32551],[-55.87336,-27.32616],[-55.8733,-27.32673],[-55.87329,-27.32681],[-55.87329,-27.32684],[-55.87345,-27.32685],[-55.87446,-27.32694],[-55.87467,-27.32696],[-55.87476,-27.32696],[-55.87481,-27.32695],[-55.87493,-27.32695],[-55.87529,-27.32696],[-55.87551,-27.32696],[-55.87554,-27.32693],[-55.87558,-27.32691],[-55.87564,-27.32674],[-55.87567,-27.32661],[-55.87575,-27.32574],[-55.87582,-27.32505],[-55.87589,-27.32437],[-55.87594,-27.32377],[-55.87602,-27.32302],[-55.87601,-27.32289],[-55.87598,-27.32275],[-55.87594,-27.32263],[-55.87588,-27.3225],[-55.87581,-27.3224],[-55.87572,-27.32229],[-55.87562,-27.3222],[-55.87552,-27.32212],[-55.87541,-27.32205],[-55.87529,-27.32199],[-55.87518,-27.32195],[-55.87504,-27.32191],[-55.87464,-27.32183],[-55.87449,-27.32181],[-55.8744,-27.32181],[-55.87431,-27.32183],[-55.87421,-27.32185],[-55.87413,-27.32188],[-55.8741,-27.32191],[-55.87406,-27.32193],[-55.87402,-27.32195],[-55.87396,-27.32205],[-55.87391,-27.32212],[-55.87389,-27.32214],[-55.87383,-27.32227],[-55.87381,-27.32236],[-55.87377,-27.32251],[-55.87369,-27.32294],[-55.87365,-27.32324],[-55.87359,-27.32376],[-55.87356,-27.324],[-55.87351,-27.32435],[-55.87341,-27.32551]]]}'),4326)),3))),
('0701031','Santo Domingo','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.95926,-27.25136],[-55.95924,-27.25288],[-55.94867,-27.25522],[-55.93477,-27.2624],[-55.93432,-27.26166],[-55.93418,-27.26104],[-55.93403,-27.26034],[-55.93405,-27.26013],[-55.9356,-27.25479],[-55.9357,-27.25451],[-55.93688,-27.25005],[-55.93847,-27.24997],[-55.93982,-27.24993],[-55.94237,-27.24967],[-55.9443,-27.24948],[-55.94503,-27.24941],[-55.94626,-27.24929],[-55.95037,-27.24886],[-55.95153,-27.24873],[-55.95207,-27.24866],[-55.95276,-27.24857],[-55.95398,-27.24841],[-55.95528,-27.24825],[-55.95634,-27.24811],[-55.957,-27.24802],[-55.95766,-27.24794],[-55.95929,-27.24773],[-55.95929,-27.2485],[-55.95928,-27.2494],[-55.95929,-27.25055],[-55.95926,-27.25136]]]}'),4326)),3))),
('0701032','Villa Cándida','Encarnación',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.85903,-27.33082],[-55.859,-27.33114],[-55.85889,-27.33225],[-55.85882,-27.3329],[-55.85875,-27.33358],[-55.85859,-27.33493],[-55.85847,-27.33626],[-55.85833,-27.33624],[-55.85729,-27.33635],[-55.85687,-27.33639],[-55.85635,-27.33646],[-55.85604,-27.33649],[-55.856,-27.3365],[-55.85581,-27.33652],[-55.85563,-27.33653],[-55.85537,-27.33654],[-55.85524,-27.33654],[-55.85514,-27.33655],[-55.85487,-27.33655],[-55.85494,-27.33636],[-55.85484,-27.33481],[-55.8548,-27.3346],[-55.85482,-27.33454],[-55.85484,-27.33446],[-55.85523,-27.33344],[-55.85525,-27.33334],[-55.85528,-27.33322],[-55.85536,-27.33123],[-55.85536,-27.33117],[-55.85528,-27.33072],[-55.85657,-27.3307],[-55.8577,-27.33071],[-55.85891,-27.33082],[-55.85903,-27.33082]]]}'),4326)),3))),
('0702002','Espíritu Santo','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.84104,-27.3461],[-55.83935,-27.34681],[-55.8381,-27.34788],[-55.8369,-27.34859],[-55.84091,-27.35848],[-55.84122,-27.35888],[-55.84149,-27.35888],[-55.84184,-27.35845],[-55.84176,-27.35813],[-55.84198,-27.35769],[-55.84251,-27.35722],[-55.84394,-27.35678],[-55.84536,-27.35552],[-55.84777,-27.35425],[-55.84835,-27.35374],[-55.84848,-27.35314],[-55.84835,-27.35219],[-55.84759,-27.35053],[-55.84746,-27.34926],[-55.84692,-27.3478],[-55.84626,-27.34732],[-55.84421,-27.34736],[-55.84104,-27.3461]]]}'),4326)),3))),
('0702003','Jardín','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.82785,-27.33074],[-55.82705,-27.33094],[-55.82674,-27.33078],[-55.82549,-27.33264],[-55.82656,-27.3387],[-55.82643,-27.34091],[-55.82692,-27.34214],[-55.82638,-27.34444],[-55.82768,-27.34499],[-55.82928,-27.34531],[-55.83164,-27.34515],[-55.8324,-27.34483],[-55.83449,-27.34313],[-55.83587,-27.34234],[-55.83325,-27.33134],[-55.83302,-27.33102],[-55.83137,-27.33145],[-55.83066,-27.33102],[-55.82982,-27.33098],[-55.82883,-27.33122],[-55.82785,-27.33074]]]}'),4326)),3))),
('0702004','La Amistad','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.82148,-27.32643],[-55.81926,-27.32722],[-55.81863,-27.32682],[-55.81654,-27.32987],[-55.81605,-27.33031],[-55.81507,-27.33027],[-55.81391,-27.33066],[-55.81226,-27.33308],[-55.81119,-27.33403],[-55.80936,-27.3351],[-55.8091,-27.33565],[-55.8091,-27.33628],[-55.80838,-27.33684],[-55.80651,-27.33767],[-55.80598,-27.33854],[-55.80625,-27.33878],[-55.80611,-27.33969],[-55.80567,-27.34012],[-55.8099,-27.34182],[-55.81164,-27.34356],[-55.81275,-27.34546],[-55.81431,-27.34725],[-55.81627,-27.34618],[-55.81992,-27.34602],[-55.82046,-27.34519],[-55.82064,-27.34281],[-55.82095,-27.34186],[-55.82162,-27.34083],[-55.82367,-27.33874],[-55.82487,-27.33395],[-55.82683,-27.33106],[-55.82647,-27.33054],[-55.82607,-27.32884],[-55.82576,-27.32841],[-55.82362,-27.32793],[-55.82211,-27.32663],[-55.82148,-27.32643]]]}'),4326)),3))),
('0702005','Las Carmelitas','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.85441,-27.33537],[-55.85147,-27.33565],[-55.84808,-27.33747],[-55.84759,-27.33755],[-55.84715,-27.33794],[-55.84612,-27.3406],[-55.84612,-27.34277],[-55.84737,-27.34653],[-55.85142,-27.34372],[-55.85285,-27.34238],[-55.85383,-27.33988],[-55.8537,-27.33973],[-55.85401,-27.33941],[-55.85468,-27.33779],[-55.85468,-27.337],[-55.8549,-27.33668],[-55.85468,-27.33569],[-55.85441,-27.33537]]]}'),4326)),3))),
('0702006','Las Mercedes','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.82563,-27.3326],[-55.82474,-27.33379],[-55.82433,-27.33478],[-55.82407,-27.33676],[-55.82344,-27.33874],[-55.82166,-27.3406],[-55.82233,-27.34075],[-55.82286,-27.3419],[-55.82362,-27.3417],[-55.82393,-27.3423],[-55.82474,-27.3421],[-55.82509,-27.34317],[-55.82687,-27.34313],[-55.82714,-27.34214],[-55.82665,-27.34091],[-55.82679,-27.3387],[-55.82581,-27.3328],[-55.82563,-27.3326]]]}'),4326)),3))),
('0702007','Los Maestros','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.82233,-27.34048],[-55.82166,-27.34056],[-55.82073,-27.34186],[-55.82041,-27.34281],[-55.82024,-27.34519],[-55.8197,-27.34594],[-55.81983,-27.3461],[-55.82055,-27.34606],[-55.82242,-27.34459],[-55.82514,-27.34372],[-55.825,-27.34202],[-55.82474,-27.3419],[-55.82402,-27.3421],[-55.82367,-27.34147],[-55.82291,-27.34167],[-55.82233,-27.34048]]]}'),4326)),3))),
('0702008','San Blas','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.8475,-27.33751],[-55.84389,-27.3381],[-55.84305,-27.33842],[-55.84149,-27.3385],[-55.83993,-27.33929],[-55.83565,-27.3406],[-55.83543,-27.34079],[-55.83561,-27.34226],[-55.83694,-27.34273],[-55.84091,-27.34467],[-55.84434,-27.34293],[-55.84514,-27.34277],[-55.84626,-27.34285],[-55.84634,-27.3406],[-55.84697,-27.33878],[-55.84768,-27.33771],[-55.8475,-27.33751]]]}'),4326)),3))),
('0702009','San Francisco','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.8496,-27.32318],[-55.8492,-27.32334],[-55.84929,-27.3239],[-55.8488,-27.32433],[-55.84822,-27.32445],[-55.84724,-27.32504],[-55.8467,-27.32504],[-55.84621,-27.32544],[-55.84568,-27.32544],[-55.8447,-27.32643],[-55.8434,-27.32682],[-55.843,-27.32714],[-55.8426,-27.32706],[-55.84207,-27.32663],[-55.84078,-27.32651],[-55.84055,-27.32631],[-55.84033,-27.32651],[-55.84046,-27.33553],[-55.84078,-27.33565],[-55.84198,-27.33541],[-55.84296,-27.33862],[-55.84389,-27.3383],[-55.84799,-27.33771],[-55.85147,-27.33585],[-55.85436,-27.33557],[-55.85454,-27.33537],[-55.85401,-27.33284],[-55.85307,-27.33098],[-55.85294,-27.32884],[-55.85174,-27.3275],[-55.85071,-27.32548],[-55.85049,-27.32457],[-55.85009,-27.32409],[-55.85018,-27.32362],[-55.8496,-27.32318]]]}'),4326)),3))),
('0702010','San Juan','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.82589,-27.34412],[-55.825,-27.34416],[-55.82024,-27.34705],[-55.82335,-27.35029],[-55.82371,-27.35104],[-55.82322,-27.35144],[-55.82358,-27.35243],[-55.82384,-27.35271],[-55.82442,-27.35247],[-55.82527,-27.35389],[-55.82425,-27.35453],[-55.82531,-27.35659],[-55.82505,-27.35706],[-55.82505,-27.35971],[-55.82518,-27.35983],[-55.82692,-27.35959],[-55.82937,-27.359],[-55.83209,-27.35983],[-55.83298,-27.35987],[-55.83481,-27.35936],[-55.83601,-27.35936],[-55.83752,-27.35868],[-55.83873,-27.35789],[-55.83971,-27.35801],[-55.84109,-27.35884],[-55.84122,-27.3586],[-55.83717,-27.34863],[-55.83694,-27.34847],[-55.8353,-27.34942],[-55.8344,-27.34804],[-55.83311,-27.34855],[-55.83284,-27.348],[-55.83298,-27.34744],[-55.83347,-27.3463],[-55.83414,-27.34586],[-55.83409,-27.34539],[-55.83329,-27.34432],[-55.83307,-27.34416],[-55.83164,-27.34495],[-55.82928,-27.34511],[-55.82768,-27.34479],[-55.82589,-27.34412]]]}'),4326)),3))),
('0702011','San Miguel','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.84563,-27.34258],[-55.84434,-27.34273],[-55.84082,-27.34455],[-55.84051,-27.34495],[-55.84086,-27.34618],[-55.84176,-27.34669],[-55.84421,-27.34756],[-55.84639,-27.34756],[-55.84746,-27.34637],[-55.84643,-27.34289],[-55.84612,-27.34261],[-55.84563,-27.34258]]]}'),4326)),3))),
('0702012','San Miguel Centro','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.82037,-27.34697],[-55.81779,-27.34827],[-55.81596,-27.3499],[-55.8107,-27.35219],[-55.81026,-27.35223],[-55.8099,-27.35259],[-55.81021,-27.3529],[-55.81043,-27.35385],[-55.81066,-27.35619],[-55.81155,-27.35674],[-55.81079,-27.35848],[-55.81017,-27.35924],[-55.81329,-27.36141],[-55.81333,-27.3649],[-55.81427,-27.36644],[-55.81582,-27.36786],[-55.81614,-27.36747],[-55.81618,-27.36632],[-55.81667,-27.36589],[-55.81743,-27.36589],[-55.82028,-27.36418],[-55.82068,-27.36347],[-55.82037,-27.36264],[-55.82108,-27.36189],[-55.82193,-27.36141],[-55.82286,-27.36035],[-55.82358,-27.36038],[-55.82402,-27.35999],[-55.82474,-27.36015],[-55.82527,-27.35975],[-55.82527,-27.35706],[-55.82554,-27.35659],[-55.82447,-27.35457],[-55.82549,-27.35389],[-55.82451,-27.35227],[-55.8238,-27.35243],[-55.82344,-27.35144],[-55.82393,-27.35104],[-55.82358,-27.35029],[-55.82037,-27.34697]]]}'),4326)),3))),
('0702013','San Miguel Kurusu','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.82652,-27.34289],[-55.82505,-27.34297],[-55.82487,-27.34368],[-55.82242,-27.3444],[-55.82055,-27.34586],[-55.81627,-27.34598],[-55.81435,-27.34701],[-55.81373,-27.3476],[-55.81217,-27.34732],[-55.81164,-27.34768],[-55.81115,-27.34764],[-55.80919,-27.34847],[-55.80825,-27.34922],[-55.80928,-27.35037],[-55.80994,-27.35227],[-55.81017,-27.35247],[-55.8107,-27.35239],[-55.81574,-27.35021],[-55.81779,-27.34847],[-55.81908,-27.34792],[-55.825,-27.34436],[-55.82589,-27.34432],[-55.82647,-27.34451],[-55.82696,-27.34317],[-55.82683,-27.34293],[-55.82652,-27.34289]]]}'),4326)),3))),
('0702014','San Rafael','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.83601,-27.34218],[-55.83494,-27.34261],[-55.83302,-27.34424],[-55.83374,-27.34515],[-55.83391,-27.34582],[-55.83329,-27.34622],[-55.83262,-27.34784],[-55.83311,-27.34883],[-55.83436,-27.34823],[-55.83525,-27.34962],[-55.8381,-27.34808],[-55.83948,-27.34693],[-55.84109,-27.34618],[-55.84073,-27.34495],[-55.84104,-27.34459],[-55.84082,-27.3444],[-55.83601,-27.34218]]]}'),4326)),3))),
('0702015','Santa Librada','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.80607,-27.33846],[-55.80567,-27.33874],[-55.79684,-27.33945],[-55.7943,-27.34135],[-55.79564,-27.34265],[-55.79528,-27.34404],[-55.79627,-27.34535],[-55.79751,-27.34586],[-55.79929,-27.34582],[-55.8001,-27.3455],[-55.80054,-27.3459],[-55.80117,-27.34784],[-55.80179,-27.34903],[-55.80188,-27.35211],[-55.80206,-27.35227],[-55.80495,-27.3529],[-55.80959,-27.35251],[-55.80999,-27.35271],[-55.81026,-27.35235],[-55.8095,-27.35037],[-55.80847,-27.34922],[-55.80919,-27.34867],[-55.81132,-27.3478],[-55.81168,-27.34788],[-55.81199,-27.34756],[-55.81373,-27.3478],[-55.8144,-27.34713],[-55.81297,-27.34546],[-55.81186,-27.34356],[-55.80972,-27.34147],[-55.80593,-27.34008],[-55.80633,-27.33969],[-55.80647,-27.33889],[-55.80607,-27.33846]]]}'),4326)),3))),
('0702016','Valdez','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.84015,-27.32599],[-55.83922,-27.32615],[-55.83779,-27.32678],[-55.83743,-27.3271],[-55.83748,-27.32746],[-55.83668,-27.32809],[-55.83645,-27.32892],[-55.83596,-27.32936],[-55.83432,-27.32999],[-55.83298,-27.33114],[-55.83409,-27.33605],[-55.8353,-27.34064],[-55.83552,-27.34091],[-55.83993,-27.33949],[-55.84149,-27.3387],[-55.84278,-27.33866],[-55.84305,-27.33846],[-55.8422,-27.33537],[-55.84189,-27.33517],[-55.84069,-27.33541],[-55.84064,-27.32639],[-55.84015,-27.32599]]]}'),4326)),3))),
('0702001','Cambyretá (resto del distrito)','Cambyretá',ST_Multi(ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON('{"type":"Polygon","coordinates":[[[-55.85488,-27.3369],[-55.8545,-27.33968],[-55.85313,-27.34136],[-55.85344,-27.34188],[-55.85106,-27.34391],[-55.85068,-27.34486],[-55.84762,-27.34643],[-55.84688,-27.34755],[-55.84686,-27.35022],[-55.84776,-27.35137],[-55.84833,-27.35327],[-55.84681,-27.35481],[-55.84478,-27.35571],[-55.84421,-27.35675],[-55.84258,-27.35733],[-55.84107,-27.35896],[-55.83915,-27.35796],[-55.83686,-27.35903],[-55.83271,-27.35977],[-55.82986,-27.35899],[-55.8271,-27.35884],[-55.82239,-27.36044],[-55.81954,-27.36256],[-55.81999,-27.36385],[-55.81964,-27.36445],[-55.81595,-27.36609],[-55.81551,-27.36974],[-55.81246,-27.37103],[-55.81137,-27.37281],[-55.81117,-27.37408],[-55.81,-27.37443],[-55.80395,-27.38091],[-55.79882,-27.38221],[-55.79771,-27.38313],[-55.79785,-27.38761],[-55.79708,-27.38856],[-55.79686,-27.38987],[-55.79835,-27.39136],[-55.79871,-27.39347],[-55.79775,-27.39523],[-55.79575,-27.3967],[-55.79579,-27.39753],[-55.79792,-27.39977],[-55.80123,-27.40203],[-55.80284,-27.40538],[-55.80623,-27.40623],[-55.80691,-27.40786],[-55.80761,-27.40828],[-55.80786,-27.4098],[-55.80995,-27.41159],[-55.81095,-27.41349],[-55.81515,-27.41668],[-55.81017,-27.41772],[-55.80572,-27.4207],[-55.80367,-27.42273],[-55.796,-27.43282],[-55.787,-27.44029],[-55.7767,-27.44368],[-55.74315,-27.44577],[-55.73692,-27.44516],[-55.73244,-27.44267],[-55.72846,-27.44005],[-55.72382,-27.43566],[-55.71834,-27.42689],[-55.71536,-27.42051],[-55.71416,-27.41496],[-55.71186,-27.40954],[-55.7084,-27.4055],[-55.70212,-27.40089],[-55.69867,-27.39736],[-55.69403,-27.39055],[-55.68796,-27.38321],[-55.68301,-27.37847],[-55.67476,-27.37321],[-55.66577,-27.3707],[-55.66139,-27.37025],[-55.66356,-27.3666],[-55.66601,-27.36504],[-55.66732,-27.36477],[-55.66706,-27.36417],[-55.66825,-27.363],[-55.68053,-27.35218],[-55.68281,-27.3514],[-55.6838,-27.35031],[-55.68376,-27.34929],[-55.68739,-27.34584],[-55.70478,-27.33089],[-55.74686,-27.29272],[-55.80674,-27.23991],[-55.80806,-27.24263],[-55.80832,-27.24426],[-55.80764,-27.24905],[-55.80161,-27.25486],[-55.80274,-27.26069],[-55.79925,-27.27061],[-55.7995,-27.27433],[-55.80067,-27.27928],[-55.80004,-27.28688],[-55.7982,-27.29036],[-55.80251,-27.3014],[-55.80591,-27.30451],[-55.80722,-27.30444],[-55.80803,-27.30639],[-55.81017,-27.30814],[-55.81496,-27.3107],[-55.8184,-27.31172],[-55.81924,-27.31254],[-55.81993,-27.31557],[-55.81814,-27.31576],[-55.81709,-27.3167],[-55.81535,-27.31663],[-55.81276,-27.31747],[-55.81056,-27.31921],[-55.81019,-27.32064],[-55.81234,-27.32322],[-55.81427,-27.32303],[-55.81521,-27.32371],[-55.81571,-27.32486],[-55.81753,-27.32507],[-55.81852,-27.32617],[-55.82022,-27.32665],[-55.82216,-27.3266],[-55.82582,-27.3294],[-55.82654,-27.32916],[-55.8267,-27.32954],[-55.82616,-27.32984],[-55.82659,-27.33083],[-55.82743,-27.33073],[-55.82786,-27.33156],[-55.82952,-27.33082],[-55.82952,-27.33031],[-55.83155,-27.33147],[-55.83379,-27.33084],[-55.83521,-27.32968],[-55.83651,-27.32991],[-55.83699,-27.32791],[-55.83837,-27.32696],[-55.8453,-27.32564],[-55.84779,-27.32444],[-55.84864,-27.32296],[-55.85018,-27.32219],[-55.85014,-27.32663],[-55.85375,-27.33281],[-55.85488,-27.3369]],[[-55.8496,-27.3233],[-55.84933,-27.32334],[-55.84942,-27.3239],[-55.8488,-27.32445],[-55.84822,-27.32457],[-55.84724,-27.32516],[-55.8467,-27.32516],[-55.84621,-27.32556],[-55.84568,-27.32556],[-55.8447,-27.32655],[-55.8434,-27.32694],[-55.843,-27.32726],[-55.8426,-27.32718],[-55.84207,-27.32674],[-55.84078,-27.32663],[-55.84015,-27.32611],[-55.83824,-27.32663],[-55.83757,-27.3271],[-55.83761,-27.32746],[-55.83681,-27.32809],[-55.83659,-27.32892],[-55.83596,-27.32948],[-55.83432,-27.33011],[-55.83333,-27.33106],[-55.83182,-27.33153],[-55.83124,-27.33157],[-55.83075,-27.33118],[-55.83017,-27.3311],[-55.82883,-27.33134],[-55.82785,-27.33086],[-55.82692,-27.33106],[-55.82634,-27.33054],[-55.82581,-27.32857],[-55.82362,-27.32805],[-55.82211,-27.32674],[-55.82135,-27.32655],[-55.81926,-27.32734],[-55.81863,-27.32694],[-55.81667,-27.32987],[-55.81605,-27.33043],[-55.81507,-27.33039],[-55.81391,-27.33078],[-55.81239,-27.33308],[-55.81119,-27.33415],[-55.8095,-27.3351],[-55.80923,-27.33565],[-55.80923,-27.33628],[-55.80838,-27.33696],[-55.80651,-27.33779],[-55.80638,-27.3383],[-55.8058,-27.33882],[-55.79684,-27.33957],[-55.79444,-27.34135],[-55.79578,-27.34265],[-55.79542,-27.34404],[-55.79627,-27.34523],[-55.79751,-27.34574],[-55.79929,-27.3457],[-55.8001,-27.34539],[-55.80068,-27.3459],[-55.80197,-27.34922],[-55.80206,-27.35215],[-55.80495,-27.35279],[-55.80977,-27.35239],[-55.81034,-27.3529],[-55.81079,-27.35619],[-55.8111,-27.35623],[-55.81168,-27.35678],[-55.81092,-27.35848],[-55.8103,-27.35924],[-55.81342,-27.36141],[-55.81346,-27.3649],[-55.8144,-27.36644],[-55.81569,-27.36771],[-55.81591,-27.36775],[-55.816,-27.36747],[-55.81605,-27.36632],[-55.81667,-27.36577],[-55.81743,-27.36577],[-55.82015,-27.36418],[-55.82055,-27.36347],[-55.82024,-27.36264],[-55.82108,-27.36177],[-55.8218,-27.36141],[-55.82286,-27.36023],[-55.82358,-27.36027],[-55.82402,-27.35987],[-55.82474,-27.36003],[-55.8254,-27.35959],[-55.82714,-27.35943],[-55.8291,-27.35888],[-55.83209,-27.35971],[-55.83298,-27.35975],[-55.83481,-27.35924],[-55.83601,-27.35924],[-55.83752,-27.35856],[-55.83873,-27.35777],[-55.83971,-27.35789],[-55.84095,-27.35868],[-55.84149,-27.35876],[-55.84184,-27.35769],[-55.84251,-27.3571],[-55.84394,-27.35666],[-55.84536,-27.3554],[-55.84715,-27.35453],[-55.84822,-27.35374],[-55.84822,-27.35219],[-55.84746,-27.35053],[-55.84733,-27.34926],[-55.84688,-27.34796],[-55.84634,-27.3474],[-55.84786,-27.34598],[-55.85142,-27.3436],[-55.85272,-27.34238],[-55.8537,-27.33988],[-55.85356,-27.33973],[-55.85387,-27.33941],[-55.85454,-27.33779],[-55.85454,-27.337],[-55.85477,-27.33672],[-55.8541,-27.33442],[-55.85387,-27.33284],[-55.85294,-27.33098],[-55.85281,-27.32884],[-55.8516,-27.3275],[-55.85058,-27.32548],[-55.85035,-27.32457],[-55.84995,-27.32409],[-55.85004,-27.32362],[-55.8496,-27.3233]]]}'),4326)),3)))
on conflict (id) do update set nombre = excluded.nombre, ciudad = excluded.ciudad, geom = excluded.geom;

-- reportes y puntos de ayuda guardados sin barrio: se ubican en el suyo
update public.reportes r set barrio_id = b.id
  from public.barrios_geo b
  where r.barrio_id is null and ST_Intersects(b.geom, ST_SetSRID(ST_MakePoint(r.lng, r.lat), 4326));
update public.puntos p set barrio_id = b.id
  from public.barrios_geo b
  where p.barrio_id is null and p.lat is not null and ST_Intersects(b.geom, ST_SetSRID(ST_MakePoint(p.lng, p.lat), 4326));

-- de ahora en más: si un reporte llega sin barrio (por ejemplo, desde una versión vieja del mapa), se le asigna
create or replace function public.asignar_barrio() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.barrio_id is null and new.lat is not null then
    select id into new.barrio_id from public.barrios_geo
      where ST_Intersects(geom, ST_SetSRID(ST_MakePoint(new.lng, new.lat), 4326))
      order by ST_Area(geom) limit 1; -- si dos zonas se pisan en el borde, gana la más chica
  end if;
  return new;
end $$;
drop trigger if exists reportes_asignar_barrio on public.reportes;
create trigger reportes_asignar_barrio before insert on public.reportes
  for each row execute function public.asignar_barrio();

-- informe en vivo: suma "Por ciudad"
create or replace function public.informe_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
with t as (
  select device_id, created_at, luz, arbol,
         lag(luz)   over w as luz_ant,
         lag(arbol) over w as arbol_ant
  from public.reportes
  window w as (partition by device_id order by created_at)
),
u as (select distinct on (device_id) * from public.reportes order by device_id, created_at desc),
ua as (select * from u where created_at > now() - interval '24 hours'),
serie as (
  select date_trunc('hour', created_at at time zone 'America/Asuncion') as h,
         count(*) as n,
         round(100.0 * avg(luz::int), 1) as luz_pct,
         count(*) filter (where arbol > 0 and coalesce(arbol_ant, 0) = 0) as arb_n,
         count(*) filter (where arbol_ant > 0 and arbol = 0) as arb_l
  from t where created_at > now() - interval '14 days'
  group by 1
),
v as (select * from public.visitas),
vd as (select device_id, count(distinct sesion) as s,
              count(distinct (created_at at time zone 'America/Asuncion')::date) as d
       from v group by 1),
tramos as (
  select to_timestamp(floor(extract(epoch from created_at) / 300) * 300) as tramo,
         count(distinct sesion) as p
  from v where created_at > now() - interval '14 days'
  group by 1
),
uso_h as (
  select date_trunc('hour', tramo at time zone 'America/Asuncion') as h, max(p) as pico
  from tramos group by 1
)
select jsonb_build_object(
  'stats', jsonb_build_object(
     'reportes',    (select count(*) from public.reportes),
     'vecinos',     (select count(distinct device_id) from public.reportes),
     'ultima_hora', (select count(*) from public.reportes where created_at > now() - interval '1 hour'),
     'barrios',     (select count(distinct barrio_id) from public.reportes where barrio_id is not null),
     'puntos',      (select count(*) from public.puntos),
     -- total de la ciudad, igual que el informe en vivo
     'arb_conf',    (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2) z)),
  'desde',        (select min(created_at) from public.reportes),
  'vecinos',      (select count(distinct device_id) from public.reportes),
  'reportes',     (select count(*) from public.reportes),
  'actualizaron', (select count(*) from (select 1 from public.reportes group by device_id having count(*) > 1) x),
  'pico_hora',    (select jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n) from serie order by n desc limit 1),
  'activos24',    (select count(*) from ua),
  'luz',          (select round(100.0 * avg(luz::int), 1) from ua),
  'agua',         (select round(100.0 * avg(agua::int), 1) from ua),
  'senal',        (select round(100.0 * avg(senal::int), 1) from ua),
  -- señal por operadora (último reporte de cada vecino en 24 h)
  'operadoras', (select coalesce(jsonb_agg(jsonb_build_object('op', operadora, 'n', n, 'sin', s0, 'va', s1, 'buena', s2) order by n desc), '[]'::jsonb) from (
     select operadora, count(*) as n, count(*) filter (where senal_nivel = 0) as s0,
            count(*) filter (where senal_nivel = 1) as s1, count(*) filter (where senal_nivel = 2) as s2
     from ua where operadora is not null and operadora <> '' group by 1) z),
  -- por ciudad (Asunción + Gran Asunción), último reporte de cada vecino en 24 h
  'ciudades', (select coalesce(jsonb_agg(jsonb_build_object('c', ciudad, 'n', n, 'luz0', l0, 'agua0', a0, 'sen0', s0) order by n desc), '[]'::jsonb) from (
     select case when ua.barrio_id like '00%' then 'Asunción' else bg.ciudad end as ciudad,
            count(*) as n, count(*) filter (where not ua.luz) as l0, count(*) filter (where not ua.agua) as a0,
            count(*) filter (where ua.senal_nivel = 0) as s0
     from ua left join public.barrios_geo bg on bg.id = ua.barrio_id
     where ua.barrio_id is not null group by 1) z where ciudad is not null),
  'luz_volvio',   (select count(*) from t where luz_ant = false and luz = true),
  'recortes',     (select count(*) from t where luz_ant = true and luz = false),
  'arboles', jsonb_build_object(
     'reportados', (select count(*) from t where arbol > 0 and coalesce(arbol_ant, 0) = 0),
     'levantados', (select count(*) from t where arbol_ant > 0 and arbol = 0),
     'vigentes',   (select count(*) from u where arbol > 0),
     'cuadras',    (select count(distinct round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text) from u where arbol > 0),
     -- zonas de ~100 m con árbol reportado por 2 o más vecinos distintos (cifra conservadora)
     'confirmados', (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2) z),
     'conf_urg',    (select count(*) from (select 1 from u where arbol > 0
                      group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                      having count(*) >= 2 and max(arbol) >= 3) z),
     -- puntos confirmados por su nivel más urgente (suman 'confirmados')
     'conf_niv',    (select jsonb_build_object('n1', count(*) filter (where peor = 1), 'n2', count(*) filter (where peor = 2),
                                               'n3', count(*) filter (where peor = 3), 'n4', count(*) filter (where peor = 4))
                     from (select max(arbol) as peor from u where arbol > 0
                           group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
                           having count(*) >= 2) z),
     'n1', (select count(*) from u where arbol = 1),
     'n2', (select count(*) from u where arbol = 2),
     'n3', (select count(*) from u where arbol = 3),
     'n4', (select count(*) from u where arbol = 4),
     'fotos', (select count(*) from public.reportes where foto is not null)),
  'barrios', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'n', n, 'l', l, 'a', a, 's', s)), '[]'::jsonb) from (
     select barrio_id, count(*) as n, round(100.0 * avg((not luz)::int)) as l, round(100.0 * avg((not agua)::int)) as a, round(100.0 * avg((not senal)::int)) as s
     from ua where barrio_id is not null group by 1 having count(*) >= 3) z),
  -- ranking de barrios: puntos confirmados (2 o más vecinos) y cuántos son urgentes
  'barrios_arb', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'v', v, 'u', uu)), '[]'::jsonb) from (
     select barrio_id, count(*) as v, count(*) filter (where peor >= 3) as uu
     from (select min(barrio_id) as barrio_id, max(arbol) as peor from u where arbol > 0
           group by round(coalesce(arbol_lat, lat)::numeric, 3), round(coalesce(arbol_lng, lng)::numeric, 3)
           having count(*) >= 2) zc
     where barrio_id is not null group by 1) z),
  'serie', (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n, 'luz', luz_pct, 'an', arb_n, 'al', arb_l) order by h), '[]'::jsonb) from serie),
  'uso', jsonb_build_object(
     'desde',      (select min(created_at) from v),
     'personas',   (select count(*) from vd),
     'nuevas',     (select count(distinct device_id) from v where nuevo),
     'volvieron',  (select count(*) from vd where s >= 2),
     'otro_dia',   (select count(*) from vd where d >= 2),
     'visitas',    (select coalesce(sum(s), 0) from vd),
     'reportaron', (select count(*) from vd where device_id in (select device_id from public.reportes)),
     'ahora',      (select count(distinct sesion) from v where created_at > now() - interval '5 minutes'),
     'p24',        (select count(distinct device_id) from v where created_at > now() - interval '24 hours'),
     'pico',       (select jsonb_build_object('n', p, 't', to_char(tramo at time zone 'America/Asuncion', 'YYYY-MM-DD"T"HH24:MI')) from tramos order by p desc limit 1),
     'serie',      (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'p', pico) order by h), '[]'::jsonb) from uso_h))
);
$$;
revoke all on function public.informe_calcular() from public, anon, authenticated;

commit;

select public.cambios_refrescar();
select public.informe_refrescar();


-- ================= Actualización 15 · Árboles: confirmaciones "sigue ahí" / "ya lo levantaron" =================
-- PARCHE 15 · Árboles: los vecinos confirman "sigue ahí" o "ya lo levantaron" (idea de @oscarnortiz, PR #6)
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez. Requiere el parche 14.
-- Reglas (iguales en el mapa, el informe y los contadores):
--   · levantado: 2 vecinos distintos dicen que ya no está (y son más que los que dicen que sigue)
--   · confirmado: 2 reportes en la zona, o 1 reporte + 1 "sigue ahí" de otro vecino
--   · solo cuentan las confirmaciones posteriores al último reporte de esa zona
-- Antiabuso: un celular puede marcar cada árbol una vez cada 6 h, y como mucho 10 veces por minuto.

begin;

create table if not exists public.arboles_votos (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  device_id  text not null check (char_length(device_id) between 8 and 64),
  zona       text not null check (zona ~ '^-?[0-9]{1,3}[.][0-9]{3},-?[0-9]{1,3}[.][0-9]{3}$'),
  sigue      boolean not null
);
create index if not exists arboles_votos_zona_idx on public.arboles_votos (zona, created_at);
create index if not exists arboles_votos_created_idx on public.arboles_votos (created_at);

alter table public.arboles_votos enable row level security;
drop policy if exists "arboles_votos: leer" on public.arboles_votos;
drop policy if exists "arboles_votos: insertar" on public.arboles_votos;
create policy "arboles_votos: leer" on public.arboles_votos for select to anon, authenticated using (true);
create policy "arboles_votos: insertar" on public.arboles_votos for insert to anon, authenticated with check (true);
revoke all on public.arboles_votos from anon, authenticated;
grant select (zona, sigue, device_id, created_at) on public.arboles_votos to anon, authenticated;
grant insert (device_id, zona, sigue) on public.arboles_votos to anon, authenticated;

create or replace function public.arboles_votos_antes_de_insertar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.created_at := now();
  if exists (select 1 from public.arboles_votos
             where device_id = new.device_id and zona = new.zona and created_at > now() - interval '6 hours') then
    raise exception 'Ya marcaste este árbol hace poco' using errcode = 'P0001';
  end if;
  if (select count(*) from public.arboles_votos
      where device_id = new.device_id and created_at > now() - interval '1 minute') >= 10 then
    raise exception 'Esperá un minuto antes de seguir marcando' using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists arboles_votos_antes_de_insertar on public.arboles_votos;
create trigger arboles_votos_antes_de_insertar before insert on public.arboles_votos
  for each row execute function public.arboles_votos_antes_de_insertar();

-- informe en vivo y contadores con las mismas reglas
create or replace function public.informe_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
with t as (
  select device_id, created_at, luz, arbol,
         lag(luz)   over w as luz_ant,
         lag(arbol) over w as arbol_ant
  from public.reportes
  window w as (partition by device_id order by created_at)
),
u as (select distinct on (device_id) * from public.reportes order by device_id, created_at desc),
ua as (select * from u where created_at > now() - interval '24 hours'),
-- árboles por zona de ~100 m, con las confirmaciones de otros vecinos posteriores al último reporte
zonas as (
  select round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text as zona,
         count(*) as n, max(arbol) as peor, max(created_at) as ult, min(barrio_id) as barrio_id
  from u where arbol > 0 group by 1
),
zv as (
  select z.*,
    (select count(distinct v.device_id) from public.arboles_votos v where v.zona = z.zona and v.sigue and v.created_at > z.ult) as si,
    (select count(distinct v.device_id) from public.arboles_votos v where v.zona = z.zona and not v.sigue and v.created_at > z.ult) as le
  from zonas z
),
zc as (  -- levantado: 2 vecinos lo dan por levantado · confirmado: 2 reportes, o reporte + "sigue ahí"
  select *, (le >= 2 and le > si) as lev, (not (le >= 2 and le > si) and (n >= 2 or si >= 1)) as conf from zv
),
serie as (
  select date_trunc('hour', created_at at time zone 'America/Asuncion') as h,
         count(*) as n,
         round(100.0 * avg(luz::int), 1) as luz_pct,
         count(*) filter (where arbol > 0 and coalesce(arbol_ant, 0) = 0) as arb_n,
         count(*) filter (where arbol_ant > 0 and arbol = 0) as arb_l
  from t where created_at > now() - interval '14 days'
  group by 1
),
v as (select * from public.visitas),
vd as (select device_id, count(distinct sesion) as s,
              count(distinct (created_at at time zone 'America/Asuncion')::date) as d
       from v group by 1),
tramos as (
  select to_timestamp(floor(extract(epoch from created_at) / 300) * 300) as tramo,
         count(distinct sesion) as p
  from v where created_at > now() - interval '14 days'
  group by 1
),
uso_h as (
  select date_trunc('hour', tramo at time zone 'America/Asuncion') as h, max(p) as pico
  from tramos group by 1
)
select jsonb_build_object(
  'stats', jsonb_build_object(
     'reportes',    (select count(*) from public.reportes),
     'vecinos',     (select count(distinct device_id) from public.reportes),
     'ultima_hora', (select count(*) from public.reportes where created_at > now() - interval '1 hour'),
     'barrios',     (select count(distinct barrio_id) from public.reportes where barrio_id is not null),
     'puntos',      (select count(*) from public.puntos),
     -- total de la ciudad, igual que el informe en vivo
     'arb_conf',    (select count(*) from zc where conf)),
  'desde',        (select min(created_at) from public.reportes),
  'vecinos',      (select count(distinct device_id) from public.reportes),
  'reportes',     (select count(*) from public.reportes),
  'actualizaron', (select count(*) from (select 1 from public.reportes group by device_id having count(*) > 1) x),
  'pico_hora',    (select jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n) from serie order by n desc limit 1),
  'activos24',    (select count(*) from ua),
  'luz',          (select round(100.0 * avg(luz::int), 1) from ua),
  'agua',         (select round(100.0 * avg(agua::int), 1) from ua),
  'senal',        (select round(100.0 * avg(senal::int), 1) from ua),
  -- señal por operadora (último reporte de cada vecino en 24 h)
  'operadoras', (select coalesce(jsonb_agg(jsonb_build_object('op', operadora, 'n', n, 'sin', s0, 'va', s1, 'buena', s2) order by n desc), '[]'::jsonb) from (
     select operadora, count(*) as n, count(*) filter (where senal_nivel = 0) as s0,
            count(*) filter (where senal_nivel = 1) as s1, count(*) filter (where senal_nivel = 2) as s2
     from ua where operadora is not null and operadora <> '' group by 1) z),
  -- por ciudad (Asunción + Gran Asunción), último reporte de cada vecino en 24 h
  'ciudades', (select coalesce(jsonb_agg(jsonb_build_object('c', ciudad, 'n', n, 'luz0', l0, 'agua0', a0, 'sen0', s0) order by n desc), '[]'::jsonb) from (
     select case when ua.barrio_id like '00%' then 'Asunción' else bg.ciudad end as ciudad,
            count(*) as n, count(*) filter (where not ua.luz) as l0, count(*) filter (where not ua.agua) as a0,
            count(*) filter (where ua.senal_nivel = 0) as s0
     from ua left join public.barrios_geo bg on bg.id = ua.barrio_id
     where ua.barrio_id is not null group by 1) z where ciudad is not null),
  'luz_volvio',   (select count(*) from t where luz_ant = false and luz = true),
  'recortes',     (select count(*) from t where luz_ant = true and luz = false),
  'arboles', jsonb_build_object(
     'reportados', (select count(*) from t where arbol > 0 and coalesce(arbol_ant, 0) = 0),
     'levantados', (select count(*) from t where arbol_ant > 0 and arbol = 0),
     'vigentes',   (select count(*) from u where arbol > 0),
     'cuadras',    (select count(distinct round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text) from u where arbol > 0),
     -- confirmados, urgentes, por nivel y levantados: mismas reglas que el mapa
     'confirmados', (select count(*) from zc where conf),
     'conf_urg',    (select count(*) from zc where conf and peor >= 3),
     'conf_niv',    (select jsonb_build_object('n1', count(*) filter (where peor = 1), 'n2', count(*) filter (where peor = 2),
                                               'n3', count(*) filter (where peor = 3), 'n4', count(*) filter (where peor = 4)) from zc where conf),
     'lev_votos',   (select count(*) from zc where lev),
     'n1', (select count(*) from u where arbol = 1),
     'n2', (select count(*) from u where arbol = 2),
     'n3', (select count(*) from u where arbol = 3),
     'n4', (select count(*) from u where arbol = 4),
     'fotos', (select count(*) from public.reportes where foto is not null)),
  'barrios', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'n', n, 'l', l, 'a', a, 's', s)), '[]'::jsonb) from (
     select barrio_id, count(*) as n, round(100.0 * avg((not luz)::int)) as l, round(100.0 * avg((not agua)::int)) as a, round(100.0 * avg((not senal)::int)) as s
     from ua where barrio_id is not null group by 1 having count(*) >= 3) z),
  -- ranking de barrios: puntos confirmados y cuántos son urgentes
  'barrios_arb', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'v', v, 'u', uu)), '[]'::jsonb) from (
     select barrio_id, count(*) as v, count(*) filter (where peor >= 3) as uu
     from zc where conf and barrio_id is not null group by 1) z),
  'serie', (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n, 'luz', luz_pct, 'an', arb_n, 'al', arb_l) order by h), '[]'::jsonb) from serie),
  'uso', jsonb_build_object(
     'desde',      (select min(created_at) from v),
     'personas',   (select count(*) from vd),
     'nuevas',     (select count(distinct device_id) from v where nuevo),
     'volvieron',  (select count(*) from vd where s >= 2),
     'otro_dia',   (select count(*) from vd where d >= 2),
     'visitas',    (select coalesce(sum(s), 0) from vd),
     'reportaron', (select count(*) from vd where device_id in (select device_id from public.reportes)),
     'ahora',      (select count(distinct sesion) from v where created_at > now() - interval '5 minutes'),
     'p24',        (select count(distinct device_id) from v where created_at > now() - interval '24 hours'),
     'pico',       (select jsonb_build_object('n', p, 't', to_char(tramo at time zone 'America/Asuncion', 'YYYY-MM-DD"T"HH24:MI')) from tramos order by p desc limit 1),
     'serie',      (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'p', pico) order by h), '[]'::jsonb) from uso_h))
);
$$;
revoke all on function public.informe_calcular() from public, anon, authenticated;

commit;

select public.informe_refrescar();


-- ================= Actualización 16 · Foco en la recuperación =================
-- PARCHE 16 · Foco en la recuperación
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez. Requiere el parche 15.
--   · Nueva cifra: de los vecinos que reportaron sin luz y después actualizaron su reporte, cuántos ya la recuperaron.
--     Se calcula con toda la historia, cada 5 minutos, junto con el informe (no suma consultas de los visitantes).
--   · "Servicios ahora" del informe (luz, agua, señal, ciudades, operadoras, barrios): último reporte de cada vecino en 12 h (antes 24 h).

begin;

create or replace function public.informe_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
with t as (
  select device_id, created_at, luz, arbol,
         lag(luz)   over w as luz_ant,
         lag(arbol) over w as arbol_ant
  from public.reportes
  window w as (partition by device_id order by created_at)
),
u as (select distinct on (device_id) * from public.reportes order by device_id, created_at desc),
ua as (select * from u where created_at > now() - interval '12 hours'),
-- recuperación: vecinos que alguna vez reportaron sin luz y su último reporte dice que volvió
rc as (select device_id, min(created_at) filter (where not luz) as primer_corte from public.reportes group by 1),
rcu as (select u.luz, u.created_at > rc.primer_corte as actualizo from rc join u using (device_id) where rc.primer_corte is not null),
-- árboles por zona de ~100 m, con las confirmaciones de otros vecinos posteriores al último reporte
zonas as (
  select round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text as zona,
         count(*) as n, max(arbol) as peor, max(created_at) as ult, min(barrio_id) as barrio_id
  from u where arbol > 0 group by 1
),
zv as (
  select z.*,
    (select count(distinct v.device_id) from public.arboles_votos v where v.zona = z.zona and v.sigue and v.created_at > z.ult) as si,
    (select count(distinct v.device_id) from public.arboles_votos v where v.zona = z.zona and not v.sigue and v.created_at > z.ult) as le
  from zonas z
),
zc as (  -- levantado: 2 vecinos lo dan por levantado · confirmado: 2 reportes, o reporte + "sigue ahí"
  select *, (le >= 2 and le > si) as lev, (not (le >= 2 and le > si) and (n >= 2 or si >= 1)) as conf from zv
),
serie as (
  select date_trunc('hour', created_at at time zone 'America/Asuncion') as h,
         count(*) as n,
         round(100.0 * avg(luz::int), 1) as luz_pct,
         count(*) filter (where arbol > 0 and coalesce(arbol_ant, 0) = 0) as arb_n,
         count(*) filter (where arbol_ant > 0 and arbol = 0) as arb_l
  from t where created_at > now() - interval '14 days'
  group by 1
),
v as (select * from public.visitas),
vd as (select device_id, count(distinct sesion) as s,
              count(distinct (created_at at time zone 'America/Asuncion')::date) as d
       from v group by 1),
tramos as (
  select to_timestamp(floor(extract(epoch from created_at) / 300) * 300) as tramo,
         count(distinct sesion) as p
  from v where created_at > now() - interval '14 days'
  group by 1
),
uso_h as (
  select date_trunc('hour', tramo at time zone 'America/Asuncion') as h, max(p) as pico
  from tramos group by 1
)
select jsonb_build_object(
  'stats', jsonb_build_object(
     'reportes',    (select count(*) from public.reportes),
     'vecinos',     (select count(distinct device_id) from public.reportes),
     'ultima_hora', (select count(*) from public.reportes where created_at > now() - interval '1 hour'),
     'barrios',     (select count(distinct barrio_id) from public.reportes where barrio_id is not null),
     'puntos',      (select count(*) from public.puntos),
     -- total de la ciudad, igual que el informe en vivo
     'arb_conf',    (select count(*) from zc where conf),
     'recup',       (select jsonb_build_object('perdieron', count(*), 'actualizaron', count(*) filter (where actualizo), 'recuperaron', count(*) filter (where luz)) from rcu)),
  'ventana_h',    12,
  'desde',        (select min(created_at) from public.reportes),
  'vecinos',      (select count(distinct device_id) from public.reportes),
  'reportes',     (select count(*) from public.reportes),
  'actualizaron', (select count(*) from (select 1 from public.reportes group by device_id having count(*) > 1) x),
  'pico_hora',    (select jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n) from serie order by n desc limit 1),
  'activos24',    (select count(*) from ua),
  'luz',          (select round(100.0 * avg(luz::int), 1) from ua),
  'agua',         (select round(100.0 * avg(agua::int), 1) from ua),
  'senal',        (select round(100.0 * avg(senal::int), 1) from ua),
  -- señal por operadora (último reporte de cada vecino en 24 h)
  'operadoras', (select coalesce(jsonb_agg(jsonb_build_object('op', operadora, 'n', n, 'sin', s0, 'va', s1, 'buena', s2) order by n desc), '[]'::jsonb) from (
     select operadora, count(*) as n, count(*) filter (where senal_nivel = 0) as s0,
            count(*) filter (where senal_nivel = 1) as s1, count(*) filter (where senal_nivel = 2) as s2
     from ua where operadora is not null and operadora <> '' group by 1) z),
  -- por ciudad (Asunción + Gran Asunción), último reporte de cada vecino en 24 h
  'ciudades', (select coalesce(jsonb_agg(jsonb_build_object('c', ciudad, 'n', n, 'luz0', l0, 'agua0', a0, 'sen0', s0) order by n desc), '[]'::jsonb) from (
     select case when ua.barrio_id like '00%' then 'Asunción' else bg.ciudad end as ciudad,
            count(*) as n, count(*) filter (where not ua.luz) as l0, count(*) filter (where not ua.agua) as a0,
            count(*) filter (where ua.senal_nivel = 0) as s0
     from ua left join public.barrios_geo bg on bg.id = ua.barrio_id
     where ua.barrio_id is not null group by 1) z where ciudad is not null),
  'luz_volvio',   (select count(*) from t where luz_ant = false and luz = true),
  'recortes',     (select count(*) from t where luz_ant = true and luz = false),
  'arboles', jsonb_build_object(
     'reportados', (select count(*) from t where arbol > 0 and coalesce(arbol_ant, 0) = 0),
     'levantados', (select count(*) from t where arbol_ant > 0 and arbol = 0),
     'vigentes',   (select count(*) from u where arbol > 0),
     'cuadras',    (select count(distinct round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text) from u where arbol > 0),
     -- confirmados, urgentes, por nivel y levantados: mismas reglas que el mapa
     'confirmados', (select count(*) from zc where conf),
     'conf_urg',    (select count(*) from zc where conf and peor >= 3),
     'conf_niv',    (select jsonb_build_object('n1', count(*) filter (where peor = 1), 'n2', count(*) filter (where peor = 2),
                                               'n3', count(*) filter (where peor = 3), 'n4', count(*) filter (where peor = 4)) from zc where conf),
     'lev_votos',   (select count(*) from zc where lev),
     'n1', (select count(*) from u where arbol = 1),
     'n2', (select count(*) from u where arbol = 2),
     'n3', (select count(*) from u where arbol = 3),
     'n4', (select count(*) from u where arbol = 4),
     'fotos', (select count(*) from public.reportes where foto is not null)),
  'barrios', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'n', n, 'l', l, 'a', a, 's', s)), '[]'::jsonb) from (
     select barrio_id, count(*) as n, round(100.0 * avg((not luz)::int)) as l, round(100.0 * avg((not agua)::int)) as a, round(100.0 * avg((not senal)::int)) as s
     from ua where barrio_id is not null group by 1 having count(*) >= 3) z),
  -- ranking de barrios: puntos confirmados y cuántos son urgentes
  'barrios_arb', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'v', v, 'u', uu)), '[]'::jsonb) from (
     select barrio_id, count(*) as v, count(*) filter (where peor >= 3) as uu
     from zc where conf and barrio_id is not null group by 1) z),
  'serie', (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n, 'luz', luz_pct, 'an', arb_n, 'al', arb_l) order by h), '[]'::jsonb) from serie),
  'uso', jsonb_build_object(
     'desde',      (select min(created_at) from v),
     'personas',   (select count(*) from vd),
     'nuevas',     (select count(distinct device_id) from v where nuevo),
     'volvieron',  (select count(*) from vd where s >= 2),
     'otro_dia',   (select count(*) from vd where d >= 2),
     'visitas',    (select coalesce(sum(s), 0) from vd),
     'reportaron', (select count(*) from vd where device_id in (select device_id from public.reportes)),
     'ahora',      (select count(distinct sesion) from v where created_at > now() - interval '5 minutes'),
     'p24',        (select count(distinct device_id) from v where created_at > now() - interval '24 hours'),
     'pico',       (select jsonb_build_object('n', p, 't', to_char(tramo at time zone 'America/Asuncion', 'YYYY-MM-DD"T"HH24:MI')) from tramos order by p desc limit 1),
     'serie',      (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'p', pico) order by h), '[]'::jsonb) from uso_h))
);
$$;
revoke all on function public.informe_calcular() from public, anon, authenticated;

commit;

select public.informe_refrescar();


-- ================= Actualización 17 · Árboles aparte del reporte de la casa =================
-- PARCHE 17 · Árboles aparte del reporte de la casa (v2.4)
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez. Requiere el parche 16.
--   · Tabla "arboles": cada celular puede marcar todos los árboles que quiera (para cuadrillas y vecinos que recorren).
--     Se puede marcar un árbol como "ya despejado" aunque nadie lo haya reportado.
--   · "Ya lo despejamos" con foto del después: alcanza una sola persona para darlo por levantado.
--   · Recupera los árboles que se perdieron cuando un vecino reportó un segundo árbol (ver abajo).
--   · El mapa lee los árboles de las últimas 48 h de una copia que la base arma cada 2 minutos (no carga la base).
-- Antiabuso: hasta 6 árboles por minuto y 120 por hora por celular; un mismo lugar (~100 m) una vez cada 6 h.

begin;

create table if not exists public.arboles (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  device_id  text not null check (char_length(device_id) between 8 and 64),
  lat        double precision not null check (lat between -27.50 and -27.10),
  lng        double precision not null check (lng between -56.06 and -55.62),
  nivel      smallint check (nivel between 1 and 4),
  levantado  boolean not null default false,
  foto       text check (foto is null or foto ~ '^[0-9a-z/_.-]{10,120}$'),
  barrio_id  text,
  zona       text generated always as (round(lat::numeric, 3)::text || ',' || round(lng::numeric, 3)::text) stored,
  check (levantado or nivel is not null)
);
create index if not exists arboles_created_idx on public.arboles (created_at);
create index if not exists arboles_zona_idx on public.arboles (zona, created_at);
create index if not exists arboles_device_idx on public.arboles (device_id, created_at);

alter table public.arboles enable row level security;
drop policy if exists "arboles: leer" on public.arboles;
drop policy if exists "arboles: insertar" on public.arboles;
create policy "arboles: leer" on public.arboles for select to anon, authenticated using (true);
create policy "arboles: insertar" on public.arboles for insert to anon, authenticated with check (true);
revoke all on public.arboles from anon, authenticated;
grant select (id, created_at, device_id, lat, lng, nivel, levantado, foto, barrio_id) on public.arboles to anon, authenticated;
grant insert (device_id, lat, lng, nivel, levantado, foto) on public.arboles to anon, authenticated;

create or replace function public.arboles_antes_de_insertar() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  new.created_at := now();
  new.lat := round(new.lat::numeric, 5); new.lng := round(new.lng::numeric, 5);
  if (select count(*) from public.arboles where device_id = new.device_id and created_at > now() - interval '1 minute') >= 6 then
    raise exception 'Esperá un minuto antes de seguir marcando' using errcode = 'P0001';
  end if;
  if (select count(*) from public.arboles where device_id = new.device_id and created_at > now() - interval '1 hour') >= 120 then
    raise exception 'Llegaste al máximo de árboles por hora' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.arboles where device_id = new.device_id and levantado = new.levantado
             and zona = round(new.lat::numeric, 3)::text || ',' || round(new.lng::numeric, 3)::text
             and created_at > now() - interval '6 hours') then
    raise exception 'Ya marcaste un árbol en este lugar hace poco' using errcode = 'P0001';
  end if;
  select id into new.barrio_id from public.barrios_geo
    where ST_Intersects(geom, ST_SetSRID(ST_MakePoint(new.lng, new.lat), 4326)) limit 1;
  return new;
end $$;
drop trigger if exists arboles_antes_de_insertar on public.arboles;
create trigger arboles_antes_de_insertar before insert on public.arboles
  for each row execute function public.arboles_antes_de_insertar();

-- foto del "después" en las confirmaciones
alter table public.arboles_votos add column if not exists foto text check (foto is null or foto ~ '^[0-9a-z/_.-]{10,120}$');
grant select (foto) on public.arboles_votos to anon, authenticated;
grant insert (foto) on public.arboles_votos to anon, authenticated;
-- se puede decir "sigue ahí" y después "ya lo despejamos" sobre el mismo árbol (antes: una sola marca cada 6 h)
create or replace function public.arboles_votos_antes_de_insertar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.created_at := now();
  if exists (select 1 from public.arboles_votos
             where device_id = new.device_id and zona = new.zona and sigue = new.sigue and created_at > now() - interval '6 hours') then
    raise exception 'Ya marcaste este árbol hace poco' using errcode = 'P0001';
  end if;
  if (select count(*) from public.arboles_votos
      where device_id = new.device_id and created_at > now() - interval '1 minute') >= 10 then
    raise exception 'Esperá un minuto antes de seguir marcando' using errcode = 'P0001';
  end if;
  return new;
end $$;


-- RECUPERACIÓN: árboles que se "perdieron" cuando un vecino reportó otro árbol en un lugar distinto.
-- Antes, cada celular tenía un solo árbol: al reportar el segundo, el primero desaparecía del mapa.
-- Se recupera el primero si el vecino nunca dijo que lo levantaron (no hubo un reporte con "no hay" en el medio).
-- Conserva la fecha, la gravedad y la foto originales. Correrlo de nuevo no duplica nada.
alter table public.arboles disable trigger arboles_antes_de_insertar;
insert into public.arboles (created_at, device_id, lat, lng, nivel, levantado, foto, barrio_id)
select s.created_at, s.device_id, round(s.la::numeric, 5), round(s.ln::numeric, 5), s.arbol, false, s.foto, s.barrio_id
from (
  select z.*, lead(z.zona) over w as zona_sig, lead(z.arbol) over w as arbol_sig
  from (
    select device_id, created_at, arbol, foto, barrio_id,
           coalesce(arbol_lat, lat) as la, coalesce(arbol_lng, lng) as ln,
           round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text as zona
    from public.reportes where arbol is not null and lat is not null
  ) z
  window w as (partition by z.device_id order by z.created_at)
) s
where s.arbol > 0 and s.arbol_sig > 0 and s.zona_sig <> s.zona
  and s.la between -27.50 and -27.10 and s.ln between -56.06 and -55.62
  and not exists (select 1 from public.arboles a where a.device_id = s.device_id and a.zona = s.zona and a.created_at = s.created_at);
alter table public.arboles enable trigger arboles_antes_de_insertar;

-- copia de los árboles de las últimas 48 h para el mapa (cada 2 minutos)
create table if not exists public.arboles_cache (
  id          int primary key check (id = 1),
  datos       jsonb not null,
  actualizado timestamptz not null
);
alter table public.arboles_cache enable row level security;
revoke all on public.arboles_cache from anon, authenticated;

create or replace function public.arboles_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
select jsonb_build_object(
  -- último reporte de cada vecino en 48 h, si marca un árbol: [device_id, lat, lng, arbol_lat, arbol_lng, nivel, foto, epoch, barrio_id]
  'r', coalesce((select jsonb_agg(jsonb_build_array(device_id, lat, lng, arbol_lat, arbol_lng, arbol, foto, extract(epoch from created_at)::bigint, barrio_id))
         from (select distinct on (device_id) device_id, lat, lng, arbol_lat, arbol_lng, arbol, foto, created_at, barrio_id
               from public.reportes where created_at > now() - interval '48 hours'
               order by device_id, created_at desc) u where arbol > 0), '[]'::jsonb),
  -- árboles marcados aparte en 48 h: [id, device_id, lat, lng, nivel, levantado, foto, epoch, barrio_id]
  'm', coalesce((select jsonb_agg(jsonb_build_array(id, device_id, lat, lng, nivel, levantado, foto, extract(epoch from created_at)::bigint, barrio_id) order by id)
         from public.arboles where created_at > now() - interval '48 hours'), '[]'::jsonb),
  't', extract(epoch from now())::bigint);
$$;
revoke all on function public.arboles_calcular() from public, anon, authenticated;

create or replace function public.arboles_refrescar() returns void
language plpgsql security definer set search_path = public as $$
begin
  if pg_try_advisory_xact_lock(7342017) then
    insert into public.arboles_cache (id, datos, actualizado) values (1, public.arboles_calcular(), now())
      on conflict (id) do update set datos = excluded.datos, actualizado = excluded.actualizado;
  end if;
end $$;
revoke all on function public.arboles_refrescar() from public, anon, authenticated;

-- lo que pide el mapa: solo lee la copia
create or replace function public.arboles_mapa() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce((select datos from public.arboles_cache where id = 1), '{"r":[],"m":[]}'::jsonb);
$$;
revoke all on function public.arboles_mapa() from public;
grant execute on function public.arboles_mapa() to anon, authenticated;

-- informe en vivo y contadores con las mismas reglas
create or replace function public.informe_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
with t as (
  select device_id, created_at, luz, arbol,
         lag(luz)   over w as luz_ant,
         lag(arbol) over w as arbol_ant
  from public.reportes
  window w as (partition by device_id order by created_at)
),
u as (select distinct on (device_id) * from public.reportes order by device_id, created_at desc),
ua as (select * from u where created_at > now() - interval '12 hours'),
-- recuperación: vecinos que alguna vez reportaron sin luz y su último reporte dice que volvió
rc as (select device_id, min(created_at) filter (where not luz) as primer_corte from public.reportes group by 1),
rcu as (select u.luz, u.created_at > rc.primer_corte as actualizo from rc join u using (device_id) where rc.primer_corte is not null),
-- árboles por zona de ~100 m, con las confirmaciones de otros vecinos posteriores al último reporte
-- árboles (parche 17): los del reporte de cada vecino + los marcados aparte (tabla arboles), por zona de ~100 m
ta as (
  select device_id, coalesce(arbol_lat, lat) as la, coalesce(arbol_lng, lng) as ln, arbol as nivel, foto, created_at, barrio_id from u where arbol > 0
  union all
  select device_id, lat, lng, nivel, foto, created_at, barrio_id from public.arboles where not levantado
),
zonas as (
  select round(la::numeric, 3)::text || ',' || round(ln::numeric, 3)::text as zona,
         count(distinct device_id) as n, max(nivel) as peor, max(created_at) as ult, min(barrio_id) as barrio_id,
         bool_or(foto is not null) as con_foto
  from ta group by 1
),
zv as (
  select z.*,
    (select count(distinct v.device_id) from public.arboles_votos v where v.zona = z.zona and v.sigue and v.created_at > z.ult) as si,
    (select count(distinct v.device_id) from public.arboles_votos v where v.zona = z.zona and not v.sigue and v.created_at > z.ult) as le,
    -- "ya lo despejamos" con foto del después, o marcado como ya despejado: alcanza una sola persona
    (exists (select 1 from public.arboles_votos v where v.zona = z.zona and not v.sigue and v.foto is not null and v.created_at > z.ult)
     or exists (select 1 from public.arboles a where a.zona = z.zona and a.levantado and a.created_at > z.ult)) as lf
  from zonas z
),
zc as (  -- levantado: 2 vecinos lo dan por levantado, o 1 con foto · confirmado: 2 vecinos, reporte + "sigue ahí", o reporte con foto
  select *, ((le >= 2 and le > si) or lf) as lev,
         (not ((le >= 2 and le > si) or lf) and (n >= 2 or si >= 1 or con_foto)) as conf from zv
),
serie as (
  select date_trunc('hour', created_at at time zone 'America/Asuncion') as h,
         count(*) as n,
         round(100.0 * avg(luz::int), 1) as luz_pct,
         count(*) filter (where arbol > 0 and coalesce(arbol_ant, 0) = 0) as arb_n,
         count(*) filter (where arbol_ant > 0 and arbol = 0) as arb_l
  from t where created_at > now() - interval '14 days'
  group by 1
),
v as (select * from public.visitas),
vd as (select device_id, count(distinct sesion) as s,
              count(distinct (created_at at time zone 'America/Asuncion')::date) as d
       from v group by 1),
tramos as (
  select to_timestamp(floor(extract(epoch from created_at) / 300) * 300) as tramo,
         count(distinct sesion) as p
  from v where created_at > now() - interval '14 days'
  group by 1
),
uso_h as (
  select date_trunc('hour', tramo at time zone 'America/Asuncion') as h, max(p) as pico
  from tramos group by 1
)
select jsonb_build_object(
  'stats', jsonb_build_object(
     'reportes',    (select count(*) from public.reportes),
     'vecinos',     (select count(distinct device_id) from public.reportes),
     'ultima_hora', (select count(*) from public.reportes where created_at > now() - interval '1 hour'),
     'barrios',     (select count(distinct barrio_id) from public.reportes where barrio_id is not null),
     'puntos',      (select count(*) from public.puntos),
     -- total de la ciudad, igual que el informe en vivo
     'arb_conf',    (select count(*) from zc where conf),
     'recup',       (select jsonb_build_object('perdieron', count(*), 'actualizaron', count(*) filter (where actualizo), 'recuperaron', count(*) filter (where luz)) from rcu)),
  'ventana_h',    12,
  'desde',        (select min(created_at) from public.reportes),
  'vecinos',      (select count(distinct device_id) from public.reportes),
  'reportes',     (select count(*) from public.reportes),
  'actualizaron', (select count(*) from (select 1 from public.reportes group by device_id having count(*) > 1) x),
  'pico_hora',    (select jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n) from serie order by n desc limit 1),
  'activos24',    (select count(*) from ua),
  'luz',          (select round(100.0 * avg(luz::int), 1) from ua),
  'agua',         (select round(100.0 * avg(agua::int), 1) from ua),
  'senal',        (select round(100.0 * avg(senal::int), 1) from ua),
  -- señal por operadora (último reporte de cada vecino en 24 h)
  'operadoras', (select coalesce(jsonb_agg(jsonb_build_object('op', operadora, 'n', n, 'sin', s0, 'va', s1, 'buena', s2) order by n desc), '[]'::jsonb) from (
     select operadora, count(*) as n, count(*) filter (where senal_nivel = 0) as s0,
            count(*) filter (where senal_nivel = 1) as s1, count(*) filter (where senal_nivel = 2) as s2
     from ua where operadora is not null and operadora <> '' group by 1) z),
  -- por ciudad (Asunción + Gran Asunción), último reporte de cada vecino en 24 h
  'ciudades', (select coalesce(jsonb_agg(jsonb_build_object('c', ciudad, 'n', n, 'luz0', l0, 'agua0', a0, 'sen0', s0) order by n desc), '[]'::jsonb) from (
     select case when ua.barrio_id like '00%' then 'Asunción' else bg.ciudad end as ciudad,
            count(*) as n, count(*) filter (where not ua.luz) as l0, count(*) filter (where not ua.agua) as a0,
            count(*) filter (where ua.senal_nivel = 0) as s0
     from ua left join public.barrios_geo bg on bg.id = ua.barrio_id
     where ua.barrio_id is not null group by 1) z where ciudad is not null),
  'luz_volvio',   (select count(*) from t where luz_ant = false and luz = true),
  'recortes',     (select count(*) from t where luz_ant = true and luz = false),
  'arboles', jsonb_build_object(
     'reportados', (select count(*) from t where arbol > 0 and coalesce(arbol_ant, 0) = 0),
     'levantados', (select count(*) from t where arbol_ant > 0 and arbol = 0),
     'vigentes',   (select count(*) from u where arbol > 0),
     'cuadras',    (select count(distinct round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text) from u where arbol > 0),
     -- confirmados, urgentes, por nivel y levantados: mismas reglas que el mapa
     'confirmados', (select count(*) from zc where conf),
     'conf_urg',    (select count(*) from zc where conf and peor >= 3),
     'conf_niv',    (select jsonb_build_object('n1', count(*) filter (where peor = 1), 'n2', count(*) filter (where peor = 2),
                                               'n3', count(*) filter (where peor = 3), 'n4', count(*) filter (where peor = 4)) from zc where conf),
     'lev_votos',   (select count(*) from zc where lev),
     'marcados',    (select count(*) from public.arboles where not levantado),
     'despejados_sin_reporte', (select count(*) from public.arboles a where a.levantado and not exists (select 1 from zonas z where z.zona = a.zona)),
     'n1', (select count(*) from u where arbol = 1),
     'n2', (select count(*) from u where arbol = 2),
     'n3', (select count(*) from u where arbol = 3),
     'n4', (select count(*) from u where arbol = 4),
     'fotos', (select count(*) from public.reportes where foto is not null) + (select count(*) from public.arboles where foto is not null) + (select count(*) from public.arboles_votos where foto is not null)),
  'barrios', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'n', n, 'l', l, 'a', a, 's', s)), '[]'::jsonb) from (
     select barrio_id, count(*) as n, round(100.0 * avg((not luz)::int)) as l, round(100.0 * avg((not agua)::int)) as a, round(100.0 * avg((not senal)::int)) as s
     from ua where barrio_id is not null group by 1 having count(*) >= 3) z),
  -- ranking de barrios: puntos confirmados y cuántos son urgentes
  'barrios_arb', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'v', v, 'u', uu)), '[]'::jsonb) from (
     select barrio_id, count(*) as v, count(*) filter (where peor >= 3) as uu
     from zc where conf and barrio_id is not null group by 1) z),
  'serie', (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n, 'luz', luz_pct, 'an', arb_n, 'al', arb_l) order by h), '[]'::jsonb) from serie),
  'uso', jsonb_build_object(
     'desde',      (select min(created_at) from v),
     'personas',   (select count(*) from vd),
     'nuevas',     (select count(distinct device_id) from v where nuevo),
     'volvieron',  (select count(*) from vd where s >= 2),
     'otro_dia',   (select count(*) from vd where d >= 2),
     'visitas',    (select coalesce(sum(s), 0) from vd),
     'reportaron', (select count(*) from vd where device_id in (select device_id from public.reportes)),
     'ahora',      (select count(distinct sesion) from v where created_at > now() - interval '5 minutes'),
     'p24',        (select count(distinct device_id) from v where created_at > now() - interval '24 hours'),
     'pico',       (select jsonb_build_object('n', p, 't', to_char(tramo at time zone 'America/Asuncion', 'YYYY-MM-DD"T"HH24:MI')) from tramos order by p desc limit 1),
     'serie',      (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'p', pico) order by h), '[]'::jsonb) from uso_h))
);
$$;
revoke all on function public.informe_calcular() from public, anon, authenticated;

commit;

select public.arboles_refrescar();
select public.informe_refrescar();
-- cuántos árboles se recuperaron (total y de las últimas 48 h, que son los que se ven en el mapa)
select count(*) as recuperados, count(*) filter (where created_at > now() - interval '48 hours') as visibles_en_el_mapa
from public.arboles a where exists (select 1 from public.reportes r where r.device_id = a.device_id and r.created_at = a.created_at);
select cron.schedule('arboles-48h', '*/2 * * * *', 'select public.arboles_refrescar()');


-- ================= Actualización 18 · Árboles más livianos =================
-- PARCHE 18 · Árboles más livianos para el celular (v2.4.1)
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez. Requiere el parche 17.
--   · La copia de árboles de 48 h pasa a filas cortas (la mitad de datos para el celular).
--   · Los árboles marcados aparte se leen directo de su tabla (son pocos), así que la copia grande
--     se pide cada 15 minutos en vez de cada 3.
-- La versión anterior del mapa (arboles_mapa) sigue funcionando mientras se actualizan los celulares.

begin;

create or replace function public.arboles_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
with u as (
  select distinct on (device_id) device_id, lat, lng, arbol_lat, arbol_lng, arbol, foto, created_at, barrio_id
  from public.reportes where created_at > now() - interval '48 hours'
  order by device_id, created_at desc
)
select jsonb_build_object(
  -- formato de la v2.4: [device_id, lat, lng, arbol_lat, arbol_lng, nivel, foto, epoch, barrio_id]
  'r', coalesce((select jsonb_agg(jsonb_build_array(device_id, lat, lng, arbol_lat, arbol_lng, arbol, foto, extract(epoch from created_at)::bigint, barrio_id))
         from u where arbol > 0), '[]'::jsonb),
  -- formato corto (v2.4.1): [8 primeros caracteres del celular (o el id entero si es corto), lat, lng, exacta 1/0, nivel, foto, epoch, barrio_id]
  'c', coalesce((select jsonb_agg(jsonb_build_array(case when length(device_id) > 12 then left(device_id, 8) else device_id end, round(coalesce(arbol_lat, lat)::numeric, 4), round(coalesce(arbol_lng, lng)::numeric, 4),
                  (arbol_lat is not null)::int, arbol, foto, extract(epoch from created_at)::bigint, barrio_id))
         from u where arbol > 0), '[]'::jsonb),
  'm', coalesce((select jsonb_agg(jsonb_build_array(id, device_id, lat, lng, nivel, levantado, foto, extract(epoch from created_at)::bigint, barrio_id) order by id)
         from public.arboles where created_at > now() - interval '48 hours'), '[]'::jsonb),
  't', extract(epoch from now())::bigint);
$$;
revoke all on function public.arboles_calcular() from public, anon, authenticated;

-- v2.4 (mientras queden celulares con la versión anterior)
create or replace function public.arboles_mapa() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce((select datos - 'c' from public.arboles_cache where id = 1), '{"r":[],"m":[]}'::jsonb);
$$;
-- v2.4.1: solo las filas cortas de los reportes
create or replace function public.arboles_mapa2() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce((select jsonb_build_object('c', datos->'c', 't', datos->'t') from public.arboles_cache where id = 1), '{"c":[]}'::jsonb);
$$;
revoke all on function public.arboles_mapa(), public.arboles_mapa2() from public;
grant execute on function public.arboles_mapa(), public.arboles_mapa2() to anon, authenticated;

commit;

select public.arboles_refrescar();


-- ================= Actualización 19 · Árboles: el estado es el del último reporte =================
-- PARCHE 19 · Árboles: el estado es el del último reporte (v2.4.4)
-- Supabase → SQL Editor → pegar todo → Run. Se puede correr más de una vez. Requiere el parche 18.
--   · Se puede volver a marcar el mismo árbol si cambió su estado (por ejemplo, de "corta el paso" a "ocupa un carril").
--     Sigue bloqueado repetir el mismo estado en el mismo lugar dentro de 6 h.
--   · El informe toma el estado del reporte más reciente de cada árbol, no el más grave que alguien marcó.
--   · Nueva cifra: actualizaciones con mejora (volvió la luz, el agua o la señal), para el informe.

begin;

create or replace function public.arboles_antes_de_insertar() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  new.created_at := now();
  new.lat := round(new.lat::numeric, 5); new.lng := round(new.lng::numeric, 5);
  if (select count(*) from public.arboles where device_id = new.device_id and created_at > now() - interval '1 minute') >= 6 then
    raise exception 'Esperá un minuto antes de seguir marcando' using errcode = 'P0001';
  end if;
  if (select count(*) from public.arboles where device_id = new.device_id and created_at > now() - interval '1 hour') >= 120 then
    raise exception 'Llegaste al máximo de árboles por hora' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.arboles where device_id = new.device_id and levantado = new.levantado and nivel is not distinct from new.nivel
             and zona = round(new.lat::numeric, 3)::text || ',' || round(new.lng::numeric, 3)::text
             and created_at > now() - interval '6 hours') then
    raise exception 'Ya marcaste un árbol en este lugar hace poco' using errcode = 'P0001';
  end if;
  select id into new.barrio_id from public.barrios_geo
    where ST_Intersects(geom, ST_SetSRID(ST_MakePoint(new.lng, new.lat), 4326)) limit 1;
  return new;
end $$;
create or replace function public.informe_calcular() returns jsonb
language sql stable security definer set search_path = public as $$
with t as (
  select device_id, created_at, luz, arbol,
         lag(luz)   over w as luz_ant,
         lag(arbol) over w as arbol_ant
  from public.reportes
  window w as (partition by device_id order by created_at)
),
u as (select distinct on (device_id) * from public.reportes order by device_id, created_at desc),
ua as (select * from u where created_at > now() - interval '12 hours'),
-- recuperación: vecinos que alguna vez reportaron sin luz y su último reporte dice que volvió
rc as (select device_id, min(created_at) filter (where not luz) as primer_corte from public.reportes group by 1),
rcu as (select u.luz, u.created_at > rc.primer_corte as actualizo from rc join u using (device_id) where rc.primer_corte is not null),
-- árboles por zona de ~100 m, con las confirmaciones de otros vecinos posteriores al último reporte
-- árboles (parche 17): los del reporte de cada vecino + los marcados aparte (tabla arboles), por zona de ~100 m
ta as (
  select device_id, coalesce(arbol_lat, lat) as la, coalesce(arbol_lng, lng) as ln, arbol as nivel, foto, created_at, barrio_id from u where arbol > 0
  union all
  select device_id, lat, lng, nivel, foto, created_at, barrio_id from public.arboles where not levantado
),
zonas as (
  select round(la::numeric, 3)::text || ',' || round(ln::numeric, 3)::text as zona,
         count(distinct device_id) as n, (array_agg(nivel order by created_at desc))[1] as peor, max(created_at) as ult, min(barrio_id) as barrio_id,
         bool_or(foto is not null) as con_foto
  from ta group by 1
),
zv as (
  select z.*,
    (select count(distinct v.device_id) from public.arboles_votos v where v.zona = z.zona and v.sigue and v.created_at > z.ult) as si,
    (select count(distinct v.device_id) from public.arboles_votos v where v.zona = z.zona and not v.sigue and v.created_at > z.ult) as le,
    -- "ya lo despejamos" con foto del después, o marcado como ya despejado: alcanza una sola persona
    (exists (select 1 from public.arboles_votos v where v.zona = z.zona and not v.sigue and v.foto is not null and v.created_at > z.ult)
     or exists (select 1 from public.arboles a where a.zona = z.zona and a.levantado and a.created_at > z.ult)) as lf
  from zonas z
),
zc as (  -- levantado: 2 vecinos lo dan por levantado, o 1 con foto · confirmado: 2 vecinos, reporte + "sigue ahí", o reporte con foto
  select *, ((le >= 2 and le > si) or lf) as lev,
         (not ((le >= 2 and le > si) or lf) and (n >= 2 or si >= 1 or con_foto)) as conf from zv
),
serie as (
  select date_trunc('hour', created_at at time zone 'America/Asuncion') as h,
         count(*) as n,
         round(100.0 * avg(luz::int), 1) as luz_pct,
         count(*) filter (where arbol > 0 and coalesce(arbol_ant, 0) = 0) as arb_n,
         count(*) filter (where arbol_ant > 0 and arbol = 0) as arb_l
  from t where created_at > now() - interval '14 days'
  group by 1
),
v as (select * from public.visitas),
vd as (select device_id, count(distinct sesion) as s,
              count(distinct (created_at at time zone 'America/Asuncion')::date) as d
       from v group by 1),
tramos as (
  select to_timestamp(floor(extract(epoch from created_at) / 300) * 300) as tramo,
         count(distinct sesion) as p
  from v where created_at > now() - interval '14 days'
  group by 1
),
uso_h as (
  select date_trunc('hour', tramo at time zone 'America/Asuncion') as h, max(p) as pico
  from tramos group by 1
)
select jsonb_build_object(
  'stats', jsonb_build_object(
     'reportes',    (select count(*) from public.reportes),
     'vecinos',     (select count(distinct device_id) from public.reportes),
     'ultima_hora', (select count(*) from public.reportes where created_at > now() - interval '1 hour'),
     'barrios',     (select count(distinct barrio_id) from public.reportes where barrio_id is not null),
     'puntos',      (select count(*) from public.puntos),
     -- total de la ciudad, igual que el informe en vivo
     'arb_conf',    (select count(*) from zc where conf),
     'recup',       (select jsonb_build_object('perdieron', count(*), 'actualizaron', count(*) filter (where actualizo), 'recuperaron', count(*) filter (where luz)) from rcu)),
  'ventana_h',    12,
  'desde',        (select min(created_at) from public.reportes),
  'vecinos',      (select count(distinct device_id) from public.reportes),
  'reportes',     (select count(*) from public.reportes),
  'actualizaron', (select count(*) from (select 1 from public.reportes group by device_id having count(*) > 1) x),
  'pico_hora',    (select jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n) from serie order by n desc limit 1),
  'activos24',    (select count(*) from ua),
  'luz',          (select round(100.0 * avg(luz::int), 1) from ua),
  'agua',         (select round(100.0 * avg(agua::int), 1) from ua),
  'senal',        (select round(100.0 * avg(senal::int), 1) from ua),
  -- señal por operadora (último reporte de cada vecino en 24 h)
  'operadoras', (select coalesce(jsonb_agg(jsonb_build_object('op', operadora, 'n', n, 'sin', s0, 'va', s1, 'buena', s2) order by n desc), '[]'::jsonb) from (
     select operadora, count(*) as n, count(*) filter (where senal_nivel = 0) as s0,
            count(*) filter (where senal_nivel = 1) as s1, count(*) filter (where senal_nivel = 2) as s2
     from ua where operadora is not null and operadora <> '' group by 1) z),
  -- por ciudad (Asunción + Gran Asunción), último reporte de cada vecino en 24 h
  'ciudades', (select coalesce(jsonb_agg(jsonb_build_object('c', ciudad, 'n', n, 'luz0', l0, 'agua0', a0, 'sen0', s0) order by n desc), '[]'::jsonb) from (
     select case when ua.barrio_id like '00%' then 'Asunción' else bg.ciudad end as ciudad,
            count(*) as n, count(*) filter (where not ua.luz) as l0, count(*) filter (where not ua.agua) as a0,
            count(*) filter (where ua.senal_nivel = 0) as s0
     from ua left join public.barrios_geo bg on bg.id = ua.barrio_id
     where ua.barrio_id is not null group by 1) z where ciudad is not null),
  'luz_volvio',   (select count(*) from t where luz_ant = false and luz = true),
  'recortes',     (select count(*) from t where luz_ant = true and luz = false),
  'arboles', jsonb_build_object(
     'reportados', (select count(*) from t where arbol > 0 and coalesce(arbol_ant, 0) = 0),
     'levantados', (select count(*) from t where arbol_ant > 0 and arbol = 0),
     'vigentes',   (select count(*) from u where arbol > 0),
     'cuadras',    (select count(distinct round(coalesce(arbol_lat, lat)::numeric, 3)::text || ',' || round(coalesce(arbol_lng, lng)::numeric, 3)::text) from u where arbol > 0),
     -- confirmados, urgentes, por nivel y levantados: mismas reglas que el mapa
     'confirmados', (select count(*) from zc where conf),
     'conf_urg',    (select count(*) from zc where conf and peor >= 3),
     'conf_niv',    (select jsonb_build_object('n1', count(*) filter (where peor = 1), 'n2', count(*) filter (where peor = 2),
                                               'n3', count(*) filter (where peor = 3), 'n4', count(*) filter (where peor = 4)) from zc where conf),
     'lev_votos',   (select count(*) from zc where lev),
     'marcados',    (select count(*) from public.arboles where not levantado),
     'despejados_sin_reporte', (select count(*) from public.arboles a where a.levantado and not exists (select 1 from zonas z where z.zona = a.zona)),
     'n1', (select count(*) from u where arbol = 1),
     'n2', (select count(*) from u where arbol = 2),
     'n3', (select count(*) from u where arbol = 3),
     'n4', (select count(*) from u where arbol = 4),
     'fotos', (select count(*) from public.reportes where foto is not null) + (select count(*) from public.arboles where foto is not null) + (select count(*) from public.arboles_votos where foto is not null)),
  'barrios', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'n', n, 'l', l, 'a', a, 's', s)), '[]'::jsonb) from (
     select barrio_id, count(*) as n, round(100.0 * avg((not luz)::int)) as l, round(100.0 * avg((not agua)::int)) as a, round(100.0 * avg((not senal)::int)) as s
     from ua where barrio_id is not null group by 1 having count(*) >= 3) z),
  -- ranking de barrios: puntos confirmados y cuántos son urgentes
  'barrios_arb', (select coalesce(jsonb_agg(jsonb_build_object('id', barrio_id, 'v', v, 'u', uu)), '[]'::jsonb) from (
     select barrio_id, count(*) as v, count(*) filter (where peor >= 3) as uu
     from zc where conf and barrio_id is not null group by 1) z),
  'serie', (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'n', n, 'luz', luz_pct, 'an', arb_n, 'al', arb_l) order by h), '[]'::jsonb) from serie),
  'uso', jsonb_build_object(
     'desde',      (select min(created_at) from v),
     'personas',   (select count(*) from vd),
     'nuevas',     (select count(distinct device_id) from v where nuevo),
     'volvieron',  (select count(*) from vd where s >= 2),
     'otro_dia',   (select count(*) from vd where d >= 2),
     'visitas',    (select coalesce(sum(s), 0) from vd),
     'reportaron', (select count(*) from vd where device_id in (select device_id from public.reportes)),
     'ahora',      (select count(distinct sesion) from v where created_at > now() - interval '5 minutes'),
     'p24',        (select count(distinct device_id) from v where created_at > now() - interval '24 hours'),
     'pico',       (select jsonb_build_object('n', p, 't', to_char(tramo at time zone 'America/Asuncion', 'YYYY-MM-DD"T"HH24:MI')) from tramos order by p desc limit 1),
     'serie',      (select coalesce(jsonb_agg(jsonb_build_object('h', to_char(h, 'YYYY-MM-DD"T"HH24:00'), 'p', pico) order by h), '[]'::jsonb) from uso_h))
);
$$;
revoke all on function public.informe_calcular() from public, anon, authenticated;

create or replace function public.panel_tecnico() returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  with t as (
    select luz, agua, senal, arbol,
           lag(luz) over w as luz_a, lag(agua) over w as agua_a, lag(senal) over w as senal_a, lag(arbol) over w as arbol_a,
           row_number() over w as nro
    from public.reportes window w as (partition by device_id order by created_at)
  ), upd as (select * from t where nro > 1)
  select jsonb_build_object(
    'act_total',  (select count(*) from upd),
    'act_igual',  (select count(*) from upd where luz = luz_a and agua = agua_a and senal = senal_a and arbol is not distinct from arbol_a),
    'act_arbol',  (select count(*) from upd where luz = luz_a and agua = agua_a and senal = senal_a and arbol is distinct from arbol_a),
    'act_cambio', (select count(*) from upd where luz <> luz_a or agua <> agua_a or senal <> senal_a),
    -- mejoras: le volvió la luz, el agua o la señal, y nada empeoró en ese mismo reporte
    'act_mejora', (select count(*) from upd where (luz > luz_a or agua > agua_a or senal > senal_a) and not (luz < luz_a or agua < agua_a or senal < senal_a)),
    'sin_barrio', (select count(*) from (select distinct on (device_id) barrio_id from public.reportes order by device_id, created_at desc) z where barrio_id is null),
    'db_tamano',  pg_size_pretty(pg_database_size(current_database())),
    'tablas',     (select jsonb_agg(jsonb_build_object('t', relname, 'filas', n_live_tup, 'tam', pg_size_pretty(pg_total_relation_size(relid))) order by pg_total_relation_size(relid) desc) from pg_stat_user_tables where schemaname = 'public'),
    'cron_ok',    (select count(*) from cron.job_run_details where status = 'succeeded' and start_time > now() - interval '24 hours'),
    'cron_error', (select count(*) from cron.job_run_details where status = 'failed' and start_time > now() - interval '24 hours'),
    'conexiones', (select count(*) from pg_stat_activity where datname = current_database())
  );
$$;
revoke all on function public.panel_tecnico() from public, anon, authenticated;
-- que el informe vea la cifra nueva enseguida (el panel guarda una copia)
update public.panel_cache set actualizado = now() - interval '1 hour' where id = 1;

commit;

select public.informe_refrescar();

-- ================= Actualización · foto en los puntos de ayuda =================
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


-- ================= Actualización · foto del agua en el reporte de inundación =================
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


-- ================= Actualización · Peligro en la calle (tipo de peligro) =================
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

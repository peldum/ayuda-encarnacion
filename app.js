(() => {
"use strict";
const C = window.CONFIG || {};
const MIN = C.MIN_REPORTES || 3;
const OPS = C.OPERADORAS || ["Tigo", "Personal", "Claro"];
const OPC = C.OPERADORA_COLOR || {};
const ARBOL_ON = C.PREGUNTA_ARBOL !== false;
const FOTO_ON = ARBOL_ON && C.FOTOS_ARBOL === true;
const UBIC_ON = ARBOL_ON && C.UBICACION_ARBOL === true;
let FOTO_AGUA_ON = C.FOTOS_AGUA === true;
const RCOLS0 = "device_id,lat,lng,barrio_id,luz,agua,senal,senal_nivel,operadora,sin_luz_desde,recorte,inundacion," + (ARBOL_ON ? "arbol," : "") + (FOTO_ON ? "foto," : "") + (UBIC_ON ? "arbol_lat,arbol_lng," : "") + "created_at";
// árbol caído: 0 no hay · 1 en la vereda · 2 ocupa un carril · 3 corta todo el paso · 4 sobre cables
const ARB = ["No hay", "En la vereda o paseo central", "Ocupa un carril", "Corta todo el paso", "Sobre cables"];
// tipos de peligro en la calle (tabla «arboles», columna «tipo»; vacío = árbol caído, así siguen los reportes viejos)
const PEL = { arbol: { t: "Árbol caído", i: "🌳" }, cable: { t: "Cable caído", i: "⚡" }, desborde: { t: "Arroyo o río desbordado", i: "🌊" },
  inundada: { t: "Calle inundada", i: "💧" }, pozo: { t: "Pozo o socavón", i: "🕳️" }, otro: { t: "Otro peligro", i: "⚠️" } };
const tipoDe = (p) => (p && PEL[p.tipo] ? p.tipo : "arbol");
let PEL_ON = true;   // se apaga solo si la base todavía no tiene la columna «tipo»
const ARB_COL = ["#9aa3ad", "#1f9d55", "#f0b400", "#d7263d", "#7b2cbf"];   // sobre cables: violeta (peligro eléctrico, otro tipo de trabajo que una calle cortada)
const opDot = (o) => `<i class="od" style="background:${OPC[o] || "#888"}"></i>`;
const DEMO = !(C.SUPABASE_URL && C.SUPABASE_ANON_KEY);
const BBOX = { s: -27.50, n: -27.10, w: -56.06, e: -55.62 }; // distritos de Encarnación y Cambyretá
const COL = { ok: "#1f9d55", mid: "#f0b400", bad: "#d7263d", nd: "#9aa3ad" };
const $ = (s) => document.querySelector(s);
const $$ = (s) => [...document.querySelectorAll(s)];
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const pct = (x) => Math.round(x * 100) + "%";
const lvl = (r) => (r.senal_nivel != null ? r.senal_nivel : r.senal ? 2 : 0); // 0 sin · 1 va y viene · 2 buena
const LVL = ["sin señal", "va y viene", "buena"];
// inundación: 0 no hay agua · 1 agua en la calle · 2 agua dentro de la casa
const inu = (r) => +r.inundacion || 0;
const INU = ["sin agua en la calle", "agua en la calle", "agua dentro de la casa"];
const CORTE = C.CORTE_INICIO ? new Date(C.CORTE_INICIO) : null;
const DESDE = [
  { k: "corte", t: "Desde el corte general" + (C.CORTE_ETIQUETA ? " (" + C.CORTE_ETIQUETA + ")" : ""), h: () => (CORTE ? (Date.now() - CORTE) / 3.6e6 : null) },
  { k: "recorte", t: "Volvió y se cortó otra vez" }
];
const hoursSince = (iso) => (Date.now() - new Date(iso).getTime()) / 3.6e6;
const ls = {
  get(k, d) { try { const v = localStorage.getItem(k); return v == null ? d : JSON.parse(v); } catch { return d; } },
  set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); return true; } catch { return false; } }
};
function ago(iso) {
  const m = Math.max(0, Math.round((Date.now() - new Date(iso).getTime()) / 60000));
  if (m < 1) return "recién";
  if (m < 60) return "hace " + m + " min";
  const h = Math.floor(m / 60);
  return "hace " + h + " h" + (m % 60 && h < 6 ? " " + (m % 60) + " min" : "");
}

/* ---------- identidad del dispositivo (anónima) ---------- */
let deviceId = ls.get("sb_device", null);
const PRIMERA_VISITA = !deviceId;
if (!deviceId) {
  deviceId = (crypto.randomUUID ? crypto.randomUUID() : Date.now().toString(36) + Math.random().toString(36).slice(2));
  ls.set("sb_device", deviceId);
}

/* ---------- barrios + punto en polígono ---------- */
const FEATS = (window.BARRIOS && window.BARRIOS.features) || [];
const BY_ID = {};
for (const f of FEATS) {
  const polys = f.geometry.type === "Polygon" ? [f.geometry.coordinates] : f.geometry.coordinates;
  let w = 180, e = -180, s = 90, n = -90;
  for (const p of polys) for (const ring of p) for (const [x, y] of ring) { if (x < w) w = x; if (x > e) e = x; if (y < s) s = y; if (y > n) n = y; }
  f._polys = polys; f._bb = [w, s, e, n];
  BY_ID[f.properties.id] = f;
}
// "San Vicente · Lambaré" (Encarnación sin sufijo)
const nomB = (f) => f ? f.properties.nombre + (f.properties.ciudad && f.properties.ciudad !== "Encarnación" && !f.properties.nombre.startsWith(f.properties.ciudad) ? " · " + f.properties.ciudad : "") : "";
function inRing(x, y, r) {
  let inside = false;
  for (let i = 0, j = r.length - 1; i < r.length; j = i++) {
    const [xi, yi] = r[i], [xj, yj] = r[j];
    if ((yi > y) !== (yj > y) && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}
// índice por zonas de ~1 km: cada punto solo se prueba contra los barrios cercanos
const GRID = {}, GK = (x, y) => Math.floor(x * 100) + "," + Math.floor(y * 100);
for (const f of FEATS) {
  const [w, s, e, n] = f._bb;
  for (let x = Math.floor(w * 100); x <= Math.floor(e * 100); x++)
    for (let y = Math.floor(s * 100); y <= Math.floor(n * 100); y++) (GRID[x + "," + y] || (GRID[x + "," + y] = [])).push(f);
}
function barrioAt(lat, lng) {
  for (const f of GRID[GK(lng, lat)] || []) {
    const [w, s, e, n] = f._bb;
    if (lng < w || lng > e || lat < s || lat > n) continue;
    for (const p of f._polys) {
      if (inRing(lng, lat, p[0]) && !p.slice(1).some((h) => inRing(lng, lat, h))) return f;
    }
  }
  return null;
}

/* ---------- almacenamiento: Supabase o modo prueba ---------- */
const reports = new Map(); // device_id -> último reporte
function upsert(r) {
  // Convertir la fecha una vez al recibir el reporte, no en cada filtro y repintado.
  r._ts = Date.parse(r.created_at);
  const cur = reports.get(r.device_id);
  if (!Number.isFinite(r._ts) || (cur && r._ts < cur._ts)) return;
  // reportes guardados sin barrio (de fuera de Encarnación, antes de sumar el Encarnación): se ubican acá
  if (!r.barrio_id && r.lat != null) { const f = barrioAt(r.lat, r.lng); if (f) r.barrio_id = f.properties.id; }
  reports.set(r.device_id, r);
  ARB_VER++;
}

/* ---------- cambios de estado (progreso) ---------- */
let CAMBIOS = []; // {created_at, barrio_id, servicio, cambio}
function diffCambios(a, b) {
  if (!a || !b || new Date(b.created_at) <= new Date(a.created_at)) return [];
  const out = [], base = { created_at: b.created_at, barrio_id: b.barrio_id };
  if (a.luz !== b.luz) out.push({ ...base, servicio: "luz", cambio: b.luz ? "volvio" : "se_corto" });
  if (a.agua !== b.agua) out.push({ ...base, servicio: "agua", cambio: b.agua ? "volvio" : "se_corto" });
  const la = lvl(a), lb = lvl(b);
  if (la !== lb) out.push({ ...base, servicio: "senal", cambio: lb > la ? "mejoro" : "empeoro" });
  if (a.arbol > 0 && b.arbol === 0) out.push({ ...base, servicio: "arbol", cambio: "levantado" });
  return out;
}
function computeCambios(rows) {
  const by = {};
  for (const r of rows) (by[r.device_id] = by[r.device_id] || []).push(r);
  const out = [];
  for (const k in by) { const l = by[k].sort((x, y) => (x.created_at < y.created_at ? -1 : 1)); for (let i = 1; i < l.length; i++) out.push(...diffCambios(l[i - 1], l[i])); }
  return out;
}
function trackChange(prev, next) { const d = diffCambios(prev, next); if (d.length) CAMBIOS.push(...d); }
let cambiosAt = 0, cambiosBusy = false;
async function loadCambios(force) {
  if (cambiosBusy || (!force && Date.now() - cambiosAt < 5 * 60000)) return;
  cambiosBusy = true;
  try { CAMBIOS = (await store.loadCambios()) || []; cambiosAt = Date.now(); renderList(); } catch (e) { console.error(e); }
  finally { cambiosBusy = false; }
}

const Demo = {
  key: "sb_demo_reports",
  all() { return ls.get(this.key, []); },
  async load() { return this.all(); },
  async insert(r) {
    const list = this.all();
    const last = list.filter((x) => x.device_id === r.device_id).pop();
    if (last && Date.now() - new Date(last.created_at) < 60000) throw new Error("Esperá un minuto antes de volver a reportar.");
    const row = { ...r, created_at: new Date().toISOString() };
    list.push(row); ls.set(this.key, list); return row;
  },
  subscribe() { setStatus(true); },
  pk: "sb_demo_puntos", vk: "sb_demo_votos",
  async loadPuntos() { return { puntos: ls.get(this.pk, []), votos: ls.get(this.vk, []) }; },
  async insertPunto(p) { const row = { ...p, id: Date.now(), created_at: new Date().toISOString() }; ls.set(this.pk, [...ls.get(this.pk, []), row]); return row; },
  async insertVoto(v) { const row = { ...v, id: Date.now(), created_at: new Date().toISOString() }; ls.set(this.vk, [...ls.get(this.vk, []), row]); return row; },
  async loadVotosArb() { return ls.get("sb_demo_arbv", []); },
  // árboles marcados aparte (parche 17) y copia de 48 h, armada acá con los datos locales
  async loadArbR() {
    const cut = Date.now() - 48 * 3600e3, last = new Map();
    for (const r of this.all()) { const t = Date.parse(r.created_at); if (t < cut) continue; const c = last.get(r.device_id); if (!c || t > Date.parse(c.created_at)) last.set(r.device_id, r); }
    return [...last.values()].filter((r) => r.arbol > 0).map(arbDeReporte);
  },
  async loadArbM() { const cut = Date.now() - 48 * 3600e3; return ls.get("sb_demo_arb", []).filter((m) => Date.parse(m.created_at) >= cut).map(arbDeMarca); },
  async insertArbol(a) {
    const f = barrioAt(a.lat, a.lng), list = ls.get("sb_demo_arb", []);
    const row = { ...a, nivel: a.levantado ? null : a.nivel, id: Date.now(), created_at: new Date().toISOString(), barrio_id: f ? f.properties.id : null };
    ls.set("sb_demo_arb", [...list, row]); return row;
  },
  async insertVotoArb(v) { const row = { ...v, created_at: new Date().toISOString() }; ls.set("sb_demo_arbv", [...ls.get("sb_demo_arbv", []), row]); return row; },
  async loadCambios() { return computeCambios(this.all()); },
  async stats() {
    const all = this.all(), h = Date.now() - 3600e3;
    const dev = new Map(); for (const r of all.slice().sort((a, b) => (a.created_at < b.created_at ? -1 : 1))) { const d = dev.get(r.device_id) || {}; if (!r.luz && !d.corte) d.corte = r.created_at; d.last = r; dev.set(r.device_id, d); }
    const per = [...dev.values()].filter((d) => d.corte);
    const recup = { perdieron: per.length, actualizaron: per.filter((d) => d.last.created_at > d.corte).length, recuperaron: per.filter((d) => d.last.luz).length };
    return { reportes: all.length, vecinos: dev.size, ultima_hora: all.filter((r) => new Date(r.created_at) > h).length, puntos: ls.get(this.pk, []).length, recup };
  }
};

let sb = null, statsRapidas = true, cambiosRapidos = true, votosArbOff = false;
const Supa = {
  async load() {
    const h = Math.max(3, view.hours); loadedH = h;
    const since = new Date(Date.now() - h * 3600e3).toISOString();
    // directo a la tabla (índice por fecha): mucho más liviano para la base que la vista "ultimos",
    // que se recalculaba entera en cada tanda. Acá se queda el último reporte de cada vecino.
    const out = [], visto = new Set();
    for (let from = 0; from < 80000; from += 1000) {
      const { data, error } = await sb.from("reportes").select(FOTO_AGUA_ON ? RCOLS0.replace("created_at", "foto_agua,created_at") : RCOLS0)
        .gte("created_at", since).order("created_at", { ascending: false }).range(from, from + 999);
      if (error && FOTO_AGUA_ON && (error.code === "42703" || /foto_agua/.test(error.message || ""))) { FOTO_AGUA_ON = false; from -= 1000; continue; }   // base sin la actualización
      if (error) throw error;
      for (const r of data) if (!visto.has(r.device_id)) { visto.add(r.device_id); out.push(r); }
      if (data.length < 1000) break;
    }
    return out;
  },
  async insert(r) {
    let error, status;
    try { ({ error, status } = await sb.from("reportes").insert(r)); }
    catch (x) { throw Object.assign(new Error("Sin conexión"), { offline: true }); }
    if (error && "foto_agua" in r && (error.code === "42703" || error.code === "PGRST204" || /foto_agua/.test(error.message || ""))) {
      const { foto_agua, ...sin } = r; r = sin; FOTO_AGUA_ON = false;
      try { ({ error, status } = await sb.from("reportes").insert(r)); }
      catch (x) { throw Object.assign(new Error("Sin conexión"), { offline: true }); }
    }
    if (error && error.code === "23514" && r.barrio_id && !/^00/.test(r.barrio_id)) {   // base sin el parche 11: se guarda sin barrio
      try { ({ error, status } = await sb.from("reportes").insert({ ...r, barrio_id: null })); } catch (x) { throw Object.assign(new Error("Sin conexión"), { offline: true }); }
    }
    if (!error) return { ...r, created_at: new Date().toISOString() };
    const msg = error.message || "";
    if (/minut/i.test(msg)) throw Object.assign(new Error("Ya reportaste hace poco."), { cooldown: true });
    // sin conexión, base caída o saturada (5xx, timeout): se guarda y se reintenta solo
    if (!navigator.onLine || !status || status >= 500 || status === 408 || status === 429 || /fetch|network|Failed|timeout|upstream/i.test(msg))
      throw Object.assign(new Error("Sin conexión"), { offline: true });
    console.error("insert", status, error);
    throw new Error("No se pudo enviar (código " + (error.code || status) + "). Probá de nuevo en un rato.");
  },
  subscribe() {
    sb.channel("reportes-live")
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "reportes" }, (p) => {
        if (STATS) { STATS.reportes++; STATS.ultima_hora++; }
        trackChange(reports.get(p.new.device_id), p.new);
        upsert(p.new); scheduleRender();
      })
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "puntos" }, (p) => { if (!AYUDA_ON) return; addPunto(p.new); if (STATS) STATS.puntos++; renderAyuda(); })
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "puntos_votos" }, (p) => { if (!AYUDA_ON) return; addVoto(p.new); renderAyuda(); })
      .subscribe((st) => setStatus(st === "SUBSCRIBED"));
  },
  async loadPuntos() {
    const since = new Date(Date.now() - 30 * 86400e3).toISOString(), vs = new Date(Date.now() - 8 * 86400e3).toISOString();   // confirmaciones de los últimos 8 días (los puntos duran 7 sin confirmar)
    const [a, b] = await Promise.all([
      sb.from("puntos").select("*").gte("created_at", since).order("created_at", { ascending: false }).limit(3000),
      sb.from("puntos_votos").select("punto_id,device_id,activo,created_at").gte("created_at", vs).order("created_at", { ascending: false }).limit(10000)
    ]);
    if (a.error) throw a.error; if (b.error) throw b.error;
    return { puntos: a.data, votos: b.data };
  },
  async insertPunto(p) {
    let { data, error } = await sb.from("puntos").insert(p).select().single();
    if (error && "foto" in p && (error.code === "42703" || error.code === "PGRST204" || /foto/i.test(error.message || ""))) { const { foto, ...sin } = p; p = sin; ({ data, error } = await sb.from("puntos").insert(p).select().single()); }
    if (error && error.code === "23514" && p.barrio_id && !/^00/.test(p.barrio_id)) ({ data, error } = await sb.from("puntos").insert({ ...p, barrio_id: null }).select().single());
    if (error) throw new Error(/minut/i.test(error.message) ? "Ya cargaste un punto hace poco. Esperá unos minutos." : "No se pudo publicar. Revisá tu conexión e intentá de nuevo.");
    return data;
  },
  // confirmaciones de árboles: "sigue ahí" / "ya lo levantaron" (idea de @oscarnortiz, PR #6)
  async loadVotosArb() {
    if (votosArbOff) return [];
    const since = new Date(Date.now() - 48 * 3600e3).toISOString();
    const out = [];
    for (let from = 0; from < 20000; from += 1000) {
      const { data, error } = await sb.from("arboles_votos").select(votosFoto ? "zona,sigue,device_id,created_at,foto" : "zona,sigue,device_id,created_at")
        .gte("created_at", since).order("created_at", { ascending: false }).range(from, from + 999);
      if (error) {
        if (error.code === "42P01" || error.code === "PGRST205") { votosArbOff = true; return []; }
        if (votosFoto && error.code === "42703") { votosFoto = false; from -= 1000; continue; }   // base sin el parche 17
        throw error;
      }
      out.push(...data);
      if (data.length < 1000) break;
    }
    return out;
  },
  // reportes con árbol de 48 h: copia que arma la base cada 2 min (parche 18: filas cortas; si no está, formato de la v2.4)
  async loadArbR() {
    const iso = (t) => new Date(t * 1000).toISOString();
    let { data, error } = await sb.rpc("arboles_mapa2");
    if (!error) return (data.c || []).map(([dev, la, ln, ex, nivel, foto, t, barrio_id]) => ({ dev, la, ln, ex: !!ex, nivel, foto, created_at: iso(t), barrio_id }));
    ({ data, error } = await sb.rpc("arboles_mapa"));
    if (error) { if (error.code === "PGRST202" || error.code === "42883") arb48Off = true; throw error; }
    return (data.r || []).map(([device_id, lat, lng, arbol_lat, arbol_lng, arbol, foto, t, barrio_id]) => arbDeReporte({ device_id, lat, lng, arbol_lat, arbol_lng, arbol, foto, created_at: iso(t), barrio_id }));
  },
  // árboles marcados aparte: son pocos, se leen directo de la tabla
  async loadArbM() {
    const since = new Date(Date.now() - 48 * 3600e3).toISOString();
    let { data, error } = await sb.from("arboles").select("id,device_id,lat,lng,nivel,levantado,foto,created_at,barrio_id" + (PEL_ON ? ",tipo" : "")).gte("created_at", since).order("id").limit(10000);
    if (error && PEL_ON && (error.code === "42703" || /tipo/.test(error.message || ""))) { PEL_ON = false; ({ data, error } = await sb.from("arboles").select("id,device_id,lat,lng,nivel,levantado,foto,created_at,barrio_id").gte("created_at", since).order("id").limit(10000)); }
    if (error) { if (error.code === "42P01" || error.code === "PGRST205") return []; throw error; }
    return data.map(arbDeMarca);
  },
  async insertArbol(a) {
    let data, error;
    try { ({ data, error } = await sb.from("arboles").insert(a).select("id,created_at,barrio_id").single()); }
    catch (x) { throw Object.assign(new Error("Sin conexión. Probá de nuevo en un rato."), { offline: true }); }
    if (error) {
      const m = error.message || "";
      if (error.code === "42703" || error.code === "PGRST204" || /tipo/.test(m)) { PEL_ON = false; throw new Error("Todavía no se puede marcar este tipo de peligro. Probá en un rato."); }
      if (/Ya marcaste|Esperá un minuto|máximo/.test(m)) throw new Error(m.replace(/^.*?(Ya marcaste|Esperá un minuto|Llegaste al máximo)/, "$1") + ".");
      if (!navigator.onLine || /fetch|network|Failed|timeout/i.test(m)) throw Object.assign(new Error("Sin conexión. Probá de nuevo en un rato."), { offline: true });
      console.error("arboles", error); throw new Error("No se pudo guardar. Probá de nuevo en un rato.");
    }
    return { ...a, nivel: a.levantado ? null : a.nivel, ...data };
  },
  async insertVotoArb(v) {
    const { error } = await sb.from("arboles_votos").insert(v);
    if (error) throw new Error(/Ya marcaste|Esperá un minuto/.test(error.message || "") ? error.message.replace(/^.*?(Ya marcaste|Esperá un minuto)/, "$1") + "." : "No se pudo guardar. Probá de nuevo.");
    return { ...v, created_at: new Date().toISOString() };
  },
  async insertVoto(v) {
    const { error } = await sb.from("puntos_votos").insert(v);
    if (error) throw new Error(/poco/i.test(error.message) ? "Ya confirmaste este punto hace poco." : "No se pudo enviar. Revisá tu conexión.");
    return { ...v, created_at: new Date().toISOString() };
  },
  // contadores: primero la copia guardada (parche 8, liviana); si no existe, la vista completa
  async stats() {
    if (statsRapidas) {
      const { data, error } = await sb.rpc("estadisticas_rapidas");
      if (!error && data && data.vecinos != null) return data;
      statsRapidas = false;
    }
    const { data, error } = await sb.from("estadisticas").select("*").single(); if (error) throw error; return data;
  },
  async loadNuevos(sinceIso) {
    const { data, error } = await sb.from("reportes").select(RCOLS0)
      .gt("created_at", sinceIso).order("created_at", { ascending: true }).limit(1000);
    if (error) throw error; return data;
  },
  async loadCambios() {
    // primero la copia guardada ; si no existe, la vista
    if (cambiosRapidos) {
      const { data, error } = await sb.rpc("cambios_rapidos");
      if (!error && Array.isArray(data)) return data;
      cambiosRapidos = false;
    }
    const since = new Date(Date.now() - 24 * 3600e3).toISOString();
    const { data, error } = await sb.from("cambios").select("created_at,barrio_id,servicio,cambio").gte("created_at", since).order("created_at", { ascending: false }).limit(20000);
    if (error) throw error; return data;
  }
};
const store = DEMO ? Demo : Supa;
if (!DEMO) sb = window.supabase.createClient(C.SUPABASE_URL, C.SUPABASE_ANON_KEY);

/* ---------- estado de la vista ---------- */
const view = { mode: "general", op: "", hours: 24, pts: true, bar: true, ay: true, sort: "crit", col: "" };
// capas que el vecino prendió o apagó (se recuerdan en este equipo)
var CAPAS = (() => { try { return JSON.parse(localStorage.getItem("sb_capas2")) || {}; } catch (e) { return {}; } })();
if (typeof CAPAS.bar === "boolean") view.bar = CAPAS.bar;
if (typeof CAPAS.pts === "boolean") view.pts = CAPAS.pts;
if (typeof CAPAS.ay === "boolean") view.ay = CAPAS.ay;
function saveCapas() { try { localStorage.setItem("sb_capas2", JSON.stringify({ bar: view.bar, pts: view.pts, ay: view.ay, arb: typeof arbOn !== "undefined" ? arbOn : false })); } catch (e) {} }
let live = false, lastLoad = null, loadedH = 0;
function setStatus(on) { live = on; renderLive(); }
// aviso automático: aparece si la base no responde y se va solo cuando vuelve
function renderAvisos() {
  const down = !DEMO && loadErr;
  if ($("#avisoDb").hidden === !down) return;
  $("#avisoDb").hidden = !down;
}
if (C.AVISO) { $("#avisoMan").textContent = C.AVISO; $("#avisoMan").hidden = false; }
const POLL = !DEMO && C.TIEMPO_REAL === false;
let lastPoll = 0, loadErr = false, pollFails = 0, slowLoad = false;
const agoShort = (t) => { const s = Math.round((Date.now() - t) / 1000); return s < 60 ? "recién" : "hace " + Math.round(s / 60) + " min"; };
// modo liviano: trae solo lo nuevo desde el último reporte visto
let polling = false;
async function pollNuevos() {
  if (!POLL || polling || document.visibilityState !== "visible" || !lastLoad) return;
  polling = true;
  try {
    let max = 0; for (const r of reports.values()) if (r._ts > max) max = r._ts;
    const since = new Date((max || Date.now() - 3600e3) - 1000).toISOString();
    const rows = await store.loadNuevos(since);
    for (const r of rows) {
      const prev = reports.get(r.device_id);
      if (prev && prev.created_at >= r.created_at) continue;
      if (STATS) { STATS.reportes++; STATS.ultima_hora++; }
      trackChange(prev, r); upsert(r);
    }
    lastPoll = Date.now(); loadErr = false; pollFails = 0;
    if (rows.length) scheduleRender(); else renderLive();
  } catch (e) { console.error(e); pollFails++; if (pollFails >= 2) loadErr = true; renderLive(); }
  finally { polling = false; }
}
let STATS = null;
const perTxt = () => (view.hours < 1 ? "los últimos " + Math.round(view.hours * 60) + " min" : view.hours === 1 ? "la última hora" : "las últimas " + view.hours + " h");
const perShort = () => (view.hours < 1 ? Math.round(view.hours * 60) + " min" : view.hours + " h");
const fmt = (n) => Number(n || 0).toLocaleString("es-PY");
function renderLive() {
  try { renderAvisos(); } catch (e) {}
  $("#liveDot").classList.toggle("on", live);
  // si el canal en vivo está lleno o caído pero los datos cargan, se actualiza cada pocos minutos
  const pre = live ? (DEMO ? "Prueba" : "En vivo") : lastLoad ? (POLL ? "Actualizado " + agoShort(lastPoll || lastLoad) : "Se actualiza cada 3 min") : loadErr ? "Reconectando…" : slowLoad ? "Cargando, hay mucha gente conectada…" : "Conectando…";
  if (!STATS) { $("#liveTxt").textContent = pre; return; }
  $("#liveTxt").textContent = STATS.vecinos < 25
    ? pre + " · " + fmt(STATS.vecinos) + " vecinos reportaron. ¡Sumate!"
    : pre + " · " + fmt(STATS.vecinos) + " vecinos · " + fmt(STATS.ultima_hora) + " en la última hora";
}
// fecha y hora de Paraguay arriba, debajo del título (se actualiza sola)
function pintarHoy() {
  const el = document.getElementById("hoy"); if (!el) return;
  try {
    const p = Object.fromEntries(new Intl.DateTimeFormat("es-PY", { timeZone: "America/Asuncion", weekday: "long", day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).formatToParts(new Date()).map((x) => [x.type, x.value]));
    const dia = p.weekday.charAt(0).toUpperCase() + p.weekday.slice(1);
    el.textContent = `${dia} ${p.day}/${p.month} · ${p.hour}:${p.minute} h`;
    el.title = "Fecha y hora de Paraguay";
  } catch (e) { el.hidden = true; }
}
pintarHoy(); setInterval(pintarHoy, 15000);
async function loadStats() { try { STATS = await store.stats(); renderLive(); renderStatsBox(); if (typeof renderArbRes === "function") renderArbRes(); } catch (e) { console.error(e); } }
function current() {
  const cut = Date.now() - view.hours * 3600e3;
  const all = [];
  for (const r of reports.values()) if (r._ts >= cut) all.push(r);
  return all;
}

/* ---------- agregación por barrio ---------- */
function aggregate(all = current()) {
  const A = {};
  for (const f of FEATS) A[f.properties.id] = { n: 0, inu1: 0, inu2: 0, luz0: 0, agua0: 0, sen0: 0, sen1: 0, rec: 0, desdeCorte: 0, ops: {}, last: null };
  for (const r of all) {
    const a = A[r.barrio_id]; if (!a) continue;
    a.n++;
    if (!r.luz) { a.luz0++; if (r.recorte) a.rec++; else if (r.sin_luz_desde) a.desdeCorte++; }
    if (!r.agua) a.agua0++;
    const I = inu(r); if (I === 2) a.inu2++; else if (I === 1) a.inu1++;
    const L = lvl(r);
    if (L === 0) a.sen0++; else if (L === 1) a.sen1++;
    if (r.operadora) {
      const o = a.ops[r.operadora] || (a.ops[r.operadora] = { n: 0, l: [0, 0, 0], last: null });
      o.n++; o.l[L]++;
      if (!o.last || r.created_at > o.last) o.last = r.created_at;
    }
    if (!a.last || r.created_at > a.last) a.last = r.created_at;
  }
  for (const id in A) {
    const a = A[id];
    a.sen = a.n ? (a.sen0 + 0.5 * a.sen1) / a.n : 0; // problemas de señal: sin señal cuenta 1, intermitente 0,5
    a.inu = a.n ? (a.inu2 + 0.5 * a.inu1) / a.n : 0; // inundación: agua en la casa cuenta 1, en la calle 0,5
    a.crit = a.n ? 0.45 * a.inu + (0.25 * a.luz0 + 0.2 * a.agua0) / a.n + 0.1 * a.sen : 0;
  }
  return A;
}
function value(a) {
  if (view.mode === "inundacion") return a.n >= MIN ? a.inu : null;
  if (view.mode === "luz") return a.n >= MIN ? a.luz0 / a.n : null;
  if (view.mode === "agua") return a.n >= MIN ? a.agua0 / a.n : null;
  if (view.mode === "senal") {
    if (view.op) { const o = a.ops[view.op]; return o && o.n >= MIN ? (o.l[0] + 0.5 * o.l[1]) / o.n : null; }
    return a.n >= MIN ? a.sen : null;
  }
  return a.n >= MIN ? a.crit : null;
}
const colorFor = (v) => (v == null ? COL.nd : v >= 0.6 ? COL.bad : v >= 0.3 ? COL.mid : COL.ok);

/* ---------- mapa ---------- */
const map = L.map("map", { zoomControl: false, preferCanvas: true, attributionControl: true }).setView([-27.335, -55.865], 13);
// modo claro / oscuro: el que eligió la persona con el botón de arriba, o si no, el del celular
const isDark = () => { const t = document.documentElement.dataset.theme; return t ? t === "dark" : matchMedia("(prefers-color-scheme: dark)").matches; };
// Fondo de calles: OpenStreetMap (libre, sin clave). Si falla, pasa solo a OSM Humanitario.
const ATTR = '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> · Barrios: © OpenStreetMap · Zonas de Cambyretá: aprox., según mapa de SENEPA';
const TILES = [
  { url: "https://tile.openstreetmap.org/{z}/{x}/{y}.png", o: { maxZoom: 19, updateWhenIdle: true, updateWhenZooming: false, attribution: ATTR } }, // calles: solo al terminar de mover o hacer zoom (@marioungui, #13)
  { url: "https://{s}.tile.openstreetmap.fr/hot/{z}/{x}/{y}.png", o: { maxZoom: 19, updateWhenIdle: true, updateWhenZooming: false, subdomains: "abc", attribution: ATTR + ' · <a href="https://www.hotosm.org/">HOT</a>' } }
];
let tileIdx = 0, tileErr = 0, tileOk = 0;
let base = L.tileLayer(TILES[0].url, TILES[0].o);
function wireTiles(l) {
  l.on("tileload", () => tileOk++);
  l.on("tileerror", () => {
    if (++tileErr >= 4 && tileOk < 2 && tileIdx < TILES.length - 1) {
      map.removeLayer(l); tileIdx++; tileErr = tileOk = 0;
      base = L.tileLayer(TILES[tileIdx].url, TILES[tileIdx].o); wireTiles(base); base.addTo(map).bringToBack();
    }
  });
}
wireTiles(base); base.addTo(map);
const REPO = /^https:\/\//.test(C.REPO_URL || "") ? C.REPO_URL : "";
map.attributionControl.setPrefix("Iniciativa ciudadana · <a href=\"terminos.html\" target=\"_blank\" rel=\"noopener\">Términos</a>" + (REPO ? ` · <a href="${esc(REPO)}" target="_blank" rel="noopener">Código abierto</a>` : ""));
L.control.zoom({ position: "topright" }).addTo(map);

/* ---------- satélite del tiempo (GOES-19, infrarrojo; imágenes gratis de la NASA, sin clave ni cookies) ---------- */
// Es la misma imagen que publican los meteorólogos: rojo y amarillo = nubes de tormenta muy altas y frías.
// Va en su propia capa, para que el modo oscuro no le invierta los colores.
map.createPane("sat"); map.getPane("sat").style.zIndex = 350; map.getPane("sat").style.pointerEvents = "none";
// Una sola imagen de toda la región (unos 150 KB, un solo pedido): carga mucho más rápido que muchos pedacitos.
const SAT_BOX = [[-33, -64], [-21, -48]];   // de Santiago del Estero a Santa Catarina: se ve lo que viene del oeste
const SAT_IMG = () => "https://gibs.earthdata.nasa.gov/wms/epsg3857/best/wms.cgi?SERVICE=WMS&REQUEST=GetMap&VERSION=1.1.1&LAYERS=GOES-East_ABI_Band13_Clean_Infrared&STYLES=&SRS=EPSG:3857&BBOX=-7124447,-3895304,-5343336,-2391879&WIDTH=900&HEIGHT=760&FORMAT=image/jpeg&_=" + Math.floor(Date.now() / 600000);
const SAT_HORA = "https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/GOES-East_ABI_Band13_Clean_Infrared/default/default/GoogleMapsCompatible_Level6/6/37/22.png";
let satLayer = null, satOn = false, satTimer = null, satT = null;
const satCtl = L.control({ position: "topright" });
satCtl.onAdd = () => {
  const d = L.DomUtil.create("div", "satc");
  d.innerHTML = '<button type="button" id="satBtn" aria-pressed="false" aria-label="Ver la imagen del satélite: por dónde vienen las tormentas"><span aria-hidden="true">⛈</span><small id="satTxt">Ver tormentas</small></button><div class="satinfo" id="satInfo" hidden></div>';
  L.DomEvent.disableClickPropagation(d); L.DomEvent.disableScrollPropagation(d);
  return d;
};
satCtl.addTo(map);
// créditos de abajo: en el celular, una sola línea chiquita; al tocarla se ven completos
map.attributionControl.getContainer().addEventListener("click", (e) => { if (e.target.closest("a")) return; e.currentTarget.classList.toggle("abierto"); });
const horaPY = (iso) => new Intl.DateTimeFormat("es-PY", { timeZone: "America/Asuncion", hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).format(new Date(iso));
const SAT_LEY = '<b>⛈ Tormentas</b><span><i class="sr"></i>Con color: tormenta</span><span><i class="sw"></i>Blanco o rosa en el rojo: lo más fuerte</span><span><i class="sg"></i>Gris: tranquilo</span>';
async function satCargar() {
  const info = $("#satInfo"), url = SAT_IMG();
  if (satLayer && satT === url) { if (satOn && !map.hasLayer(satLayer)) satLayer.addTo(map); return; }
  satT = url;
  if (!satLayer || !map.hasLayer(satLayer)) info.innerHTML = SAT_LEY + '<small>Cargando la imagen del satélite…</small>';
  // la hora de la foto (la NASA la dice en un encabezado; se pide sin bajar la imagen)
  const hora = fetch(SAT_HORA, { method: "HEAD", cache: "no-store" }).then((r) => r.headers.get("layer-time-actual")).catch(() => null);
  const img = new Image();
  img.onload = async () => {
    if (satLayer) satLayer.setUrl(url); else satLayer = L.imageOverlay(url, SAT_BOX, { pane: "sat", opacity: 0.55, attribution: "Satélite: NASA GIBS / NOAA GOES-19" });
    if (satOn && !map.hasLayer(satLayer)) satLayer.addTo(map);
    const t = await hora, min = t ? Math.round((Date.now() - Date.parse(t)) / 60000) : null;
    info.innerHTML = SAT_LEY + `<small>${t ? "Foto de las " + horaPY(t) + (min > 90 ? " (hace " + Math.round(min / 60) + " h)" : "") : "Foto más reciente"} · satélite de la NASA</small>`;
  };
  img.onerror = () => { satT = null; info.innerHTML = SAT_LEY + "<small>No se pudo cargar. Revisá tu conexión.</small>"; };
  img.src = url;
}
function setSat(on) {
  satOn = on; $("#satBtn").setAttribute("aria-pressed", on); $("#satTxt").textContent = on ? "Ocultar tormentas" : "Ver tormentas"; $("#satInfo").hidden = !on;
  clearInterval(satTimer);
  if (on) { satCargar(); satTimer = setInterval(() => { if (document.visibilityState === "visible") satCargar(); }, 10 * 60000); if (map.getZoom() > 8) map.setZoom(7); }
  else if (satLayer) satLayer.remove();
}
document.getElementById("satBtn").addEventListener("click", () => setSat(!satOn));
let AGG = aggregate();
const layer = L.geoJSON(window.BARRIOS, {
  style: () => ({ color: isDark() ? "#0d1014" : "#ffffff", weight: 1.2, fillColor: COL.nd, fillOpacity: 0.55 }),
  onEachFeature: (f, l) => l.on("click", (e) => openPopup(f, e.latlng))
}).addTo(map);

// Los puntos no son interactivos. Dibujarlos en teselas evita crear, mover y
// borrar una capa de Leaflet por vecino. La capa de barrios sigue recibiendo los toques.
const ptsLayer = L.gridLayer({ pane: "overlayPane", zIndex: 110, noWrap: true, keepBuffer: 1 });
const escalaPt = L.Browser.retina ? 2 : 1;
const iconosPt = new Map();
let puntosMapa = [], zoomPuntos = null;
const puntosPorTesela = new Map();
function iconoPt(color) {
  if (!iconosPt.has(color)) {
    const canvas = document.createElement("canvas");
    canvas.width = canvas.height = 10 * escalaPt;
    const ctx = canvas.getContext("2d");
    ctx.scale(escalaPt, escalaPt);
    ctx.arc(5, 5, 4, 0, 2 * Math.PI);
    ctx.globalAlpha = 0.95; ctx.fillStyle = color; ctx.fill();
    ctx.globalAlpha = 1; ctx.strokeStyle = "#fff"; ctx.stroke();
    iconosPt.set(color, canvas);
  }
  return iconosPt.get(color);
}
// Indexar una vez por zoom. Al desplazar el mapa, cada tesela lee solo sus puntos.
function indexarPuntos(z, size) {
  zoomPuntos = z;
  puntosPorTesela.clear();
  const scale = map.getZoomScale(z, 0);
  for (const p of puntosMapa) {
    const px = Math.round(p.x * scale), py = Math.round(p.y * scale);
    // Un círculo de radio 4 con borde blanco puede cruzar hasta cuatro teselas.
    for (let x = Math.floor((px - 5) / size); x <= Math.floor((px + 4) / size); x++) {
      for (let y = Math.floor((py - 5) / size); y <= Math.floor((py + 4) / size); y++) {
        const key = x + ":" + y;
        if (!puntosPorTesela.has(key)) puntosPorTesela.set(key, []);
        puntosPorTesela.get(key).push(p);
      }
    }
  }
}
ptsLayer.createTile = function ({ x, y, z }) {
  const size = this.getTileSize().x;
  if (zoomPuntos !== z) indexarPuntos(z, size);
  const puntos = puntosPorTesela.get(x + ":" + y);
  if (!puntos) return document.createElement("div");
  const tile = document.createElement("canvas");
  tile.width = tile.height = size * escalaPt;
  const ctx = tile.getContext("2d"), scale = map.getZoomScale(z, 0);
  for (const p of puntos) {
    const dx = Math.round(p.x * scale) - x * size, dy = Math.round(p.y * scale) - y * size;
    ctx.drawImage(p.icon, (dx - 5) * escalaPt, (dy - 5) * escalaPt);
  }
  return tile;
};
function renderPuntos(all) {
  puntosMapa = []; puntosPorTesela.clear(); zoomPuntos = null;
  if (!view.pts) { ptsLayer.remove(); return; }
  for (const r of all) {
    if (view.mode === "senal" && view.op && r.operadora !== view.op) continue;
    const gen = view.mode === "general" || view.mode === "inundacion";
    const bad = gen ? inu(r) === 2 : view.mode === "agua" ? !r.agua : view.mode === "senal" ? lvl(r) === 0 : !r.luz;
    const mid = gen ? inu(r) === 1 : view.mode === "senal" && lvl(r) === 1;
    // Mismo desplazamiento por vecino y orden de dibujo en todos los niveles de zoom.
    const j = ((parseInt(String(r.device_id).slice(-4), 36) || 0) % 97 / 97 - 0.5) * 0.0008;
    const p = map.project([r.lat + j, r.lng - j], 0);
    puntosMapa.push({ x: p.x, y: p.y, icon: iconoPt(bad ? COL.bad : mid ? COL.mid : COL.ok) });
  }
  if (map.hasLayer(ptsLayer)) ptsLayer.redraw();
  else ptsLayer.addTo(map);
}

// cartel del barrio (v2.4.5): estado + tres cifras grandes en positivo; el detalle queda plegado
function popupHtml(f) {
  const a = AGG[f.properties.id];
  const op = view.mode === "senal" && view.op;            // filtro por operadora (@mkipp77-lab, #19)
  const detalle = op ? a.ops[op] : a;
  const n = detalle?.n ?? 0;
  const v = value(a);
  const EST = { general: ["Crítico", "Complicado", "Mayormente bien"], luz: ["Mayoría sin luz", "Mitad sin luz", "Mayoría con luz"], agua: ["Mayoría sin agua", "Mitad sin agua", "Mayoría con agua"], senal: ["Mala señal", "Señal irregular", "Buena señal"] }[view.mode] || ["Crítico", "Complicado", "Bien"];
  const est = v == null ? null : v >= 0.6 ? [EST[0], COL.bad] : v >= 0.3 ? [EST[1], COL.mid] : [EST[2], COL.ok];
  // cifra en positivo: % con el servicio (mismo corte que el semáforo: 70% o más verde, 40% a 69% amarillo)
  const cifra = (t, ok, tot, sub) => {
    const p = tot ? ok / tot : null, c = p == null ? COL.nd : p >= 0.7 ? COL.ok : p > 0.4 ? COL.mid : COL.bad;
    return `<div class="pt"><span>${t}</span><b style="color:${c}">${p == null ? "–" : pct(p)}</b><small>${sub}</small></div>`;
  };
  const sl = op ? a.ops[op]?.l || [0, 0, 0] : [a.sen0, a.sen1, a.n - a.sen0 - a.sen1];
  const sn = op ? n : a.n;
  const cifras = a.n ? `<div class="pts">${cifra("Calle seca", a.n - a.inu1 - a.inu2, a.n, a.inu2 ? `${a.inu2} con agua en la casa` : "sin agua en la calle")}${cifra("Luz", a.n - a.luz0, a.n, "con luz")}${cifra("Agua", a.n - a.agua0, a.n, "con agua")}${cifra(op ? esc(op) : "Señal", sl[2], sn, sl[1] ? `buena · ${sl[1]} va y viene` : "buena")}</div>` : "";
  // líneas cortas: cambios de luz y árboles
  const cut = Date.now() - view.hours * 3600e3;
  const cb = CAMBIOS.filter((c) => c.barrio_id === f.properties.id && c.servicio === "luz" && new Date(c.created_at).getTime() >= cut);
  const v1 = cb.filter((c) => c.cambio === "volvio").length, v0 = cb.length - v1;
  const ab = ARBOL_ON ? arbolPorBarrio()[f.properties.id] : null;
  const lineas = (v1 || v0 ? `<div class="ln"><span style="color:#1f9d55">▲ ${v1} volvió la luz</span> · <span style="color:#d7263d">▼ ${v0} se cortó</span> <span class="mu">(${perShort()})</span></div>` : "") +
    (ab ? `<div class="ln">Árboles caídos: ${ab.cuadras} confirmado${ab.cuadras > 1 ? "s" : ""}${ab.graves ? ` · <span style="color:#d7263d">${ab.graves} urgente${ab.graves > 1 ? "s" : ""}</span>` : ""}</div>` : "");
  // detalle plegado: cantidades exactas, operadoras y desde cuándo
  const fila = (t, x) => `<tr><td>${t}</td><td>${x}</td></tr>`;
  const opRows = OPS.filter((o) => a.ops[o]).map((o) => { const l = a.ops[o].l; return fila(`${opDot(o)}${esc(o)}`, `${l[2]} buena · ${l[1]} va y viene · ${l[0]} sin`); }).join("");
  const mas = a.n ? `<details class="mas"><summary>Más detalle</summary><table>
    ${fila("Agua dentro de la casa", `${a.inu2} de ${a.n}`)}${fila("Agua en la calle", `${a.inu1} de ${a.n}`)}${fila("Sin luz", `${a.luz0} de ${a.n}`)}${fila("Sin agua", `${a.agua0} de ${a.n}`)}${fila("Sin señal", `${a.sen0} de ${a.n}`)}${fila("Señal va y viene", `${a.sen1} de ${a.n}`)}
    ${a.desdeCorte ? fila("Sin luz desde el corte", `${a.desdeCorte} vecino${a.desdeCorte > 1 ? "s" : ""}`) : ""}${a.rec ? fila("Volvió y se cortó otra vez", `${a.rec} vecino${a.rec > 1 ? "s" : ""}`) : ""}${opRows}</table>${view.mode === "general" ? `<div class="mu" style="font-size:12px;margin-top:4px">Estado general: combina inundación (45%), luz (25%), agua (20%) y señal (10%).</div>` : ""}</details>` : "";
  const meta = `${op ? esc(op) + ": " : ""}${n ? n + " reporte" + (n > 1 ? "s" : "") + " · último " + ago(detalle.last) : "Sin reportes en " + perTxt()}${n && n < MIN ? " · pocos datos" : ""}${v != null && frescura(a) === 2 ? " · dato de hace más de 3 h" : ""}`;
  const cutF = Date.now() - Math.max(view.hours, 24) * 3600e3;
  const fAg = [...reports.values()].filter((r) => r.barrio_id === f.properties.id && r.foto_agua && inu(r) > 0 && Date.parse(r.created_at) >= cutF)
    .sort((x, y) => (x.created_at < y.created_at ? 1 : -1)).slice(0, 6).map((r) => ({ u: fotoAguaUrl(r.foto_agua), t: r.created_at })).filter((x) => x.u);
  const fotosAgua = fAg.length ? `<div class="agf-h">📷 Fotos del agua (${fAg.length})</div><div class="agf">${fAg.map((x) => `<a href="${esc(x.u)}" target="_blank" rel="noopener" title="${esc(ago(x.t))}"><img src="${esc(x.u)}" alt="Foto del agua en el barrio, ${esc(ago(x.t))}" loading="lazy"></a>`).join("")}</div>` : "";
  return `<div class="pp"><div class="ph"><h3>${esc(nomB(f))}</h3>${est ? `<span class="est" style="background:${est[1]}${est[1] === COL.mid ? ";color:#1b1f24" : ""}">${est[0]}</span>` : ""}</div>
    <div class="m">${meta}</div>${cifras}${lineas}${fotosAgua}${mas}</div>`;
}
// el recuadro del barrio queda abierto cuando llegan reportes nuevos: se actualiza su contenido
// (idea y solución de @curcov, PR #1)
let popupFeat = null, popupB = null;
function openPopup(f, latlng) {
  loadCambios();
  const p = L.popup({ maxWidth: 280, maxHeight: Math.max(220, Math.round(innerHeight * 0.55)), autoPanPaddingTopLeft: [10, TOPPAD], autoPanPaddingBottomRight: [10, 90] })
    .setLatLng(latlng || layer.getLayers().find((l) => l.feature === f).getBounds().getCenter())
    .setContent(popupHtml(f));
  p.openOn(map);   // cierra el anterior (y dispara su popupclose) antes de registrar este
  popupFeat = f; popupB = p;
}
map.on("popupopen", () => $("#legend").classList.add("hide"));
map.on("popupclose", (e) => { if (e.popup === popupB) { popupFeat = null; popupB = null; } $("#legend").classList.remove("hide"); });

// frescura (idea de @mkipp77-lab, PR #10): el color es más fuerte cuanto más reciente es el último reporte del barrio.
// No cambia ningún porcentaje: solo la intensidad. Fuerte: última hora · medio: 1 a 3 h · tenue: más de 3 h.
const FRESCO = [1, 0.62, 0.36];
function frescura(a) {
  const last = view.mode === "senal" && view.op ? a?.ops[view.op]?.last : a?.last;
  if (!last) return 0;
  const h = (Date.now() - Date.parse(last)) / 3600e3;
  return h < 1 ? 0 : h < 3 ? 1 : 2;
}
function pintarTema() {
  const d = isDark(), b = document.getElementById("temaBtn");
  if (b) { b.querySelector(".ti").textContent = d ? "☀️" : "🌙"; b.querySelector(".tl").textContent = d ? "Claro" : "Oscuro"; b.setAttribute("aria-label", d ? "Cambiar a modo claro" : "Cambiar a modo oscuro"); }
  layer.setStyle({ color: d ? "#0d1014" : "#ffffff" });
}
document.getElementById("temaBtn")?.addEventListener("click", () => {
  const t = isDark() ? "light" : "dark";
  document.documentElement.dataset.theme = t;
  try { localStorage.setItem("sb_tema", t); } catch (e) {}
  pintarTema();
});
pintarTema();
function renderMap(actualizarPuntos = true) {
  const fade = typeof arbOn !== "undefined" && arbOn ? 0.35 : 1;
  layer.setStyle((f) => view.bar
    ? { fillColor: colorFor(value(AGG[f.properties.id])), fillOpacity: (value(AGG[f.properties.id]) == null ? 0.25 : 0.68 * FRESCO[frescura(AGG[f.properties.id])]) * fade, opacity: 1 }
    : { fillOpacity: 0, opacity: 0.35 });
  renderLegend();
  if (view.pts && actualizarPuntos) {
    renderPuntos(current());
  }
  if (popupB && popupFeat) { const h = popupHtml(popupFeat); if (h !== popupB.getContent()) popupB.setContent(h); }
}
// Leyenda: completa en pantallas anchas (compu) y compacta en celulares, donde el espacio vale más
const LEG_ANCHA = matchMedia("(min-width: 900px)");
// en el celular el cuadro de colores arranca cerrado (tapaba el mapa); se abre con un botón
let LEG_ABIERTA = false;
document.getElementById("legend").addEventListener("click", (e) => { const b = e.target.closest("[data-leg]"); if (!b) return; LEG_ABIERTA = b.dataset.leg === "1"; renderLegend(); });
function legendFull() {
  const t = { general: "Estado general", inundacion: "Inundación", luz: "Sin luz", agua: "Sin agua", senal: view.op ? "Problemas de señal " + view.op : "Problemas de señal" }[view.mode];
  const r = view.mode === "general"
    ? [["bad", "Crítico"], ["mid", "Complicado"], ["ok", "Mayormente bien"]]
    : [["bad", "60% o más"], ["mid", "30 a 59%"], ["ok", "Menos de 30%"]];
  const est = view.bar || view.pts ? `<b>${esc(t)}</b>${r.map(([c, l]) => `<div><i style="background:${COL[c]}"></i>${l}</div>`).join("")}<div><i style="background:${COL.nd}"></i>Menos de ${MIN} reportes</div>${view.bar ? `<div class="frl"><span>${FRESCO.map((o) => `<i style="background:${COL.mid};opacity:${o}"></i>`).join("")}</span>Más fuerte = más reciente</div><small class="frs">Fuerte: última hora · tenue: más de 3 h</small>` : ""}` : "";
  const arb = typeof arbOn !== "undefined" && arbOn
    ? `<b${est ? ' style="margin-top:6px"' : ""}>Peligros en la calle</b>${[[1, "Vereda o paseo central"], [2, "Ocupa un carril"], [3, "Corta el paso"], [4, "Sobre cables ⚡"]].map(([v, l]) => `<div><i class="ar" style="border-color:${ARB_COL[v]}"></i>${l}</div>`).join("")}` : "";
  return est + arb;
}
LEG_ANCHA.addEventListener("change", () => renderLegend());
function renderLegend() {
  if (LEG_ANCHA.matches) {
    const h = legendFull(); $("#legend").classList.add("full"); $("#legend").innerHTML = h; $("#legend").style.display = h ? "" : "none"; return;
  }
  $("#legend").classList.remove("full");
  // compacta: una fila de colores y, debajo, la intensidad por frescura (ocupa ~45 px en vez de ~150)
  const t = { general: "", inundacion: "Inundación", luz: "Sin luz", agua: "Sin agua", senal: view.op ? "Señal " + view.op : "Sin señal" }[view.mode];
  const r = view.mode === "general"
    ? [["bad", "Crítico"], ["mid", "Complicado"], ["ok", "Bien"]]
    : [["bad", "60% o más"], ["mid", "30–59%"], ["ok", "&lt;30%"]];
  const it = (bg, l) => `<span><i style="background:${bg}"></i>${l}</span>`;
  const est = view.bar || view.pts
    ? `<div class="l1">${t ? `<b>${esc(t)}</b>` : ""}${r.map(([c, l]) => it(COL[c], l)).join("")}</div>` +
      `<div class="l2">${it(COL.nd, "Pocos datos")}${view.bar ? `<span><span class="fr">${FRESCO.map((o) => `<i style="background:${COL.mid};opacity:${o}"></i>`).join("")}</span>Más fuerte = más reciente</span>` : ""}</div>`
    : "";
  const arb = typeof arbOn !== "undefined" && arbOn
    ? `<div class="l1"><b>Peligros</b>${[[1, "Vereda o paseo"], [2, "Carril"], [3, "Corta paso"], [4, "Cables"]].map(([v, l]) => `<span><i class="ar" style="border-color:${ARB_COL[v]}"></i>${l}</span>`).join("")}</div>` : "";
  const lg = $("#legend");
  lg.style.display = est || arb ? "" : "none";
  lg.classList.toggle("cerrada", !LEG_ABIERTA);
  lg.innerHTML = LEG_ABIERTA ? est + arb + '<button class="legx" data-leg="0">Cerrar ✕</button>' : '<button class="legbtn" data-leg="1">🎨 ¿Qué significan los colores?</button>';
}

/* ---------- Resumen: período, novedad y ciudades ---------- */
function renderPeriodo() {
  const sel = $("#win"), el = $("#perRes"); if (!el || !sel) return;
  if (!el.children.length) {
    el.innerHTML = [...sel.options].map((o) => `<button data-v="${esc(o.value)}" aria-pressed="false">${esc(o.textContent)}</button>`).join("");
    el.addEventListener("click", (e) => { const b = e.target.closest("button[data-v]"); if (!b) return; sel.value = b.dataset.v; sel.dispatchEvent(new Event("change")); });
  }
  [...el.children].forEach((b) => b.setAttribute("aria-pressed", b.dataset.v === sel.value));
  $("#perExp").textContent = `Cifras con el último reporte de cada vecino en ${perTxt()}. Elegí otro período arriba.`;
  const nov = (C.NOVEDADES || [])[0], nb = $("#novRes");
  if (nb && nov) { nb.hidden = false; nb.innerHTML = `<div class="nt"><b>Novedad ${esc(nov.fecha)}</b>${esc(nov.titulo || nov.texto)}</div>`; }
}
function renderCiudades(all) {
  const el = $("#ciud"); if (!el) return;
  const by = {};
  for (const f of FEATS) {
    const c = f.properties.ciudad || "Encarnación", a = AGG[f.properties.id]; if (!a) continue;
    const o = by[c] || (by[c] = { c, n: 0, luz0: 0, agua0: 0, sen0: 0, sen1: 0 });
    o.n += a.n; o.luz0 += a.luz0; o.agua0 += a.agua0; o.sen0 += a.sen0; o.sen1 += a.sen1;
  }
  const L = Object.values(by).filter((o) => o.n).sort((x, y) => y.n - x.n);
  if (L.length < 2) { el.hidden = true; return; }
  el.hidden = false;
  const v = (o) => { if (o.n < MIN) return null; const sen = (o.sen0 + 0.5 * o.sen1) / o.n;
    return view.mode === "luz" ? o.luz0 / o.n : view.mode === "agua" ? o.agua0 / o.n : view.mode === "senal" ? sen : 0.5 * o.luz0 / o.n + 0.35 * o.agua0 / o.n + 0.15 * sen; };
  el.innerHTML = `<b>Por ciudad</b><div class="ch"><span></span><span>sin luz</span><span></span></div>${L.map((o) => { const p = o.luz0 / o.n;
    return `<button data-ciudad="${esc(o.c)}"><span class="cn">${esc(o.c)}<small>${fmt(o.n)} vecinos</small></span><span class="cb"><i style="width:${Math.round(p * 100)}%;background:${colorFor(o.n >= MIN ? p : null)}"></i></span><span class="cp">${pct(p)}</span></button>`; }).join("")}${otrasZonas(all)}`;
}
// vecinos fuera de las 10 ciudades: suman al total pero no pintan ningún barrio
function otrasZonas(all) {
  let n = 0, l0 = 0;
  for (const r of all) if (!BY_ID[r.barrio_id]) { n++; if (!r.luz) l0++; }
  if (!n) return "";
  const p = l0 / n;
  return `<div class="otras"><span class="cn">Otras zonas<small>${fmt(n)} vecinos fuera de estas ciudades: suman al total, no al semáforo</small></span><span class="cb"><i style="width:${Math.round(p * 100)}%;background:${colorFor(n >= MIN ? p : null)}"></i></span><span class="cp">${pct(p)}</span></div>`;
}
document.addEventListener("click", (e) => {
  const b = e.target.closest(".ciud button[data-ciudad]"); if (!b) return;
  const l = ciudLayer.getLayers().find((x) => x.feature.properties.nombre === b.dataset.ciudad);
  closeSheets(); if (l) map.fitBounds(l.getBounds(), { paddingTopLeft: [10, TOPPAD], paddingBottomRight: [10, 90] });
});
let verTodos = false;
$("#verTodos").addEventListener("click", () => { verTodos = true; renderList(true); });

/* ---------- lista de barrios ---------- */
let arbolesEnLista = {};
function renderList(forzar, all) {
  if (!forzar && !$("#sheetList").classList.contains("show")) return;   // cerrada: se arma al abrirla
  all = all || current();
  const cells = ARBOL_ON ? arbolCells(all) : [];
  arbolesEnLista = arbolPorBarrio(cells);
  renderPeriodo(); renderCharts(all); renderProgreso(cells); renderArbRes(cells); renderCiudades(all);
  $("#stats").innerHTML = `<div class="stat wide"><b>${fmt(all.length)}</b><span>vecinos reportaron en ${perTxt()}</span></div>`;
  renderRanking();
}
// Al escribir, solo cambia la lista de barrios. No volver a procesar todos los reportes.
function renderRanking() {
  const ids = FEATS.map((f) => f.properties.id);
  const nm = (id) => nomB(BY_ID[id]);
  const ABB = arbolesEnLista;
  const cmp = {
    crit: (x, y) => value(AGG[y]) - value(AGG[x]) || AGG[y].n - AGG[x].n,
    arb: (x, y) => ((ABB[y] || {}).graves || 0) - ((ABB[x] || {}).graves || 0) || ((ABB[y] || {}).cuadras || 0) - ((ABB[x] || {}).cuadras || 0),
    ok: (x, y) => value(AGG[x]) - value(AGG[y]) || AGG[y].n - AGG[x].n,
    n: (x, y) => AGG[y].n - AGG[x].n || value(AGG[y]) - value(AGG[x]),
    az: (x, y) => nm(x).localeCompare(nm(y), "es")
  }[view.sort];
  const band = (v) => (v >= 0.6 ? "bad" : v >= 0.3 ? "mid" : "ok");
  const withData = (id) => value(AGG[id]) != null && (!view.col || band(value(AGG[id])) === view.col);
  const q = $("#q").value.trim().toLowerCase().normalize("NFD").replace(/\p{Diacritic}/gu, "");
  const match = (id) => !q || nomB(BY_ID[id]).toLowerCase().normalize("NFD").replace(/\p{Diacritic}/gu, "").includes(q);
  const item = (id) => {
    const a = AGG[id], v = value(a), f = BY_ID[id];
    const b = (lbl, x) => `<div style="white-space:nowrap">${lbl} ${a.n ? pct(x / a.n) : "–"}<div class="bar"><i style="width:${a.n ? (x / a.n) * 100 : 0}%"></i></div></div>`;
    return `<li><button data-id="${esc(id)}"><span class="sw" style="background:${colorFor(v)}"></span><span class="nm">${esc(nomB(f))}</span><span class="n">${a.n} rep.${ABB[id] ? ` · <span class="na" style="color:${ABB[id].graves ? COL.bad : "inherit"}">${ABB[id].cuadras} árbol${ABB[id].cuadras > 1 ? "es" : ""} conf.</span>` : ""}</span>
      ${a.n ? `<span class="bars">${b("Sin luz", a.luz0)}${b("Sin agua", a.agua0)}${b("Mala señal", a.sen0 + 0.5 * a.sen1)}</span>` : ""}</button></li>`;
  };
  // sin búsqueda: los 5 más críticos; con búsqueda: todos los que coinciden (también los de pocos reportes)
  const lista = q
    ? ids.filter(match).sort((x, y) => (value(AGG[y]) ?? -1) - (value(AGG[x]) ?? -1) || nm(x).localeCompare(nm(y), "es")).slice(0, 30)
    : ids.filter(withData).sort(cmp).slice(0, 5);
  $("#rkH").textContent = q ? "Resultados" : "Barrios más críticos";
  $("#rk").innerHTML = lista.map(item).join("") || `<li style="padding:14px 2px;color:var(--mut)">${q ? "Ningún barrio con datos coincide." : "Todavía no hay barrios con " + MIN + " o más reportes. ¡Reportá y compartí el link!"}</li>`;
}
// gráficos de torta: estado de toda la ciudad en el período elegido
function donut(segs) {
  const tot = segs.reduce((s, x) => s + x.v, 0);
  let off = 25, out = "";
  for (const x of segs) {
    if (!x.v) continue;
    const len = (x.v / tot) * 100;
    out += `<circle cx="21" cy="21" r="15.915" fill="none" stroke="${x.c}" stroke-width="6" stroke-dasharray="${len} ${100 - len}" stroke-dashoffset="${off}"/>`;
    off -= len;
  }
  return `<svg viewBox="0 0 42 42" aria-hidden="true"><circle cx="21" cy="21" r="15.915" fill="none" stroke="var(--line)" stroke-width="6"/>${out}</svg>`;
}
function renderCharts(all) {
  const n = all.length;
  if (!n) { $("#charts").innerHTML = ""; return; }
  let luz0 = 0, agua0 = 0;
  const s = [0, 0, 0], porOp = new Map(OPS.map((o) => [o, { o, n: 0, sin: 0 }]));
  for (const r of all) {
    if (!r.luz) luz0++;
    if (!r.agua) agua0++;
    const nivel = lvl(r), op = porOp.get(r.operadora);
    s[nivel]++;
    if (op) { op.n++; if (nivel === 0) op.sin++; }
  }
  const ops = [...porOp.values()].filter((x) => x.n);
  const leg = (items) => items.map(([col, t, v]) => `<small><i style="background:${col}"></i>${t} ${pct(v / n)}</small>`).join("");
  const box = (title, segs, items) => `<div class="dn">${donut(segs)}<b>${title}</b>${leg(items)}</div>`;
  $("#charts").innerHTML =
    box("Luz", [{ v: luz0, c: COL.bad }, { v: n - luz0, c: COL.ok }], [[COL.bad, "Sin", luz0], [COL.ok, "Con", n - luz0]]) +
    box("Agua", [{ v: agua0, c: COL.bad }, { v: n - agua0, c: COL.ok }], [[COL.bad, "Sin", agua0], [COL.ok, "Con", n - agua0]]) +
    box("Señal", [{ v: s[0], c: COL.bad }, { v: s[1], c: COL.mid }, { v: s[2], c: COL.ok }], [[COL.bad, "Sin", s[0]], [COL.mid, "Va y viene", s[1]], [COL.ok, "Buena", s[2]]]) +
    (ops.length > 1 ? `<div class="opline">Sin señal: ${ops.filter((x) => x.n >= MIN).map((x) => `<span>${opDot(x.o)}${esc(x.o)} <b>${pct(x.sin / x.n)}</b></span>`).join(" · ")}</div>` : "");
}
/* ---------- evolución por hora (ciudad) ---------- */
let EVO = [], evoAt = 0;
async function loadEvo(force) {
  if (!force && Date.now() - evoAt < 10 * 60000) return renderEvo();
  try {
    if (DEMO) {
      const by = {};
      for (const r of Demo.all()) { const h = new Date(r.created_at); h.setMinutes(0, 0, 0); const k = h.toISOString(); const o = by[k] || (by[k] = { hora: k, reportes: 0, sin_luz: 0, sin_agua: 0 }); o.reportes++; if (!r.luz) o.sin_luz++; if (!r.agua) o.sin_agua++; }
      EVO = Object.values(by);
    } else {
      const { data, error } = await sb.from("evolucion").select("*").order("hora", { ascending: true });
      if (error) throw error; EVO = data || [];
    }
    evoAt = Date.now();
  } catch (e) { console.error(e); }
  renderEvo();
}
function evoSeries() {
  const H = 24, h0 = new Date(); h0.setMinutes(0, 0, 0);
  const by = {}; for (const e of EVO) by[new Date(e.hora).getTime()] = e;
  const out = [];
  for (let i = H - 1; i >= 0; i--) { const t = h0.getTime() - i * 3600e3, e = by[t]; out.push({ t, n: e ? e.reportes : 0, luz: e && e.reportes >= 5 ? e.sin_luz / e.reportes : null, agua: e && e.reportes >= 5 ? e.sin_agua / e.reportes : null }); }
  return out;
}
function renderEvo() {
  const el = $("#evo"); if (!el) return;
  const S = evoSeries(), have = S.filter((x) => x.luz != null);
  if (have.length < 2) { el.innerHTML = `<b>Evolución · últimas 24 h</b><p class="pe">El gráfico aparece cuando haya reportes en al menos 2 horas distintas.</p>`; return; }
  const W = 320, Hh = 120, px = (i) => 36 + (i / (S.length - 1)) * (W - 44), py = (v) => 8 + (1 - v) * (Hh - 26);
  const line = (k, col) => { let d = "", pen = false; S.forEach((x, i) => { if (x[k] == null) { pen = false; return; } d += (pen ? "L" : "M") + px(i).toFixed(1) + " " + py(x[k]).toFixed(1); pen = true; }); return `<path d="${d}" fill="none" stroke="${col}" stroke-width="2.4" stroke-linejoin="round" stroke-linecap="round"/>`; };
  const grid = [0, 0.5, 1].map((v) => `<line x1="36" x2="${W - 8}" y1="${py(v)}" y2="${py(v)}" stroke="var(--line)"/><text x="31" y="${py(v) + 4}" text-anchor="end" font-size="10" fill="var(--mut)">${v * 100}%</text>`).join("");
  const xl = S.map((x, i) => (i % 6 === 5 ? `<text x="${px(i)}" y="${Hh - 4}" text-anchor="middle" font-size="10" fill="var(--mut)">${new Date(x.t).getHours()}h</text>` : "")).join("");
  const last = have[have.length - 1], prev = have.length > 3 ? have[have.length - 4] : have[0];
  const dl = Math.round((last.luz - prev.luz) * 100);
  el.innerHTML = `<b>Evolución · últimas 24 h</b>
    <p class="pe" style="margin-top:2px">Reportes de la última hora sin luz: <b style="color:${COL.bad}">${pct(last.luz)}</b>${dl ? ` · <span style="color:${dl < 0 ? COL.ok : COL.bad}">${dl < 0 ? "▼" : "▲"} ${Math.abs(dl)} puntos en 3 h</span>` : ""}</p>
    <svg viewBox="0 0 ${W} ${Hh}" class="evos" role="img" aria-label="Porcentaje de reportes sin luz y sin agua por hora">${grid}${xl}${line("agua", "#2563eb")}${line("luz", COL.bad)}</svg>
    <small class="pcl"><i class="cd" style="background:${COL.bad}"></i>sin luz <i class="cd" style="background:#2563eb;margin-left:6px"></i>sin agua · % de los reportes de cada hora</small>`;
}

/* ---------- compartir resumen (texto para WhatsApp) ---------- */
function resumenTexto() {
  const all = current(), n = all.length;
  const now = new Date(), hh = String(now.getHours()).padStart(2, "0") + ":" + String(now.getMinutes()).padStart(2, "0");
  const sinLuz = n ? all.filter((r) => !r.luz).length / n : 0, sinAgua = n ? all.filter((r) => !r.agua).length / n : 0;
  const crit = FEATS.map((f) => f.properties.id).filter((id) => AGG[id] && AGG[id].n >= MIN).sort((a, b) => AGG[b].crit - AGG[a].crit).slice(0, 3).map((id) => nomB(BY_ID[id]));
  const S = evoSeries().filter((x) => x.luz != null);
  let tend = "";
  if (S.length >= 4) { const d = Math.round((S[S.length - 1].luz - S[S.length - 4].luz) * 100); if (d) tend = ` · tendencia 3 h: ${d < 0 ? "▼" : "▲"} ${Math.abs(d)} puntos`; }
  const vol = CAMBIOS.filter((c) => c.servicio === "luz" && c.cambio === "volvio" && Date.now() - new Date(c.created_at) < PROG_H * 3600e3).length;
  const arbC = arbolCells(), arb = arbC.length, arbG = arbC.filter((c) => c.max >= 3).length;
  return [`🚦 Encarnación · ${hh} h · ${fmt(n)} vecinos reportaron (${perShort()})`,
    `💡 Sin luz: ${pct(sinLuz)} de los vecinos${tend}`,
    `🚰 Sin agua: ${pct(sinAgua)}`,
    vol ? `✅ A ${fmt(vol)} vecinos les volvió la luz en las últimas ${PROG_H} h` : "",
    recupTxt(true) ? `💚 ${recupTxt(true)}` : "",
    crit.length ? `🔴 Más críticos: ${crit.join(", ")}` : "",
    arb ? `🌳 Árboles caídos en ${fmt(arb)} cuadras${arbG ? ` (${fmt(arbG)} cortan el paso o están sobre cables)` : ""}` : "",
    `Mirá y reportá: ${(C.SITIO_URL || location.origin).replace(/^https?:\/\//, "")}`].filter(Boolean).join("\n");
}
async function compartirResumen() {
  const t = resumenTexto();
  if (navigator.share) { try { await navigator.share({ text: t }); return; } catch (e) { if (e && e.name === "AbortError") return; } }
  window.open("https://wa.me/?text=" + encodeURIComponent(t), "_blank", "noopener");
}

/* ---------- árboles caídos (pregunta del reporte, agrupados por cuadra) ---------- */
function arbolPorBarrio(cells = arbolCells()) {
  const by = {};
  // solo puntos confirmados: 2 o más vecinos reportaron un árbol en la misma zona de ~100 m
  for (const c of cells) { if (!c.conf || !BY_ID[c.barrio_id]) continue; const o = by[c.barrio_id] || (by[c.barrio_id] = { id: c.barrio_id, cuadras: 0, graves: 0, cables: 0 }); o.cuadras++; if (c.max >= 3) o.graves++; if (c.max === 4) o.cables++; }
  return by;
}
// Árboles: se ven los de las últimas 48 h, sin importar el período elegido arriba.
// Vienen del último reporte de cada vecino (si marcó un árbol) y de los árboles marcados aparte (tabla «arboles»).
// v2.4.1: los puntos muy cercanos se unen (es casi siempre el mismo árbol) y por defecto se ven solo los confirmados.
const ARB_H = 48;
let ARB48 = null, arbRAt = 0, arbMAt = 0, arb48Busy = false, arb48Off = false, votosFoto = true;
var ARB_VER = 0;   // sube cada vez que cambian los datos de árboles: así el cálculo se hace una sola vez
const MIS_ARB = [];   // marcados desde este celular: se ven al instante
const tsOf = (o) => o._ts || (o._ts = Date.parse(o.created_at));
const zonaDe = (la, ln) => la.toFixed(3) + "," + ln.toFixed(3);
// identificador corto del celular: 8 caracteres alcanzan para ids largos al azar (los cortos se usan enteros, igual que en la base)
const devKey = (id) => { id = String(id); return id.length > 12 ? id.slice(0, 8) : id; };
const MI_DEV = () => devKey(deviceId);
function arbDeReporte(r) {
  const ex = r.arbol_lat != null && r.arbol_lng != null;
  return { tipo: "arbol", dev: devKey(r.device_id), la: ex ? r.arbol_lat : r.lat, ln: ex ? r.arbol_lng : r.lng, ex, nivel: r.arbol, foto: r.foto || null, created_at: r.created_at, barrio_id: r.barrio_id };
}
function arbDeMarca(m) { return { tipo: tipoDe(m), id: m.id, dev: devKey(m.device_id), la: m.lat, ln: m.lng, ex: true, nivel: m.nivel, levantado: !!m.levantado, foto: m.foto || null, created_at: m.created_at, barrio_id: m.barrio_id }; }
async function loadArb48(force) {
  if (!ARBOL_ON || arb48Off || arb48Busy) return;
  const full = force || !ARB48 || Date.now() - arbRAt > 15 * 60000, marcas = full || Date.now() - arbMAt > 2 * 60000;
  if (!marcas) return;
  arb48Busy = true;
  try {
    const [r, m] = await Promise.all([full ? store.loadArbR() : null, store.loadArbM()]);
    ARB48 = { r: r || (ARB48 ? ARB48.r : []), m }; if (full) arbRAt = Date.now(); arbMAt = Date.now();
    ARB_VER++; arbRefresh();
  } catch (e) { if (!arb48Off) console.error(e); }
  finally { arb48Busy = false; }
}
function arbolFuente() {
  const cut = Date.now() - ARB_H * 3600e3;
  const ms = new Map();
  if (ARB48) for (const m of ARB48.m) ms.set(m.id, m);
  for (const m of MIS_ARB) if (!ms.has(m.id)) ms.set(m.id, m);
  const marcas = [...ms.values()].filter((m) => tsOf(m) >= cut);
  if (!ARB48) return { rs: current().filter((r) => r.arbol > 0).map(arbDeReporte), ms: marcas };   // todavía no llegó la copia (o base sin el parche 17)
  const by = new Map();
  for (const r of ARB48.r) by.set(r.dev, r);
  for (const r of reports.values()) {   // lo que llegó en vivo gana
    const k = devKey(r.device_id), c = by.get(k);
    if (!c || tsOf(r) > tsOf(c)) by.set(k, r.arbol > 0 ? arbDeReporte(r) : { dev: k, nivel: 0, created_at: r.created_at });
  }
  return { rs: [...by.values()].filter((r) => r.nivel > 0 && tsOf(r) >= cut), ms: marcas };
}
let ARB_MEMO = null;
function arbolCells() {
  if (ARB_MEMO && ARB_MEMO.v === ARB_VER && Date.now() - ARB_MEMO.t < 60000) return ARB_MEMO.out;
  const { rs, ms } = arbolFuente(), yo = MI_DEV();
  const RE = 50, RA = 100, CEL = 200, mLa = 111320, mLn = 111320 * Math.cos(-27.33 * Math.PI / 180);
  const dist = (a, b) => Math.hypot((a.la - b.la) * mLa, (a.ln - b.ln) * mLn);
  const idx = new Map(), hk = (la, ln) => [Math.floor(la * mLa / CEL), Math.floor(ln * mLn / CEL)];
  const cerca = (p, R) => {   // marca exacta más cercana a menos de R metros (del mismo tipo de peligro)
    const [a, b] = hk(p.la, p.ln), tp = tipoDe(p); let best = null, bd = R;
    for (let x = -1; x <= 1; x++) for (let y = -1; y <= 1; y++) for (const c of idx.get(a + x + ":" + (b + y)) || []) { if (c.tipo !== tp) continue; const d = dist(p, { la: c.lat, ln: c.lng }); if (d <= bd) { bd = d; best = c; } }
    return best;
  };
  const celda = (la, ln, exacto, barrio_id, t, tipo) => {
    const k = zonaDe(la, ln), bf = exacto ? barrioAt(la, ln) : null;
    const c = { tipo: tipo || "arbol", k, ks: new Set([k]), exacto, lat: exacto ? la : +la.toFixed(3), lng: exacto ? ln : +ln.toFixed(3), devs: new Set(), n: 0, lv: [0, 0, 0, 0, 0], max: 0, ultT: 0, grave: 0, fotos: [], fotoT: {}, desp: [], last: t, barrio_id: bf ? bf.properties.id : barrio_id, mio: false };
    if (exacto) { const [a, b] = hk(la, ln), key = a + ":" + b; (idx.get(key) || idx.set(key, []).get(key)).push(c); }
    return c;
  };
  const sumar = (c, p) => {
    c.devs.add(p.dev); if (p.dev === yo) c.mio = true; c.ks.add(zonaDe(p.la, p.ln));
    // el estado es el del reporte más reciente: si un árbol pasó de cortar la calle a ocupar un carril, se ve así
    c.lv[p.nivel]++; if (tsOf(p) >= c.ultT) { c.ultT = tsOf(p); c.max = p.nivel; } if (p.nivel >= 3) c.grave++;
    if (p.foto && !c.fotos.includes(p.foto)) { c.fotos.push(p.foto); c.fotoT[p.foto] = p.created_at; }
    if (p.created_at > c.last) c.last = p.created_at;
    if (!c.barrio_id) c.barrio_id = p.barrio_id;
  };
  const out = [], grid = {};
  // 1) ubicaciones exactas: a menos de 50 m es el mismo árbol
  const exactos = rs.filter((r) => r.ex).concat(ms.filter((m) => !m.levantado)).sort((a, b) => tsOf(a) - tsOf(b));
  for (const p of exactos) { let c = cerca(p, RE); if (!c) { c = celda(p.la, p.ln, true, p.barrio_id, p.created_at, tipoDe(p)); out.push(c); } sumar(c, p); }
  // 2) reportes «en mi cuadra» (ubicación aproximada): se suman al árbol exacto a menos de 100 m, si hay
  for (const p of rs.filter((r) => !r.ex)) {
    let c = cerca(p, RA);
    if (!c) { const g = zonaDe(p.la, p.ln); c = grid[g]; if (!c) { c = grid[g] = celda(p.la, p.ln, false, p.barrio_id, p.created_at); out.push(c); } }
    sumar(c, p);
  }
  // 3) «ya lo despejamos»: votos (con o sin foto) y árboles marcados como ya despejados
  const porZona = new Map();
  for (const c of out) for (const k of c.ks) if (!porZona.has(k)) porZona.set(k, c);
  const votos = new Map(), levs = new Map(), sueltos = [];
  for (const v of VARB) { const c = porZona.get(v.zona); if (c) (votos.get(c) || votos.set(c, []).get(c)).push(v); }
  for (const m of ms) { if (!m.levantado) continue; const c = cerca(m, RE) || porZona.get(zonaDe(m.la, m.ln)); if (c) (levs.get(c) || levs.set(c, []).get(c)).push(m); else sueltos.push(m); }
  for (const c of out) {
    const tl = Date.parse(c.last), si = new Set(), le = new Set();
    let ultLev = 0, foto = false, ultSi = tl;
    for (const v of votos.get(c) || []) {
      const t = Date.parse(v.created_at); if (t <= tl) continue;
      (v.sigue ? si : le).add(v.device_id); if (v.sigue) ultSi = Math.max(ultSi, t);
      if (!v.sigue) { ultLev = Math.max(ultLev, t); if (v.foto) { foto = true; c.desp.push(v.foto); } }
    }
    for (const m of levs.get(c) || []) { const t = tsOf(m); if (t <= tl) continue; le.add(m.dev); foto = true; ultLev = Math.max(ultLev, t); if (m.foto) c.desp.push(m.foto); }
    c.n = c.devs.size; c.sigue = si.size; c.lev = le.size; c.levFoto = foto; c.act = ultSi;   // última señal de que sigue ahí
    c.levantado = (c.lev >= 2 && c.lev > c.sigue) || foto;    // 2 vecinos distintos, o 1 con foto del después (o marcado como ya despejado)
    c.levReciente = c.levantado && Date.now() - ultLev < 24 * 3600e3; c.ultLev = ultLev;
    c.conf = !c.levantado && (c.n >= 2 || (c.n >= 1 && c.sigue >= 1) || c.fotos.length > 0);   // 2 vecinos, reporte + «sigue ahí», o reporte con foto
  }
  // despejados que nadie había reportado: se registran igual (trabajo de las cuadrillas)
  for (const m of sueltos) {
    const bf = barrioAt(m.la, m.ln), t = tsOf(m), k = zonaDe(m.la, m.ln);
    out.push({ tipo: tipoDe(m), k, ks: new Set([k]), exacto: true, lat: m.la, lng: m.ln, devs: new Set([m.dev]), n: 0, lv: [0, 0, 0, 0, 0], max: 1, grave: 0, fotos: [], fotoT: {}, desp: m.foto ? [m.foto] : [],
      last: m.created_at, act: t, barrio_id: bf ? bf.properties.id : m.barrio_id, sigue: 0, lev: 1, levFoto: true, levantado: true, sinReporte: true, levReciente: Date.now() - t < 24 * 3600e3, ultLev: t, conf: false, mio: m.dev === yo });
  }
  ARB_MEMO = { v: ARB_VER, t: Date.now(), out };
  return out;
}
let VARB = [], votosArbBusy = false, votosArbAt = 0;
async function loadVotosArb() {
  if (votosArbBusy || Date.now() - votosArbAt < 5 * 60000) return;
  votosArbBusy = true;
  try {
    const anteriores = VARB.length;
    const votos = await store.loadVotosArb();
    votosArbAt = Date.now();
    if (!votos.length && !VARB.length) return;
    // Conservar también los votos enviados mientras se descargaban los anteriores.
    VARB = votos.concat(VARB.slice(anteriores)); ARB_VER++;
    arbRefresh(); renderList();
  } catch (e) { console.error(e); }
  finally { votosArbBusy = false; }
}
const arbLayer = L.layerGroup();
let arbOn = false;
const TREE_SVG = '<svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><circle cx="8" cy="6" r="5" fill="#2f7d32"/><rect x="7" y="9" width="2" height="6" rx="1" fill="#6d4c2f"/></svg>';
const BOLT_SVG = '<svg width="10" height="10" viewBox="0 0 10 10" aria-hidden="true"><path d="M5.8 0 1.5 5.6h2.6L3.6 10 8.5 4.2H5.8z" fill="#fff"/></svg>';
const DEMO_FOTOS = {};
const fotoPtUrl = (p) => (DEMO ? DEMO_FOTOS[p] || "" : /^[0-9]{8}\/[0-9a-z-]+\.jpg$/.test(p || "") ? C.SUPABASE_URL + "/storage/v1/object/public/puntos/" + p : "");
const fotoUrl = (p) => (DEMO ? DEMO_FOTOS[p] || "" : /^[0-9a-z/_.-]+$/.test(p || "") ? C.SUPABASE_URL + "/storage/v1/object/public/arboles/" + p : "");
const ARB_MK = {};
// Con el mapa alejado (zoom < 15) los árboles cercanos se agrupan en una burbuja con la cantidad
// y el color del más grave; al tocarla, el mapa se acerca. Menos marcadores = mapa más fluido.
const ARB_ZOOM = 15;
let ARB_POS = {}, limiteArb = null, zoomArb = null;
function renderArboles() {
  const abierto = Object.keys(ARB_MK).find((k) => ARB_MK[k].isPopupOpen());
  arbLayer.clearLayers(); for (const k in ARB_MK) delete ARB_MK[k];
  ARB_POS = {};
  if (!arbOn) return;
  // Dejar un margen para arrastrar sin crear miles de marcadores fuera de pantalla.
  limiteArb = map.getBounds().pad(0.4);
  zoomArb = map.getZoom();
  const yaVote = ls.get("sb_varb", {});
  const todas = arbFiltrar(arbolCells());
  for (const c of todas) ARB_POS[c.k] = [c.lat, c.lng];
  const cells = [];
  if (zoomArb >= ARB_ZOOM) {
    for (const c of todas) if (limiteArb.contains(ARB_POS[c.k])) cells.push(c);
  } else {
    const z = zoomArb, G = 56, grupos = new Map();
    for (const c of todas) {
      if (c.levantado && !AF.lev) continue; // los despejados se ven solo de cerca (salvo con el filtro "Despejados")
      const pt = map.project([c.lat, c.lng], z), key = Math.floor(pt.x / G) + ":" + Math.floor(pt.y / G);
      (grupos.get(key) || grupos.set(key, []).get(key)).push(c);
    }
    for (const g of grupos.values()) {
      if (!g.some((c) => limiteArb.contains(ARB_POS[c.k]))) continue;
      if (g.length === 1) { cells.push(g[0]); continue; }
      const max = Math.max(...g.map((c) => c.max)), sz = g.length < 10 ? 34 : g.length < 100 ? 42 : 50;
      const lat = g.reduce((a, c) => a + c.lat, 0) / g.length, lng = g.reduce((a, c) => a + c.lng, 0) / g.length;
      L.marker([lat, lng], { zIndexOffset: 1000 + max * 100, keyboard: true, title: g.length + " peligros en la calle: tocá para acercar",
        icon: L.divIcon({ className: "", html: `<div class="arb-g" style="width:${sz}px;height:${sz}px;border-color:${ARB_COL[max]}">${g.length}</div>`, iconSize: [sz, sz], iconAnchor: [sz / 2, sz / 2] }) })
        .on("click", () => map.fitBounds(L.latLngBounds(g.map((c) => [c.lat, c.lng])).pad(0.4), { maxZoom: ARB_ZOOM + 1, paddingTopLeft: [10, TOPPAD] }))
        .addTo(arbLayer);
    }
  }
  for (const c of cells.sort((a, b) => a.max - b.max)) {
    const f = BY_ID[c.barrio_id];
    const det = [4, 3, 2, 1].filter((v) => c.lv[v]).map((v) => `${c.lv[v]} ${ARB[v].toLowerCase()}`).join(" · ");
    const P = PEL[c.tipo] || PEL.arbol, ICO = c.tipo === "arbol" ? TREE_SVG : `<span class="pel-i" aria-hidden="true">${P.i}</span>`;
    const fotos = c.fotos.slice(-3).map(fotoUrl).filter(Boolean).map((u) => `<a href="${esc(u)}" target="_blank" rel="noopener"><img src="${esc(u)}" alt="Foto: ${esc(P.t)}" loading="lazy"></a>`).join("");
    const votos = c.sigue || c.lev ? `<div class="m" style="margin-top:4px">${c.sigue ? `${c.sigue} vecino${c.sigue > 1 ? "s" : ""} confirm${c.sigue > 1 ? "an" : "a"} que sigue ahí` : ""}${c.sigue && c.lev ? " · " : ""}${c.lev ? `${c.lev} dice${c.lev > 1 ? "n" : ""} que ya lo levantaron` : ""}</div>` : "";
    const yv = yaVote[c.k] && Date.now() - yaVote[c.k] < 6 * 3600e3;
    const botones = yv ? `<div class="m arbv-ok">Gracias, ya marcaste este peligro.</div>` : `<div class="arbv"><button data-sm="1">Sigue ahí</button><button data-av="0" data-z="${esc(c.k)}">Ya lo levantaron</button></div>
      <div class="arbest" hidden><div class="m">¿Cómo está ahora?</div><button data-av="1" data-z="${esc(c.k)}">Igual que antes</button>${[4, 3, 2, 1].filter((v) => v !== c.max).map((v) => `<button data-an="${v}" data-z="${esc(c.k)}" data-ll="${c.lat.toFixed(5)},${c.lng.toFixed(5)}"><i style="background:${ARB_COL[v]}"></i>Ahora: ${esc(ARB[v].toLowerCase())}</button>`).join("")}</div>`;
    const ir = `<a class="ir" href="https://www.google.com/maps/dir/?api=1&destination=${c.lat.toFixed(5)},${c.lng.toFixed(5)}" target="_blank" rel="noopener">Cómo llegar ↗</a>`;
    const img = (u, t) => `<figure><a href="${esc(u)}" target="_blank" rel="noopener"><img src="${esc(u)}" alt="${t}" loading="lazy"></a><figcaption>${t}</figcaption></figure>`;
    const antes = c.fotos.map(fotoUrl).filter(Boolean).slice(-1)[0], despues = c.desp.map(fotoUrl).filter(Boolean).slice(-1)[0];
    const ad = antes || despues ? `<div class="ad">${antes ? img(antes, "Antes") : ""}${despues ? img(despues, "Después") : ""}</div>` : "";
    const quien = c.sinReporte ? "Registrado como despejado por un vecino o una cuadrilla." : c.levFoto ? "Confirmado con foto del lugar despejado." : `${c.lev} vecinos confirmaron que ya no está.`;
    ARB_MK[c.k] = L.marker([c.lat, c.lng], { zIndexOffset: c.levantado ? -100 : c.max * 100, icon: L.divIcon({ className: "", html: c.levantado
        ? `<div class="arb-m lev">${ICO}<i class="chk">✓</i></div>`
        : `<div class="arb-m${c.conf ? "" : " nc"}" style="border-color:${ARB_COL[c.max]}">${ICO}${c.max === 4 && c.tipo !== "cable" ? `<i class="bolt">${BOLT_SVG}</i>` : ""}${c.n > 1 ? `<b>${c.n}</b>` : ""}</div>`, iconSize: [30, 30], iconAnchor: [15, 15] }) })
      .bindPopup(c.levantado
        ? `<div class="pp"><h3 style="color:#1f9d55">✓ ${esc(P.t)} · despejado</h3><div class="m">${f ? esc(nomB(f)) : "Encarnación"} · ${ago(new Date(c.ultLev).toISOString())}</div><div>${quien}</div>${ad}${c.levFoto ? "" : votos}${yv || c.sinReporte ? "" : `<div class="arbv"><button data-av="1" data-z="${esc(c.k)}">Sigue ahí</button></div>`}</div>`
        : `<div class="pp"><h3>${P.i} ${esc(P.t)} · <span style="color:${ARB_COL[c.max]}">${esc(ARB[c.max].toLowerCase())}</span></h3><div class="m">${f ? esc(nomB(f)) : "Encarnación"} · ${c.act > Date.parse(c.last) ? "último «sigue ahí»" : "último reporte"} ${ago(new Date(c.act).toISOString())}</div>
        <div>Reportado por ${c.n} vecino${c.n > 1 ? "s" : ""}: ${esc(det)}.</div>${votos}${botones}
        <button class="desp" data-desp="${esc(c.k)}">📷 Ya lo despejamos · foto del después</button>
        ${fotos ? `<div class="pfotos">${fotos}</div>` : ""}
        <div class="m" style="margin-top:6px">${c.exacto ? "Ubicación marcada por un vecino." : "Ubicación aproximada (cuadra)."} ${ir}</div></div>`, { maxWidth: 280, autoPanPaddingTopLeft: [10, TOPPAD] }).addTo(arbLayer);
  }
  if (abierto && ARB_MK[abierto] && map.getBounds().contains(ARB_POS[abierto])) ARB_MK[abierto].openPopup();
}
document.addEventListener("click", async (e) => {
  const sm = e.target.closest("[data-sm]");
  if (sm) {
    const box = sm.closest(".pp").querySelector(".arbest");
    if (box) { box.hidden = !box.hidden; sm.setAttribute("aria-pressed", !box.hidden); }
    // el cartel creció hacia arriba: se mueve el mapa para que entre entero debajo de la barra
    const pop = sm.closest(".leaflet-popup"), mc = map.getContainer().getBoundingClientRect();
    if (pop) { const top = pop.getBoundingClientRect().top - mc.top, lim = TOPPAD + 8; if (top < lim) map.panBy([0, top - lim]); }
    return;
  }
  const an = e.target.closest("[data-an]");
  if (an) {   // sigue ahí pero cambió: se marca de nuevo en el mismo lugar con el estado de ahora
    const z = an.dataset.z, [la, ln] = an.dataset.ll.split(",").map(Number), box = an.closest(".arbest");
    box.querySelectorAll("button").forEach((x) => (x.disabled = true));
    try {
      const row = await store.insertArbol({ device_id: deviceId, lat: la, lng: ln, nivel: +an.dataset.an, levantado: false, foto: null });
      MIS_ARB.push(arbDeMarca(row)); ARB_VER++;
      const yv = ls.get("sb_varb", {}); yv[z] = Date.now(); ls.set("sb_varb", yv);
      map.closePopup(); arbRefresh(); renderList();
      setTimeout(() => { const m = ARB_MK[z]; if (m) m.openPopup(); }, 150);
    } catch (x) {
      box.querySelectorAll("button").forEach((y) => (y.disabled = false));
      box.insertAdjacentHTML("beforeend", `<div class="m" style="color:#d7263d">${esc(x.message || "No se pudo guardar.")}</div>`);
    }
    return;
  }
  const b = e.target.closest("[data-av]"); if (!b) return;
  const z = b.dataset.z, sigue = b.dataset.av === "1";
  const caja = b.closest(".arbv") || b.closest(".arbest");
  caja.querySelectorAll("button").forEach((x) => (x.disabled = true));
  try {
    const row = await store.insertVotoArb({ device_id: deviceId, zona: z, sigue });
    VARB.push({ ...row, device_id: deviceId }); ARB_VER++;
    const yv = ls.get("sb_varb", {}); yv[z] = Date.now(); ls.set("sb_varb", yv);
    map.closePopup(); arbRefresh(); renderList();
    setTimeout(() => { const m = ARB_MK[z]; if (m) m.openPopup(); }, 150);
  } catch (x) {
    const box = caja; box.querySelectorAll("button").forEach((y) => (y.disabled = false));
    box.insertAdjacentHTML("afterend", `<div class="m" style="color:#d7263d">${esc(x.message || "No se pudo guardar.")}</div>`);
  }
});
function setArb(on) {
  arbOn = on; arbOn ? arbLayer.addTo(map) : arbLayer.remove();
  if (arbOn) { loadVotosArb(); loadArb48(); }
  const ch = $("#arbChip"); if (ch) ch.setAttribute("aria-pressed", arbOn);
  renderArboles(); renderArbRes(); renderArbBar(); renderMap(false); saveCapas();
}
function arbRefresh() { renderArboles(); renderArbRes(); renderArbBar(); if ($("#sheetRuta").classList.contains("show")) renderRuta(); }

/* ---------- filtro de árboles y lista para cuadrillas (v2.4) ---------- */
const AF = { niv: new Set(), lev: false, foto: false, sc: false, h: 24 };   // h: antigüedad máxima (último reporte o «sigue ahí»)   // sc: mostrar también los de un solo reporte     // niv: c (sobre cables), r (corta el paso), a (carril), v (vereda)
const nivDe = (c) => (c.max === 4 ? "c" : c.max === 3 ? "r" : c.max === 2 ? "a" : "v");
function arbFiltrar(todas) {
  return todas.filter((c) => {
    if (AF.lev) return c.levantado && Date.now() - c.ultLev < AF.h * 3600e3;
    if (!c.levantado && Date.now() - c.act > AF.h * 3600e3) return false;      // más viejo que lo elegido
    if (c.levantado) return !AF.niv.size && !AF.foto && c.levReciente;   // despejados en las últimas 24 h, en gris
    if (!c.conf && !c.mio && !AF.sc) return false;                       // un solo reporte: solo con «Sin confirmar»
    if (AF.niv.size && !AF.niv.has(nivDe(c))) return false;
    if (AF.foto && !c.fotos.length) return false;
    return true;
  });
}
function renderArbBar() {
  const el = $("#arbBar"); if (!el) return;
  const antes = el.hidden; el.hidden = !arbOn;
  if (!arbOn) { if (!antes) layout(); return; }
  const todas = arbolCells(), hOk = (c) => Date.now() - c.act <= AF.h * 3600e3;
  const pend = todas.filter((c) => !c.levantado && hOk(c) && (AF.sc || c.conf || c.mio)), sinc = todas.filter((c) => !c.levantado && hOk(c) && !c.conf && !c.mio).length, lista = arbFiltrar(todas).filter((c) => (AF.lev ? c.levantado : !c.levantado));
  const sl = el.scrollLeft;
  el.innerHTML = `<button class="add" id="abAdd">＋ Marcar peligro</button><button class="lst" id="abRuta">Lista (${fmt(lista.length)}) ›</button><button id="abYo">📍 Cerca mío</button><select id="abH" aria-label="Antigüedad">${[6, 12, 24, 48].map((h) => `<option value="${h}"${AF.h === h ? " selected" : ""}>Últimas ${h} h</option>`).join("")}</select>` +
    [["c", "⚡ Cables", ARB_COL[4]], ["r", "Corta el paso", ARB_COL[3]], ["a", "Carril", ARB_COL[2]], ["v", "Vereda o paseo", ARB_COL[1]]].map(([k, t, col]) => `<button data-af="${k}" aria-pressed="${AF.niv.has(k)}"><i style="background:${col}"></i>${t} ${fmt(pend.filter((c) => nivDe(c) === k).length)}</button>`).join("") +
    `<button data-af="foto" aria-pressed="${AF.foto}">Con foto</button><button data-af="sc" aria-pressed="${AF.sc}" title="Puntos con un solo reporte, sin confirmar">Sin confirmar ${fmt(sinc)}</button><button data-af="lev" aria-pressed="${AF.lev}">✓ Despejados ${fmt(todas.filter((c) => c.levantado && Date.now() - c.ultLev < AF.h * 3600e3).length)}</button>`;
  el.scrollLeft = sl;
  if (antes) layout();
}
document.addEventListener("click", (e) => {
  const f = e.target.closest("#arbBar [data-af]");
  if (f) {
    const k = f.dataset.af;
    if (k === "lev") { AF.lev = !AF.lev; if (AF.lev) { AF.niv.clear(); AF.foto = false; } }
    else if (k === "foto") { AF.foto = !AF.foto; AF.lev = false; }
    else if (k === "sc") { AF.sc = !AF.sc; AF.lev = false; }
    else { AF.niv.has(k) ? AF.niv.delete(k) : AF.niv.add(k); AF.lev = false; }
    arbRefresh(); return;
  }
  if (e.target.closest("#abAdd")) abrirArbolForm();
  if (e.target.closest("#abYo")) cercaMio();
  if (e.target.closest("#abRuta")) openRuta();
});
document.addEventListener("change", (e) => {
  if (e.target.id === "abH") { AF.h = +e.target.value; arbRefresh(); }
});

// «Cerca mío»: punto azul con tu ubicación y el mapa centrado en ~500 m a la redonda
const yoLayer = L.layerGroup();
function cercaMio() {
  if (!navigator.geolocation) return avisoArb("Este celular no permite usar el GPS.");
  const b = $("#abYo"); if (b) b.textContent = "📍 Buscando…";
  navigator.geolocation.getCurrentPosition((p) => {
    const { latitude: la, longitude: ln, accuracy } = p.coords;
    if (la < BBOX.s || la > BBOX.n || ln < BBOX.w || ln > BBOX.e) { renderArbBar(); return avisoArb("Tu ubicación está fuera de Encarnación."); }
    RUTA_POS = [la, ln];
    yoLayer.clearLayers();
    L.circle([la, ln], { radius: Math.min(accuracy, 300), color: "#2563eb", weight: 1, fillOpacity: 0.08, interactive: false }).addTo(yoLayer);
    L.circleMarker([la, ln], { radius: 8, color: "#fff", weight: 3, fillColor: "#2563eb", fillOpacity: 1, interactive: false }).addTo(yoLayer);
    yoLayer.addTo(map);
    map.setView([la, ln], 16);
    renderArbBar();
  }, () => { renderArbBar(); avisoArb("No pudimos usar el GPS. Revisá que el navegador tenga permiso de ubicación."); },
  { enableHighAccuracy: true, timeout: 15000, maximumAge: 30000 });
}
// lista de árboles: por cercanía, urgencia o barrio, con «Cómo llegar» y ruta de varias paradas en Google Maps
let RUTA_ORD = "cerca", RUTA_POS = null;
const fmtDist = (d) => (d < 1000 ? Math.round(d / 10) * 10 + " m" : (d / 1000).toFixed(d < 10000 ? 1 : 0).replace(".", ",") + " km");
function openRuta() {
  openSheet("#sheetRuta"); renderRuta();
  if (navigator.geolocation) navigator.geolocation.getCurrentPosition((p) => { RUTA_POS = [p.coords.latitude, p.coords.longitude]; renderRuta(); }, () => {}, { enableHighAccuracy: true, timeout: 10000, maximumAge: 60000 });
}
function rutaItems() {
  const ctr = map.getCenter(), pos = RUTA_POS || [ctr.lat, ctr.lng];
  const it = arbFiltrar(arbolCells()).filter((c) => (AF.lev ? c.levantado : !c.levantado)).map((c) => ({ c, d: distM(pos, [c.lat, c.lng]), b: BY_ID[c.barrio_id] ? nomB(BY_ID[c.barrio_id]) : "" }));
  if (RUTA_ORD === "cerca") it.sort((a, b) => a.d - b.d);
  else if (RUTA_ORD === "rec") it.sort((a, b) => (b.c.levantado ? b.c.ultLev : b.c.act) - (a.c.levantado ? a.c.ultLev : a.c.act));
  else if (RUTA_ORD === "urg") it.sort((a, b) => b.c.max - a.c.max || (b.c.conf - a.c.conf) || a.d - b.d);
  else it.sort((a, b) => a.b.localeCompare(b.b, "es") || b.c.max - a.c.max);
  return { it, pos };
}
function filtroTxt() {
  if (AF.lev) return "despejados";
  const n = { c: "sobre cables", r: "cortan el paso", a: "ocupan un carril", v: "en la vereda o paseo central" }, ks = [...AF.niv].map((k) => n[k]);
  return (ks.length ? ks.join(" y ") : "todos los pendientes") + (AF.foto ? ", con foto" : "") + (AF.sc ? ", incluye sin confirmar" : ", confirmados");
}
function renderRuta() {
  const { it } = rutaItems(), MAX = 150;
  $$("#rutaOrd [data-ro]").forEach((b) => b.setAttribute("aria-pressed", b.dataset.ro === RUTA_ORD));
  $("#rutaSub").textContent = `${fmt(it.length)} peligros · ${filtroTxt()} · últimas ${AF.h} h. Distancias desde ${RUTA_POS ? "tu ubicación" : "el centro del mapa"}.${AF.niv.size || AF.foto || AF.lev ? "" : " Para ver solo los urgentes, elegí «Corta el paso» o «Cables» arriba del mapa."}`;
  const go = $("#rutaGo"); go.disabled = !it.length; go.hidden = AF.lev;
  go.textContent = `Ruta en Google Maps · ${Math.min(10, it.length) === 1 ? "1 parada" : `${Math.min(10, it.length)} paradas`}`;
  $("#rutaList").innerHTML = it.slice(0, MAX).map(({ c, d, b }) => {
    const u = c.fotos.concat(c.desp).map(fotoUrl).filter(Boolean).slice(-1)[0];
    const P = PEL[c.tipo] || PEL.arbol, t = c.levantado ? "✓ Despejado" : ARB[c.max];
    return `<li><i class="c" style="background:${c.levantado ? "#9aa3ad" : ARB_COL[c.max]}"></i><div class="t"><b>${P.i} ${esc(P.t)}</b> · ${esc(t)}${c.max === 4 && !c.levantado && c.tipo !== "cable" ? " ⚡" : ""}<small>${esc(b || "Encarnación")} · ${fmtDist(d)} · ${ago(new Date(c.levantado ? c.ultLev : c.act).toISOString())}${!c.levantado && !c.conf ? " · 1 reporte" : ""}</small></div>
      <div class="b">${u ? `<img src="${esc(u)}" alt="" loading="lazy">` : ""}<button data-rv="${esc(c.k)}">Ver</button><a href="https://www.google.com/maps/dir/?api=1&destination=${c.lat.toFixed(5)},${c.lng.toFixed(5)}" target="_blank" rel="noopener">Ir ↗</a></div></li>`;
  }).join("") + (it.length > MAX ? `<li class="rmore">Se muestran los primeros ${MAX}. Descargá el CSV para verlos todos.</li>` : it.length ? "" : `<li class="rmore">No hay peligros con este filtro.</li>`);
}
document.addEventListener("click", (e) => {
  const o = e.target.closest("#rutaOrd [data-ro]"); if (o) { RUTA_ORD = o.dataset.ro; renderRuta(); return; }
  const v = e.target.closest("[data-rv]");
  if (v) { const k = v.dataset.rv, pos = ARB_POS[k] || (() => { const c = arbolCells().find((x) => x.k === k); return c && [c.lat, c.lng]; })(); closeSheets(); if (!arbOn) setArb(true); if (pos) { map.setView(pos, 17); setTimeout(() => { const m = ARB_MK[k]; if (m) m.openPopup(); }, 450); } return; }
  if (e.target.closest("#rutaGo")) {
    const { it, pos } = rutaItems(); let pts = it.map((x) => x.c);
    if (RUTA_ORD === "cerca") {   // recorrido simple: siempre al más cercano del anterior
      const rest = pts.slice(0, 25), out = []; let cur = pos;
      while (out.length < 10 && rest.length) { let bi = 0; rest.forEach((c, i) => { if (distM(cur, [c.lat, c.lng]) < distM(cur, [rest[bi].lat, rest[bi].lng])) bi = i; }); const c = rest.splice(bi, 1)[0]; out.push(c); cur = [c.lat, c.lng]; }
      pts = out;
    } else pts = pts.slice(0, 10);
    if (!pts.length) return;
    const ll = (c) => c.lat.toFixed(5) + "," + c.lng.toFixed(5), last = pts[pts.length - 1];
    const url = "https://www.google.com/maps/dir/?api=1" + (RUTA_POS ? "&origin=" + RUTA_POS.map((x) => x.toFixed(5)).join(",") : "") + "&destination=" + ll(last) +
      (pts.length > 1 ? "&waypoints=" + encodeURIComponent(pts.slice(0, -1).map(ll).join("|")) : "") + "&travelmode=driving";
    window.open(url, "_blank", "noopener");
  }
  if (e.target.closest("#rutaCsv")) {
    const { it } = rutaItems();
    const rows = it.map(({ c, d, b }) => ({ peligro: (PEL[c.tipo] || PEL.arbol).t, estado: c.levantado ? "despejado" : ARB[c.max].toLowerCase(), lat: c.lat, lng: c.lng, barrio: b, distancia_m: Math.round(d),
      vecinos_que_reportan: c.n, confirmado: c.conf ? "sí" : "no", ultimo_reporte: localIso(c.last), despejado: c.levantado ? localIso(new Date(c.ultLev).toISOString()) : "",
      google_maps: `https://maps.google.com/?q=${c.lat},${c.lng}`, fotos_antes: c.fotos.map(fotoUrl).filter(Boolean).join(" "), fotos_despues: c.desp.map(fotoUrl).filter(Boolean).join(" ") }));
    save(`peligros-${filtroTxt().replace(/[^a-záéíóúñ]+/gi, "-")}-${stamp()}.csv`, csv(toTable(rows)), "text/csv;charset=utf-8");
  }
});

// «Ya lo despejamos» con foto del después: alcanza una sola persona para darlo por despejado
const despIn = Object.assign(document.createElement("input"), { type: "file", accept: "image/*", hidden: true });
document.body.appendChild(despIn);
let despZ = null;
function avisoArb(msg, ok) {
  let t = $("#arbToast"); if (!t) { t = document.createElement("div"); t.id = "arbToast"; t.setAttribute("role", "status"); document.body.appendChild(t); }
  t.textContent = msg; t.className = ok ? "ok show" : "show"; clearTimeout(t._h); t._h = setTimeout(() => t.classList.remove("show"), 4500);
}
document.addEventListener("click", (e) => {
  const b = e.target.closest("[data-desp]"); if (!b) return;
  if (!votosFoto) { avisoArb("Todavía no se puede subir la foto del después. Usá «Ya lo levantaron»."); return; }
  despZ = b.dataset.desp; despIn.value = ""; despIn.click();
});
despIn.addEventListener("change", async () => {
  const f = despIn.files && despIn.files[0], z = despZ; if (!f || !z) return;
  avisoArb("Subiendo la foto…", true);
  try {
    const path = await subirFoto(await comprimirFoto(f));
    const row = await store.insertVotoArb({ device_id: deviceId, zona: z, sigue: false, foto: path });
    VARB.push({ ...row, device_id: deviceId }); ARB_VER++;
    map.closePopup(); arbRefresh(); renderList();
    avisoArb("Listo: el árbol quedó como despejado. Gracias.", true);
    setTimeout(() => { const m = ARB_MK[z]; if (m) m.openPopup(); }, 200);
  } catch (x) { console.error(x); avisoArb(x && x.message && !/storage|Bucket|JWT/i.test(x.message) ? x.message : "No se pudo subir la foto. Probá de nuevo en un rato."); }
});
function renderArbRes(cells) {
  const el = $("#arbRes"); if (!el || !ARBOL_ON) { if (el) el.hidden = true; return; }
  if (el.parentElement.hidden) return;
  const todas = cells || arbolCells(), cs = todas.filter((c) => c.conf), levOk = todas.filter((c) => c.levReciente).length, cnt = (v) => cs.filter((c) => c.max === v).length;
  const lev = CAMBIOS.filter((c) => c.servicio === "arbol" && Date.now() - new Date(c.created_at) < view.hours * 3600e3).length;
  el.hidden = false;
  const top = Object.values(arbolPorBarrio(todas)).sort((a, b) => b.graves - a.graves || b.cuadras - a.cuadras).slice(0, 8);
  const rank = top.length ? `<table class="arbt"><thead><tr><th>Barrio</th><th>Confirmados</th><th>Urgentes*</th></tr></thead><tbody>${top.map((o) => `<tr data-id="${esc(o.id)}"><td>${esc(nomB(BY_ID[o.id]))}</td><td>${o.cuadras}</td><td style="color:${o.graves ? COL.bad : "inherit"}">${o.graves}</td></tr>`).join("")}</tbody></table><small class="pcl">Confirmados: puntos de ~100 m con 2 reportes, o 1 reporte y otro vecino que confirmó que sigue ahí. *Cortan todo el paso o están sobre cables. Tocá un barrio para verlo en el mapa.</small>` : "";
  const fotos = todas.flatMap((c) => c.fotos.map((f) => ({ f, t: c.fotoT[f] || c.last, c }))).sort((a, b) => (a.t < b.t ? 1 : -1)).slice(0, 8)
    .map((x) => ({ ...x, u: fotoUrl(x.f) })).filter((x) => x.u);
  const gal = fotos.length ? `<div class="gal-h">Fotos recientes</div><div class="gal">${fotos.map((x) => `<button data-k="${esc(x.c.k)}" style="border-color:${ARB_COL[x.c.max]}" aria-label="Ver en el mapa"><img src="${esc(x.u)}" alt="${esc((PEL[x.c.tipo] || PEL.arbol).t)}" loading="lazy"></button>`).join("")}</div>` : "";
  el.innerHTML = `<b>Peligros en la calle · las últimas 48 h</b><p class="pe">${STATS && STATS.arb_conf != null ? `En toda la ciudad hay <b>${fmt(STATS.arb_conf)}</b> puntos con árboles caídos confirmados por 2 o más vecinos (<a href="informe.html" target="_blank" rel="noopener">informe en vivo</a>). ` : ""}${cs.length ? `En las últimas 48 h: <b>${fmt(cs.length)}</b> puntos confirmados, <b style="color:${COL.bad}">${fmt(cnt(4))}</b> sobre cables, <b style="color:${COL.bad}">${fmt(cnt(3))}</b> cortan el paso, <b>${fmt(cnt(2))}</b> ocupan un carril y <b>${fmt(cnt(1))}</b> en la vereda.` : `En las últimas 48 h todavía no hay puntos confirmados por 2 o más vecinos.`}${todas.length > cs.length + levOk ? ` En el mapa se ven también ${fmt(todas.length - cs.length - levOk)} puntos con un solo reporte.` : ""}${levOk ? ` <span style="color:${COL.ok}">✓ ${fmt(levOk)} levantados según los vecinos</span>.` : ""} <button class="lk" id="arbVer">${arbOn ? "Ocultar del mapa" : "Ver en el mapa"}</button></p>${rank}${gal}`;
}
document.addEventListener("click", (e) => {
  if (e.target.closest("#arbVer")) { setArb(!arbOn); if (arbOn) closeSheets(); }
  if (e.target.closest("#arbChip")) setArb(!arbOn);
  const tr = e.target.closest(".arbt tr[data-id]");
  if (tr) { closeSheets(); setArb(true); const l = layer.getLayers().find((x) => x.feature.properties.id === tr.dataset.id); if (l) map.fitBounds(l.getBounds(), { paddingTopLeft: [20, TOPPAD], paddingBottomRight: [20, 100], maxZoom: 16 }); }
  const g = e.target.closest(".gal button[data-k]");
  if (g) { closeSheets(); setArb(true); const pos = ARB_POS[g.dataset.k]; if (pos) { map.setView(pos, 17); setTimeout(() => { const m = ARB_MK[g.dataset.k]; if (m) m.openPopup(); }, 450); } }
  if (e.target.closest("#shareRes")) compartirResumen();
});

// recuperación (parche 16): de los que reportaron sin luz y volvieron a actualizar, cuántos ya tienen luz
const PROG_H = 6;
function recupTxt(corto) {
  const r = STATS && STATS.recup, hay = r && r.actualizaron >= 30 && r.recuperaron;
  const p = hay ? r.recuperaron / r.actualizaron : 0, de10 = Math.round(p * 10);
  const cuanto = de10 >= 1 ? `${de10} de cada 10` : `${Math.round(p * 100)}%`;
  if (corto) return hay ? `${cuanto} vecinos que actualizaron su reporte ya recuperaron la luz (${fmt(r.recuperaron)} hogares)` : "";
  // el pedido de actualizar va siempre: es lo que hace que el mapa se pinte de verde
  return `<div class="rcp">${hay ? `<b>${cuanto}</b> vecinos que actualizaron su reporte ya recuperaron la luz<small>${fmt(r.recuperaron)} hogares en total. Si te volvió, actualizá: así tu barrio se pinta de verde.</small>` : `Si te volvió la luz, actualizá tu reporte: así tu barrio se pinta de verde.`}
    <div class="cta"><button id="rcpYo">Actualizar mi reporte</button><button class="g" id="rcpVec">Pedir a vecinos que actualicen</button></div></div>`;
}
document.addEventListener("click", async (e) => {
  if (e.target.closest("#rcpYo")) { closeSheets(); $("#openReport").click(); }
  if (e.target.closest("#rcpVec")) {
    const url = shareUrl || location.href, text = C.TEXTO_ACTUALIZAR || C.TEXTO_COMPARTIR || "";
    if (navigator.share) { try { await navigator.share({ text, url }); return; } catch (err) { if (err && err.name === "AbortError") return; } }
    window.open("https://wa.me/?text=" + encodeURIComponent(text + " " + url), "_blank", "noopener");
  }
});
function renderProgreso(cells) {
  const el = $("#prog"); if (!el) return;
  const cut = Date.now() - PROG_H * 3600e3, per = `las últimas ${PROG_H} h`;
  const rec = CAMBIOS.filter((c) => new Date(c.created_at).getTime() >= cut);
  const n = (sv, cb) => rec.filter((c) => c.servicio === sv && c.cambio === cb).length;
  const arbVot = cells.filter((c) => c.levantado && c.ultLev >= cut).length;
  const luzV = n("luz", "volvio"), aguaV = n("agua", "volvio"), senV = n("senal", "mejoro"), arbL = n("arbol", "levantado") + arbVot, luzC = n("luz", "se_corto");
  if (!luzV && !aguaV && !senV && !arbL) {
    el.innerHTML = `<b>Buenas noticias</b>${recupTxt()}<p class="pe">En ${per} todavía no hay cambios positivos. Cuando vuelva la luz o el agua, actualizá tu reporte: así se ve el progreso.</p>`; return;
  }
  const net = {};
  for (const c of rec) if (c.servicio === "luz" && BY_ID[c.barrio_id]) net[c.barrio_id] = (net[c.barrio_id] || 0) + (c.cambio === "volvio" ? 1 : -1);
  const top = Object.entries(net).filter(([, v]) => v > 0).sort((a, b) => b[1] - a[1]).slice(0, 2);
  const otros = [aguaV && `▲ ${fmt(aguaV)} el agua`, senV && `▲ ${fmt(senV)} la señal`, arbL && `${fmt(arbL)} árbol${arbL > 1 ? "es" : ""} levantado${arbL > 1 ? "s" : ""}`].filter(Boolean);
  el.innerHTML = `<b>Buenas noticias</b>${recupTxt()}
    <small class="bnp">En ${per}</small>
    <div class="bn"><span>▲ ${fmt(luzV)}</span> hogar${luzV === 1 ? "" : "es"} recuperaron la luz</div>
    ${otros.length ? `<div class="bn2">${otros.join(" · ")}</div>` : ""}
    ${top.length ? `<div class="ptop">Barrios que más mejoran: ${top.map(([id, v]) => `<button data-id="${esc(id)}">${esc(nomB(BY_ID[id]))} <b>+${v}</b></button>`).join("")}</div>` : ""}
    ${luzC ? `<small class="pcl">En el mismo período, ${fmt(luzC)} hogar${luzC === 1 ? "" : "es"} volvieron a perder la luz.</small>` : ""}`;
}
$("#prog").addEventListener("click", onPickBarrio);
$("#sort").addEventListener("change", (e) => { view.sort = e.target.value; renderList(); });
$("#colF").addEventListener("click", (e) => {
  const b = e.target.closest("[data-c]"); if (!b) return;
  view.col = b.dataset.c; $$("#colF [data-c]").forEach((x) => x.setAttribute("aria-pressed", x === b)); renderList();
});
// Compartir sólo filtros y el barrio que se abrió, nunca las coordenadas del mapa.
const VISTA_HASH = "#mapa?";
function enlaceVista(f) {
  const url = new URL(shareUrl || location.href, location.href);
  url.search = "";
  url.hash = "";
  const p = new URLSearchParams();
  if (f) p.set("barrio", f.properties.id);
  if (view.mode !== "general") p.set("servicio", view.mode);
  if (view.mode === "senal" && view.op) p.set("operadora", view.op);
  if (view.hours !== 2) p.set("horas", String(view.hours));
  if (p.toString()) url.hash = VISTA_HASH + p;
  return url.href;
}
function leerVistaCompartida() {
  if (!location.hash.startsWith(VISTA_HASH)) return null;
  const p = new URLSearchParams(location.hash.slice(VISTA_HASH.length));
  const servicio = p.get("servicio"), op = p.get("operadora"), h = p.get("horas");
  const mode = $$("[data-mode]").some((b) => b.dataset.mode === servicio) ? servicio : "general";
  const hours = [...$("#win").options].some((o) => o.value === h) ? Number(h) : 2;
  const id = p.get("barrio");
  const barrio = Object.hasOwn(BY_ID, id) ? BY_ID[id] : null;
  return { mode, op: mode === "senal" && OPS.includes(op) ? op : "", hours, barrio };
}
// Compartir: botones grandes para cada red, con el hashtag y el link
$("#shareTop").addEventListener("click", () => {
  const url = enlaceVista(popupFeat), tag = C.HASHTAG ? "#" + C.HASHTAG : "";
  const text = [C.TEXTO_COMPARTIR || "", tag].filter(Boolean).join(" "), todo = text + "\n" + url, e = encodeURIComponent;
  $("#shTxt").textContent = todo;
  $("#shWa").href = "https://wa.me/?text=" + e(todo);
  $("#shFb").href = "https://www.facebook.com/sharer/sharer.php?u=" + e(url) + (tag ? "&hashtag=" + e(tag) : "");
  $("#shX").href = "https://x.com/intent/post?text=" + e(C.TEXTO_COMPARTIR || "") + "&url=" + e(url) + (C.HASHTAG ? "&hashtags=" + e(C.HASHTAG) : "");
  $("#shTg").href = "https://t.me/share/url?url=" + e(url) + "&text=" + e(text);
  $("#shNota").textContent = "Para Instagram: tocá «Copiar texto y link» y pegalo en tu historia o publicación.";
  $("#shCopy").onclick = async () => {
    let ok = false;
    try { await navigator.clipboard.writeText(todo); ok = true; } catch (x) {}
    $("#shNota").textContent = ok ? "¡Copiado! Ahora pegalo donde quieras (mantené apretado y tocá «Pegar»)." : "No se pudo copiar solo. Mantené apretado el texto de arriba para copiarlo.";
  };
  const mas = $("#shMas"); mas.hidden = !navigator.share;
  mas.onclick = async () => { try { await navigator.share({ title: document.title, text, url }); } catch (x) {} };
  openSheet("#sheetShare");
});
function renderStatsBox() {
  if (!STATS) return;
  $("#statsAll").textContent = `En total: ${fmt(STATS.vecinos)} vecinos reportaron y actualizaron ${fmt(Math.max(0, STATS.reportes - STATS.vecinos))} veces.` ;
}
function onPickBarrio(e) {
  const b = e.target.closest("button[data-id]"); if (!b) return;
  const f = BY_ID[b.dataset.id];
  closeSheets();
  const l = layer.getLayers().find((x) => x.feature === f);
  map.fitBounds(l.getBounds(), { paddingTopLeft: [20, 140], paddingBottomRight: [20, 100], maxZoom: 15 });
  setTimeout(() => openPopup(f), 350);
}
$("#rk").addEventListener("click", onPickBarrio);
$("#rkNd").addEventListener("click", onPickBarrio);
$("#q").addEventListener("input", renderRanking);

let rt = null;
function scheduleRender() { clearTimeout(rt); rt = setTimeout(render, 250); }
function render(actualizarArboles = true) {
  const all = current();
  AGG = aggregate(all);
  renderMap();
  if (arbOn && actualizarArboles) renderArboles();
  renderList(false, all); renderLive();
  clearTimeout(nudgeT); nudgeT = setTimeout(() => { try { nudgeCheck(); } catch (e) {} }, 4000);
}
let nudgeT = null;

/* ---------- filtros ---------- */
function reflejarFiltros() {
  $$("[data-mode]").forEach((b) => b.setAttribute("aria-pressed", b.dataset.mode === view.mode));
  $("#ops").classList.toggle("show", view.mode === "senal");
  $$("[data-op]").forEach((b) => b.setAttribute("aria-pressed", b.dataset.op === view.op));
}
function aplicarVistaCompartida({ mode, op, hours }) {
  Object.assign(view, { mode, op, hours });
  $("#win").value = String(hours);
  reflejarFiltros();
}
$("#ops").innerHTML = ['<button class="chip sm" data-op="" aria-pressed="true">Todas</button>', ...OPS.map((o) => `<button class="chip sm" data-op="${esc(o)}" aria-pressed="false">${opDot(o)}${esc(o)}</button>`)].join("");
$$("[data-mode]").forEach((b) => b.addEventListener("click", () => {
  view.mode = b.dataset.mode;
  if (view.mode !== "senal") view.op = "";
  reflejarFiltros();
  render(false);
}));
$("#ops").addEventListener("click", (e) => {
  const b = e.target.closest("[data-op]"); if (!b) return;
  view.op = b.dataset.op;
  $$("[data-op]").forEach((x) => x.setAttribute("aria-pressed", x === b));
  render(false);
});
$("#win").addEventListener("change", (e) => {
  view.hours = parseFloat(e.target.value) || 24;
  // si se pide un período más largo que lo descargado, se trae lo que falta
  if (!DEMO && view.hours > loadedH) load();
  render();
});
$("#ptsBtn").setAttribute("aria-pressed", view.pts);
$("#barBtn").setAttribute("aria-pressed", view.bar);
$("#ptsBtn").addEventListener("click", (e) => {
  view.pts = !view.pts; e.currentTarget.setAttribute("aria-pressed", view.pts);
  renderPuntos(view.pts ? current() : []); renderLegend(); saveCapas();
});
$("#barBtn").addEventListener("click", (e) => {
  view.bar = !view.bar; e.currentTarget.setAttribute("aria-pressed", view.bar); renderMap(false); saveCapas();
});

/* ---------- layout: separar el mapa de la barra superior ---------- */
var TOPPAD = 180;
function layout() {
  const h = $("#top").offsetHeight;
  $("#chrome").style.top = h + "px";
  const top = h + $("#chrome").offsetHeight;
  $("#legend").style.top = top + 10 + "px";
  TOPPAD = top + 12;
  const zc = document.querySelector(".leaflet-top.leaflet-right"); if (zc) zc.style.top = top + "px";
  return top;
}
addEventListener("resize", layout);
const layoutObs = new ResizeObserver(() => layout());
layoutObs.observe($("#top")); layoutObs.observe($("#chrome"));

/* ---------- hojas (sheets) ---------- */
function openSheet(id) {
  closeSheets(true);
  $(id).classList.add("show"); $("#scrim").classList.add("show");
  setTimeout(() => $(id).querySelector(".x").focus({ preventScroll: true }), 260);
}
function closeSheets(keepScrim) {
  $$(".sheet").forEach((s) => s.classList.remove("show"));
  if (!keepScrim) $("#scrim").classList.remove("show");
}
$("#scrim").addEventListener("click", () => closeSheets());
$$("[data-close]").forEach((b) => b.addEventListener("click", () => closeSheets()));
addEventListener("keydown", (e) => { if (e.key === "Escape") closeSheets(); });
$("#openList").addEventListener("click", () => { verTodos = false; renderList(true); openSheet("#sheetList"); loadCambios(); });
$("#openReport").addEventListener("click", () => {
  resetForm(); openSheet("#sheetReport");
  if (ARBOL_ON && arbOn) { resetArbForm(); setTab("arb"); aGps(); }
});

/* ---------- formulario de reporte ---------- */
if (UBIC_ON) { const sp = document.querySelector("#qArbol > span"); if (sp) sp.textContent = "¿Hay un árbol caído en tu cuadra o viste uno cerca?"; }
if (ARBOL_ON) { document.getElementById("ptsBtn").insertAdjacentHTML("afterend", '<button class="capa" id="arbChip" aria-pressed="false">Peligros</button>'); }
if (ARBOL_ON && CAPAS.arb !== false) setTimeout(() => setArb(true), 0);
if (ARBOL_ON) { const q = document.getElementById("qArbol"); if (q) q.hidden = true; }   // v2.4: los árboles tienen su pestaña
if (!ARBOL_ON) { const q = document.getElementById("qArbol"); if (q) q.remove(); const d = document.querySelector('[data-dl="arboles-csv"]'); if (d) d.remove(); }
const form = { fotoAgua: null, lat: null, lng: null, barrio: null, inu: null, luz: null, agua: null, nivel: null, operadora: null, desde: null, arbol: null, aLat: null, aLng: null };
$("#desdeSel").innerHTML = DESDE.map((d) => `<button data-d="${d.k}" aria-pressed="false">${esc(d.t)}</button>`).join("");
$("#desdeSel").addEventListener("click", (e) => { const b = e.target.closest("button"); if (!b) return; form.desde = form.desde === b.dataset.d ? null : b.dataset.d; paintForm(); });
$("#opsel").innerHTML = OPS.map((o) => `<button data-o="${esc(o)}" aria-pressed="false" style="--opc:${OPC[o] || "var(--acc)"}">${opDot(o)}${esc(o)}</button>`).join("");
function resetForm() {
  setTab("casa");
  $("#formWrap").hidden = false; $("#doneWrap").hidden = true; $("#err").textContent = ""; $("#qmsg").textContent = "";
  const mine0 = ls.get("sb_mine", null), rej = ls.get("sb_rechazado", null);
  renderQuick(mine0);
  const mine = rej && rej.row ? rej.row : mine0;
  form.desde = !mine || mine.luz ? null : mine.recorte ? "recorte" : mine.sin_luz_desde && CORTE && Math.abs(new Date(mine.sin_luz_desde) - CORTE) < 60000 ? "corte" : null;
  if (rej && rej.row) $("#nota").value = rej.row.nota || "";
  if (mine) {
    $("#prev").textContent = rej && rej.row
      ? "Tu reporte de " + ago(new Date(rej.t).toISOString()) + " no se pudo enviar. Cargamos esas respuestas: revisalas y volvé a enviarlo."
      : "Tu último reporte fue " + ago(mine.created_at) + ". Cargamos tus respuestas; cambiá lo que sea distinto.";
    Object.assign(form, { lat: mine.lat, lng: mine.lng, inu: mine.inundacion == null ? null : mine.inundacion, luz: mine.luz, agua: mine.agua, nivel: lvl(mine), operadora: OPS.includes(mine.operadora) ? mine.operadora : null, arbol: mine.arbol == null ? null : mine.arbol, aLat: mine.arbol_lat || null, aLng: mine.arbol_lng || null });
    form.barrio = barrioAt(mine.lat, mine.lng);
  } else $("#prev").textContent = "";
  paintForm();
}
function paintForm() {
  $$(".yn").forEach((g) => g.querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", form[g.dataset.q] != null && +b.dataset.v === +form[g.dataset.q])));
  const ia = $("#inuAviso"); if (ia) ia.hidden = form.inu !== 2;
  const ifb = $("#inuFotoBox"); if (ifb) ifb.hidden = !(FOTO_AGUA_ON && form.inu > 0);
  $$("#opsel button").forEach((b) => b.setAttribute("aria-pressed", b.dataset.o === form.operadora));
  $("#desde").hidden = form.luz !== false;
  const fb = $("#fotoBox"); if (fb) fb.hidden = !(form.arbol > 0);
  const ub = $("#arbUbic");
  if (ub) {
    ub.hidden = !(form.arbol > 0);
    const otro = form.aLat != null;
    $$("#arbUbic [data-u]").forEach((b) => b.setAttribute("aria-pressed", (b.dataset.u === "otro") === otro));
    const f = otro ? barrioAt(form.aLat, form.aLng) : null;
    $("#arbUbicTxt").textContent = otro ? "Árbol marcado" + (f ? " en " + nomB(f) : "") + ". Tocá «En otro lugar» para moverlo." : "Se ubica en tu cuadra.";
  }
  $$("#desdeSel button").forEach((b) => b.setAttribute("aria-pressed", b.dataset.d === form.desde));
  if (form.lat != null) {
    $("#locTxt").innerHTML = form.barrio
      ? `Barrio <b>${esc(nomB(form.barrio))}</b><small>Ubicación marcada. Podés cambiarla.</small>`
      : `Fuera de las ciudades del mapa<small>Se muestra como punto, no suma a un barrio.</small>`;
    $("#locBox").style.outline = "2px solid " + COL.ok;
  } else {
    $("#locTxt").innerHTML = "¿Dónde estás?<small>Necesitamos tu ubicación aproximada (se redondea a ~100 m)</small>";
    $("#locBox").style.outline = "none";
  }
  $("#cnt").textContent = $("#nota").value.length;
}
$$(".yn").forEach((g) => g.addEventListener("click", (e) => {
  const b = e.target.closest("button"); if (!b) return;
  const q = g.dataset.q;
  if (q === "arbol") form.arbol = form.arbol === +b.dataset.v ? null : +b.dataset.v; // opcional: tocar de nuevo lo desmarca
  else form[q] = q === "nivel" || q === "inu" ? +b.dataset.v : b.dataset.v === "1";
  paintForm();
}));
$("#opsel").addEventListener("click", (e) => {
  const b = e.target.closest("button"); if (!b) return;
  form.operadora = b.dataset.o; paintForm();
});
$("#nota").addEventListener("input", paintForm);

// selección de ubicación con pin al centro del mapa
let picking = false;
const PICK_ARBOL_LOC = { sheet: "#sheetReport", done: (c) => { form.aLat = c.lat; form.aLng = c.lng; paintForm(); } };
const PICK_REPORT = { sheet: "#sheetReport", done: (c) => { form.lat = c.lat; form.lng = c.lng; form.barrio = barrioAt(c.lat, c.lng); paintForm(); } };
let pickTarget = PICK_REPORT;
function startPick(lat, lng, msg, target) {
  picking = true; pickTarget = target || PICK_REPORT;
  closeSheets();
  if (lat != null) map.setView([lat, lng], 16); else if (map.getZoom() < 14) map.setZoom(14);
  $("#pin").classList.add("show"); $("#pinbar").classList.add("show");
  $(".dock").style.display = "none";
  $("#pinTxt").textContent = msg || "Mové el mapa hasta que el pin quede sobre tu casa.";
  $("#pinGps").hidden = true;
  updatePinTxt();
}
function updatePinTxt() {
  if (!picking) return;
  const c = pinLatLng(), f = barrioAt(c.lat, c.lng);
  $("#pinOk").textContent = f ? "Confirmar: " + nomB(f) : "Confirmar ubicación";
}
function pinLatLng() {
  const r = $("#map").getBoundingClientRect();
  return map.containerPointToLatLng([innerWidth / 2 - r.left, innerHeight / 2 - r.top]);
}
function endPick() {
  picking = false;
  $("#pin").classList.remove("show"); $("#pinbar").classList.remove("show");
  $(".dock").style.display = "";
  openSheet(pickTarget.sheet);
}
map.on("move", updatePinTxt);
$("#pinOk").addEventListener("click", () => {
  const c = pinLatLng();
  if (c.lat < BBOX.s || c.lat > BBOX.n || c.lng < BBOX.w || c.lng > BBOX.e) { $("#pinTxt").textContent = "Ese punto está fuera de Encarnación y Cambyretá. Mové el mapa."; return; }
  const t = pickTarget; endPick(); t.done(c);
});
$("#pinCancel").addEventListener("click", endPick);
if (UBIC_ON) {
  $("#arbUbic").addEventListener("click", (e) => {
    const b = e.target.closest("[data-u]"); if (!b) return;
    if (b.dataset.u === "mia") { form.aLat = form.aLng = null; paintForm(); return; }
    startPick(form.aLat != null ? form.aLat : form.lat, form.aLat != null ? form.aLng : form.lng, "Mové el mapa hasta que el pin quede sobre el árbol caído y confirmá.", PICK_ARBOL_LOC);
  });
} else { const u = document.getElementById("arbUbic"); if (u) u.remove(); }
$("#pickBtn").addEventListener("click", () => startPick(form.lat, form.lng, null, PICK_REPORT));

/* ---------- Reportar: pestañas «Mi casa» y «Árbol caído» (v2.4) ---------- */
function setTab(t) {
  $$("#rtabs [data-rt]").forEach((b) => b.setAttribute("aria-pressed", b.dataset.rt === t));
  $("#tabCasa").hidden = t !== "casa"; $("#tabArb").hidden = t !== "arb";
  $("#hReport").textContent = t === "arb" ? "Peligro en la calle" : "¿Cómo está tu casa?";
}
$("#rtabs").addEventListener("click", (e) => {
  const b = e.target.closest("[data-rt]"); if (!b) return;
  setTab(b.dataset.rt);
  if (b.dataset.rt === "arb" && aF.lat == null && !$("#arbForm").hidden) aGps();
});
if (!ARBOL_ON) $("#rtabs").remove();
// árboles: cada celular marca todos los que quiera (tabla «arboles», parche 17)
const aF = { tipo: null, lat: null, lng: null, acc: null, n: null, foto: null };
const PICK_ARB = { sheet: "#sheetReport", done: (c) => { aF.lat = c.lat; aF.lng = c.lng; aF.acc = null; paintArb(); } };
function abrirArbolForm() { resetArbForm(); setTab("arb"); openSheet("#sheetReport"); aGps(); }
function resetArbForm() {
  Object.assign(aF, { tipo: null, lat: null, lng: null, acc: null, n: null, foto: null });
  $("#aFotoIn").value = ""; $("#aDone").hidden = true; $("#arbForm").hidden = false; $("#aErr").textContent = "";
  paintArb();
}
function paintArb() {
  const f = aF.lat != null ? barrioAt(aF.lat, aF.lng) : null;
  $("#aLocTxt").innerHTML = aF.lat == null ? "¿Dónde está el peligro?<small>Parate cerca (sin arriesgarte) y usá el GPS, o marcalo en el mapa</small>"
    : `${esc(f ? nomB(f) : "Ubicación marcada")}<small>${aF.acc ? `Por GPS · precisión de ${Math.round(aF.acc)} m${aF.acc > 60 ? ". Si no es exacta, ajustala en el mapa" : ""}` : "Marcado en el mapa"}</small>`;
  $("#aLocBox").classList.toggle("ok", aF.lat != null);
  $("#aPick").textContent = aF.lat == null ? "Marcar en el mapa" : "Ajustar en el mapa";
  $$("#aEst [data-n]").forEach((b) => b.setAttribute("aria-pressed", aF.n === +b.dataset.n));
  $$("#aTipo [data-t]").forEach((b) => b.setAttribute("aria-pressed", aF.tipo === b.dataset.t));
  $("#aCable").hidden = aF.tipo !== "cable";
  const cf = $("#aConf"), msg = aF.n === 4 ? "Si hay cables cortados o chispas, alejate y llamá al 911. Elegí esta opción solo si está apoyado en cables o los tiene encima."
    : aF.n === 3 ? "Elegí «Corta el paso» solo si de verdad no pueden pasar autos: así las cuadrillas llegan primero adonde más hace falta."
    : aF.n === 0 ? "Si podés, sacá una foto del lugar ya despejado: así queda registrado el trabajo." : "";
  cf.hidden = !msg; cf.textContent = msg;
  $("#aFotoT").firstChild.textContent = aF.n === 0 ? "Foto del lugar despejado " : "Foto ";
  $("#aFotoPrev").hidden = !aF.foto; $("#aFotoLbl").textContent = aF.foto ? "Cambiar foto" : "Sacar o elegir foto";
  $("#aSend").textContent = aF.n === 0 ? "Registrar como despejado" : "Marcar peligro";
}
function aGps() {
  if (!navigator.geolocation) return;
  const b = $("#aGps"); b.textContent = "Buscando…"; b.disabled = true;
  navigator.geolocation.getCurrentPosition((p) => {
    b.textContent = "Usar mi GPS"; b.disabled = false;
    const { latitude: la, longitude: ln, accuracy } = p.coords;
    if (la < BBOX.s || la > BBOX.n || ln < BBOX.w || ln > BBOX.e) { $("#aErr").textContent = "Tu GPS indica un lugar fuera de Encarnación. Marcalo en el mapa."; return; }
    Object.assign(aF, { lat: la, lng: ln, acc: accuracy }); $("#aErr").textContent = ""; paintArb();
  }, () => { b.textContent = "Usar mi GPS"; b.disabled = false; $("#aErr").textContent = "No pudimos usar el GPS. Marcalo en el mapa."; },
  { enableHighAccuracy: true, timeout: 15000, maximumAge: 0 });   // siempre una posición nueva: al cazar árboles, cada uno está en otro lugar
}
$("#aGps").addEventListener("click", aGps);
$("#aPick").addEventListener("click", () => { const c = map.getCenter(); startPick(aF.lat != null ? aF.lat : c.lat, aF.lat != null ? aF.lng : c.lng, "Mové el mapa hasta que el pin quede sobre el peligro y confirmá.", PICK_ARB); });
$("#aTipo").addEventListener("click", (e) => { const b = e.target.closest("[data-t]"); if (!b) return; aF.tipo = b.dataset.t; $("#aErr").textContent = ""; paintArb(); if (aF.tipo === "cable") $("#aCable").scrollIntoView({ block: "nearest", behavior: "smooth" }); });
$("#aEst").addEventListener("click", (e) => { const b = e.target.closest("[data-n]"); if (!b) return; aF.n = +b.dataset.n; $("#aErr").textContent = ""; paintArb(); });
$("#aFotoIn").addEventListener("change", async (e) => {
  const f = e.target.files && e.target.files[0]; if (!f) return;
  $("#aFotoLbl").textContent = "Preparando foto…";
  try { aF.foto = await comprimirFoto(f); $("#aFotoImg").src = URL.createObjectURL(aF.foto); }
  catch (er) { console.error(er); aF.foto = null; $("#aErr").textContent = "No se pudo leer esa foto. Probá con otra."; }
  paintArb();
});
$("#aFotoDel").addEventListener("click", () => { aF.foto = null; $("#aFotoIn").value = ""; paintArb(); });
$("#aSend").addEventListener("click", async () => {
  const err = $("#aErr"), b = $("#aSend");
  if (aF.lat == null) return (err.textContent = "Marcá dónde está (GPS o en el mapa).");
  if (!aF.tipo) return (err.textContent = "Elegí qué viste.");
  if (aF.n == null) return (err.textContent = "Elegí cómo está ahora.");
  if (aF.tipo !== "arbol" && !PEL_ON) return (err.textContent = "Todavía no se puede marcar este tipo de peligro. Probá en un rato.");
  err.textContent = ""; b.disabled = true;
  try {
    let foto = null;
    if (aF.foto) { b.textContent = "Subiendo foto…"; try { foto = await subirFoto(aF.foto); } catch (x) { console.error(x); throw new Error("No se pudo subir la foto. Probá de nuevo, o quitala y enviá sin foto."); } }
    b.textContent = "Enviando…";
    const row = await store.insertArbol({ device_id: deviceId, lat: Math.round(aF.lat * 1e5) / 1e5, lng: Math.round(aF.lng * 1e5) / 1e5, nivel: aF.n || null, levantado: aF.n === 0, foto, ...(PEL_ON ? { tipo: aF.tipo } : {}) });
    MIS_ARB.push(arbDeMarca(row)); ARB_VER++;
    const hoy = new Date().toDateString(), h = ls.get("sb_arb_hoy", {}), k = h.d === hoy ? h.n + 1 : 1; ls.set("sb_arb_hoy", { d: hoy, n: k });
    if (!arbOn) setArb(true); else arbRefresh();
    $("#arbForm").hidden = true; $("#aDone").hidden = false;
    $("#aDoneH").textContent = aF.n === 0 ? "Registrado como despejado" : (PEL[aF.tipo] || PEL.arbol).t + ": marcado";
    $("#aDoneP").textContent = `Ya se ve en el mapa. Hoy marcaste ${k} ${k === 1 ? "peligro" : "peligros"} desde este celular.` + (aF.n === 0 ? " Gracias por el trabajo." : "");
  } catch (x) { err.textContent = x.message || "No se pudo guardar. Probá de nuevo."; }
  finally { b.disabled = false; paintArb(); }
});
$("#aOtro").addEventListener("click", () => { resetArbForm(); aGps(); });

/* ---------- cinta de avisos (config: CINTA): pasa de costado y se puede pausar para leer ---------- */
(function () {
  const items = (C.CINTA || []).filter((a) => a && a.texto && !(a.hasta && Date.now() > Date.parse(a.hasta))), box = $("#cinta");
  if (!box || !items.length) return;
  const h = items.map((a) => `<span${a.urgente ? ' class="urg"' : ""}>${esc(a.texto)}</span>`).join("");
  $("#cintaTxt").innerHTML = `<span>${h}</span><span class="g2" aria-hidden="true">${h}</span>`; // dos copias: la cinta da la vuelta sin quedar en blanco
  box.style.setProperty("--cinta-dur", Math.max(20, Math.round(items.reduce((n, a) => n + a.texto.length, 0) / 5)) + "s");
  const b = $("#cintaBtn");
  b.addEventListener("click", () => { const p = box.classList.toggle("pausa"); b.textContent = p ? "Seguir" : "Pausar"; b.setAttribute("aria-pressed", p ? "true" : "false"); });
  box.hidden = false;
})();

/* ---------- aviso de novedades: como mucho una vez por día en cada celular (config: AVISO_NUEVO) ---------- */
(() => {
  const A = C.AVISO_NUEVO, hoy = new Date().toDateString(), v = ls.get("sb_aviso_visto", {}) || {};
  if (!A || !A.id || (v.id === A.id && v.d === hoy)) return;
  const bg = document.createElement("div"); bg.className = "nvbg"; bg.hidden = true;
  bg.innerHTML = `<div class="nvc" role="dialog" aria-modal="true" aria-labelledby="nvT"><span class="tg">NOVEDADES</span><h2 id="nvT">${esc(A.titulo)}</h2><p>${esc(A.texto)}</p>
    ${(A.puntos || []).length ? `<ul>${A.puntos.map((t) => `<li>${esc(t)}</li>`).join("")}</ul>` : ""}
    <div class="bt"><button class="btn primary" data-nv="casa">Actualizar mi reporte</button>${ARBOL_ON ? `<button class="btn ghost" data-nv="marcar">Marcar un peligro en la calle</button>` : ""}<button class="btn ghost" data-nv="ok">Ahora no</button></div></div>`;
  document.body.appendChild(bg);
  const cerrar = () => { bg.hidden = true; ls.set("sb_aviso_visto", { id: A.id, d: hoy }); };
  bg.addEventListener("click", (e) => {
    const b = e.target.closest("[data-nv]"); if (!b && e.target !== bg) return;
    cerrar();
    if (b && b.dataset.nv === "marcar") abrirArbolForm();
    if (b && b.dataset.nv === "casa") $("#openReport").click();
  });
  addEventListener("keydown", (e) => { if (e.key === "Escape" && !bg.hidden) cerrar(); });
  // sale unos segundos después de entrar, sin taparle nada a quien ya está reportando
  const mostrar = () => {
    if (Date.now() - (ls.get("sb_ult_aviso", 0) || 0) < 30 * 60000) return;   // ya hubo otro aviso hace poco: queda para la próxima visita
    if (picking || document.querySelector(".sheet.show")) return setTimeout(mostrar, 15000);
    bg.hidden = false; ls.set("sb_ult_aviso", Date.now()); NOVEDADES_VISTO = true; const p = bg.querySelector(".btn"); if (p) p.focus({ preventScroll: true }); };
  setTimeout(mostrar, 2500);
})();
// GPS con plan B: si falla, no da permiso o tarda, abre «marcar en el mapa» con un aviso visible
function gpsPick(btn, target, okMsg) {
  const label = btn.textContent;
  let done = false;
  const fail = (why) => {
    if (done) return; done = true;
    btn.disabled = false; btn.textContent = label;
    startPick(null, null, why + " Igual podés seguir: mové el mapa hasta que el pin quede en el lugar y confirmá.", target);
    // ayuda para volver a intentar: los navegadores de adentro de WhatsApp, Telegram, Instagram o Facebook suelen no tener permiso de ubicación
    const enApp = /Telegram|Instagram|FBAN|FBAV|FB_IAB|WhatsApp|Line\//i.test(navigator.userAgent) || !!(window.TelegramWebview || window.TelegramWebviewProxy);
    const safari = /iPhone|iPad|iPod/i.test(navigator.userAgent) ? "Safari" : "Chrome";
    $("#pinGpsTxt").textContent = enApp ? "Para usar el GPS, abrí esta página en " + safari + " (menú ⋯ o ícono de brújula) y permití la ubicación." : "Para usar el GPS, permití la ubicación cuando el navegador lo pregunte.";
    $("#pinGps").hidden = false;
    $("#pinGpsBtn").onclick = () => { endPick(); gpsPick(btn, target, okMsg); };
  };
  if (!navigator.geolocation) return fail("Tu teléfono no permite usar el GPS acá.");
  btn.disabled = true; btn.textContent = "Buscando…";
  const watchdog = setTimeout(() => fail("El GPS está tardando."), 12000);
  try {
    navigator.geolocation.getCurrentPosition((p) => {
      if (done) return; done = true; clearTimeout(watchdog);
      btn.disabled = false; btn.textContent = label;
      startPick(p.coords.latitude, p.coords.longitude, okMsg + " (±" + Math.round(p.coords.accuracy) + " m). Ajustá el pin si hace falta.", target);
    }, (er) => { clearTimeout(watchdog); fail(er.code === 1 ? "No pudimos usar tu ubicación: el navegador no tiene permiso." : "No pudimos obtener tu ubicación."); },
    { enableHighAccuracy: true, timeout: 11000, maximumAge: 120000 });
  } catch (e) { clearTimeout(watchdog); fail("No se pudo usar el GPS."); }
}
$("#gpsBtn").addEventListener("click", () => gpsPick($("#gpsBtn"), PICK_REPORT, "Te encontramos"));

$("#sendBtn").addEventListener("click", async () => {
  const err = $("#err");
  if (form.lat == null) return (err.textContent = "Falta tu ubicación: usá el GPS o marcala en el mapa.");
  if (form.inu == null || form.luz == null || form.agua == null || form.nivel == null) return (err.textContent = "Respondé las cuatro preguntas: inundación, luz, agua y señal.");
  if (!form.operadora) return (err.textContent = "Elegí tu operadora de celular.");
  // v2.4: los árboles se marcan en su pestaña; el reporte de la casa conserva el árbol que ya tenía, si había
  err.textContent = "";
  const b = $("#sendBtn"); b.disabled = true; b.textContent = "Enviando…";
  let fotoPath = null, fotoFail = false;
  let fotoAguaPath = null, fotoAguaFail = false;
  if (FOTO_AGUA_ON && form.fotoAgua && form.inu > 0) { b.textContent = "Subiendo foto…"; try { fotoAguaPath = await subirFoto(form.fotoAgua, "agua"); } catch (e) { console.error(e); fotoAguaFail = true; } }
  if (FOTO_ON && form.foto && form.arbol > 0) { b.textContent = "Subiendo foto…"; try { fotoPath = await subirFoto(form.foto); } catch (e) { console.error(e); fotoFail = true; } }
  const row = {
    device_id: deviceId,
    lat: Math.round(form.lat * 1000) / 1000, lng: Math.round(form.lng * 1000) / 1000,
    barrio_id: form.barrio ? form.barrio.properties.id : null,
    inundacion: form.inu,
    luz: form.luz, agua: form.agua, senal: form.nivel > 0, senal_nivel: form.nivel, operadora: form.operadora,
    sin_luz_desde: !form.luz && form.desde === "corte" && CORTE ? CORTE.toISOString() : null,
    ...(ARBOL_ON ? { arbol: form.arbol } : {}),
    ...(UBIC_ON ? (form.arbol > 0 && form.aLat != null ? { arbol_lat: Math.round(form.aLat * 1e4) / 1e4, arbol_lng: Math.round(form.aLng * 1e4) / 1e4 } : { arbol_lat: null, arbol_lng: null }) : {}),
    ...(FOTO_ON && form.arbol > 0 ? { foto: fotoPath || (ls.get("sb_mine", null) || {}).foto || null } : {}),
    ...(fotoAguaPath ? { foto_agua: fotoAguaPath } : {}),
    recorte: !form.luz && form.desde === "recorte",
    nota: $("#nota").value.trim().slice(0, 140) || null
  };
  if (ls.get("sb_foto_pend", null) != null && (fotoPath || !(form.arbol > 0))) { fotoDB.del(); ls.set("sb_foto_pend", null); }
  try {
    const st = await submit(row);
    let fotoGuardada = false;
    if (fotoFail && st !== "sent") { fotoGuardada = await fotoDB.set(form.foto); if (fotoGuardada) ls.set("sb_foto_pend", 0); }
    $("#nota").value = ""; clearFoto(); clearFotoAgua(); showDone(st); renderEnvio();
    if (fotoAguaFail) $("#doneWrap p").textContent += " (La foto del agua no se pudo subir, pero el reporte sí.)";
    if (fotoFail) $("#doneWrap p").textContent += st === "sent" ? " (La foto no se pudo subir, pero el reporte sí.)"
      : fotoGuardada ? " La foto también quedó guardada y se sube junto con el reporte." : " La foto no se pudo guardar en el teléfono; el reporte sí.";
  } catch (e) {
    err.textContent = e.message || "No se pudo enviar.";
  } finally { b.disabled = false; b.textContent = "Enviar reporte"; }
});
// Envío con cola: respeta 1 reporte por minuto y guarda si no hay señal. Devuelve "sent" | "wait" | "offline".
const GAP = 62000;
function applyLocal(row) {
  const local = { ...row, created_at: new Date().toISOString() };
  trackChange(reports.get(deviceId), local);
  ls.set("sb_mine", local); upsert(local); render();
}
// Estados de envío y reporte rechazado recuperable: ideas de @mkipp77-lab (PR #8).
const NO_GUARDA = "No hay conexión y tu teléfono no permitió guardarlo. No cierres esta página: tus respuestas siguen acá, probá de nuevo en un rato.";
function encolar(row) { if (!ls.set("sb_pending", row)) { const e = new Error(NO_GUARDA); e.noGuarda = true; throw e; } }
async function submit(row) {
  ls.set("sb_rechazado", null);
  const since = Date.now() - ls.get("sb_last", 0);
  if (since < GAP) { encolar(row); applyLocal(row); schedule(GAP - since); renderEnvio(); return "wait"; }
  try {
    const saved = await store.insert(row);
    ls.set("sb_last", Date.now()); ls.set("sb_pending", null);
    trackChange(reports.get(deviceId), saved);
    ls.set("sb_mine", saved); upsert(saved); render(); loadStats();
    return "sent";
  } catch (e) {
    if (e.offline) { encolar(row); applyLocal(row); schedule(30000); renderEnvio(); return "offline"; }
    if (e.cooldown) { ls.set("sb_last", Date.now()); encolar(row); applyLocal(row); schedule(GAP); renderEnvio(); return "wait"; }
    throw e;
  }
}
let tmr = null;
function schedule(ms) { clearTimeout(tmr); tmr = setTimeout(retryPending, ms + 500); }
let retrying = false;
async function retryPending() {
  const p = ls.get("sb_pending", null);
  if (!p || retrying) return;
  retrying = true;
  try {
    const fp = ls.get("sb_foto_pend", null);
    if (fp != null) {
      const blob = FOTO_ON && p.arbol > 0 ? await fotoDB.get() : null;
      if (!blob) { ls.set("sb_foto_pend", null); fotoDB.del(); }
      else {
        try { p.foto = await subirFoto(blob); ls.set("sb_pending", p); ls.set("sb_foto_pend", null); fotoDB.del(); }
        catch (e) {
          const n = navigator.onLine ? fp + 1 : fp;
          if (!navigator.onLine || n < 3) { ls.set("sb_foto_pend", n); schedule(30000); return; } // esperar señal
          ls.set("sb_foto_pend", null); fotoDB.del(); // 3 intentos con red: mandar el reporte sin foto para no trabarlo
        }
      }
    }
    const st = await submit(p);
    if (st === "sent") { $("#liveTxt").textContent = "Tu reporte pendiente ya se envió."; $("#qmsg").textContent = "Enviado."; setTimeout(renderLive, 4000); }
  } catch (e) {
    // rechazado por el servidor: no insistir solo, pero guardar las respuestas para revisarlas y reenviarlas
    ls.set("sb_pending", null); ls.set("sb_foto_pend", null); fotoDB.del();
    ls.set("sb_rechazado", { row: p, msg: String(e.message || "").slice(0, 160), t: Date.now() });
  } finally { retrying = false; renderEnvio(); }
}
function renderEnvio() {
  const el = $("#envio"); if (!el) return;
  const rej = ls.get("sb_rechazado", null), pen = ls.get("sb_pending", null);
  if (rej && rej.row) {
    el.className = "envio rej"; el.hidden = false;
    el.innerHTML = `<span>Tu último reporte no se pudo enviar.</span><button type="button" id="envRev">Revisar y reintentar</button><button type="button" class="x" id="envX" aria-label="Descartar">×</button>`;
  } else if (pen) {
    el.className = "envio"; el.hidden = false;
    const conFoto = ls.get("sb_foto_pend", null) != null;
    el.innerHTML = `<span>${conFoto ? "Tu reporte y la foto están guardados en el teléfono y se envían" : "Tu reporte está guardado en el teléfono y se envía"} solo cuando haya señal. Todavía no aparece para los demás.</span>`;
  } else el.hidden = true;
}
document.addEventListener("click", (e) => {
  if (e.target.closest("#envRev")) { resetForm(); openSheet("#sheetReport"); }
  if (e.target.closest("#envX")) { ls.set("sb_rechazado", null); renderEnvio(); }
});
addEventListener("online", retryPending);
setInterval(retryPending, 30000);
// "Enviar mi reporte": el vecino decide a quién mandarlo (comisión vecinal, Municipalidad, familia).
// El código sale del identificador anónimo del celular: es siempre el mismo, sin nombre ni teléfono.
const miCodigo = () => "ME-" + String(deviceId || "").replace(/[^a-z0-9]/gi, "").slice(0, 6).toUpperCase();
function textoMiReporte() {
  const m = ls.get("sb_mine", null); if (!m) return "";
  const f = m.barrio_id && BY_ID[m.barrio_id], L = lvl(m), d = new Date(m.created_at);
  const hh = d.toLocaleString("es-PY", { day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit" });
  return [
    "📍 Mi reporte en el mapa de ayuda de Encarnación",
    "Código: " + miCodigo() + " · " + hh,
    f ? nomB(f) : "Encarnación",
    "Inundación: " + INU[inu(m)],
    "Luz: " + (m.luz ? "tengo" : "no tengo") + " · Agua: " + (m.agua ? "tengo" : "no tengo") + " · Señal: " + ["sin señal", "va y viene", "buena"][L] + (m.operadora ? " (" + m.operadora + ")" : ""),
    ...(ARBOL_ON && m.arbol > 0 ? ["Árbol caído: " + ARB[m.arbol].toLowerCase()] : []),
    "Ubicación aproximada: https://maps.google.com/?q=" + m.lat + "," + m.lng,
    "Reporte anónimo: el código identifica siempre al mismo celular, sin saber de quién es."
  ].join("\n");
}
function miReporteHtml() {
  return `<a class="btn wa mine-wa" href="https://wa.me/" target="_blank" rel="noopener">Enviar mi reporte por WhatsApp</a>
    <details class="anon"><summary>Es anónimo · código <b>${esc(miCodigo())}</b> · <u>¿Qué significa?</u></summary>
    <p>Tu reporte no tiene nombre ni teléfono. El código identifica siempre a este celular, sin saber quién sos, y sirve para hacer el seguimiento: si actualizás tu estado, el código es el mismo. Si lo enviás, quien lo reciba sabrá que el reporte es tuyo.</p></details>`;
}
// el texto se arma al tocar, así sale con el estado más reciente (también después de una actualización rápida)
document.addEventListener("click", (e) => { const a = e.target.closest(".mine-wa"); if (a) a.href = "https://wa.me/?text=" + encodeURIComponent(textoMiReporte()); });
function showDone(st) {
  $("#formWrap").hidden = true; $("#quick").hidden = true; $("#doneWrap").hidden = false;
  $("#doneWrap h3").textContent = st === "offline" ? "Guardado en tu teléfono" : st === "wait" ? "Reporte pendiente" : "¡Gracias! Reporte enviado";
  $("#doneWrap p").textContent = st === "offline"
    ? "No hay conexión ahora. Se envía solo apenas vuelva la señal, mejor si dejás esta página abierta. Hasta entonces no aparece para los demás."
    : st === "wait" ? "Se envía solo en menos de un minuto (hay un límite de 1 reporte por minuto)."
    : "Si algo cambia, actualizá tu estado: así el mapa sigue al día.";
  $("#doneMine").innerHTML = miReporteHtml();
  updateDock();
}

/* ---------- foto del árbol (opcional) ---------- */
async function comprimirFoto(file) {
  let src;
  try { src = await createImageBitmap(file, { imageOrientation: "from-image" }); }
  catch (e) { src = await new Promise((ok, ko) => { const i = new Image(); i.onload = () => ok(i); i.onerror = ko; i.src = URL.createObjectURL(file); }); }
  const w0 = src.width, h0 = src.height, k = Math.min(1, 960 / Math.max(w0, h0));   // 960 px: se ve bien en el celular y pesa ~80 KB
  const cv = document.createElement("canvas"); cv.width = Math.round(w0 * k); cv.height = Math.round(h0 * k);
  cv.getContext("2d").drawImage(src, 0, 0, cv.width, cv.height);
  // volver a dibujar en un canvas borra los datos ocultos de la cámara (GPS, modelo)
  return await new Promise((ok) => cv.toBlob(ok, "image/jpeg", 0.6));
}
// foto pendiente: si no hay señal, se guarda en el teléfono (IndexedDB) y se sube junto con el reporte en cola
const fotoDB = (() => {
  const abrir = () => new Promise((ok, ko) => { const r = indexedDB.open("mapa", 1); r.onupgradeneeded = () => r.result.createObjectStore("f"); r.onsuccess = () => ok(r.result); r.onerror = () => ko(r.error); });
  const op = async (modo, fn) => { const db = await abrir(); return new Promise((ok, ko) => { const tx = db.transaction("f", modo), q = fn(tx.objectStore("f")); tx.oncomplete = () => ok(q && q.result); tx.onerror = () => ko(tx.error); }); };
  return {
    set: (b) => op("readwrite", (st) => st.put(b, "pend")).then(() => true).catch(() => false),
    get: () => op("readonly", (st) => st.get("pend")).catch(() => null),
    del: () => op("readwrite", (st) => st.delete("pend")).catch(() => null)
  };
})();
async function subirFoto(blob, carpeta = "arboles") {
  const d = new Date(), p = (n) => String(n).padStart(2, "0");
  const id = (crypto.randomUUID ? crypto.randomUUID() : Date.now().toString(36) + Math.random().toString(36).slice(2)).toLowerCase();
  const path = `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}/${id}.jpg`;
  if (DEMO) { DEMO_FOTOS[path] = URL.createObjectURL(blob); return path; }
  const { error } = await sb.storage.from(carpeta).upload(path, blob, { contentType: "image/jpeg", upsert: false, cacheControl: "31536000" });
  if (error) throw error;
  return path;
}
function clearFoto() {
  form.foto = null; const i = $("#fotoIn"); if (i) i.value = "";
  const pv = $("#fotoPrev"); if (pv) pv.hidden = true; const lb = $("#fotoLbl"); if (lb) lb.textContent = "Agregar foto del árbol (opcional)";
}
if (FOTO_ON) {
  $("#fotoIn").addEventListener("change", async (e) => {
    const f = e.target.files && e.target.files[0]; if (!f) return;
    $("#fotoLbl").textContent = "Preparando foto…";
    try {
      form.foto = await comprimirFoto(f);
      $("#fotoImg").src = URL.createObjectURL(form.foto); $("#fotoPrev").hidden = false;
      $("#fotoLbl").textContent = "Cambiar foto";
    } catch (er) { console.error(er); clearFoto(); $("#err").textContent = "No se pudo leer esa foto. Probá con otra."; }
  });
  $("#fotoDel").addEventListener("click", clearFoto);
} else { const fb = document.getElementById("fotoBox"); if (fb) fb.remove(); }

// foto del agua (reporte de inundación)
function clearFotoAgua() {
  form.fotoAgua = null; const i = $("#inuFotoIn"); if (i) i.value = "";
  const pv = $("#inuFotoPrev"); if (pv) pv.hidden = true; const lb = $("#inuFotoLbl"); if (lb) lb.textContent = "📷 Agregar foto del agua (opcional)";
}
$("#inuFotoIn").addEventListener("change", async (e) => {
  const f = e.target.files && e.target.files[0]; if (!f) return;
  $("#inuFotoLbl").textContent = "Preparando foto…";
  try { form.fotoAgua = await comprimirFoto(f); $("#inuFotoImg").src = URL.createObjectURL(form.fotoAgua); $("#inuFotoPrev").hidden = false; $("#inuFotoLbl").textContent = "Cambiar foto"; }
  catch (er) { console.error(er); clearFotoAgua(); $("#err").textContent = "No se pudo leer esa foto. Probá con otra."; }
});
$("#inuFotoDel").addEventListener("click", clearFotoAgua);
const fotoAguaUrl = (p) => (DEMO ? DEMO_FOTOS[p] || "" : /^[0-9]{8}\/[0-9a-z-]+\.jpg$/.test(p || "") ? C.SUPABASE_URL + "/storage/v1/object/public/agua/" + p : "");

/* ---------- actualización rápida: «ya volvió» ---------- */
function renderQuick(mine) {
  const q = $("#quick");
  q.hidden = !mine; $("#orTxt").hidden = !mine;
  if (!mine) return;
  const f = mine.barrio_id && BY_ID[mine.barrio_id];
  $("#quickTxt").textContent = "Último reporte " + ago(mine.created_at) + (f ? " · " + nomB(f) : "") + ". ¿Qué cambió?";
  const L = lvl(mine);
  const I = inu(mine);
  const btns = [
    I > 0 ? ["inu0", "Bajó el agua de la calle", "good"] : ["inu1", "Hay agua en la calle", "badb"],
    ...(I < 2 ? [["inu2", "Entró agua a mi casa", "badb"]] : []),
    mine.luz ? ["luz0", "Se cortó la luz", "badb"] : ["luz1", "Volvió la luz", "good"],
    mine.agua ? ["agua0", "Se cortó el agua", "badb"] : ["agua1", "Volvió el agua", "good"],
    L === 2 ? ["sen0", "Se cayó la señal", "badb"] : ["sen2", "Volvió la señal", "good"],
    L === 0 ? ["sen1", "La señal va y viene", "badb"] : L === 1 ? ["sen0", "Ahora sin señal", "badb"] : ["sen1", "La señal va y viene", "badb"],
    ...(!ARBOL_ON ? [] : mine.arbol > 0 ? [["arbol0", "Ya levantaron el árbol", "good"]] : [["arbolForm", "Marcar un peligro en la calle", "badb"]]),
    ["same", "Sigo igual (confirmar)", "same"]
  ];
  $("#qg").innerHTML = btns.map(([k, t, c]) => `<button class="${c}" data-k="${k}">${t}</button>`).join("");
  $("#qMine").innerHTML = miReporteHtml();
}
function quickRow(k) {
  const mine = ls.get("sb_mine", null); if (!mine) return null;
  const row = { device_id: deviceId, lat: mine.lat, lng: mine.lng, barrio_id: mine.barrio_id, inundacion: inu(mine), luz: mine.luz, agua: mine.agua,
    senal_nivel: lvl(mine), operadora: mine.operadora, nota: null, sin_luz_desde: mine.luz ? null : mine.sin_luz_desde || null, recorte: !mine.luz && !!mine.recorte, ...(ARBOL_ON ? { arbol: mine.arbol == null ? null : mine.arbol } : {}), ...(FOTO_ON && mine.arbol > 0 && mine.foto ? { foto: mine.foto } : {}), ...(UBIC_ON && mine.arbol > 0 && mine.arbol_lat ? { arbol_lat: mine.arbol_lat, arbol_lng: mine.arbol_lng } : {}) };
  if (k === "luz1") { row.luz = true; row.sin_luz_desde = null; row.recorte = false; }
  if (k === "luz0") { row.luz = false; row.sin_luz_desde = new Date().toISOString(); row.recorte = true; }
  if (k === "arbol0" || k === "arbolNo") { row.arbol = 0; if (FOTO_ON) row.foto = null; if (UBIC_ON) { row.arbol_lat = null; row.arbol_lng = null; } }
  if (k.startsWith("inu")) row.inundacion = +k.slice(3);
  if (k === "agua1") row.agua = true;
  if (k === "agua0") row.agua = false;
  if (k.startsWith("sen")) row.senal_nivel = +k.slice(3);
  row.senal = row.senal_nivel > 0;
  return row;
}
const QLABEL = { inu0: "Bajó el agua", inu1: "Hay agua en la calle", inu2: "Entró agua a la casa", arbolNo: "Anotado: no hay árbol caído", arbol0: "Ya levantaron el árbol", luz1: "Volvió la luz", luz0: "Se cortó la luz", agua1: "Volvió el agua", agua0: "Se cortó el agua", sen2: "Volvió la señal", sen1: "La señal va y viene", sen0: "Sin señal", same: "Sigo igual" };
async function quickSend(k) {
  const row = quickRow(k); if (!row) return "no";
  const st = await submit(row);
  renderQuick(ls.get("sb_mine", null)); updateDock();
  const m = ls.get("sb_mine", null); if (m) { form.inu = m.inundacion == null ? null : m.inundacion; form.luz = m.luz; form.agua = m.agua; form.nivel = lvl(m); paintForm(); }
  return st;
}
const stMsg = (st, k) => (st === "sent" ? "¡Listo! " + QLABEL[k] + "." : st === "wait" ? "Anotado. Se envía en menos de un minuto." : "Sin conexión: guardado, se envía cuando vuelva la señal.");
function irAPreguntaArbol() {
  if (ARBOL_ON) return abrirArbolForm();
  form.arbol = null; paintForm();
  setTimeout(() => { const q = $("#qArbol"); if (q) { q.scrollIntoView({ block: "center", behavior: "smooth" }); q.classList.add("hl"); setTimeout(() => q.classList.remove("hl"), 1600); } }, 320);
}
$("#qg").addEventListener("click", async (e) => {
  const b = e.target.closest("button[data-k]"); if (!b) return;
  const k = b.dataset.k;
  if (k === "arbolForm") return irAPreguntaArbol();
  $$("#qg button").forEach((x) => (x.disabled = true));
  $("#qmsg").textContent = "Enviando…";
  try { const st = await quickSend(k); $("#qmsg").textContent = stMsg(st, k); }
  catch (er) { $("#qmsg").textContent = er.message || "No se pudo enviar."; renderQuick(ls.get("sb_mine", null)); }
});

/* ---------- aviso: «¿cambió algo en tu zona?» ---------- */
// Se muestra cada vez que volvés a entrar, si vecinos de tu barrio reportan algo distinto a tu último estado,
// o si tu reporte tiene más de 1 h.
let nudgeShownFor = "", reingresoPendiente = true;
const esperaAviso = (m) => (m.luz && m.agua && lvl(m) === 2 && !(m.arbol > 0) ? 12 : 4);   // v2.4.2: menos insistente (antes 6 h y 1 h)
// Avisos espaciados: como mucho uno por visita y al menos 30 min entre cualquier aviso («Ayudanos…» o «¿Cambió algo?»)
const AVISO_GAP = 30 * 60000;
var NOVEDADES_VISTO = false;   // si en esta visita salió el aviso de Novedades, no se pregunta «¿Cambió algo?» (ya trae «Actualizar mi reporte»)
const avisoReciente = () => NOVEDADES_VISTO || Date.now() - (ls.get("sb_ult_aviso", 0) || 0) < AVISO_GAP || !!document.querySelector(".nvbg:not([hidden])");
function nudgeCheck() {
  const mine = ls.get("sb_mine", null);
  if (!mine || picking || $(".sheet.show") || avisoReciente()) return;
  // cada vez que alguien que ya reportó vuelve a entrar, se le pregunta (salvo que haya reportado hace menos de 1 h, cuando su dato deja de verse reciente)
  const reingreso = reingresoPendiente; reingresoPendiente = false;
  const minDesde = (Date.now() - new Date(mine.created_at).getTime()) / 60000;
  if (Date.now() - ls.get("sb_nudge_off", 0) < 3 * 3600e3) return; // descartado hace menos de 3 h
  const f = mine.barrio_id && BY_ID[mine.barrio_id];
  const since = Math.max(new Date(mine.created_at).getTime(), Date.now() - 2 * 3600e3);
  const nb = f ? [...reports.values()].filter((r) => r.barrio_id === mine.barrio_id && r.device_id !== deviceId && new Date(r.created_at).getTime() > since) : [];
  const share = (fn) => (nb.length ? nb.filter(fn).length / nb.length : 0), cnt = (fn) => nb.filter(fn).length;
  const zona = f ? "en " + nomB(f) : "cerca tuyo";
  let n = null;
  if (!mine.luz && cnt((r) => r.luz) >= 2 && share((r) => r.luz) >= 0.4)
    n = { id: "luz1", t: `Vecinos ${zona} avisan que volvió la luz. ¿A vos también?`, yes: ["luz1", "Sí, volvió"], no: ["same", "No, sigo igual"] };
  else if (mine.luz && cnt((r) => !r.luz) >= 2 && share((r) => !r.luz) >= 0.5)
    n = { id: "luz0", t: `Vecinos ${zona} reportan cortes de luz. ¿Vos seguís con luz?`, yes: ["same", "Sí, tengo luz"], no: ["luz0", "Se me cortó"] };
  else if (!mine.agua && cnt((r) => r.agua) >= 2 && share((r) => r.agua) >= 0.4)
    n = { id: "agua1", t: `Vecinos ${zona} avisan que volvió el agua. ¿A vos también?`, yes: ["agua1", "Sí, volvió"], no: ["same", "No, sigo igual"] };
  // "¿Cambió algo?": cada 4 h a quien le falta algo; a quien tiene todo bien (luz, agua, señal y sin árbol), cada 12 h
  else if (hoursSince(mine.created_at) >= esperaAviso(mine) || (reingreso && minDesde >= esperaAviso(mine) * 60))
    n = { id: "old", t: `¿Cambió algo en tu barrio? Es importante que tu reporte esté actualizado. Tu último reporte fue ${ago(mine.created_at)}.`, yes: ["same", "Sigo igual"], no: ["open", "Sí, actualizar"] };
  if (!n || nudgeShownFor === n.id + mine.created_at) return;
  nudgeShownFor = n.id + mine.created_at; ls.set("sb_ult_aviso", Date.now());
  $("#nudgeTxt").textContent = n.t;
  $("#nudgeYes").textContent = n.yes[1]; $("#nudgeYes").dataset.k = n.yes[0];
  $("#nudgeNo").textContent = n.no[1]; $("#nudgeNo").dataset.k = n.no[0];
  $("#nudgeMsg").textContent = "";
  $("#nudge").classList.add("show");
}
function nudgeClose(off) { $("#nudge").classList.remove("show"); if (off) ls.set("sb_nudge_off", Date.now()); }
$("#nudgeX").addEventListener("click", () => nudgeClose(true));
$("#nudge").addEventListener("click", async (e) => {
  const b = e.target.closest("button[data-k]"); if (!b) return;
  const k = b.dataset.k;
  if (k === "open") { nudgeClose(false); resetForm(); openSheet("#sheetReport"); return; }
  if (k === "arbolForm") { nudgeClose(false); resetForm(); openSheet("#sheetReport"); irAPreguntaArbol(); return; }
  $$("#nudge button[data-k]").forEach((x) => (x.disabled = true));
  try { const st = await quickSend(k); $("#nudgeMsg").textContent = stMsg(st, k); setTimeout(() => nudgeClose(false), 2200); }
  catch (er) { $("#nudgeMsg").textContent = er.message || "No se pudo enviar."; }
  finally { $$("#nudge button[data-k]").forEach((x) => (x.disabled = false)); }
});
function updateDock() {
  renderEnvio();
  const mine = ls.get("sb_mine", null);
  $("#repTxt").textContent = "Reportar"; $("#repSub").textContent = mine ? "otra vez, si algo cambió" : "cómo está tu casa";
}

/* ---------- puntos de ayuda ---------- */
const TIPOS = [
  { k: "comida", t: "Comida caliente / olla", i: '<path d="M2.5 9h13a6.5 6.5 0 0 1-13 0zM6 3v3M9 2v4M12 3v3" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>' },
  { k: "agua", t: "Agua potable", i: '<path d="M9 2s-5 5.6-5 9a5 5 0 0 0 10 0c0-3.4-5-9-5-9z" fill="currentColor"/>' },
  { k: "ropa", t: "Ropa y calzado", i: '<path d="M6 2.5 2 5.5l2 3 2-1v8h6v-8l2 1 2-3-4-3a3 3 0 0 1-6 0z" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>' },
  { k: "colchones", t: "Colchones y frazadas", i: '<path d="M2 14V5M2 11h14v3M16 11V9.5a2.5 2.5 0 0 0-2.5-2.5H8v4" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/><circle cx="5" cy="8.3" r="1.3" fill="currentColor"/>' },
  { k: "acopio", t: "Recibe donaciones", i: '<path d="M9 2 2.5 5.5v7L9 16l6.5-3.5v-7zM2.5 5.5 9 9l6.5-3.5M9 9v7" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>' },
  { k: "refugio", t: "Refugio", i: '<path d="M2.5 9 9 3l6.5 6M4.5 8v7h9V8" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>' },
  { k: "internet", t: "Internet / WiFi", i: '<path d="M2 7a10 10 0 0 1 14 0M4.5 9.5a6.5 6.5 0 0 1 9 0M7 12a3 3 0 0 1 4 0" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/><circle cx="9" cy="14.5" r="1.3" fill="currentColor"/>' },
  { k: "carga", t: "Carga de celulares", i: '<path d="M10 1.5 4 10h4.5L7.5 16.5 14 8H9.5z" fill="currentColor"/>' },
  { k: "bano", t: "Baño", i: '<text x="9" y="13" text-anchor="middle" font-size="8.5" font-weight="700" fill="currentColor" font-family="system-ui">WC</text>' },
  { k: "otro", t: "Otra ayuda", i: '<path d="M9 4v10M4 9h10" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"/>' }
];
const TK = Object.fromEntries(TIPOS.map((x) => [x.k, x]));
const ico = (k, sz = 18, col = "#fff") => `<svg width="${sz}" height="${sz}" viewBox="0 0 18 18" style="color:${col}" aria-hidden="true">${(TK[k] || TK.otro).i}</svg>`;
const PUNTOS = new Map(), VOTOS = new Map(); // id -> punto ; id -> Map(device -> voto)
function addPunto(p) { PUNTOS.set(String(p.id), p); }
function addVoto(v) {
  const id = String(v.punto_id); const m = VOTOS.get(id) || new Map(); const cur = m.get(v.device_id);
  if (!cur || v.created_at >= cur.created_at) m.set(v.device_id, v); VOTOS.set(id, m);
}
// Estado de un punto de ayuda (misma lógica que los árboles):
// · cerrado: 2 vecinos distintos avisan que ya no está después de la última confirmación, o 7 días sin confirmar (refugios y ollas duran días en una inundación)
// · un solo aviso no lo cierra: queda visible con la aclaración
// · un punto cerrado se ve como corazón gris durante 24 h y después sale del mapa
function pState(p) {
  const vs = [...(VOTOS.get(String(p.id)) || new Map()).values()];
  const si = vs.filter((v) => v.activo).length, no = vs.filter((v) => !v.activo).length;
  const yesT = [p.created_at, ...vs.filter((v) => v.activo).map((v) => v.created_at)].sort().pop();
  const noAfter = vs.filter((v) => !v.activo && v.created_at > yesT).map((v) => v.created_at).sort();
  if (noAfter.length >= 2) { const t = noAfter[noAfter.length - 1]; return { k: "off", txt: "Avisaron que ya no está · " + ago(t), si, no, lastYes: yesT, offT: t }; }
  const h = hoursSince(yesT);
  if (h > 168) return { k: "off", txt: "Sin confirmar hace más de 7 días", si, no, lastYes: yesT, offT: new Date(Date.parse(yesT) + 168 * 3600e3).toISOString() };
  const nota = noAfter.length === 1 ? " · 1 vecino dice que ya no está" : "";
  if (h > 6) return { k: "old", txt: "Sin confirmar " + ago(yesT) + nota, si, no, lastYes: yesT };
  return { k: "ok", txt: (si ? "Confirmado " : "Publicado ") + ago(yesT) + nota, si, no, lastYes: yesT };
}
const HEART = '<svg class="hz" viewBox="0 0 36 34" aria-hidden="true"><path d="M18 31.5C7.5 24.4 2 18.6 2 11.6 2 6.6 5.8 2.8 10.5 2.8c3.3 0 5.9 1.8 7.5 4.6 1.6-2.8 4.2-4.6 7.5-4.6C30.2 2.8 34 6.6 34 11.6c0 7-5.5 12.8-16 19.9z"/></svg>';
const ayLayer = L.layerGroup(); if (view.ay) ayLayer.addTo(map);
let ayFilter = "";
function contactLink(c) {
  const d = String(c || "").replace(/\D/g, "");
  if (d.length < 6) return "";
  if (/^09\d{8}$/.test(d)) return `<a class="c" href="https://wa.me/595${d.slice(1)}" target="_blank" rel="noopener">WhatsApp ${esc(c)}</a>`;
  return `<a class="c" href="tel:${esc(d)}">Llamar ${esc(c)}</a>`;
}
function puntoPopup(p) {
  const st = pState(p), f = BY_ID[p.barrio_id];
  return `<div class="pp"><h3>${esc(p.nombre)}</h3>
    ${p.es_responsable ? '<div class="by">Publicado por el propio lugar</div>' : ""}
    <div class="m">${f ? esc(nomB(f)) : "Encarnación"} · <span class="st ${st.k}">${esc(st.txt)}</span></div>
    <div class="tchips">${(p.tipos || []).map((k) => `<span class="tchip">${ico(k, 13, "#1e3a8a")}${esc((TK[k] || TK.otro).t)}</span>`).join("")}</div>
    ${p.horario ? `<div class="hor"><b>Horario:</b> ${esc(p.horario)}</div>` : ""}
    ${p.detalle ? `<div style="margin-top:4px">${esc(p.detalle)}</div>` : ""}
    ${fotoPtUrl(p.foto) ? `<a class="pfoto" href="${esc(fotoPtUrl(p.foto))}" target="_blank" rel="noopener"><img src="${esc(fotoPtUrl(p.foto))}" alt="Foto de ${esc(p.nombre)}" loading="lazy"></a>` : ""}
    <div class="acts">${contactLink(p.contacto)}
      <button class="y" data-vote="1" data-id="${esc(p.id)}">Sigue activo</button><button class="n" data-vote="0" data-id="${esc(p.id)}">Ya no está</button></div>
    <div class="vmsg" id="vmsg"></div>
    ${st.si || st.no ? `<div class="m" style="margin:4px 0 0">${st.si} confirmaron · ${st.no} dijeron que no está (72 h)</div>` : ""}
  </div>`;
}
let openPuntoId = null;
function openPunto(id) {
  const p = PUNTOS.get(String(id)); if (!p) return;
  openPuntoId = String(id);
  L.popup({ maxWidth: 290, offset: [0, -30], autoPanPaddingTopLeft: [10, TOPPAD], autoPanPaddingBottomRight: [10, 90] })
    .setLatLng([p.lat, p.lng]).setContent(puntoPopup(p)).openOn(map);
}
map.on("popupclose", () => (openPuntoId = null));
$("#map").addEventListener("click", async (e) => {
  const b = e.target.closest("[data-vote]"); if (!b) return;
  const id = b.dataset.id, activo = b.dataset.vote === "1", msg = $("#vmsg");
  const voted = ls.get("sb_votes", {});
  if (voted[id] && Date.now() - voted[id] < 600000) { msg.textContent = "Ya confirmaste este punto hace poco. ¡Gracias!"; return; }
  b.disabled = true; msg.textContent = "Enviando…";
  try {
    const v = await store.insertVoto({ punto_id: isNaN(+id) ? id : +id, device_id: deviceId, activo });
    voted[id] = Date.now(); ls.set("sb_votes", voted);
    addVoto({ ...v, device_id: deviceId }); renderAyuda();
    openPunto(id); setTimeout(() => { const m = $("#vmsg"); if (m) m.textContent = activo ? "¡Gracias por confirmar!" : "Gracias, lo marcamos como no disponible."; }, 30);
  } catch (er) { msg.textContent = er.message || "No se pudo enviar."; b.disabled = false; }
});
function refPoint() {
  const m = ls.get("sb_mine", null);
  if (m) return [m.lat, m.lng];
  const c = map.getCenter(); return [c.lat, c.lng];
}
function distM(a, b) {
  const R = 6371000, t = Math.PI / 180, dLa = (b[0] - a[0]) * t, dLo = (b[1] - a[1]) * t;
  const x = Math.sin(dLa / 2) ** 2 + Math.cos(a[0] * t) * Math.cos(b[0] * t) * Math.sin(dLo / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(x));
}
const fmtD = (m) => (m < 1000 ? "a " + Math.round(m / 50) * 50 + " m" : "a " + (m / 1000).toFixed(m < 10000 ? 1 : 0).replace(".", ",") + " km");
function renderAyuda() {
  ayLayer.clearLayers();
  const ps = [...PUNTOS.values()].map((p) => ({ p, st: pState(p) }));
  for (const { p, st } of ps) {
    const off = st.k === "off";
    if (off && hoursSince(st.offT) > 24) continue; // cerrado hace más de un día: sale del mapa
    const k = (p.tipos || [])[0] || "otro";
    L.marker([p.lat, p.lng], { zIndexOffset: off ? -500 : 0, icon: L.divIcon({ className: "", html: off ? `<div class="ay-m off">${HEART}</div>` : `<div class="ay-m ${st.k}">${HEART}${ico(k, 12)}</div>`, iconSize: off ? [20, 19] : [28, 26], iconAnchor: off ? [10, 18] : [14, 25] }), keyboard: true, title: p.nombre + (off ? " (ya no está)" : "") })
      .on("click", () => openPunto(p.id)).addTo(ayLayer);
  }
  // lista
  const present = TIPOS.filter((t) => ps.some(({ p, st }) => st.k !== "off" && (p.tipos || []).includes(t.k)));
  $("#ayFilter").innerHTML = present.length ? [`<button class="chip sm" data-f="" aria-pressed="${!ayFilter}">Todos</button>`,
    ...present.map((t) => `<button class="chip sm" data-f="${t.k}" aria-pressed="${ayFilter === t.k}">${esc(t.t)}</button>`)].join("") : "";
  const ref = refPoint(), rank = { ok: 0, old: 1, off: 2 };
  const list = ps.filter(({ p }) => !ayFilter || (p.tipos || []).includes(ayFilter))
    .map((x) => ({ ...x, d: distM(ref, [x.p.lat, x.p.lng]) }))
    .sort((a, b) => rank[a.st.k] - rank[b.st.k] || a.d - b.d);
  $("#ayList").innerHTML = list.map(({ p, st, d }) => `<li><button data-pid="${esc(p.id)}" style="${st.k === "off" ? "opacity:.55" : ""}">
      <span class="nm">${esc(p.nombre)}</span><span class="d">${fmtD(d)}</span>
      <span class="tchips">${(p.tipos || []).map((k) => `<span class="tchip">${ico(k, 13, "#1e3a8a")}${esc((TK[k] || TK.otro).t)}</span>`).join("")}</span>
      <span class="sub"><span class="st ${st.k}">${esc(st.txt)}</span>${p.horario ? " · " + esc(p.horario) : ""}${p.detalle ? " · " + esc(p.detalle.slice(0, 80)) + (p.detalle.length > 80 ? "…" : "") : ""}</span></button></li>`).join("")
    || `<li style="padding:16px 2px;color:var(--mut)">Todavía no hay puntos cargados${ayFilter ? " de este tipo" : ""}. Si tu local o un vecino ofrece internet, carga o agua, ¡cargalo!</li>`;
}
$("#ayFilter").addEventListener("click", (e) => { const b = e.target.closest("[data-f]"); if (!b) return; ayFilter = b.dataset.f; renderAyuda(); });
$("#ayList").addEventListener("click", (e) => {
  const b = e.target.closest("[data-pid]"); if (!b) return;
  const p = PUNTOS.get(b.dataset.pid); closeSheets();
  map.setView([p.lat, p.lng], Math.max(map.getZoom(), 16)); setTimeout(() => openPunto(p.id), 300);
});
$("#openAyuda").addEventListener("click", () => { renderAyuda(); openSheet("#sheetAyuda"); });
const AYUDA_ON = C.PUNTOS_AYUDA !== false;
if (AYUDA_ON) {
  (document.getElementById("arbChip") || document.getElementById("ptsBtn")).insertAdjacentHTML("afterend", `<button class="capa" id="ayChip" aria-pressed="${view.ay}">Ollas y refugios</button>`);
  $("#ayChip").addEventListener("click", (e) => {
    view.ay = !view.ay; e.currentTarget.setAttribute("aria-pressed", view.ay);
    view.ay ? ayLayer.addTo(map) : ayLayer.remove(); saveCapas();
  });
}
// íconos de las capas
{ const sv = (d) => `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`;
  const IC = { barBtn: sv('<path d="M3 6l6-3 6 3 6-3v15l-6 3-6-3-6 3z"/><path d="M9 3v15M15 6v15"/>'),
    ptsBtn: sv('<circle cx="6" cy="8" r="2.2" fill="currentColor"/><circle cx="16" cy="6" r="2.2" fill="currentColor"/><circle cx="11" cy="15" r="2.2" fill="currentColor"/><circle cx="18" cy="17" r="2.2" fill="currentColor"/>'),
    arbChip: sv('<path d="M12 22v-7"/><path d="M12 15c-4 0-7-2.5-7-6a7 7 0 0 1 14 0c0 3.5-3 6-7 6z"/>'),
    ayChip: sv('<path d="M12 20s-7-4.4-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.6-7 10-7 10z"/>') };
  for (const id in IC) { const b = document.getElementById(id); if (b) b.insertAdjacentHTML("afterbegin", IC[id]); } }
if (!AYUDA_ON) {
  $("#openAyuda").remove();
  $$('[data-dl^="puntos"]').forEach((b) => b.remove());
  // los realtime de puntos se ignoran sin dibujar nada
}
async function loadPuntos() {
  if (!AYUDA_ON) return;
  try { const { puntos, votos } = await store.loadPuntos(); PUNTOS.clear(); VOTOS.clear(); puntos.forEach(addPunto); votos.forEach(addVoto); renderAyuda(); }
  catch (e) { console.error(e); }
}
// formulario de punto
const pt = { tipos: new Set(), lat: null, lng: null };
$("#ptTipos").innerHTML = TIPOS.map((t) => `<button data-t="${t.k}" aria-pressed="false">${ico(t.k, 18, "currentColor")}${esc(t.t)}</button>`).join("");
$("#ptTipos").addEventListener("click", (e) => {
  const b = e.target.closest("[data-t]"); if (!b) return;
  pt.tipos.has(b.dataset.t) ? pt.tipos.delete(b.dataset.t) : pt.tipos.add(b.dataset.t);
  b.setAttribute("aria-pressed", pt.tipos.has(b.dataset.t));
});
const PICK_PUNTO = { sheet: "#sheetPunto", done: (c) => { pt.lat = c.lat; pt.lng = c.lng; paintPtLoc(); } };
function paintPtLoc() {
  if (pt.lat == null) { $("#ptLocTxt").textContent = "Marcá dónde está el lugar"; $("#ptLoc").style.outline = "none"; return; }
  const f = barrioAt(pt.lat, pt.lng);
  $("#ptLocTxt").innerHTML = (f ? "Barrio <b>" + esc(nomB(f)) + "</b>" : "Encarnación") + "<small>Ubicación marcada. Podés cambiarla.</small>";
  $("#ptLoc").style.outline = "2px solid " + COL.ok;
}
$("#openAddPunto").addEventListener("click", () => {
  $("#ptForm").hidden = false; $("#ptDone").hidden = true; $("#ptErr").textContent = "";
  openSheet("#sheetPunto");
});
$("#ptPick").addEventListener("click", () => startPick(pt.lat, pt.lng, "Mové el mapa hasta que el pin quede sobre el lugar.", PICK_PUNTO));
$("#ptGps").addEventListener("click", () => gpsPick($("#ptGps"), PICK_PUNTO, "Ubicación encontrada"));
// foto del punto (opcional): se achica en el teléfono antes de subir
function clearPtFoto() {
  pt.foto = null; $("#ptFotoIn").value = ""; $("#ptFotoPrev").hidden = true; $("#ptFotoLbl").textContent = "Sacar o elegir foto";
}
$("#ptFotoIn").addEventListener("change", async (e) => {
  const f = e.target.files && e.target.files[0]; if (!f) return;
  $("#ptFotoLbl").textContent = "Preparando foto…";
  try { pt.foto = await comprimirFoto(f); $("#ptFotoImg").src = URL.createObjectURL(pt.foto); $("#ptFotoPrev").hidden = false; $("#ptFotoLbl").textContent = "Cambiar foto"; }
  catch (x) { console.error(x); clearPtFoto(); $("#ptErr").textContent = "No se pudo usar esa foto. Probá con otra."; }
});
$("#ptFotoDel").addEventListener("click", clearPtFoto);
$("#ptSend").addEventListener("click", async () => {
  const err = $("#ptErr"), nombre = $("#ptNombre").value.trim();
  if (!pt.tipos.size) return (err.textContent = "Elegí al menos una cosa que ofrecen.");
  if (nombre.length < 2) return (err.textContent = "Escribí el nombre del lugar.");
  if (pt.lat == null) return (err.textContent = "Marcá la ubicación del lugar.");
  err.textContent = ""; const b = $("#ptSend"); b.disabled = true; b.textContent = "Publicando…";
  const f = barrioAt(pt.lat, pt.lng);
  try {
    let foto = null;
    if (pt.foto) { b.textContent = "Subiendo foto…"; try { foto = await subirFoto(pt.foto, "puntos"); } catch (x) { console.error(x); throw new Error("No se pudo subir la foto. Probá de nuevo, o quitala y publicá sin foto."); } b.textContent = "Publicando…"; }
    const fila = { device_id: deviceId, nombre, tipos: [...pt.tipos], horario: $("#ptHorario").value.trim() || null, detalle: $("#ptDetalle").value.trim() || null,
      contacto: $("#ptContacto").value.trim() || null, es_responsable: $("#ptResp").checked,
      lat: Math.round(pt.lat * 1e5) / 1e5, lng: Math.round(pt.lng * 1e5) / 1e5, barrio_id: f ? f.properties.id : null };
    if (foto) fila.foto = foto;
    const saved = await store.insertPunto(fila);
    addPunto(saved); if (STATS && DEMO) STATS.puntos++; renderAyuda();
    $("#ptWa").href = "https://wa.me/?text=" + encodeURIComponent(nombre + " ofrece " + [...pt.tipos].map((k) => TK[k].t.toLowerCase()).join(", ") + ". Mirá el mapa: " + shareUrl);
    pt.tipos.clear(); pt.lat = pt.lng = null; $$("#ptTipos button").forEach((x) => x.setAttribute("aria-pressed", "false"));
    ["#ptNombre", "#ptHorario", "#ptDetalle", "#ptContacto"].forEach((s) => ($(s).value = "")); $("#ptResp").checked = false; clearPtFoto(); paintPtLoc();
    $("#ptForm").hidden = true; $("#ptDone").hidden = false;
  } catch (e) { err.textContent = e.message || "No se pudo publicar."; }
  finally { b.disabled = false; b.textContent = "Publicar punto"; }
});

/* ---------- info útil ---------- */
function renderInfo() {
  const tel = (n) => String(n).replace(/[^0-9+]/g, "");
  const groups = `<label class="iq"><span>Buscar un teléfono</span><input id="infoQ" type="search" inputmode="search" autocomplete="off" placeholder="Ej.: hospital, ANDE, comisaría"></label><p class="iq0" id="infoQ0" hidden>No hay resultados. Probá con otra palabra.</p>` +
    (C.INFO || []).map((g) => `<details class="igg"${g.abierto ? " open data-open" : ""}><summary>${esc(g.titulo)}<span>${g.items.length}</span></summary><ul>${g.items.map((it) => {
    const largo = it.tel && it.tel.length > 4;
    const act = it.tel ? `<a href="tel:${esc(tel(it.tel))}" aria-label="Llamar a ${esc(it.nombre)}, ${esc(it.tel)}">${esc(largo ? "Llamar" : it.tel)}</a>`
      : it.wa ? `<a class="wa2" href="https://wa.me/${esc(tel(it.wa))}" target="_blank" rel="noopener">WhatsApp</a>`
      : it.url && /^https:\/\//.test(it.url) ? `<a class="web" href="${esc(it.url)}" target="_blank" rel="noopener">Abrir</a>` : "";
    const chico = [largo ? it.tel : "", it.detalle || ""].filter(Boolean).join(" · ");
    return `<li><span class="t">${esc(it.nombre)}${chico ? `<small>${esc(chico)}</small>` : ""}</span>${act}</li>`;
  }).join("")}</ul></details>`).join("");
  const tips = (C.CONSEJOS || []).length ? `<h3>Consejos durante el corte</h3><ul class="tips">${C.CONSEJOS.map((t) => `<li>${esc(t)}</li>`).join("")}</ul>` : "";
  const about = `<div class="about"><b>Iniciativa ciudadana independiente</b>, no oficial. Reportes anónimos de vecinos, sin verificar. Código y datos abiertos. <b>Emergencias: 911.</b> <a href="terminos.html" target="_blank" rel="noopener">Términos y privacidad</a>${REPO ? ` · <a href="${esc(REPO)}" target="_blank" rel="noopener">Código abierto</a>` : ""}<span class="mas">Colores del mapa: rojo, crítico; amarillo, complicado; verde, mayormente bien; gris, menos de ${MIN} reportes. El color es más fuerte si el barrio tuvo reportes en la última hora, intermedio entre 1 y 3 h, y tenue si pasaron más de 3 h.</span><span class="mas"><a href="informe.html" target="_blank" rel="noopener">Informe en vivo</a> · <a href="panel.html" target="_blank" rel="noopener">Panel técnico</a></span>${C.GRACIAS ? `<span class="mas gr">${esc(C.GRACIAS)}${REPO ? ` <a href="${esc(REPO.replace(/\/$/, ""))}/blob/main/CHANGELOG.md#gracias" target="_blank" rel="noopener">Ver aportes</a>` : ""}</span>` : ""}</div>`;
  const arbol = C.ARBOLES_WA ? `<button class="btn arbol" id="arbolBtn"><svg width="22" height="22" viewBox="0 0 22 22" aria-hidden="true"><path d="M11 20v-6M11 14c-4 0-6-2.5-6-5.2C5 6 7.6 3 11 3s6 3 6 5.8C17 11.5 15 14 11 14z" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/></svg><span>¿Árbol caído? Avisá a la Municipalidad<small>Marcás el lugar y se abre WhatsApp con la ubicación</small></span></button>` : "";
  const nov = (C.NOVEDADES || []).slice(0, 2);
  const novs = nov.length ? `<div class="nov"><b>Novedades</b><ul>${nov.map((n) => `<li><span>${esc(n.fecha)}</span>${esc(n.texto)}</li>`).join("")}</ul>${REPO ? `<a href="${esc(REPO.replace(/\/$/, ""))}/blob/main/CHANGELOG.md" target="_blank" rel="noopener">Ver todas las actualizaciones</a>` : ""}</div>` : "";
  $("#infoBody").innerHTML = groups + arbol + tips + `<p class="upd">Números difundidos por las autoridades y el directorio ciudadano de Encarnación (14/12/2026). Si alguno cambió, avisá a quien administra este mapa.</p>` + about;
  // buscador: muestra solo los renglones que coinciden y abre sus temas
  const norm = (t) => t.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "");
  $("#infoQ").addEventListener("input", (e) => {
    const q = norm(e.target.value.trim()), qn = q.replace(/\s+/g, ""); let hay = 0;
    document.querySelectorAll("#infoBody .igg").forEach((d) => {
      let n = 0;
      d.querySelectorAll("li").forEach((li) => { const t = norm(d.querySelector("summary").textContent + " " + li.textContent), ok = !q || t.includes(q) || (/^\d+$/.test(qn) && t.replace(/\s+/g, "").includes(qn)); li.hidden = !ok; if (ok) n++; });
      d.hidden = !n; d.open = q ? n > 0 : d.hasAttribute("data-open"); hay += n;
    });
    $("#infoQ0").hidden = hay > 0;
  });
}
renderInfo();
const PICK_ARBOL = { sheet: "#sheetInfo", done: (c) => {
  const f = barrioAt(c.lat, c.lng);
  const txt = `Hola, quiero reportar un árbol caído${f ? " en el barrio " + nomB(f) : ""}. Ubicación: https://maps.google.com/?q=${c.lat.toFixed(5)},${c.lng.toFixed(5)} (enviado desde el mapa de ayuda de Encarnación)`;
  const url = "https://wa.me/" + String(C.ARBOLES_WA).replace(/\D/g, "") + "?text=" + encodeURIComponent(txt);
  const w = window.open(url, "_blank", "noopener"); if (!w) location.href = url;
} };
$("#infoBody").addEventListener("click", (e) => {
  if (!e.target.closest("#arbolBtn")) return;
  const m = ls.get("sb_mine", null);
  startPick(m ? m.lat : null, m ? m.lng : null, "Mové el mapa hasta que el pin quede sobre el árbol caído y confirmá.", PICK_ARBOL);
});
$("#openInfo").addEventListener("click", () => openSheet("#sheetInfo"));

/* ---------- contador del corte ---------- */
function renderClock() {
  if (!CORTE || Date.now() < CORTE) return;
  $("#clock").hidden = false;
  $("#clockH").textContent = Math.floor((Date.now() - CORTE) / 3.6e6) + " h";
}
const shareUrl = C.SITIO_URL || (location.protocol.startsWith("http") ? location.href.split("#")[0] : "");
$("#waBtn").href = "https://wa.me/?text=" + encodeURIComponent((C.TEXTO_COMPARTIR || "") + " " + shareUrl);

/* ---------- datos abiertos: descargas ---------- */
const COLS = "id," + RCOLS0;
async function fetchAll() {
  if (DEMO) return Demo.all();
  const out = [];
  for (let from = 0; from < 500000; from += 1000) {
    const { data, error } = await sb.from("reportes").select(COLS).order("created_at", { ascending: true }).range(from, from + 999);
    if (error) throw error;
    out.push(...data);
    $("#dlMsg").textContent = "Descargando… " + out.length.toLocaleString("es-PY") + " reportes";
    if (data.length < 1000) break;
  }
  return out;
}
const yn = (b) => (b == null ? "" : b ? "si" : "no");
const localIso = (iso) => { const d = new Date(iso), p = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`; };
// pseudónimo estable por dispositivo: permite contar reportes únicos sin exponer el id original
const pseudo = (id) => { let h = 2166136261; for (const c of String(id)) { h ^= c.charCodeAt(0); h = Math.imul(h, 16777619); } return "r" + (h >>> 0).toString(36); };
function csv(rows) {
  const cell = (v) => { const s = v == null ? "" : String(v); return /[";\n\r]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s; };
  // punto y coma + BOM: Excel en español lo abre directo con acentos correctos
  return "﻿" + rows.map((r) => r.map(cell).join(";")).join("\r\n");
}
function save(name, text, type) {
  const url = URL.createObjectURL(new Blob([text], { type }));
  const a = Object.assign(document.createElement("a"), { href: url, download: name });
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 4000);
}
const stamp = () => localIso(new Date().toISOString()).replace(/[: ]/g, "-").slice(0, 16);
function reportRow(r) {
  const f = BY_ID[r.barrio_id];
  return { fecha_hora: localIso(r.created_at), barrio_codigo: r.barrio_id || "", ciudad: f ? f.properties.ciudad || "Encarnación" : "", barrio: f ? f.properties.nombre : "Fuera de las ciudades del mapa",
    lat: r.lat, lng: r.lng, inundacion: INU[inu(r)], luz: yn(r.luz), arbol_caido: r.arbol == null ? "" : (ARB[r.arbol] || "").toLowerCase(), foto_arbol: r.foto ? fotoUrl(r.foto) : "", situacion_luz: r.luz ? "con luz" : r.recorte ? "volvió y se cortó otra vez" : r.sin_luz_desde ? "sin luz desde el corte general" : "sin luz",
    horas_sin_luz: r.sin_luz_desde && !r.luz ? Math.max(0, Math.round((new Date(r.created_at) - new Date(r.sin_luz_desde)) / 3.6e6)) : "", agua: yn(r.agua), senal: LVL[lvl(r)], operadora: r.operadora || "", reportante: pseudo(r.device_id) };
}
function barrioRow(f) {
  const a = AGG[f.properties.id], v = value(a), p = f.properties;
  const o = {};
  for (const op of OPS) { const x = a.ops[op], k = op.toLowerCase(); o[k + "_buena"] = x ? x.l[2] : 0; o[k + "_va_y_viene"] = x ? x.l[1] : 0; o[k + "_sin_senal"] = x ? x.l[0] : 0; }
  return { barrio_codigo: p.id, ciudad: p.ciudad || "Encarnación", barrio: p.nombre, poblacion_2022: p.pob ?? "", viviendas_2022: p.viv ?? "", reportes: a.n, agua_en_la_calle: a.inu1, agua_en_la_casa: a.inu2,
    pct_sin_luz: a.n ? Math.round((a.luz0 / a.n) * 100) : "", sin_luz_desde_el_corte: a.desdeCorte, volvio_y_se_corto: a.rec, pct_sin_agua: a.n ? Math.round((a.agua0 / a.n) * 100) : "",
    pct_sin_senal: a.n ? Math.round((a.sen0 / a.n) * 100) : "", pct_senal_va_y_viene: a.n ? Math.round((a.sen1 / a.n) * 100) : "", indice_critico: a.n ? Math.round(a.crit * 100) : "",
    estado: a.n < MIN ? "sin datos suficientes" : a.crit >= 0.6 ? "rojo" : a.crit >= 0.3 ? "amarillo" : "verde",
    ultimo_reporte: a.last ? localIso(a.last) : "", ventana_horas: view.hours, ...o };
}
const toTable = (objs) => (objs.length ? [Object.keys(objs[0]), ...objs.map((o) => Object.values(o))] : [["sin datos"]]);
$("#open").addEventListener("click", async (e) => {
  const b = e.target.closest("[data-dl]"); if (!b) return;
  const msg = $("#dlMsg"); msg.textContent = "Preparando…";
  try {
    const k = b.dataset.dl;
    if (k === "barrios-csv") {
      AGG = aggregate();
      save(`semaforo-barrios-${perShort().replace(" ", "")}-${stamp()}.csv`, csv(toTable(FEATS.map(barrioRow))), "text/csv;charset=utf-8");
    } else if (k === "barrios-geojson") {
      AGG = aggregate();
      const fc = { type: "FeatureCollection", features: FEATS.map((f) => ({ type: "Feature", properties: barrioRow(f), geometry: f.geometry })) };
      save(`semaforo-barrios-${perShort().replace(" ", "")}-${stamp()}.geojson`, JSON.stringify(fc), "application/geo+json");
    } else if (k === "arboles-csv") {
      const rows = arbolCells().sort((a, b) => b.max - a.max || b.n - a.n).map((c) => ({ peligro: (PEL[c.tipo] || PEL.arbol).t, urgencia: ARB[c.max].toLowerCase(), lat: c.lat, lng: c.lng,
        barrio: BY_ID[c.barrio_id] ? nomB(BY_ID[c.barrio_id]) : "", vecinos_que_reportan: c.n,
        sobre_cables: c.lv[4], corta_el_paso: c.lv[3], ocupa_un_carril: c.lv[2], en_la_vereda: c.lv[1],
        ultimo_reporte: localIso(c.last), google_maps: `https://maps.google.com/?q=${c.lat},${c.lng}`, fotos: c.fotos.map(fotoUrl).filter(Boolean).join(" ") }));
      save(`peligros-en-la-calle-48h-${stamp()}.csv`, csv(toTable(rows)), "text/csv;charset=utf-8");
    } else if (k === "cambios-csv") {
      const lbl = { volvio: "volvió", se_corto: "se cortó", mejoro: "mejoró", empeoro: "empeoró" };
      const rows = [...CAMBIOS].sort((a, b) => (a.created_at < b.created_at ? -1 : 1)).map((c) => ({ fecha_hora: localIso(c.created_at), barrio_codigo: c.barrio_id || "",
        barrio: BY_ID[c.barrio_id] ? nomB(BY_ID[c.barrio_id]) : "Fuera de las ciudades del mapa", servicio: c.servicio === "senal" ? "señal" : c.servicio, cambio: lbl[c.cambio] || c.cambio }));
      save(`semaforo-cambios-24h-${stamp()}.csv`, csv(toTable(rows)), "text/csv;charset=utf-8");
    } else if (k.startsWith("puntos")) {
      const rows = [...PUNTOS.values()].map((p) => { const st = pState(p), f = BY_ID[p.barrio_id];
        return { id: p.id, nombre: p.nombre, ofrece: (p.tipos || []).map((x) => (TK[x] || TK.otro).t).join(", "), horario: p.horario || "", detalle: p.detalle || "", contacto: p.contacto || "",
          publicado_por_el_lugar: yn(p.es_responsable), barrio_codigo: p.barrio_id || "", barrio: f ? f.properties.nombre : "", lat: p.lat, lng: p.lng,
          creado: localIso(p.created_at), estado: { ok: "activo", old: "sin confirmar reciente", off: "no disponible" }[st.k],
          ultima_confirmacion: st.lastYes ? localIso(st.lastYes) : "", confirmaciones_72h: st.si, reportes_no_esta_72h: st.no }; });
      if (k === "puntos-csv") save(`semaforo-puntos-ayuda-${stamp()}.csv`, csv(toTable(rows)), "text/csv;charset=utf-8");
      else save(`semaforo-puntos-ayuda-${stamp()}.geojson`, JSON.stringify({ type: "FeatureCollection",
        features: rows.map((r) => ({ type: "Feature", properties: r, geometry: { type: "Point", coordinates: [r.lng, r.lat] } })) }), "application/geo+json");
    } else {
      const rows = (await fetchAll()).map(reportRow);
      if (k === "reportes-csv") save(`semaforo-reportes-${stamp()}.csv`, csv(toTable(rows)), "text/csv;charset=utf-8");
      else save(`semaforo-reportes-${stamp()}.geojson`, JSON.stringify({ type: "FeatureCollection",
        features: rows.map((r) => ({ type: "Feature", properties: r, geometry: { type: "Point", coordinates: [r.lng, r.lat] } })) }), "application/geo+json");
      msg.textContent = rows.length.toLocaleString("es-PY") + " reportes descargados.";
      return;
    }
    msg.textContent = "Descargado.";
  } catch (er) { console.error(er); msg.textContent = "No se pudo descargar. Revisá tu conexión."; }
});
if (REPO) $("#open").insertAdjacentHTML("beforeend", `<p class="api">Código abierto (MIT): <a href="${esc(REPO)}" target="_blank" rel="noopener">${esc(REPO.replace("https://", ""))}</a>. Cualquiera puede proponer mejoras.</p>`);
if (!DEMO) {
  $("#api").innerHTML = `API pública (JSON, sin registro): <code>${esc(C.SUPABASE_URL)}/rest/v1/ultimos?select=*</code> con el encabezado <code>apikey</code> = la clave pública del proyecto. Más detalles en TECNICO.md del repositorio.`;
}

/* ---------- modo prueba ---------- */
if (DEMO) {
  $("#demo").classList.add("show");
  $("#demoSeed").addEventListener("click", () => {
    const list = Demo.all().filter((r) => !String(r.device_id).startsWith("ejemplo-"));
    let k = 0;
    for (const f of FEATS) {
      const sev = Math.random(); // cada barrio con su propia gravedad
      const n = Math.floor(Math.random() * 9);
      const [w, s, e, nn] = f._bb;
      for (let i = 0; i < n; i++) {
        let lat, lng, tries = 0;
        do { lat = s + Math.random() * (nn - s); lng = w + Math.random() * (e - w); } while (barrioAt(lat, lng) !== f && ++tries < 40);
        if (tries >= 40) continue;
        const luz = Math.random() > sev, op = OPS[Math.floor(Math.random() * OPS.length)];
        list.push({ device_id: "ejemplo-" + k++, lat: +lat.toFixed(3), lng: +lng.toFixed(3), barrio_id: f.properties.id,
          luz, ...(() => { const rc = !luz && Math.random() < 0.25; return { recorte: rc, sin_luz_desde: !luz && !rc && CORTE ? CORTE.toISOString() : null }; })(), agua: Math.random() > sev * 0.8, inundacion: (() => { const q = Math.random(); return q < sev * 0.35 ? 2 : q < sev * 0.8 ? 1 : 0; })(), ...(() => { const q = Math.random(), L = q < sev * 0.5 ? 0 : q < sev ? 1 : 2; return { senal: L > 0, senal_nivel: L }; })(), operadora: op, nota: null,
          created_at: new Date(Date.now() - Math.random() * 5 * 3600e3).toISOString() });
      }
    }
    const hist = [];
    for (const r of list.filter((x) => String(x.device_id).startsWith("ejemplo-")).slice(0, 220)) {
      if (ARBOL_ON) r.arbol = Math.random() < 0.82 ? 0 : 1 + Math.floor(Math.random() * 4);
      if (Math.random() < 0.55) {
        const t0 = new Date(r.created_at).getTime(), back = (1 + Math.random() * 10) * 3600e3;
        hist.push({ ...r, luz: !r.luz, created_at: new Date(t0 - back).toISOString() });
      }
    }
    list.push(...hist);
    ls.set(Demo.key, list); reports.clear(); list.forEach(upsert); render(); loadCambios(true);
    const now = Date.now(), iso = (h) => new Date(now - h * 3.6e6).toISOString();
    const ej = [
      ["Ejemplo · Centro de acopio", ["acopio", "ropa", "colchones"], "Recibimos ropa, colchones y frazadas.", -27.3320, -55.8660, 1, true],
      ["Ejemplo · Parroquia del barrio", ["agua", "carga", "bano"], "Agua potable para llevar, traé tu bidón.", -27.3410, -55.8520, 3, false],
      ["Ejemplo · Club vecinal", ["comida", "refugio"], "Olla popular al mediodía.", -27.3250, -55.8800, 8, false],
      ["Ejemplo · Farmacia de turno", ["carga"], "Enchufes en la vereda hasta las 20 h.", -27.3480, -55.8720, 30, true]
    ].map(([nombre, tipos, detalle, lat, lng, h, r], i) => ({ id: "ej" + i, device_id: "ejemplo-p" + i, nombre, tipos, detalle, contacto: null, es_responsable: r, lat, lng,
      barrio_id: (barrioAt(lat, lng) || { properties: {} }).properties.id || null, created_at: iso(h) }));
    ls.set(Demo.pk, [...ls.get(Demo.pk, []).filter((p) => !String(p.id).startsWith("ej")), ...ej]);
    ls.set(Demo.vk, [...ls.get(Demo.vk, []), { punto_id: "ej0", device_id: "ejemplo-v1", activo: true, created_at: iso(0.3) }]);
    loadPuntos(); loadStats();
  });
  // solo en modo prueba: muestra el aviso de «cambios en tu zona» para verlo
  $("#demo").insertAdjacentHTML("beforeend", '<button id="demoNudge">Ver aviso</button>');
  $("#demoNudge").addEventListener("click", () => {
    let mine = ls.get("sb_mine", null);
    if (!mine) {
      const f = FEATS.find((x) => x.properties.nombre === "Sajonia") || FEATS[0];
      const c = map.getCenter(), ring = (f.geometry.type === "Polygon" ? f.geometry.coordinates : f.geometry.coordinates[0])[0];
      mine = { device_id: deviceId, lat: ring[0][1], lng: ring[0][0], barrio_id: f.properties.id, inundacion: 1, luz: false, agua: true, senal: true, senal_nivel: 2,
        operadora: OPS[0], nota: null, sin_luz_desde: CORTE ? CORTE.toISOString() : null, recorte: false, created_at: new Date(Date.now() - 3600e3).toISOString() };
      ls.set("sb_mine", mine); upsert(mine); render(); updateDock();
    }
    const f = BY_ID[mine.barrio_id], zona = f ? "en " + nomB(f) : "cerca tuyo";
    closeSheets();
    $("#nudgeTxt").textContent = mine.luz ? `Vecinos ${zona} reportan cortes de luz. ¿Vos seguís con luz?` : `Vecinos ${zona} avisan que volvió la luz. ¿A vos también?`;
    $("#nudgeYes").textContent = mine.luz ? "Sí, tengo luz" : "Sí, volvió"; $("#nudgeYes").dataset.k = mine.luz ? "same" : "luz1";
    $("#nudgeNo").textContent = mine.luz ? "Se me cortó" : "No, sigo igual"; $("#nudgeNo").dataset.k = mine.luz ? "luz0" : "same";
    $("#nudgeMsg").textContent = ""; $("#nudge").classList.add("show");
  });
  $("#demoClear").addEventListener("click", () => { CAMBIOS = []; ls.set(Demo.key, []); ls.set(Demo.pk, []); ls.set(Demo.vk, []); ls.set("sb_mine", null); reports.clear(); PUNTOS.clear(); VOTOS.clear(); render(); renderAyuda(); loadStats(); updateDock(); });
}

/* ---------- arranque ---------- */
async function load() {
  try {
    const rows = await store.load();
    if (!DEMO) reports.clear();
    rows.forEach(upsert);
    lastLoad = Date.now(); loadErr = false;
    render();
  } catch (e) {
    console.error(e); loadErr = true; renderLive();
    // si la base no responde, reintenta con espera al azar (20–60 s) para no golpearla todos a la vez
    if (!lastLoad) setTimeout(load, 20000 + Math.random() * 40000);
  }
}
// límites de las ciudades (línea marcada) y su nombre con el mapa alejado
// fuera del Encarnación el mapa se oscurece: un polígono del tamaño del mundo con las ciudades como huecos
if (window.CIUDADES) {
  map.createPane("mascara"); map.getPane("mascara").style.zIndex = 350; map.getPane("mascara").style.pointerEvents = "none";
  const mundo = [[-85, -180], [-85, 180], [85, 180], [85, -180]];
  const huecos = window.CIUDADES.features.map((f) => f.geometry.coordinates[0].map(([x, y]) => [y, x]));
  L.polygon([mundo, ...huecos], { pane: "mascara", stroke: false, fillColor: "#0b1016", fillOpacity: 0.25, interactive: false }).addTo(map);
}
map.on("moveend", () => {
  if (arbOn && (zoomArb !== map.getZoom() || !limiteArb.contains(map.getBounds()))) renderArboles();
});
const ciudLayer = L.geoJSON(window.CIUDADES || { type: "FeatureCollection", features: [] }, {
  style: { color: "#1b1f24", weight: 2.2, opacity: 0.55, fill: false }, interactive: false,
}).addTo(map);
const ciudLabels = L.layerGroup((window.CIUDADES ? window.CIUDADES.features : []).map((f) =>
  L.tooltip({ permanent: true, direction: "center", className: "clabel", interactive: false }).setLatLng([f.properties.lat, f.properties.lng]).setContent(f.properties.nombre)));
// nombres de barrios: se crean solo con zoom ≥ 14 y solo los que están en pantalla (más liviano en celulares)
const conNombre = new Set();
function etiquetas() {
  const z = map.getZoom();
  if (z < 14) { if (!map.hasLayer(ciudLabels)) ciudLabels.addTo(map); }
  else if (map.hasLayer(ciudLabels)) ciudLabels.remove();
  if (z < 14) { conNombre.forEach((l) => l.unbindTooltip()); conNombre.clear(); return; }
  const vb = map.getBounds().pad(0.2);
  layer.eachLayer((l) => {
    const ver = vb.intersects(l.getBounds());
    if (ver && !conNombre.has(l)) { l.bindTooltip(l.feature.properties.nombre, { permanent: true, direction: "center", className: "blabel", interactive: false }); conNombre.add(l); }
    else if (!ver && conNombre.has(l)) { l.unbindTooltip(); conNombre.delete(l); }
  });
}
const zoomCls = () => { $("#map").classList.toggle("showlabels", map.getZoom() >= 14); etiquetas(); };
map.on("zoomend", zoomCls);
map.on("moveend", () => { if (map.getZoom() >= 14) etiquetas(); });
function ubicarVistaCompartida(barrio) {
  const l = barrio && layer.getLayers().find((x) => x.feature === barrio);
  map.fitBounds(l ? l.getBounds() : layer.getBounds(), { paddingTopLeft: [8, layout() + 8], paddingBottomRight: [8, 80], maxZoom: l ? 15 : undefined, animate: false });
  return l;
}
const vistaInicial = leerVistaCompartida();
if (vistaInicial) aplicarVistaCompartida(vistaInicial);
const barrioInicial = ubicarVistaCompartida(vistaInicial?.barrio);
zoomCls();
render();
if (barrioInicial) openPopup(barrioInicial.feature);
// Un enlace en una pestaña que ya tenía abierto el mapa también restaura la vista.
addEventListener("hashchange", () => {
  const estado = leerVistaCompartida();
  if (!estado) return;
  aplicarVistaCompartida(estado);
  closeSheets();
  map.closePopup();
  const l = ubicarVistaCompartida(estado.barrio);
  if (!DEMO && view.hours > loadedH) load();
  render();
  if (l) openPopup(l.feature);
});
load().then(() => { if (!POLL) store.subscribe(); retryPending(); });
setTimeout(() => { if (!DEMO && !lastLoad) { slowLoad = true; renderLive(); } }, 12000);
// consulta de reportes nuevos: intervalo con variación al azar (para no pegarle todos juntos a la base)
// y que se espacia solo, hasta 5 min, si la base responde lento o con error
if (POLL) {
  const base = Math.max(30, C.POLL_SEGUNDOS || 60) * 1000;
  let espera = base;
  const ciclo = () => setTimeout(async () => {
    const t0 = Date.now(), fallos = pollFails;
    try { await pollNuevos(); } catch (e) {}
    const lento = Date.now() - t0 > 6000 || pollFails > fallos;
    espera = lento ? Math.min(espera * 2, 300000) : base;
    ciclo();
  }, espera * (0.85 + Math.random() * 0.3));
  ciclo();
}
loadPuntos(); loadStats();
// Ahorro de tráfico: con el canal en vivo funcionando, los datos llegan solos.
// Solo se recarga todo si el canal se cortó (cada 3 min) o como control cada 20 min.
let lastFull = Date.now();
setInterval(() => {
  if (DEMO || document.visibilityState !== "visible") return;
  const age = Date.now() - lastFull;
  if ((!live && !POLL && age > 3 * 60000) || age > 20 * 60000) { lastFull = Date.now(); load(); loadPuntos(); }
}, 60000);
setInterval(() => { if (document.visibilityState === "visible") loadStats(); }, 5 * 60000);
setInterval(() => { if (!DEMO && POLL && document.visibilityState === "visible") loadPuntos(); }, 5 * 60000);
// árboles de 48 h: cada 3 min con la capa prendida o la lista abierta (la base arma la copia cada 2 min)
setInterval(() => { if (document.visibilityState === "visible" && (arbOn || $("#sheetRuta").classList.contains("show"))) { loadArb48(); loadVotosArb(); } }, 60000);
renderClock(); setInterval(renderClock, 60000); updateDock();
// respaldo por si el canal en vivo se corta: recarga cada 2 minutos
setInterval(renderLive, 60000);
setInterval(() => { try { nudgeCheck(); } catch (e) {} }, 5 * 60000);
document.addEventListener("visibilitychange", () => {
  if (!DEMO && document.visibilityState === "visible" && Date.now() - lastFull > 10 * 60000) { lastFull = Date.now(); load(); loadPuntos(); loadStats(); }
});
/* ---------- contador anónimo de visitas ----------
   Al abrir: 1 registro. Mientras el mapa está en pantalla: 1 "ping" cada 5 min,
   para saber cuánta gente hay en simultáneo. Si falla, no pasa nada. */
(function () {
  if (DEMO || C.CONTAR_VISITAS === false || !sb) return;
  const sesion = (crypto.randomUUID ? crypto.randomUUID() : Date.now().toString(36) + Math.random().toString(36).slice(2));
  let off = false;
  const enviar = (tipo) => {
    if (off) return;
    sb.from("visitas").insert({ device_id: deviceId, sesion, tipo, nuevo: tipo === "inicio" && PRIMERA_VISITA })
      .then(({ error, status }) => { if (error && (status === 404 || status === 401 || status === 403 || /visitas/.test(error.message || ""))) off = true; })
      .catch(() => {});
  };
  setTimeout(() => enviar("inicio"), 3000 + Math.random() * 4000);
  setInterval(() => { if (document.visibilityState === "visible") enviar("ping"); }, 5 * 60000);
})();
})();

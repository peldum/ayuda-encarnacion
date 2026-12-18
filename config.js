// ============================================================
//  CONFIGURACIÓN — es el único archivo que tenés que editar
// ============================================================
//
//  Mientras SUPABASE_URL esté vacío, la app funciona en MODO PRUEBA:
//  los reportes se guardan solo en tu navegador y nadie más los ve.
//
//  Para activarla de verdad: pegá acá los datos de tu proyecto de Supabase
//  (Project Settings → API) y volvé a subir la carpeta.

window.CONFIG = {
  SUPABASE_URL: "https://dmxouvnlkpzsxiknvymn.supabase.co",
  // clave "anon public" (es pública por diseño; la seguridad está en las reglas de sql/instalar.sql)
  SUPABASE_ANON_KEY: "sb_publishable_Q_GEZnkJ0SiB4cNK_Sf10A_NQDtINBF",

  // Aviso manual arriba del mapa (dejá "" para no mostrar nada). Ej: "ANDE informa: 60% repuesto en zona sur"
  AVISO: "",

  // Modo liviano: en vez del canal "en vivo" de Supabase (pesado con miles de personas),
  // cada navegador pide solo los reportes nuevos cada POLL_SEGUNDOS. Recomendado con mucho tráfico.
  TIEMPO_REAL: false,
  POLL_SEGUNDOS: 90,

  // Mínimo de reportes para pintar un barrio (con menos queda en gris)
  MIN_REPORTES: 3,

  // Inicio de la emergencia (para el contador de horas de arriba). Dejá "" para no mostrarlo.
  CORTE_INICIO: "",
  CORTE_ETIQUETA: "",

  // Pregunta opcional "¿Hay un árbol caído en tu cuadra?" en el reporte
  PREGUNTA_ARBOL: true,
  FOTOS_ARBOL: true,
  // Foto opcional del agua en el reporte de inundación. Requiere sql/actualizar-fotos-agua.sql
  FOTOS_AGUA: true,
  UBICACION_ARBOL: true,
  // contador anónimo de visitas
  CONTAR_VISITAS: true,

  // Puntos de ayuda (ollas populares, acopio, refugios, agua, carga de celulares…). false = oculto
  PUNTOS_AYUDA: true,

  // Operadoras que se pueden elegir
  OPERADORAS: ["Tigo", "Personal", "Claro"],
  OPERADORA_COLOR: { Tigo: "#0033a0", Personal: "#00b9ee", Claro: "#da291c" },

  // Link oficial del sitio (el que se comparte). Vacío hasta que el sitio esté publicado.
  SITIO_URL: "https://ayudaencarnacion.org/",
  HASHTAG: "AyudaEncarnacion",   // sin tilde ni #: así funciona igual en X, Facebook e Instagram
  // Código original en el que se basa este mapa (licencia MIT, Guido Boselli)
  REPO_URL: "https://github.com/peldum/ayuda-encarnacion",
  GRACIAS: "Basado en el código abierto de mapaemergencia.org, de Guido Boselli y colaboradores (licencia MIT). Gracias a ellos y a los vecinos que reportan.",

  // Aviso que aparece como mucho UNA vez por día en cada celular (null para apagarlo)
  AVISO_NUEVO: null,
  // Cinta de avisos que pasa arriba del mapa. Cada aviso es un renglón. urgente:true lo pone en rojo fuerte.
  // Para apagarla, dejá la lista vacía: CINTA: []
  // IMPORTANTE: el nivel del río se escribe a mano, copiado de la fuente oficial, con fecha y fuente.
  // "hasta": fecha y hora en que el aviso se borra solo (hora de Paraguay). Sin "hasta", queda siempre.
  CINTA: [
    { texto: "⚠ URGENTE HOY 14/12: Ruta 6 CERRADA en la zona de Arroyo Porã por desborde de agua, todo el día. No intentes cruzar: imposible de transitar.", urgente: true, hasta: "2026-12-15T06:00:00-03:00" },
    // Fuente: Meteorología Encarnación, 18/12/2026 16:35
    { texto: "⛈ ALERTA DE TORMENTA HOY 18/12: tormentas intensas en Encarnación y Cambyretá. Puede llover mucho en poco tiempo, con rayos y ráfagas fuertes. Quedate bajo techo y lejos de cables caídos. (Fuente: Meteorología Encarnación)", urgente: true, hasta: "2026-12-19T08:00:00-03:00" },
    // Fuente: comunicado de la Municipalidad de Cambyretá (14/12/2026)
    { texto: "🏠 CAMBYRETÁ: albergue habilitado para familias afectadas en el Polideportivo Nene Penzkofer (al lado de la Municipalidad). Emergencias Municipalidad de Cambyretá: 0985 759402", urgente: true },
    { texto: "EMERGENCIAS: Policía 911 · Bomberos 132 · Ambulancia (SEME) 141", urgente: true },
    { texto: "Emergencias municipales las 24 h: 0981 778 187 · Centro de Operaciones de Emergencia (COE): 071 206 917" },
    { texto: "Cables caídos o sin luz: ANDE 160 · Sin agua: ESSAP 162" },
    { texto: "Avisos oficiales del clima: meteorologia.gov.py/avisos" },
    { texto: "Todos los teléfonos (hospitales, comisarías, radios): tocá Teléfonos, arriba a la derecha." },
    { texto: "Sitio ciudadano, no oficial." }
  ],

  NOVEDADES: [
    { fecha: "Sitio en prueba", titulo: "Mapa en preparación", texto: "Este mapa todavía está en prueba: los datos no son reales. Las zonas de Cambyretá son aproximadas (tomadas del mapa de localidades de SENEPA), no son límites oficiales." }
  ],

  TEXTO_COMPARTIR: "Inundaciones en Encarnación y Cambyretá: reportá cómo está tu barrio (agua, luz, señal) y encontrá ollas y refugios cerca. Mapa ciudadano y gratis.",
  TEXTO_ACTUALIZAR: "¿Cambió algo en tu casa? Entrá al mapa de ayuda de Encarnación y Cambyretá y actualizá tu reporte: así se ve dónde todavía falta.",

  // WhatsApp municipal para árboles caídos. Vacío = el botón no aparece. (A CONFIRMAR)
  ARBOLES_WA: "",

  // Info útil (botón "Info"). Cada grupo se ve como un tema que se abre y se cierra.
  // tel: número para llamar · wa: WhatsApp (con 595 adelante, sin el 0) · url: enlace · detalle: texto chico
  // abierto:true = el tema aparece desplegado al entrar.
  // Fuente: números difundidos por las autoridades y directorio ciudadano de Encarnación (14/12/2026).
  // Si un número cambia, se corrige acá.
  INFO: [
    { titulo: "Emergencias", abierto: true, items: [
      { nombre: "Policía Nacional", tel: "911" },
      { nombre: "Bomberos Voluntarios", tel: "132" },
      { nombre: "Emergencias médicas (SEME)", tel: "141" },
      { nombre: "Emergencias municipales (24 h)", tel: "0981 778 187" },
      { nombre: "Centro de Operaciones de Emergencia (COE)", tel: "071 206 917" },
      { nombre: "COE · segunda línea", tel: "071 206 918" },
      { nombre: "Policía Municipal", tel: "071 205 880" },
      { nombre: "SOS Mujer", tel: "137" },
      { nombre: "Fono Ayuda · niños y adolescentes", tel: "147" },
      { nombre: "ANDE (luz)", tel: "160" },
      { nombre: "ESSAP (agua)", tel: "162" }
    ]},
    { titulo: "Bomberos", items: [
      { nombre: "Central nacional", tel: "132" },
      { nombre: "Bomberos Amarillos · Compañía K102", tel: "071 208 532" },
      { nombre: "Bomberos Azules · Encarnación", tel: "071 204 600" }
    ]},
    { titulo: "Hospitales y sanatorios", items: [
      { nombre: "Hospital Regional", tel: "071 202 271" },
      { nombre: "Hospital Regional · segunda línea", tel: "071 202 272" },
      { nombre: "Hospital Pediátrico Municipal", tel: "071 207 138" },
      { nombre: "Hospital Pediátrico · WhatsApp", wa: "595984920009", detalle: "0984 920 009" },
      { nombre: "IPS Encarnación", tel: "021 290 136" },
      { nombre: "Hospital Oncológico", tel: "021 338 4050" },
      { nombre: "Sanatorio Itapúa", tel: "071 202 636" },
      { nombre: "Río Medical Center", tel: "0975 101 090" },
      { nombre: "Río Medical Center · WhatsApp", wa: "595975184422", detalle: "0975 184 422" },
      { nombre: "Sanatorio Don Bosco", tel: "071 203 937" },
      { nombre: "Sanatorio Don Bosco · WhatsApp", wa: "595985110852", detalle: "0985 110 852" },
      { nombre: "Sanatorio del Sur", tel: "071 203 662" },
      { nombre: "Instituto Privado del Trauma · WhatsApp", wa: "595985735084", detalle: "0985 735 084" }
    ]},
    { titulo: "Comisarías", items: [
      { nombre: "Comisaría 1.ª", tel: "071 202 229" },
      { nombre: "Comisaría 3.ª", tel: "071 202 503" },
      { nombre: "Comisaría 4.ª · Poti'y", tel: "071 203 445" },
      { nombre: "Comisaría 4.ª · Poti'y (celular)", tel: "0992 985 255" },
      { nombre: "Comisaría 5.ª · Mbo'i Ka'e", tel: "0985 507 082" },
      { nombre: "Comisaría 40.ª · San Isidro", tel: "0217 274 971" },
      { nombre: "Comisaría 40.ª · San Isidro (celular)", tel: "0983 417 225" },
      { nombre: "Comisaría 106.ª · San Pedro Curupayty", tel: "071 207 705" },
      { nombre: "Comisaría 107.ª · Ka'aguy Rory", tel: "0986 655 666" }
    ]},
    { titulo: "Luz (ANDE)", items: [
      { nombre: "Reclamos: falta de luz, cables caídos, alumbrado", tel: "160" },
      { nombre: "ANDE · WhatsApp", wa: "595962160160", detalle: "0962 160 160" },
      { nombre: "ANDE · página web", url: "https://www.ande.gov.py" }
    ]},
    { titulo: "Agua (ESSAP)", items: [
      { nombre: "Reclamos", tel: "162" },
      { nombre: "Línea gratuita", tel: "0800 11 0888" },
      { nombre: "Atención telefónica", tel: "021 729 0007" },
      { nombre: "Oficina Encarnación", tel: "071 203 999" },
      { nombre: "Planta Encarnación", tel: "071 202 080" },
      { nombre: "ESSAP · página web", url: "https://www.essap.com.py" }
    ]},
    { titulo: "Municipalidad y servicios", items: [
      { nombre: "Municipalidad de Encarnación", tel: "071 204 800" },
      { nombre: "Emergencias municipales (24 h)", tel: "0981 778 187" },
      { nombre: "Aseo Urbano", tel: "071 204 800", detalle: "Pedir interno 46" },
      { nombre: "Dirección de Tránsito", tel: "071 204 800", detalle: "Pedir interno 34" },
      { nombre: "Guardia de Tránsito", tel: "071 204 800", detalle: "Pedir interno 17" },
      { nombre: "Higiene, Salubridad y Medio Ambiente", tel: "071 204 800", detalle: "Pedir interno 110" },
      { nombre: "CODENI (niñez)", tel: "071 201 077" },
      { nombre: "Terminal de Ómnibus", tel: "071 203 460" },
      { nombre: "Guía telefónica (COPACO)", tel: "118" },
      { nombre: "Municipalidad · página web", url: "https://encarnacion.gov.py" }
    ]},
    { titulo: "Clima y alertas oficiales", items: [
      { nombre: "Avisos meteorológicos (DMH)", url: "https://www.meteorologia.gov.py/avisos" },
      { nombre: "Meteorología (DMH) · central", tel: "021 438 1000" },
      { nombre: "Alertas tempranas (SEN)", url: "https://www.satsen.com.py" },
      { nombre: "SEN · alertas", tel: "0986 111 001" },
      { nombre: "SEN · alertas, segunda línea", tel: "0983 235 331" },
      { nombre: "DINAC · central", tel: "021 211 366" }
    ]},
    { titulo: "Ambiente y denuncias", items: [
      { nombre: "Gobernación de Itapúa · Secretaría del Ambiente", tel: "071 204 568", detalle: "Pedir interno 1044" },
      { nombre: "Gobernación de Itapúa · página web", url: "https://itapua.gov.py" },
      { nombre: "MADES (Ministerio del Ambiente)", tel: "021 287 9000" },
      { nombre: "MADES · página web", url: "https://www.mades.gov.py" }
    ]},
    { titulo: "Radios", items: [
      { nombre: "Radio Paraná · 89.7 FM", tel: "071 204 566" },
      { nombre: "Radio Paraná · segunda línea", tel: "071 205 256" },
      { nombre: "Radio Santa Helena · 103.9 FM", tel: "071 204 982" },
      { nombre: "Radio Santa Helena · segunda línea", tel: "071 204 983" },
      { nombre: "Radio Pop · 93.3 FM", tel: "071 207 345" },
      { nombre: "FM del Sur · 106.5 FM (Capitán Miranda)", tel: "071 207 410" },
      { nombre: "FM del Sur · segunda línea", tel: "071 207 411" },
      { nombre: "Río FM · 105.1 FM (Cambyretá)", tel: "071 202 153" },
      { nombre: "Río FM · segunda línea", tel: "071 205 541" },
      { nombre: "Radio Encarnación · AM 760", tel: "071 208 031" }
    ]}
  ]
};

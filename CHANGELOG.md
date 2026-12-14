# Actualizaciones

Historial del proyecto original, [mapaemergencia](https://github.com/guidoboselli/mapaemergencia) de Guido Boselli (Gran Asunción), del que se adaptó este mapa. De lo más nuevo a lo más viejo.

## Gracias

Este mapa también se hizo con ideas de la comunidad. Varias propuestas llegaron por GitHub antes o al mismo tiempo que las hacíamos, y terminaron formando parte del mapa. Gracias a:

- [@curcov](https://github.com/curcov): el análisis del límite de conexiones en vivo de Supabase y la propuesta de pedir solo los reportes nuevos en vez de recargar todo, con un mensaje de estado que no se lea como "no tenés internet". Es el "modo liviano" que sostuvo el mapa con miles de vecinos conectados. También la solución para que el recuadro del barrio no se cierre solo, incorporada tal cual (#1), y la idea de sumar el Gran Asunción, que llegó en la v2.0 (#2).
- [@oscarnortiz](https://github.com/oscarnortiz): las ideas de marcar árboles caídos con su ubicación exacta y de prender y apagar capas del mapa, y de que los vecinos confirmen si un árbol "sigue ahí" o "ya lo levantaron". Las tres hoy están en el mapa (#4, #5, #6).
- [@juanpa27](https://github.com/juanpa27): la idea de sumar ciudades vecinas, empezando por Lambaré, y de ver los datos por ciudad, que llegó con el Gran Asunción (#3).
- [@gomezag](https://github.com/gomezag): la idea de ver los reportes hora por hora, que hoy está en el panel técnico y en el gráfico por hora de "Buenas noticias" (#7).
- [@mkipp77-lab](https://github.com/mkipp77-lab): las ideas de recuperar un reporte que no se pudo enviar y de avisar con claridad en qué estado quedó cada envío (#8), y de destacar en el semáforo la información más reciente (#10). Las dos hoy están en el mapa. Además, la corrección del color por frescura al filtrar por operadora, incorporada tal cual (#11). Y dos aportes más incorporados tal cual: el cartel del barrio con los reportes de la operadora elegida (#19) y el enlace para compartir un barrio con sus filtros (#20).
- [@mugiwarafx](https://github.com/mugiwarafx): encontró y arregló que los votos "Sigue ahí" / "Ya lo levantaron" no se guardaban en la base (#14), y tres optimizaciones incorporadas tal cual: árboles dibujados solo cerca de la zona visible (#15), resumen y buscador de barrios más ágiles (#16) y la capa Puntos dibujada en mosaicos (#17).
- [@marioungui](https://github.com/marioungui): cargar las calles solo al terminar de mover el mapa y el celeste de Personal, tomados de su propuesta de ahorro de datos y mejoras para celulares (#13).

Y gracias a los miles de vecinos que reportaron y compartieron el link.

## v2.4.5 · 14/12/2026
- Cartel del barrio más simple: el estado arriba en una etiqueta de color, tres cifras grandes en positivo (% con luz, con agua y con señal buena) y dos líneas cortas (cambios de luz y árboles). El resto (cantidades exactas, operadoras, sin luz desde el corte) queda en "Más detalle". En modo oscuro, el cartel también es oscuro.
- Compartir un barrio: con un barrio abierto, "Compartir" manda un enlace que abre el mapa en ese barrio con los mismos filtros (@mkipp77-lab, #20). Solo lleva el código del barrio y los filtros.
- Con el filtro por operadora, el cartel muestra los reportes de esa operadora (@mkipp77-lab, #19).

## v2.4.4 · 14/12/2026
- Árboles: "Sigue ahí" deja elegir cómo está ahora ("Igual que antes", "Ahora: ocupa un carril", etc.). El estado de cada árbol es el del reporte más reciente, no el más grave que alguien marcó: un árbol que pasó de cortar la calle a ocupar un carril ahora se ve así.
- "En la vereda" pasa a ser "En la vereda o el paseo central", donde se suelen juntar las ramas para despejar las calles.
- Informe en vivo: la frase principal habla en positivo. Cuando más de la mitad tiene luz, lo dice: "Más de la mitad ya tiene luz: el X% de los que reportaron en las últimas 12 h".
- Informe en vivo, tarjetas de arriba en positivo: "mejoras reportadas" (volvió la luz, el agua o la señal, sin que nada empeore) como cifra principal con el total de actualizaciones abajo, y "% con luz" en lugar de "% sin luz" (en verde cuando pasa del 50%).
- Base de datos: parche 19 (se puede volver a marcar el mismo árbol si cambió su estado, el informe toma el último estado y se cuentan las mejoras).

## v2.4.3 · 14/12/2026
- Informe en vivo: la tarjeta de árboles de arriba muestra primero los árboles despejados (en verde) y abajo cuántos confirmados quedan sin levantar. La frase principal también lo dice: "Ya se despejaron X árboles y quedan confirmados en Y puntos".

## v2.4.2 · 13/12/2026
- Aviso "Ayudanos a actualizar el mapa": sale como mucho una vez por día en cada celular. Pide actualizar el reporte si volvió la luz o el agua, cuenta que ahora se pueden marcar todos los árboles caídos que se vean y explica "Ya lo despejamos". Trae dos botones: "Actualizar mi reporte" y "Marcar un árbol caído". Se cambia o se apaga desde config.js (AVISO_NUEVO).
- Novedad del día en el Resumen: "Marcá todos los árboles caídos que veas".
- Avisos espaciados: como mucho uno por visita y al menos 30 minutos entre uno y otro. Si en una visita salió el aviso de Novedades, en esa visita no se pregunta "¿Cambió algo en tu barrio?".
- "¿Cambió algo en tu barrio?" pregunta menos: cada 4 h a quien le falta algo (antes 1 h) y cada 12 h a quien tiene todo bien (antes 6 h). Si se cierra, no vuelve por 3 h.
- Se quitó la pregunta "¿Hay un árbol caído en tu cuadra?": los árboles tienen su propia pestaña.
- Informe en vivo: los árboles empiezan por lo resuelto, con un recuadro verde de árboles ya despejados (vecinos que avisaron que levantaron el de su cuadra, despejados con votos o con foto del después, y los registrados por cuadrillas).

## v2.4.1 · 13/12/2026
Árboles más claros y más livianos.
- Los puntos muy cercanos se unen: lo marcado con ubicación exacta a menos de 50 m es el mismo árbol, y los reportes "en mi cuadra" se suman al árbol exacto que esté a menos de 100 m. Así se ven menos duplicados.
- Por defecto se ven solo los árboles confirmados (2 vecinos, un "sigue ahí" o una foto), más los que marcaste vos. Los de un solo reporte aparecen con el filtro "Sin confirmar", en gris y con borde punteado.
- La mitad de datos para el celular: la copia de árboles va en filas cortas y se pide cada 15 minutos; los árboles marcados y despejados se actualizan cada 2 minutos.
- Los filtros responden al instante: el cálculo se hace una vez y se reutiliza hasta que cambian los datos.
- Antigüedad: por defecto se ven los árboles con actividad en las últimas 24 h (último reporte o "sigue ahí"), con opción de 6, 12 o 48 h. Un árbol reportado hace 40 h que nadie volvió a confirmar probablemente ya lo levantaron.
- Lista: nuevo orden "Más recientes", y el botón "Lista" pasa al lado de "Marcar árbol".
- "📍 Cerca mío": el mapa te ubica con un punto azul y se acerca a tu zona, para no buscar a ciegas.
- Arreglo: la fila de filtros de árboles se veía aunque la capa Árboles estuviera apagada.
- Base de datos: parche 18.

## v2.4 · 13/12/2026
Árboles aparte del reporte de la casa, pensado para las cuadrillas y para quien recorre el barrio marcando árboles.
- "Reportar" tiene dos pestañas: **Mi casa** (luz, agua y señal) y **Árbol caído**. Cada celular puede marcar todos los árboles que quiera, de a uno, con GPS (siempre una posición nueva) o en el mapa, y con foto. Al terminar, "Marcar otro árbol".
- Al elegir el estado, cada opción explica qué significa ("Corta el paso: los autos no pueden pasar por esa calle") y se pide marcar lo que se ve, no lo peor que podría pasar.
- "Sobre cables" tiene color propio (violeta ⚡): es otro trabajo que una calle cortada.
- Antes y después: en cada árbol, "Ya lo despejamos · foto del después". Con esa foto alcanza una persona para darlo por despejado, y la ficha muestra las dos fotos. También se puede registrar como despejado un árbol que nadie había reportado.
- Los árboles se ven siempre los de las últimas 48 h, sin importar el período elegido arriba (antes, con 2 h, se veían menos de los que había).
- Barra de árboles: filtros por Cables, Corta el paso, Carril, Vereda, Con foto y Despejados, y **Lista** ordenada por cercanía, urgencia o barrio, con "Ir" (Google Maps), ruta de hasta 10 paradas y descarga CSV con el filtro aplicado.
- Se recuperan los árboles que se habían perdido cuando un vecino reportó un segundo árbol (antes cada celular tenía uno solo).
- Base de datos: parche 17 (tabla de árboles, foto del después y copia de los árboles de 48 h cada 2 minutos).

## v2.3 · 13/12/2026
Foco en la recuperación: en estas horas lo más útil es que cada vecino actualice cuando le vuelve la luz, para que el mapa se pinte de verde.
- Resumen: "Buenas noticias" pasa arriba de todo, con una cifra nueva: de los vecinos que reportaron sin luz y después actualizaron, cuántos ya la recuperaron ("3 de cada 10").
- Dos botones nuevos ahí mismo: "Actualizar mi reporte" y "Pedir a vecinos que actualicen" (WhatsApp o el menú de compartir del celular).
- "Buenas noticias" cuenta siempre las últimas 6 h, sin importar el período elegido. El resumen para compartir también usa 6 h y suma la cifra de recuperación.
- Informe en vivo: recuadro de recuperación, "Progreso" en las últimas 6 h (con el total de 24 h abajo) y "Servicios ahora", ciudades y operadoras con el último reporte de cada vecino en 12 h (antes 24 h). Se aclara que el % sin luz tiende a exagerar, porque quien sigue sin luz reporta más seguido.
- Textos para compartir: piden reportar y también actualizar cuando vuelve la luz. Novedad del día en el Resumen: "Si te volvió la luz, actualizá".
- Base de datos: parche 16 (la cifra de recuperación se calcula junto con el informe, cada 5 minutos).

## v2.2 · 13/12/2026
- Árboles: los votos "Sigue ahí" / "Ya lo levantaron" ahora sí se guardan. Por un error, desde la v2.1 fallaban sin avisar en el sitio real (arreglo de @mugiwarafx, #14).
- Más rápido en celulares: los árboles se dibujan solo cerca de la zona visible (#15), el resumen y el buscador de barrios no reprocesan todos los reportes con cada letra (#16), la capa Puntos se dibuja en mosaicos en vez de un círculo por vecino (#17), y las calles se descargan solo cuando el mapa termina de moverse (#13).
- Semáforo por operadora: el color tenue usa el último reporte de esa operadora (#11). Personal se muestra en celeste (#13).
- El aviso "¿Cambió algo?" se adapta: cada 1 hora para quien todavía le falta algo, y cada 6 horas para quien ya tiene luz, agua y señal. Los avisos de "tus vecinos dicen que volvió/se cortó la luz" siguen igual.
- Al entrar por primera vez, el mapa muestra solo los barrios; la capa de puntos de ayuda arranca apagada.

## v2.1.5 · 12/12/2026
- "Enviar mi reporte por WhatsApp": después de reportar, y en "Actualizar", cada vecino puede mandar su reporte a quien quiera (su comisión vecinal, la Municipalidad, su familia) con un código para el seguimiento. El reporte sigue siendo anónimo: el código identifica siempre al mismo celular, sin nombre ni teléfono. El mapa no envía nada por su cuenta.
- El antiguo "Compartir por WhatsApp" pasa a llamarse "Invitar a vecinos a reportar".

## v2.1.4 · 12/12/2026
- Árboles: con el mapa alejado, los árboles cercanos se agrupan en una burbuja con la cantidad y el color del más grave. Al tocarla, el mapa se acerca; de cerca se ven uno por uno. Además el mapa dibuja muchos menos marcadores y va más fluido en celulares.
- Fuera del Gran Asunción el mapa se oscurece levemente, para que resalte la zona con datos por barrio.
- "Por ciudad" suma la fila "Otras zonas": los vecinos que reportan fuera de las 10 ciudades (cerca del 3%, sobre todo Ypané, Limpio y Areguá) suman al total aunque no pinten barrios. El oscurecido de afuera es más suave para que esos reportes se vean.
- Leyenda: en la compu vuelve la versión completa en columna; en el celular sigue la compacta de una línea. Los corazones de ayuda son un poco más chicos.
- Foto del árbol: además de sacarla en el momento, se puede elegir de la galería, por ejemplo una foto sacada sin señal. Igual se le borran la ubicación y los datos de la cámara.
- Resumen: el botón "Ver informe en vivo" pasa al encabezado, visible apenas se abre, y "Buenas noticias" muestra los 2 barrios que más mejoran.

## v2.1.3 · 12/12/2026
- Puntos de ayuda: un solo aviso de "ya no está" ya no oculta el punto (antes bastaba el último voto, y en un momento quedaron ocultos los 42 puntos). Se cierra con 2 vecinos distintos que avisan que ya no está, o tras 2 días sin confirmar, igual que los árboles.
- Los puntos de ayuda se ven como corazones azules, igual que el ícono de la capa. Un punto cerrado queda 24 h como corazón gris, para marcar que ahí hubo ayuda, y después sale del mapa.

## v2.1.2 · 12/12/2026
- Informe en vivo: debajo de "actualizaciones" se muestra cuántas fueron cambios de estado reales (volvió o se cortó la luz, el agua o la señal), para distinguirlas de los "sigo igual".
- El aviso "¿Cambió algo?" al volver a entrar aparece si tu último reporte tiene más de 1 hora (antes, 10 minutos), justo cuando deja de contar como reciente en el semáforo.

## v2.1.1 · 12/12/2026
- Fotos de árboles sin señal: la foto queda guardada en el teléfono junto con el reporte y se sube sola cuando vuelve la señal. Antes, el reporte se guardaba pero la foto se perdía.
- Leyenda del mapa compacta: los colores en una fila y la intensidad debajo. Ocupa menos de un tercio que antes. La explicación completa de los colores pasó a Info.

## v2.1 · 12/12/2026
- Árboles: al tocar un árbol en el mapa, cualquier vecino puede marcar "Sigue ahí" o "Ya lo levantaron" (idea de @oscarnortiz, #6). Un árbol cuenta como confirmado con 2 reportes, o con 1 reporte + 1 "sigue ahí". Cuando 2 vecinos dicen que ya lo levantaron, se muestra con ✓ durante 24 h y sale del conteo. Las mismas reglas valen en el mapa, el Resumen, el informe y los contadores.
- Los árboles levantados también suman en "Buenas noticias" y en el informe en vivo.
- Semáforo: el color de cada barrio es más fuerte cuanto más reciente es su último reporte (última hora, de 1 a 3 h, más de 3 h), explicado en la leyenda. No cambia ningún porcentaje (idea de @mkipp77-lab, #10).
- Envíos: si el servidor rechaza un reporte que estaba en espera, ya no se pierde. Aparece "Revisar y reintentar" con las respuestas y el comentario cargados. Los avisos distinguen enviado, pendiente y guardado sin conexión, y avisan si el teléfono no pudo guardarlo (idea de @mkipp77-lab, #8).
- Antiabuso: cada celular puede marcar un mismo árbol una vez cada 6 h, y como mucho 10 árboles por minuto.
- Base de datos: `sql/instalar.sql` incluye la tabla `arboles_votos`.
- Cómo aportar: [CONTRIBUTING.md](CONTRIBUTING.md). El código se revisa cada 12 o 24 horas, y por ahora la prioridad son las optimizaciones antes que las funciones nuevas.

## v2.0 · 12/12/2026
Primeras 24 horas después del lanzamiento. El repositorio pasa a mostrar el estado actual: la base completa está en `sql/instalar.sql` y las consultas en `sql/consultas/`. Los parches anteriores quedan en el historial.

- El recuadro de un barrio ya no se cierra solo cuando llegan reportes nuevos: se actualiza (solución de @curcov, PR #1).
- **Buenas noticias:** el Resumen muestra en verde cuántos hogares recuperaron la luz y el agua, cuántos árboles se levantaron y los barrios que más mejoran. El informe suma la sección "Progreso" (24 h) con un gráfico por hora.
- **Informe en vivo:** sección "Por ciudad" y rankings de barrios que incluyen el Gran Asunción. Los reportes que se habían guardado sin barrio quedaron ubicados en el suyo.
- Info: sin novedades (están en el Resumen) y con links al informe en vivo y al panel técnico.
- **Panel técnico** (`/panel.html`): uso del sitio y datos técnicos, separados del informe en vivo. El informe público queda enfocado en la situación de los vecinos.
- Resumen: una línea con el % sin señal de cada operadora.
- **Informe en vivo:** señal por operadora (Tigo, Personal, Claro): qué parte de cada una tiene señal buena, va y viene o no tiene.
- **Resumen renovado, más simple:** el período elegido se ve y se cambia desde ahí, gráficos de luz, agua y señal, cifras por ciudad con barras (al tocar una, el mapa va a esa ciudad), los 5 barrios más críticos y un buscador para encontrar el tuyo. Las descargas quedan plegadas al final. La evolución, las operadoras y el detalle de árboles quedaron en el informe en vivo.
- Info: se sacaron los links automáticos que algunos celulares agregaban a los nombres de ciudades.
- **Gran Asunción:** más de 4 de cada 10 reportes llegaban de fuera de Asunción, así que se sumaron 221 barrios de 9 ciudades (Lambaré, Fernando de la Mora, Villa Elisa, Luque, San Lorenzo, Ñemby, Mariano Roque Alonso, San Antonio y Capiatá), con los límites de cada ciudad. Los reportes que ya se habían hecho en esas zonas se ubican solos en su barrio.
- **Árboles caídos:** en todo el sitio se cuentan los puntos confirmados por 2 o más vecinos. Los reportes sin depurar quedan como dato secundario.
- **Más liviano:** el mapa carga y se actualiza más rápido, y le pide mucho menos a la base de datos.
- El botón "Barrios" pasó a llamarse "Resumen". Las actualizaciones de estado se cuentan aparte de los vecinos.

## v1.x · 11/12/2026
- **Informe en vivo** (`/informe.html`): cifras, evolución por hora, rankings de barrios y uso del sitio. Se actualiza solo cada 5 minutos.
- **Capas:** Barrios, Puntos, Árboles y Ayuda se prenden y apagan por separado.
- **Árboles caídos:** nivel de urgencia, foto opcional y ubicación propia del árbol (en tu cuadra o en otro lugar).
- **Aviso al volver:** si ya reportaste, el mapa te pregunta si cambió algo.
- Período por defecto: últimas 2 horas.

## Diciembre 2026
- Lanzamiento: reportes de luz, agua y señal por barrio de Asunción, semáforo por barrio, datos abiertos y código abierto.

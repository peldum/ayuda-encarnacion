# Mapa de ayuda · Inundaciones en Encarnación y Cambyretá

**👉 https://ayudaencarnacion.org** · #AyudaEncarnacion

Un mapa ciudadano y gratuito para las inundaciones en Encarnación y Cambyretá (Itapúa, Paraguay). Cada vecino cuenta cómo está su casa (agua, luz y señal), marca los peligros que ve en la calle y encuentra ollas populares, refugios y puntos de ayuda cerca.

Es una **iniciativa ciudadana**: no es un sitio oficial y no tiene fines de lucro. Está pensado para que lo pueda usar cualquiera, también las personas mayores: botones grandes, palabras simples y una guía en cada paso.

---

## Cómo se usa

1. Entrá a **ayudaencarnacion.org** desde el celular.
2. Tocá **Reportar** y contá cómo está tu casa: si entró agua, si tenés luz, agua y señal. Si querés, sumá una foto del agua.
3. En **Peligro en la calle** marcá lo que veas: árbol caído, cable caído, arroyo o río desbordado, calle inundada, pozo o socavón.
4. En **Ollas y refugios** encontrás dónde hay comida, un lugar para dormir o ropa, y podés cargar un punto de ayuda.
5. En **Teléfonos** están los números de emergencia.

Cada barrio se pinta como un semáforo: 🔴 crítico, 🟡 complicado, 🟢 bien y ⚪ pocos datos.

> ⚠️ **Esto no es un servicio de emergencias.** Reportar acá no avisa a nadie. Ante una emergencia, llamá al **911**. Por cables caídos o sin luz, ANDE atiende en el **160**.

## Privacidad

- Los reportes son **anónimos**: no se piden nombre ni teléfono.
- En el mapa público se muestra solo el barrio, nunca la dirección exacta de una casa.
- Sin cookies de seguimiento ni analytics.
- Las fotos se achican y se les borran los datos ocultos (como la ubicación del GPS) antes de subirse.

## Cómo ayudar

- **Reportá y compartí el link** en los grupos de WhatsApp de tu barrio.
- **¿Sabés programar?** Mirá [CONTRIBUTING.md](CONTRIBUTING.md) y la guía técnica en [TECNICO.md](TECNICO.md).

## Cómo está hecho

Es una página simple (HTML, CSS y JavaScript, sin compilar) con el mapa de [Leaflet](https://leafletjs.com) y calles de [OpenStreetMap](https://www.openstreetmap.org). Los datos se guardan en [Supabase](https://supabase.com) y la página está en [Vercel](https://vercel.com). Para instalar la base, se pega [sql/instalar.sql](sql/instalar.sql) en el SQL Editor de Supabase. Los avisos de la cinta de arriba y los teléfonos se cambian en [config.js](config.js).

## Créditos y licencia

Este mapa es una adaptación del proyecto de código abierto **[mapaemergencia](https://github.com/guidoboselli/mapaemergencia)**, de **Guido Boselli** y colaboradores, hecho para Asunción y el Gran Asunción. Gracias a ellos por compartirlo.

El código se publica bajo la **licencia MIT**, igual que el original: ver [LICENSE](LICENSE). El historial del proyecto original está en [CHANGELOG.md](CHANGELOG.md).

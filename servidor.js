/*
  Servidor local para VER el sitio en tu compu. No se usa en internet.
  Cómo usarlo: abrí una terminal en esta carpeta y escribí:  node servidor.js
  Después abrí en el navegador:  http://localhost:8080
*/
const http = require("http");
const fs = require("fs");
const path = require("path");

const PUERTO = process.env.PORT || 8080;
const RAIZ = __dirname;
const TIPOS = {
  ".html": "text/html; charset=utf-8", ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8", ".json": "application/json; charset=utf-8",
  ".geojson": "application/json; charset=utf-8", ".png": "image/png",
  ".svg": "image/svg+xml", ".ico": "image/x-icon", ".md": "text/plain; charset=utf-8"
};

http.createServer((pedido, respuesta) => {
  let ruta = decodeURIComponent(pedido.url.split("?")[0]);
  if (ruta.endsWith("/")) ruta += "index.html";
  const archivo = path.join(RAIZ, path.normalize(ruta));
  if (!archivo.startsWith(RAIZ)) { respuesta.writeHead(403); return respuesta.end("Prohibido"); }
  fs.readFile(archivo, (error, contenido) => {
    if (error) { respuesta.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" }); return respuesta.end("No encontrado"); }
    respuesta.writeHead(200, { "Content-Type": TIPOS[path.extname(archivo)] || "application/octet-stream", "Cache-Control": "no-cache" });
    respuesta.end(contenido);
  });
}).listen(PUERTO, () => console.log("Sitio abierto en http://localhost:" + PUERTO));

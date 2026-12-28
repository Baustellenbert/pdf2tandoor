// Macht die App installierbar und nimmt an, was andere Apps mit ihr teilen (Android).
const SPEICHER = "rezept2tandoor-1";
const HUELLE = ["/", "/app.js", "/style.css", "/manifest.webmanifest", "/symbol.svg", "/symbol-192.png"];

self.addEventListener("install", (e) => {
  e.waitUntil(caches.open(SPEICHER).then((c) => c.addAll(HUELLE)).then(() => self.skipWaiting()));
});

self.addEventListener("activate", (e) => {
  e.waitUntil((async () => {
    for (const name of await caches.keys()) if (name !== SPEICHER) await caches.delete(name);
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", (e) => {
  const url = new URL(e.request.url);
  if (url.origin !== location.origin || url.pathname.startsWith("/api/")) return;
  if (url.pathname === "/teilen" && e.request.method === "POST") e.respondWith(geteilt(e.request));
  else if (e.request.method === "GET") e.respondWith(huelle(e.request, url));
});

// Erst das Netz, damit neue Versionen sofort da sind. Ohne Netz die gemerkte Fassung.
async function huelle(anfrage, url) {
  try {
    const antwort = await fetch(anfrage);
    if (antwort.ok && HUELLE.includes(url.pathname) && !url.search) (await caches.open(SPEICHER)).put(url.pathname, antwort.clone());
    return antwort;
  } catch (fehler) {
    const gemerkt = await caches.match(anfrage.mode === "navigate" ? "/" : url.pathname);
    if (gemerkt) return gemerkt;
    throw fehler;
  }
}

async function geteilt(anfrage) {
  const formular = await anfrage.formData();
  const text = ["url", "text", "title"].map((k) => formular.get(k) || "").join(" ").trim();
  const dateien = formular.getAll("dateien").filter((d) => d.size);
  const ziel = new URL("/", location.origin);
  if (/https?:\/\//.test(text) || !dateien.length) {
    ziel.searchParams.set("geteilt", text);
  } else {
    const senden = new FormData();
    for (const d of dateien) senden.append("dateien", d, d.name);
    try {
      const antwort = await fetch("/api/dateien", { method: "POST", body: senden });
      const inhalt = await antwort.json().catch(() => ({}));
      ziel.searchParams.set("hinweis", antwort.ok ? inhalt.meldung : antwort.status === 401 ? "Bitte anmelden und die Dateien noch einmal teilen" : String(inhalt.detail));
    } catch {
      ziel.searchParams.set("hinweis", "Der Server ist nicht erreichbar, bitte noch einmal teilen");
    }
  }
  return Response.redirect(ziel, 303);
}

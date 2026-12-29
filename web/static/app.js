// Oberfläche der Web-App, ohne Bibliothek und ohne Bauschritt. Ansichten: Anmeldung, Liste (#/), Rezept (#/rezept/…), Einstellungen.

const inhalt = document.getElementById("inhalt");
const kopf = document.getElementById("kopf");
const KEIN_BUCH = "Kein Kochbuch";

// --- Hilfen ---

/** Baut ein Element. Texte landen immer als Text im Dokument, nie als HTML. */
function h(name, eigenschaften = {}, ...kinder) {
  const el = document.createElement(name);
  for (const [k, w] of Object.entries(eigenschaften)) {
    if (k.startsWith("on")) el.addEventListener(k.slice(2), w);
    else if (k in el && k !== "list") el[k] = w;
    else if (w !== false && w != null) el.setAttribute(k, w === true ? "" : w);
  }
  el.append(...kinder.flat().filter((k) => k != null && k !== false));
  return el;
}

class Fehler extends Error {}

async function api(pfad, methode = "GET", daten) {
  const formular = daten instanceof FormData;
  let antwort;
  try {
    antwort = await fetch("/api" + pfad, {
      method: methode,
      headers: daten && !formular ? { "Content-Type": "application/json" } : {},
      body: formular ? daten : daten && JSON.stringify(daten),
    });
  } catch {
    throw new Fehler("Der Server ist nicht erreichbar");
  }
  const ergebnis = await antwort.json().catch(() => ({}));
  if (antwort.ok) return ergebnis;
  if (antwort.status === 401) anmeldung();
  throw new Fehler(typeof ergebnis.detail === "string" ? ergebnis.detail : `Das hat nicht geklappt (${antwort.status})`);
}

let meldungsZeit;
function melden(text, fehler = false) {
  const feld = document.getElementById("meldung");
  feld.textContent = text;
  feld.className = fehler ? "sichtbar fehler" : "sichtbar";
  clearTimeout(meldungsZeit);
  meldungsZeit = setTimeout(() => (feld.className = ""), fehler ? 8000 : 4000);
}

/** Führt etwas aus und zeigt Fehler an. Der Knopf ist so lange gesperrt. */
async function tun(arbeit, knopf) {
  if (knopf) knopf.disabled = true;
  try {
    return await arbeit();
  } catch (e) {
    if (!(e instanceof Fehler)) console.error(e);
    melden(e instanceof Fehler ? e.message : "Unerwarteter Fehler in der App", true);
  } finally {
    if (knopf) knopf.disabled = false;
  }
}

function knopf(text, arbeit, klasse = "") {
  const el = h("button", { type: "button", className: klasse, onclick: () => tun(arbeit, el) }, text);
  return el;
}

function dateiwahl(text, accept, mehrere, gewaehlt, extra = {}) {
  const feld = h("input", { type: "file", accept, multiple: mehrere, className: "versteckt", ...extra, onchange: async () => {
    const dateien = [...feld.files];
    feld.value = "";
    if (dateien.length) await tun(() => gewaehlt(dateien));
  } });
  return h("label", { className: "knopf" }, text, feld);
}

function kopfzeile(titel, zurueck) {
  document.title = titel === "Rezepte" ? "Rezept2Tandoor" : `${titel} – Rezept2Tandoor`;
  kopf.hidden = false;
  kopf.replaceChildren(
    zurueck ? h("a", { href: "#/", className: "symbol", "aria-label": "Zurück zur Liste" }, "‹") : h("span", { className: "symbol" }),
    h("h1", {}, titel),
    zurueck ? h("span", { className: "symbol" }) : h("a", { href: "#/einstellungen", className: "symbol", "aria-label": "Einstellungen" }, "⚙"),
  );
}

function frage(titel, felder, ja) {
  return new Promise((fertig) => {
    const fenster = h("dialog", { onclose: () => { fertig(fenster.returnValue === "ja"); fenster.remove(); } },
      h("form", { method: "dialog" }, h("h2", {}, titel), felder,
        h("div", { className: "reihe rechts" }, h("button", { value: "nein" }, "Abbrechen"), h("button", { value: "ja", className: "haupt" }, ja))));
    document.body.append(fenster);
    fenster.showModal();
  });
}

// --- Anmeldung ---

function anmeldung() {
  clearTimeout(naechsterBlick);
  kopf.hidden = true;
  const feld = h("input", { type: "password", autocomplete: "current-password", required: true, id: "passwort" });
  inhalt.replaceChildren(h("form", { className: "karte anmeldung", onsubmit: (e) => {
    e.preventDefault();
    tun(async () => { await api("/anmelden", "POST", { passwort: feld.value }); await starten(); }, e.submitter);
  } }, h("img", { src: "/symbol.svg", alt: "", width: 72, height: 72 }), h("h1", {}, "Rezept2Tandoor"),
    h("label", { htmlFor: "passwort" }, "Passwort"), feld, h("button", { className: "haupt" }, "Anmelden")));
  feld.focus();
}

// --- Liste ---

let naechsterBlick, letzterStand;

function liste() {
  kopfzeile("Rezepte");
  letzterStand = null;
  const link = h("input", { type: "url", inputMode: "url", placeholder: "Link zu Reel, Short, TikTok oder Rezeptseite", "aria-label": "Link zum Rezept", autocomplete: "off" });
  const eintraege = h("div", { id: "eintraege" });
  const fuss = h("div", { id: "fuss" });
  inhalt.replaceChildren(
    h("section", { className: "karte" },
      h("form", { className: "reihe", noValidate: true, onsubmit: (e) => {
        e.preventDefault();
        tun(async () => { if (await linkSenden(link.value)) link.value = ""; }, e.submitter);
      } }, link, h("button", { className: "haupt" }, "Lesen")),
      h("div", { className: "reihe" },
        dateiwahl("Foto aufnehmen", "image/*", false, dateienSenden, { capture: "environment" }),
        dateiwahl("Fotos oder PDF", "image/*,.heic,.heif,application/pdf", true, dateienSenden))),
    installieren(), eintraege, fuss);
  return listeLaden();
}

async function linkSenden(text) {
  if (!text.trim()) return false;
  melden((await api("/links", "POST", { text })).meldung);
  await listeLaden();
  return true;
}

async function dateienSenden(dateien) {
  const istPdf = (d) => d.type === "application/pdf" || /\.pdf$/i.test(d.name);
  const fotos = dateien.filter((d) => !istPdf(d)).length, pdfs = dateien.length - fotos;
  const zusammen = h("input", { type: "checkbox", checked: true });
  const seiten = h("input", { placeholder: "alle", inputMode: "text" });
  if (fotos > 1 || pdfs) {
    const felder = [];
    if (fotos > 1) felder.push(h("label", { className: "schalter" }, zusammen, "Alle Fotos gehören zu einem Rezept"));
    if (pdfs) felder.push(h("label", {}, "Seiten der PDF, z. B. 1-3,7", seiten), h("p", { className: "leise" }, "Ein ganzes Kochbuch dauert Stunden."));
    if (!await frage(dateien.length === 1 ? dateien[0].name : `${dateien.length} Dateien`, felder, "Lesen")) return;
  }
  const daten = new FormData();
  for (const d of dateien) daten.append("dateien", d, d.name);
  daten.append("zusammen", zusammen.checked);
  daten.append("seiten", seiten.value);
  melden("Wird hochgeladen …");
  melden((await api("/dateien", "POST", daten)).meldung);
  await listeLaden();
}

async function listeLaden() {
  clearTimeout(naechsterBlick);
  const ziel = document.getElementById("eintraege");
  if (!ziel) return;
  let pause = 15000;
  try {
    const stand = await api("/auftraege");
    if (!ziel.isConnected) return;
    if (stand.auftraege.some((a) => a.stand === "laeuft" || a.stand === "wartet")) pause = 2500;
    const text = JSON.stringify(stand);
    if (text !== letzterStand) {        // nur neu zeichnen, wenn sich etwas geändert hat
      letzterStand = text;
      ziel.replaceChildren(...(stand.auftraege.length ? stand.auftraege.map(auftragsKarte) : [leer()]));
      document.getElementById("fuss").replaceChildren(...sendeLeiste(stand));
    }
  } catch (e) {
    if (!ziel.isConnected) return;
    melden(e.message, true);
  }
  naechsterBlick = setTimeout(listeLaden, pause);
}

const leer = () => h("p", { className: "leer" }, "Noch keine Rezepte. Füge oben einen Link ein, fotografiere eine Kochbuchseite oder teile ein Video oder eine Rezeptseite mit dieser App.");

function auftragsKarte(a) {
  if (a.stand === "fertig") return h("section", { className: "karte liste" }, a.rezepte.map((r) => rezeptZeile(a, r)));
  const fehler = a.stand === "fehler";
  return h("section", { className: "karte auftrag" + (fehler ? " gescheitert" : "") },
    h("div", { className: "reihe" }, a.stand === "laeuft" && h("span", { className: "kreisel", "aria-hidden": "true" }),
      h("div", { className: "breit" }, h("strong", {}, a.titel), h("p", { className: "leise" }, a.meldung || "Wartet"))),
    h("div", { className: "reihe rechts" },
      a.link && h("a", { href: a.link, target: "_blank", rel: "noreferrer", className: "knopf" }, "Ansehen"),
      fehler && knopf("Noch einmal", async () => { await api(`/auftraege/${a.id}/nochmal`, "POST"); await listeLaden(); }),
      knopf("Entfernen", async () => { await api(`/auftraege/${a.id}`, "DELETE"); await listeLaden(); })));
}

function rezeptZeile(a, r) {
  return h("a", { href: `#/rezept/${a.id}/${r.id}`, className: "zeile" },
    r.bild > 0 ? h("img", { src: `/api/rezepte/${a.id}/${r.id}/bild?v=${r.bild}`, alt: "", loading: "lazy" }) : h("span", { className: "ohnebild", "aria-hidden": "true" }, "🍽"),
    h("span", { className: "breit" }, h("strong", {}, r.name), h("small", {}, a.titel)),
    r.gesendet ? h("span", { className: "marke gut" }, "In Tandoor") : r.hinweise > 0 && h("span", { className: "marke achtung" }, `${r.hinweise} prüfen`));
}

function sendeLeiste(stand) {
  const offen = stand.auftraege.flatMap((a) => a.rezepte).filter((r) => !r.gesendet).length;
  if (!offen) return [];
  return [h("div", { className: "leiste" },
    stand.tandoor && knopf(offen === 1 ? "An Tandoor senden" : `Alle ${offen} an Tandoor senden`, async () => { await senden(null); await listeLaden(); }, "haupt"),
    h("a", { href: "/api/zip", download: "tandoor-import.zip", className: "knopf" }, "Als ZIP sichern"))];
}

async function senden(rezepte) {
  melden("Wird an Tandoor gesendet …");
  const e = await api("/senden", "POST", { rezepte });
  const saetze = [];
  if (e.neu) saetze.push(e.neu === 1 ? "1 Rezept ist in Tandoor" : `${e.neu} Rezepte sind in Tandoor`);
  if (e.vorhanden.length) saetze.push(`Gab es dort schon: ${e.vorhanden.join(", ")}`);
  melden([...saetze, ...e.fehler].join(". ") || "Tandoor hat nichts angenommen", e.fehler.length > 0 || !saetze.length);
}

// --- Rezept ---

let speichern = async () => {};     // sichert ausstehende Änderungen, bevor die Ansicht wechselt

async function rezeptAnsicht(auftrag, kennung) {
  const pfad = `/rezepte/${auftrag}/${kennung}`;
  const stand = await api(pfad);
  const r = stand.recipe;
  kopfzeile("Rezept", true);
  const anzeige = h("span", { className: "leise", role: "status" });
  let uhr, offen = false;

  speichern = async () => {
    clearTimeout(uhr);
    if (!offen) return;
    offen = false;
    try {
      const antwort = await api(pfad, "PUT", { recipe: r, kochbuch: stand.kochbuch });
      anzeige.textContent = antwort.gesendet ? "Gesichert, in Tandoor ändert sich nichts mehr" : "Gesichert";
    } catch (e) {
      offen = true;
      anzeige.textContent = "Nicht gesichert";
      throw e;
    }
  };
  const geaendert = () => {
    offen = true;
    anzeige.textContent = "Wird gesichert …";
    clearTimeout(uhr);
    uhr = setTimeout(() => tun(speichern), 700);
  };

  const textfeld = (objekt, feld, name, extra = {}) => h("input", { value: objekt[feld] ?? "", "aria-label": name, ...extra, oninput: (e) => { objekt[feld] = e.target.value; geaendert(); } });
  const zahlfeld = (feld, name, min) => h("label", {}, name, h("input", { type: "number", min, inputMode: "numeric", value: r[feld], oninput: (e) => {
    const zahl = Math.round(e.target.valueAsNumber);
    if (zahl >= min) { r[feld] = zahl; geaendert(); }
  } }));

  // Bild
  const bildfeld = h("div", { className: "bild" });
  const bildZeigen = () => bildfeld.replaceChildren(
    ...(stand.bild > 0 ? [h("img", { src: `/api${pfad}/bild?v=${stand.bild}`, alt: `Foto: ${r.name}` })] : []),
    ...(stand.bild > 0 && stand.nachweis ? [h("p", { className: "leise" }, stand.nachweis)] : []),
    h("div", { className: "reihe" },
      dateiwahl(stand.bild > 0 ? "Anderes Bild" : "Bild hinzufügen", "image/*,.heic,.heif", false, async ([datei]) => {
        const daten = new FormData();
        daten.append("datei", datei, datei.name);
        stand.bild = (await api(pfad + "/bild", "PUT", daten)).bild;
        stand.nachweis = "";
        bildZeigen();
      }),
      stand.bild > 0 && knopf("Bild entfernen", async () => { await api(pfad + "/bild", "DELETE"); stand.bild = 0; bildZeigen(); })));
  bildZeigen();

  // Schritte mit ihren Zutaten
  const schritte = h("div", {});
  const schrittName = (i) => `Schritt ${i + 1}${r.steps[i].name ? ": " + r.steps[i].name : ""}`;
  const neuZeichnen = () => { schritteZeigen(); geaendert(); };

  function zutatZeile(schritt, s, z, i) {
    const menue = h("select", { className: "menue", "aria-label": "Zutat verschieben oder entfernen", onchange: () => {
      const wahl = menue.value;
      if (wahl === "hoch" && i > 0) [schritt.ingredients[i - 1], schritt.ingredients[i]] = [z, schritt.ingredients[i - 1]];
      else if (wahl === "runter" && i < schritt.ingredients.length - 1) [schritt.ingredients[i + 1], schritt.ingredients[i]] = [z, schritt.ingredients[i + 1]];
      else if (wahl === "weg") schritt.ingredients.splice(i, 1);
      else if (wahl.startsWith("s")) { schritt.ingredients.splice(i, 1); r.steps[+wahl.slice(1)].ingredients.push(z); }
      neuZeichnen();
    } }, h("option", { value: "" }, "…"), i > 0 && h("option", { value: "hoch" }, "Nach oben"),
      i < schritt.ingredients.length - 1 && h("option", { value: "runter" }, "Nach unten"),
      r.steps.map((_, k) => k !== s && h("option", { value: "s" + k }, `In ${schrittName(k)}`)), h("option", { value: "weg" }, "Entfernen"));
    if (z.is_header) return h("div", { className: "zutat gruppe" }, textfeld(z, "note", "Zwischenüberschrift"), menue);
    const menge = h("input", { value: mengeText(z), "aria-label": "Menge", placeholder: "Menge", inputMode: "text", oninput: () => {
      const zahl = mengeLesen(menge.value);
      menge.classList.toggle("falsch", zahl === undefined);
      if (zahl === undefined) return;
      Object.assign(z, { amount: zahl ?? 0, no_amount: zahl === null });
      geaendert();
    } });
    return h("div", { className: "zutat" }, menge,
      h("input", { value: z.unit?.name ?? "", "aria-label": "Einheit", placeholder: "Einheit", oninput: (e) => { z.unit = e.target.value.trim() ? { name: e.target.value } : null; geaendert(); } }),
      h("input", { value: z.food?.name ?? "", "aria-label": "Zutat", placeholder: "Zutat", oninput: (e) => { z.food = { name: e.target.value }; geaendert(); } }),
      menue, textfeld(z, "note", "Notiz", { placeholder: "Notiz", className: "notiz" }));
  }

  function schritteZeigen() {
    schritte.replaceChildren(...r.steps.map((schritt, s) => {
      const text = h("textarea", { value: schritt.instruction, "aria-label": `Anleitung zu Schritt ${s + 1}`, oninput: () => { schritt.instruction = text.value; geaendert(); wachsen(text); } });
      return h("section", { className: "karte schritt" },
        h("div", { className: "reihe" }, h("h2", {}, `Schritt ${s + 1}`), h("input", { className: "breit", value: schritt.name, placeholder: "Überschrift", "aria-label": "Überschrift", oninput: (e) => {
          schritt.name = e.target.value;
          schritt.show_as_header = !!schritt.name.trim();
          geaendert();
        } }), r.steps.length > 1 && knopf("✕", () => { schrittEntfernen(s); neuZeichnen(); }, "still")),
        schritt.ingredients.map((z, i) => zutatZeile(schritt, s, z, i)),
        knopf("+ Zutat", () => {
          schritt.ingredients.push({ food: { name: "" }, unit: null, amount: 0, note: "", is_header: false, no_amount: true });
          neuZeichnen();
          schritte.children[s].querySelectorAll('[aria-label="Zutat"]').item(schritt.ingredients.filter((z) => !z.is_header).length - 1).focus();
        }, "still"),
        text);
    }), h("div", { className: "reihe" }, knopf("+ Schritt", () => {
      r.steps.push({ name: "", instruction: "", ingredients: [], show_as_header: false, show_ingredients_table: true });
      neuZeichnen();
    })));
    schritte.querySelectorAll("textarea").forEach(wachsen);
  }

  function schrittEntfernen(s) {      // die Zutaten bleiben und kommen in den Nachbarschritt
    const [weg] = r.steps.splice(s, 1);
    if (s > 0) r.steps[s - 1].ingredients.push(...weg.ingredients);
    else r.steps[0].ingredients.unshift(...weg.ingredients);
  }

  // Schlagwörter
  const tagfeld = h("div", { className: "tags" });
  const tagNeu = h("input", { list: "vokabular", placeholder: "Schlagwort hinzufügen", "aria-label": "Schlagwort hinzufügen", onchange: () => {
    const name = tagNeu.value.trim();
    if (name && !r.keywords.some((k) => k.name.toLowerCase() === name.toLowerCase())) { r.keywords.push({ name, description: "" }); geaendert(); }
    tagNeu.value = "";
    tagsZeigen();
  } });
  const tagsZeigen = () => tagfeld.replaceChildren(...r.keywords.map((k) => h("button", { type: "button", className: "tag", "aria-label": `${k.name} entfernen`, onclick: () => {
    r.keywords = r.keywords.filter((x) => x !== k);
    // Ohne den Tag ergibt auch der Schritt mit dem Vorschlag keinen Sinn
    if (k.name === "vegetarisch möglich") for (let s = r.steps.length - 1; s > 0; s--) if (r.steps[s].name.startsWith("Vorschlag: ")) schrittEntfernen(s);
    tagsZeigen();
    neuZeichnen();
  } }, k.name, " ✕")));
  tagsZeigen();

  const beschreibung = h("textarea", { value: r.description, oninput: () => { r.description = beschreibung.value; geaendert(); wachsen(beschreibung); } });
  inhalt.replaceChildren(
    stand.hints.length > 0 && h("details", { className: "karte hinweise", open: true }, h("summary", {}, stand.hints.length === 1 ? "1 Hinweis" : `${stand.hints.length} Hinweise`),
      h("ul", {}, stand.hints.map((t) => h("li", {}, t)))) || "",
    h("section", { className: "karte" }, bildfeld,
      h("label", {}, "Name", textfeld(r, "name", "Name", { className: "titel" })),
      h("label", {}, "Beschreibung", beschreibung),
      h("div", { className: "vier" }, zahlfeld("servings", "Portionen", 1), h("label", {}, "Einheit", textfeld(r, "servings_text", "Einheit der Portionen", { placeholder: "Portionen" })),
        zahlfeld("working_time", "Arbeit (min)", 0), zahlfeld("waiting_time", "Warten (min)", 0)),
      h("label", {}, "Kochbuch", h("input", { value: stand.kochbuch ?? "", placeholder: KEIN_BUCH, oninput: (e) => { stand.kochbuch = e.target.value.trim() || null; geaendert(); } })),
      stand.link && h("p", {}, h("a", { href: stand.link, target: "_blank", rel: "noreferrer" }, "Original ansehen"))),
    schritte,
    h("section", { className: "karte" }, h("h2", {}, "Schlagwörter"), tagfeld, tagNeu, h("datalist", { id: "vokabular" }, Object.values(stand.tags).flat().map((t) => h("option", { value: t }))),
      stand.tag_info && h("p", { className: "leise" }, stand.tag_info)),
    h("div", { className: "leiste" },
      stand.gesendet ? h("span", { className: "marke gut" }, "In Tandoor") : knopf("An Tandoor senden", async () => { await speichern(); await senden([kennung]); await rezeptAnsicht(auftrag, kennung); }, "haupt"),
      knopf("ZIP", async () => { await speichern(); location.href = `/api/zip?rezept=${kennung}`; }),
      knopf("Entfernen", async () => {
        if (!await frage("Eintrag entfernen?", [h("p", {}, "Alle Rezepte aus dieser Quelle verschwinden hier aus der Liste. In Tandoor bleibt alles, wie es ist.")], "Entfernen")) return;
        clearTimeout(uhr);
        offen = false;
        await api(`/auftraege/${auftrag}`, "DELETE");
        location.hash = "#/";
      }), anzeige));
  schritteZeigen();
  wachsen(beschreibung);
}

function wachsen(feld) {
  feld.style.height = "auto";
  feld.style.height = feld.scrollHeight + 2 + "px";
}

const mengeText = (z) => (z.no_amount ? "" : String(Math.round(z.amount * 10000) / 10000).replace(".", ","));

/** "1 1/2" → 1.5, "" → null (keine Menge), Unverständliches → undefined */
function mengeLesen(text) {
  text = text.trim().replace(",", ".").replace(/\s*[½¼¾]/, (z) => ({ "½": " 1/2", "¼": " 1/4", "¾": " 3/4" })[z.trim()]).trim();
  if (!text) return null;
  const m = text.match(/^(?:(\d+(?:\.\d+)?)|(?:(\d+)\s+)?(\d+)\s*\/\s*([1-9]\d*))$/);
  return m ? (m[1] ? +m[1] : +(m[2] ?? 0) + m[3] / m[4]) : undefined;
}

// --- Einstellungen ---

async function einstellungen() {
  kopfzeile("Einstellungen", true);
  inhalt.replaceChildren(h("p", { className: "leer" }, "Wird geladen …"));
  const e = await api("/einstellungen");
  const sichern = () => tun(async () => { await api("/einstellungen", "PUT", { modell: e.modell, bildersuche: e.bildersuche, kochbuch: e.kochbuch }); melden("Gesichert"); });
  const schluessel = h("span", {}, e.teilen_schluessel);
  const kopieren = (text) => async () => {
    try { await navigator.clipboard.writeText(text()); melden("Kopiert"); } catch { melden("Kopieren geht hier nicht, bitte von Hand markieren", true); }
  };
  const adresse = `${location.origin}/api/links`;
  const buch = h("input", { list: "buecher", value: e.kochbuch ?? "", placeholder: KEIN_BUCH, onchange: () => { e.kochbuch = buch.value.trim() || null; sichern(); } });

  inhalt.replaceChildren(
    h("section", { className: "karte" }, h("h2", {}, "Modell in LM Studio"),
      e.modellfehler ? h("p", { className: "fehlertext" }, e.modellfehler)
        : h("select", { "aria-label": "Modell", onchange: (x) => { e.modell = x.target.value || null; sichern(); } },
          h("option", { value: "" }, "Automatisch (das geladene)"),
          e.modelle.map((m) => h("option", { value: m.name, disabled: !m.geeignet, selected: m.name === e.modell },
            m.name + (!m.geeignet ? " (Kontextfenster zu klein)" : m.sieht ? "" : " (ohne Bildverständnis)") + (m.geladen ? " · geladen" : "")))),
      h("p", { className: "leise" }, "Mit Bildverständnis findet die App auch Fotos des Gerichts.")),
    h("section", { className: "karte" }, h("h2", {}, "Tandoor"),
      h("p", { className: e.tandoorfehler ? "fehlertext" : "" }, e.tandoorfehler || (e.tandoor ? `Verbunden mit ${e.tandoor}` : "Nicht eingerichtet. Dafür braucht der Server TANDOOR_URL und TANDOOR_TOKEN.")),
      h("label", {}, "Kochbuch für neue Rezepte", buch), h("datalist", { id: "buecher" }, e.kochbuecher.map((b) => h("option", { value: b })))),
    h("section", { className: "karte" }, h("h2", {}, "Bilder"),
      h("label", { className: "schalter" }, h("input", { type: "checkbox", checked: e.bildersuche, onchange: (x) => { e.bildersuche = x.target.checked; sichern(); } }), "Fehlende Bilder im Netz suchen"),
      h("p", { className: "leise" }, "Dafür geht der Name des Gerichts an Wikimedia Commons und Openverse, sonst nichts.")),
    h("section", { className: "karte" }, h("h2", {}, "Teilen vom Handy"),
      h("p", {}, h("strong", {}, "Android: "), "App installieren, dann steht sie beim Teilen in Instagram, YouTube und TikTok zur Wahl."),
      h("p", {}, h("strong", {}, "iPhone: "), "Apple lässt Web-Apps nicht ins Teilen-Menü. Ein Kurzbefehl übernimmt das, einmal anlegen genügt:"),
      h("ol", {},
        h("li", {}, "App „Kurzbefehle“ öffnen, „+“ tippen und den Kurzbefehl „Rezept lesen“ nennen."),
        h("li", {}, "In den Infos (ⓘ) „Im Share-Sheet anzeigen“ einschalten und als Eingabe nur „URLs“ und „Text“ lassen."),
        h("li", {}, "Aktion „Inhalte von URL abrufen“ hinzufügen und diese Adresse eintragen:", h("div", { className: "reihe" }, h("code", {}, adresse), knopf("Kopieren", kopieren(() => adresse)))),
        h("li", {}, "Dort Methode „POST“ wählen. Unter Header „Authorization“ anlegen mit diesem Wert:", h("div", { className: "reihe" }, h("code", {}, "Bearer ", schluessel), knopf("Kopieren", kopieren(() => "Bearer " + schluessel.textContent)))),
        h("li", {}, "Unter „Anfragetext“ JSON wählen, ein Textfeld „text“ anlegen und als Wert „Kurzbefehleingabe“ einsetzen."),
        h("li", {}, "Aktion „Mitteilung anzeigen“ mit „Inhalt der URL“ dahinter setzen. Fertig.")),
      h("p", { className: "leise" }, "Der Schlüssel erlaubt nur das Hinzufügen. Mit einem neuen gilt der alte nicht mehr."),
      knopf("Neuer Schlüssel", async () => { schluessel.textContent = (await api("/teilen-schluessel", "POST")).teilen_schluessel; melden("Neuer Schlüssel, bitte im Kurzbefehl ersetzen"); })),
    h("section", { className: "karte" }, h("h2", {}, "Cookies für Videos"),
      h("p", {}, "Instagram zeigt viele Videos nur nach Anmeldung. Dann hilft eine cookies.txt aus einem angemeldeten Browser."),
      h("p", { className: "leise" }, "Sie enthält deine Anmeldung und bleibt auf dem Server. Nimm am besten ein Zweitkonto, Plattformen können Konten für automatische Abrufe sperren."),
      h("div", { className: "reihe" }, dateiwahl(e.cookies ? "cookies.txt ersetzen" : "cookies.txt wählen", ".txt,text/plain", false, async ([datei]) => {
        const daten = new FormData();
        daten.append("datei", datei);
        await api("/cookies", "PUT", daten);
        melden("Cookies gespeichert");
        await einstellungen();
      }), e.cookies && knopf("Löschen", async () => { await api("/cookies", "DELETE"); await einstellungen(); }))),
    h("div", { className: "reihe" }, knopf("Abmelden", async () => { await api("/abmelden", "POST"); anmeldung(); })));
}

// --- Installieren ---

let angebot;
addEventListener("beforeinstallprompt", (e) => {
  e.preventDefault();
  angebot = e;
  document.getElementById("installieren")?.replaceWith(installieren());
});

function installieren() {
  const eingerichtet = matchMedia("(display-mode: standalone)").matches || navigator.standalone;
  const iphone = /iPhone|iPad/.test(navigator.userAgent) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
  const feld = h("section", { id: "installieren", className: "karte", hidden: eingerichtet || !(angebot || iphone) });
  if (angebot) feld.append(h("div", { className: "reihe" }, h("span", { className: "breit" }, "Als App auf dem Handy oder Computer nutzen"), knopf("Installieren", async () => { angebot.prompt(); await angebot.userChoice; angebot = null; feld.hidden = true; })));
  else if (iphone) feld.append("Als App nutzen: in Safari auf Teilen tippen, dann „Zum Home-Bildschirm“.");
  return feld;
}

// --- Start ---

async function zeigen() {
  clearTimeout(naechsterBlick);
  await tun(speichern);
  speichern = async () => {};
  scrollTo(0, 0);
  const [, ansicht, auftrag, rezept] = location.hash.split("/");
  await tun(() => (ansicht === "rezept" ? rezeptAnsicht(auftrag, rezept) : ansicht === "einstellungen" ? einstellungen() : liste()));
}

async function starten() {
  await zeigen();
  // Geteiltes erst nach der Anmeldung abarbeiten, dann aus der Adresse nehmen, damit es beim Neuladen nicht noch einmal kommt
  const suche = new URLSearchParams(location.search);
  if (!suche.size || kopf.hidden) return;
  history.replaceState(null, "", "/" + location.hash);
  if (suche.get("hinweis")) melden(suche.get("hinweis"));
  if (suche.has("geteilt")) await tun(() => linkSenden(suche.get("geteilt") || "nichts"));
}

addEventListener("hashchange", zeigen);
addEventListener("pagehide", () => speichern().catch(() => {}));
document.addEventListener("visibilitychange", () => {
  if (document.hidden) speichern().catch(() => {});
  else listeLaden();
});
addEventListener("dragover", (e) => e.preventDefault());
addEventListener("drop", (e) => {
  e.preventDefault();
  if (e.dataTransfer.files.length && document.getElementById("eintraege")) tun(() => dateienSenden([...e.dataTransfer.files]));
});
if ("serviceWorker" in navigator) navigator.serviceWorker.register("/sw.js").catch(() => {});
starten();

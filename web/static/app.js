// Oberfläche der Web-App, ohne Bibliothek und ohne Bauschritt. Ansichten: Anmeldung, Liste (#/), Rezept (#/rezept/…),
// Rezepte in Tandoor (#/tandoor, #/tandoor/…), Einstellungen.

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
  el.append(...kinder.flat(Infinity).filter((k) => k != null && k !== false));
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
    zurueck ? h("a", { href: zurueck === true ? "#/" : zurueck, className: "symbol", "aria-label": "Zurück zur Liste" }, "‹") : h("span", { className: "symbol" }),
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

const hinweisListe = (texte) => h("ul", {}, texte.map((t) => h("li", {}, t)));

/** Wartet auf eine Aufgabe, die auf dem Server im Hintergrund läuft, und zeigt so lange in feld, wie weit sie ist. */
async function abwarten({ aufgabe }, feld) {
  for (;;) {
    const stand = await api(`/tandoor/aufgaben/${aufgabe}`);
    if (stand.fehler) throw new Fehler(stand.fehler);
    if (stand.fertig) return stand.ergebnis;
    feld.replaceChildren(h("span", { className: "kreisel", "aria-hidden": "true" }), stand.meldung);
    await new Promise((weiter) => setTimeout(weiter, 1000));
    if (!feld.isConnected) throw new Fehler("Läuft im Hintergrund weiter");
  }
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
  const link = h("textarea", { rows: 1, placeholder: "Links zu Reels, Shorts, TikToks oder Rezeptseiten", "aria-label": "Links zu Rezepten, je Zeile einer", oninput: () => wachsen(link) });
  const eintraege = h("div", { id: "eintraege" });
  const fuss = h("div", { id: "fuss" });
  inhalt.replaceChildren(
    h("section", { className: "karte" },
      h("form", { className: "reihe", noValidate: true, onsubmit: (e) => {
        e.preventDefault();
        tun(async () => { if (await linkSenden(link.value, true)) link.value = ""; wachsen(link); }, e.submitter);
      } }, link, h("button", { className: "haupt" }, "Lesen")),
      h("div", { className: "reihe" },
        dateiwahl("Foto aufnehmen", "image/*", false, dateienSenden, { capture: "environment" }),
        dateiwahl("Fotos oder PDF", "image/*,.heic,.heif,application/pdf", true, dateienSenden))),
    installieren(), eintraege, fuss);
  return listeLaden();
}

async function linkSenden(text, liste = false) {
  if (!text.trim()) return false;
  melden((await api("/links", "POST", { text, liste })).meldung);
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
  if (a.stand === "fertig") return h("section", { className: "karte liste" }, a.rezepte.map((r) => rezeptZeile(a, r)), a.meldung && h("p", { className: "fehlertext" }, a.meldung));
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
    r.gesendet ? h("span", { className: "marke gut" }, "In Tandoor") : r.schon_da ? h("span", { className: "marke achtung" }, "Gibt es schon?") : r.hinweise > 0 && h("span", { className: "marke achtung" }, `${r.hinweise} prüfen`));
}

function sendeLeiste(stand) {
  const offen = stand.auftraege.flatMap((a) => a.rezepte).filter((r) => !r.gesendet);
  const doppelt = offen.filter((r) => r.schon_da);
  const alleSenden = async () => {
    if (doppelt.length && !await frage("Gibt es schon in Tandoor?", [h("p", {}, "Zu diesen Rezepten gibt es dort etwas mit gleichem oder ähnlichem Namen:"),
      h("ul", {}, doppelt.map((r) => h("li", {}, r.name))), h("p", { className: "leise" }, "Tippe ein Rezept in der Liste an, um das vorhandene zu sehen.")], "Trotzdem senden")) return;
    await senden(null);
    await listeLaden();
  };
  return [
    offen.length > 0 && h("div", { className: "leiste" },
      stand.tandoor && knopf(offen.length === 1 ? "An Tandoor senden" : `Alle ${offen.length} an Tandoor senden`, alleSenden, "haupt"),
      h("a", { href: "/api/zip", download: "tandoor-import.zip", className: "knopf" }, "Als ZIP sichern")),
    stand.tandoor && h("p", { className: "mitte" }, h("a", { href: "#/tandoor" }, "Rezepte in Tandoor prüfen")),
  ].filter(Boolean);
}

async function senden(rezepte) {
  melden("Wird an Tandoor gesendet …");
  const e = await api("/senden", "POST", { rezepte });
  const saetze = [];
  if (e.neu) saetze.push(e.neu === 1 ? "1 Rezept ist in Tandoor" : `${e.neu} Rezepte sind in Tandoor`);
  if (e.vorhanden.length) saetze.push(`Gab es dort schon: ${e.vorhanden.join(", ")}`);
  melden([...saetze, ...e.fehler].join(". ") || "Tandoor hat nichts angenommen", e.fehler.length > 0 || !saetze.length);
}

/** Zeigt ein Rezept aus Tandoor zum Vergleichen. */
function vorhandenesRezept(v) {
  return h("details", { className: "vorhanden" },
    h("summary", {}, v.bild ? h("img", { src: `/api/tandoor/rezepte/${v.id}/bild`, alt: "", loading: "lazy" }) : h("span", { className: "ohnebild", "aria-hidden": "true" }, "🍽"),
      h("span", { className: "breit" }, h("strong", {}, v.name), h("small", {}, `${v.zutaten.length} Zutaten, ${v.portionen} ${v.portionen === 1 ? "Portion" : "Portionen"}${v.minuten ? `, ${v.minuten} min` : ""}`))),
    h("ul", {}, v.zutaten.map((z) => h("li", {}, z))),
    h("ol", {}, v.schritte.map((s) => h("li", {}, s))),
    h("a", { href: v.adresse, target: "_blank", rel: "noreferrer", className: "knopf" }, "In Tandoor öffnen"));
}

// --- Rezept ---

let speichern = async () => {};     // sichert ausstehende Änderungen, bevor die Ansicht wechselt

async function rezeptAnsicht(auftrag, kennung) {
  const pfad = `/rezepte/${auftrag}/${kennung}`;
  const stand = await api(pfad);
  const r = stand.recipe;
  kopfzeile("Rezept", true);
  const anzeige = h("span", { className: "leise", role: "status" });
  const erledigt = [];
  let uhr, offen = false;

  speichern = async () => {
    clearTimeout(uhr);
    if (!offen) return;
    offen = false;
    try {
      const antwort = await api(pfad, "PUT", { recipe: r, kochbuch: stand.kochbuch, erledigt });
      if (r.name !== verglichen) vorhandeneZeigen();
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

  // Was es in Tandoor unter diesem Namen schon gibt
  const vorhandene = h("div", {});
  let verglichen;
  async function vorhandeneZeigen() {
    verglichen = r.name;
    const gefunden = await api(pfad + "/vorhandene").catch((e) => { melden(e.message, true); return []; });
    const gleich = gefunden.some((v) => v.gleich);
    vorhandene.replaceChildren(...(gefunden.length ? [h("section", { className: "karte hinweise" }, h("h2", {}, gleich ? "Gibt es schon in Tandoor" : "Ähnliches gibt es schon in Tandoor"),
      gefunden.map(vorhandenesRezept),
      gleich && h("p", { className: "leise" }, "Gleiche Namen überspringt Tandoor. Willst du beide behalten, ändere hier den Namen."))] : []));
  }

  async function neuLesen() {
    const modelle = (await api("/modelle")).filter((m) => m.geeignet && m.name !== stand.modell);
    if (!modelle.length) return melden("In LM Studio gibt es kein anderes passendes Modell", true);
    const wahl = h("select", { "aria-label": "Modell" }, modelle.map((m) => h("option", { value: m.name }, m.name + (m.sieht ? "" : " (ohne Bildverständnis)"))));
    if (!await frage("Mit anderem Modell lesen", [stand.modell && h("p", {}, `Bisher gelesen mit ${stand.modell}.`), wahl,
      h("p", { className: "leise" }, "Die bisherige Fassung bleibt, du kannst danach zwischen beiden wechseln.")].filter(Boolean), "Lesen")) return;
    await speichern();
    await api(`/auftraege/${auftrag}/neu-lesen`, "POST", { modell: wahl.value });
    location.hash = "#/";
  }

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

  // Hinweise, unsichere Zahlen mit dem Ausschnitt aus der Vorlage
  const hinweise = h("div", {});
  function hinweiseZeigen() {
    const stellen = stand.stellen ?? [], einfache = stand.hints.filter((t) => !stellen.some((s) => s.hinweis === t));
    const antworten = (stelle, zahl) => knopf(zahl, () => {
      if (zahl !== stelle.alt && !zahlErsetzen(r, stelle)) throw new Fehler(`Wo „${stelle.alt}“ hingehört, ist nicht eindeutig. Bitte ändere es unten von Hand.`);
      stellen.splice(stellen.indexOf(stelle), 1);
      if (!stellen.some((s) => s.hinweis === stelle.hinweis)) {
        stand.hints = stand.hints.filter((t) => t !== stelle.hinweis);
        erledigt.push(stelle.hinweis);
      }
      hinweiseZeigen();
      neuZeichnen();
    });
    hinweise.replaceChildren(...[
      stand.hints.length > 0 && h("details", { className: "karte hinweise", open: true }, h("summary", {}, stand.hints.length === 1 ? "1 Hinweis" : `${stand.hints.length} Hinweise`),
        einfache.length > 0 && hinweisListe(einfache),
        stellen.map((s) => h("div", { className: "stelle" }, h("p", {}, s.hinweis), s.bild && h("img", { src: `data:image/jpeg;base64,${s.bild}`, alt: `Ausschnitt der Vorlage: ${s.zeile}` }),
          h("div", { className: "reihe" }, h("span", {}, "Richtig ist"), antworten(s, s.alt), antworten(s, s.neu))))),
      stand.berichtigt?.length > 0 && h("details", { className: "karte" }, h("summary", {}, `Automatisch berichtigt (${stand.berichtigt.length})`), hinweisListe(stand.berichtigt))].filter(Boolean));
  }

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
    /** Zeigt je nach Menge Einzahl oder Mehrzahl. Erst wer den Text ändert, ändert den Namen, dann ist die Mehrzahl nicht mehr bekannt. */
    const namensfeld = (teil, name, leer) => {
      const bekannt = z[teil];
      const feld = h("input", { "aria-label": name, placeholder: name, oninput: () => {
        const text = feld.value.trim();
        z[teil] = bekannt && [bekannt.name, bekannt.plural_name].includes(text) ? bekannt : text || !leer ? { name: feld.value } : null;
        geaendert();
      } });
      const zeigen = () => (feld.value = nameText(z, teil));
      zeigen();
      return [feld, zeigen];
    };
    if (z.is_header) return h("div", { className: "zutat gruppe" }, textfeld(z, "note", "Zwischenüberschrift"), menue);
    const menge = h("input", { value: mengeText(z), "aria-label": "Menge", placeholder: "Menge", inputMode: "text", oninput: () => {
      const zahl = mengeLesen(menge.value);
      menge.classList.toggle("falsch", zahl === undefined);
      if (zahl === undefined) return;
      Object.assign(z, { amount: zahl ?? 0, no_amount: zahl === null });
      einheitZeigen();
      zutatZeigen();
      geaendert();
    } });
    const [einheit, einheitZeigen] = namensfeld("unit", "Einheit", true), [zutat, zutatZeigen] = namensfeld("food", "Zutat", false);
    return h("div", { className: "zutat" }, menge, einheit, zutat, menue, textfeld(z, "note", "Notiz", { placeholder: "Notiz", className: "notiz" }));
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
  hinweiseZeigen();
  inhalt.replaceChildren(vorhandene, hinweise,
    h("section", { className: "karte" }, bildfeld,
      h("label", {}, "Name", textfeld(r, "name", "Name", { className: "titel" })),
      h("label", {}, "Beschreibung", beschreibung),
      h("div", { className: "vier" }, zahlfeld("servings", "Portionen", 1), h("label", {}, "Einheit", textfeld(r, "servings_text", "Einheit der Portionen", { placeholder: "Portionen" })),
        zahlfeld("working_time", "Arbeit (min)", 0), zahlfeld("waiting_time", "Warten (min)", 0)),
      h("label", {}, "Kochbuch", h("input", { value: stand.kochbuch ?? "", placeholder: KEIN_BUCH, oninput: (e) => { stand.kochbuch = e.target.value.trim() || null; geaendert(); } })),
      stand.link && h("p", {}, h("a", { href: stand.link, target: "_blank", rel: "noreferrer" }, "Original ansehen")),
      h("div", { className: "reihe" }, knopf("Mit anderem Modell lesen", neuLesen), stand.andere_fassung && knopf(`Zur Fassung von ${stand.andere_fassung}`, async () => {
        await speichern();
        location.hash = `#/rezept/${auftrag}/${(await api(`/auftraege/${auftrag}/tauschen`, "POST")).rezept}`;
      })),
      stand.modell && h("p", { className: "leise" }, `Gelesen mit ${stand.modell}`)),
    schritte,
    h("section", { className: "karte" }, h("h2", {}, "Schlagwörter"), tagfeld, tagNeu, h("datalist", { id: "vokabular" }, Object.values(stand.tags).flat().map((t) => h("option", { value: t }))),
      stand.tag_info && h("p", { className: "leise" }, stand.tag_info)),
    h("div", { className: "leiste" },
      stand.gesendet ? (stand.versand?.id ? h("a", { href: `#/tandoor/${stand.versand.id}`, className: "marke gut" }, "In Tandoor, Nährwerte ansehen") : h("span", { className: "marke gut" }, "In Tandoor")) : knopf("An Tandoor senden", async () => { await speichern(); await senden([kennung]); await rezeptAnsicht(auftrag, kennung); }, "haupt"),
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
  if (!stand.gesendet) vorhandeneZeigen();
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

const nameText = (z, teil) => (!z.no_amount && z.amount !== 1 && z[teil]?.plural_name) || (z[teil]?.name ?? "");

/** Ersetzt eine unsichere Zahl dort, wo sie nach der Zeile der Vorlage hingehört: bei der Zutat oder in der Anleitung. Falsch, wenn das nicht eindeutig ist. */
function zahlErsetzen(r, { alt, neu, zeile }) {
  const frei = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const ganz = (text) => new RegExp(`(?<![\\p{L}\\d]|\\d[.,/])${frei(text)}(?![\\p{L}\\d]|[.,/]\\d)`, "giu");
  const vorher = mengeLesen(alt), nachher = mengeLesen(neu);
  const zutaten = r.steps.flatMap((s) => s.ingredients).filter((z) => !z.is_header && !z.no_amount && z.amount === vorher);
  const genannt = zutaten.filter((z) => [z.food?.name, z.food?.plural_name].some((name) => name?.trim() && ganz(name.trim()).test(zeile)));
  const schritte = r.steps.filter((s) => (s.instruction.match(ganz(alt)) ?? []).length === 1);
  const mitZeile = schritte.filter((s) => s.instruction.includes(zeile));
  if (genannt.length === 1 && nachher > 0) genannt[0].amount = nachher;
  else if (genannt.length) return false;
  else if (mitZeile.length === 1 || (schritte.length === 1 && !zutaten.length)) {
    const [schritt] = mitZeile.length ? mitZeile : schritte;
    schritt.instruction = schritt.instruction.replace(ganz(alt), () => neu);
  } else if (zutaten.length === 1 && !schritte.length && nachher > 0) zutaten[0].amount = nachher;
  else return false;
  return true;
}

// --- Rezepte in Tandoor ---

async function sammlung() {
  kopfzeile("Tandoor prüfen", true);
  const fortschritt = h("p", { className: "leise", role: "status" });
  const ergebnis = h("div", {});
  const starten = async () => {
    const stand = await abwarten(await api("/tandoor/pruefung", "POST"), fortschritt);
    zeigen(stand);
  };
  const zeigen = (stand) => {
    fortschritt.textContent = stand.zeit ? `${stand.anzahl} Rezepte geprüft am ${new Date(stand.zeit * 1000).toLocaleString("de-DE", { dateStyle: "medium", timeStyle: "short" })}` : "";
    if (!stand.zeit) return;
    const arten = new Map();
    for (const f of stand.rezepte.flatMap((r) => r.funde)) arten.set(f.art, (arten.get(f.art) ?? 0) + 1);
    const liste = h("section", { className: "karte liste" });
    const filtern = (art) => liste.replaceChildren(...stand.rezepte.filter((r) => !art || r.funde.some((f) => f.art === art)).map((r) =>
      h("a", { href: `#/tandoor/${r.id}`, className: "zeile" }, h("span", { className: "breit" }, h("strong", {}, r.name), h("small", {}, r.funde.filter((f) => !art || f.art === art).map((f) => f.text).join(" · "))))));
    filtern("");
    const gruppen = (titel, liste) => liste.length > 0 && h("details", { className: "karte" }, h("summary", {}, `${titel} (${liste.length})`), h("ul", {}, liste.map((g) => h("li", {}, g.join(" / ")))),
      h("p", { className: "leise" }, "Zusammenführen geht oben unter „Zutaten und Einheiten aufräumen“."));
    ergebnis.replaceChildren(...[
      stand.rezepte.length ? h("label", { className: "karte" }, "Zeige", h("select", { onchange: (e) => filtern(e.target.value) },
        h("option", { value: "" }, `Alles (${stand.rezepte.length} Rezepte)`), [...arten].map(([art, n]) => h("option", { value: art }, `${FUNDE[art] ?? art} (${n})`)))) : h("p", { className: "leer" }, "Alles ordentlich."),
      stand.rezepte.length > 0 && liste, gruppen("Zutaten mit mehreren Schreibweisen", stand.zutaten), gruppen("Einheiten mit mehreren Schreibweisen", stand.einheiten)].filter(Boolean));
  };
  inhalt.replaceChildren(h("section", { className: "karte" }, h("p", {}, "Geht alle Rezepte in deinem Tandoor durch und zeigt, wo etwas fehlt oder unordentlich ist. Dabei wird nichts geändert."),
    h("div", { className: "reihe" }, knopf("Jetzt prüfen", starten, "haupt")), fortschritt), namenKarte(), ergebnis);
  zeigen(await api("/tandoor/pruefung"));
}

/** Mehrzahlen nachtragen und doppelte Zutaten und Einheiten zusammenführen. */
function namenKarte() {
  const feld = h("div", { role: "status" });
  const ART = { zutat: "Zutat", einheit: "Einheit" };
  const suchen = async () => zeigen(await abwarten(await api("/tandoor/namen", "POST"), feld));
  function zeigen(e) {
    const mehrzahlen = e.mehrzahl.map((m) => {
      const eingabe = h("input", { value: m.plural, maxLength: 128, "aria-label": `Mehrzahl von ${m.name}` });
      const eintragen = async () => { await api("/tandoor/namen/mehrzahl", "POST", { ...m, plural: eingabe.value }); zeile.remove(); };
      const zeile = h("div", { className: "reihe" }, h("span", { className: "breit" }, m.name), eingabe, knopf("Eintragen", eintragen));
      return { zeile, eintragen };
    });
    const paare = h("div", {});
    const paareZeigen = () => paare.replaceChildren(...e.zusammen.map((p) => h("div", { className: "reihe" },
      h("span", { className: "breit" }, `„${p.weg.name}“ und „${p.ziel.name}“`, h("small", {}, ` ${ART[p.art]}`)), knopf("Zusammenführen", () => zusammen(p)))));
    async function zusammen(p) {
      if (!await frage(`„${p.weg.name}“ und „${p.ziel.name}“ zusammenführen?`, [
        h("p", {}, `Danach gibt es nur noch „${p.name}“${p.plural === p.name ? "" : `, Mehrzahl „${p.plural}“`}. Das gilt für alle Rezepte in deinem Tandoor.`),
        p.hinweis && h("p", {}, p.hinweis), h("p", {}, h("strong", {}, "Das lässt sich nicht rückgängig machen."))], "Zusammenführen")) return;
      const { name } = await api("/tandoor/namen/zusammen", "POST", { art: p.art, ziel: p.ziel.id, weg: p.weg.id, ziel_name: p.ziel.name, weg_name: p.weg.name, plural: p.plural });
      e.zusammen = e.zusammen.filter((x) => x !== p);
      for (const x of e.zusammen) if (x.art === p.art && x.ziel.id === p.ziel.id) x.ziel.name = x.name = name;
      paareZeigen();
    }
    paareZeigen();
    feld.replaceChildren(...[
      mehrzahlen.length > 0 && [h("h3", {}, "Mehrzahl fehlt"), h("p", { className: "leise" }, "Tandoor zeigt sie bei Mengen wie „2 Zwiebeln“ und erkennt beim Senden beide Formen."), mehrzahlen.map((m) => m.zeile),
        mehrzahlen.length > 1 && knopf("Alle eintragen", async () => { for (const m of mehrzahlen) if (m.zeile.isConnected) await m.eintragen(); }, "haupt")],
      e.zusammen.length > 0 && [h("h3", {}, "Doppelt angelegt"), paare],
      e.hinweise.length > 0 && hinweisListe(e.hinweise),
      !mehrzahlen.length && !e.zusammen.length && h("p", {}, "Nichts zu tun.")].flat(2).filter(Boolean));
  }
  return h("section", { className: "karte" }, h("h2", {}, "Zutaten und Einheiten aufräumen"),
    h("p", {}, "Sucht fehlende Mehrzahlen und Zutaten, die es doppelt gibt, etwa „Zwiebel“ und „Zwiebeln“. Geändert wird nur, was du bestätigst."), h("div", { className: "reihe" }, knopf("Namen prüfen", suchen)), feld);
}

const FUNDE = { doppelt: "Vielleicht doppelt", bild: "Kein Bild", tags: "Keine Schlagwörter", zeit: "Keine Zeitangabe", zutaten: "Zutaten fehlen", anleitung: "Keine Zubereitung",
  zuordnung: "Zutaten nicht auf Schritte verteilt", menge: "Mengen unklar", zeichen: "Kaputte Zeichen", naehrwerte: "Nährwerte unvollständig" };

async function sammlungsRezept(nummer) {
  kopfzeile("In Tandoor", "#/tandoor");
  const r = await api(`/tandoor/rezepte/${nummer}`);
  const bereich = h("div", {});
  const tabelle = (werte) => werte.length ? h("table", {}, werte.map((w) => h("tr", {}, h("th", { scope: "row" }, w.name), h("td", {}, `${w.vollstaendig ? "" : "mindestens "}${w.portion.toLocaleString("de-DE")} ${w.einheit}`))))
    : h("p", { className: "leise" }, "Noch keine eingetragen.");
  const werte = h("div", {}, tabelle(r.werte));

  const vorschlagen = async () => {
    const v = await abwarten(await api(`/tandoor/rezepte/${nummer}/naehrwerte/vorschlag`, "POST"), bereich);
    bereich.replaceChildren(vorschlagsFormular(v));
  };
  function vorschlagsFormular(v) {
    const zutaten = v.zutaten.map((z) => ({ food: z.food, feld: h("select", { "aria-label": `Eintrag für ${z.name}` }, h("option", { value: "" }, "Nicht eintragen"),
      z.auswahl.map((a) => h("option", { value: a.fdc_id, selected: a.fdc_id === z.fdc_id }, a.text))), name: z.name, auswahl: z.auswahl }));
    const gewichte = v.gewichte.map((g) => ({ ...g, feld: h("input", { value: g.gramm == null ? "" : String(g.gramm).replace(".", ","), inputMode: "decimal", placeholder: "?", "aria-label": `Gramm für 1 ${g.einheit ?? "Stück"} ${g.name}` }) }));
    const umrechnungen = v.umrechnungen.map(umrechnungsFeld);
    const grenze = v.grenze && h("p", { className: "fehlertext" }, v.grenze);
    if (!zutaten.length && !gewichte.length && !umrechnungen.length) return h("div", {}, grenze || h("p", {}, v.teilweise.length ? `Nur zum Teil eingetragen und deshalb unberührt: ${v.teilweise.join(", ")}.` : "Es fehlt nichts."));
    return h("div", {}, grenze,
      v.neue_arten.length > 0 && h("p", {}, `Legt in Tandoor diese Nährwertarten an oder verknüpft sie: ${v.neue_arten.join(", ")}.`),
      umrechnungen.length > 0 && [h("h3", {}, "Angaben auf 100 g umrechnen"),
        h("p", { className: "leise" }, "Nährwerte gibt es nur je 100 g, deshalb müssen auch diese Angaben dafür gelten. Ohne Häkchen bleibt die Zutat, wie sie ist, dann auch ohne neue Nährwerte."), umrechnungen.map((u) => u.feld)],
      zutaten.length > 0 && [h("h3", {}, "Eintrag in der US-Datenbank"), zutaten.map((z) => h("label", {}, z.name, z.auswahl.length ? z.feld : h("span", { className: "leise" }, "nichts gefunden")))],
      gewichte.length > 0 && [h("h3", {}, "Geschätzte Gewichte, bitte prüfen"), gewichte.map((g) => h("label", { className: "gewicht" }, h("span", { className: "breit" }, `1 ${g.einheit ?? "Stück"} ${g.name} in Gramm`), g.feld)),
        gewichte.some((g) => !g.einheit) && h("p", { className: "leise" }, "Wo keine Einheit steht, trägt die App „Stück“ ein, sonst kann Tandoor nicht rechnen.")],
      v.teilweise.length > 0 && h("p", { className: "leise" }, `Schon teilweise eingetragen und deshalb unberührt: ${v.teilweise.join(", ")}.`),
      h("p", { className: "leise" }, "Die Angaben gelten in Tandoor für alle Rezepte mit diesen Zutaten."),
      h("div", { className: "reihe" }, knopf("In Tandoor eintragen", async () => {
        const wahl = { zutaten: zutaten.filter((z) => z.feld.value).map((z) => ({ food: z.food, fdc_id: +z.feld.value })),
          gewichte: gewichte.map((g) => ({ food: g.food, zutaten: g.zutaten, gramm: mengeLesen(g.feld.value) })).filter((g) => g.gramm > 0),
          umrechnungen: umrechnungen.map((u) => u.wahl()).filter(Boolean) };
        const e = await abwarten(await api(`/tandoor/rezepte/${nummer}/naehrwerte`, "POST", wahl), bereich);
        werte.replaceChildren(tabelle(e.werte));
        bereich.replaceChildren(e.hinweise.length ? hinweisListe(e.hinweise) : h("p", {}, "Eingetragen."));
      }, "haupt")));
  }

  /** Eine Zutat mit Angaben je Stück oder Packung. Was je 100 g daraus wird, ändert sich mit dem Gewicht. */
  function umrechnungsFeld(u) {
    const zahl = (w) => w.toLocaleString("de-DE", { maximumFractionDigits: 3 });
    const gewicht = h("input", { value: u.gramm == null ? "" : String(u.gramm).replace(".", ","), inputMode: "decimal", placeholder: "?", readOnly: !u.geschaetzt, oninput: () => zeigen() });
    const haken = h("input", { type: "checkbox" });
    const nachher = u.werte.map(() => h("td", {}));
    const zeigen = () => {
      const gramm = mengeLesen(gewicht.value);
      haken.disabled = !(gramm > 0);
      if (haken.disabled) haken.checked = false;
      u.werte.forEach((w, i) => (nachher[i].textContent = gramm > 0 ? `${zahl(w.vorher * 100 / (u.menge * gramm))} ${w.einheit}` : "?"));
    };
    zeigen();
    return { wahl: () => haken.checked && { food: u.food, gramm: mengeLesen(gewicht.value), einheit: u.einheit },
      feld: h("div", { className: "umrechnung" }, h("strong", {}, u.name),
        h("label", { className: "gewicht" }, h("span", { className: "breit" }, `1 ${u.einheit} in Gramm${u.geschaetzt ? ", geschätzt" : ""}`), gewicht),
        h("table", {}, h("tr", {}, h("th", {}), h("td", {}, `bisher je ${zahl(u.menge)} ${u.einheit}`), h("td", {}, "neu je 100 g")),
          u.werte.map((w, i) => h("tr", {}, h("th", { scope: "row" }, w.name), h("td", {}, `${zahl(w.vorher)} ${w.einheit}`), nachher[i]))),
        h("label", { className: "schalter" }, haken, `${u.name} umrechnen`)) };
  }

  inhalt.replaceChildren(
    h("section", { className: "karte" }, h("h2", {}, r.name), r.bild && h("img", { className: "gross", src: `/api/tandoor/rezepte/${r.id}/bild`, alt: `Foto: ${r.name}` }),
      h("a", { href: r.adresse, target: "_blank", rel: "noreferrer", className: "knopf" }, "In Tandoor öffnen")),
    r.funde.length ? h("section", { className: "karte hinweise" }, h("h2", {}, "Das fällt auf"), h("ul", {}, r.funde.map((f) => h("li", {}, f.text)))) : h("section", { className: "karte" }, "Alles ordentlich."),
    h("section", { className: "karte" }, h("h2", {}, "Nährwerte je Portion"), werte, knopf("Fehlendes ergänzen", vorschlagen),
      h("p", { className: "leise" }, "Die Werte kommen aus der Datenbank des US-Landwirtschaftsministeriums. Dorthin gehen nur die Namen der Zutaten auf Englisch. Vorhandene Werte bleiben. Nur wenn sie nicht je 100 g gelten, rechnet die App sie um, und das erst nach deiner Bestätigung."), bereich));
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
    benachrichtigungen(),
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

/** An- und Abschalten gilt nur für das Gerät, auf dem man es tut. */
function benachrichtigungen() {
  const feld = h("div", {});
  const zeichnen = async () => {
    if (!("PushManager" in window) || !("serviceWorker" in navigator)) {
      return feld.replaceChildren(h("p", {}, isSecureContext ? "Auf dem iPhone geht das erst, wenn die App auf dem Home-Bildschirm liegt und von dort geöffnet ist." : "Dafür muss die App über https:// laufen."));
    }
    const { pushManager } = await navigator.serviceWorker.ready;
    const abo = await pushManager.getSubscription();
    feld.replaceChildren(h("div", { className: "reihe" }, abo
      ? [knopf("Ausschalten", async () => { await api("/push/abmelden", "POST", abo.toJSON()); await abo.unsubscribe(); await zeichnen(); }), knopf("Probe senden", () => api("/push/probe", "POST"))]
      : knopf("Einschalten", async () => {
        if (await Notification.requestPermission() !== "granted") throw new Fehler("Benachrichtigungen sind für diese App im Handy ausgeschaltet");
        const { schluessel } = await api("/push");
        const neu = await pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: schluessel }).catch(() => { throw new Fehler("Der Browser lässt Benachrichtigungen hier nicht zu"); });
        await api("/push", "PUT", neu.toJSON());
        await api("/push/probe", "POST");
        await zeichnen();
      })));
  };
  tun(zeichnen);
  return h("section", { className: "karte" }, h("h2", {}, "Benachrichtigungen"), h("p", {}, "Meldet sich auf diesem Gerät, wenn ein Rezept fertig ist oder nicht gelesen werden konnte."), feld,
    h("p", { className: "leise" }, "Zustellen tun das Google, Apple oder Mozilla, je nach Browser. Der Inhalt ist verschlüsselt."));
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
  await tun(() => (ansicht === "rezept" ? rezeptAnsicht(auftrag, rezept) : ansicht === "tandoor" ? (auftrag ? sammlungsRezept(auftrag) : sammlung()) : ansicht === "einstellungen" ? einstellungen() : liste()));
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
if ("serviceWorker" in navigator) {
  navigator.serviceWorker.register("/sw.js").catch(() => {});
  navigator.serviceWorker.addEventListener("message", (e) => { if (e.data.ziel) location.hash = new URL(e.data.ziel, location.origin).hash || "#/"; });
}
starten();

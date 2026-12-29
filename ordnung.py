"""Prüft Rezepte, die schon in Tandoor sind, auf Lücken und Unordnung. Liest nur und ändert nichts."""
import collections
import re

import naehrwerte
from tandoor import aehnlichkeit
from zutaten import AMOUNT, UNITS, normalize, stem

MENGE_IM_NAMEN = re.compile(rf"\s*(?:{AMOUNT}\s*\S|{UNITS}\s+\S)")
ZEICHENSALAT = re.compile(r"&(?:amp|nbsp|quot|lt|gt|#\d+);|</?(?:p|br|b|i|strong|em|div|span|ul|li)\b[^>]*>|Ã[¤¶¼Ÿ„–œ]|\ufffd")
FAST_GLEICH = 0.93          # strenger als beim Senden, sonst stünden zu viele Paare da


def pruefen(rezept, grundlage):
    """Gibt [{"art", "text"}] zurück, leer heißt: alles ordentlich."""
    funde = []
    zutaten = [z for s in rezept["steps"] for z in s["ingredients"] if not z["is_header"]]
    texte = [s["instruction"] for s in rezept["steps"]]

    def fund(art, text):
        funde.append({"art": art, "text": text})

    if not rezept["image"]:
        fund("bild", "Kein Bild")
    if not [k for k in rezept["keywords"] if not re.fullmatch(r"Import \d+", k["name"])]:
        fund("tags", "Keine Schlagwörter")
    if not (rezept["working_time"] or rezept["waiting_time"]):
        fund("zeit", "Keine Zeitangabe")
    if not zutaten:
        fund("zutaten", "Keine Zutaten")
    if not any(t.strip() for t in texte):
        fund("anleitung", "Keine Zubereitung")
    if len(zutaten) > 3 and sum(1 for t in texte if t.strip()) > 1 and len([s for s in rezept["steps"] if s["ingredients"]]) == 1:
        fund("zuordnung", "Alle Zutaten stehen in einem einzigen Schritt")
    namen = [z["food"]["name"] for z in zutaten if z["food"]]
    if schlecht := [n for n in namen if MENGE_IM_NAMEN.match(n)]:
        fund("menge", f"Menge steht im Namen der Zutat: {aufzaehlen(schlecht)}")
    if ohne := [z["food"]["name"] for z in zutaten if z["food"] and not z["amount"] and not z["no_amount"]]:
        fund("menge", f"Menge fehlt: {aufzaehlen(ohne)}")
    if len(namen) < len(zutaten):
        fund("zutaten", "Eine Zutat hat keinen Namen")
    if any(ZEICHENSALAT.search(t or "") for t in (rezept["name"], rezept["description"], *texte, *namen)):
        fund("zeichen", "Im Text stehen kaputte Zeichen oder HTML-Reste")
    alle = naehrwerte.lebensmittel(rezept)
    if fehlt := [e["food"]["name"] for e in alle if grundlage.stand(e["food"]) != "voll" or grundlage.ohne_gewicht(e)]:
        fund("naehrwerte", f"Nährwerte unvollständig bei {len(fehlt)} von {len(alle)} Zutaten")
    return funde


def alle_pruefen(tandoor, melden=lambda text: None):
    """Geht alle Rezepte durch. Rückgabe {"anzahl", "rezepte": [{"id", "name", "adresse", "funde"}], "zutaten": [[Namen]], "einheiten": [[Namen]]},
    rezepte nur mit Funden, zutaten und einheiten sind Gruppen, die dasselbe meinen."""
    grundlage = naehrwerte.Grundlage(tandoor)
    liste, rezepte = tandoor.lesen("api/recipe/flat/"), []
    for n, eintrag in enumerate(liste, 1):
        melden(f"Rezept {n} von {len(liste)}")
        rezepte.append(tandoor.rezept(eintrag["id"]))
    doppelt = doppelte(rezepte)
    ergebnis = []
    for rezept in rezepte:
        funde = pruefen(rezept, grundlage)
        if rezept["id"] in doppelt:
            funde.insert(0, {"art": "doppelt", "text": f"Vielleicht doppelt: {aufzaehlen(doppelt[rezept['id']])}"})
        if funde:
            ergebnis.append({"id": rezept["id"], "name": rezept["name"], "adresse": f"{tandoor.adresse}/recipe/{rezept['id']}", "funde": funde})
    zutaten = [z for r in rezepte for s in r["steps"] for z in s["ingredients"]]
    return {"anzahl": len(rezepte), "rezepte": sorted(ergebnis, key=lambda r: (-len(r["funde"]), r["name"].casefold())),
            "zutaten": gruppen({z["food"]["name"] for z in zutaten if z["food"]}), "einheiten": gruppen({z["unit"]["name"] for z in zutaten if z["unit"]}, einheit)}


def doppelte(rezepte):
    """{id: [Namen der anderen]} bei gleicher Quelle oder fast gleichem Namen."""
    paare = collections.defaultdict(list)
    for i, a in enumerate(rezepte):
        for b in rezepte[i + 1:]:
            gleiche_quelle = a.get("source_url") and a["source_url"] == b.get("source_url")
            if gleiche_quelle or aehnlichkeit(a["name"], b["name"]) >= FAST_GLEICH:
                paare[a["id"]].append(b["name"])
                paare[b["id"]].append(a["name"])
    return paare


def einheit(name):
    kurz = normalize(name).rstrip(".")
    return next((gruppe for gruppe, formen in EINHEITEN.items() if kurz in formen), kurz)


EINHEITEN = {"EL": {"el", "esslöffel", "essl", "eßl", "eßlöffel", "tbsp"}, "TL": {"tl", "teelöffel", "teel", "tsp"},
             "g": {"g", "gr", "gramm"}, "kg": {"kg", "kilo", "kilogramm"}, "ml": {"ml", "milliliter"}, "l": {"l", "liter"},
             "Stück": {"stück", "stücke", "stk", "stck", "st"}, "Päckchen": {"päckchen", "pck", "pkg", "packung", "pkt", "päck"},
             "Prise": {"prise", "prisen", "pr"}, "Bund": {"bund", "bunde", "bd"}, "Zehe": {"zehe", "zehen"}, "Dose": {"dose", "dosen"}}


def gruppen(namen, schluessel=lambda name: " ".join(stem(w) for w in name.split())):
    """Namen, die bis auf Schreibweise und Mehrzahl gleich sind, "Zwiebel" und "Zwiebeln"."""
    gefunden = collections.defaultdict(set)
    for name in namen:
        gefunden[schluessel(name)].add(name)
    return sorted((sorted(g) for g in gefunden.values() if len(g) > 1), key=lambda g: g[0].casefold())


def aufzaehlen(namen, hoechstens=3):
    namen = list(dict.fromkeys(namen))
    return ", ".join(f"„{n}“" for n in namen[:hoechstens]) + (f" und {len(namen) - hoechstens} mehr" if len(namen) > hoechstens else "")

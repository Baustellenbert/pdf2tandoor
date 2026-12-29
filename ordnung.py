"""Prüft Rezepte, die schon in Tandoor sind, auf Lücken und Unordnung. Liest nur und ändert nichts."""
import collections
import difflib
import re

import naehrwerte
from mehrzahl import einheit, zutat
from zutaten import AMOUNT, UNITS, normalize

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
    doppelt = doppelte(rezepte, melden)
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


def doppelte(rezepte, melden=lambda text: None):
    """{id: [Namen der anderen]} bei gleicher Quelle oder fast gleichem Namen."""
    namen, treffer = [normalize(r["name"]) for r in rezepte], []
    vergleich = difflib.SequenceMatcher(None, autojunk=False)
    for k, b in enumerate(rezepte):
        if k % 100 == 0:
            melden(f"Namen werden verglichen ({k} von {len(rezepte)})")
        vergleich.set_seq2(namen[k])        # der teure Teil, darum nur einmal je Name
        for i, a in enumerate(rezepte[:k]):
            if a.get("source_url") and a["source_url"] == b.get("source_url") or fast_gleich(vergleich, namen[i]):
                treffer.append((i, k))
    paare = collections.defaultdict(list)
    for i, k in sorted(treffer):
        paare[rezepte[i]["id"]].append(rezepte[k]["name"])
        paare[rezepte[k]["id"]].append(rezepte[i]["name"])
    return paare


def fast_gleich(vergleich, name):
    """Wie aehnlichkeit() in tandoor.py. Die beiden schnellen Schätzungen liegen nie zu niedrig, so bleibt der genaue Vergleich fast immer aus."""
    vergleich.set_seq1(name)
    return all(messen() >= FAST_GLEICH for messen in (vergleich.real_quick_ratio, vergleich.quick_ratio, vergleich.ratio))


def gruppen(namen, schluessel=zutat):
    """Namen, die bis auf Schreibweise und Mehrzahl gleich sind, "Zwiebel" und "Zwiebeln"."""
    gefunden = collections.defaultdict(set)
    for name in namen:
        gefunden[schluessel(name)].add(name)
    return sorted((sorted(g) for g in gefunden.values() if len(g) > 1), key=lambda g: g[0].casefold())


def aufzaehlen(namen, hoechstens=3):
    namen = list(dict.fromkeys(namen))
    return ", ".join(f"„{n}“" for n in namen[:hoechstens]) + (f" und {len(namen) - hoechstens} mehr" if len(namen) > hoechstens else "")

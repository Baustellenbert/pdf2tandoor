"""Ergänzt in Tandoor je Zutat fehlende Nährwerte. Rechnen tut Tandoor selbst: Es kennt Nährwerte je Lebensmittel, summiert sie
im Rezept und holt sie auf Wunsch aus der Datenbank des US-Landwirtschaftsministeriums (FoodData Central, FDC).

Von Hand bliebe zu jeder Zutat zweierlei zu tun: den passenden Eintrag der englischen Datenbank suchen und eintragen, wie viel ein
Stück oder ein Esslöffel wiegt. Das schlägt hier das Modell vor. Die Nährwerte selbst stammen immer aus der Datenbank.

vorschlagen() ändert nichts. setzen() schreibt nur, was der Nutzer bestätigt hat, und nie über einen vorhandenen Wert.
"""
import re
import urllib.parse

import auswertung
from pruefen import nach_nummer, nummerierte_liste
from tandoor import TandoorFehler

# Name, Einheit, Nummer in der FDC und Namen, unter denen es die Nährwertart in Tandoor schon geben kann
ARTEN = (("Kalorien", "kcal", 1008, {"kalorien", "calories", "energie", "energy", "brennwert"}),
         ("Fett", "g", 1004, {"fett", "fat", "fats"}),
         ("Kohlenhydrate", "g", 1005, {"kohlenhydrate", "carbohydrates", "carbs"}),
         ("Eiweiß", "g", 1003, {"eiweiß", "eiweiss", "protein", "proteins", "proteine"}))
GRAMM_JE = {"g": 1, "gramm": 1, "kg": 1000, "kilo": 1000, "kilogramm": 1000, "mg": 0.001, "pfund": 500}
TREFFER = 12                # so viele Einträge der Datenbank stehen je Zutat zur Wahl
SAMMLUNGEN = ("SR Legacy", "Foundation")       # Grundzutaten, keine Markenprodukte
GRENZE_ERREICHT = ("Die US-Datenbank nimmt gerade keine weiteren Anfragen an. Ohne eigenen Schlüssel sind es nur etwa 30 in der Stunde. Ein "
                   "kostenloser Schlüssel (https://fdc.nal.usda.gov/api-key-signup) gehört als FDC_API_KEY in die Umgebungsvariablen von Tandoor.")

SUCH_PROMPT = """Unten stehen Zutaten aus deutschen Rezepten. Nenne zu jeder Nummer unter suche ein bis drei englische Suchwörter, mit denen
man sie in der Lebensmitteldatenbank des US-Landwirtschaftsministeriums findet: das Lebensmittel zuerst, dann der Zustand, wie es in
den Topf kommt. Zum Beispiel "onions raw", "wheat flour white", "milk whole", "spices pepper black". Keine Marken.

{zeilen}"""

WAHL_PROMPT = """Unten stehen Zutaten aus deutschen Rezepten, dazu Einträge einer amerikanischen Lebensmitteldatenbank. Wähle zu jeder Zutat
unter wahl die Nummer des Eintrags, der dasselbe Lebensmittel im selben Zustand meint. Ohne nähere Angabe ist die übliche, rohe und
ungesüßte Form gemeint. Passt keiner wirklich, antworte 0. Ein falscher Eintrag ist schlimmer als keiner.

{zeilen}"""

GRAMM_PROMPT = """Schätze zu jeder Nummer unter gramm, wie viel Gramm die genannte Menge in der Küche üblicherweise wiegt, bei Obst und Gemüse mittlere
Größe und nur der essbare Teil. Zum Beispiel: 1 EL Olivenöl 10, 1 Stück Ei 55, 1 ml Milch 1.03.

{zeilen}"""


class Grundlage:
    """Was Tandoor an Nährwertarten und Einheiten schon kennt.

    arten: Nährwertarten, die sich aus der Datenbank füllen lassen. fehlend: was dafür noch anzulegen oder zu verknüpfen ist."""

    def __init__(self, tandoor):
        self.tandoor = tandoor
        vorhanden = tandoor.alle("api/property-type/")
        self.arten, self.fehlend = [a for a in vorhanden if a["fdc_id"]], []
        for name, einheit, nummer, namen in ARTEN:
            if any(a["fdc_id"] == nummer for a in self.arten):
                continue
            gleiche = next((a for a in vorhanden if a["name"].strip().lower() in namen and not a["fdc_id"]), None)
            if gleiche is None:
                self.fehlend.append({"name": name, "unit": einheit, "fdc_id": nummer})
            elif (gleiche["unit"] or einheit).strip().lower() == einheit:       # steht dort kJ, passen die Zahlen nicht
                self.arten.append(gleiche)
                self.fehlend.append({**gleiche, "unit": einheit, "fdc_id": nummer})
        self.einheiten = tandoor.alle("api/unit/")
        self.gramm = next((u["name"] for u in self.einheiten if ist_gramm(u)), "g")

    def einheit(self, name):
        gefunden = next((u for u in self.einheiten if u["name"].lower() == name.lower()), None)
        if gefunden is None:
            gefunden = self.tandoor.schreiben("POST", "api/unit/", {"name": name})
            self.einheiten.append(gefunden)
        return {"id": gefunden["id"], "name": gefunden["name"]}

    def stand(self, food):
        """"leer", "teilweise" oder "voll": wie weit die Nährwerte eines Lebensmittels eingetragen sind. Preise und Ähnliches zählen nicht."""
        arten = {a["id"] for a in self.arten}
        werte = {p["property_type"]["id"] for p in food["properties"] or [] if p["property_amount"] is not None} & arten
        return "leer" if not werte else "voll" if werte == arten else "teilweise"

    def ohne_gewicht(self, eintrag):
        """Zutaten, deren Menge Tandoor nicht in Gramm umrechnen kann, je Einheit eine Liste."""
        ziel = eintrag["food"]["properties_food_unit"] or {"name": self.gramm, "base_unit": "g"}
        offen = {}
        for zutat in eintrag["zutaten"] if ist_gramm(ziel) else ():
            if all(u["unit"] != ziel["name"] for u in zutat["conversions"]):
                offen.setdefault(zutat["unit"] and zutat["unit"]["id"], []).append(zutat)
        return list(offen.values())


def ist_gramm(einheit):
    return (einheit["base_unit"] or einheit["name"]).lower() in ("g", "gramm")


def lebensmittel(rezept):
    """Je Lebensmittel mit Menge: [{"food", "zutaten"}]. "Salz nach Belieben" rechnet Tandoor ohnehin nicht mit."""
    gefunden = {}
    for zutat in (z for s in rezept["steps"] for z in s["ingredients"]):
        if zutat["food"] and zutat["amount"] and not zutat["no_amount"] and not zutat["is_header"]:
            gefunden.setdefault(zutat["food"]["id"], {"food": zutat["food"], "zutaten": []})["zutaten"].append(zutat)
    return list(gefunden.values())


def vorschlagen(tandoor, nummer, args, melden=lambda text: None):
    """Was sich für ein Rezept ergänzen ließe. Fragt Tandoor, die Datenbank (über Tandoor) und das Modell, ändert aber nichts."""
    rezept = tandoor.rezept(nummer)
    grundlage, alle = Grundlage(tandoor), lebensmittel(rezept)
    leer = [e["food"] for e in alle if grundlage.stand(e["food"]) == "leer"]
    fragen = auswertung.asker(args)
    return {"rezept": {"id": rezept["id"], "name": rezept["name"]}, "neue_arten": [a["name"] for a in grundlage.fehlend],
            "zutaten": eintraege_suchen(tandoor, leer, fragen, melden) if leer else [],
            "gewichte": gewichte_schaetzen([(e["food"], z) for e in alle for z in grundlage.ohne_gewicht(e)], fragen, melden),
            "teilweise": [e["food"]["name"] for e in alle if grundlage.stand(e["food"]) == "teilweise"], "werte": werte(rezept)}


def eintraege_suchen(tandoor, foods, fragen, melden):
    melden("Zutaten werden übersetzt")
    zeilen = "\n".join(f"{n}. {f['name']}" for n, f in enumerate(foods, 1))
    suche = nach_nummer(fragen(SUCH_PROMPT.format(zeilen=zeilen), nummerierte_liste(len(foods), suche=auswertung.STR), ()), len(foods))
    listen = []
    for n, food in enumerate(foods, 1):
        melden(f"Nährwerte werden gesucht ({n} von {len(foods)})")
        listen.append(datenbank(tandoor, suche[n]["suche"]) if n in suche else [])
    zeilen = "\n\n".join(f"{n}. {food['name']}\n" + "\n".join(f"   {k}) {t['text']}" for k, t in enumerate(liste, 1))
                         for n, (food, liste) in enumerate(zip(foods, listen), 1) if liste)
    if not zeilen:
        wahl = {}
    else:
        melden("Passende Einträge werden ausgewählt")
        anzahl = sum(1 for liste in listen if liste)
        wahl = nach_nummer(fragen(WAHL_PROMPT.format(zeilen=zeilen), nummerierte_liste(anzahl, wahl=auswertung.INT), ()), len(foods))
    ergebnis = []
    for n, (food, liste) in enumerate(zip(foods, listen), 1):
        k = wahl.get(n, {}).get("wahl", 0)
        ergebnis.append({"food": food["id"], "name": food["name"], "fdc_id": liste[k - 1]["fdc_id"] if 1 <= k <= len(liste) else None, "auswahl": liste})
    return ergebnis


def datenbank(tandoor, suche):
    """Einträge der FDC zu einem englischen Suchwort, gesucht über Tandoor."""
    suche = " ".join(re.findall(r"[A-Za-z]+", suche))
    if not suche:
        return []
    angaben = urllib.parse.urlencode([("query", suche), *(("dataType", s) for s in SAMMLUNGEN)])
    antwort = tandoor.anfrage("GET", f"api/fdc-search/?{angaben}", erlaubt=(429,))
    if antwort.status_code == 429:
        raise TandoorFehler(GRENZE_ERREICHT)
    if antwort.status_code != 200 or "foods" not in antwort.json():
        raise TandoorFehler("Tandoor erreicht die US-Lebensmitteldatenbank gerade nicht. Versuch es später noch einmal.")
    return [{"fdc_id": f["fdcId"], "text": f["description"]} for f in antwort.json()["foods"][:TREFFER]]


def gewichte_schaetzen(offen, fragen, melden):
    ergebnis = [{"food": food["id"], "name": food["name"], "einheit": zutaten[0]["unit"] and zutaten[0]["unit"]["name"],
                 "zutaten": [z["id"] for z in zutaten], "gramm": GRAMM_JE.get(((zutaten[0]["unit"] or {}).get("name") or "").lower())}
                for food, zutaten in offen]
    unbekannt = [g for g in ergebnis if g["gramm"] is None]
    if unbekannt:
        melden("Gewichte werden geschätzt")
        zeilen = "\n".join(f"{n}. 1 {g['einheit'] or 'Stück'} {g['name']}" for n, g in enumerate(unbekannt, 1))
        antwort = nach_nummer(fragen(GRAMM_PROMPT.format(zeilen=zeilen), nummerierte_liste(len(unbekannt), gramm={"type": "number"}), ()), len(unbekannt))
        for n, gewicht in enumerate(unbekannt, 1):
            gramm = antwort.get(n, {}).get("gramm", 0)
            gewicht["gramm"] = round(gramm, 2) if 0 < gramm <= 5000 else None
    return ergebnis


def setzen(tandoor, nummer, zutaten, gewichte, melden=lambda text: None):
    """zutaten: [{"food", "fdc_id"}], gewichte: [{"food", "zutaten", "gramm"}] wie aus vorschlagen(). Gibt (neue Werte, Hinweise) zurück."""
    grundlage, hinweise = Grundlage(tandoor), []
    alle = {e["food"]["id"]: e for e in lebensmittel(tandoor.rezept(nummer))}
    for art in grundlage.fehlend:
        tandoor.schreiben("PATCH" if "id" in art else "POST", f"api/property-type/{art['id']}/" if "id" in art else "api/property-type/", art)
    # Der Stand von eben zählt, nicht der vom Vorschlag: Inzwischen kann jemand in Tandoor etwas eingetragen haben
    for n, wahl in enumerate(zutaten, 1):
        eintrag = alle.get(wahl["food"])
        if eintrag is None or grundlage.stand(eintrag["food"]) != "leer":
            hinweise.append(f"{eintrag['food']['name'] if eintrag else 'Eine Zutat'}: hat sich in Tandoor geändert und bleibt, wie es ist")
            continue
        melden(f"Nährwerte werden eingetragen ({n} von {len(zutaten)})")
        antwort = tandoor.anfrage("POST", f"api/food/{wahl['food']}/fdc/", erlaubt=(400, 403, 404, 429, 500), json={"fdc_id": wahl["fdc_id"]})
        if antwort.status_code == 429:
            hinweise.append(GRENZE_ERREICHT)
            break
        if antwort.status_code != 200:
            hinweise.append(f"{eintrag['food']['name']}: Die US-Datenbank hat keine Werte geliefert ({antwort.status_code})")
    gewichte_setzen(grundlage, alle, gewichte, melden)
    return werte(tandoor.rezept(nummer)), hinweise


def gewichte_setzen(grundlage, alle, gewichte, melden):
    for gewicht in gewichte:
        eintrag = alle.get(gewicht["food"])
        offen = [z for zutaten in grundlage.ohne_gewicht(eintrag) for z in zutaten if z["id"] in gewicht["zutaten"]] if eintrag else []
        if not offen:
            continue
        melden("Gewichte werden eingetragen")
        von = grundlage.einheit(offen[0]["unit"]["name"] if offen[0]["unit"] else "Stück")
        for zutat in (z for z in offen if not z["unit"]):       # ohne Einheit rechnet Tandoor nicht
            grundlage.tandoor.schreiben("PATCH", f"api/ingredient/{zutat['id']}/", {"unit": von})
        grundlage.tandoor.schreiben("POST", "api/unit-conversion/", {
            "base_amount": 1, "base_unit": von, "converted_amount": gewicht["gramm"], "converted_unit": grundlage.einheit(grundlage.gramm),
            "food": {"id": eintrag["food"]["id"], "name": eintrag["food"]["name"]}})


def werte(rezept):
    """Was Tandoor für das Rezept ausrechnet: [{"name", "einheit", "portion", "vollstaendig"}]."""
    portionen = max(1, rezept["servings"] or 1)
    # Eine Zutat ohne Einheit meldet Tandoor nicht als fehlend, obwohl sie nicht mitzählt
    return [{"name": art["name"], "einheit": art["unit"] or "", "portion": round(art["total_value"] / portionen, 1),
             "vollstaendig": not art["missing_value"] and not any(w.get("missing_unit") for w in art["food_values"].values())}
            for art in sorted((rezept["food_properties"] or {}).values(), key=lambda a: a["order"])]

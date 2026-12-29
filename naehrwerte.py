"""Ergänzt in Tandoor je Zutat fehlende Nährwerte. Rechnen tut Tandoor selbst: Es kennt Nährwerte je Lebensmittel, summiert sie
im Rezept und holt sie auf Wunsch aus der Datenbank des US-Landwirtschaftsministeriums (FoodData Central, FDC).

Von Hand bliebe zu jeder Zutat zweierlei zu tun: den passenden Eintrag der englischen Datenbank suchen und eintragen, wie viel ein
Stück oder ein Esslöffel wiegt. Das schlägt hier das Modell vor. Die Nährwerte selbst stammen immer aus der Datenbank.

vorschlagen() ändert nichts. setzen() schreibt nur, was der Nutzer bestätigt hat, und nie über einen vorhandenen Wert.

Tandoor führt je Lebensmittel nur eine Bezugsmenge für alle Angaben, und die Werte aus der Datenbank stellen sie immer auf 100 g. Ein Preis
je Stück würde so still zum Preis je 100 g. Angaben mit einer anderen Bezugsmenge werden deshalb vorher umgerechnet oder bleiben unberührt.
"""
import functools
import re
import urllib.parse

import auswertung
from pruefen import nach_nummer, nummerierte_liste
from tandoor import TandoorFehler, zahl_text

# Name, Einheit, Nummer in der FDC und Namen, unter denen es die Nährwertart in Tandoor schon geben kann
ARTEN = (("Kalorien", "kcal", 1008, {"kalorien", "calories", "energie", "energy", "brennwert"}),
         ("Fett", "g", 1004, {"fett", "fat", "fats"}),
         ("Kohlenhydrate", "g", 1005, {"kohlenhydrate", "carbohydrates", "carbs"}),
         ("Eiweiß", "g", 1003, {"eiweiß", "eiweiss", "protein", "proteins", "proteine"}))
VON_SELBST = {"g": 1, "kg": 1000, "ounce": 28.3495, "pound": 453.592}     # damit rechnet Tandoor ohne Zutun
GRAMM_JE = {**VON_SELBST, "gramm": 1, "kilo": 1000, "kilogramm": 1000, "mg": 0.001, "pfund": 500}
TREFFER = 12                # so viele Einträge der Datenbank stehen je Zutat zur Wahl
# Grundzutaten, keine Markenprodukte. In „Foundation“ stehen die Kalorien oft unter 2047 oder 2048, Tandoor sucht nur 1008 und trüge 0 ein.
SAMMLUNG = "SR Legacy"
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


class GrenzeErreicht(TandoorFehler):
    pass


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
        # Dieselbe Einheit, die Tandoor bei Werten aus der Datenbank nimmt
        self.gramm = next((u["name"] for u in sorted(self.einheiten, key=lambda u: (u["base_unit"] != "g", u["name"].lower() != "g")) if ist_gramm(u)), "g")

    @functools.cached_property
    def umrechnungen(self):
        return self.tandoor.alle("api/unit-conversion/")

    def einheit(self, name):
        gefunden = next((u for u in self.einheiten if u["name"].lower() == name.lower()), None)
        if gefunden is None:
            gefunden = self.tandoor.schreiben("POST", "api/unit/", {"name": name, "base_unit": "g" if name == "g" else None})
            self.einheiten.append(gefunden)
        return {"id": gefunden["id"], "name": gefunden["name"]}

    def stand(self, food):
        """"leer", "teilweise" oder "voll": wie weit die Nährwerte eines Lebensmittels eingetragen sind. Preise und Ähnliches zählen nicht."""
        arten = {a["id"] for a in self.arten}
        werte = {p["property_type"]["id"] for p in angaben(food)} & arten
        return "leer" if not werte else "voll" if werte == arten else "teilweise"

    def bezug(self, food):
        """Wofür die Angaben gelten: "100 g" (auch, wenn es noch keine gibt), "anders" oder "unklar", wenn in Tandoor die Bezugsmenge fehlt."""
        einheit, menge = food["properties_food_unit"], food["properties_food_amount"]
        if not angaben(food):
            return "100 g"
        if not einheit or not menge:
            return "unklar"
        return "100 g" if menge == 100 and ist_gramm(einheit) else "anders"

    def gewicht(self, food, einheit):
        """Wie viel Gramm eine Einheit des Lebensmittels in Tandoor schon wiegt, auch über Zwischenschritte wie Packung, Stück, g. Sonst None."""
        offen, gesehen = [(einheit, 1)], {einheit["id"]}
        for stelle, menge in offen:
            if stelle["name"] == self.gramm:
                return menge
            faktor = VON_SELBST.get((stelle["base_unit"] or stelle["name"]).lower())
            if faktor and any(u["base_unit"] == "g" for u in self.einheiten):
                return menge * faktor
            for u in self.umrechnungen:
                if u["food"] and u["food"]["id"] != food["id"] or not u["base_amount"] or not u["converted_amount"]:
                    continue
                for von, nach, je in ((u["base_unit"], u["converted_unit"], u["converted_amount"] / u["base_amount"]),
                                      (u["converted_unit"], u["base_unit"], u["base_amount"] / u["converted_amount"])):
                    if von["id"] == stelle["id"] and nach["id"] not in gesehen:
                        gesehen.add(nach["id"])
                        offen.append((nach, menge * je))
        return None

    def ohne_gewicht(self, eintrag):
        """Zutaten, deren Menge Tandoor nicht in Gramm umrechnen kann, je Einheit eine Liste. Gelten die Angaben noch je Stück,
        reicht es bis dorthin: Beim Umrechnen kommt das Gewicht eines Stücks dazu."""
        food, offen = eintrag["food"], {}
        bezug, einheit = self.bezug(food), food["properties_food_unit"]
        ziele = {einheit["name"] if einheit and ist_gramm(einheit) else self.gramm} | ({einheit["name"]} if bezug == "anders" else set())
        for zutat in eintrag["zutaten"] if bezug != "unklar" else ():
            if not ziele & {u["unit"] for u in zutat["conversions"]}:
                offen.setdefault(zutat["unit"] and zutat["unit"]["id"], []).append(zutat)
        return list(offen.values())


def angaben(food):
    return [p for p in food["properties"] or [] if p["property_amount"] is not None]


def bezugsmenge(food):
    return f"{zahl_text(food['properties_food_amount'])} {food['properties_food_unit']['name']}"


def ist_gramm(einheit):
    return (einheit["base_unit"] or einheit["name"]).lower() in ("g", "gramm")


def festes_gewicht(einheit):
    """Gramm je Einheit, wo es feststeht, bei Stück und Esslöffel None."""
    return GRAMM_JE.get((einheit["base_unit"] or einheit["name"]).lower()) if einheit else None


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
    foods = [e["food"] for e in alle]
    unklar = [f for f in foods if grundlage.bezug(f) == "unklar"]
    leer = [f for f in foods if f not in unklar and grundlage.stand(f) == "leer"]
    fragen = auswertung.asker(args)
    zutaten, grenze = eintraege_suchen(tandoor, leer, fragen, melden) if leer else ([], None)
    umrechnungen, gewichte = gewichte_suchen(grundlage, [f for f in foods if grundlage.bezug(f) == "anders"],
                                             [(e["food"], z) for e in alle for z in grundlage.ohne_gewicht(e)], fragen, melden)
    return {"rezept": {"id": rezept["id"], "name": rezept["name"]}, "neue_arten": [a["name"] for a in grundlage.fehlend],
            "zutaten": zutaten, "grenze": grenze, "umrechnungen": umrechnungen, "gewichte": gewichte,
            "teilweise": [f["name"] for f in foods if f in unklar or grundlage.stand(f) == "teilweise"], "werte": werte(rezept)}


def eintraege_suchen(tandoor, foods, fragen, melden):
    """Gibt (Vorschläge, Text zur Anfragegrenze oder None) zurück. Was vor der Grenze gefunden wurde, ist dabei."""
    melden("Zutaten werden übersetzt")
    zeilen = "\n".join(f"{n}. {f['name']}" for n, f in enumerate(foods, 1))
    suche = nach_nummer(fragen(SUCH_PROMPT.format(zeilen=zeilen), nummerierte_liste(len(foods), suche=auswertung.STR), ()), len(foods))
    listen, grenze = [], None
    for n in range(1, len(foods) + 1):
        melden(f"Nährwerte werden gesucht ({n} von {len(foods)})")
        try:
            listen.append(datenbank(tandoor, suche[n]["suche"]) if n in suche else [])
        except GrenzeErreicht as e:
            grenze = str(e)
            break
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
    return ergebnis, grenze


def datenbank(tandoor, suche):
    """Einträge der FDC zu einem englischen Suchwort, gesucht über Tandoor."""
    suche = " ".join(re.findall(r"[A-Za-z]+", suche))
    if not suche:
        return []
    angaben = urllib.parse.urlencode({"query": suche, "dataType": SAMMLUNG})
    antwort = tandoor.anfrage("GET", f"api/fdc-search/?{angaben}", erlaubt=(429,))
    if antwort.status_code == 429:
        raise GrenzeErreicht(GRENZE_ERREICHT)
    if antwort.status_code != 200 or "foods" not in antwort.json():
        raise TandoorFehler("Tandoor erreicht die US-Lebensmitteldatenbank gerade nicht. Versuch es später noch einmal.")
    return [{"fdc_id": f["fdcId"], "text": f["description"]} for f in antwort.json()["foods"][:TREFFER]]


def gewichte_suchen(grundlage, umzurechnen, offen, fragen, melden):
    """Wie viel eine Einheit wiegt, für die Bezugsmengen der Angaben und für die Mengen im Rezept. Was feststeht, wird nicht geschätzt."""
    umrechnungen, gewichte = [], []
    for food in umzurechnen:
        einheit = food["properties_food_unit"]
        gramm = grundlage.gewicht(food, einheit) or festes_gewicht(einheit)
        umrechnungen.append({"food": food["id"], "name": food["name"], "menge": food["properties_food_amount"], "einheit": einheit["name"],
                             "gramm": gramm and round(gramm, 2), "geschaetzt": gramm is None, "werte": [
                                 {"name": p["property_type"]["name"], "einheit": p["property_type"]["unit"] or "", "vorher": p["property_amount"]} for p in angaben(food)]})
    for food, zutaten in offen:
        einheit = zutaten[0]["unit"]
        gewichte.append({"food": food["id"], "name": food["name"], "einheit": einheit and einheit["name"], "zutaten": [z["id"] for z in zutaten], "gramm": festes_gewicht(einheit)})
    unbekannt = [g for g in umrechnungen + gewichte if g["gramm"] is None]
    if unbekannt:
        melden("Gewichte werden geschätzt")
        texte = [f"1 {g['einheit'] or 'Stück'} {g['name']}" for g in unbekannt]
        fragliche = list(dict.fromkeys(texte))
        zeilen = "\n".join(f"{n}. {text}" for n, text in enumerate(fragliche, 1))
        antwort = nach_nummer(fragen(GRAMM_PROMPT.format(zeilen=zeilen), nummerierte_liste(len(fragliche), gramm={"type": "number"}), ()), len(fragliche))
        for text, gewicht in zip(texte, unbekannt):
            gramm = antwort.get(fragliche.index(text) + 1, {}).get("gramm", 0)
            gewicht["gramm"] = round(gramm, 2) if 0 < gramm <= 5000 else None
    return umrechnungen, gewichte


def setzen(tandoor, nummer, zutaten, gewichte, umrechnungen=(), melden=lambda text: None):
    """zutaten: [{"food", "fdc_id"}], gewichte: [{"food", "zutaten", "gramm"}], umrechnungen: [{"food", "gramm"}] wie aus vorschlagen().
    Gibt (neue Werte, Hinweise) zurück."""
    grundlage, hinweise = Grundlage(tandoor), []
    alle = {e["food"]["id"]: e for e in lebensmittel(tandoor.rezept(nummer))}
    for art in grundlage.fehlend:
        tandoor.schreiben("PATCH" if "id" in art else "POST", f"api/property-type/{art['id']}/" if "id" in art else "api/property-type/", art)
    unberuehrt = umrechnen(grundlage, alle, {u["food"]: u for u in umrechnungen}, hinweise, melden)
    for n, wahl in enumerate(zutaten, 1):
        eintrag = alle.get(wahl["food"])
        if wahl["food"] in unberuehrt:
            continue
        # Der Stand von eben zählt, nicht der vom Vorschlag: Inzwischen kann jemand in Tandoor etwas eingetragen haben
        food = eintrag and tandoor.lesen(f"api/food/{wahl['food']}/")
        if food is None or grundlage.stand(food) != "leer" or grundlage.bezug(food) != "100 g":
            hinweise.append(f"{food['name'] if food else 'Eine Zutat'}: hat sich in Tandoor geändert und bleibt, wie es ist")
            continue
        melden(f"Nährwerte werden eingetragen ({n} von {len(zutaten)})")
        antwort = tandoor.anfrage("POST", f"api/food/{wahl['food']}/fdc/", erlaubt=(400, 403, 404, 429, 500), json={"fdc_id": wahl["fdc_id"]})
        if antwort.status_code == 429:
            hinweise.append(GRENZE_ERREICHT)
            break
        if antwort.status_code != 200:
            hinweise.append(f"{food['name']}: Die US-Datenbank hat keine Werte geliefert ({antwort.status_code})")
    alle = {e["food"]["id"]: e for e in lebensmittel(tandoor.rezept(nummer)) if e["food"]["id"] not in unberuehrt}
    gewichte_setzen(grundlage, alle, gewichte, melden)
    return werte(tandoor.rezept(nummer)), hinweise


def umrechnen(grundlage, alle, bestaetigt, hinweise, melden):
    """Rechnet Angaben, die nicht je 100 g gelten, mit dem bestätigten Gewicht um. Gibt die Lebensmittel zurück, die unberührt bleiben."""
    unberuehrt = set()
    for nummer in [n for n, e in alle.items() if grundlage.bezug(e["food"]) != "100 g"]:
        food = grundlage.tandoor.lesen(f"api/food/{nummer}/")
        if (bezug := grundlage.bezug(food)) == "100 g":
            continue
        unberuehrt.add(nummer)
        if bezug == "unklar":
            hinweise.append(f"{food['name']}: In Tandoor fehlt, für welche Menge die Angaben gelten. Alles bleibt, wie es ist.")
        elif nummer not in bestaetigt:
            hinweise.append(f"{food['name']}: Die Angaben gelten je {bezugsmenge(food)}. Ohne bestätigtes Gewicht bleibt alles, wie es ist.")
        elif bestaetigt[nummer].get("einheit") not in (None, food["properties_food_unit"]["name"]):
            hinweise.append(f"{food['name']}: hat sich in Tandoor geändert und bleibt, wie es ist")
        elif hinweis := auf_100_gramm(grundlage, food, bestaetigt[nummer]["gramm"], melden):
            hinweise.append(hinweis)
        else:
            unberuehrt.remove(nummer)
    return unberuehrt


def auf_100_gramm(grundlage, food, gramm, melden):
    """Gibt einen Hinweis zurück, wenn das Gewicht nicht zu dem passt, womit Tandoor schon rechnet. Sonst bliebe ein Rezept nicht gleich teuer."""
    einheit, bekannt = food["properties_food_unit"], grundlage.gewicht(food, food["properties_food_unit"])
    if bekannt and abs(bekannt - gramm) > 0.01 * bekannt:
        return f"{food['name']}: 1 {einheit['name']} wiegt in Tandoor schon {zahl_text(bekannt)} g. Ändere das zuerst dort. Alles bleibt, wie es ist."
    melden("Angaben werden umgerechnet")
    ziel = grundlage.einheit(grundlage.gramm)
    if not bekannt:         # zuerst, denn ohne sie könnte Tandoor nach dem Umrechnen mit „1 Stück“ nichts mehr anfangen
        umrechnung_anlegen(grundlage, food, {"id": einheit["id"], "name": einheit["name"]}, gramm)
    faktor = 100 / (food["properties_food_amount"] * (bekannt or gramm))
    # Werte und Bezugsmenge in einer Anfrage, sonst stünde dazwischen Falsches in Tandoor
    grundlage.tandoor.schreiben("PATCH", f"api/food/{food['id']}/", {"properties_food_amount": 100, "properties_food_unit": ziel, "properties": [
        {"id": p["id"], "property_amount": None if p["property_amount"] is None else round(p["property_amount"] * faktor, 4),
         "property_type": {"id": p["property_type"]["id"], "name": p["property_type"]["name"]}} for p in food["properties"]]})
    return None


def umrechnung_anlegen(grundlage, food, von, gramm):
    grundlage.tandoor.schreiben("POST", "api/unit-conversion/", {
        "base_amount": 1, "base_unit": von, "converted_amount": gramm, "converted_unit": grundlage.einheit(grundlage.gramm),
        "food": {"id": food["id"], "name": food["name"]}})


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
        umrechnung_anlegen(grundlage, eintrag["food"], von, gewicht["gramm"])


def werte(rezept):
    """Was Tandoor für das Rezept ausrechnet: [{"name", "einheit", "portion", "vollstaendig"}]."""
    portionen = max(1, rezept["servings"] or 1)
    # Eine Zutat ohne Einheit meldet Tandoor nicht als fehlend, obwohl sie nicht mitzählt
    return [{"name": art["name"], "einheit": art["unit"] or "", "portion": round(art["total_value"] / portionen, 1),
             "vollstaendig": not art["missing_value"] and not any(w.get("missing_unit") for w in art["food_values"].values())}
            for art in sorted((rezept["food_properties"] or {}).values(), key=lambda a: a["order"])]

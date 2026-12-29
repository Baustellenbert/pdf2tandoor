"""Einzahl und Mehrzahl von Zutaten und Einheiten. Tandoor führt zu jedem Namen eine Mehrzahl und zeigt sie bei Mengen ungleich 1.

Beim Import sucht Tandoor den mitgeschickten Namen unter seinen Namen und Mehrzahlen, die mitgeschickte Mehrzahl aber nicht. Steht dort nur
„Zwiebeln“, legt es zu „Zwiebel“ deshalb eine zweite Zutat an. Das verhindert angleichen(), und namen() findet, was schon doppelt ist.
"""
import collections
import os.path
import unicodedata

from modell import RezeptFehler
from pruefen import nach_nummer, nummerierte_liste
from tandoor import TandoorFehler
from zutaten import IRREGULAR, normalize

LAENGE = 128            # mehr nimmt Tandoor nicht an
BLOCK = 40              # so viele Namen bekommt das Modell auf einmal
ARTEN = {"zutat": "food", "einheit": "unit"}

PROMPT = """Unten stehen Zutaten und Einheiten aus deutschen Rezepten. Nenne zu jeder Nummer die Einzahl und die Mehrzahl.

- Zusätze bleiben stehen: "rote Zwiebeln" hat einzahl "rote Zwiebel" und mehrzahl "rote Zwiebeln", "Ei" hat "Ei" und "Eier", "Dosen" hat "Dose" und "Dosen".
- Es bleibt dasselbe Wort in derselben Schreibweise. Nimm kein anderes Lebensmittel und kürze nichts weg.
- Was man in der Küche nicht einzeln zählt, hat die mehrzahl "": zum Beispiel Mehl, Salz, Butter, Milch, Öl, Reis, Petersilie, Hackfleisch, EL, g.

{zeilen}"""

EINHEITEN = {"EL": {"el", "esslöffel", "essl", "eßl", "eßlöffel", "tbsp"}, "TL": {"tl", "teelöffel", "teel", "tsp"},
             "g": {"g", "gr", "gramm"}, "kg": {"kg", "kilo", "kilogramm"}, "ml": {"ml", "milliliter"}, "l": {"l", "liter"},
             "Stück": {"stück", "stücke", "stk", "stck", "st"}, "Päckchen": {"päckchen", "pck", "pkg", "packung", "pkt", "päck"},
             "Prise": {"prise", "prisen", "pr"}, "Bund": {"bund", "bunde", "bd"}, "Zehe": {"zehe", "zehen"}, "Dose": {"dose", "dosen"}}


# --- Wortformen

def _glatt(wort):
    """Klein und ohne Umlaute, „Äpfel“ wird zu „apfel“."""
    return "".join(c for c in unicodedata.normalize("NFKD", wort.lower().replace("ß", "ss")) if not unicodedata.combining(c))


def _grundform(wort):
    wort = _glatt(wort)
    kurz = next((wort.removesuffix(e) for e in ("ern", "en", "er", "es", "n", "e", "s") if wort.endswith(e) and len(wort) - len(e) >= 3), wort)
    return IRREGULAR.get(wort, wort if wort.endswith("ss") else kurz)       # "Nuss" und "Nüsse"


def einheit(name):
    kurz = normalize(name).rstrip(".")
    return next((gruppe for gruppe, formen in EINHEITEN.items() if kurz in formen), _grundform(kurz))


def zutat(name):
    """Bei Zutaten, die sich nur in Mehrzahl und Schreibweise unterscheiden, gleich. „Zitronensaft“ und „Zitrone“ sind verschieden."""
    return " ".join(_grundform(w) for w in name.split())


def gehoeren_zusammen(einzahl, mehrzahl):
    """Ist das Wort für Wort dieselbe Zutat, nur gebeugt? „Zwiebel“ und „rote Zwiebeln“ sind es nicht, „Brötchen“ hat keine eigene Mehrzahl."""
    paare = [(_glatt(a), _glatt(b)) for a, b in zip(einzahl.split(), mehrzahl.split())]
    if not paare or len(einzahl.split()) != len(mehrzahl.split()) or einzahl.casefold() == mehrzahl.casefold() or len(paare[-1][0]) > len(paare[-1][1]):
        return False
    # Der Wortanfang muss stimmen, bei längeren Wörtern bis auf den letzten Buchstaben: „Zucchino“ und „Zucchini“
    return all(abs(len(a) - len(b)) <= 3 and len(os.path.commonprefix([a, b])) >= (kurz := min(len(a), len(b))) - (kurz >= 5) for a, b in paare)


def bestimmen(namen, fragen):
    """{Name: (Einzahl, Mehrzahl)} laut Modell, nur für Namen, die eine der beiden Formen sind."""
    if not namen:
        return {}
    text = {"type": "string"}
    zeilen = "\n".join(f"{n}. {name}" for n, name in enumerate(namen, 1))
    antwort = nach_nummer(fragen(PROMPT.format(zeilen=zeilen), nummerierte_liste(len(namen), einzahl=text, mehrzahl=text), ()), len(namen))
    ergebnis = {}
    for n, name in enumerate(namen, 1):
        formen = [" ".join(antwort.get(n, {}).get(k, "").split()) for k in ("einzahl", "mehrzahl")]
        if name.casefold() in [f.casefold() for f in formen] and gehoeren_zusammen(*formen) and max(map(len, formen)) <= LAENGE:
            ergebnis[name] = tuple(name if f.casefold() == name.casefold() else f for f in formen)
    return ergebnis


def _zaehlbar(art, name):
    """Abkürzungen wie EL, g oder Pck. haben keine Mehrzahl."""
    return art == "zutat" or len(name) > 3 and not name.endswith(".")


# --- Neue Rezepte

def eintragen(rezept, fragen):
    """Setzt in einem gelesenen Rezept die Namen in die Einzahl und trägt die Mehrzahl ein. Hilft das Modell nicht, bleibt alles, wie es ist."""
    stellen = [z[teil] for s in rezept["steps"] for z in s["ingredients"] for art, teil in ARTEN.items() if z[teil] and _zaehlbar(art, z[teil]["name"])]
    try:
        formen = bestimmen(list(dict.fromkeys(e["name"] for e in stellen)), fragen)
    except RezeptFehler:
        return
    for eintrag in stellen:
        if eintrag["name"] in formen:
            eintrag["name"], eintrag["plural_name"] = formen[eintrag["name"]]


def vorhandene(tandoor):
    """Alle Namen und Mehrzahlen in Tandoor, für angleichen()."""
    return {teil: {n.casefold() for e in tandoor.alle(f"api/{teil}/") for n in (e["name"], e["plural_name"]) if n} for teil in ARTEN.values()}


def angleichen(rezept, bekannt):
    """Kennt Tandoor nur die Mehrzahl als Namen, geht sie so hinaus. Sonst entstünde neben „Zwiebeln“ eine neue Zutat „Zwiebel“."""
    for eintrag, namen in ((z[teil], bekannt[teil]) for s in rezept["steps"] for z in s["ingredients"] for teil in ARTEN.values() if z[teil]):
        mehrzahl = eintrag.get("plural_name")
        if mehrzahl and eintrag["name"].casefold() not in namen and mehrzahl.casefold() in namen:
            eintrag.update(name=mehrzahl, plural_name=None)


# --- Was schon in Tandoor ist

def _eigene_mehrzahl(eintrag):
    """Bei neuen Einheiten trägt Tandoor den Namen auch als Mehrzahl ein, das zählt nicht."""
    mehrzahl = eintrag["plural_name"]
    return mehrzahl if mehrzahl and mehrzahl.casefold() != eintrag["name"].casefold() else None


def _angaben(eintrag):
    """Was beim Zusammenführen verloren geht: Tandoor löscht die Eigenschaften der Zutat, die wegfällt."""
    return {p["property_type"]["name"] for p in eintrag.get("properties") or [] if p["property_amount"] is not None} | (
        {"verknüpftes Rezept"} if eintrag.get("recipe") else set()) | ({f"entspricht {eintrag['base_unit']}"} if eintrag.get("base_unit") else set())


def _fehlt_im_ziel(ziel, weg):
    fehlt = _angaben(weg) - _angaben(ziel)
    return fehlt and (f"„{weg['name']}“ hat Angaben, die bei „{ziel['name']}“ fehlen: {', '.join(sorted(fehlt))}. "
                      "Trag sie in Tandoor zuerst dort nach, dann lassen sich beide zusammenführen.")


def namen(tandoor, fragen, melden=lambda text: None):
    """Vorschläge für fehlende Mehrzahlen und doppelte Einträge, ändert nichts. 
    Rückgabe {"mehrzahl", "zusammen", "hinweise"}, je Paar unter name, wie der Eintrag danach heißt."""
    melden("Zutaten und Einheiten werden geladen")
    ergebnis = {"mehrzahl": [], "zusammen": [], "hinweise": []}
    einzeln, paare = [], []
    for art, teil in ARTEN.items():
        gruppen = collections.defaultdict(list)
        for eintrag in tandoor.alle(f"api/{teil}/"):
            gruppen[(zutat if art == "zutat" else einheit)(eintrag["name"])].append(eintrag)
        for gruppe in gruppen.values():
            # Der Eintrag mit den meisten Angaben bleibt, dann die übliche Abkürzung, dann die Einzahl
            ziel, *weg = sorted(gruppe, key=lambda e: (-len(_angaben(e)), e["name"] not in EINHEITEN, len(_glatt(e["name"])), e["id"]))
            paare += [(art, ziel, e, _mehrzahl(ziel, e)) for e in weg]
            einzeln += [] if weg else [(art, ziel)]
    offen = [e["name"] for art, e in einzeln if not _eigene_mehrzahl(e) and _zaehlbar(art, e["name"])]
    offen = list(dict.fromkeys(offen + [ziel["name"] for art, ziel, _, mehrzahl in paare if not mehrzahl and _zaehlbar(art, ziel["name"])]))
    formen = {}
    for i in range(0, len(offen), BLOCK):
        melden(f"Mehrzahl wird bestimmt ({i} von {len(offen)})")
        try:
            formen |= bestimmen(offen[i:i + BLOCK], fragen)
        except RezeptFehler as e:
            ergebnis["hinweise"].append(f"Nicht alle Mehrzahlen ließen sich bestimmen: {e}")
            break
    nach_name = {(art, e["name"].casefold()): e for art, e in einzeln}
    for art, eintrag in einzeln:
        name, mehrzahl = formen.get(eintrag["name"], (eintrag["name"], _eigene_mehrzahl(eintrag)))
        doppelt = mehrzahl and nach_name.get((art, mehrzahl.casefold()))
        if doppelt and doppelt is not eintrag:          # „Zucchino“ und „Zucchini“
            ziel, weg = sorted((eintrag, doppelt), key=lambda e: -len(_angaben(e)))
            paare.append((art, ziel, weg, mehrzahl))
        elif mehrzahl and name == eintrag["name"] and not _eigene_mehrzahl(eintrag):
            ergebnis["mehrzahl"].append({"art": art, "id": eintrag["id"], "name": name, "plural": mehrzahl})
    for art, ziel, weg, mehrzahl in paare:
        if hinweis := _fehlt_im_ziel(ziel, weg):
            ergebnis["hinweise"].append(hinweis)
            continue
        mehrzahl = mehrzahl or formen.get(ziel["name"], (None, ziel["name"]))[1]
        ergebnis["zusammen"].append({
            "art": art, "ziel": {"id": ziel["id"], "name": ziel["name"]}, "weg": {"id": weg["id"], "name": weg["name"]},
            "plural": mehrzahl, "name": _name_danach(ziel["name"], weg["name"], mehrzahl),
            "hinweis": f"Die Angaben von „{weg['name']}“ entfallen, es gelten die von „{ziel['name']}“." if art == "zutat" and _angaben(weg) else None})
    return ergebnis


def _mehrzahl(a, b):
    """Die Mehrzahl zu zwei Einträgen, soweit sie sich aus ihnen ergibt."""
    kurz, lang = sorted((a["name"], b["name"]), key=lambda n: len(_glatt(n)))
    return _eigene_mehrzahl(a) or _eigene_mehrzahl(b) or (lang if gehoeren_zusammen(kurz, lang) and kurz.split()[:-1] == lang.split()[:-1] else None)


def _name_danach(ziel, weg, mehrzahl):
    """Bleibt „Zwiebeln“, weil daran die Nährwerte hängen, heißt es danach „Zwiebel“."""
    return weg if ziel.casefold() == mehrzahl.casefold() and gehoeren_zusammen(weg, ziel) else ziel


def _lesen(tandoor, art, nummer, name):
    """Liest einen Eintrag neu. Inzwischen kann ihn jemand umbenannt oder gelöscht haben."""
    antwort = tandoor.anfrage("GET", f"api/{ARTEN[art]}/{int(nummer)}/", erlaubt=(404,))
    if antwort.status_code != 200 or antwort.json()["name"] != name:
        raise TandoorFehler(f"„{name}“ hat sich in Tandoor geändert. Such bitte noch einmal.")
    return antwort.json()


def mehrzahl_setzen(tandoor, art, nummer, name, mehrzahl):
    """Trägt eine fehlende Mehrzahl ein, eine vorhandene bleibt."""
    eintrag, mehrzahl = _lesen(tandoor, art, nummer, name), _pruefen(mehrzahl)
    if (_eigene_mehrzahl(eintrag) or mehrzahl) != mehrzahl:
        raise TandoorFehler(f"„{name}“ hat in Tandoor schon die Mehrzahl „{eintrag['plural_name']}“.")
    tandoor.schreiben("PATCH", f"api/{ARTEN[art]}/{eintrag['id']}/", {"name": name, "plural_name": mehrzahl})


def _pruefen(mehrzahl):
    mehrzahl = " ".join(mehrzahl.split())
    if not 0 < len(mehrzahl) <= LAENGE:
        raise TandoorFehler(f"Die Mehrzahl braucht 1 bis {LAENGE} Zeichen.")
    return mehrzahl


def zusammenfuehren(tandoor, art, ziel, weg, ziel_name, weg_name, mehrzahl):
    """Ersetzt weg in allen Rezepten durch ziel und löscht weg. Lässt sich nicht rückgängig machen.
    Gibt den Namen zurück, den ziel danach hat."""
    bleibt, geht, mehrzahl = _lesen(tandoor, art, ziel, ziel_name), _lesen(tandoor, art, weg, weg_name), _pruefen(mehrzahl)
    if bleibt["id"] == geht["id"]:
        raise TandoorFehler("Das ist zweimal derselbe Eintrag.")
    if hinweis := _fehlt_im_ziel(bleibt, geht):
        raise TandoorFehler(hinweis)
    _umrechnungen_umhaengen(tandoor, art, bleibt, geht)
    antwort = tandoor.anfrage("PUT", f"api/{ARTEN[art]}/{geht['id']}/merge/{bleibt['id']}/")
    if antwort.status_code != 200:
        raise TandoorFehler(f"Tandoor führt „{weg_name}“ und „{ziel_name}“ nicht zusammen ({antwort.status_code}): {antwort.text[:200]}")
    name = _name_danach(ziel_name, weg_name, mehrzahl)
    if name != ziel_name or not _eigene_mehrzahl(bleibt) and mehrzahl.casefold() != name.casefold():
        tandoor.schreiben("PATCH", f"api/{ARTEN[art]}/{bleibt['id']}/", {"name": name, "plural_name": mehrzahl})
    return name


def _umrechnungen_umhaengen(tandoor, art, ziel, weg):
    """„1 Stück = 80 g“ löscht Tandoor sonst mit. Was es zum Ziel schon gibt, bleibt."""
    def stellen(umrechnung):
        return {feld: (umrechnung[feld] or {}).get("id") for feld in ("food", "base_unit", "converted_unit")}

    def schluessel(ids):
        return ids["food"], frozenset((ids["base_unit"], ids["converted_unit"]))

    alle = tandoor.alle("api/unit-conversion/")
    vorhanden = {schluessel(stellen(u)) for u in alle}
    for umrechnung in alle:
        ids = stellen(umrechnung)
        betroffen = [f for f in (("food",) if art == "zutat" else ("base_unit", "converted_unit")) if ids[f] == weg["id"]]
        neu = schluessel({**ids, **{f: ziel["id"] for f in betroffen}})
        if betroffen and neu not in vorhanden and len(neu[1]) == 2:
            vorhanden.add(neu)
            tandoor.schreiben("PATCH", f"api/unit-conversion/{umrechnung['id']}/", {f: {"id": ziel["id"], "name": ziel["name"]} for f in betroffen})

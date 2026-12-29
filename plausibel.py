"""Räumt typische Reste der Texterkennung aus einem gelesenen Rezept und meldet, was so kaum stimmen kann. Kommt ohne Modell aus."""
import difflib
import re

import tags
from mehrzahl import EINHEITEN, einheit
from zutaten import AMOUNT, UNITS, clip, is_part, normalize, parse_amount, stem

BESCHREIBUNG = 512          # mehr nimmt Tandoor nicht an
# Kyrillische Buchstaben, die aussehen wie unsere
KYRILLISCH = str.maketrans("АВЕКМНОРСТХІУаеорсхуікмнвтп", "ABEKMHOPCTXIYaeopcxyikmhbtn")
ZWISCHENUEBERSCHRIFT = re.compile(r"(?i)für (?:den|die|das) [^\W\d_-]+:?|zu[mr] [^\W\d_-]+:?|[^\d,]+:|[^\d,]+\((?:z\. ?B\.|zum Beispiel)\):?")

WEITERE_EINHEITEN = """mg cl dl tl el msp messerspitze becher tasse tropfen fl flasche knolle kopf glas tube handvoll schuss spritzer zweig stängel stiel blatt
    scheibe stange würfel tüte beutel rolle kugel cm schale schälchen rispe ecke portion paar teil teile liter cup cups oz lb pint ds do gl be ta fl sch schb""".split()
BEKANNT = {einheit(w) for w in WEITERE_EINHEITEN} | set(EINHEITEN)
ZUM_VERGLEICH = sorted({w for formen in EINHEITEN.values() for w in formen if len(w) >= 4} | {w for w in WEITERE_EINHEITEN if len(w) >= 4})
# Davon nimmt man nie "1" oder "100" ohne Einheit
UNZAEHLBAR = re.compile(r"(?i)(?:milch|wasser|sahne|öl|saft|mehl|zucker|salz|butter|essig|wein|brühe|honig|grieß|kakao|speisestärke)$")
HALB = {"12": "1/2", "14": "1/4", "34": "3/4"}
OHNE_BELANG = {stem(w) for w in """Wasser Salz Pfeffer Zucker Eis Obst Gemüse Saft Kern Nuss Nudel Pasta Brot Teig Keks Kräuter Gewürz Streusel Eigelb Eiweiß Eischnee
    Lasagne Biskuit Butter Öl Mehl Reis Waffel Sorbet Chips Toast""".split()}
GLEICHBEDEUTEND = [{"möhre", "karotte"}, {"sahne", "rahm", "obers"}, {"lauch", "porree"}, {"quark", "topfen"}, {"aprikose", "marille"}, {"frühlingszwiebel", "lauchzwiebel"},
                   {"brötchen", "semmel"}, {"paniermehl", "semmelbrösel"}, {"tomate", "paradeiser"}, {"aubergine", "melanzani"}, {"speck", "bacon"}, {"paprika", "peperoni"}]
NUR_NEBENBEI = re.compile(r"(?i)form\b|blech|ein(?:ge)?fett|einpinsel|servier|reich(?:en|t)|pass(?:en|t)|garnier|dekorier|tipp|belieben|geschmack|wer mag|alternativ"
                          r"|\bstatt|\boder\b|z\. ?B\.|beispiel|optional|variant")


def lateinisch(text):
    """Die Texterkennung mischt kyrillische Buchstaben in deutsche Wörter. "тіп" ist ein kursiv gedrucktes "min"."""
    return text.replace("тіп", "min").translate(KYRILLISCH)


def saeubern(raw, quelle):
    """Berichtigt, was eindeutig ist, an Ort und Stelle. Die gedruckte Zeile jeder Zutat bleibt, mit ihr vergleichen spätere Prüfungen."""
    def text(wert):
        return re.sub(r"\s+\|\s+", " ", ohne_trennstriche(wert, quelle))      # | trennt nur in der Vorlage die Spalten

    for feld in ("name", "beschreibung"):
        raw[feld] = text(raw[feld])
    for schritt in raw["schritte"]:
        schritt["titel"], schritt["anweisung"] = text(schritt["titel"]), text(schritt["anweisung"])
    for zutat in raw["zutaten"]:
        for feld in ("name", "notiz", "gruppe"):
            zutat[feld] = text(zutat[feld])
        _menge_aus_dem_namen(zutat)
        if zutat["einheit"].strip() and stem(zutat["einheit"].strip()) == stem(zutat["name"].strip()):     # "1/2 Apfel" mit Einheit "Apfel"
            zutat["einheit"] = ""
    _zwischenueberschriften(raw)
    # Dieselben Sätze als Beschreibung und als Schritt
    if normalize(raw["beschreibung"]) in normalize(" ".join(s["anweisung"] for s in raw["schritte"])):
        raw["beschreibung"] = ""


def ohne_trennstriche(text, quelle):
    """"Puder-zucker" wird "Puderzucker", wenn die Vorlage das Wort am Zeilenende trennt."""
    def verbinden(m):
        getrennt = m[2] not in ("und", "oder", "bis", "sowie", "bzw") and re.search(rf"{re.escape(m[1])}-\s*(?:\n|\||$)", quelle)
        return m[1] + m[2] if getrennt else m[0]
    return re.sub(r"([^\W\d_]{2,})-\s*([a-zäöüß]{2,})", verbinden, text)


def _menge_aus_dem_namen(zutat):
    """Name "3 Eigelb" oder "250 g Mehl": Die Menge steht schon in ihrem Feld oder gehört dorthin."""
    m = re.fullmatch(rf"({AMOUNT})\s*(?:({UNITS})\s*)?([^\W\d_].*)", zutat["name"].strip())
    if not m or zutat["menge"].strip() not in ("", m[1].strip()) or m[2] and zutat["einheit"].strip() not in ("", m[2]):
        return
    zutat["menge"], zutat["einheit"], zutat["name"] = m[1].strip(), m[2] or zutat["einheit"], m[3]


def _zwischenueberschriften(raw):
    """Macht aus einer Zutat "Für den Guss" die Gruppe der Zutaten darunter. Folgt keine, bleibt sie stehen."""
    ergebnis, titel = [], None
    for nummer, zutat in enumerate(raw["zutaten"]):
        zeile, folgt = zutat["zeile"].strip(), raw["zutaten"][nummer + 1:nummer + 2]
        if ZWISCHENUEBERSCHRIFT.fullmatch(zeile) and not zutat["menge"].strip() and folgt \
                and (not folgt[0]["gruppe"].strip() or normalize(folgt[0]["gruppe"]) == normalize(zeile.strip(":"))):
            titel = re.sub(r"(?i)\s*\((?:z\. ?B\.|zum Beispiel)\)", "", zeile).strip(" :")
            continue
        if zutat["gruppe"].strip():
            titel = None
        elif titel:
            zutat["gruppe"] = titel
        ergebnis.append(zutat)
    raw["zutaten"] = ergebnis


def beschreibung_teilen(text):
    """(Beschreibung, Rest): Was Tandoor nicht mehr in die Beschreibung lässt, soll nicht verloren gehen. Geteilt wird am Satzende."""
    text = " ".join(text.split())
    if len(text) <= BESCHREIBUNG:
        return text, ""
    enden = [m.end() for m in re.finditer(r"[.!?](?=\s)", text[:BESCHREIBUNG])]
    ende = enden[-1] if enden else text.rfind(" ", 0, BESCHREIBUNG)
    ende = ende if ende > 0 else BESCHREIBUNG
    return text[:ende].strip(), text[ende:].strip()


def zweifel(raw, foto=False, einzeln=True):
    """Hinweise auf Angaben, die so kaum stimmen. foto: Die Vorlage ist ein Foto, einzeln: Es ist das einzige Rezept darin."""
    hinweise = []
    for zutat in raw["zutaten"]:
        if grund := _zweifel_menge(zutat, foto):
            hinweise.append(f"Menge bitte prüfen: „{clip(zutat['zeile'], 60)}“ ({grund})")
    if einzeln and raw["zutaten"] and (fehlt := nicht_in_der_liste(raw)):
        hinweise.append(f"In der Zubereitung genannt, aber nicht bei den Zutaten: {', '.join(fehlt)}")
    for schritt in raw["schritte"] if foto else ():
        if re.match(r"[a-zäöüß]", schritt["anweisung"].strip()):
            hinweise.append(f"Schritt beginnt mitten im Satz, vielleicht fehlt davor etwas: „{clip(schritt['anweisung'], 60)}“")
    if foto and bool(raw["zutaten"]) != any(s["anweisung"].strip() for s in raw["schritte"]):
        hinweise.append("Das Rezept ist unvollständig. Steht der Rest auf einem anderen Foto, füge beide zusammen als ein Rezept hinzu")
    return hinweise


def _zweifel_menge(zutat, foto):
    gedruckt, mass = zutat["menge"].strip(), zutat["einheit"].strip()
    menge, art = parse_amount(gedruckt)[0], einheit(mass) if mass else ""
    if mass and art not in BEKANNT:
        kurz = normalize(mass).rstrip(".")
        aehnlich = difflib.get_close_matches(kurz, ZUM_VERGLEICH, 1, 0.8)
        if aehnlich or len(kurz) <= 2:
            return f"die Einheit „{mass}“ gibt es nicht"
    if menge is None:
        return ""
    if foto and gedruckt in HALB and (art in ("l", "kg", "Päckchen", "TL", "EL") or not mass and UNZAEHLBAR.search(zutat["name"].strip())):
        return f"„{gedruckt}“ könnte „{HALB[gedruckt]}“ heißen"
    if art in ("l", "kg") and menge > 5:
        return "ungewöhnlich viel"
    if not mass and UNZAEHLBAR.search(zutat["name"].strip()):
        return "die Einheit fehlt"
    if foto and art in ("g", "ml") and menge >= 100 and menge % 10 and menge % 25:
        return "ungewöhnliche Zahl"
    return ""


def nicht_in_der_liste(raw):
    """Lebensmittel, die eine Anweisung verwendet, die Zutatenliste aber nicht kennt. Was nebenbei vorkommt, zum Einfetten oder als Beilage, zählt nicht."""
    texte = [raw["name"], *(f"{z['zeile']} {z['name']} {z['notiz']} {z['gruppe']}" for z in raw["zutaten"])]
    bekannt = {form for text in texte for wort in tags.woerter(text) for form in (stem(wort), wort.lower())}
    for gruppe in GLEICHBEDEUTEND:
        if any(b.endswith(stem(wort)) for wort in gruppe for b in bekannt):
            bekannt |= {stem(wort) for wort in gruppe}
    gefunden = {}

    def steht_da(wort):
        return any(a == b or is_part(a, b) or is_part(b, a) or len(a) >= 4 and b.startswith(a) or len(b) >= 4 and a.startswith(b)
                   for a in (stem(wort), wort.lower()) for b in bekannt)
    for satz in re.split(r"(?<=[.!?;])\s+|\n", "\n".join(s["anweisung"] for s in raw["schritte"])):
        if NUR_NEBENBEI.search(satz):
            continue
        for wort in tags.woerter(satz):
            stamm = stem(wort)
            if not wort[0].isupper() or wort.endswith("-") or stamm in OHNE_BELANG or stamm in gefunden or wort.lower() in tags.SAMMELWORT \
                    or re.search(r"(?i)(?:teig(?:e|s)?|wasser)$", wort) or tags.GERICHTSTEIL.search(wort.lower()) or not tags.nachschlagen(wort):
                continue
            if not steht_da(wort):
                gefunden[stamm] = wort
    return list(gefunden.values())

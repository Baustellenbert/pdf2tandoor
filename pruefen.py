"""Prüft mit dem Modell nach, was Texterkennung und erster Durchgang falsch machen können.

Vor dem Lesen: gegenlesen() lässt jede Zeile eines Fotos vergrößert abschreiben und berichtigt verlesene Wörter.
Danach: pruefen() nimmt Text aus dem Hintergrund heraus, ordnet die Zutaten den Schritten zu und die Zeiten ein.
Das Modell schreibt dabei nichts neu: Jede Antwort wird mit dem gelesenen Text verglichen, Zahlen und Mengen bleiben immer,
wie sie sind. Was sich ändert, steht in den Hinweisen oder, wenn es nichts zu prüfen gibt, in "berichtigt".
Scheitert eine Frage, bleibt das bisherige Ergebnis.
"""
import difflib
import re
from dataclasses import dataclass

from PIL import Image

from zutaten import AMOUNT, is_part, number_word, parse_amount, stems

FREMD_PROMPT = """Auf dem Foto ist das Rezept „{name}“ aus einem Kochbuch. Eine Texterkennung hat auch die folgenden Texte gefunden.
Steht der Text in der Zutatenliste dieses Rezepts? "nein", wenn er woanders steht, z. B. auf einer Tischdecke, einer Landkarte,
einer Verpackung oder in einem anderen Rezept.

{zeilen}
"""

ZEILE_PROMPT = """Schreib genau ab, was auf diesem Ausschnitt aus einem Kochbuch gedruckt ist, Buchstabe für Buchstabe.
Verbessere und ergänze nichts."""

TEILWORT_PROMPT = """In diesen Sätzen aus dem Rezept „{name}“ ist vielleicht ein Wort abgeschnitten, weil es auf dem Foto verdeckt war.
Wähle, welches Wort an der Stelle ___ gemeint ist.

{zeilen}
"""

SCHRITT_PROMPT = """Ordne in diesem Rezept jede Zutat dem Schritt zu, in dem sie zum ersten Mal verarbeitet wird.

- Achte auf die Gruppe in eckigen Klammern: Zucker aus der Gruppe "Für die Füllung" gehört zu dem Schritt, in dem die Füllung
  gemacht wird, nicht zum Teig.
- Sagt ein Schritt nur "Teig herstellen" oder "Zutaten mischen", gehören alle Zutaten dieser Gruppe dorthin, die nicht
  in einem anderen Schritt genannt sind.
- Kommt eine Zutat in keinem Schritt vor, wähle den Schritt, in dem sie nach deinem Kochwissen gebraucht wird. Guss, Glasur und
  Dekoration kommen nach dem Backen, also zum letzten Schritt.
- stelle: die Wörter aus dem Schritt, die zu der Zutat passen, höchstens fünf, oder "nicht genannt".

Rezept: {name}

Schritte:
{schritte}

Zutaten:
{zutaten}
"""

ZEIT_PROMPT = """In diesem Rezept stehen Zeitangaben. Bestimme für jede, was sie bedeutet.

- "warten": Backen, Kochen ohne Zutun, Ruhen, Gehen, Kühlen.
- "arbeiten": Der Koch ist die ganze Zeit beschäftigt, z. B. rühren, kneten, schlagen.
- "enthalten": Die Zeit zählt nicht extra, weil sie in einer anderen enthalten ist oder nur eine andere Möglichkeit nennt,
  z. B. "nach 15 Minuten abdecken" während des Backens.
- "tipp": Haltbarkeit oder ein Tipp, der zur Zubereitung nicht nötig ist, z. B. "hält sich 24 Stunden im Kühlschrank".

Rezept: {name}

{schritte}

Zeitangaben:
{zeiten}
"""

ZEIT_ARTEN = ["warten", "arbeiten", "enthalten", "tipp"]
STR = {"type": "string"}
JA_NEIN = {"type": "string", "enum": ["ja", "nein"]}
BRUCH = "[¼-¾⅐-⅞]"
RAND = ".,;:!?()„“\"'"
# "20-25 Min.", "1 1/2 Stunden", "eine halbe Stunde", "Viertelstunde". Ob das Wort davor eine Zahl ist, klärt _minuten()
ZEIT = re.compile(rf"(?i)(?<!\d)(?<!\d[.,/⁄])({AMOUNT}|\b(?:eine[rnms]?\s+)?[^\W\d_]+)\s*(min\b|minuten?\b|std\b|stunden?\b)")
STELLE_BREIT = 900      # Pixel, so breit ist der Bildausschnitt zu einer unsicheren Zahl höchstens


@dataclass
class Fund:
    """Was beim Gegenlesen auffiel: ein verlesenes Wort, eine unsichere Zahl oder dass es gescheitert ist."""
    art: str                            # "wort", "zahl" oder "fehler"
    alt: str = ""
    neu: str = ""
    zeile: str = ""
    stelle: Image.Image | None = None   # der Ausschnitt zu einer unsicheren Zahl


def nummerierte_liste(anzahl, **felder):
    eintrag = {"type": "object", "properties": {"nummer": {"type": "integer"}, **felder}, "required": ["nummer", *felder]}
    return {"type": "object", "required": ["zeilen"],
            "properties": {"zeilen": {"type": "array", "items": eintrag, "minItems": anzahl, "maxItems": anzahl}}}


def nach_nummer(antwort, anzahl):
    """Die Einträge nach Nummer, nur die gültigen."""
    return {e["nummer"]: e for e in antwort["zeilen"] if 1 <= e["nummer"] <= anzahl}


def _kern(wort):
    return re.sub(r"[^\w]", "", wort).lower()


def _ist_lesefehler(alt, neu):
    """Meinen beide dasselbe Wort, nur verlesen? Zahlen zählen nicht dazu."""
    a, b = _kern(alt), _kern(neu)
    # "Te1ig" ist ein verlesenes Wort, "180" oder "125g" eine Zahl
    if not a or not b or a == b or a[0].isdigit() or any(c.isdigit() for c in b) or re.search(BRUCH, alt + neu):
        return False
    # "Äpfeln" und "Äpfel", "Zwiebel" und "Zwiebeln" sind gebeugt, nicht verlesen
    if a.startswith(b) and len(a) - len(b) <= 2 or b.startswith(a) and b[len(a):] in ("n", "en", "e", "s"):
        return False
    if len(a) >= 3 and b.startswith(a) and len(b) - len(a) >= 3:      # verdecktes Wortende: "Van" -> "Vanillezucker"
        return True
    return difflib.SequenceMatcher(None, a, b, autojunk=False).ratio() >= (0.5 if len(a) <= 4 else 0.65)


def berichtigen(alt, neu):
    """Übernimmt aus neu nur die Wörter, die in alt verlesen sind. Gibt (Text, [(falsch, richtig)], [(Zahl, andere Zahl)]) zurück."""
    teile = re.split(r"(\s+)", alt)
    a, b = teile[::2], neu.split()
    woerter, zahlen = [], []
    for art, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
        if art != "replace" or i2 - i1 != j2 - j1:
            continue
        for i, j in zip(range(i1, i2), range(j1, j2)):
            if re.match(r"\W*\d", a[i]) and re.match(r"\W*\d", b[j]) and re.findall(r"\d+", a[i]) != re.findall(r"\d+", b[j]):
                zahlen.append((a[i].strip(RAND), b[j].strip(RAND)))
            elif _ist_lesefehler(a[i], b[j]):
                woerter.append((a[i].strip(RAND), b[j].strip(RAND)))
                teile[2 * i] = b[j]
            elif _kern(a[i]) == _kern(b[j]) and not re.search(rf"\d|{BRUCH}", a[i]):      # nur Groß- und Kleinschreibung oder Satzzeichen
                teile[2 * i] = b[j]
    return "".join(teile), woerter, zahlen


def gegenlesen(bild, kaesten, als_base64, fragen, funde, fehler):
    """Lässt das Modell jede Zeile der Texterkennung vergrößert abschreiben und berichtigt verlesene Wörter.

    Es erfährt nicht, was die Texterkennung gelesen hat, sonst schreibt es die Fehler mit ab. kaesten: (links, unten, rechts, oben,
    Text) in Bildanteilen. In funde landet, was dabei auffiel, als Fund."""
    ergebnis = list(kaesten)
    for k, (links, unten, rechts, oben, text) in enumerate(kaesten):
        if not re.search(r"[^\W\d_]{3}", text):
            continue
        hoehe = (oben - unten) * bild.height
        # rechts mehr Platz, dort endet die Erkennung manchmal vor dem Wortende
        stelle = bild.crop((max(0, int(links * bild.width - hoehe / 2)), max(0, int((1 - oben) * bild.height - hoehe / 4)),
                            min(bild.width, int(rechts * bild.width + hoehe * 4)), min(bild.height, int((1 - unten) * bild.height + hoehe / 4))))
        faktor = min(3, 1400 / stelle.width)
        stelle = stelle.resize((max(1, int(stelle.width * faktor)), max(1, int(stelle.height * faktor))))
        try:
            antwort = fragen(ZEILE_PROMPT, {"type": "object", "properties": {"text": STR}, "required": ["text"]}, [als_base64(stelle)])
        except fehler:
            funde.append(Fund("fehler"))
            break
        neu, woerter, zahlen = berichtigen(text, antwort["text"])
        ergebnis[k] = (links, unten, rechts, oben, neu)
        if zahlen:
            stelle.thumbnail((STELLE_BREIT, STELLE_BREIT))
        funde += [Fund("wort", *w) for w in woerter] + [Fund("zahl", *z, neu, stelle) for z in zahlen]
    return ergebnis


def hinweise_zum_lesen(raw, funde, als_base64):
    """Was von den Funden dieses Rezept betrifft: (Hinweise, was berichtigt ist, Bildausschnitte zu unsicheren Zahlen)."""
    text = "\n".join([raw["name"], raw["beschreibung"], *(i["zeile"] for i in raw["zutaten"]), *(s["anweisung"] for s in raw["schritte"])])
    hinweise, berichtigt, stellen = [], [], []
    for fund in funde:
        if fund.art == "fehler":
            hinweise.append("Das Gegenlesen am Foto ist gescheitert, bitte auf Lesefehler prüfen")
        elif fund.art == "wort" and _wort(fund.neu).search(text):
            berichtigt.append(f"Lesefehler berichtigt: „{fund.alt}“ zu „{fund.neu}“")
        elif fund.art == "zahl" and _wort(fund.alt).search(text):
            hinweise.append(f"Zahl bitte prüfen: „{fund.alt}“ könnte auch „{fund.neu}“ heißen")
            stellen.append({"hinweis": hinweise[-1], "alt": fund.alt, "neu": fund.neu, "zeile": fund.zeile, "bild": als_base64(fund.stelle)})
    return list(dict.fromkeys(hinweise)), list(dict.fromkeys(berichtigt)), stellen


def _wort(wort):
    return re.compile(rf"(?<!\w){re.escape(wort)}(?!\w)")


def _fremde_zutaten(raw, bilder, nachgetragen, fragen):
    """Nimmt Text aus dem Hintergrund wieder heraus. Eine Zutat mit Menge steht sicher in einer Liste und bleibt immer."""
    fraglich = [i for i in raw["zutaten"] if not i["menge"].strip() and i["zeile"] in nachgetragen]
    if not fraglich:
        return []
    prompt = FREMD_PROMPT.format(name=raw["name"], zeilen="\n".join(f"{n}. {i['zeile']}" for n, i in enumerate(fraglich, 1)))
    antwort = nach_nummer(fragen(prompt, nummerierte_liste(len(fraglich), in_der_zutatenliste=JA_NEIN), bilder), len(fraglich))
    fremd = [i for n, i in enumerate(fraglich, 1) if n in antwort and antwort[n]["in_der_zutatenliste"] == "nein"]
    raw["zutaten"] = [i for i in raw["zutaten"] if not any(i is f for f in fremd)]
    return [f"nicht übernommen, gehört wohl nicht zum Rezept: „{i['zeile']}“" for i in fremd]


def _zeilen(quelle):
    """Die Zeilen zum Vergleichen, ohne die Seitenzahl vom Rand: "Zitronenkuchen | 49"."""
    return [_kern(re.sub(r"\s*\|\s*\d{1,3}\s*$", "", z)) for z in quelle.splitlines()]


def fremde_schritte(raw, quelle):
    """Nimmt den Rest des vorigen Rezepts heraus: ein Schritt, der im Original vor dem Rezepttitel steht, alle anderen danach."""
    zeilen = _zeilen(quelle)
    if zeilen.count(_kern(raw["name"])) != 1 or len(raw["schritte"]) < 2:
        return []
    text = "".join(zeilen)
    titel = len("".join(zeilen[:zeilen.index(_kern(raw["name"]))]))
    orte = [text.find(_kern(s["anweisung"])[:60]) for s in raw["schritte"]]
    davor = [s for s, ort in zip(raw["schritte"], orte) if 0 <= ort < titel]
    if len(davor) != 1 or raw["schritte"][0] is davor[0]:      # das Modell stellt solche Reste ans Ende
        return []
    raw["schritte"] = [s for s in raw["schritte"] if s is not davor[0]]
    return [f"Schritt nicht übernommen, steht im Original vor dem Rezepttitel: „{' '.join(davor[0]['anweisung'].split())}“"]


def _anteil(satz, text):
    """Wie viel von satz in längeren Stücken in text steht, 0 bis 1. Das Modell ändert beim Abschreiben einzelne Buchstaben."""
    stuecke = difflib.SequenceMatcher(None, satz, text, autojunk=False).get_matching_blocks()
    return sum(s.size for s in stuecke if s.size >= 5) / max(1, len(satz))


def fremde_beschreibung(raw, quelle):
    """Nimmt den Spruch des vorigen Rezepts heraus, Satz für Satz: Er steht auf dem Foto vor dem Rezepttitel und vor allen Zutaten."""
    zeilen = _zeilen(quelle)
    zutaten = {_kern(i["zeile"]) for i in raw["zutaten"] if i["menge"].strip()}
    erste = next((k for k, z in enumerate(zeilen) if z in zutaten), None)
    if erste is None or zeilen.count(_kern(raw["name"])) != 1:
        return []
    grenze = min(erste, zeilen.index(_kern(raw["name"])))
    davor, danach = "".join(zeilen[:grenze]), "".join(zeilen[grenze:])
    saetze = re.split(r"(?<=[.!?])\s+", raw["beschreibung"].strip())
    # Beide Sprüche ähneln sich oft ("schnell zubereitet"), darum zählt der Abstand
    fremd = [s for s in saetze if len(_kern(s)) >= 5 and _anteil(_kern(s), davor) >= max(0.7, _anteil(_kern(s), danach) + 0.25)]
    if not fremd:
        return []
    raw["beschreibung"] = " ".join(s for s in saetze if s not in fremd)
    return [f"Beschreibung nicht übernommen, steht auf dem Foto vor dem Rezepttitel: „{' '.join(' '.join(fremd).split())}“"]


def _verdeckte_woerter(raw, quelle, fragen):
    """Ergänzt ein abgeschnittenes Wort am Zeilenende, wenn es der Anfang einer Zutat ist: "Zucker und Van" -> "Vanillezucker"."""
    zutaten = {w for i in raw["zutaten"] for w in re.findall(r"(?<![\w-])[^\W\d_]{4,}(?![\w-])", i["name"]) if w[0].isupper()}
    funde = []
    for zeile in quelle.splitlines():
        m = re.search(r"([^\W\d_]{3,})$", re.sub(r"\s*\|.*", "", zeile).strip())
        ganz = sorted({z for z in zutaten if m and z.startswith(m[1]) and len(z) - len(m[1]) >= 3})
        if len(ganz) != 1 or m[1] in zutaten or len(_wort(m[1]).findall(quelle)) != 1:
            continue
        for step in raw["schritte"]:
            treffer = _wort(m[1]).search(step["anweisung"])
            if treffer:
                funde.append((step, m[1], ganz[0], f"{step['anweisung'][max(0, treffer.start() - 80):treffer.start()]}___"
                                                   f"{step['anweisung'][treffer.end():treffer.end() + 80]}"))
    if not funde:
        return []
    zeilen = "\n".join(f"{n}. „{' '.join(satz.split())}“: „{teil}“ oder „{ganz}“?" for n, (_, teil, ganz, satz) in enumerate(funde, 1))
    antwort = nach_nummer(fragen(TEILWORT_PROMPT.format(name=raw["name"], zeilen=zeilen), nummerierte_liste(len(funde), wort=STR), ()), len(funde))
    hinweise = []
    for n, (step, teil, ganz, _) in enumerate(funde, 1):
        if n in antwort and _kern(antwort[n]["wort"]) == _kern(ganz):
            step["anweisung"] = _wort(teil).sub(lambda _: ganz, step["anweisung"])
            hinweise.append(f"Verdecktes Wort ergänzt, bitte prüfen: „{teil}“ zu „{ganz}“")
    return hinweise


def _nummeriert(raw):
    return "\n".join(f"{n}. {s['titel'] + ': ' if s['titel'].strip() else ''}{' '.join(s['anweisung'].split())}" for n, s in enumerate(raw["schritte"], 1))


def _verrutscht(stelle, name, alle):
    """Zitiert die Antwort zu einer Zutat nur eine andere? Dann hat sich das Modell beim Nummerieren verzählt."""
    gelesen, eigene = stems(stelle), stems(name, nouns=True)
    andere = set().union(*(stems(n, nouns=True) for n in alle)) - eigene
    return bool(gelesen & andere) and not any(g == e or is_part(g, e) or is_part(e, g) for g in gelesen for e in eigene)


def _zuordnen(raw, fragen, stichwort):
    """Fragt für jede Zutat nach dem Schritt und merkt ihn unter "schritt" (ab 0). Nennt der gewählte Schritt die Zutat nicht,
    ein anderer aber schon, gilt der andere: stichwort(raw) gibt je Zutat die Schritte zurück, die sie nennen. Dasselbe gilt,
    wenn die Antwort zu einer anderen Zutat gehört."""
    zutaten, anzahl = raw["zutaten"], len(raw["schritte"])
    liste = "\n".join(f"{n}. [{i['gruppe'].strip(' :') or 'ohne Gruppe'}] {i['name']}" for n, i in enumerate(zutaten, 1))
    prompt = SCHRITT_PROMPT.format(name=raw["name"], schritte=_nummeriert(raw), zutaten=liste)
    schema = nummerierte_liste(len(zutaten), stelle=STR, schritt={"type": "integer", "enum": list(range(1, anzahl + 1))})
    antwort = nach_nummer(fragen(prompt, schema, ()), len(zutaten))
    if len(antwort) == len(zutaten) and all(1 <= e["schritt"] <= anzahl for e in antwort.values()):
        for (n, item), genannt in zip(enumerate(zutaten, 1), stichwort(raw)):
            wahl = antwort[n]["schritt"] - 1
            passt = wahl in genannt and not _verrutscht(antwort[n]["stelle"], item["name"], [z["name"] for z in zutaten])
            item["schritt"] = wahl if passt or not genannt else genannt[0]


def _minuten(treffer):
    """Die Dauer einer Fundstelle von ZEIT, bei "20 bis 25 Minuten" die längere. None, wenn das Wort davor keine Zahl ist: "wenige Minuten"."""
    text = treffer[1].lower()
    zahl, bereich = parse_amount(text)
    if zahl is not None and bereich:
        zahl = parse_amount(re.split("-|–|bis", text)[-1])[0]
    if zahl is None:        # "eine halbe", "eine gute", "zwanzig"
        zahl = next((z for z in map(number_word, reversed(text.split())) if z), None)
    return None if zahl is None else round(zahl * (60 if treffer[2].lower().startswith("st") else 1))


def _zeiten(raw, fragen):
    """Rechnet Arbeits- und Wartezeit aus den Zeitangaben der Schritte aus. Das Modell sagt nur, welche wozu zählt.
    "Enthalten" gilt nur, wenn derselbe Schritt noch eine Zeit nennt oder ein anderer eine längere. Sonst ist es Wartezeit."""
    texte = [" ".join(s["anweisung"].split()) for s in raw["schritte"]]
    funde = [(minuten, f"{m[0]} (in: „{text[max(0, m.start() - 60):m.end() + 40].strip()}“)", schritt)
             for schritt, text in enumerate(texte) for m in ZEIT.finditer(text) if (minuten := _minuten(m)) is not None]
    if not funde:
        return
    stellen = "\n".join(f"{n}. {stelle}" for n, (_, stelle, _) in enumerate(funde, 1))
    prompt = ZEIT_PROMPT.format(name=raw["name"], schritte=_nummeriert(raw), zeiten=stellen)
    antwort = nach_nummer(fragen(prompt, nummerierte_liste(len(funde), art={"type": "string", "enum": ZEIT_ARTEN}), ()), len(funde))
    if len(antwort) == len(funde):
        summe = dict.fromkeys(ZEIT_ARTEN, 0)
        for n, (minuten, _, schritt) in enumerate(funde, 1):
            art = antwort[n]["art"]
            if art == "enthalten" and not any(k != n and (wo == schritt or dauer > minuten) for k, (dauer, _, wo) in enumerate(funde, 1)):
                art = "warten"
            summe[art] += minuten
        raw["wartezeit_min"], raw["arbeitszeit_min"] = summe["warten"], summe["arbeiten"]


def pruefen(raw, quelle, bilder, nachgetragen, zeiten_gedruckt, fragen, stichwort, fehler, foto=False):
    """Prüft ein Rezept, ändert es an Ort und Stelle und gibt (Hinweise, was ohne Rückfrage berichtigt ist) zurück.

    quelle: der gelesene Text, "" wenn darin mehrere Rezepte stehen. bilder: Seitenbilder als Base64, leer bei Text aus einem PDF.
    foto: ob die Quelle ein Foto ist. fragen(prompt, schema, bilder) stellt dem Modell eine Frage, fehler ist die Ausnahme, die es dabei gibt."""
    hinweise, berichtigt = fremde_schritte(raw, quelle), []
    if foto:
        berichtigt = fremde_beschreibung(raw, quelle)
        try:
            hinweise += _verdeckte_woerter(raw, quelle, fragen)
        except fehler:
            pass
    try:
        if bilder:
            hinweise += _fremde_zutaten(raw, bilder, nachgetragen, fragen)
    except fehler:
        pass            # die nachgetragene Zutat bleibt dann, samt ihrem eigenen Hinweis
    try:
        if raw["zutaten"] and len(raw["schritte"]) > 1:
            _zuordnen(raw, fragen, stichwort)
    except fehler:
        hinweise.append("Zutaten nur nach Stichwörtern zugeordnet, bitte prüfen")
    try:
        if not zeiten_gedruckt:
            _zeiten(raw, fragen)
    except fehler:
        hinweise.append("Zeiten ließen sich nicht prüfen")
    return hinweise, berichtigt

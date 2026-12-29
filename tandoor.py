"""Spricht mit Tandoors Schnittstelle. Importieren und Einsortieren macht die Mac-App selbst (app/Tandoor.swift), alles andere läuft hier.

Das ZIP geht an denselben Import wie im Browser.
"""
import collections
import difflib
import io
import json
import re
import time

import httpx
from PIL import Image

from bilder import encode_jpeg
from modell import RezeptFehler
from zutaten import normalize

PAKET = 10                  # Tandoor nimmt nur eine begrenzte Zahl von Importen pro Stunde an, darum nicht einzeln
PAKET_BYTES = 10_000_000
AEHNLICH = 0.85             # ab hier gelten zwei Namen als dasselbe Gericht, "Kartoffelsuppe" und "Karottensuppe" liegen darunter


class TandoorFehler(RezeptFehler):
    def __init__(self, text, zu_gross=False):
        super().__init__(text)
        self.zu_gross = zu_gross


def pakete(groessen):
    """Teilt Rezepte, deren Bildgröße in Bytes gegeben ist, auf Pakete auf: Listen von Stellen."""
    ergebnis, summe = [], 0
    for i, groesse in enumerate(groessen):
        if not ergebnis or len(ergebnis[-1]) >= PAKET or summe + groesse > PAKET_BYTES:
            ergebnis.append([])
            summe = 0
        ergebnis[-1].append(i)
        summe += groesse + 5_000
    return ergebnis


def protokoll_lesen(text, namen):
    """Liest das Importprotokoll. Die Sätze sind je nach Sprache übersetzt, der Aufbau bleibt gleich: je Rezept "12 - Name",
    Fehlerblöcke mit "ERROR", dann übersprungene Namen, am Ende die Zahl neuer Rezepte.
    Gibt ([(id, Name, ob neu)], Fehlertext) zurück."""
    zeilen = [z.strip() for z in text.splitlines() if z.strip()]
    zahl = re.search(r"\d+", zeilen[-1]) if zeilen else None
    neu, uebersprungen = int(zahl[0]) if zahl else 0, collections.Counter()
    eintraege = [(int(m[1]), m[2]) for m in (re.fullmatch(r"(\d+) - (.+)", z) for z in zeilen) if m]
    vorletzte = zeilen[-2] if len(zeilen) > 1 else ""
    if neu < len(namen) and vorletzte and not vorletzte.startswith("---") and not re.match(r"\d+ - ", vorletzte):
        uebersprungen = uebersprungene(vorletzte, collections.Counter(n for _, n in eintraege))
    fehler = ""
    anfang = next((i for i, z in enumerate(zeilen) if z.startswith("ERROR")), None)
    if anfang is not None:
        fehler = "\n".join([z for z in zeilen[anfang:len(zeilen) - (2 if uebersprungen else 1)] if not z.startswith("---")][:4])
    if not eintraege and not fehler and neu == len(namen):      # unbekannter Aufbau, aber alle sind neu angelegt
        eintraege = [(0, n) for n in namen]
    ergebnis = []
    for nummer, name in reversed(eintraege):        # Tandoor behält von gleichen Namen den ersten, übersprungen sind immer die letzten
        ergebnis.insert(0, (nummer, name, not uebersprungen[name]))
        uebersprungen[name] -= uebersprungen[name] > 0
    return ergebnis, fehler


def uebersprungene(zeile, anzahl):
    """Zählt die Namen in "…: Suppe, Rote Suppe, Suppe", jeden höchstens so oft, wie er im Paket war. Nur ganze Namen zählen, sonst gälte
    "Suppe" wegen "Rote Suppe" als übersprungen. Die längsten zuerst, weil ein Name auch Kommas enthalten kann."""
    _, trenner, rest = zeile.partition(": ")
    rest, gefunden = f", {rest}, " if trenner else zeile, collections.Counter()
    for name in sorted(anzahl, key=len, reverse=True):
        stelle = f", {name}, " if trenner else name
        while gefunden[name] < anzahl[name] and stelle in rest:
            rest = rest.replace(stelle, ", \0, " if trenner else "\0", 1)
            gefunden[name] += 1
    return +gefunden


def aehnlichkeit(a, b):
    """0 bis 1. Schreibweise, Leerzeichen und Bindestriche zählen nicht."""
    return difflib.SequenceMatcher(None, normalize(a), normalize(b), autojunk=False).ratio()


def zahl_text(zahl):
    return f"{round(zahl, 2):g}".replace(".", ",")


def zutat_text(zutat):
    if zutat["is_header"]:
        return zutat["note"] or ""
    menge = "" if zutat["no_amount"] or not zutat["amount"] else zahl_text(zutat["amount"])
    form = "plural_name" if menge and zutat["amount"] != 1 else "name"
    teile = [menge, *(e.get(form) or e["name"] for e in (zutat["unit"], zutat["food"]) if e)]
    return " ".join(t for t in teile if t) + (f" ({zutat['note']})" if zutat["note"] else "")


class Tandoor:
    def __init__(self, adresse, token):
        self.adresse = adresse.rstrip("/")
        # Weiterleitungen nicht folgen: Der Token soll nur an die eingetragene Adresse gehen
        self._netz = httpx.Client(headers={"Authorization": f"Bearer {token}", "Accept": "application/json"}, timeout=60, follow_redirects=False)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self._netz.close()

    def anfrage(self, methode, pfad, erlaubt=(), **inhalt):
        """erlaubt sind Fehlercodes, die der Aufrufer selbst auswertet."""
        try:
            antwort = self._netz.request(methode, f"{self.adresse}/{pfad}", **inhalt)
        except (httpx.HTTPError, httpx.InvalidURL) as e:
            raise TandoorFehler(f"Tandoor ist unter {self.adresse} nicht erreichbar ({e})")
        code = antwort.status_code
        if code in erlaubt:
            return antwort
        if 300 <= code < 400:
            raise TandoorFehler(f"Die Adresse von Tandoor leitet weiter nach {antwort.headers.get('location', 'unbekannt')}. "
                                "Trag die endgültige Adresse ein. An einer eigenen Anmeldeseite davor kommt die App nicht vorbei.")
        if code in (401, 403):
            raise TandoorFehler("Tandoor nimmt den Token nicht an. Er ist falsch, abgelaufen oder hat nicht den Scope „read write“.")
        if code == 413:
            raise TandoorFehler("Der Webserver vor Tandoor lehnt die Datei als zu groß ab.", zu_gross=True)
        if code == 429:
            raise TandoorFehler("Tandoor nimmt gerade keine weiteren Importe an. Versuch es in einer Stunde noch einmal.")
        if code >= 500:
            raise TandoorFehler(f"Tandoor meldet einen Serverfehler ({code}).")
        return antwort

    def lesen(self, pfad):
        antwort = self.anfrage("GET", pfad)
        try:
            if antwort.status_code == 200:
                return antwort.json()
        except json.JSONDecodeError:
            pass
        raise TandoorFehler("Unter der Adresse antwortet kein Tandoor. Trag nur die Startadresse ein, ohne den Teil dahinter.")

    def alle(self, pfad):
        """Alle Einträge einer Liste, die Tandoor in Seiten ausgibt."""
        gefunden, nummer = [], 1
        while True:
            seite = self.lesen(f"{pfad}{'&' if '?' in pfad else '?'}page_size=100&page={nummer}")
            gefunden += seite["results"]
            if not seite.get("next"):
                return gefunden
            nummer += 1

    def schreiben(self, methode, pfad, daten):
        antwort = self.anfrage(methode, pfad, json=daten)
        if antwort.status_code not in (200, 201):
            raise TandoorFehler(f"Tandoor nimmt die Änderung nicht an ({antwort.status_code}): {antwort.text[:200]}")
        return antwort.json()

    # --- Vorhandene Rezepte

    def rezept(self, nummer):
        return self.lesen(f"api/recipe/{int(nummer)}/")

    def vorhandene(self, name, hoechstens=3):
        """Rezepte, die genauso oder fast genauso heißen, das ähnlichste zuerst."""
        treffer = sorted(((aehnlichkeit(name, r["name"]), r["id"]) for r in self.lesen("api/recipe/flat/")), key=lambda t: (-t[0], t[1]))
        return [self.uebersicht(self.rezept(nummer), name) for wert, nummer in treffer[:hoechstens] if wert >= AEHNLICH]

    def uebersicht(self, rezept, name=""):
        """Was die Apps von einem Rezept in Tandoor zeigen. gleich heißt: Der Import überspringt ein neues Rezept mit diesem Namen."""
        return {"id": rezept["id"], "name": rezept["name"], "gleich": rezept["name"] == name, "adresse": f"{self.adresse}/recipe/{rezept['id']}",
                "bild": rezept["image"], "quelle": rezept.get("source_url") or "", "portionen": rezept["servings"],
                "minuten": (rezept["working_time"] or 0) + (rezept["waiting_time"] or 0),
                "zutaten": [zutat_text(z) for s in rezept["steps"] for z in s["ingredients"]],
                "schritte": [s["instruction"] for s in rezept["steps"] if s["instruction"].strip()]}

    def bild(self, nummer):
        """Das Bild eines Rezepts, None ohne Bild. Den Token bekommt nur die eigene Adresse, nicht ein fremder Bildspeicher."""
        adresse = self.rezept(nummer)["image"]
        if not adresse:
            return None
        ziel = httpx.URL(self.adresse + "/").join(adresse)
        if ziel.host == httpx.URL(self.adresse).host:       # hinter einem Proxy nennt Tandoor manchmal http statt https
            antwort = self.anfrage("GET", ziel.raw_path.decode().lstrip("/"))
        else:
            try:
                antwort = httpx.get(ziel, timeout=30)
            except httpx.HTTPError:
                return None
        return antwort.content if antwort.status_code == 200 else None

    def vorschaubild(self, nummer):
        """Das Bild eines Rezepts, klein genug für eine Übersicht."""
        daten = self.bild(nummer)
        try:
            bild = Image.open(io.BytesIO(daten)) if daten else None
            if bild:
                bild.thumbnail((800, 800))
                return encode_jpeg(bild)
        except (OSError, Image.DecompressionBombError):
            pass
        return None

    def importieren(self, zip_daten, namen):
        """Gibt ([(id, Name, ob neu)], Fehlertext) zurück."""
        antwort = self.anfrage("POST", "api/import/", data={"type": "DEFAULT"}, files={"files": ("rezepte.zip", zip_daten, "application/zip")})
        try:
            nummer = antwort.json()["import_id"]
        except (json.JSONDecodeError, KeyError, TypeError):
            raise TandoorFehler(f"Tandoor hat den Import abgelehnt ({antwort.status_code}): {antwort.text[:200]}")
        # Tandoor importiert im Hintergrund weiter und führt darüber Protokoll
        zuletzt, stand = time.monotonic(), -1
        while time.monotonic() - zuletzt < 120:
            try:
                protokoll = self.lesen(f"api/import-log/{nummer}/")
                if not protokoll["running"]:
                    return protokoll_lesen(protokoll["msg"], namen)
                if protokoll["imported_recipes"] != stand:
                    zuletzt, stand = time.monotonic(), protokoll["imported_recipes"]
            except TandoorFehler:
                pass
            time.sleep(1)
        raise TandoorFehler("Die Rezepte sind übertragen, aber Tandoor meldet nicht, dass der Import fertig ist. "
                            "Bitte sieh dort nach, bevor du sie noch einmal sendest.")

    # --- Kochbücher

    def kochbuecher(self):
        """Nur die eigenen: In geteilte lässt Tandoor nur den Besitzer Rezepte legen."""
        ich = next((e["user"]["id"] for e in self.lesen("api/user-preference/")), None)
        buecher = [{"id": b["id"], "name": b["name"]} for b in self.alle("api/recipe-book/?order_field=id") if b["created_by"]["id"] == ich]
        return sorted(buecher, key=lambda b: b["name"].casefold())

    def einsortieren(self, eintraege, name):
        """Legt Rezepte [(id, Name)] in ein Kochbuch und das Buch selbst an, falls es fehlt. Löscht und ändert nichts.
        Gibt die Namen zurück, bei denen es nicht geklappt hat."""
        alle = self.lesen("api/recipe/flat/")
        rezepte, offen = {}, []
        for nummer, titel in eintraege:
            # Neue Rezepte an der id erkennen, übersprungene am Namen, wenn er in Tandoor nur einmal vorkommt
            gleiche = [a["id"] for a in alle if a["name"] == titel]
            if nummer in gleiche or len(gleiche) == 1:
                rezepte[nummer if nummer in gleiche else gleiche[0]] = titel
            else:
                offen.append(titel)
        if not rezepte:
            return offen
        buch = next((b["id"] for b in self.kochbuecher() if b["name"] == name), None)
        if buch is None:
            antwort = self.anfrage("POST", "api/recipe-book/", json={"name": name, "shared": []})
            if antwort.status_code != 201:
                raise TandoorFehler(f"Tandoor legt das Kochbuch nicht an ({antwort.status_code}).")
            buch = antwort.json()["id"]
        for nummer, titel in rezepte.items():
            antwort = self.anfrage("POST", "api/recipe-book-entry/", json={"book": buch, "recipe": nummer})
            # Doppelte Einträge lehnt Tandoor ab, dann ist das Rezept schon im Buch
            if antwort.status_code != 201 and not self.lesen(f"api/recipe-book-entry/?book={buch}&recipe={nummer}&page_size=1").get("count"):
                offen.append(titel)
        return offen

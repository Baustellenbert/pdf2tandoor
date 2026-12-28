"""Spricht mit Tandoors Schnittstelle, so wie die Mac-App (app/Tandoor.swift). Das ZIP geht an denselben Import wie im Browser."""
import json
import re
import time

import httpx

PAKET = 10                  # Tandoor nimmt nur eine begrenzte Zahl von Importen pro Stunde an, darum nicht einzeln
PAKET_BYTES = 10_000_000


class TandoorFehler(Exception):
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
    neu, vorhanden = int(zahl[0]) if zahl else 0, set()
    vorletzte = zeilen[-2] if len(zeilen) > 1 else ""
    if neu < len(namen) and vorletzte and not vorletzte.startswith("---") and not re.match(r"\d+ - ", vorletzte):
        # "…: Suppe, Rote Suppe". Nur ganze Namen zählen, sonst gälte "Suppe" wegen "Rote Suppe" als übersprungen
        _, trenner, rest = vorletzte.partition(": ")
        vorhanden = {n for n in namen if (f", {n}, " in f", {rest}, " if trenner else n in vorletzte)}
    fehler = ""
    anfang = next((i for i, z in enumerate(zeilen) if z.startswith("ERROR")), None)
    if anfang is not None:
        fehler = "\n".join([z for z in zeilen[anfang:len(zeilen) - (2 if vorhanden else 1)] if not z.startswith("---")][:4])
    eintraege = [(int(m[1]), m[2]) for m in (re.fullmatch(r"(\d+) - (.+)", z) for z in zeilen) if m]
    if not eintraege and not fehler and neu == len(namen):      # unbekannter Aufbau, aber alle sind neu angelegt
        eintraege = [(0, n) for n in namen]
    return [(i, n, n not in vorhanden) for i, n in eintraege], fehler


class Tandoor:
    def __init__(self, adresse, token):
        self.adresse = adresse.rstrip("/")
        # Weiterleitungen nicht folgen: Der Token soll nur an die eingetragene Adresse gehen
        self._netz = httpx.Client(headers={"Authorization": f"Bearer {token}", "Accept": "application/json"}, timeout=60, follow_redirects=False)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self._netz.close()

    def anfrage(self, methode, pfad, **inhalt):
        try:
            antwort = self._netz.request(methode, f"{self.adresse}/{pfad}", **inhalt)
        except (httpx.HTTPError, httpx.InvalidURL) as e:
            raise TandoorFehler(f"Tandoor ist unter {self.adresse} nicht erreichbar ({e})")
        code = antwort.status_code
        if 300 <= code < 400:
            raise TandoorFehler(f"Die Adresse von Tandoor leitet weiter nach {antwort.headers.get('location', 'unbekannt')}. "
                                "Trag in TANDOOR_URL die endgültige Adresse ein. An einer eigenen Anmeldeseite davor kommt die App nicht vorbei.")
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
        raise TandoorFehler("Unter TANDOOR_URL antwortet kein Tandoor. Trag nur die Startadresse ein, ohne den Teil dahinter.")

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
        buecher, nummer = [], 1
        while True:
            seite = self.lesen(f"api/recipe-book/?order_field=id&page_size=200&page={nummer}")
            buecher += [{"id": b["id"], "name": b["name"]} for b in seite["results"] if b["created_by"]["id"] == ich]
            if not seite.get("next"):
                return sorted(buecher, key=lambda b: b["name"].casefold())
            nummer += 1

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

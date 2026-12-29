"""Liest die Aufträge der Reihe nach im Hintergrund. Ist LM Studio nicht erreichbar, warten sie, bis der Rechner wieder läuft."""
import base64
import sys
import threading
import traceback
import uuid

import bilder
import modell
import quellen
from tandoor import Tandoor, TandoorFehler

WARTEN = 30             # Sekunden bis zum nächsten Versuch, wenn LM Studio nicht erreichbar ist
ENTLADEN_NACH = 300     # so lange bleibt das Modell nach dem letzten Rezept im Speicher


class Arbeiter(threading.Thread):
    def __init__(self, speicher, konfig, push):
        super().__init__(daemon=True, name="arbeiter")
        self.speicher, self.konfig, self.push = speicher, konfig, push
        self.modell_frei = threading.Lock()     # hält, wer das Modell gerade fragt, sonst würde es ihm mittendrin entladen
        self._signal, self._ende = threading.Event(), False

    def wecken(self):
        self._signal.set()

    def beenden(self):
        self._ende = True
        self._signal.set()

    def run(self):
        while not self._ende:
            self._signal.clear()
            try:
                auftrag = self.speicher.naechster()
                with self.modell_frei:
                    pause = self.bearbeiten(auftrag) if auftrag else ENTLADEN_NACH
            except Exception:       # der Hintergrund darf nicht stehen bleiben
                traceback.print_exc()
                pause = WARTEN
            if pause and not self._ende and not self._signal.wait(pause) and not auftrag:
                with self.modell_frei:
                    modell.aufraeumen(self.konfig.lmstudio)
        modell.aufraeumen(self.konfig.lmstudio)

    def modellfehler(self):
        """Warum LM Studio gerade nicht hilft, sonst ein leerer Text."""
        try:
            modell.modelle(self.konfig.lmstudio)
            return ""
        except modell.ModellFehler as e:
            return str(e)

    def modell(self):
        """Das eingestellte Modell, sonst das geladene."""
        try:
            return self.speicher.einstellung("modell") or modell.aussuchen(self.konfig.lmstudio)
        except modell.ModellFehler as e:
            raise modell.RezeptFehler(str(e).replace("mit --modell und einem von diesen Namen", "in den Einstellungen. Zur Wahl stehen"))

    def bearbeiten(self, auftrag):
        """Gibt zurück, wie lange bis zum nächsten Auftrag zu warten ist."""
        kennung = auftrag["id"]
        fehler = self.modellfehler()
        if fehler:
            self.speicher.setzen(kennung, meldung=f"Wartet auf LM Studio. {fehler}")
            return WARTEN
        self.speicher.setzen(kennung, stand="laeuft", meldung="Wird gelesen")
        try:
            ergebnisse = self.lesen(auftrag)
        except modell.RezeptFehler as e:
            fehler = self.modellfehler()
            if fehler:      # mittendrin ausgegangen: später noch einmal
                self.speicher.setzen(kennung, stand="wartet", meldung=f"Wartet auf LM Studio. {fehler}")
                return WARTEN
            self.gescheitert(auftrag, str(e))
            return 0
        except Exception as e:
            traceback.print_exc()
            self.gescheitert(auftrag, f"Unerwarteter Fehler: {type(e).__name__}: {e}")
            return 0
        if not self.speicher.pfad(kennung).is_dir():        # inzwischen gelöscht
            return 0
        rezepte = []
        for ergebnis in ergebnisse:
            foto, eintrag = ergebnis.pop("photo"), {**ergebnis, "id": uuid.uuid4().hex, "bild": 0, "versand": None,
                                                    "kochbuch": auftrag["optionen"].get("kochbuch"), "schon_da": self.schon_da(ergebnis["recipe"]["name"])}
            if foto:
                self.speicher.bild(kennung, eintrag["id"]).write_bytes(foto)
                eintrag["bild"] = 1
            for nummer, stelle in enumerate(eintrag.get("stellen", ())):      # als Dateien, in der Datenbank bremsten sie jede Abfrage der Liste
                self.speicher.ausschnitt(kennung, eintrag["id"], nummer).write_bytes(base64.b64decode(stelle.pop("bild")))
                stelle["nummer"] = nummer
            rezepte.append(eintrag)
        self.speicher.setzen(kennung, stand="fertig", meldung="", rezepte=rezepte)
        namen = ", ".join(r["recipe"]["name"] for r in rezepte)
        doppelt = " Etwas Ähnliches gibt es schon in Tandoor." if any(r["schon_da"] for r in rezepte) else ""
        self.push.senden("Rezept ist fertig" if len(rezepte) == 1 else f"{len(rezepte)} Rezepte sind fertig", namen + "." + doppelt,
                         f"/#/rezept/{kennung}/{rezepte[0]['id']}" if len(rezepte) == 1 else "/")
        return 0

    def gescheitert(self, auftrag, grund):
        """War es ein zweiter Versuch mit einem anderen Modell, bleibt die bisherige Fassung."""
        optionen = dict(auftrag["optionen"])
        vorher = optionen.pop("vorher", None)
        if vorher:
            optionen.pop("modell", None)
            self.speicher.setzen(auftrag["id"], stand="fertig", rezepte=vorher, optionen=optionen, meldung=f"Neu lesen hat nicht geklappt: {grund}")
        else:
            self.speicher.setzen(auftrag["id"], stand="fehler", meldung=grund)
        self.push.senden("Rezept nicht gelesen", f"{auftrag['titel']}: {grund}")

    def schon_da(self, name):
        """Gibt es in Tandoor schon etwas mit diesem Namen? Ohne Verbindung gilt das als nein, die Ansicht des Rezepts sieht noch einmal nach."""
        if not (self.konfig.tandoor_url and self.konfig.tandoor_token):
            return False
        try:
            with Tandoor(self.konfig.tandoor_url, self.konfig.tandoor_token) as tandoor:
                return bool(tandoor.vorhandene(name, 1))
        except TandoorFehler as e:
            print(f"Suche in Tandoor: {e}", file=sys.stderr, flush=True)
            return False

    def lesen(self, auftrag):
        kennung, ordner = auftrag["id"], self.speicher.pfad(auftrag["id"])

        def melden(text, anteil=None):      # wie viele MB geladen sind, steht auch im Text
            self.speicher.setzen(kennung, meldung=text)

        name = auftrag["optionen"].get("modell") or self.modell()
        daten = self.konfig.daten
        optionen = quellen.Optionen(modell=name, lmstudio=self.konfig.lmstudio, seiten=auftrag["optionen"].get("seiten"), ablage=daten,
                                    whisper=self.konfig.whisper, cookies=daten / "cookies.txt", max_minuten=self.konfig.max_minuten,
                                    aktualisieren=self.konfig.ytdlp_aktualisieren)
        ergebnisse = quellen.auswerten(auftrag["link"] or [ordner / d for d in auftrag["dateien"]], optionen, melden)
        if self.speicher.einstellung("bildersuche", False):
            self.bilder_suchen(ergebnisse, optionen, melden)
        return ergebnisse

    def bilder_suchen(self, ergebnisse, optionen, melden):
        gebremst = {}
        for ergebnis in (e for e in ergebnisse if not e["photo"]):
            melden("Bild wird im Netz gesucht")
            try:
                foto, quelle = bilder.web_image(ergebnis["recipe"]["name"], optionen.modell, optionen.lmstudio, True, gebremst)
            except (bilder.OhneNetz, bilder.QuelleFehler, modell.ModellFehler) as e:
                print(f"Bildersuche: {e}", file=sys.stderr, flush=True)
                continue
            if foto:
                ergebnis["photo"], ergebnis["photo_source"] = foto, quelle

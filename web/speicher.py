"""Bewahrt Aufträge, Rezepte und Einstellungen auf: eine SQLite-Datei, dazu je Auftrag ein Ordner mit Originalen und Bildern."""
import json
import secrets
import shutil
import sqlite3
import threading
import time
import uuid

FELDER = ("dateien", "optionen", "rezepte")      # liegen als JSON in der Datenbank


class Speicher:
    def __init__(self, ordner):
        self.ordner = ordner
        (ordner / "auftraege").mkdir(parents=True, exist_ok=True)
        self._sperre = threading.RLock()
        self._db = sqlite3.connect(ordner / "rezepte.db", check_same_thread=False)
        self._db.row_factory = sqlite3.Row
        with self._sperre, self._db:
            self._db.execute("""CREATE TABLE IF NOT EXISTS auftraege (id TEXT PRIMARY KEY, erstellt REAL NOT NULL, titel TEXT NOT NULL,
                link TEXT, dateien TEXT NOT NULL, optionen TEXT NOT NULL, stand TEXT NOT NULL, meldung TEXT NOT NULL, rezepte TEXT NOT NULL)""")
            self._db.execute("CREATE TABLE IF NOT EXISTS einstellungen (name TEXT PRIMARY KEY, wert TEXT NOT NULL)")
            # Was beim letzten Mal nicht fertig wurde, kommt noch einmal dran
            self._db.execute("UPDATE auftraege SET stand = 'wartet', meldung = '' WHERE stand = 'laeuft'")

    def schliessen(self):
        with self._sperre:
            self._db.close()

    # --- Einstellungen

    def einstellung(self, name, sonst=None):
        with self._sperre:
            zeile = self._db.execute("SELECT wert FROM einstellungen WHERE name = ?", (name,)).fetchone()
        return json.loads(zeile["wert"]) if zeile else sonst

    def einstellen(self, name, wert):
        with self._sperre, self._db:
            self._db.execute("INSERT OR REPLACE INTO einstellungen VALUES (?, ?)", (name, json.dumps(wert)))

    def geheimnis(self, name, neu=False):
        """Ein zufälliger Schlüssel, der beim ersten Gebrauch entsteht."""
        with self._sperre:
            wert = self.einstellung(name)
            if neu or not wert:
                wert = secrets.token_urlsafe(32)
                self.einstellen(name, wert)
            return wert

    # --- Aufträge

    def pfad(self, auftrag):
        return self.ordner / "auftraege" / auftrag

    def bild(self, auftrag, rezept):
        return self.pfad(auftrag) / f"{rezept}.jpg"

    def ausschnitt(self, auftrag, rezept, nummer):
        return self.pfad(auftrag) / f"{rezept}-{int(nummer)}.jpg"

    def anlegen(self, titel, link=None, dateien=(), optionen=None, kennung=None):
        kennung = kennung or uuid.uuid4().hex
        self.pfad(kennung).mkdir(exist_ok=True)
        with self._sperre, self._db:
            self._db.execute("INSERT INTO auftraege VALUES (?, ?, ?, ?, ?, ?, 'wartet', '', '[]')",
                             (kennung, time.time(), titel, link, json.dumps(list(dateien)), json.dumps(optionen or {})))
        return kennung

    @staticmethod
    def _lesen(zeile):
        return zeile and {k: json.loads(zeile[k]) if k in FELDER else zeile[k] for k in zeile.keys()}

    def auftrag(self, kennung):
        with self._sperre:
            return self._lesen(self._db.execute("SELECT * FROM auftraege WHERE id = ?", (kennung,)).fetchone())

    def auftraege(self):
        with self._sperre:
            return [self._lesen(z) for z in self._db.execute("SELECT * FROM auftraege ORDER BY erstellt DESC")]

    def naechster(self):
        with self._sperre:
            return self._lesen(self._db.execute("SELECT * FROM auftraege WHERE stand = 'wartet' ORDER BY erstellt LIMIT 1").fetchone())

    def mit_link(self, link):
        with self._sperre:
            return self._lesen(self._db.execute("SELECT * FROM auftraege WHERE link = ?", (link,)).fetchone())

    def setzen(self, kennung, **werte):
        """Ändert Felder. Falsch, wenn es den Auftrag nicht mehr gibt."""
        felder = ", ".join(f"{name} = ?" for name in werte)
        inhalt = [json.dumps(w, ensure_ascii=False) if name in FELDER else w for name, w in werte.items()]
        with self._sperre, self._db:
            return self._db.execute(f"UPDATE auftraege SET {felder} WHERE id = ?", (*inhalt, kennung)).rowcount > 0

    def loeschen(self, kennung):
        with self._sperre, self._db:
            gab_es = self._db.execute("DELETE FROM auftraege WHERE id = ?", (kennung,)).rowcount > 0
        if gab_es:
            shutil.rmtree(self.pfad(kennung), ignore_errors=True)
        return gab_es

    def rezept_aendern(self, auftrag, rezept, **werte):
        """Ändert Felder eines Rezepts und gibt es zurück, None, wenn es das nicht mehr gibt."""
        with self._sperre:
            stand = self.auftrag(auftrag)
            eintrag = next((e for e in stand["rezepte"] if e["id"] == rezept), None) if stand else None
            if eintrag is None:
                return None
            eintrag.update(werte)
            self.setzen(auftrag, rezepte=stand["rezepte"])
            return eintrag

"""Was länger dauert als eine Anfrage, läuft hier im Hintergrund. Die Oberfläche fragt nach, wie weit es ist."""
import traceback
import uuid
from concurrent.futures import ThreadPoolExecutor

from modell import RezeptFehler

GEMERKT = 20


class Aufgaben:
    def __init__(self):
        self._laeufer = ThreadPoolExecutor(1, thread_name_prefix="aufgabe")
        self._stand = {}

    def starten(self, arbeit):
        """arbeit(melden) läuft im Hintergrund, eine nach der anderen. Gibt die Kennung zum Nachfragen zurück."""
        kennung = uuid.uuid4().hex
        for alt in [k for k, s in self._stand.items() if s["fertig"]][:-GEMERKT]:
            del self._stand[alt]
        self._stand[kennung] = {"fertig": False, "meldung": "Wartet", "fehler": "", "ergebnis": None}
        self._laeufer.submit(self._ausfuehren, self._stand[kennung], arbeit)
        return kennung

    def stand(self, kennung):
        return self._stand.get(kennung)

    def beenden(self):
        self._laeufer.shutdown(wait=False, cancel_futures=True)

    @staticmethod
    def _ausfuehren(stand, arbeit):
        try:
            stand["ergebnis"] = arbeit(lambda text: stand.update(meldung=text))
        except RezeptFehler as e:
            stand["fehler"] = str(e)
        except Exception as e:      # die Oberfläche soll auch unerwartete Fehler anzeigen
            traceback.print_exc()
            stand["fehler"] = f"Unerwarteter Fehler: {type(e).__name__}: {e}"
        stand["fertig"] = True

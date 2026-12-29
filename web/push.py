"""Benachrichtigungen aufs Handy (Web Push). Der Inhalt ist bis zum Handy verschlüsselt, zustellen tun ihn Google, Apple oder Mozilla."""
import json
import sys

import requests
from cryptography.hazmat.primitives import serialization
from py_vapid import Vapid, b64urlencode
from pywebpush import WebPushException, webpush

# Pflichtangabe des Verfahrens. Eine erfundene Adresse, damit keine Daten des Nutzers bei den Zustellern landen
KONTAKT = "mailto:rezept2tandoor@example.org"
AUFHEBEN = 24 * 3600        # so lange versucht der Zusteller, ein ausgeschaltetes Handy zu erreichen


class Push:
    def __init__(self, speicher):
        self.speicher = speicher

    def _schluessel(self):
        gemerkt = self.speicher.einstellung("push_schluessel")
        if gemerkt:
            return Vapid.from_pem(gemerkt.encode())
        neu = Vapid()
        neu.generate_keys()
        self.speicher.einstellen("push_schluessel", neu.private_pem().decode())
        return neu

    def oeffentlicher_schluessel(self):
        return b64urlencode(self._schluessel().public_key.public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint))

    def anmelden(self, abo):
        self.speicher.einstellen("push_abos", [a for a in self._abos() if a["endpoint"] != abo["endpoint"]] + [abo])

    def abmelden(self, endpoint):
        self.speicher.einstellen("push_abos", [a for a in self._abos() if a["endpoint"] != endpoint])

    def senden(self, titel, text, ziel="/"):
        """Schickt an alle angemeldeten Geräte. Klappt es nicht, steht es nur im Protokoll: Das Lesen hängt nicht davon ab."""
        for abo in self._abos():
            try:
                webpush(abo, json.dumps({"titel": titel, "text": text, "ziel": ziel}), vapid_private_key=self._schluessel(),
                        vapid_claims={"sub": KONTAKT}, ttl=AUFHEBEN, timeout=10)
            except WebPushException as e:
                if e.response is not None and e.response.status_code in (404, 410):     # auf dem Handy abgeschaltet
                    self.abmelden(abo["endpoint"])
                else:
                    print(f"Benachrichtigung: {e}", file=sys.stderr, flush=True)
            except (requests.RequestException, ValueError) as e:
                print(f"Benachrichtigung: {e}", file=sys.stderr, flush=True)

    def _abos(self):
        return self.speicher.einstellung("push_abos", [])

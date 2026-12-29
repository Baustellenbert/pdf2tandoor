"""Holt Bilder und Seiten aus dem Netz, mit Rücksicht auf die Quellen und nie aus dem eigenen Netz.

Mit hinaus geht nur der allgemeine Programmname im User-Agent.
"""
import http.client
import ipaddress
import json
import socket
import time
import urllib.error
import urllib.parse
import urllib.request

PROGRAMM = "Rezept2Tandoor"
VERSION = "1.6"
REPO = "https://github.com/Baustellenbert/pdf2tandoor"
USER_AGENT = f"{PROGRAMM}/{VERSION} (+{REPO})"


class OhneNetz(Exception):
    """Keine Verbindung zur Quelle."""


class QuelleFehler(Exception):
    """Die Quelle antwortet nicht brauchbar. code ist der HTTP-Status, falls es einen gab."""

    def __init__(self, text, code=0):
        super().__init__(text)
        self.code = code


class _Umleitung(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        check_address(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


_OPENER = urllib.request.build_opener(_Umleitung)
_LAST = {}      # Host -> Zeitpunkt der letzten Anfrage
_SPACING = {"commons.wikimedia.org": 1.2, "upload.wikimedia.org": 0.5, "api.openverse.org": 1.0}


def check_address(url):
    """Nur https und nur öffentliche Adressen, damit eine Quelle das Programm nicht ins eigene Netz lenken kann."""
    parts = urllib.parse.urlsplit(url)
    if parts.scheme != "https" or not parts.hostname:
        raise QuelleFehler("Diese Adresse ist nicht über https erreichbar")
    try:
        infos = socket.getaddrinfo(parts.hostname, parts.port or 443, type=socket.SOCK_STREAM)
    except socket.gaierror as e:
        raise OhneNetz(str(e))
    if any(not ipaddress.ip_address(info[4][0]).is_global for info in infos):
        raise QuelleFehler("Diese Adresse zeigt ins lokale Netz")


def fetch(url, limit=2_000_000, tries=3, headers=None, post=None):
    """Lädt eine Adresse seriell und mit Pausen, wartet bei 429 und 503 und gibt die Bytes zurück."""
    host = urllib.parse.urlsplit(url).hostname or ""
    for attempt in range(tries):
        check_address(url)
        pause = _SPACING.get(host, 1.0) - (time.monotonic() - _LAST.get(host, 0))
        if pause > 0:
            time.sleep(pause)
        _LAST[host] = time.monotonic()
        request = urllib.request.Request(url, data=post, headers={"User-Agent": USER_AGENT, "Accept-Encoding": "identity", **(headers or {})})
        try:
            with _OPENER.open(request, timeout=30) as response:
                data = response.read(limit + 1)
        except urllib.error.HTTPError as e:
            if e.code in (429, 500, 502, 503, 504) and attempt < tries - 1:
                try:
                    wait = int(e.headers.get("Retry-After", ""))
                except ValueError:
                    wait = 5 * 2 ** attempt
                time.sleep(min(max(wait, 2), 60))
                continue
            raise QuelleFehler(f"{host} antwortet mit {e.code}", e.code)
        except (OSError, http.client.HTTPException) as e:       # auch mitten im Laden abgebrochen
            if attempt == tries - 1:
                raise OhneNetz(str(getattr(e, "reason", e)))
            time.sleep(2)
            continue
        if len(data) > limit:
            raise QuelleFehler("Die Datei ist zu groß")
        return data


def fetch_json(url, headers=None):
    for attempt in range(4):
        try:
            data = json.loads(fetch(url, headers=headers))
        except json.JSONDecodeError:
            raise QuelleFehler("Die Quelle antwortet nicht verständlich")
        error = data.get("error", {}) if isinstance(data, dict) else {}
        if error and attempt < 3:      # Commons meldet bei Last "cirrussearch-too-busy-error", mit Pause klappt es
            time.sleep(4 * (attempt + 1))
            continue
        if error:
            raise QuelleFehler(f"Die Suche ist gerade nicht erreichbar ({error.get('code', 'Fehler')})")
        return data

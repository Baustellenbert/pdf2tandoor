"""Findet in geteilten Texten Links zu Kochvideos und Rezeptseiten und nimmt Anhängsel zum Nachverfolgen weg."""
import ipaddress
import re
import urllib.parse

PLATTFORMEN = {"youtube.com": "YouTube", "youtu.be": "YouTube", "instagram.com": "Instagram", "tiktok.com": "TikTok",
               "facebook.com": "Facebook", "fb.watch": "Facebook"}
VIDEO_ANGABEN = {"v", "story_fbid", "id", "fbid"}       # ohne sie zeigt der Link nicht mehr auf das Video
VERFOLGER = re.compile(r"(?i)utm_.*|fbclid|gclid|igsh|si|ref|mc_.id")


def alle(text):
    """Alle brauchbaren Links in der Reihenfolge des Textes, jeder einmal."""
    gefunden = (_saeubern(fund.rstrip(".,;:!?)…")) for fund in re.findall(r"https?://[^\s<>\"']+", text or ""))
    return list(dict.fromkeys(link for link in gefunden if link))


def finden(text):
    """Der erste Link zu einem Video, sonst der erste zu einer Webseite, sonst None."""
    gefunden = alle(text)
    return next((link for link in gefunden if plattform(link)), gefunden[0] if gefunden else None)


def liste(text):
    """Alle Links einer eingefügten Liste. Aus einer Zeile mit Text drumherum, wie Apps sie teilen, zählt nur der beste."""
    gefunden = []
    for zeile in (text or "").splitlines():
        rest = re.sub(r"https?://\S+|[\s,;]+", "", zeile)
        gefunden += [finden(zeile)] if rest else alle(zeile)
    return list(dict.fromkeys(link for link in gefunden if link))


def plattform(link):
    """Name der Videoplattform, None bei jeder anderen Seite."""
    name = host(link)
    return next((plattform for ende, plattform in PLATTFORMEN.items() if name == ende or name.endswith("." + ende)), None)


def host(link):
    return urllib.parse.urlsplit(link).hostname or ""


def quelle(link):
    """So heißt der Link in der Liste, bis der Name des Rezepts feststeht."""
    name = plattform(link)
    return f"Video von {name}" if name else f"Rezept von {host(link).removeprefix('www.')}"


def _saeubern(fund):
    try:
        teile = urllib.parse.urlsplit(fund)
        name, eigen = (teile.hostname or "").lower(), teile.username is None and teile.port in (None, 80, 443)
    except ValueError:
        return None
    if not eigen or not teile.path.strip("/") or not _oeffentlich(name):
        return None
    ist_video = plattform(f"https://{name}/")
    angaben = [(k, v) for k, v in urllib.parse.parse_qsl(teile.query) if (k in VIDEO_ANGABEN if ist_video else not VERFOLGER.fullmatch(k))]
    return urllib.parse.urlunsplit(("https", name, teile.path, urllib.parse.urlencode(angaben), ""))


def _oeffentlich(name):
    """Sortiert Adressen im eigenen Netz früh aus. Verlässlich prüft das netz.py beim Abruf."""
    try:
        ipaddress.ip_address(name)
        return False
    except ValueError:
        return "." in name and not name.endswith((".local", ".internal", ".box", ".lan"))

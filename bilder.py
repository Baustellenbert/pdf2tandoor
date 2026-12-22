"""Bilder für Rezepte: Foto aus der Vorlage ausschneiden oder zum Gericht im Netz suchen.

Reihenfolge: 1. ein Foto des Gerichts in der Vorlage (PDF, Scan, Handyfoto einer Kochbuchseite),
2. sonst ein frei lizenziertes Foto von Wikimedia Commons oder Openverse.
Das lokale Modell prüft jedes Bild, bevor es genommen wird. Lieber kein Bild als ein falsches.

Nach außen gehen bei der Suche nur Suchbegriffe, die sich aus dem Namen des Gerichts ergeben,
dazu der allgemeine Programmname im User-Agent. Nie Rezepttext, Zutaten, Adresse, Token oder Namen des Nutzers.
"""
import base64
import html
import http.client
import io
import ipaddress
import json
import re
import socket
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import pillow_heif
import pypdfium2 as pdfium
import pypdfium2.raw as pdfium_c
from PIL import Image, ImageFilter, ImageOps

pillow_heif.register_heif_opener()

PROGRAMM = "Rezept2Tandoor"
VERSION = "1.4"
REPO = "https://github.com/Baustellenbert/pdf2tandoor"
USER_AGENT = f"{PROGRAMM}/{VERSION} (+{REPO})"

# Kontextfenster für alle Aufrufe des Modells. Überall gleich, weil Ollama das Modell neu lädt, sobald es sich ändert.
KONTEXT = 16384

MAX_SEITE = 1600           # längste Seite des gespeicherten Bildes
MIN_SEITE = 500            # kleinere Fotos aus dem Netz sind zu grob für die Rezeptkarte
MAX_DOWNLOAD = 15_000_000  # Bytes
MAX_PRUEFUNGEN = 8         # so viele Bilder aus dem Netz sieht sich das Modell je Rezept an
MAX_BEGRIFFE = 3
MAX_AUSFAELLE = 3          # so viele Bilder einer Quelle dürfen nicht laden, dann ist die nächste dran

# Lizenzen, die Nutzung samt Namensnennung erlauben. Keine NC (nichtkommerziell) und keine ND (keine Bearbeitung).
ERLAUBT = {"cc0", "pdm", "by", "by-sa"}


class OhneNetz(Exception):
    """Keine Verbindung zur Bildquelle."""


class QuelleFehler(Exception):
    """Die Bildquelle antwortet nicht brauchbar. code ist der HTTP-Status, falls es einen gab."""

    def __init__(self, text, code=0):
        super().__init__(text)
        self.code = code


class ModellFehler(Exception):
    """Ollama antwortet nicht oder nicht brauchbar."""


# --- Foto in einer Vorlage finden ---------------------------------------------

def encode_jpeg(picture, quality=88):
    buffer = io.BytesIO()
    picture.convert("RGB").save(buffer, "JPEG", quality=quality)
    return buffer.getvalue()


def shrink(picture, limit=MAX_SEITE):
    picture = picture.convert("RGB")
    picture.thumbnail((limit, limit), Image.LANCZOS)
    return picture


def paper_to_white(small):
    """Gleicht die Farbe des Papiers auf helles Weiß ab, damit Lampenlicht, Schatten und dunkle Aufnahmen nicht stören.

    Papier ist die häufigste Farbe unter den hellen, wenig gefärbten Punkten. Gibt es keine, bleibt das Bild, wie es ist.
    """
    raw = small.tobytes()
    pixels = list(zip(raw[::3], raw[1::3], raw[2::3]))
    light = sorted(max(p) for p in pixels)[int(len(pixels) * 0.97)]
    counts = {}
    for p in pixels:
        if max(p) >= max(60, 0.6 * light) and min(p) >= 0.45 * max(p):
            key = tuple(v // 12 for v in p)
            counts.setdefault(key, []).append(p)
    if not counts:
        return small
    common = max(counts.values(), key=len)
    paper = [sorted(p[i] for p in common)[len(common) // 2] for i in range(3)]
    return Image.merge("RGB", [channel.point(lambda v, k=235 / max(1, level): min(255, round(v * k)))
                               for channel, level in zip(small.split(), paper)])


def photo_regions(page):
    """Rechtecke (links, oben, rechts, unten) auf einer Seite, die wie ein Foto aussehen, das größte zuerst.

    Text ist auf weißem Papier dünn gedruckt, ein Foto füllt dagegen Flächen mit Farbe und Struktur.
    Gesucht wird deshalb nach zusammenhängenden Flächen, in denen kaum Papierweiß vorkommt.
    Ränder, Buchrücken, Finger und große Umrissbuchstaben fallen durch die Mindestgröße und die Füllung heraus.
    """
    width = 480
    small = page.convert("RGB")
    small = paper_to_white(small.resize((width, max(1, round(width * page.height / page.width))), Image.BOX))
    w, h = small.size
    hsv = small.convert("HSV")
    sat, val = hsv.getchannel(1), hsv.getchannel(2)
    # Papier: hell und kaum gefärbt. Als hell gilt, was nahe am hellsten häufigen Wert liegt (Fotos von Seiten sind grau).
    histogram = val.histogram()
    total, running, paper_value = w * h, 0, 255
    for value in range(255, -1, -1):
        running += histogram[value]
        if running > 0.15 * total:
            paper_value = value
            break
    bright = max(150, paper_value - 28)
    paper = Image.merge("L", [val.point(lambda v: 255 if v >= bright else 0)]).copy()
    colorless = sat.point(lambda s: 255 if s < 40 else 0)
    paper = Image.composite(paper, Image.new("L", (w, h), 0), colorless)
    # Fläche je Zelle: Anteil Nicht-Papier
    cell = 6
    gw, gh = w // cell, h // cell
    ink = ImageOps.invert(paper).resize((gw, gh), Image.BOX)
    edges = small.convert("L").filter(ImageFilter.FIND_EDGES).resize((gw, gh), Image.BOX)
    color = sat.resize((gw, gh), Image.BOX)
    dense = [[ink.getpixel((x, y)) > 150 and (edges.getpixel((x, y)) > 4 or color.getpixel((x, y)) > 60)
              for x in range(gw)] for y in range(gh)]
    dense = fill_holes(fill_gaps(dense))
    found = []
    seen = [[False] * gw for _ in range(gh)]
    for y in range(gh):
        for x in range(gw):
            if not dense[y][x] or seen[y][x]:
                continue
            cells, stack = [], [(x, y)]
            seen[y][x] = True
            while stack:
                cx, cy = stack.pop()
                cells.append((cx, cy))
                for nx, ny in ((cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)):
                    if 0 <= nx < gw and 0 <= ny < gh and dense[ny][nx] and not seen[ny][nx]:
                        seen[ny][nx] = True
                        stack.append((nx, ny))
            xs, ys = [c[0] for c in cells], [c[1] for c in cells]
            left, right, top, bottom = min(xs), max(xs) + 1, min(ys), max(ys) + 1
            box_w, box_h = right - left, bottom - top
            fill = len(cells) / (box_w * box_h)
            # mindestens 7 % der Seitenbreite und 5 % der Seitenhöhe, nicht hauchdünn, etwa zur Hälfte gefüllt
            # (helle Stellen wie ein weißer Teller zählen nicht als Foto)
            if box_w < 0.07 * gw or box_h < 0.05 * gh or fill < 0.5 or not 0.25 < box_w / box_h < 4:
                continue
            if box_w * box_h < 0.015 * gw * gh:
                continue
            # Nur ein Streifen am Seitenrand ist eher Buchrücken oder Finger als ein Foto
            if (left == 0 or right == gw) and box_w < 0.2 * gw:
                continue
            if (top == 0 or bottom == gh) and box_h < 0.15 * gh:
                continue
            found.append((box_w * box_h, (left * cell / w, top * cell / h, right * cell / w, bottom * cell / h)))
    return [box for _, box in sorted(found, reverse=True)]


def fill_gaps(grid):
    """Schließt kleine Lücken, etwa helle Stellen im Foto, damit das Foto eine Fläche bleibt."""
    h, w = len(grid), len(grid[0])
    result = [row[:] for row in grid]
    for y in range(h):
        for x in range(w):
            if grid[y][x]:
                continue
            around = sum(grid[ny][nx] for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1))
                         if 0 <= nx < w and 0 <= ny < h)
            if around >= 3:
                result[y][x] = True
    return result


def fill_holes(grid):
    """Füllt Flächen, die ganz von Foto umgeben sind, etwa den weißen Teller auf einem Foto."""
    h, w = len(grid), len(grid[0])
    outside = [[False] * w for _ in range(h)]
    stack = [(x, y) for x in range(w) for y in (0, h - 1)] + [(x, y) for y in range(h) for x in (0, w - 1)]
    while stack:
        x, y = stack.pop()
        if not (0 <= x < w and 0 <= y < h) or outside[y][x] or grid[y][x]:
            continue
        outside[y][x] = True
        stack += [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]
    return [[grid[y][x] or not outside[y][x] for x in range(w)] for y in range(h)]


# --- Modell mit Bildern -------------------------------------------------------

def ask_vision(prompt, pictures, schema, model, host):
    """Fragt das Modell zu Bildern. Gibt die Antwort passend zum Schema zurück."""
    images = [base64.b64encode(encode_jpeg(shrink(p, 896), 85)).decode() for p in pictures]
    request = urllib.request.Request(
        f"{host.rstrip('/')}/api/chat",
        data=json.dumps({
            "model": model,
            "messages": [{"role": "user", "content": prompt, "images": images}],
            "format": schema,
            "stream": False,
            "think": False,
            "options": {"temperature": 0, "num_ctx": KONTEXT, "num_predict": 600},
        }).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=1800) as response:
            answer = json.load(response)
        content = json.loads(answer["message"]["content"])
        return {key: content[key] for key in schema["required"]}
    except urllib.error.HTTPError as e:
        raise ModellFehler(f"Ollama meldet: {e.read().decode(errors='replace')[:200]}")
    except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
        raise ModellFehler(f"Ollama ist unter {host} nicht erreichbar ({e})")
    except (KeyError, TypeError, json.JSONDecodeError):
        raise ModellFehler("Das Modell hat keine verwertbare Antwort geliefert.")


def ask_text(prompt, schema, model, host):
    request = urllib.request.Request(
        f"{host.rstrip('/')}/api/chat",
        data=json.dumps({
            "model": model, "messages": [{"role": "user", "content": prompt}], "format": schema, "stream": False,
            "think": False, "options": {"temperature": 0, "num_ctx": KONTEXT, "num_predict": 400},
        }).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=1800) as response:
            content = json.loads(json.load(response)["message"]["content"])
        return {key: content[key] for key in schema["required"]}
    except urllib.error.HTTPError as e:
        raise ModellFehler(f"Ollama meldet: {e.read().decode(errors='replace')[:200]}")
    except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
        raise ModellFehler(f"Ollama ist unter {host} nicht erreichbar ({e})")
    except (KeyError, TypeError, json.JSONDecodeError):
        raise ModellFehler("Das Modell hat keine verwertbare Antwort geliefert.")


# --- Prüfen, ob ein Bild das Gericht zeigt ------------------------------------
#
# Zwei Schritte, weil das Modell bei einer einzigen Frage mit dem Namen im Text fast alles als passend ansah,
# sogar Werbeanzeigen: Erst beschreibt es das Bild, ohne den Namen zu kennen. Dann vergleicht ein Textaufruf
# die Beschreibung mit dem Gericht.

FOOD_PHOTO = "echtes Foto von Essen oder Trinken"
KINDS = [FOOD_PHOTO, "Werbung, Plakat oder Katalogseite", "Zeichnung, Grafik oder Schrift", "Foto von Menschen",
         "Foto von Pflanzen, Garten oder Rohzutaten", "anderes"]

SEE_SCHEMA = {"type": "object", "required": ["bild", "art", "gericht", "qualitaet"], "properties": {
    "bild": {"type": "string"}, "art": {"type": "string", "enum": KINDS}, "gericht": {"type": "string"},
    "qualitaet": {"type": "integer"}}}

SEE_PROMPT = """Sieh dir das Bild genau an und antworte ehrlich, auch wenn nichts Passendes zu sehen ist.
- bild: Beschreibe in ein bis zwei Sätzen, was zu sehen ist.
- art: Welche Art Bild ist es? Eine Werbeanzeige, ein altes Plakat, eine Katalogseite oder eine Grafik ist kein echtes Foto von Essen.
- gericht: Wenn Essen zu sehen ist: Wie heißt das Gericht, das auf dem Teller oder in der Schüssel liegt? Sonst leer.
- qualitaet: 1 bis 5. 5 ist ein scharfes, appetitliches Foto, das den ganzen Teller oder die Schüssel zeigt.
  1 ist unscharf, dunkel, stark angeschnitten oder ein leerer Teller."""

COMPARE_SCHEMA = {"type": "object", "required": ["passt"], "properties": {"passt": {"type": "string", "enum": ["ja", "nein"]}}}

COMPARE_PROMPT = """Gesucht wird ein Foto vom Gericht „{name}“.{title}
Ein Betrachter, der das nicht wusste, beschreibt das gefundene Bild so:
Beschreibung: {bild}
Art des Bildes: {art}
Erkanntes Gericht: {gericht}
Passt die Beschreibung zum Gericht „{name}“? Das Gericht darf anders angerichtet sein, als man es gewohnt ist, solange nichts dagegenspricht.
„nein“, wenn die Beschreibung ein anderes Gericht, nur eine Beilage, Zutaten, Pflanzen, Menschen oder Ähnliches nennt."""


def judge(picture, name, title, model, host):
    """Gibt (ok, Wertung 1 bis 5, Beschreibung) zurück. ok nur bei einem echten Foto, das zum Gericht passt."""
    seen = ask_vision(SEE_PROMPT, [picture], SEE_SCHEMA, model, host)
    score = min(5, max(1, seen["qualitaet"] if isinstance(seen["qualitaet"], int) else 1))
    if seen["art"] in KINDS[1:3]:       # Werbung und Grafik gehen nie. Bei den anderen Arten entscheidet der Vergleich.
        return False, score, seen["bild"]
    hint = f" Die Bilddatenbank nennt das Bild „{title}“." if title else ""
    answer = ask_text(COMPARE_PROMPT.format(name=name, title=hint, bild=seen["bild"], art=seen["art"], gericht=seen["gericht"]),
                      COMPARE_SCHEMA, model, host)
    return answer["passt"] == "ja", score, seen["bild"]


def has_dish(text):
    """Hat das Modell ein Gericht genannt? Statt leer schreibt es gern "leer", "keins" oder "nicht erkennbar"."""
    words = re.sub(r"[^\w\s]", " ", str(text).lower()).split()
    return bool(words) and words[0] not in {"leer", "kein", "keine", "keins", "keiner", "keines", "nichts", "nicht", "none", "null", "unbekannt", "na", "n"}


def judge_crop(crop, model, host):
    """Ein Ausschnitt oder eingebettetes Bild aus der Vorlage selbst: Es muss ein echtes Foto von Essen sein,
    kein Logo, keine Grafik, keine Person, keine Rohzutaten. Zum Rezept gehört es schon, weil es auf dessen Seite steht."""
    seen = ask_vision(SEE_PROMPT, [crop], SEE_SCHEMA, model, host)
    score = seen["qualitaet"] if isinstance(seen["qualitaet"], int) else 1
    # "art" ist beim Modell unzuverlässig: Ein Salatfoto gilt mal als "Foto von Menschen", ein gedrucktes Foto im
    # Kochbuch als "Katalogseite". Darum fliegen nur Grafiken wegen "art" raus, bei "Werbung" muss das Bild gut sein.
    # Entscheidend ist, ob es ein Gericht erkannt hat.
    return seen["art"] != KINDS[2] and has_dish(seen["gericht"]) and score >= (3 if seen["art"] == KINDS[1] else 2)


LOCATE_SCHEMA = {"type": "object", "required": ["foto", "box_2d"], "properties": {
    "foto": {"type": "string", "enum": ["ja", "nein"]},
    "box_2d": {"type": "array", "items": {"type": "integer"}, "minItems": 4, "maxItems": 4}}}

LOCATE_PROMPT = """Das ist eine Seite mit einem Rezept. Ist darauf ein Foto von einem fertigen Gericht oder Getränk abgebildet?
- foto: ja oder nein. Text, Linien, Zeichnungen und die Umgebung des Buches sind kein Foto.
- box_2d: der Kasten um das Foto als [y_min, x_min, y_max, x_max], Werte von 0 bis 1000. Ohne Foto [0, 0, 0, 0]."""


def locate_photo(page, model, host):
    """Lässt das Modell zeigen, wo auf der Seite das Foto ist: (links, oben, rechts, unten) von 0 bis 1, sonst None."""
    seen = ask_vision(LOCATE_PROMPT, [page], LOCATE_SCHEMA, model, host)
    top, left, bottom, right = (min(1000, max(0, v)) / 1000 for v in seen["box_2d"])
    if seen["foto"] != "ja" or right - left < 0.07 or bottom - top < 0.05:
        return None
    return left, top, right, bottom


def photo_candidates(page, shown):
    """Ausschnitte einer Seite in der Reihenfolge, in der sie geprüft werden, höchstens vier.

    shown ist die Stelle, die das Modell zeigt. Sie stimmt nur ungefähr, die Flächensuche ist genauer, schneidet aber
    helle Ränder wie ein leeres Glas ab. Darum zuerst beides zusammen, dann jedes für sich.
    """
    def size(box):
        return max(0, box[2] - box[0]) * max(0, box[3] - box[1])

    regions = photo_regions(page)
    found = []
    if shown:
        joined = shown
        for box in regions:
            common = (max(box[0], shown[0]), max(box[1], shown[1]), min(box[2], shown[2]), min(box[3], shown[3]))
            # nur Flächen, die zum größten Teil an der gezeigten Stelle liegen, nicht die ganze Seite oder der Tisch
            if size(common) > 0.5 * size(box):
                joined = (min(joined[0], box[0]), min(joined[1], box[1]), max(joined[2], box[2]), max(joined[3], box[3]))
        rand = 0.025      # etwas Luft, sonst fehlt leicht der Rand von Glas oder Teller
        found = [(max(0, joined[0] - rand), max(0, joined[1] - rand), min(1, joined[2] + rand), min(1, joined[3] + rand)), shown]
    # Fast die ganze Seite ist kein Foto auf der Seite. Ist sie selbst das Foto, hat das Modell sie schon gezeigt.
    return list(dict.fromkeys(found + [box for box in regions if size(box) < 0.8][:2]))


def judge_web(picture, name, title, model, host):
    ok, score, description = judge(picture, name, title, model, host)
    return ok and score >= 3, score, description


# --- Foto in der Vorlage ------------------------------------------------------

def embedded_photos(pdf, pages):
    """Eingebettete Bilder der Seiten, das größte zuerst, ohne Scans ganzer Seiten und Kleinkram wie Logos."""
    found = []
    for number in pages:
        page = pdf[number - 1]
        width, height = page.get_size()
        for item in page.get_objects(filter=[pdfium_c.FPDF_PAGEOBJ_IMAGE]):
            left, bottom, right, top = item.get_bounds()
            area = (right - left) * (top - bottom)
            if area <= 0.02 * width * height or area > 0.85 * width * height:
                continue
            found.append((area, number, item))
    for area, number, item in sorted(found, key=lambda f: -f[0]):
        try:
            picture = item.get_bitmap(render=True).to_pil()
        except pdfium.PdfiumError:
            continue
        if min(picture.size) >= 200:
            yield picture


def page_pictures(pdf, paths, pages):
    """Die Seiten als Bilder: bei PDFs frisch gerendert, bei Fotos und Scans die Dateien."""
    if pdf is not None:
        for number in pages:
            page = pdf[number - 1]
            yield page.render(scale=2400 / max(page.get_size())).to_pil().convert("RGB")
    else:
        for path in paths:
            try:
                with Image.open(path) as source:
                    picture = ImageOps.exif_transpose(source).convert("RGB")
            except (OSError, Image.DecompressionBombError):
                continue
            picture.thumbnail((3000, 3000))
            yield picture


def original_photo(pdf, paths, pages, name, model, host):
    """Foto des Gerichts aus der Vorlage als JPEG, sonst None.

    Erst eingebettete Bilder eines PDFs, dann ein Ausschnitt der Seite: Das Modell zeigt, wo das Foto ist.
    Das Modell sieht jeden Kandidaten, damit weder ein Logo noch ein Finger noch ein anderes Gericht durchgeht.
    Gelingt das Modell nicht (Ollama weg), gibt es kein Bild statt eines ungeprüften.
    """
    candidates = embedded_photos(pdf, pages) if pdf is not None else iter(())
    tried = 0
    try:
        for picture in candidates:
            tried += 1
            if tried > 3:
                break
            if judge_crop(shrink(picture, 1200), model, host):
                return encode_jpeg(shrink(picture))
        for page in page_pictures(pdf, paths, pages):
            for left, top, right, bottom in photo_candidates(page, locate_photo(page, model, host)):
                crop = page.crop((round(left * page.width), round(top * page.height),
                                  round(right * page.width), round(bottom * page.height)))
                if judge_crop(shrink(crop, 1200), model, host):
                    return encode_jpeg(shrink(crop))
    except ModellFehler:
        return None
    return None


# --- Netz: Zugriff mit Rücksicht auf die Quellen ------------------------------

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
        raise QuelleFehler("Unsichere Bildadresse")
    try:
        infos = socket.getaddrinfo(parts.hostname, parts.port or 443, type=socket.SOCK_STREAM)
    except socket.gaierror as e:
        raise OhneNetz(str(e))
    if any(not ipaddress.ip_address(info[4][0]).is_global for info in infos):
        raise QuelleFehler("Bildadresse zeigt ins lokale Netz")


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
            raise QuelleFehler("Die Bilddatei ist zu groß")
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


# --- Netz: Suche --------------------------------------------------------------

TERMS_SCHEMA = {"type": "object", "required": ["bestimmt", "begriffe"], "properties": {
    "bestimmt": {"type": "string", "enum": ["ja", "nein"]},
    "begriffe": {"type": "array", "items": {"type": "string"}, "maxItems": MAX_BEGRIFFE}}}

TERMS_PROMPT = """Für das Gericht „{name}“ wird in einer Bilddatenbank (Wikimedia Commons) nach Fotos gesucht.
Zuerst: Sagt der Name, was für ein Gericht es ist (zum Beispiel „Pulposalat“, „Omas Apfelkuchen“, „Rote Linsensuppe“)? bestimmt = „nein“,
wenn er das nicht tut, etwa bei „Omas Sonntagsschmaus“, „Überraschung“, „Reste“ oder „Schnell und lecker“. Dann bleibt begriffe leer.
Sonst nenne bis zu {count} Suchbegriffe, jeweils höchstens vier Wörter:
1. der gebräuchlichste englische Name des Gerichts, z. B. „Pulposalat“ -> „octopus salad“, „Maronensuppe“ -> „chestnut soup“
2. der Name in der Originalsprache des Gerichts, wenn er sich vom ersten unterscheidet, z. B. „Albondigas“
3. ein etwas allgemeinerer englischer Begriff, unter dem es Fotos gibt, z. B. „meatballs in tomato sauce“
Nur Gerichte, keine Zutatenlisten, keine Mengen, keine Personen- oder Markennamen."""


def clean_name(name):
    """Der Name, wie er gesucht wird: ohne Klammern, Zahlen und Satzzeichen am Rand."""
    name = re.sub(r"\([^)]*\)", " ", name)
    name = re.sub(r"[^\w\s&'’-]", " ", name)
    return " ".join(name.split())[:60]


def search_terms(name, model, host):
    """Suchbegriffe zum Gericht. Nur sie gehen nach außen."""
    terms = []
    try:
        answer = ask_text(TERMS_PROMPT.format(name=name, count=MAX_BEGRIFFE), TERMS_SCHEMA, model, host)
        if answer["bestimmt"] == "nein":
            return []           # Ein Bild zu einem Namen ohne Gericht wäre geraten
        terms = [clean_name(t) for t in answer["begriffe"] if isinstance(t, str)]
    except ModellFehler:
        pass
    result = []
    for term in terms + [clean_name(name)]:
        if 2 < len(term) and len(term.split()) <= 5 and term.lower() not in [r.lower() for r in result]:
            result.append(term)
    return result[:MAX_BEGRIFFE + 1]


def plain(text):
    return " ".join(html.unescape(re.sub(r"<[^>]*>", " ", text or "")).split())


def license_key(short, url=""):
    """Wikimedias Lizenzangabe als cc0, pdm, by oder by-sa, sonst None."""
    text = f"{short} {url}".lower()
    if re.search(r"\bn[cd]\b|-n[cd]|noncommercial|fair use|copyrighted|all rights", text):
        return None
    if re.search(r"\bcc0\b|cc-zero|publicdomain/zero", text):
        return "cc0"
    if re.search(r"public domain|\bpd\b|\bpdm\b|no restrictions|publicdomain/mark|pd-", text):
        return "pdm"
    if re.search(r"\bcc[ -]by[ -]sa\b|licenses/by-sa", text):
        return "by-sa"
    if re.search(r"\bcc[ -]by\b|licenses/by/", text):
        return "by"
    return None


def search_commons(term, limit=10):
    query = {"action": "query", "format": "json", "generator": "search", "gsrnamespace": 6,
             "gsrsearch": f"{term} filetype:bitmap", "gsrlimit": limit, "prop": "imageinfo",
             "iiprop": "url|extmetadata|size|mime", "iiurlwidth": 1280, "maxlag": 5}
    data = fetch_json("https://commons.wikimedia.org/w/api.php?" + urllib.parse.urlencode(query))
    pages = sorted(data.get("query", {}).get("pages", {}).values(), key=lambda p: p.get("index", 0))
    found = []
    for page in pages:
        info = (page.get("imageinfo") or [{}])[0]
        meta = info.get("extmetadata", {})
        short = plain(meta.get("LicenseShortName", {}).get("value"))
        key = license_key(short, meta.get("LicenseUrl", {}).get("value", ""))
        if (not key or info.get("mime") not in ("image/jpeg", "image/png", "image/webp") or not info.get("thumburl")
                or min(info.get("width", 0), info.get("height", 0)) < MIN_SEITE):
            continue
        found.append({
            "quelle": "Wikimedia Commons", "titel": plain(page["title"]).removeprefix("File:").rsplit(".", 1)[0][:120],
            "urheber": plain(meta.get("Artist", {}).get("value"))[:100] or "unbekannt", "lizenz": short[:40],
            "lizenz_url": meta.get("LicenseUrl", {}).get("value", ""), "seite": info.get("descriptionurl", ""),
            "bild_url": info["thumburl"], "suchbegriff": term})
    return found


# --- Openverse-Konto (freiwillig) ----------------------------------------------
#
# Ohne Konto gilt das anonyme Limit (100 pro Minute, 1000 am Tag, geteilt mit allen im selben Netz).
# Wer sich bei Openverse registriert hat, gibt Client-ID und Secret über die Umgebung mit
# (OPENVERSE_CLIENT_ID, OPENVERSE_CLIENT_SECRET) und bekommt ein Token. Die Zugangsdaten gehen nur an api.openverse.org.

OPENVERSE = "https://api.openverse.org/v1/"
_LOGIN = {"token": None, "bis": 0.0, "fehler": ""}


def openverse_credentials():
    import os
    ident, secret = os.environ.get("OPENVERSE_CLIENT_ID", "").strip(), os.environ.get("OPENVERSE_CLIENT_SECRET", "").strip()
    return (ident, secret) if ident and secret else None


def openverse_token():
    """Ein gültiges Token, oder None ohne Zugangsdaten und bei einer abgelehnten Anmeldung (dann läuft es anonym weiter)."""
    credentials = openverse_credentials()
    if not credentials or _LOGIN["fehler"]:
        return None
    if _LOGIN["token"] and time.monotonic() < _LOGIN["bis"]:
        return _LOGIN["token"]
    body = urllib.parse.urlencode({"grant_type": "client_credentials", "client_id": credentials[0],
                                   "client_secret": credentials[1]}).encode()
    try:
        data = json.loads(fetch(OPENVERSE + "auth_tokens/token/", limit=100_000, tries=2, post=body,
                                headers={"Content-Type": "application/x-www-form-urlencoded"}))
        token, valid = str(data["access_token"]), int(data.get("expires_in") or 3600)
    except QuelleFehler as e:
        if e.code in (400, 401, 403):
            _LOGIN["fehler"] = ("Openverse hat die Anmeldung abgelehnt. Stimmen Client-ID und Secret, "
                                "und ist die E-Mail-Adresse bei Openverse bestätigt?")
        else:
            raise
        return None
    except (KeyError, TypeError, ValueError, json.JSONDecodeError):
        _LOGIN["fehler"] = "Openverse hat auf die Anmeldung unverständlich geantwortet."
        return None
    _LOGIN["token"], _LOGIN["bis"] = token, time.monotonic() + valid * 0.9
    return token


def openverse_check():
    """Für die App: Klappt die Anmeldung? Gibt ein Dictionary mit ok, grund und dem Kontingent zurück."""
    if not openverse_credentials():
        return {"ok": False, "grund": "Client-ID oder Secret fehlt."}
    try:
        token = openverse_token()
        if not token:
            return {"ok": False, "grund": _LOGIN["fehler"]}
        info = json.loads(fetch(OPENVERSE + "rate_limit/", limit=100_000, headers={"Authorization": f"Bearer {token}"}))
    except OhneNetz as e:
        return {"ok": False, "grund": f"Keine Verbindung zu Openverse ({e})"}
    except (QuelleFehler, json.JSONDecodeError) as e:
        return {"ok": False, "grund": str(e)}
    if not isinstance(info, dict):
        return {"ok": False, "grund": "Openverse hat unverständlich geantwortet."}
    return {"ok": True, "grund": "", "verifiziert": bool(info.get("verified")), "modell": str(info.get("rate_limit_model", ""))}


def search_openverse(term, limit=12):
    query = {"q": term, "license": ",".join(sorted(ERLAUBT)), "category": "photograph", "mature": "false",
             "page_size": limit}
    token = openverse_token()
    try:
        data = fetch_json(OPENVERSE + "images/?" + urllib.parse.urlencode(query),
                          headers={"Authorization": f"Bearer {token}"} if token else None)
    except QuelleFehler as e:
        if token and e.code in (401, 403):      # Token abgelehnt: ohne Konto weitermachen statt aufzugeben
            _LOGIN.update(token=None, fehler="Openverse hat das Token abgelehnt, die Suche läuft ohne Konto weiter.")
            data = fetch_json(OPENVERSE + "images/?" + urllib.parse.urlencode(query))
        else:
            raise
    found = []
    for item in data.get("results", []):
        key = item.get("license", "")
        if key not in ERLAUBT or not item.get("url") or item.get("mature"):
            continue
        if min(item.get("width") or MIN_SEITE, item.get("height") or MIN_SEITE) < MIN_SEITE:
            continue
        version = item.get("license_version") or ""
        found.append({
            "quelle": f"Openverse ({item.get('source') or item.get('provider') or 'unbekannt'})",
            "titel": plain(item.get("title"))[:120] or "ohne Titel", "urheber": plain(item.get("creator"))[:100] or "unbekannt",
            "lizenz": ("CC0" if key == "cc0" else "Public Domain Mark" if key == "pdm" else f"CC {key.upper()}") + (f" {version}" if version and key not in ("cc0", "pdm") else ""),
            "lizenz_url": item.get("license_url") or "", "seite": item.get("foreign_landing_url") or "",
            "bild_url": item.get("thumbnail") or item["url"], "original_url": item["url"], "suchbegriff": term})
    return found


def web_image(name, model, host, use_openverse=True, state=None, log=lambda text: None):
    """Sucht zum Gericht ein freies Foto. Gibt (JPEG, Quelle) zurück, (None, Grund) wenn nichts taugt.

    Das Modell sieht bis zu MAX_PRUEFUNGEN Bilder und nimmt nur eines, das wirklich das Gericht zeigt.
    state merkt sich über mehrere Rezepte, dass Openverse gebremst hat.
    """
    state = state if state is not None else {}
    terms = search_terms(name, model, host)
    log(f"Suchbegriffe: {', '.join(terms)}")
    if not terms:
        return None, "Der Name sagt nicht, welches Gericht es ist."
    best, checked, seen, errors, offline, answered = None, 0, set(), [], None, False
    for source in ("commons", "openverse"):
        if source == "openverse" and (not use_openverse or state.get("openverse_aus") or best):
            continue
        candidates, failed = [], 0
        for term in terms:
            try:
                found = search_commons(term) if source == "commons" else search_openverse(term)
            except QuelleFehler as e:
                if source == "openverse" and e.code == 429:
                    state["openverse_aus"] = True       # Limit erreicht, für diesen Lauf in Ruhe lassen
                    break
                log(f"{source}: {e}")
                errors.append(str(e))
                continue
            except OhneNetz as e:       # diese Quelle ist nicht erreichbar, die andere vielleicht schon
                log(f"{source}: {e}")
                errors.append(f"{source} ist nicht erreichbar ({e})")
                offline = offline or e
                break
            answered = True
            for item in found:
                if item["bild_url"] not in seen:
                    seen.add(item["bild_url"])
                    candidates.append(item)
        for candidate in candidates:
            if checked >= MAX_PRUEFUNGEN or failed >= MAX_AUSFAELLE:
                break
            try:
                data = fetch(candidate["bild_url"], MAX_DOWNLOAD)
                with Image.open(io.BytesIO(data)) as source_image:
                    picture = ImageOps.exif_transpose(source_image).convert("RGB")
            except (QuelleFehler, OSError, Image.DecompressionBombError) as e:
                log(f"übersprungen: {candidate['titel']} ({e})")
                continue
            except OhneNetz as e:       # ein Bild lädt nicht, das nächste vielleicht schon
                log(f"nicht geladen: {candidate['titel']} ({e})")
                errors.append(f"Bild nicht geladen ({e})")
                failed += 1
                continue
            if min(picture.size) < 400:
                continue
            checked += 1
            ok, score, description = judge_web(picture, name, candidate["titel"], model, host)
            log(f"{'JA ' if ok else 'nein'} {score} {candidate['titel']} | {description[:80]}")
            if ok and (best is None or score > best[0]):
                best = (score, picture, candidate)
            if best and best[0] >= 4:
                break
        if best:
            break
    if best is None:
        if offline and not answered:
            raise offline                       # keine Quelle hat geantwortet
        if errors and not checked:
            raise QuelleFehler(errors[0])       # nichts zu prüfen, weil die Quelle streikte: nicht als "kein Treffer" zählen
        return None, "Kein passendes freies Foto gefunden" if checked else "Keine Bilder zum Gericht gefunden"
    _, picture, candidate = best
    if candidate.get("original_url"):       # Openverse liefert nur eine kleine Vorschau, die Datei selbst ist besser
        try:
            with Image.open(io.BytesIO(fetch(candidate["original_url"], MAX_DOWNLOAD))) as original:
                original = ImageOps.exif_transpose(original).convert("RGB")
            if min(original.size) >= min(picture.size) and abs(original.width / original.height - picture.width / picture.height) < 0.05:
                picture = original
        except (QuelleFehler, OhneNetz, OSError, Image.DecompressionBombError):
            pass
    source = {k: v for k, v in candidate.items() if k not in ("bild_url", "original_url")}
    return encode_jpeg(shrink(picture)), source


def credit_text(source):
    """Eine Zeile Namensnennung, wie sie bei CC-Lizenzen gewünscht ist."""
    return f"Foto: „{source['titel']}“, {source['urheber']}, {source['lizenz']}, {source['quelle']}"


def run_batch(model, host, use_openverse, lines, out, verbose=False):
    """Für die App: liest je Zeile {"id": …, "name": …} und antwortet je Zeile mit dem Ergebnis.

    Ein Prozess für viele Rezepte, damit die Pausen zwischen den Anfragen und gebremste Quellen gemerkt bleiben.
    Abbrechen heißt einfach den Prozess beenden.
    """
    state = {}
    log = (lambda text: print(text, file=sys.stderr, flush=True)) if verbose else (lambda text: None)
    for line in lines:
        if not line.strip():
            continue
        job = json.loads(line)
        answer = {"id": job["id"], "bild": None, "quelle": None, "grund": "", "fehler": "", "anmeldung": ""}
        try:
            photo, info = web_image(job["name"], model, host, use_openverse, state, log)
            if photo:
                answer["bild"], answer["quelle"] = base64.b64encode(photo).decode(), info
            else:
                answer["grund"] = info
        except OhneNetz as e:
            answer["fehler"], answer["grund"] = "netz", f"Keine Verbindung zu den Bildquellen ({e})"
        except ModellFehler as e:
            answer["fehler"], answer["grund"] = "modell", str(e)
        except QuelleFehler as e:
            answer["fehler"], answer["grund"] = "quelle", str(e)
        answer["anmeldung"] = _LOGIN["fehler"]
        print(json.dumps(answer), file=out, flush=True)

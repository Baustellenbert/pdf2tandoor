"""Holt den Text aus Vorlagen: PDFs, Scans und Fotos. Bilder liest die Texterkennung von macOS, auf anderen Systemen RapidOCR."""
import base64
import re
import sys

import pypdfium2 as pdfium
from PIL import Image, ImageOps

from bilder import encode_jpeg
from modell import KeinRezept, RezeptFehler
from plausibel import lateinisch

MIN_TEXT_CHARS = 80       # weniger Text auf einer Seite: Texterkennung auf das Seitenbild anwenden
PICTURE_SIZE = 1600       # längere Seite der Bilder für den Vergleich mit dem Foto
MAX_PICTURES = 3          # so viele Seiten sieht sich das Modell dabei höchstens an
IMAGE_TYPES = {".jpg", ".jpeg", ".png", ".webp", ".heic", ".heif", ".tif", ".tiff"}
TEXT_TYPE = ".txt"


def parse_pages(spec, count):
    if not spec:
        return list(range(1, count + 1))
    pages = []
    for part in spec.split(","):
        m = re.fullmatch(r"\s*(\d+)(?:\s*-\s*(\d+))?\s*", part)
        if not m:
            raise RezeptFehler(f"Seitenangabe nicht verstanden: „{part}“ (Beispiel: 1-3,7)")
        first, last = int(m[1]), int(m[2] or m[1])
        if not 1 <= first <= last <= count:
            raise RezeptFehler(f"Seiten {part.strip()} gibt es nicht, das PDF hat {count} Seiten")
        pages.extend(range(first, last + 1))
    return sorted(set(pages))


# Ein Textkasten ist (links, unten, rechts, oben, Text), y wächst nach oben.


def find_gutter(boxes):
    """x-Position einer Lücke, die zwei Textspalten trennt, sonst None.

    Eine Zutatentabelle mit Namen auf der einen und Mengen auf der anderen Seite
    hat auch so eine Lücke, darf aber nicht zerschnitten werden.
    """
    boxes = sorted(boxes)
    best, best_gap, edge = None, 12, boxes[0][2]
    for i, box in enumerate(boxes):
        if box[0] - edge > best_gap and is_two_columns(boxes[:i], boxes[i:]):
            best, best_gap = (box[0] + edge) / 2, box[0] - edge
        edge = max(edge, box[2])
    return best


def is_two_columns(left, right):
    widths, amounts = [], []
    for side in (left, right):
        rows = group_rows(side)
        if len(rows) < 3:
            return False
        widths.append(sum(len(b[4]) for b in side) / len(rows))
        amounts.append(sum(row[0][4][0].isnumeric() for row in rows) / len(rows))
    if min(widths) < 10:
        return False
    # Fließtext auf einer Seite, oder beide Seiten sind gleichartige Listen
    return max(widths) >= 25 or abs(amounts[0] - amounts[1]) < 0.3


def group_rows(boxes):
    """Fasst Kästen zu Zeilen zusammen. Verglichen wird mit dem nächsten Nachbarn, damit schiefe Fotos gehen."""
    rows = []
    for box in sorted(boxes):
        middle, height = (box[1] + box[3]) / 2, box[3] - box[1]
        best, best_distance = None, 0.7 * height
        for row in rows:
            last = row[-1]
            distance = abs((last[1] + last[3]) / 2 - middle)
            if distance < best_distance and last[2] <= box[0] + height:
                best, best_distance = row, distance
        if best is None:
            rows.append([box])
        else:
            best.append(box)
    return sorted(rows, key=lambda row: -(row[0][1] + row[0][3]))


def is_whole_column(part, boxes, x, high, low):
    """Falsch, wenn die rechte Spalte über den Bereich hinausgeht, er also nur ein Stück einer Tabelle ist."""
    edges = [b[0] for b in part if b[0] >= x]
    middle = lambda b: round((b[1] + b[3]) / 2)
    above = sorted((b for b in boxes if middle(b) > high), key=middle)
    below = sorted((b for b in boxes if middle(b) < low), key=middle, reverse=True)
    for outside in (above, below):
        for box in outside:
            if box[0] < x < box[2]:          # durchgehende Zeile, hier endet die Spalte
                break
            if any(abs(box[0] - edge) < 6 for edge in edges):
                return False
    return True


def split_columns(boxes):
    """Zerlegt die Textkästen einer Seite in Blöcke in Leserichtung."""
    if not boxes:
        return []
    middles = sorted({round((b[1] + b[3]) / 2) for b in boxes}, reverse=True)
    for size in range(len(middles), 2, -1):          # größten zweispaltigen Bereich suchen
        for start in range(len(middles) - size + 1):
            high, low = middles[start], middles[start + size - 1]
            part = [b for b in boxes if low <= round((b[1] + b[3]) / 2) <= high]
            x = find_gutter(part)
            if x is not None and is_whole_column(part, boxes, x, high, low):
                above = [b for b in boxes if round((b[1] + b[3]) / 2) > high]
                below = [b for b in boxes if round((b[1] + b[3]) / 2) < low]
                left, right = [b for b in part if b[0] < x], [b for b in part if b[0] >= x]
                left, right, above, below = trim_headings(left, right, above, below)
                return [block for group in (above, left, right, below) for block in split_columns(group)]
    return [boxes]


def trim_headings(left, right, above, below):
    """Eine einzelne Überschrift unter nur einer Spalte, über der Fließtext der ganzen Breite folgt ("ZUBEREITUNG"
    links neben den Zutaten der rechten Spalte), gehört zum Text darunter. Sonst steht sie mitten in der Liste."""
    middle = lambda b: (b[1] + b[3]) / 2
    shared = [row for row in group_rows(left + right) if any(b in left for b in row) and any(b in right for b in row)]
    if not shared or not below:
        return left, right, above, below
    bottom = min(middle(b) for row in shared for b in row)
    for column in (left, right):
        moved = [b for b in column if middle(b) < bottom - 1]
        if len({round(middle(b)) for b in moved}) == 1 and all(len(b[4]) <= 30 and not b[4][0].isnumeric() for b in moved):
            below += moved
            column[:] = [b for b in column if b not in moved]
    return left, right, above, below


def page_text(page):
    textpage = page.get_textpage()
    boxes = []
    for i in range(textpage.count_rects()):
        left, bottom, right, top = textpage.get_rect(i)
        content = textpage.get_text_bounded(left, bottom, right, top).strip()
        if content:
            boxes.append((left, bottom, right, top, content))
    blocks = split_columns(boxes)
    if len(blocks) < 2:
        text = textpage.get_text_bounded()
    else:
        text = "\n\n".join(textpage.get_text_bounded(
            min(b[0] for b in block) - 1, min(b[1] for b in block) - 1,
            max(b[2] for b in block) + 1, max(b[3] for b in block) + 1).strip() for block in blocks)
    return text.replace("\r\n", "\n").strip()


def fix_fractions(text):
    """Verlesene Brüche: "V2", "V/2", "l/2", "1 / 2" und "1/z" statt "1/2". Gilt für Fotos wie für Text aus PDFs."""
    text = re.sub(r"(?<![\w/.,])(?:[VvYy]/?|[Il|]\s?/\s?)([2-4])(?![\w/.,])", r"1/\1", text)
    text = re.sub(r"(?<![\w/.,])1\s?/\s?[zZ](?![\w/])", "1/2", text)
    return re.sub(r"(?<![\w/.,])(\d)\s*/\s*(\d)(?![\w/.,])", r"\1/\2", text)


def recognize(picture):
    """Texterkennung, auf dem Mac die von macOS, sonst RapidOCR. Gibt Textkästen in Bildanteilen (0 bis 1) zurück."""
    boxes = []
    for left, bottom, right, top, text in recognize_mac(picture) if sys.platform == "darwin" else recognize_rapid(picture):
        text = text.strip("•■▪· ")
        # häufigster Lesefehler: "Olivenol", "Ol", "ÖI" mit großem i
        text = re.sub(r"\b(Ol|[OÖ]I)\b", "Öl", text)
        text = re.sub(r"((?i:oliven|raps|sonnenblumen|sesam|erdnuss|kokos|pflanzen|speise|nuss|kern|brat))([oO]l|öI)\b", r"\1öl", text)
        text = fix_fractions(lateinisch(text))
        if text:
            boxes.append((left, bottom, right, top, text))
    return boxes


def recognize_mac(picture):
    import Vision       # gibt es nur auf dem Mac
    from Foundation import NSData
    data = encode_jpeg(picture)
    request = Vision.VNRecognizeTextRequest.alloc().init()
    request.setRecognitionLanguages_(["de-DE", "en-US"])
    request.setUsesLanguageCorrection_(True)
    handler = Vision.VNImageRequestHandler.alloc().initWithData_options_(
        NSData.dataWithBytes_length_(data, len(data)), None)
    ok, error = handler.performRequests_error_([request], None)
    if not ok:
        raise RezeptFehler(f"Texterkennung fehlgeschlagen: {error}")
    for found in request.results():
        area = found.boundingBox()
        yield (area.origin.x, area.origin.y, area.origin.x + area.size.width, area.origin.y + area.size.height,
               str(found.topCandidates_(1)[0].string()))


_RAPID = []     # das Laden dauert, darum nur einmal je Programmlauf


def recognize_rapid(picture):
    if not _RAPID:
        try:
            from rapidocr import RapidOCR
        except ImportError:
            raise RezeptFehler("Für Fotos und Scans fehlt die Texterkennung. Außerhalb von macOS braucht sie das Paket „rapidocr“ "
                               "(python -m pip install -r web/requirements.txt).")
        _RAPID.append(RapidOCR(params={"Global.log_level": "error"}))
    import numpy        # kommt mit RapidOCR
    found = _RAPID[0](numpy.asarray(picture.convert("RGB"))[:, :, ::-1])       # erwartet Blau zuerst
    for corners, text in zip(found.boxes if found.boxes is not None else (), found.txts or ()):
        xs, ys = [float(x) for x, _ in corners], [float(y) for _, y in corners]
        text = re.sub(r"(?<=\d) ?[I|](?= [A-ZÄÖÜ]|$)", " l", text)          # "1 I Milch"
        yield min(xs) / picture.width, 1 - max(ys) / picture.height, max(xs) / picture.width, 1 - min(ys) / picture.height, text


def overlaps(a, b):
    width = min(a[2], b[2]) - max(a[0], b[0])
    height = min(a[3], b[3]) - max(a[1], b[1])
    smaller = min((x[2] - x[0]) * (x[3] - x[1]) for x in (a, b))
    return width > 0 and height > 0 and width * height > 0.2 * smaller


def without_umlauts(text):
    """Vergleichsform, in der "Soße" und das verlesene "Sobe" gleich sind."""
    return re.sub(r"\s", "", text).lower().translate(str.maketrans("äöüß", "aoub"))


def count_umlauts(text):
    return len(re.findall("[äöüß]", text.lower()))


def picture_text(picture, proofread=None):
    """Text eines Fotos in Leserichtung. Getrennte Tabellenspalten werden mit | markiert.
    proofread(Bild, Textkästen) berichtigt Lesefehler."""
    boxes = recognize(picture)
    # Sehr kurze Texte wie "1 l" übersieht die Erkennung auf der ganzen Seite, in Ausschnitten nicht
    strips = 5
    for i in range(strips):
        top, bottom = i / (strips + 1), (i + 2) / (strips + 1)
        strip = picture.crop((0, int(top * picture.height), picture.width, int(bottom * picture.height)))
        strip = strip.resize((strip.width * 3 // 2, strip.height * 3 // 2))
        for left, low, right, high, text in recognize(strip):
            if low < 0.01 or high > 0.99:     # am Rand angeschnitten
                continue
            box = (left, 1 - bottom + low * (bottom - top), right, 1 - bottom + high * (bottom - top), text)
            known = [k for k, other in enumerate(boxes) if overlaps(box, other)]
            if not known:
                boxes.append(box)
            for k in known:
                # Auf der ganzen Seite gehen Umlaute in Überschriften verloren: "HACKBALLCHEN", "SOBE"
                if without_umlauts(text) == without_umlauts(boxes[k][4]) and count_umlauts(text) > count_umlauts(boxes[k][4]):
                    boxes[k] = (*boxes[k][:4], text)
    if proofread:
        boxes = proofread(picture, boxes)
    # auf die Maße einer A4-Seite bringen, quer gedruckten Text am Rand weglassen
    height, width = 842, 842 * picture.width / picture.height
    boxes = [(b[0] * width, b[1] * height, b[2] * width, b[3] * height, b[4]) for b in boxes]
    boxes = [b for b in boxes if len(b[4]) < 4 or b[3] - b[1] < 1.5 * (b[2] - b[0])]
    blocks = []
    for block in split_columns(boxes):
        lines = []
        for row in group_rows(block):
            line = row[0][4]
            for before, box in zip(row, row[1:]):
                line += (" | " if box[0] - before[2] > 1.5 * (box[3] - box[1]) else " ") + box[4]
            lines.append(line)
        blocks.append("\n".join(lines))
    return "\n\n".join(blocks)


def read_pdf(pdf, pages, proofread=None):
    """Gibt den Text jeder Seite zurück."""
    texts = []
    for number in pages:
        page = pdf[number - 1]
        text = fix_fractions(page_text(page))
        if len(text) < MIN_TEXT_CHARS:
            text = picture_text(page.render(scale=3000 / max(page.get_size())).to_pil().convert("RGB"), proofread)
        texts.append(text)
    return texts


def open_pdf(path):
    try:
        return pdfium.PdfDocument(path)
    except (pdfium.PdfiumError, FileNotFoundError) as e:
        raise RezeptFehler(f"PDF lässt sich nicht öffnen ({e})")


def read_images(paths, proofread=None):
    """Wie read_pdf, jedes Bild zählt als eine Seite."""
    texts = []
    for path in paths:
        try:
            with Image.open(path) as source:
                picture = ImageOps.exif_transpose(source).convert("RGB")   # Handyfotos richtig herum drehen
        except (OSError, Image.DecompressionBombError) as e:
            raise RezeptFehler(f"Bild {path.name} lässt sich nicht öffnen ({e})")
        picture.thumbnail((4000, 4000))
        texts.append(picture_text(picture, proofread))
    return texts


def read_text(path):
    """Liest eingefügten oder abgetippten Rezepttext aus einer Textdatei."""
    try:
        text = path.read_text(encoding="utf-8-sig").strip()
    except (OSError, UnicodeDecodeError) as e:
        raise RezeptFehler(f"Textdatei {path.name} lässt sich nicht lesen ({e})")
    if len(text) < MIN_TEXT_CHARS:
        raise KeinRezept("Der Text ist zu kurz für ein Rezept. Zutaten und Zubereitung müssen dabei sein.")
    return text


def scanned_pages(pdf, paths, pages, raw):
    """Seitenbilder eines Rezepts als Base64, wenn sein Text aus der Texterkennung stammt."""
    pictures = []
    if pdf is not None:
        for number in [p for p in raw["seiten"] if p in pages][:MAX_PICTURES]:
            page = pdf[number - 1]
            if len(fix_fractions(page_text(page))) < MIN_TEXT_CHARS:
                pictures.append(page.render(scale=PICTURE_SIZE / max(page.get_size())).to_pil().convert("RGB"))
    else:
        own = [paths[p - 1] for p in raw["seiten"] if 1 <= p <= len(paths)] or paths
        for path in own[:MAX_PICTURES]:
            with Image.open(path) as source:
                pictures.append(ImageOps.exif_transpose(source).convert("RGB"))
    for picture in pictures:
        picture.thumbnail((PICTURE_SIZE, PICTURE_SIZE), Image.LANCZOS)
    return [base64.b64encode(encode_jpeg(picture)).decode() for picture in pictures]

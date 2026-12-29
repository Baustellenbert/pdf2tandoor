"""Versteht Zutatenlisten: Mengen, Einheiten, Gruppen, Ausgelassenes und in welchem Schritt eine Zutat drankommt."""
import difflib
import re
import unicodedata

NUMBER = r"(?:\d+\s+\d+[/⁄]\d+|\d+[/⁄]\d+|\d+(?:[.,]\d+)?\s?[¼-¾⅐-⅞]?|[¼-¾⅐-⅞])"
AMOUNT = rf"{NUMBER}(?:\s*(?:-|–|bis)\s*{NUMBER})?"
NUMBER_WORDS = {"ein": 1, "eine": 1, "einen": 1, "einem": 1, "einer": 1, "a": 1, "an": 1, "one": 1, "zwei": 2, "two": 2, "drei": 3, "three": 3,
                "vier": 4, "four": 4, "fünf": 5, "five": 5, "sechs": 6, "six": 6, "sieben": 7, "seven": 7, "acht": 8, "eight": 8, "neun": 9,
                "nine": 9, "zehn": 10, "ten": 10, "elf": 11, "zwölf": 12, "twelve": 12, "halb": 0.5, "halbe": 0.5, "halben": 0.5, "halber": 0.5,
                "halbes": 0.5, "half": 0.5, "viertel": 0.25, "dreiviertel": 0.75, "anderthalb": 1.5, "eineinhalb": 1.5, "zweieinhalb": 2.5,
                "dreieinhalb": 3.5, "hundert": 100}
UNITS = (r"(?:kg|mg|ml|cl|dl|g|l|EL|TL|Prisen?|Bunde?|Dosen?|Pck\.?|Päckchen|Zehen?|Stck\.?|Stk\.?|Stücke?|Scheiben?|Tassen?|"
         r"Becher|Tropfen|Fl\.|Knollen?|Köpfe|Kopf|Gläser|Glas|Flaschen?|Tuben?|Msp\.?|Handvoll|Schuss|Spritzer|Zweige?|Stängel|Blätter|Blatt)(?![^\W\d_])")
NOT_FOOD = r"\s*(?:°|%|min|Min|Minuten|Std|Stunden|Sek|cm|mm|Personen|Portionen|Uhr)"
CONNECTORS = ("von", "vom", "in", "im", "bei", "auf", "ca", "ca.", "etwa", "je", "à", "pro", "bis", "oder", "mit", "für", "aus", "zu")
INGREDIENT_LINE = re.compile(
    r"\s*[•*·-]?\s*(?:\d[\d.,/⁄\s]*[¼-¾⅐-⅞]?|[¼-¾⅐-⅞])(?:\s*[-–]\s*\d+)?\s*"
    r"(?:g|kg|mg|ml|cl|dl|l|EL|TL|Prisen?|Bund|Dosen?|Pck\.?|Päckchen|Zehen?|Stück|Scheiben?|Tassen?|Becher)\s+\S")


def normalize(text):
    text = unicodedata.normalize("NFKC", text).replace("⁄", "/").replace("\u00ad", "")
    return re.sub(r"[\s\-–—|]+", "", text).lower()


def words(text):
    return re.findall(r"\d+(?:[.,/]\d+)*|[^\W\d_]+", unicodedata.normalize("NFKC", text).replace("⁄", "/").lower())


def same_word(a, b):
    """Gleich bis auf die Endung, z. B. "zehe" und "zehen"."""
    return a == b or min(len(a), len(b)) >= 4 and abs(len(a) - len(b)) <= 2 and (a.startswith(b) or b.startswith(a))


def clip(text, limit):
    text = " ".join(str(text).split())
    return text if len(text) <= limit else text[:limit - 1].rstrip() + "…"


def parse_amount(text):
    """'1 1/2' -> (1.5, ''), '2-3' -> (2.0, '2-3'), 'etwas' -> (None, 'etwas')"""
    original = text.strip()
    if not original:
        return None, ""
    # "1½" -> "1 1/2"
    value = re.sub(r"[¼-¾⅐-⅞]", lambda m: " " + unicodedata.normalize("NFKC", m[0]), original)
    value = re.sub(r"\s*[⁄∕／]\s*|(?<=\d)\s+/\s*(?=\d)|(?<=\d)\s*/\s+(?=\d)", "/", value)
    value = re.sub(r"^(\d+)\s*-\s*(\d+/\d+)$", r"\1 \2", value.strip())    # "1-1/2" ist anderthalb, kein Bereich
    number = r"(\d+\s+\d+/\d+|\d+/\d+|\d+(?:[.,]\d+)?)"
    m = re.fullmatch(rf"\s*(?:ca\.?\s*)?{number}(?:\s*(?:-|–|—|bis)\s*{number})?\s*", value)
    if not m:
        return None, original
    if re.fullmatch(r"[1-9]\d{0,2}\.\d{3}", m[1]):   # deutscher Tausenderpunkt
        amount = float(m[1].replace(".", ""))
    else:
        amount = 0.0
        for part in m[1].split():
            top, _, bottom = part.replace(",", ".").partition("/")
            if bottom and float(bottom) == 0:
                return None, original
            amount += float(top) / float(bottom or 1)
    return round(amount, 4), original if m[2] else ""


def number_word(word):
    """"halbe" -> 0.5, "zwanzig" -> 20, None, wenn das Wort keine Zahl ist."""
    from text_to_num import text2num
    word = word.lower()
    try:
        return NUMBER_WORDS[word] if word in NUMBER_WORDS else text2num(word, "de")
    except ValueError:
        return None


def written_out(line):
    """Setzt offene Endungen passend zur Menge: "1 Zwiebel(n)" -> "1 Zwiebel", "2 Zwiebel(n)" -> "2 Zwiebeln"."""
    m = re.match(rf"\s*({AMOUNT})\s*", line)
    amount, more = parse_amount(m[1]) if m else (None, "")
    # Einzahl nur für das, was gezählt wird: "1 Dose(n) Tomate(n)" sind eine Dose und mehrere Tomaten
    single = amount is not None and amount <= 1 and not more and not re.match(rf"{UNITS}\s", line[m.end():])

    def ending(found):
        nonlocal single
        counted, single = single, False
        return "" if counted else found[1]
    return re.sub(r"(?<=[^\W\d_])\((n|en|er|e|s|nen)\)(?![^\W\d_])", ending, line)


def clean(raw):
    """Korrigiert typische Modellfehler, die sich eindeutig erkennen lassen."""
    for item in raw["zutaten"]:
        # "(Größe M)" -> "Größe M", weil Tandoor Notizen selbst in Klammern setzt
        item["notiz"] = re.sub(r"^\(([^()]*)\)$", r"\1", item["notiz"].strip())
        item["notiz"] = re.sub(r"^\(([^()]*)\)[\s,]*(?=\S)", r"\1, ", item["notiz"])
        # rechte Tabellenspalte ganz vergessen: "Senf | kleiner Becher oder Tube"
        _, bar, amount = item["zeile"].partition("|")
        fields = words(" ".join(item[key] for key in ("menge", "einheit", "name", "notiz")))
        if bar and not re.match(r"\s*[\d¼-¾⅐-⅞]", amount) and not set(words(amount)) & set(fields):
            item["notiz"] = ", ".join(x for x in (item["notiz"], amount.strip()) if x)
        if item["gruppe"].strip(" :").lower() in ("zutaten", "ingredients"):
            item["gruppe"] = ""
        # "1 l" wird auf Fotos leicht als "11" gelesen
        m = re.search(r"\|\s*([1-9])1\s*$", item["zeile"])
        if m and not item["einheit"].strip():
            item["menge"], item["einheit"] = m[1], "l"
        # "Stck. (200g)" -> Einheit "Stck.", Notiz "200g"
        m = re.fullmatch(r"(.+?)\s*\(([^()]*)\)", item["einheit"].strip())
        if m:
            item["einheit"] = m[1]
            if m[2] not in item["notiz"]:
                item["notiz"] = ", ".join(x for x in (item["notiz"], m[2]) if x)
        # Menge vergessen, obwohl die Zeile damit beginnt: "2 Knoblauchzehen"
        if not item["menge"].strip():
            m = re.match(r"\s*(\d[\d.,/\s]*[¼-¾⅐-⅞]?|[¼-¾⅐-⅞])\s*(?=[^\W\d])", item["zeile"])
            if m:
                item["menge"] = m[1].strip()
        # Einheit vergessen: "400 ml Sahne"
        m = re.match(rf"\s*{re.escape(item['menge'].strip())}\s*(g|kg|mg|ml|cl|dl|l|EL|TL)\s", item["zeile"]) if item["menge"].strip() else None
        if m and not item["einheit"].strip():
            item["einheit"] = m[1]
        # "Sahne oder 200 ml Milch": Die andere Möglichkeit mit eigener Menge ist eine Notiz
        m = re.match(r"(.+?)\s+(oder\s+[\d¼-¾⅐-⅞].*)", item["name"].strip())
        if m:
            item["name"] = m[1]
            if m[2] not in item["notiz"]:
                item["notiz"] = ", ".join(x for x in (item["notiz"], m[2]) if x)
    raw["zutaten"] = split_lists(raw["zutaten"])
    # Der Rezeptname steht über der Liste (oder als Seitenkopf mittendrin) und ist keine Zutat
    raw["zutaten"] = [i for i in raw["zutaten"] if not (is_title(i["name"], raw["name"]) and not i["menge"].strip() and not i["einheit"].strip())]
    for item in raw["zutaten"]:
        if is_title(item["gruppe"], raw["name"]):
            item["gruppe"] = ""
    for step in raw["schritte"]:
        if step["titel"].strip(" :").lower() in ("zubereitung", "anleitung", "preparation"):
            step["titel"] = ""


def split_lists(items):
    """Macht aus "Salz, Pfeffer" oder "Salz und Pfeffer" immer einzelne Zutaten."""
    result, done = [], set()
    for item in items:
        line = item["zeile"].strip()
        names = re.split(r"\s*,\s*|\s+(?:und|&)\s+", line)
        if len(names) < 2 or not all(re.fullmatch(r"[A-ZÄÖÜ][a-zäöüß]+", n) for n in names):
            result.append(item)
        elif line not in done:
            done.add(line)
            result += [{**item, "menge": "", "einheit": "", "name": n, "notiz": ""} for n in names]
    return result


def ingredient_lines(source):
    """Zeilen zwischen den Überschriften "Zutaten" und "Zubereitung"."""
    m = re.search(r"(?ims)^\s*zutaten\b[^\n]*\n(.*?)^\s*(?:zubereitung|anleitung|so geht)", source)
    if not m:
        return []
    blocks = re.split(r"\n\s*\n", m[1].strip())
    # Bei zwei Spalten steht der Rezeptname (und Bildrauschen) als letzter Block vor "So geht's", nicht in der Liste
    if len(blocks) > 1 and len(blocks[-1].splitlines()) <= 2 and not re.search(
            rf"(?m)^\s*{AMOUNT}|\|\s*{AMOUNT}\s*{UNITS}", blocks[-1]):
        blocks.pop()
    return [line.strip() for block in blocks for line in block.splitlines() if line.strip()]


def is_title(text, title):
    """Ist das der Rezeptname, auch als "Für die Maronensuppe", mit Seitenzahl oder leicht verlesen?"""
    text = re.sub(r"^(?:zutaten\s+)?(?:für\s+(?:die|den|das)\s+)?", "", text.strip(), flags=re.I)
    a, b = normalize(re.sub(r"[\d\s.|-]+$", "", text)), normalize(title)
    return bool(b) and (a == b or len(a) >= 12 and difflib.SequenceMatcher(None, a, b).ratio() >= 0.8)


def food_item(line, name, amount="", unit="", note=""):
    """Zutat aus Teilen einer gedruckten Zeile. "Zwiebel (groß), gehackt" wird zu Name "Zwiebel" und Notiz "groß, gehackt"."""
    m = re.fullmatch(r"([^,(]+?)\s*(?:\(([^)]*)\))?\s*(?:,\s*(.*))?", name.strip(" ,;"))
    if not m:
        return None
    note = ", ".join(x.strip() for x in (m[2], m[3], note) if x and x.strip())
    return {"zeile": " ".join(line.split()), "gruppe": "", "menge": amount.strip(), "einheit": unit or "", "name": m[1].strip(), "notiz": note}


def table_items(line):
    """"Zwiebel | 1 Stck. Knoblauch | 2 Zehen": Zeilen, in die zwei Tabellenzeilen zusammengelaufen sind."""
    parts = [p.strip() for p in line.split("|")]
    items, name = [], parts[0]
    for number, part in enumerate(parts[1:], 1):
        m = re.match(rf"({AMOUNT})\s*({UNITS})?\s*(?:\(([^)]*)\))?\s*(.*)", part)
        last = number == len(parts) - 1
        if m and (m[4] if not last else True):
            item = food_item(f"{name} | {part[:m.start(4)]}", name, m[1], m[2], m[3] or "")
            if last and m[4]:
                item["notiz"] = ", ".join(x for x in (item["notiz"], m[4]) if x)
            name = m[4]
        elif last:
            item = food_item(f"{name} | {part}", name, note=part)
        else:
            return []
        if not item:
            return []
        items.append(item)
    return items


def segments(line):
    """Zerlegt eine Zeile der Zutatenliste in einzelne Zutaten. Leer, wenn das nicht eindeutig geht."""
    if "|" in line:
        return table_items(line)
    masked = re.sub(r"\([^)]*\)", lambda m: " " * len(m[0]), line)
    starts = []
    for m in re.finditer(rf"(?<![\w/.,-])({AMOUNT})(?=\s|$|{UNITS})", masked):
        before = masked[:m.start()].split()
        if re.match(NOT_FOOD, masked[m.end():]):
            continue
        if not starts and m.start() == 0 or starts and before and before[-1].lower().strip(",") not in CONNECTORS:
            starts.append(m.start())
    if not starts:      # Name zuerst: "Mehl 200 g Zucker 100 g"
        pattern = rf"([^\d|,;]+?)\s+({AMOUNT})\s*({UNITS})"
        if re.sub(pattern, "", masked).strip(" ,;"):
            return []
        return [food_item(m[0], m[1], m[2], m[3]) for m in re.finditer(pattern, line)]
    items = []
    for start, end in zip(starts, starts[1:] + [len(line)]):
        text = re.sub(r"\s*(?:und|sowie|&|,|;)\s*$", "", line[start:end].strip())
        m = re.fullmatch(rf"({AMOUNT})\s*({UNITS})?\s*([^\W\d_].*)", text)
        item = m and food_item(text, m[3], m[1], m[2])
        if not item:
            return []
        items.append(item)
    return items


def covering(item, items, keys=("zeile", "name", "notiz")):
    """Stelle in items, an der die Zutat schon steht, sonst None. Bei Zeilen mit mehreren Zutaten zählt die
    Zeile nicht (keys ohne "zeile"), sie enthält ja auch die Zutat, die das Modell ausgelassen hat."""
    wanted = [w for w in words(item["name"]) if w.isalpha() and w not in ("und", "oder", "von", "vom", "mit")]
    for i, other in enumerate(items):
        seen = words(" ".join(other[key] for key in keys))
        if wanted and all(any(same_word(w, s) for s in seen) for w in wanted):
            return i
    return None


def add_missed(raw, source):
    """Trägt Zutaten nach, die das Modell ausgelassen hat, z. B. die zweite einer Zeile "5 Eigelb, 5 Eiweiß".
    Gibt die nachgetragenen Zeilen zurück."""
    added, position, group = [], 0, ""
    for line in ingredient_lines(source):
        hits = [i for i, item in enumerate(raw["zutaten"]) if normalize(line) in normalize(item["zeile"])
                or normalize(line) == normalize(item["gruppe"])]
        parts, key = segments(line), lambda text: normalize(text).replace(",", "")
        if hits:
            position, group = hits[-1] + 1, raw["zutaten"][hits[-1]]["gruppe"]
            if len(parts) < 2:
                continue
        elif is_title(line, raw["name"]):         # Rezeptname neben der Liste oder als Seitenkopf mitten darin
            continue
        elif any(normalize(i["gruppe"]) == normalize(line.rstrip(": ")) for i in raw["zutaten"]):
            group = next(i["gruppe"] for i in raw["zutaten"] if normalize(i["gruppe"]) == normalize(line.rstrip(": ")))
            continue
        elif not re.search(r"[\d¼-¾⅐-⅞:]", line) and len(line) <= 40 and raw["zutaten"]:
            name, _, note = line.partition("|")
            parts = [{"zeile": line, "gruppe": "", "menge": "", "einheit": "", "name": name.strip(), "notiz": note.strip()}]
        # Bei mehreren Zutaten in einer Zeile zählen nur Einträge, die zu dieser Zeile gehören ("Milch" gibt es auch anderswo)
        own = [i for i, item in enumerate(raw["zutaten"]) if len(parts) < 2 or (key(item["zeile"]) in key(line)
               or key(line) in key(item["zeile"])) and abs(i - (hits[0] if hits else position)) <= len(parts)]
        for part in parts:
            found = covering(part, [raw["zutaten"][i] for i in own], ("name", "notiz") if len(parts) > 1 else ("zeile", "name", "notiz"))
            found = None if found is None else own[found]
            if found is not None:
                position = found + 1
                if len(parts) > 1:      # bei zwei Zutaten in einer Zeile stimmen Einheit und Zeile oft nicht
                    item = raw["zutaten"][found]
                    if normalize(item["einheit"]) not in normalize(part["zeile"]):
                        item["einheit"] = part["einheit"]
                    if normalize(item["menge"]) not in normalize(part["zeile"]):
                        item["menge"] = part["menge"]
                    if key(item["zeile"]) == key(line) or normalize(item["name"]) not in normalize(item["zeile"]):
                        item["zeile"] = part["zeile"]
                continue
            part["gruppe"] = group
            raw["zutaten"].insert(position, part)
            position += 1
            added.append(part["zeile"])
    return added


# Nur die Form der Zutat: "Zwiebelringe" und "Zwiebel", "Zitronensaft" und "Zitrone" meinen dasselbe
FORMS = ("zehen", "zehe", "wurfel", "ringe", "streifen", "scheiben", "stucke", "saft", "schale", "abrieb", "blatter", "knolle")
IRREGULAR = {"eier": "ei", "eiern": "ei"}


def stem(word):
    """Wortstamm zum Vergleichen: "Zwiebeln" -> "zwiebel", "Äpfel" -> "apfel", "pfeffern" und "Pfeffer" -> "pfeff"."""
    word = "".join(c for c in unicodedata.normalize("NFKD", word.lower().replace("ß", "ss")) if not unicodedata.combining(c))
    if word in IRREGULAR:
        return IRREGULAR[word]
    for form in FORMS:
        if word.endswith(form) and len(word) - len(form) >= 4:
            word = word.removesuffix(form)
            break
    for ending in ("ern", "en", "er", "es", "n", "e", "s"):
        if word.endswith(ending) and len(word) - len(ending) >= 3:
            return word.removesuffix(ending)
    return word


def stems(text, nouns=False):
    found = re.findall(r"[^\W\d_]{2,}", unicodedata.normalize("NFC", text))
    if nouns:       # "rote Linsen" steht im Text oft nur als "Linsen"
        found = [w for w in found if w[0].isupper()] or found
    return {stem(w) for w in found if w.lower() not in ("und", "oder", "von", "vom", "mit", "für", "die", "der", "das", "den")}


def is_part(short, long):
    """Steht im Schritt nur das Grundwort, "Mehl" statt "Weizenmehl"?"""
    return short != long and (len(short) >= 4 or short == "ol") and long.endswith(short)


def group_starts(items, found):
    """Ab welchem Schritt eine Zutatengruppe dran ist. Zucker oder Eigelb gibt es oft in Teig und Füllung, dann zählt für
    die Füllung nicht der erste Schritt mit Zucker. Die erste Gruppe beginnt vorn, jede weitere mit einer Zutat, die nur
    sie hat, sonst dort, wo die meisten ihrer Zutaten stehen."""
    groups = {}
    for item in items:
        groups.setdefault(item["gruppe"].strip(), []).append(stems(item["name"], nouns=True))
    starts = {}
    for name, wanted in groups.items():
        starts[name] = 0
        if not name or len(starts) == 1:
            continue
        others = set().union(*(w for other, names in groups.items() if other != name for w in names))
        own = set().union(*wanted) - others
        first = next((k for k, words in enumerate(found) if own & words), None)
        if first is None:       # bei Gleichstand der spätere Schritt, die Gruppe steht ja auch weiter hinten
            counts = [sum(bool(w & words) for w in wanted) for words in found]
            first = max(range(len(found)), key=lambda k: (counts[k], k)) if any(counts) else 0
        starts[name] = first
    return starts


def fix_groups(raw, source):
    """Verschreibt sich das Modell bei einer Zwischenüberschrift ("Für den Te1ig"), gilt die gedruckte Zeile."""
    lines = [line.strip() for line in source.splitlines() if line.strip()]
    haystack = normalize(source)
    for item in raw["zutaten"]:
        group = item["gruppe"].strip()
        if group and normalize(group) not in haystack:
            best = difflib.get_close_matches(group, lines, 1, 0.85)
            item["gruppe"] = best[0] if best else group


def assign_steps(items, steps):
    """Nummer des Schritts für jede Zutat: der erste, in dem sie vorkommt, bei mehreren Gruppen ab dem Beginn ihrer Gruppe.
    Lässt sich weniger als die Hälfte zuordnen, ist der Text dafür nicht geeignet und alle bleiben wie im Original zusammen am ersten Schritt."""
    if len(steps) < 2 or not items:
        return [0] * len(items)
    found = [stems(f"{s['titel']} {s['anweisung']}") for s in steps]
    titles = [stems(s["titel"], nouns=True) for s in steps]
    # "Alle Zutaten verrühren". "Alle Zutaten für den Teig" gilt dagegen nur für einen Teil.
    everything = next((k for k, s in enumerate(steps) if re.search(
        r"(?i)\b(?:alle|sämtliche)\s+(?:übrigen\s+|restlichen\s+)?zutaten\b(?!\s+(?:für|des|der|vom)\b)", s["anweisung"])), None)
    starts = group_starts(items, found)
    result = []
    for item in items:
        group = stems(item["gruppe"], nouns=True)
        part = [k for k, title in enumerate(titles) if group and group & title]
        if part:        # Gruppe "Für die Soße" und Schritt "Soße": bis zum nächsten Schritt mit Überschrift
            end = next((k for k in range(part[0] + 1, len(steps)) if titles[k]), len(steps))
            allowed = range(part[0], end)
        else:
            allowed = range(starts[item["gruppe"].strip()], len(steps))
        wanted = stems(item["name"], nouns=True)
        exact = None
        for area in (allowed,) if part else (allowed, range(allowed.start)):      # notfalls auch vor dem Beginn der Gruppe
            if exact is None:
                exact = next((k for k in area if wanted & found[k]), None)
            if exact is None:
                exact = next((k for k in area if any(is_part(s, w) for w in wanted for s in found[k])), None)
        if everything is not None and everything in allowed and (exact is None or everything < exact):
            exact = everything
        result.append(part[0] if exact is None and part else exact)
    if sum(k is not None for k in result) * 2 < len(items):
        return [0] * len(items)
    for i, item in enumerate(items):
        if result[i] is None:       # nirgends genannt: zum Rest der Gruppe, sonst an den Anfang
            same = [k for k, other in zip(result, items) if k is not None and item["gruppe"].strip() and other["gruppe"] == item["gruppe"]]
            result[i] = min(same, default=0)
    return result


def mentions(raw):
    """Für jede Zutat die Schritte, die sie nennen, ab dem Beginn ihrer Gruppe. Das Grundwort zählt nur, wenn es keine eigene
    Zutat ist: "Schokolade" meint die Blockschokolade, "Zucker" aber nicht den Puderzucker. Hinten stehen Schritte, in denen die
    Zutat nur vorn in einem Wort steckt: "Spekulatiuskekse" kann Spekulatius sein, Tomatenmark aber keine Tomaten."""
    items = raw["zutaten"]
    found = [stems(f"{s['titel']} {s['anweisung']}") for s in raw["schritte"]]
    starts, names = group_starts(items, found), [stems(i["name"], nouns=True) for i in items]
    known = set().union(*names)
    result = []
    for item, wanted in zip(items, names):
        area = range(starts[item["gruppe"].strip()], len(found))
        named = [k for k in area if wanted & found[k] or any(is_part(s, w) for w in wanted for s in found[k] - known)]
        maybe = [k for k in area if k not in named and any(len(w) >= 5 and s.startswith(w) for w in wanted for s in found[k] - known)]
        result.append(named + maybe if named else [])
    return result


def is_printed_time(raw, source):
    """Steht die Zeit außerhalb der Anleitung? Das Modell zählt sonst auch Minuten aus den Schritten zusammen."""
    steps = normalize(" ".join(step["anweisung"] for step in raw["schritte"]))
    header = " ".join(line for line in source.splitlines() if normalize(line) not in steps)
    return all(re.search(rf"\b{minutes}\s*min", header.lower())
               for minutes in (raw["arbeitszeit_min"], raw["wartezeit_min"]) if minutes > 0)


def find_missed(raws, source):
    """Zeilen, die wie eine Zutat mit Menge aussehen, aber in keinem Rezept gelandet sind."""
    found = normalize(" ".join(i["zeile"] + " " + i["gruppe"] for raw in raws for i in raw["zutaten"]))
    inside = ingredient_lines(source) if len(raws) == 1 else []
    instructions = normalize(" ".join(s["anweisung"] for raw in raws for s in raw["schritte"]))
    items = [i for raw in raws for i in raw["zutaten"]]

    def handled(line):      # Portionsangabe, Zwischenüberschrift, Rezeptname oder zusammengelaufene Zeile, deren Zutaten alle da sind
        parts = segments(line.strip())
        return re.match(r"(?i)\s*für\s+(?:ca\.?\s*)?\d", line) is not None \
            or line.strip().isdigit() or len(words(line)) > 3 and normalize(line) in instructions \
            or any(normalize(i["gruppe"]) == normalize(line.rstrip(": ")) for i in items) \
            or len(raws) == 1 and is_title(line, raws[0]["name"]) or bool(parts) and all(covering(p, items, ("name", "notiz")) is not None for p in parts)

    return [line.strip() for line in source.splitlines()
            if (INGREDIENT_LINE.match(line) or line.strip() in inside) and normalize(line) not in found and not handled(line)]


def find_doubts(raw, source):
    """Vergleicht die Modellantwort mit dem PDF-Text und sammelt Auffälligkeiten."""
    doubts = []
    if not raw["zutaten"]:
        doubts.append("keine Zutaten gefunden")
    if not any(s["anweisung"].strip() for s in raw["schritte"]):
        doubts.append("keine Zubereitung gefunden")
    if raw["portionen"] <= 0:
        doubts.append("keine Portionszahl gefunden, 1 eingetragen")
    # auch ohne Seitenzahl am Rand, die auf Fotos in der Zeile daneben landet: "bestreichen, | 23"
    haystack = normalize(source) + "\n" + normalize(re.sub(r"(?m)\s*\|\s*\d{1,3}\s*$", "", source))
    used = {}       # Wörter aus allen Feldern, gesammelt pro Zeile
    for item in raw["zutaten"]:
        used.setdefault(item["zeile"], set()).update(
            words(" ".join(item[key] for key in ("gruppe", "menge", "einheit", "name", "notiz"))))
    for line, seen in used.items():
        lost = [w for w in words(line) if w not in ("und", "oder", "von", "vom")
                and not any(same_word(w, s) for s in seen)]
        if re.search(r"\|\s*[1-9]1\s*$", line):
            doubts.append(f"als Liter gelesen, bitte prüfen: „{line}“")
        elif lost:
            doubts.append(f"aus „{line}“ fehlt: {' '.join(lost)}")
    for item in raw["zutaten"]:
        if normalize(item["zeile"]) not in haystack:
            doubts.append(f"Zutat steht so nicht im Original: „{item['zeile']}“")
        elif item["einheit"] != "l" and any(normalize(item[key]) not in normalize(item["zeile"])
                                            for key in ("menge", "einheit", "name")):
            doubts.append(f"Zutat weicht vom Original ab: „{item['zeile']}“")
    for step in raw["schritte"]:
        if normalize(step["anweisung"]) not in haystack:
            doubts.append(f"Schritt weicht vom Original ab: „{clip(step['anweisung'], 60)}“")
    return doubts

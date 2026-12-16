"""Vergibt die Schlagwörter (in Tandoor: Keywords) aus einer festen Liste.

Aussagen zur Ernährung trifft nie das Sprachmodell, sondern ein Abgleich mit dem Lexikon
unten. Ein falsches "vegan" oder "glutenfrei" ist schlimmer als ein fehlendes: Diese Tags
gibt es nur, wenn jede Zutat bekannt und unbedenklich ist und auch im übrigen Text des
Rezepts nichts dagegen spricht.
"""
import re
import unicodedata

GERICHTE = ["Vorspeise", "Suppe", "Salat", "Hauptgericht", "Beilage", "Dessert", "Kuchen & Gebäck", "Brot",
            "Frühstück", "Snack", "Dressing", "Soße & Dip", "Getränk"]
KUECHEN = ["Deutsch", "Österreichisch", "Italienisch", "Französisch", "Spanisch", "Griechisch", "Osteuropäisch",
           "Orientalisch", "Indisch", "Asiatisch", "Mexikanisch", "Amerikanisch"]
VORSCHLAG = "vegetarisch möglich"

# So bietet die App die Tags zur Auswahl an
VOKABULAR = [
    {"name": "Ernährung", "tags": ["vegan", "vegetarisch", VORSCHLAG, "mit Fleisch", "mit Fisch",
                                   "glutenfrei", "laktosefrei", "mit Alkohol"]},
    {"name": "Gericht", "tags": GERICHTE},
    {"name": "Küche", "tags": KUECHEN},
    {"name": "Saison", "tags": ["Frühling", "Sommer", "Herbst", "Winter"]},
    {"name": "Alltag", "tags": ["schnell", "für viele"]},
]

SCHNELL_MINUTEN = 30
VIELE_PERSONEN = 8

# --- Lexikon -------------------------------------------------------------------
#
# Vier Zeichen je Eintrag: vegetarisch, vegan, glutenfrei, laktosefrei.
# "+" sicher, "-" sicher nicht, "?" kommt auf das Produkt an.
# Ein Eintrag gilt auch am Ende zusammengesetzter Wörter: "tomate" für "Cocktailtomaten".

LEXIKON = {
    "++++": """
        fleur wasser mineralwasser eiswürfel salz meersalz pfeffer pfefferkörner zucker sirup agavendicksaft melasse essig
        öl olivenöl balsamico aceto natron hefe trockenhefe stärke speisestärke maisstärke kartoffelstärke agar
        pektin gelierzucker vanille vanilleschote vanillezucker vanillemark vanillestange zimt zimtstange kakao kaffee espresso tee
        tomate fleischtomate tomatenmark passata polpa pelati kartoffel kartoffelmehl zwiebel schalotte knoblauch knoblauchzehe lauch
        lauchzwiebel frühlingszwiebel porree karotte möhre rübe bete beete rote-bete sellerie staudensellerie knollensellerie kohlrabi
        kohl rotkraut sauerkraut weißkraut rapunzel weißkohl rotkohl blaukraut spitzkohl wirsing grünkohl rosenkohl blumenkohl brokkoli broccoli romanesco chinakohl
        pak choi mangold spinat rucola rauke salat kopfsalat feldsalat eisbergsalat romanasalat römersalat blattsalat
        eichblattsalat pflücksalat buttersalat endivie endiviensalat radicchio chicorée salatherz romana lollo
        gurke salatgurke gewürzgurke essiggurke cornichon zucchini zucchino aubergine eierfrucht paprika paprikaschote paprikapulver spitzpaprika
        peperoni chili chilischote chiliflocken chilipulver jalapeño pimenton radieschen rettich daikon meerrettich wasabi spargel
        fenchel fenchelknolle artischocke artischockenherz avocado kürbis hokkaido butternut kürbisfleisch fruchtfleisch
        mais maiskolben maisgrieß polenta erbse kichererbse kidneybohne bohne butterbohne linse edamame okra süßkartoffel pastinake
        schwarzwurzel topinambur petersilienwurzel steckrübe ingwer ingwerwurzel galgant kurkuma zitronengras sprosse
        pilz champignon pfifferling steinpilz austernpilz kräuterseitling seitling shiitake morchel portobello egerling
        olive kaper kapern kräuter petersilie schnittlauch basilikum dill koriander koriandergrün minze oregano thymian rosmarin
        salbei majoran estragon kerbel kresse bohnenkraut lorbeer lorbeerblatt bärlauch liebstöckel zitronenmelisse
        kümmel kreuzkümmel cumin kardamom nelke gewürznelke piment muskat muskatnuss anis sternanis safran sumach senfkörner senfsaat
        wacholder wacholderbeere pfefferminze fenchelsamen korianderkörner
        zitrone zitronensaft zitronenabrieb zitronenschale zitronenzeste limette limettensaft orange orangensaft orangenschale
        mandarine grapefruit apfel apfelmus apfelsaft birne quitte banane ananas mango papaya kiwi granatapfel granatapfelkern feige
        dattel rosine sultanine korinthe cranberry pflaume zwetschge aprikose marille pfirsich nektarine kirsche erdbeere
        himbeere brombeere heidelbeere blaubeere johannisbeere stachelbeere preiselbeere holunderblüte holunderbeere beere traube weintraube melone
        wassermelone honigmelone rhabarber maracuja passionsfrucht litschi obst gemüse suppengrün suppengemüse
        marmelade konfitüre saft most
        kern nuss nüsse walnuss haselnuss erdnuss cashew cashewkern cashewnuss mandel mandelblättchen mandelstift pistazie pinienkern pekannuss paranuss macadamia marone
        esskastanie kastanie kürbiskern sonnenblumenkern sesam sesamsamen mohn leinsamen chiasamen chia kokosraspel kokosflocke kokosnuss kokosmilch
        kokoscreme kokossahne kokosfett kokosöl kokosblütenzucker erdnussbutter erdnussmus mandelmus cashewmus nussmus tahini tahin tahina kakaobutter
        reis basmatireis basmati jasminreis risottoreis arborio carnaroli wildreis milchreis reisnudel glasnudel reispapier reismehl maismehl
        mandelmehl kichererbsenmehl kokosmehl quinoa amaranth hirse buchweizen buchweizenmehl johannisbrotkernmehl guarkernmehl
        tofu sojabohne jackfruit tempeh nori algen mandelmilch sojamilch sojadrink sojajoghurt sojasahne mandeldrink reisdrink
        zuckerschote kaiserschote beifuß tamarinde tamarindenpaste palmzucker palmherz bambussprosse wasserkastanie
        knollen zwiebelring röschen petersilienwurzel brunnenkresse borretsch zitronenthymian lavendel curryblatt bockshornklee rosenwasser
        raps sonnenblume sonnenblumenöl erdnussöl sesamöl kräutersalz fruchtzucker rohrzucker puderzucker rohrohrzucker 
        """,
    # pflanzlich, aber bei Allergien aufs Etikett schauen
    "++?+": """senf ketchup currypulver curry backpulver haferflocken hafer hafermilch haferdrink hafersahne tamari hoisin
        räuchertofu hummus sambal sriracha harissa tabasco zaatar ajvar miso korn wodka gin rum whisky whiskey cognac
        weinbrand grappa calvados kirschwasser ouzo obstler limoncello tequila cola limonade tonic aroma mandelaroma rumaroma""",
    "++??": """gemüsebrühe gemüsefond gemüsebrühpulver gewürz gewürzmischung masala ras hanout tomatensauce tomatensoße pommes
        kroketten sojahack sojagranulat sojaschnetzel sojagulasch puddingpulver vanillepuddingpulver röstzwiebel tortillachips nachos
        mariniert gewürzt popcorn müsli sojacreme sojacuisine hafercuisine pflanzencreme pflanzendrink pflanzenmilch""",
    # Getreide
    "++-+": """mehl weizenmehl dinkelmehl roggenmehl vollkornmehl weizen dinkel roggen gerste graupe perlgraupe grünkern emmer einkorn seitan
        couscous bulgur grieß hartweizengrieß weichweizengrieß spaghetti penne fusilli farfalle rigatoni linguine makkaroni orecchiette conchiglie spirelli
        hartweizennudel filoteig yufkateig sojasauce sojasoße malz bier weißbier panko""",
    "++-?": "baguette ciabatta pizzateig hefeteig fladenbrot pita pinsateig bauernbrot roggenbrot sauerteig sauerteigbrot",
    "+?-+": "nudel pasta tagliatelle fettuccine pappardelle bandnudel lasagneplatte lasagneblätter lasagne suppennudel mienudel",
    "+?-?": """brot toast toastbrot weißbrot brötchen semmel burgerbrötchen semmelbrösel paniermehl brösel crouton croûton croutons croûtons spätzle gnocchi schupfnudel
        blätterteig strudelteig teig knödel zwieback keks waffel tortilla wrap wraps flammkuchenteig focaccia laugenstange brezel""",
    "+---": "brioche croissant butterkeks mürbeteig hefezopf panettone kuchenteig",
    "+--?": "löffelbiskuit biskuit löffelbiskuits eiernudel biskuitboden",
    # Wein wird oft mit Gelatine oder Eiweiß geklärt
    "+?++": "wein weißwein rotwein roséwein portwein sekt prosecco champagner sherry marsala madeira wermut cidre apfelwein",
    "+?+?": "margarine",
    "+???": """schokolade zartbitterschokolade kuvertüre zartbitterkuvertüre schokodrops marzipan nougat likör amaretto eis sorbet chips streusel
        zuckerstreusel kokosmakrone nussnougatcreme balsamicocreme kräuterlikör orangenlikör eierlikör aperol campari""",
    "????": """pesto currypaste sauce soße sosse creme paste aufstrich füllung kimchi antipasti ravioli tortellini maultasche piroggen frühlingsrolle
        brühwürfel suppenwürze fett bratfett""",
}

# Enthalten in einem Wort, egal an welcher Stelle: Art, Zeichen wie oben, Muster
TIERISCH = [
    ("fisch", "--?+", r"surimi|räucher(fisch|aal|lachs)|rollmops|bismarck|matjes|worcester|worchester|dashi|fisch(sauce|soße|stäb|frika|fond)"),
    ("fisch", "--++", r"lachs(?!schinken)|fisch|forelle|kabeljau|dorsch|seehecht|^hecht|zander|barsch|karpfen|saibling|heilbutt"
                      r"|steinbutt|seezunge|^schollen?(filet)?s?$|hering|matjes|makrele|sardine|sardelle|ans?chov|^thun$|^tuna|^aale?$|räucheraal"
                      r"|garnele|shrimp|scampi|prawn|krabbe|hummer(?!us)|languste|krebs|muschel|auster|pulpo|o[ck]topus"
                      r"|[ck]alamar|kalmar|sepia|kaviar|bottarga|bonito|meeresfr|^salmon|^fish"
                      r"|rotbarbe|dorade|wolfsbarsch|^welse?$|sprotte|pangasius|tilapia|^seeteufel"),
    # Verarbeitetes kann Gluten und Milchzucker enthalten, frisches Fleisch nicht
    ("fleisch", "--??", r"hack(steak|bäll|braten|masse)|^mett|speck|schinken|bacon|pancetta|guanciale|prosciutto|serrano|coppa"
                        r"|bresaola|salami|chorizo|nduja|mortadella|lyoner|merguez|salsicc|sucuk|[ck]aban|landjäger|wurst|würst"
                        r"|^wiener|wienerle|debre[cz]|frikadelle|bulette|^schnitzel$|roulade|kass?ele?r|^tatar$|gyros|döner|[ck]ebab"
                        r"|sülze|schmalz|^grieben|^braten(s|f|j)|^jus$|[cč]evap|^ham$|sausage|pulled"),
    ("fleisch", "--++", r"fleisch|geflügel|schwarte|hähnchen|hühn|huhn|hendl|poular|poulet|^pute|puten|truthahn|truthähn|^enten?$|^enten|flugente"
                        r"|^gans$|^gänse|rind(er|s|fl|fi|hack)|^rind$|schwein|^kalb|^kälb|^lamm|(?<!sch)(?<!f)lamm$|hammel"
                        r"|^ziegen(fl|ke|ra)|kaninchen|^hase$|^hasen(?!el)|^reh$|^reh(r|ke|fl|g|me)|hirsch|wildbret|wildgul|wildrag"
                        r"|^wild$|fasan|wachtel|^taube$|^hack$|hack$|hackfl|gehacktes|steak|gulasch|[ck]otelett|rippchen|spare|haxe"
                        r"|leber|^nieren?$|^zunge$|^bries$|knochen|^chicken|^beef|^pork|^lamb$|^turkey|^duck$|^veal|^meat"),
    ("gelatine", "--++", r"gelatine|gummibär|marshmallow"),
    # Diese Käse werden immer mit Lab aus Kälbermägen hergestellt
    ("hartkäse", "--+-", r"parmesan|parmigiano|grana$|padano|pecorino|manchego|gruy[eè]re|gorgonzola|roquefort"),
    ("brühe", "????", r"brühe$|fond$|bouillon$|consomm"),
    (None, "+-+-", r"milch|butter|käse|sahne|^rahm|rahm$|jogh?urt|yogh?urt|quark|mozzarella|burr?ata|^feta|ricotta|mascarpone"
                   r"|gouda|emment|cheddar|hallou?mi|schmand|cr[eè]me$|cr[eè]mefra|fra[iî]che|molke|kefir|topfen|obers$|^ghee$|skyr"
                   r"|camembert|^brie$|raclette|provolone|scamorza|taleggio|fontina|philadelphia|nutella|ayran|t[sz]atziki|cream|cheese|^milk"
                   r"|karamell|toffee|pudding$|béchamel|bechamel|feta$"),
    (None, "+-++", r"^ei$|^eier|^eiern$|^eigelb|^eiwei|^eiklar|^eidotter|^eischnee|dotter$|hühnerei|rührei|spiegelei|omelett|honig|^eggs?$|^honey$"),
    (None, "+-??", r"mayo|majo|aioli|hollandaise|remoulade|baiser|meringue"),
    (None, "++-+", r"weizen|dinkel|roggen|gerste|grünkern|seitan|couscous|bulgur|grieß"),
    (None, "+?-?", r"brot|brötchen|semmel|brösel|nudel|panier|teig$|mehl$"),
]
TIERISCH = [(art, zeichen, re.compile(muster)) for art, zeichen, muster in TIERISCH]

# Wörter, in denen die Muster oben etwas Falsches finden. Ohne Zeichen: sagt nichts über das Essen.
AUSNAHMEN = {
    "hühnerei": "+-++", "hühnereier": "+-++", "wachtelei": "+-++", "wachteleier": "+-++", "wachtelbohne": "++++",
    "butterschmalz": "+-+-", "lachsschinken": "--??", "muschelnudeln": "++-+", "muschelnudel": "++-+",
    "brotgewürz": "++??", "malzessig": "++-+", "leberkäse": "--??", "fleischkäse": "--??", "käsekrainer": "--??",
    "austernsauce": "--??", "austernsoße": "--??", "cashewkäse": "++??", "mehligkochend": "++++", "buttergemüse": "+-+-",
    "fleischbrühe": "--??", "hackbraten": "--??", "teigschaber": None, "butterbrotpapier": None,
    "brotscheibe": "+?-?", "rahmen": None, "fleischersatz": "++??", "fleischwolf": None, "fleischklopfer": None,
    "fischpfanne": None, "milchfrei": None, "knochenlos": None, "brotbackform": None, "hackbrett": None, "semmelknödel": "+--?",
    "schneidebrett": None, "honigmelone": "++++", "butterzart": None, "eiernudel": "+--?", "fleischig": None, "eierkocher": None,
    "nudelholz": None, "nudelwasser": None, "brotzeit": None, "knochenmark": "--++", "nudelsuppe": "??-?", "cremig": None,
    "johannisbrotkernmehl": "++++", "johannisbrot": "++++", "brotmesser": None, "nudelsieb": None, "teig": None, "milchig": None,
}
PFLANZENMILCH = re.compile(r"^(kokos|mandel|soja|reis|cashew|hafer|erbsen|haselnuss|dinkel|lupinen)-?"
                           r"(milch|drink|joghurt|jogurt|sahne|creme|cuisine|quark|butter|mus)s?$")
PFLANZENFLEISCH = re.compile(r"^(soja|veggie|tofu|linsen|seitan|pilz|gemüse|sellerie|kohlrabi|blumenkohl|kartoffel)-?"
                             r"(hack|schnitzel|steak|gulasch|geschnetzeltes|bratling|frikadellen?|würstchen|wurst|bolognese)$")

# "Salatblätter", "Kartoffelwürfel": Entscheidend ist das Wort davor
TEILSTUECK = re.compile(r"^(.{3,}?)(blatt|blätter|zweige?|stängel|würfel|scheiben?|ringe?|stücke?|streifen|hälften|spalten|pulver|fäden|flocken"
                        r"|schale|abrieb|saft|knollen?|zehen?|stangen?|kopf|köpfe)$")

# Mengen, Verpackungen und Ähnliches im Namen der Zutat
NEUTRAL = set("""oelek olek ulek dose dosen glas gläser bund pck packung päckchen stück stücke scheibe scheiben zehe zehen blatt blätter stange stangen
    zweig zweige stiel stiele kopf köpfe knolle knollen prise prisen spritzer schuss handvoll becher würfel tube flasche
    größe type typ m l xl s bio tk art sorte sorten abrieb schale saft zeste zesten zum für die den das der und oder mit
    von vom aus ohne nach bedarf belieben geschmack garnieren braten anbraten servieren bestreuen bestäuben dekorieren einfetten
    bestreichen form backen kochen dünsten topping deko garnitur ca etwas wenig rest bäcker markt supermarkt romano reggiano san marzano kalamata provence sel extra bianco rosso nero
    streifen ringe ringen hälften spalten stifte pulver flocken körner samen raspel kugel kugeln ernte region
    """.split())

WEGLASSBAR = re.compile(r"(?i)\boptional|nach belieben|nach wunsch|wer mag|wer möchte|kann man weglassen|auf wunsch")
WAHL = re.compile(r"\s+oder\s+|\s+bzw\.?\s+|\s*/\s*|[,(]?\s*(?:alternativ|wahlweise|ersatzweise)\b:?\s*(?:auch\s+)?(?:z\.\s?b\.\s*)?")
ALKOHOL = re.compile(r"wein$|^(bier|weißbier|altbier|rum|gin|wodka|vodka|whisk(e)?y|cognac|weinbrand|brandy|grappa|calvados|kirschwasser|"
                     r"sekt|prosecco|champagner|sherry|marsala|madeira|wermut|amaretto|ouzo|raki|tequila|aperol|campari|limoncello|"
                     r"cidre|obstler|korn|cointreau|kahlua|baileys)$|likör$")
SAISON = [
    ("Frühling", r"spargel$|^bärlauch|rhabarber$|^waldmeister$"),
    ("Sommer", r"^erdbeeren?$|^himbeeren?$|^brombeeren?$|johannisbeeren?$|^stachelbeeren?$|kirschen?$|^aprikosen?$|^marillen?$"
               r"|pfirsiche?$|^nektarinen?$|^wassermelonen?$|^maiskolben$|^holunderblüten?$"),
    ("Herbst", r"kürbis(se)?$|^hokkaido$|^butternut$|^maronen?$|kastanien?$|^pfifferlinge?$|^steinpilze?$|zwetschgen?$|^quitten?$"
               r"|^pflaumen?$|^federweißer$"),
    ("Winter", r"^grünkohl$|^rosenkohl$|^wirsing$|^schwarzwurzeln?$|^steckrüben?$|^lebkuchen|^spekulatius|^glühwein"),
]
SAISON = [(name, re.compile(muster)) for name, muster in SAISON]
HALTBAR = re.compile(r"(?i)\btk\b|tiefgekühlt|gefroren|getrocknet|\bdosen?\b|\bglas\b|eingelegt|konserve")

# "Roter", "Rote", "Tiroler": am Anfang einer Zutat großgeschrieben, aber kein Lebensmittel
EIGENSCHAFT = re.compile(r"[^\W\d_]+(e|er|es|en)")
GERICHTSTEIL = re.compile(r"(soße|soßen|sosse|sauce|saucen|creme|paste|füllung|aufstrich|salat|fett|gewürz|gewürze|gewürzen)$")
# Damit meint die Anleitung das Fleisch, die Brühe usw. aus der Zutatenliste
SAMMELWORT = set("""fleisch hackfleisch hack braten fleischstücke fleischwürfel fleischscheiben filet filets steak steaks geflügel wurst
    würstchen wurstscheiben würstchenscheiben fisch fischfilet fischfilets fischstücke brühe fond käse hackmasse hackbällchen
    """.split())
WORT = re.compile(r"[^\W\d_]+(?:-[^\W\d_]+)*-?")


# --- Einzelne Wörter -----------------------------------------------------------

BEKANNT = {wort: zeichen for zeichen, liste in LEXIKON.items() for wort in liste.split()}
LAENGE = max(map(len, BEKANNT))


def formen(wort):
    """Das Wort selbst und mögliche Grundformen: "Tomaten" -> tomate, "Lorbeerblätter" -> lorbeerblatt."""
    ergebnis = [wort] + [wort[:-len(endung)] for endung in ("n", "en", "e", "er", "s", "es", "nen")
                         if wort.endswith(endung) and len(wort) - len(endung) >= 3]
    umlaute = str.maketrans("äöü", "aou")
    return list(dict.fromkeys(ergebnis + [form.translate(umlaute) for form in ergebnis]))


def schlechter(a, b):
    """Das jeweils ungünstigere Zeichen: "-" vor "?" vor "+"."""
    return "".join(min(x, y, key="-?+".index) for x, y in zip(a, b))


def nachschlagen(wort):
    """Gibt (Zeichen, Art) für ein einzelnes Wort zurück oder None, wenn es unbekannt ist."""
    wort = wort.lower().strip("-")
    for form in formen(wort):
        if form in AUSNAHMEN:
            return AUSNAHMEN[form] and (AUSNAHMEN[form], "fleisch" if AUSNAHMEN[form].startswith("-") else None)
    for form in formen(wort):
        if form in BEKANNT:
            return BEKANNT[form], None
    if "-" in wort and not PFLANZENMILCH.match(wort) and not PFLANZENFLEISCH.match(wort):
        funde = [nachschlagen(teil) or ("????", None) for teil in wort.split("-") if teil and teil not in NEUTRAL]
        if not funde:
            return None
        zeichen = funde[0][0]
        for fund in funde[1:]:
            zeichen = schlechter(zeichen, fund[0])
        return zeichen, next((art for _, art in funde if art), None)
    if PFLANZENMILCH.match(wort):
        return ("++-+" if wort.startswith("dinkel") else "++?+"), None
    if PFLANZENFLEISCH.match(wort) or wort.endswith("gewürz"):      # auch "Gyrosgewürz"
        return "++??", None
    gesamt, art = None, None
    for kandidat, zeichen, muster in TIERISCH:
        if muster.search(wort):
            gesamt = schlechter(gesamt, zeichen) if gesamt else zeichen
            art = art or kandidat       # "Rinderbrühe" bleibt Fleisch
    ende = None
    for form in formen(wort):
        for start in range(max(1, len(form) - LAENGE), len(form) - 1):
            rest = form[start:]
            if rest in BEKANNT and (len(rest) >= 4 or rest == "öl"):
                if not ende or len(rest) > laenge:
                    ende, laenge = BEKANNT[rest], len(rest)
                break
    if ende and wort.endswith(("salat", "salate")):
        ende = "????"       # "Nudelsalat" ist kein Blattsalat
    if gesamt and ende:
        return schlechter(gesamt, ende), art
    if gesamt or ende:
        return gesamt or ende, art
    teil = TEILSTUECK.match(wort)
    return nachschlagen(teil[1]) if teil else None


def woerter(text):
    text = re.sub(r"\b[zZ]\.\s?B\.", " ", unicodedata.normalize("NFC", text))
    return [wort for wort in WORT.findall(text) if len(wort) > 1]


# --- Zutaten -------------------------------------------------------------------

def ergaenzen(teile):
    """Vervollständigt "Gemüse- oder Rinderbrühe" zu "Gemüsebrühe", "Rinderbrühe" und "roter oder weißer Pfeffer"."""
    ganz = " ".join(teile[-1].split())
    teile = [f"{t.strip()} {ganz.split()[-1]}" if t is not teile[-1] and EIGENSCHAFT.fullmatch(t.strip())
             and not nachschlagen(t.strip()) else t for t in teile]
    grundwort = re.search(r"(?i)(brühe|fond|milch|öl|essig|sahne|hack|hackfleisch|filet|sauce|soße|nudeln|mehl|senf|käse|wurst|würstchen)\b", ganz)
    return [re.sub(r"-$", grundwort[1].lower(), t.strip()) if grundwort and t.strip().endswith("-") else t for t in teile]


class Zutat:
    def __init__(self, name, notiz=""):
        self.name = " ".join(name.split())
        self.notiz = notiz
        self.weglassbar = bool(WEGLASSBAR.search(f"{name} {notiz}"))
        text = f"{name}, {notiz}" if re.match(r"(?i)\s*(oder|alternativ|bzw|wahlweise|ersatzweise)\b", notiz) else name
        text = re.sub(r",\s*(?=oder\b|bzw\b)", " ", text)
        teile = [t for t in WAHL.split(text) if t and re.search(r"\w", t)] or [text]
        self.auswahl = [(t.strip(" ,()"), *self.beurteilen(t)) for t in ergaenzen(teile)]
        self.zeichen = self.auswahl[0][1]
        for _, zeichen, _ in self.auswahl[1:]:
            self.zeichen = schlechter(self.zeichen, zeichen)
        # Notizen müssen nicht ganz verstanden werden, dürfen aber nichts verschlechtern
        for wort in woerter(ohne_verneinung(notiz)):
            fund = nachschlagen(wort)
            if fund and "-" in fund[0]:
                self.zeichen = schlechter(self.zeichen, fund[0])
        arten = [art for _, _, art in self.auswahl]
        self.art = next((a for a in arten if a), None)
        # Das Original lässt selbst die Wahl: "Gemüse- oder Rinderbrühe"
        self.vegetarische_wahl = next((t for t, z, _ in self.auswahl if z[0] == "+"), None) if len(self.auswahl) > 1 else None

    @staticmethod
    def beurteilen(text):
        if re.search(r"(?i)\b(vegan|pflanzlich)", text):
            return "++??", None
        if re.search(r"(?i)\b(vegetarisch|veggie)", text):
            return "+???", None
        text = ohne_verneinung(text)
        gefunden = [w for w in woerter(text) if w.lower().strip("-") not in NEUTRAL]
        # Zutaten sind Hauptwörter. Eigenschaften wie "frisch" dürfen unbekannt sein.
        haupt = [w for w in gefunden if w[0].isupper()] or gefunden
        zeichen, art, bekannt = "++++", None, False
        for wort in gefunden:
            fund = nachschlagen(wort)
            if fund:
                bekannt = True
                zeichen, art = schlechter(zeichen, fund[0]), art or fund[1]
            elif wort in haupt and not (wort == gefunden[0] != haupt[-1] and EIGENSCHAFT.fullmatch(wort)):
                zeichen = schlechter(zeichen, "????")
        return (zeichen if bekannt else "????"), art


def ohne_verneinung(text):
    return re.sub(r"(?i)\b(ohne|kein\w*)\s+[^\W\d_]+", " ", text)


# --- Ganzes Rezept -------------------------------------------------------------

class Befund:
    """Was sich aus Zutaten und Text eines Rezepts sicher sagen lässt."""

    def __init__(self, zutaten, text, vollstaendig=True, titel=""):
        self.zutaten = [Zutat(name, notiz) for name, notiz in zutaten if name.strip()]
        self.gruende = [[], [], [], []]
        for z in self.zutaten:
            for i, zeichen in enumerate(z.zeichen):
                if zeichen != "+":
                    self.gruende[i].append(z.name)
        genannt = {w.lower().strip("-") for z in self.zutaten for w in woerter(f"{z.name} {z.notiz}")}
        self.nur_im_text = []
        arten = {z.art for z in self.zutaten if z.art}
        tierische = [w.lower() for z in self.zutaten if z.zeichen[0] == "-" for w in woerter(z.name) if len(w) >= 4]
        titelwoerter = {w.lower() for w in woerter(titel)}
        for wort in dict.fromkeys(woerter(ohne_verneinung(text))):
            klein = wort.lower().strip("-")
            # "Milch" in der Anleitung meint die "Kokosmilch" aus der Zutatenliste
            if any(g.endswith(f) for g in genannt for f in formen(klein) if len(f) >= 2):
                continue
            fund = nachschlagen(wort)
            if not fund or not (wort[0].isupper() or fund[1]):
                continue
            # "Parmesanhobel" oder der Titel "Rindergulasch" sind schon durch die Zutat erfasst
            if fund[1] in arten and (klein in SAMMELWORT or klein in titelwoerter
                                     or any(klein in t for t in tierische if len(klein) >= 4)
                                     or any(f in klein for t in tierische for f in formen(t) if len(f) >= 4)):
                continue
            # "Soße" oder der Titel "Obstsalat" meinen das Gericht selbst, "mit Brot servieren" dagegen zählt
            selbst = klein in titelwoerter or GERICHTSTEIL.search(klein)
            for i, zeichen in enumerate(fund[0]):
                if zeichen == "-" or zeichen == "?" and (i >= 2 and not selbst or fund[1] == "brühe"):
                    self.gruende[i].append(wort)
                    if i == 0:
                        self.nur_im_text.append(wort)
        if not vollstaendig or len(self.zutaten) < 2:
            for liste in self.gruende:
                liste.append("Zutatenliste unvollständig")

    def sicher(self, i):
        return not self.gruende[i]

    def enthaelt(self, art):
        return any(z.art == art and not z.vegetarische_wahl and not z.weglassbar
                   and not re.search(r"(?i)worch?ester", z.name) for z in self.zutaten)

    def hindernisse(self):
        """Zutaten, die ein sonst vegetarisches Gericht verhindern, oder None, wenn das unklar ist."""
        if self.nur_im_text or "Zutatenliste unvollständig" in self.gruende[0]:
            return None
        offen = [z for z in self.zutaten if z.zeichen[0] != "+"]
        return offen if all(z.art for z in offen) else None


def saison(zutaten):
    funde = {name for z in zutaten if not HALTBAR.search(f"{z.name} {z.notiz}")
             for wort in woerter(z.name) for name, muster in SAISON if muster.search(wort.lower())}
    return list(funde) if len(funde) == 1 else []       # Spargel mit Kürbis sagt nichts aus


def ist_schnell(arbeitszeit, wartezeit, anleitung):
    """Nur wenn das Rezept eine Zeit nennt und die Anleitung ihr nicht widerspricht."""
    if not 0 < arbeitszeit + wartezeit <= SCHNELL_MINUTEN:
        return False
    if re.search(r"(?i)\bstunden?\b|\bstd\b|über nacht|am vortag|am nächsten tag", anleitung):
        return False
    return all(int(m) <= SCHNELL_MINUTEN for m in re.findall(r"(\d+)\s*min", anleitung.lower()))


def fuer_viele(portionen, einheit):
    return portionen >= VIELE_PERSONEN and bool(re.search(r"(?i)person|portion|gäste|leute|esser", einheit))


def vergeben(befund, *, gericht="", kueche="", arbeitszeit=0, wartezeit=0, portionen=0, einheit="", anleitung=""):
    """Alle Tags außer dem Vorschlag, in fester Reihenfolge."""
    tags = [tag for tag in (gericht, kueche) if tag in GERICHTE + KUECHEN]
    if befund.sicher(1) and befund.sicher(0):
        tags.append("vegan")
    if befund.sicher(0):
        tags.append("vegetarisch")
    if befund.enthaelt("fleisch"):
        tags.append("mit Fleisch")
    if befund.enthaelt("fisch"):
        tags.append("mit Fisch")
    if befund.sicher(2):
        tags.append("glutenfrei")
    if befund.sicher(3):
        tags.append("laktosefrei")
    if any(ALKOHOL.search(w.lower()) for z in befund.zutaten if not re.search("(?i)alkoholfrei", f"{z.name} {z.notiz}")
           for w in woerter(z.name)):
        tags.append("mit Alkohol")
    tags += saison(befund.zutaten)
    if ist_schnell(arbeitszeit, wartezeit, anleitung):
        tags.append("schnell")
    if fuer_viele(portionen, einheit):
        tags.append("für viele")
    return tags


# --- Vorschlag für eine fleischfreie Fassung -------------------------------------

# Dafür gibt es einen festen Ersatz, das Modell muss nichts entscheiden. Fisch nur als Würze:
# Ein Gericht, in dem Fisch oder Meeresfrüchte die Hauptsache sind, bekommt keinen Vorschlag.
FESTER_ERSATZ = [
    (r"worch?ester", "Sojasauce"),
    (r"fischsauce|fischsoße", "Sojasauce"),
    (r"sardelle|an(ch|sch)ov", "mehr Kapern und etwas Salz"),
    (r"brühe|fond\b|bouillon|dashi", "Gemüsebrühe"),
    (r"gelatine", "Agar-Agar (Menge laut Packung)"),
    (r"schweineschmalz|gänseschmalz|griebenschmalz|^schmalz", "Butterschmalz"),
    (r"parmesan|parmigiano|grana|padano|pecorino|manchego|gruy|gorgonzola|roquefort",
     "Käse ohne tierisches Lab (steht auf der Packung)"),
]
# Aus dieser Liste wählt das Modell. Frei formuliert schlägt es auch Unpassendes vor.
ERSATZ = ["Räuchertofu", "Tofu", "Sojahack", "Linsen", "Sojageschnetzeltes", "Seitan", "Jackfruit",
          "Pilze", "Kichererbsen", "Grillkäse", "vegetarische Würstchen"]


def feste_vorschlaege(hindernisse):
    """Trennt in [(Zutat, Ersatz)] und die Zutaten, zu denen das Modell gefragt werden muss."""
    fertig, offen = [], []
    for z in hindernisse:
        ersatz = next((e for muster, e in FESTER_ERSATZ if re.search(muster, z.name.lower())), None)
        if z.vegetarische_wahl:
            fertig.append((z, z.vegetarische_wahl))
        elif z.weglassbar:
            fertig.append((z, None))
        elif ersatz:
            fertig.append((z, ersatz))
        else:
            offen.append(z)
    return fertig, offen


def vorschlag_text(paare):
    zeilen = []
    for z, ersatz in paare:
        if z.vegetarische_wahl:
            zeilen.append(f"- {ersatz} nehmen, das Rezept lässt die Wahl")
        else:
            zeilen.append(f"- {ersatz} statt {z.name}" if ersatz else f"- {z.name} weglassen")
    return ("Automatischer Vorschlag, steht nicht im Originalrezept. So wird das Gericht vegetarisch:\n\n"
            + "\n".join(dict.fromkeys(zeilen)))


def hinweis(befund):
    """Erklärt in einer Zeile, warum ein Ernährungs-Tag fehlt. Bei Fleisch und Fisch ist es offensichtlich."""
    teile = []
    for i, name in enumerate(("vegetarisch", "vegan", "glutenfrei", "laktosefrei")):
        if befund.sicher(i) or i < 2 and (befund.enthaelt("fleisch") or befund.enthaelt("fisch")):
            continue
        gruende = list(dict.fromkeys(befund.gruende[i]))
        teile.append(f"{name} wegen {', '.join(gruende[:3])}{' …' if len(gruende) > 3 else ''}")
    return f"Nicht vergeben: {'; '.join(teile)}" if teile else ""


def verfeinern(zutat, ersatz):
    """Bessert die Wahl des Modells nach, wo es eine eindeutig passendere gibt."""
    if ersatz == "Tofu" and re.search(r"(?i)speck|bacon|pancetta|guanciale|schinken", zutat):
        return "Räuchertofu"
    if ersatz == "Sojahack" and not re.search(r"(?i)hack|^mett", zutat):
        return "Sojageschnetzeltes"
    return ersatz

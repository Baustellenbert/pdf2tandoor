// Prüft das Senden in Paketen, das Importprotokoll, das Aufbewahren der Liste und die Seitenauswahl. Braucht kein Tandoor.
// Ausführen (aus dem Ordner app):
//   xcrun swiftc -swift-version 5 -o "$TMPDIR/versand-test" Modelle.swift Versand.swift Liste.swift LMStudio.swift Links.swift TandoorDaten.swift tests/versand/main.swift
//   "$TMPDIR/versand-test"
import Foundation

var fehler = 0
var pruefungen = 0

func pruefe(_ bedingung: Bool, _ beschreibung: String, line: Int = #line) {
    pruefungen += 1
    if !bedingung {
        fehler += 1
        print("FEHLER (Zeile \(line)): \(beschreibung)")
    }
}

func rezept(_ name: String, bild: Int = 0) -> Ergebnis {
    let schritt = Schritt(name: "", instruction: "Kochen", ingredients: [], time: 0, order: 0, show_as_header: false, show_ingredients_table: true)
    return Ergebnis(recipe: Rezept(name: name, description: "", keywords: [], steps: [schritt], working_time: 0, waiting_time: 0,
                                   internal: true, servings: 2, servings_text: ""),
                    photo: bild > 0 ? String(repeating: "A", count: bild) : nil, hints: [], tag_info: "")
}

/// Spielt Tandoor: vergibt ids, überspringt bekannte Namen und schreibt das Protokoll wie das echte.
final class Attrappe {
    var namen: [String] = []
    var pakete: [Int] = []
    var hoechstens = Int.max        // größere Pakete lehnt der Webserver ab
    var abbruchNach = Int.max

    func importieren(_ rezepte: [Ergebnis]) throws -> Importergebnis {
        if rezepte.count > hoechstens { throw TandoorFehler("zu groß", zuGross: true) }
        if pakete.count >= abbruchNach { throw TandoorFehler("nicht erreichbar") }
        pakete.append(rezepte.count)
        var zeilen: [String] = [], doppelt: [String] = [], neu = 0
        for name in rezepte.map(\.tandoorName) {
            zeilen.append("\(100 + namen.count) - \(name)")
            if namen.contains(name) { doppelt.append(name) } else { namen.append(name); neu += 1 }
        }
        if !doppelt.isEmpty { zeilen.append("Die folgenden Rezepte wurden ignoriert, da sie bereits vorhanden sind: \(doppelt.joined(separator: ", "))") }
        zeilen.append("\n\(neu) Rezepte importiert.")
        return .auswerten(zeilen.joined(separator: "\n"), namen: rezepte.map(\.tandoorName))
    }
}

@MainActor
func senden(_ rezepte: inout [Ergebnis], _ tandoor: Attrappe, _ paket: Paketversand = Paketversand()) async -> (ergebnis: Importergebnis, abbruch: Error?, stand: [Int]) {
    var stand: [Int] = [], gemerkt: [UUID: Versand] = [:]
    let antwort = await paket.senden(rezepte.filter(\.mussGesendetWerden)) { try tandoor.importieren($0) } angekommen: {
        gemerkt.merge($0) { $1 }
        stand.append($1)
    }
    for i in rezepte.indices { if let v = gemerkt[rezepte[i].id] { rezepte[i].versand = v } }
    return (antwort.ergebnis, antwort.abbruch, stand)
}

// 1. Aufteilen nach Anzahl und Größe
do {
    var liste = (1...23).map { rezept("Rezept \($0)") }
    let t = Attrappe()
    let a = await senden(&liste, t)
    pruefe(t.pakete == [10, 10, 3], "23 Rezepte in drei Paketen, war \(t.pakete)")
    pruefe(a.stand == [10, 20, 23], "Fortschritt \(a.stand)")
    pruefe(a.ergebnis.neu == 23 && a.abbruch == nil, "Alle neu")
    pruefe(liste.allSatisfy { $0.versand?.neu == true && !$0.mussGesendetWerden }, "Alle gemerkt")
    pruefe(liste[11].versand?.id == 111, "id aus dem Protokoll: \(String(describing: liste[11].versand))")

    let nochmal = await senden(&liste, t)
    pruefe(t.pakete.count == 3 && nochmal.ergebnis == Importergebnis(), "Zweites Senden überträgt nichts")
    liste[0].recipe.name = "Umbenannt"
    _ = await senden(&liste, t)
    pruefe(t.pakete.count == 3, "Gesendetes und dann umbenanntes Rezept wird nicht doppelt angelegt")

    var gross = (1...4).map { rezept("Groß \($0)", bild: 6_000_000) }      // je 4,5 MB
    let g = Attrappe()
    _ = await senden(&gross, g)
    pruefe(g.pakete == [2, 2], "Große Bilder: höchstens 10 MB je Paket, war \(g.pakete)")
    var riesig = [rezept("Riesig", bild: 20_000_000), rezept("Klein")]
    let r = Attrappe()
    _ = await senden(&riesig, r)
    pruefe(r.pakete == [1, 1], "Ein einzelnes großes Rezept geht allein, war \(r.pakete)")
}

// 2. Webserver lehnt große Pakete ab: kleiner versuchen, nichts verlieren
do {
    var liste = (1...12).map { rezept("Rezept \($0)") }
    let t = Attrappe()
    t.hoechstens = 3
    let a = await senden(&liste, t)
    pruefe(t.pakete == [2, 2, 2, 2, 2, 2], "Pakete werden halbiert, war \(t.pakete)")
    pruefe(a.ergebnis.neu == 12 && a.ergebnis.fehler == nil, "Trotzdem alle angekommen")
    var keins = [rezept("A"), rezept("B")]
    t.hoechstens = 0
    let b = await senden(&keins, t)
    pruefe(b.abbruch == nil && b.ergebnis.fehler?.contains("„B“") == true && keins.allSatisfy(\.mussGesendetWerden), "Auch allein zu groß: gemeldet, bleibt offen")
}

// 3. Verbindung bricht ab: Danach geht nur der Rest hinaus
do {
    var liste = (1...25).map { rezept("Rezept \($0)") }
    let t = Attrappe()
    t.abbruchNach = 1
    let a = await senden(&liste, t)
    pruefe(a.abbruch != nil && a.ergebnis.neu == 10, "Abbruch nach dem ersten Paket")
    pruefe(liste.filter(\.mussGesendetWerden).count == 15, "15 bleiben offen")
    t.abbruchNach = .max
    let b = await senden(&liste, t)
    pruefe(b.ergebnis.neu == 15 && b.ergebnis.vorhanden.isEmpty && t.namen.count == 25, "Der Rest kommt an, nichts doppelt")
}

// 4. Übersprungene Rezepte
do {
    let t = Attrappe()
    t.namen = ["Rote Suppe"]
    var liste = [rezept("Suppe"), rezept("Rote  Suppe ")]
    let a = await senden(&liste, t)
    pruefe(a.ergebnis.vorhanden == ["Rote Suppe"], "Nur ganze Namen zählen als vorhanden, war \(a.ergebnis.vorhanden)")
    pruefe(liste[0].versand?.neu == true && liste[1].versand?.neu == false, "Neu und übersprungen unterschieden")
    pruefe(!liste[1].mussGesendetWerden, "Unverändert: nicht noch einmal senden")
    liste[1].recipe.name = "Rote Suppe von Oma"
    pruefe(liste[1].mussGesendetWerden, "Umbenannt: noch einmal senden")
    _ = await senden(&liste, t)
    pruefe(t.namen.last == "Rote Suppe von Oma", "Umbenanntes kommt an")
}

// 5. Fehler im Protokoll: Was fehlt, bleibt offen
do {
    let rezepte = [rezept("A"), rezept("B")]
    let stand = Importergebnis.auswerten("1 - A\n--------------------\nERROR \nKeyError: name\n--------------------\n1 recipes imported.", namen: ["A", "B"])
    let v = stand.versand(fuer: rezepte)
    pruefe(stand.fehler?.contains("KeyError") == true, "Fehler gelesen: \(stand.fehler ?? "-")")
    pruefe(v[rezepte[0].id]?.id == 1 && v[rezepte[1].id] == nil, "Nur A gilt als angekommen")
}
pruefe(rezept("  ").tandoorName == "Unbenanntes Rezept", "Leerer Name")
pruefe(rezept(String(repeating: "x", count: 200)).tandoorName.unicodeScalars.count == 128, "Langer Name gekürzt")

// 6. Kochbuch
do {
    var e = rezept("A")
    let buch = Kochbuch(id: 1, name: "Oma")
    pruefe(!e.mussEinsortiertWerden(in: buch), "Ungesendet: noch nicht einsortieren")
    e.versand = Versand(id: 1, name: "A", neu: true, buch: nil)
    pruefe(e.mussEinsortiertWerden(in: buch) && !e.mussEinsortiertWerden(in: nil), "Gesendet, aber nicht im Buch")
    e.versand?.buch = buch
    pruefe(!e.mussEinsortiertWerden(in: buch) && e.mussEinsortiertWerden(in: Kochbuch(id: 2, name: "Neu")), "Im Buch, bei anderem Buch wieder offen")
}

// 7. Die Liste übersteht einen Neustart
do {
    let ordner = FileManager.default.temporaryDirectory.appendingPathComponent("versand-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: ordner) }
    let speicher = ListenSpeicher(ordner)
    func auftrag(_ name: String) throws -> Auftrag {
        let id = UUID()
        try FileManager.default.createDirectory(at: speicher.ordner(id), withIntermediateDirectories: true)
        let kopie = speicher.ordner(id).appendingPathComponent("1.pdf")
        try Data("x".utf8).write(to: kopie)
        return Auftrag(id: id, dateien: [URL(fileURLWithPath: "/tmp/\(name).pdf")], kopien: [kopie])
    }
    var liste = [try auftrag("offen"), try auftrag("fertig"), try auftrag("gesendet"), try auftrag("kaputt"), try auftrag("weg")]
    liste[0].stand = .laeuft
    liste[0].seiten = "3-5"
    liste[1].stand = .fertig
    liste[1].ergebnisse = [rezept("Suppe", bild: 10), rezept("Salat")]
    liste[1].ergebnisse[0].versand = Versand(id: 7, name: "Suppe", neu: true)
    liste[1].kochbuch = Kochbuch(id: 3, name: "Oma")
    liste[2].stand = .fertig
    liste[2].ergebnisse = [rezept("Brot")]
    liste[2].ergebnisse[0].versand = Versand(id: 8, name: "Brot", neu: true)
    liste[3].stand = .fehler("Kein Rezept gefunden")
    try speicher.sichern(liste)
    let weg = liste.removeLast()
    liste[1].ergebnisse[1].recipe.name = "Gurkensalat"
    try speicher.sichern(liste)
    pruefe(!FileManager.default.fileExists(atPath: speicher.ordner(weg.id).path), "Ordner des entfernten Auftrags ist weg")
    try FileManager.default.createDirectory(at: ordner.appendingPathComponent(UUID().uuidString), withIntermediateDirectories: true)

    let neu = ListenSpeicher(ordner).laden()
    pruefe(neu.map(\.id) == [liste[0].id, liste[1].id, liste[3].id], "Reihenfolge, ohne Erledigtes")
    pruefe(neu[0].stand == .wartet && neu[0].seiten == "3-5" && neu[0].titel == "offen.pdf (Seiten 3-5)", "Angefangenes wartet wieder")
    pruefe(neu[0].kopien.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "Kopie des Originals ist da")
    pruefe(neu[1].ergebnisse.map(\.recipe.name) == ["Suppe", "Gurkensalat"] && neu[1].ergebnisse[0].photo?.count == 10, "Rezepte mit Änderung und Bild")
    pruefe(neu[1].ergebnisse.map { $0.versand?.id } == [7, nil] && neu[1].kochbuch?.name == "Oma", "Versand und Kochbuch")
    pruefe(neu[2].stand == .fehler("Kein Rezept gefunden"), "Fehler bleibt")
    pruefe(!FileManager.default.fileExists(atPath: speicher.ordner(liste[2].id).path), "Erledigtes ist aufgeräumt")

    var video = Auftrag(dateien: [], kopien: [], link: URL(string: "https://www.instagram.com/reel/abc/")!)
    video.stand = .laeuft
    video.fortschritt = "Video wird geladen"
    try speicher.sichern([video])
    let wieder = ListenSpeicher(ordner).laden().first { $0.id == video.id }
    pruefe(wieder?.quellen == ["https://www.instagram.com/reel/abc/"] && wieder?.titel == "Link zu www.instagram.com", "Link übersteht den Neustart")
    pruefe(wieder?.stand == .wartet && wieder?.fortschritt == nil, "Angefangener Link wartet wieder")

    // Einträge von Version 1.4 kennen das Feld link noch nicht
    let datei = speicher.ordner(video.id).appendingPathComponent("auftrag.json")
    var alt = try JSONSerialization.jsonObject(with: Data(contentsOf: datei)) as! [String: Any]
    alt["link"] = nil
    try JSONSerialization.data(withJSONObject: alt).write(to: datei)
    pruefe(ListenSpeicher(ordner).laden().contains { $0.id == video.id && $0.link == nil }, "Alte Liste bleibt lesbar")
}

// Neu lesen mit einem anderen Modell: Beide Fassungen bleiben, auch über einen Neustart, und ein Fehlschlag ändert nichts
do {
    let ordner = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: ordner) }
    var alt = rezept("Alt")
    alt.versand = Versand(id: 7, name: "Alt", neu: true)
    var auftrag = Auftrag(dateien: [], kopien: [], link: URL(string: "https://youtu.be/abc")!)
    pruefe(auftrag.gelesen([alt], .fertig) == nil && auftrag.vorher.isEmpty, "Beim ersten Lesen gibt es keine andere Fassung")
    auftrag.modell = "klein"
    pruefe(auftrag.gelesen([], .fehler("Kaputt")) == "Kaputt", "Der Grund wird gemeldet")
    pruefe(auftrag.stand == .fertig && auftrag.ergebnisse.map(\.recipe.name) == ["Alt"] && auftrag.modell == nil, "Bisherige Fassung bleibt")
    pruefe(auftrag.gelesen([rezept("Neu")], .fertig) == nil && auftrag.vorher.map(\.recipe.name) == ["Alt"], "Alte Fassung aufgehoben")
    try ListenSpeicher(ordner).sichern([auftrag])
    var wieder = ListenSpeicher(ordner).laden()[0]
    wieder.tauschen()
    pruefe(wieder.ergebnisse.map(\.recipe.name) == ["Alt"] && wieder.ergebnisse[0].versand?.id == 7 && wieder.vorher.map(\.recipe.name) == ["Neu"],
           "Nach dem Neustart lässt sich zurücktauschen")
}

// Mehrere Links auf einmal
do {
    let text = "https://youtu.be/a https://youtu.be/b\n\nSchau mal: https://www.tiktok.com/@x/video/1 mehr auf https://werbung.example\nhttps://youtu.be/a"
    pruefe(Links.liste(in: text).map(\.absoluteString) == ["https://youtu.be/a", "https://youtu.be/b", "https://www.tiktok.com/@x/video/1"], "Liste mit Links")
    pruefe(Links.liste(in: "kein Link").isEmpty && Links.erster(in: "siehe youtu.be/abc")?.host() == "youtu.be", "Ohne Link und ohne https")
}

// Nährwerte: Nur Ausgewähltes und Gewogenes wird eingetragen
do {
    let daten = Data("""
    {"rezept": {"id": 1, "name": "x"}, "neue_arten": [], "teilweise": [], "werte": [],
     "zutaten": [{"food": 1, "name": "Mehl", "fdc_id": 5, "auswahl": [{"fdc_id": 5, "text": "Flour"}]}, {"food": 2, "name": "X", "fdc_id": null, "auswahl": []}],
     "gewichte": [{"food": 1, "name": "Mehl", "einheit": "EL", "zutaten": [3], "gramm": 10}, {"food": 2, "name": "X", "einheit": null, "zutaten": [4], "gramm": null}]}
    """.utf8)
    let auftrag = try JSONDecoder().decode(NaehrwertVorschlag.self, from: daten).auftrag(rezept: 1)
    pruefe(auftrag == NaehrwertAuftrag(id: 1, zutaten: [.init(food: 1, fdc_id: 5)], gewichte: [.init(food: 1, zutaten: [3], gramm: 10)]), "Auftrag für Nährwerte")
}

// 8. Die Engine bekommt das Feld versand nicht zu sehen
var mitVersand = rezept("A")
mitVersand.versand = Versand(id: 1, name: "A", neu: true)
let text = String(decoding: try JSONEncoder().encode(mitVersand), as: UTF8.self)
pruefe(!text.contains("versand"), "Kein versand im JSON für die Engine")
mitVersand.recipe.source_url = "https://youtu.be/abc"
let zurueck = try JSONDecoder().decode(Ergebnis.self, from: JSONEncoder().encode(mitVersand))
pruefe(zurueck.recipe.source_url == "https://youtu.be/abc", "Die Quelle geht mit an Tandoor")

// 9. Seitenauswahl
for (eingabe, soll) in [("3", "3"), ("12-15, 20", "12-15,20"), ("1 – 4", "1-4"), ("", nil), ("0", nil), ("5-3", nil), ("99", nil),
                        ("1,,2", nil), ("a", nil), ("1-2-3", nil), ("-3", nil), ("1-", nil)] as [(String, String?)] {
    pruefe(SeitenFrage.auswahl(eingabe, anzahl: 30) == soll, "Seiten „\(eingabe)“ → \(SeitenFrage.auswahl(eingabe, anzahl: 30) ?? "nil")")
}

// 10. Zutaten zurück in den ersten Schritt
do {
    func z(_ name: String, kopf: Bool = false) -> Zutat {
        Zutat(food: kopf ? nil : Benannt(name: name), unit: nil, amount: 1, note: kopf ? name : "", order: 0, is_header: kopf, no_amount: kopf)
    }
    var r = rezept("A").recipe
    r.steps.append(r.steps[0])
    r.steps[0].ingredients = [z("Salz"), z("Teig", kopf: true), z("Mehl")]
    r.steps[1].ingredients = [z("Öl"), z("Teig", kopf: true), z("Eier"), z("Guss", kopf: true), z("Sahne")]
    r.zutatenZusammenlegen()
    pruefe(r.steps[0].ingredients.map { $0.is_header ? "[\($0.note)]" : $0.nameText } == ["Salz", "Öl", "[Teig]", "Mehl", "Eier", "[Guss]", "Sahne"], "Zusammenlegen")
    pruefe(r.steps[1].ingredients.isEmpty && r.steps[0].ingredients.map(\.order) == Array(0..<7), "Zweiter Schritt leer, Nummern stimmen")
}

// 11. Modelle aus LM Studio
do {
    let json = """
    {"models": [
      {"type": "embedding", "key": "nomic", "loaded_instances": []},
      {"type": "llm", "key": "google/gemma-4-e4b", "display_name": "Gemma 4 E4B", "max_context_length": 131072, "size_bytes": 5,
       "capabilities": {"vision": true, "trained_for_tool_use": true, "reasoning": {"allowed_options": ["off", "on"], "default": "on"}},
       "loaded_instances": [{"id": "google/gemma-4-e4b", "config": {"context_length": 8192}}]},
      {"type": "llm", "key": "alt", "max_context_length": 4096, "loaded_instances": []},
      {"type": "llm", "key": "b/text", "loaded_instances": []}]}
    """
    let m = try LMStudio.lesen(Data(json.utf8))
    pruefe(m.map(\.schluessel) == ["alt", "b/text", "google/gemma-4-e4b"], "Nur Sprachmodelle, nach Namen: \(m.map(\.schluessel))")
    pruefe(m[2].name == "Gemma 4 E4B" && m[2].siehtBilder && m[2].geladen && m[2].geeignet, "Gemma erkannt")
    pruefe(!m[0].geeignet && m[1].geeignet && !m[1].siehtBilder, "Kontext und Bildverständnis")
    do {
        _ = try LMStudio.lesen(Data(#"{"error": "Unexpected endpoint"}"#.utf8))
        pruefe(false, "Altes LM Studio erkannt")
    } catch { pruefe(error is LMStudio.ZuAlt, "Altes LM Studio erkannt") }
    for (eingabe, soll) in [("", "http://localhost:1234"), ("localhost:1234/v1/", "http://localhost:1234"), ("http://mac.local:1234/api/v1", "http://mac.local:1234"),
                            ("ftp://x", nil)] as [(String, String?)] {
        pruefe(LMStudio.adresse(aus: eingabe)?.absoluteString == soll, "Adresse „\(eingabe)“: \(String(describing: LMStudio.adresse(aus: eingabe)))")
    }
}

if fehler == 0 {
    print("Alle \(pruefungen) Prüfungen bestanden.")
} else {
    print("\(fehler) von \(pruefungen) Prüfungen fehlgeschlagen.")
    exit(1)
}

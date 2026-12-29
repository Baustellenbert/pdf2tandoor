// Prüft Warteschlange, Senden in Paketen, Importprotokoll, Aufbewahren der Liste, Archiv, Eingaben, die Texte der Oberfläche und das Beenden von Prozessen.
// Braucht weder Tandoor noch LM Studio.
// Ausführen (aus dem Ordner app):
//   xcrun swiftc -swift-version 5 -o "$TMPDIR/versand-test" Modelle.swift Stellen.swift Versand.swift Sendeplan.swift Liste.swift Warteschlange.swift Archiv.swift Werkzeug.swift LMStudio.swift Links.swift TandoorDaten.swift Anzeige.swift tests/versand/main.swift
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
            zeilen.append("\(100 + namen.count + doppelt.count) - \(name)")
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

// Gleiche Namen im selben Paket: Tandoor legt nur das erste an, und das gilt auch hier als neu
do {
    let t = Attrappe()
    var liste = [rezept("Suppe"), rezept("Suppe, rot"), rezept("Suppe")]
    let a = await senden(&liste, t)
    pruefe(liste.map { $0.versand?.neu } == [true, true, false], "Das erste ist neu, das zweite übersprungen: \(liste.map { $0.versand?.neu })")
    pruefe(liste.map { $0.versand?.id } == [100, 101, 102] && a.ergebnis.vorhanden == ["Suppe"], "Jedes mit seiner Nummer: \(a.ergebnis.vorhanden)")
    pruefe(liste[0].inTandoor && !liste[0].uebersprungen && liste[2].uebersprungen && !liste[2].inTandoor, "Eigener Zustand für Übersprungenes")
    t.namen = ["Suppe", "Eis"]
    var alle = [rezept("Suppe"), rezept("Suppe, rot"), rezept("Suppe"), rezept("Eis")]
    _ = await senden(&alle, t)
    pruefe(alle.map { $0.versand?.neu } == [false, true, false, false], "Gab es den Namen schon, sind beide übersprungen: \(alle.map { $0.versand?.neu })")
    // Kommas im Namen: Nur die Zahl neuer Rezepte verrät, dass hier eins fehlt und nicht zwei
    let stand = Importergebnis.auswerten("1 - A\n2 - B\n3 - A, B\nIgnoriert: A, B\n2 Rezepte importiert.", namen: ["A", "B", "A, B"])
    pruefe(stand.vorhanden == ["A, B"], "Name mit Komma: \(stand.vorhanden)")
    // So schreibt es Tandoor 2.7.9
    let echt = Importergebnis.auswerten("4 - A \n5 - Doppelt \n6 - Doppelt \n7 - Kartoffelsuppe \n8 - Suppe, klar \n9 - Suppe, klar \n10 - Suppe \n\n"
                                        + "The following recipes were ignored because they already existed: Doppelt, Kartoffelsuppe, Suppe, klar\n\nImported 4 recipes.\n",
                                        namen: ["A", "Doppelt", "Doppelt", "Kartoffelsuppe", "Suppe, klar", "Suppe, klar", "Suppe"])
    pruefe(echt.protokoll.map(\.neu) == [true, true, false, false, true, false, true], "Protokoll aus Tandoor: \(echt.protokoll)")
    let beide = Importergebnis.auswerten("1 - A\n2 - A\nSchon da: A, A\n0 neu", namen: ["A", "A"])
    pruefe(beide.protokoll.map(\.neu) == [false, false] && beide.vorhanden == ["A", "A"], "Beide übersprungen")
    let eins = Importergebnis.auswerten("1 - Suppe\n2 - Rote Suppe\nSchon da: Rote Suppe\n1 neu", namen: ["Suppe", "Rote Suppe"])
    pruefe(eins.protokoll.map(\.neu) == [true, false] && eins.fehler == nil, "Nur der ganze Name")
    pruefe(Importergebnis.auswerten("1 - A\nERROR x\n1 importiert", namen: ["A", "B"]).fehler == "ERROR x", "Fehler im Protokoll")
}

// Angeglichene Zutaten gehen hinaus, der Name des Rezepts und die Liste bleiben
do {
    let liste = [rezept("Suppe"), rezept("Eis")]
    var antwort = liste.map(\.recipe)
    antwort[0].name = "Anders"
    antwort[0].description = "angeglichen"
    let neu = liste.mit(antwort)
    pruefe(neu?.map(\.id) == liste.map(\.id) && neu?.map(\.recipe.name) == ["Suppe", "Eis"] && neu?[0].recipe.description == "angeglichen", "Angeglichenes übernommen")
    pruefe(liste.mit([antwort[0]]) == nil, "Unvollständige Antwort zählt nicht")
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
    pruefe(FileManager.default.fileExists(atPath: weg.kopien[0].path), "Entferntes lässt sich noch zurückholen")
    try speicher.sichern(liste + [weg])
    speicher.aufraeumen()
    pruefe(ListenSpeicher(ordner).laden().contains { $0.id == weg.id && FileManager.default.fileExists(atPath: $0.kopien[0].path) }, "Zurückgeholtes bleibt samt Dateien")
    liste[2].stand = .laeuft        // das Laden eben hat den erledigten Auftrag aufgeräumt
    try speicher.sichern(liste)
    liste[2].stand = .fertig
    try speicher.sichern(liste)
    pruefe(FileManager.default.fileExists(atPath: speicher.ordner(weg.id).path), "Bis zum Beenden bleiben die Dateien")
    try FileManager.default.createDirectory(at: ordner.appendingPathComponent(UUID().uuidString), withIntermediateDirectories: true)

    var erledigt: [UUID] = []
    let neu = ListenSpeicher(ordner).laden { erledigt.append($0.id) }
    pruefe(!FileManager.default.fileExists(atPath: speicher.ordner(weg.id).path), "Ordner des entfernten Auftrags ist nach dem Neustart weg")
    pruefe(erledigt == [liste[2].id], "Erledigtes wird vor dem Löschen gemeldet")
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
    pruefe(wieder?.quellen == ["https://www.instagram.com/reel/abc/"] && wieder?.titel == "Instagram · abc" && wieder?.adresse == "https://www.instagram.com/reel/abc/", "Link übersteht den Neustart")
    pruefe(wieder?.stand == .wartet && wieder?.fortschritt == nil, "Angefangener Link wartet wieder")

    // Einträge von Version 1.4 und 1.5: noch keine Fassungen, 1.4 kennt auch das Feld link nicht
    let datei = speicher.ordner(video.id).appendingPathComponent("auftrag.json")
    func alterEintrag(_ felder: [String: Any]) throws -> Auftrag? {
        let grund: [String: Any] = ["reihe": 0, "dateien": ["file:///tmp/a.pdf"], "kopien": ["1.pdf"], "stand": ["fertig": [String: Any]()]]
        try JSONSerialization.data(withJSONObject: grund.merging(felder) { $1 }).write(to: datei)
        return ListenSpeicher(ordner).laden().first { $0.id == video.id }
    }
    func json(_ e: Ergebnis) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(e)) }
    let v14 = try alterEintrag(["ergebnisse": [json(rezept("Suppe"))], "versand": [NSNull()]])
    pruefe(v14?.ergebnisse.map(\.recipe.name) == ["Suppe"] && v14?.link == nil && v14?.fassungen.count == 1, "Liste von 1.4 bleibt lesbar")
    let v15 = try alterEintrag(["ergebnisse": [json(rezept("Neu"))], "versand": [NSNull()], "link": "https://youtu.be/abc", "vorher": [json(rezept("Alt"))],
                                "vorherVersand": [["id": 7, "name": "Alt", "neu": true]]])
    pruefe(v15?.ergebnisse.map(\.recipe.name) == ["Neu"] && v15?.fassungen.map { $0.ergebnisse[0].recipe.name } == ["Alt", "Neu"], "Liste von 1.5: beide Fassungen")
    pruefe(v15?.fassungen[0].ergebnisse[0].versand?.id == 7 && v15?.ergebnisse[0].versand == nil, "Versand bleibt bei seiner Fassung")
    let v15leer = try alterEintrag(["ergebnisse": [Any](), "versand": [Any](), "stand": ["fehler": ["_0": "Kaputt"]], "vorher": [Any](), "vorherVersand": [Any]()])
    pruefe(v15leer?.stand == .fehler("Kaputt") && v15leer?.ergebnisse.isEmpty == true && v15leer?.fassungen.isEmpty == true, "Gescheitertes von 1.5")
}

// Neu lesen mit anderen Modellen: Alle Fassungen bleiben, auch über einen Neustart, und ein Fehlschlag ändert nichts
do {
    let ordner = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: ordner) }
    func fassung(_ name: String, _ modell: String) -> Ergebnis { var e = rezept(name); e.modell = modell; return e }
    var alt = fassung("Alt", "a")
    alt.versand = Versand(id: 7, name: "Alt", neu: true)
    var auftrag = Auftrag(dateien: [], kopien: [], link: URL(string: "https://youtu.be/abc")!)
    pruefe(auftrag.gelesen([alt], .fertig) == nil && auftrag.fassungen.count == 1, "Beim ersten Lesen gibt es keine andere Fassung")
    auftrag.modell = "klein"
    pruefe(auftrag.gelesen([], .fehler("Kaputt"), art: .netz) == "Kaputt", "Der Grund wird gemeldet")
    pruefe(auftrag.stand == .fertig && auftrag.ergebnisse.map(\.recipe.name) == ["Alt"] && auftrag.modell == nil && auftrag.fehlerArt == nil, "Bisherige Fassung bleibt")
    pruefe(auftrag.gelesen([fassung("Neu", "b")], .fertig) == nil && auftrag.ergebnisse.map(\.recipe.name) == ["Neu"], "Die neue Fassung ist vorn")
    _ = auftrag.gelesen([fassung("Drei", "c")], .fertig)
    auftrag.wechseln(zu: auftrag.fassungen[1].id)
    auftrag.ergebnisse[0].recipe.name = "Bearbeitet"
    auftrag.wechseln(zu: UUID())
    try ListenSpeicher(ordner).sichern([auftrag])
    var wieder = ListenSpeicher(ordner).laden()[0]
    pruefe(wieder.fassungen.map(\.modell) == ["a", "b", "c"] && wieder.ergebnisse.map(\.recipe.name) == ["Bearbeitet"], "Drei Fassungen und die gewählte nach dem Neustart")
    wieder.wechseln(zu: wieder.fassungen[0].id)
    pruefe(wieder.ergebnisse.map(\.recipe.name) == ["Alt"] && wieder.ergebnisse[0].versand?.id == 7, "Zurück zur ersten, mit ihrem Versand")
    wieder.aendern(wieder.fassungen[2].ergebnisse[0].id) { $0.photo = "x" }
    pruefe(wieder.fassungen[2].ergebnisse[0].photo == "x" && wieder.ergebnisse[0].photo == nil, "Ein Bild findet auch die nicht gewählte Fassung")
}

// Warteschlange: Pause ohne Modell, Abbrechen, Entfernen und Fehler
do {
    func link(_ n: Int) -> Auftrag { Auftrag(dateien: [], kopien: [], link: URL(string: "https://youtu.be/\(n)")!) }
    let modellWeg = WerkzeugFehler(errorDescription: "LM Studio antwortet nicht", art: .modell)
    var liste = [link(1), link(2)], schlange = Warteschlange()

    pruefe(schlange.naechster(liste) == liste[0].id && schlange.naechster(liste) == nil, "Immer nur einer")
    pruefe(schlange.beginnen(&liste, modellFehlt: "aus") == nil && liste.allSatisfy { $0.stand == .wartet } && schlange.pausiert == "aus", "Ohne Modell wartet alles")
    pruefe(schlange.naechster(liste) == nil && !schlange.fortsetzen(modellFehlt: "noch aus") && schlange.pausiert == "noch aus", "Bleibt angehalten")
    pruefe(schlange.fortsetzen(modellFehlt: nil) && schlange.naechster(liste) == liste[0].id, "Geht von selbst weiter")
    pruefe(schlange.beginnen(&liste, modellFehlt: nil)?.id == liste[0].id && liste[0].stand == .laeuft, "Wird gelesen")

    for _ in 1..<Warteschlange.versuche {
        pruefe(schlange.beenden(&liste, .failure(modellWeg)) == .wartet && liste[0].stand == .wartet && schlange.pausiert != nil, "Modell fällt aus: wartet")
        _ = schlange.fortsetzen(modellFehlt: nil)
        _ = schlange.naechster(liste)
        _ = schlange.beginnen(&liste, modellFehlt: nil)
    }
    pruefe(schlange.beenden(&liste, .failure(modellWeg)) == .gescheitert && liste[0].gescheitert && liste[0].fehlerArt == .modell, "Nicht endlos")

    pruefe(schlange.naechster(liste) == liste[1].id, "Der nächste kommt dran")
    _ = schlange.beginnen(&liste, modellFehlt: nil)
    pruefe(schlange.beenden(&liste, .failure(WerkzeugFehler(errorDescription: "Bitte anmelden", art: .anmeldung))) == .gescheitert && liste[1].fehlerArt == .anmeldung, "Fehlerart am Auftrag")
    schlange.wiederholen(Set(liste.map(\.id)), &liste)
    pruefe(liste.allSatisfy { $0.stand == .wartet && $0.fehlerArt == nil }, "Alle noch einmal")

    _ = schlange.naechster(liste)
    pruefe(schlange.anhalten(liste[0].id, &liste) && liste[0].stand == .angehalten, "Angehalten, noch bevor es losging")
    pruefe(schlange.beginnen(&liste, modellFehlt: nil) == nil && schlange.laufend == nil, "Dann beginnt es auch nicht")
    pruefe(!schlange.anhalten(liste[1].id, &liste) && liste[1].stand == .angehalten, "Wartendes braucht kein Prozessende")
    schlange.wiederholen([liste[0].id], &liste)
    _ = schlange.naechster(liste)
    _ = schlange.beginnen(&liste, modellFehlt: nil)
    pruefe(schlange.beenden(&liste, .success([rezept("Suppe")])) == .gelesen && liste[0].stand == .fertig, "Fortgesetzt und gelesen")

    schlange.wiederholen([liste[0].id], &liste, modell: "anderes")
    _ = schlange.naechster(liste)
    pruefe(schlange.beginnen(&liste, modellFehlt: nil)?.modell == "anderes", "Neulesen mit anderem Modell")
    pruefe(schlange.anhalten(liste[0].id, &liste) && liste[0].stand == .fertig && liste[0].modell == nil && liste[0].ergebnisse.count == 1, "Abbruch: bisherige Fassung")
    pruefe(schlange.beenden(&liste, .failure(modellWeg)) == .verworfen && liste[0].stand == .fertig && schlange.pausiert == nil, "Der abgebrochene Lauf zählt nicht")

    // Während des Nachsehens entfernt
    schlange.wiederholen([liste[1].id], &liste)
    _ = schlange.naechster(liste)
    let weg = liste.entfernen([liste[1].id])
    pruefe(schlange.beginnen(&liste, modellFehlt: nil) == nil && schlange.laufend == nil && liste.count == 1, "Entferntes wird nicht gelesen")
    // Entfernt und sofort zurückgeholt, während der alte Lauf noch endet
    liste.zurueckholen(weg)
    _ = schlange.naechster(liste)
    _ = schlange.beginnen(&liste, modellFehlt: nil)
    pruefe(schlange.verwerfen([liste[1].id]), "Laufendes Lesen muss enden")
    let laufend = liste.entfernen([liste[1].id])
    liste.zurueckholen(laufend)
    pruefe(liste[1].stand == .wartet && schlange.beenden(&liste, .success([rezept("Alt")])) == .verworfen && liste[1].ergebnisse.isEmpty, "Altes Ergebnis zählt nicht")
    pruefe(schlange.naechster(liste) == liste[1].id, "Zurückgeholtes wird gelesen")
}

// Entfernen und zurückholen: gleiche Stelle, einzelnes Rezept, letztes Rezept
do {
    var liste = (1...4).map { n in
        var a = Auftrag(dateien: [], kopien: [], link: URL(string: "https://youtu.be/\(n)")!)
        _ = a.gelesen([rezept("A\(n)"), rezept("B\(n)"), rezept("C\(n)")], .fertig)
        return a
    }
    let ids = liste.map(\.id)
    let zwei = liste.entfernen([ids[0], ids[2]])
    pruefe(liste.map(\.id) == [ids[1], ids[3]] && zwei.auftragsIds == [ids[0], ids[2]], "Zwei entfernt")
    liste.zurueckholen(zwei)
    pruefe(liste.map(\.id) == ids, "An der alten Stelle zurück")
    liste.zurueckholen(zwei)
    pruefe(liste.count == 4, "Zurückholen legt nichts doppelt an")
    let mitte = liste.rezeptEntfernen(liste[1].ergebnisse[1].id)
    liste[1].ergebnisse[0].recipe.name = "Geändert"
    pruefe(mitte?.rezeptId != nil && liste[1].ergebnisse.map(\.recipe.name) == ["Geändert", "C2"], "Ein Rezept entfernt")
    liste.zurueckholen(mitte!)
    pruefe(liste[1].ergebnisse.map(\.recipe.name) == ["Geändert", "B2", "C2"], "Rezept zurück, Änderungen bleiben")
    for _ in 1...2 { _ = liste.rezeptEntfernen(liste[0].ergebnisse[0].id) }
    let letztes = liste.rezeptEntfernen(liste[0].ergebnisse[0].id)
    pruefe(liste.count == 3 && letztes?.auftragsIds == [ids[0]] && letztes?.rezeptId == nil, "Mit dem letzten Rezept geht der Auftrag")
}

// Die Antwort der Engine
do {
    func antwort(_ text: String) throws -> Antwort { try JSONDecoder().decode(Antwort.self, from: Data(text.utf8)) }
    func fehler(_ text: String, _ ende: Int32) -> WerkzeugFehler? {
        do { _ = try antwort(text).rezepte(ende: ende); return nil } catch { return error as? WerkzeugFehler }
    }
    let gut = #"{"results": \#(String(decoding: try JSONEncoder().encode([rezept("Suppe")]), as: UTF8.self)), "geladen": []}"#
    pruefe(try antwort(gut).rezepte(ende: 0).count == 1, "Vollständige Antwort")
    pruefe(fehler(gut, 11)?.errorDescription?.contains("unerwartet") == true, "Abgestürzt trotz Antwort")
    pruefe(fehler(#"{"fortschritt": "Text wird erkannt"}"#, 9)?.errorDescription?.contains("unerwartet") == true, "Harter Abbruch ist kein leeres Ergebnis")
    pruefe(fehler(#"{"geladen": ["gemma:2"]}"#, 9)?.errorDescription?.contains("unerwartet") == true, "Auch nicht direkt nach dem Laden des Modells")
    pruefe(fehler(#"{"error": "Abgebrochen", "geladen": ["gemma:2"]}"#, 1)?.errorDescription == "Abgebrochen", "Abgebrochen")
    pruefe(fehler(#"{"results": []}"#, 0)?.art == .kein_rezept, "Leeres Ergebnis ist ein Fehler")
    let anmelden = fehler(#"{"error": "Bitte anmelden", "art": "anmeldung", "geladen": []}"#, 1)
    pruefe(anmelden?.errorDescription == "Bitte anmelden" && anmelden?.art == .anmeldung, "Fehler mit Art")
    let unbekannt = fehler(#"{"error": "X", "art": "neu"}"#, 1)
    pruefe(unbekannt?.errorDescription == "X" && unbekannt?.art == nil, "Unbekannte Art stört nicht")

    pruefe(Zwischenzeile(#"{"fortschritt": "Lädt", "anteil": 0.5}"#)?.anteil == 0.5, "Fortschritt mit Anteil")
    pruefe(Zwischenzeile(#"{"fortschritt": "Lädt", "neu": 1}"#)?.fortschritt == "Lädt", "Unbekannte Felder stören nicht")
    pruefe(Zwischenzeile(#"{"geladen": ["gemma:2"]}"#)?.geladen == ["gemma:2"], "Geladenes Modell sofort")
    pruefe(Zwischenzeile(#"{"error": "X", "geladen": ["a"]}"#) == nil && Zwischenzeile("Traceback") == nil && Zwischenzeile("{}") == nil, "Die Antwort ist keine Zwischenzeile")
    pruefe(Zwischenzeile(#"{"id": "n-1", "bild": null, "grund": "", "fehler": "", "geladen": ["a"]}"#) == nil, "Antwort der Bildsuche auch nicht")
}

// Was vor dem Senden zu fragen ist
do {
    func vorhanden(_ id: Int, _ name: String, gleich: Bool) -> VorhandenesRezept {
        VorhandenesRezept(id: id, name: name, gleich: gleich, adresse: URL(string: "http://t")!, portionen: 2, minuten: 0, zutaten: [], schritte: [])
    }
    var a = Auftrag(dateien: [], kopien: []), b = Auftrag(dateien: [], kopien: []), c = Auftrag(dateien: [], kopien: [])
    _ = a.gelesen([rezept("Suppe"), rezept("Eis")], .fertig)
    _ = b.gelesen([rezept("Brot"), rezept("Brot"), rezept("Salat")], .fertig)
    c.stand = .laeuft
    b.ergebnisse[2].versand = Versand(id: 5, name: "Salat", neu: true)
    let liste = [a, b, c]
    let alles = Sendeplan(liste, .alle)
    pruefe(alles.senden.map(\.recipe.name) == ["Suppe", "Eis", "Brot", "Brot"], "Alles Fertige, laufendes Lesen stört nicht")
    pruefe(Sendeplan(liste, .auftrag(a.id)).senden.count == 2 && Sendeplan(liste, .rezept(b.ergebnisse[0].id)).senden.count == 1, "Ein Auftrag, ein Rezept")
    pruefe(Sendeplan(liste, .rezept(b.ergebnisse[2].id)).leer, "Schon Gesendetes")
    b.kochbuch = Kochbuch(id: 1, name: "Oma")
    pruefe(Sendeplan([b], .rezept(b.ergebnisse[2].id)).betroffen == [b.ergebnisse[2].id], "Fehlt nur noch im Kochbuch")

    let nurSuppe = Sendeplan(liste, .rezept(a.ergebnisse[0].id))
    pruefe(SendeFrage(nurSuppe, gefunden: [a.ergebnisse[0].id: .init(name: "Suppe", rezepte: [])], suchtBild: { _ in false }, fehler: nil) == nil, "Nichts zu fragen")
    let gefunden: [UUID: Nachgesehen] = [a.ergebnisse[0].id: .init(name: "Suppe", rezepte: [vorhanden(8, "Suppen", gleich: false), vorhanden(9, "Suppe", gleich: true)]),
                                         a.ergebnisse[1].id: .init(name: "Eis", rezepte: [vorhanden(3, "Eiis", gleich: false)])]
    let frage = SendeFrage(alles, gefunden: gefunden, suchtBild: { _ in false }, fehler: nil)
    pruefe(frage?.gleich.map(\.name) == ["Suppe", "Brot"] && frage?.gleich.map(\.vorhanden) == [9, nil] && frage?.aehnlich.map(\.name) == ["Eis"], "Gleiche und ähnliche getrennt")
    pruefe(frage?.antworten == [.nurNeue, .auchAehnliche], "Beide Antworten")
    pruefe(frage?.senden(.nurNeue).map(\.recipe.name) == ["Brot", "Brot"] && frage?.senden(.auchAehnliche).map(\.recipe.name) == ["Eis", "Brot", "Brot"], "Was hinausgeht")
    pruefe(frage?.beschriftung(.nurNeue) == "Nur neue senden (1)" && frage?.beschriftung(.auchAehnliche) == "Auch ähnliche senden (2)", "Knöpfe: \(frage?.beschriftung(.nurNeue) ?? "")")

    a.ergebnisse[0].hints = ["Menge prüfen"]
    let bedenken = SendeFrage(Sendeplan([a], .alle), gefunden: [:], suchtBild: { $0 == a.ergebnisse[1].id }, fehler: "nicht erreichbar")
    pruefe(bedenken?.ohneBild == ["Eis"] && bedenken?.ungeprueft == ["Suppe"] && bedenken?.antworten == [.auchAehnliche], "Bild und Hinweise in derselben Frage")
    pruefe(bedenken?.text.contains("nicht erreichbar") == true && bedenken?.beschriftung(.auchAehnliche) == "Trotzdem senden", "Fehlschlag beim Nachsehen wird gesagt")
    a.ergebnisse[0].hinweisSetzen("Menge prüfen", geprueft: true)
    pruefe(SendeFrage(Sendeplan([a], .alle), gefunden: [:], suchtBild: { _ in false }, fehler: nil) == nil, "Abgehaktes fragt nicht mehr")

    pruefe(a.sendestand == .offen && b.sendestand == .teilweise, "Stand des Sendens")
    a.ergebnisse[0].versand = Versand(id: 9, name: "Suppe", neu: false)
    a.ergebnisse[1].versand = Versand(id: 10, name: "Eis", neu: true)
    pruefe(a.sendestand == .uebersprungen && !a.erledigt, "Übersprungenes ist nicht in Tandoor")
    a.ergebnisse[0].versand?.neu = true
    pruefe(a.sendestand == .inTandoor && a.erledigt, "Alles in Tandoor")
}

// Originale aufheben
do {
    let ordner = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: ordner) }
    try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
    let kopie = ordner.appendingPathComponent("1.pdf"), archiv = Archiv(wurzel: ordner.appendingPathComponent("archiv"))
    try Data(count: 50_000).write(to: kopie)
    let tandoor = URL(string: "http://192.168.1.5:8080")!
    var auftrag = Auftrag(dateien: [URL(fileURLWithPath: "/tmp/Omas Buch.pdf")], kopien: [kopie], seiten: "3")
    _ = auftrag.gelesen([rezept("Suppe"), rezept("Eis"), rezept("Brot"), rezept("Offen")], .fertig)
    auftrag.ergebnisse[0].versand = Versand(id: 12, name: "Suppe", neu: true)
    auftrag.ergebnisse[1].versand = Versand(id: 13, name: "Eis", neu: true)
    auftrag.ergebnisse[2].versand = Versand(id: 14, name: "Brot", neu: false)
    pruefe(archiv.groesse == 0, "Leeres Archiv")
    archiv.aufheben(auftrag, tandoor: tandoor)
    try FileManager.default.removeItem(at: kopie)
    let suppe = archiv.finden(12, tandoor: tandoor)
    pruefe(suppe?.beschreibung.titel == "Omas Buch.pdf (Seiten 3)" && suppe?.beschreibung.name == "Suppe", "Beschreibung")
    pruefe(suppe.flatMap { try? Data(contentsOf: $0.originale[0]) }?.count == 50_000, "Datei bleibt, auch wenn der Auftrag weg ist")
    pruefe(archiv.finden(14, tandoor: tandoor) == nil, "Übersprungenes nicht")
    pruefe(archiv.finden(12, tandoor: URL(string: "http://anderes")!) == nil, "Je Tandoor getrennt")
    pruefe((50_000..<60_000).contains(archiv.groesse), "Geteilte Datei zählt einmal: \(archiv.groesse)")
    var video = Auftrag(dateien: [], kopien: [], link: URL(string: "https://youtu.be/abc")!)
    _ = video.gelesen([rezept("Video")], .fertig)
    video.ergebnisse[0].versand = Versand(id: 20, name: "Video", neu: true)
    archiv.aufheben(video, nur: [UUID()], tandoor: tandoor)
    pruefe(archiv.finden(20, tandoor: tandoor) == nil, "Nur Genanntes")
    archiv.aufheben(video, nur: [video.ergebnisse[0].id], tandoor: tandoor)
    pruefe(archiv.finden(20, tandoor: tandoor)?.originale == [video.link!], "Link aufgehoben")
    try archiv.leeren()
    pruefe(archiv.groesse == 0 && archiv.finden(12, tandoor: tandoor) == nil, "Geleert")
}

// Prozesse und Protokoll
do {
    let ordner = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: ordner) }
    let protokoll = Protokoll(ordner.appendingPathComponent("engine.log"), hoechstens: 2000)
    func schale(_ befehl: String, _ umgebung: [String: String] = [:]) -> Process {
        Werkzeug.prozess(URL(fileURLWithPath: "/bin/sh"), ["-c", befehl], umgebung: umgebung, protokoll: protokoll)
    }
    let laut = schale("echo Hallo >&2; echo \"Abruf mit $TANDOOR_TOKEN\" >&2; echo 'Authorization: Bearer abc123' >&2; exit 3", ["TANDOOR_TOKEN": "tda_geheim"])
    try laut.run()
    pruefe(await Werkzeug.ende(laut) == 3, "Endstand")
    try await Task.sleep(for: .milliseconds(300))
    let inhalt = (try? String(contentsOf: protokoll.datei, encoding: .utf8)) ?? ""
    pruefe(inhalt.contains("Hallo") && !inhalt.contains("tda_geheim") && !inhalt.contains("abc123"), "Protokoll ohne Zugangsdaten: \(inhalt)")
    for n in 0..<200 { protokoll.schreiben("Zeile \(n) mit etwas Text\n") }
    let lang = try String(contentsOf: protokoll.datei, encoding: .utf8)
    pruefe(lang.utf8.count <= 2000 && lang.hasPrefix("Zeile") && lang.hasSuffix("Zeile 199 mit etwas Text\n"), "Protokoll bleibt klein: \(lang.utf8.count)")

    for (befehl, frist) in [("exec sleep 30", 1.0), ("trap '' TERM; while true; do sleep 0.1; done", 5.0)] {
        let p = schale(befehl)
        // Anders als der Hauptthread der App sperren die Threads der Tasks Signale, und ein neuer Prozess erbt das
        var keine = sigset_t()
        sigemptyset(&keine)
        pthread_sigmask(SIG_SETMASK, &keine, nil)
        try p.run()
        try await Task.sleep(for: .milliseconds(200))
        let beginn = Date()
        await Werkzeug.alleBeenden(frist: 1.5)
        pruefe(!p.isRunning && Date().timeIntervalSince(beginn) < frist, "Beendet, notfalls hart: \(befehl)")
    }

    Werkzeug.sigpipeIgnorieren()
    let kurz = schale("exit 0"), leitung = Pipe()
    kurz.standardInput = leitung
    try kurz.run()
    _ = await Werkzeug.ende(kurz)
    try? leitung.fileHandleForReading.close()
    pruefe((try? leitung.fileHandleForWriting.write(contentsOf: Data(count: 200_000))) == nil, "Schreiben ins Leere ist ein Fehler, kein Absturz")
}

// Mehrere Links auf einmal
do {
    let text = "https://youtu.be/a https://youtu.be/b\n\nSchau mal: https://www.tiktok.com/@x/video/1 mehr auf https://werbung.example\nhttps://youtu.be/a"
    pruefe(Links.liste(in: text).map(\.absoluteString) == ["https://youtu.be/a", "https://youtu.be/b", "https://www.tiktok.com/@x/video/1"], "Liste mit Links")
    pruefe(Links.liste(in: "kein Link").isEmpty && Links.erster(in: "siehe youtu.be/abc")?.host() == "youtu.be", "Ohne Link und ohne https")
    for (link, titel) in [("https://www.instagram.com/reel/DAbc123/?igsh=x", "Instagram · DAbc123"), ("https://www.youtube.com/watch?v=xyz&t=3", "YouTube · xyz"),
                          ("https://youtube.com/shorts/abc", "YouTube · abc"), ("https://youtu.be/abc?si=1", "YouTube · abc"), ("https://www.tiktok.com/@koch/video/73", "TikTok · 73"),
                          ("https://www.chefkoch.de/rezepte/123/K%C3%BCrbis-Suppe.html", "chefkoch.de · Kürbis-Suppe"), ("https://www.oma.de/", "oma.de"),
                          ("https://notinstagram.com/a", "notinstagram.com · a")] {
        pruefe(Links.titel(URL(string: link)!) == titel, "Titel zu \(link): \(Links.titel(URL(string: link)!))")
    }
}

// Eingefügtes: Link, Rezepttext oder zu wenig
do {
    let text = "Omas Pfannkuchen\n\n250 g Mehl\n500 ml Milch\n3 Eier\n\nAlles verrühren, 30 Minuten quellen lassen und in Butter ausbacken."
    pruefe(Eingabe.deuten(" https://youtu.be/a ") == .links([URL(string: "https://youtu.be/a")!]), "Nur ein Link")
    pruefe(Eingabe.deuten("Schau dir das Video von Koch an! https://youtu.be/a") == .links([URL(string: "https://youtu.be/a")!]), "Geteilt mit Satz davor")
    let liste = (1...5).map { "Schau dir dieses tolle Video von Koch Nummer \($0) auf der Plattform an https://youtu.be/\($0)" }.joined(separator: "\n")
    pruefe(Eingabe.deuten(liste) == .links((1...5).map { URL(string: "https://youtu.be/\($0)")! }), "Liste geteilter Links mit Text")
    pruefe(Eingabe.deuten(text) == .rezept(text) && Eingabe.deuten("\(text)\nQuelle: https://oma.de/p") == .rezept("\(text)\nQuelle: https://oma.de/p"), "Rezept, auch mit Link darin")
    pruefe(Eingabe.deuten("Mehl und Milch") == .zuKurz && Eingabe.deuten("") == .zuKurz, "Zu kurz")
    pruefe(Eingabe.titel("\n  \(text)") == "Omas Pfannkuchen" && Eingabe.titel(String(repeating: "a", count: 90)).count == 60, "Titel aus der ersten Zeile")
    pruefe(Eingabe.lesen(Data("Käse".utf8)) == "Käse" && Eingabe.lesen("Käse".data(using: .windowsCP1252)!) == "Käse" && Eingabe.lesen("Käse".data(using: .utf16)!) == "Käse", "Textdateien in alter Kodierung")
    for (bytes, endung) in [([0x89, 0x50, 0x4E, 0x47, 0x0D], "png"), ([0xFF, 0xD8, 0xFF, 0xE0], "jpg"), (Array("%PDF-1.7".utf8), "pdf"),
                            ([0, 0, 0, 24] + Array("ftypheic".utf8), "heic"), ([0, 0, 0, 24] + Array("ftypmp42".utf8), nil), ([], nil)] as [([UInt8], String?)] {
        pruefe(Eingabe.endung(Data(bytes)) == endung, "Art der Daten: \(endung ?? "unbekannt")")
    }
    var auftrag = Auftrag(dateien: [], kopien: [], bezeichnung: "Omas Pfannkuchen")
    auftrag.stand = .angehalten
    let ordner = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: ordner) }
    try ListenSpeicher(ordner).sichern([auftrag])
    let wieder = ListenSpeicher(ordner).laden()
    pruefe(wieder.first?.titel == "Omas Pfannkuchen" && wieder.first?.stand == .angehalten, "Titel und Angehaltenes überstehen den Neustart")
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

// Neue Felder der Engine: bleiben in der Liste, gehen aber nicht mit ins ZIP
do {
    var e = rezept("A")
    (e.berichtigt, e.stellen, e.abgehakt) = (["Tippfehler"], [Stelle(hinweis: "H", alt: "1", neu: "7", zeile: "1 Ei")], ["H"])
    let kopie = try JSONDecoder().decode(Ergebnis.self, from: JSONEncoder().encode(e))
    pruefe(kopie.berichtigt == e.berichtigt && kopie.stellen == e.stellen && kopie.abgehakt == ["H"], "Neue Felder werden gespeichert")
    let export = String(decoding: try JSONEncoder().encode(e.bereinigt), as: UTF8.self)
    pruefe(!export.contains("stellen") && !export.contains("berichtigt") && !export.contains("abgehakt"), "Nicht im Export")
}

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

// Was die Oberfläche zu einem Eintrag sagt
do {
    func auftrag(_ ergebnisse: [Ergebnis], _ stand: Auftrag.Stand = .fertig, buch: Kochbuch? = nil) -> Auftrag {
        var a = Auftrag(dateien: [URL(fileURLWithPath: "/tmp/a.pdf")], kopien: [], kochbuch: buch)
        a.ergebnisse = ergebnisse
        a.stand = stand
        return a
    }
    func gesendet(_ name: String, neu: Bool) -> Ergebnis {
        var e = rezept(name)
        e.versand = Versand(id: 7, name: name, neu: neu)
        return e
    }
    var unklar = rezept("Unklar")
    unklar.hints = ["Zahl prüfen"]

    pruefe(auftrag([unklar]).zeichen(schonDa: true) == [.pruefen, .schonDa], "„Schon da“ verdrängt „Bitte prüfen“ nicht")
    pruefe(auftrag([rezept("A")]).zeichen(schonDa: false) == [.bereit], "Bereit")
    pruefe(auftrag([gesendet("A", neu: true), unklar]).zeichen(schonDa: false) == [.pruefen, .teilweise], "Teilweise in Tandoor, der Rest ist zu prüfen")
    pruefe(auftrag([gesendet("A", neu: true)]).zeichen(schonDa: false) == [.inTandoor], "In Tandoor")
    pruefe(auftrag([gesendet("A", neu: true)], buch: Kochbuch(name: "Oma")).zeichen(schonDa: false) == [.kochbuchFehlt], "Noch nicht einsortiert")
    pruefe(auftrag([gesendet("A", neu: false)]).zeichen(schonDa: true) == [.uebersprungen], "Übersprungenes sieht nicht aus wie Gesendetes")
    pruefe(auftrag([gesendet("A", neu: false)]).untertitel(pausiert: false) == "Übersprungen, Name gibt es schon", "Übersprungen im Untertitel")
    pruefe(auftrag([gesendet("A", neu: true), gesendet("B", neu: false)]).untertitel(pausiert: false).hasPrefix("Teils übersprungen"), "Nur ein Teil übersprungen")
    pruefe(auftrag([gesendet("A", neu: true), rezept("B")]).untertitel(pausiert: false) == "Teilweise in Tandoor · a.pdf", "Teilweise im Untertitel")
    pruefe(auftrag([], .wartet).untertitel(pausiert: true) == "Wartet auf LM Studio" && auftrag([], .wartet).untertitel(pausiert: false) == "Wartet", "Wartet")
    pruefe(auftrag([], .angehalten).zeichen(schonDa: false) == [.angehalten] && auftrag([], .fehler("x")).zeichen(schonDa: false) == [.fehler], "Angehalten und Fehler")

    var gelesen = auftrag([])
    for modell in ["a", "b", "a"] {
        var e = rezept("Suppe")
        e.modell = modell
        _ = gelesen.gelesen([e], .fertig)
    }
    pruefe(gelesen.fassungsNamen { $0.uppercased() }.map(\.name) == ["A", "B", "A (2. Mal)"], "Fassungen unterscheidbar: \(gelesen.fassungsNamen { $0 })")

    let plan = Sendeplan([auftrag([rezept("A"), rezept("B")]), auftrag([], .laeuft)], .alle)
    pruefe(plan.beschriftung(offen: 1) == "Fertige senden (2)" && plan.beschriftung(offen: 0) == "An Tandoor senden", "Hauptknopf")

    let tandoor = URL(string: "https://t.example/kueche")!
    pruefe(Versand(id: 7, name: "A", neu: true).adresse(in: tandoor)?.absoluteString == "https://t.example/kueche/recipe/7", "Adresse in Tandoor")
    pruefe(Versand(id: 0, name: "A", neu: true).adresse(in: tandoor) == nil && Versand(id: 7, name: "A", neu: false).adresse(in: tandoor) == nil, "Ohne gültige Nummer keine Adresse")

    let beginn = Date(timeIntervalSince1970: 0)
    for (sekunden, soll) in [(10, "gerade begonnen"), (60, "seit 1 Minute"), (119, "seit 1 Minute"), (119.9, "seit 2 Minuten"), (600, "seit 10 Minuten")] as [(Double, String)] {
        pruefe(Dauer.seit(beginn, jetzt: beginn + sekunden) == soll, "\(sekunden) Sekunden: \(Dauer.seit(beginn, jetzt: beginn + sekunden))")
    }

    var schlange = Warteschlange(), liste = [auftrag([], .wartet)]
    _ = schlange.naechster(liste)
    pruefe(schlange.beginnen(&liste, modellFehlt: nil)?.begonnen != nil && liste[0].begonnen != nil, "Beginn des Lesens gemerkt")

    var stand = Importergebnis(neu: 0, vorhanden: (1...12).map { "R\($0)" })
    pruefe(stand.titel == "Nichts importiert" && stand.text.hasSuffix("R8 … und 4 weitere"), "Lange Namensliste gekürzt: \(stand.text)")
    stand.kochbuecher = [Einsortiert(buch: Kochbuch(name: "Oma"), dazu: 1, schonDrin: 2, offen: ["X"])]
    pruefe(stand.titel == "Kochbuch ergänzt" && stand.text.hasSuffix("Kochbuch „Oma“: 1 Rezept einsortiert, 2 waren schon drin.\nNicht ins Kochbuch „Oma“ gelegt: X."), "Kochbuch: \(stand.text)")
}

// Ob das Modell für Gesprochenes schon da ist
do {
    let ablage = FileManager.default.temporaryDirectory.appendingPathComponent("sprache-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: ablage) }
    let modell = ablage.appendingPathComponent("whisper/models--firma--faster-whisper-large-v3-turbo")
    let stand = modell.appendingPathComponent("snapshots/abc")
    pruefe(!Spracherkennung.vorhanden(in: ablage), "Ohne Ordner nicht da")
    try FileManager.default.createDirectory(at: stand, withIntermediateDirectories: true)
    try Data().write(to: stand.appendingPathComponent("config.json"))
    pruefe(!Spracherkennung.vorhanden(in: ablage), "Abgebrochener Download zählt nicht")
    try FileManager.default.createDirectory(at: modell.appendingPathComponent("blobs"), withIntermediateDirectories: true)
    try Data("x".utf8).write(to: modell.appendingPathComponent("blobs/1"))
    try FileManager.default.createSymbolicLink(atPath: stand.appendingPathComponent("model.bin").path, withDestinationPath: "../../blobs/1")
    pruefe(Spracherkennung.vorhanden(in: ablage), "Vollständig geladen")
}

if fehler == 0 {
    print("Alle \(pruefungen) Prüfungen bestanden.")
} else {
    print("\(fehler) von \(pruefungen) Prüfungen fehlgeschlagen.")
    exit(1)
}

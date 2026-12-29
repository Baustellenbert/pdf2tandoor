import Foundation

// Was gesendet wird und was dabei herauskam. Ohne Netz und Oberfläche, damit es sich testen lässt (tests/versand).

struct TandoorFehler: LocalizedError {
    let errorDescription: String?
    /// Der Webserver nimmt das Paket nicht an, ein kleineres vielleicht schon.
    var zuGross = false
    init(_ text: String, zuGross: Bool = false) {
        errorDescription = text
        self.zuGross = zuGross
    }
}

/// Dass ein Rezept in Tandoor angekommen ist. Es wird dann nicht noch einmal gesendet.
struct Versand: Codable, Equatable {
    var id: Int
    var name: String
    var neu: Bool               // false: Tandoor hat es übersprungen, weil es den Namen schon gab
    var buch: Kochbuch?         // in dieses Kochbuch ist es einsortiert
}

extension Ergebnis {
    /// Der Name, wie er in Tandoor ankommt (siehe pack_for_app in der Engine).
    var tandoorName: String {
        let name = recipe.name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if name.isEmpty { return "Unbenanntes Rezept" }
        guard name.unicodeScalars.count > 128 else { return name }
        var kurz = String(name.unicodeScalars.prefix(127))
        while kurz.last?.isWhitespace == true { kurz.removeLast() }
        return kurz + "…"
    }

    /// Noch nicht in Tandoor, oder dort übersprungen und inzwischen umbenannt.
    var mussGesendetWerden: Bool {
        guard let versand else { return true }
        return !versand.neu && versand.name != tandoorName
    }

    var inTandoor: Bool { versand?.neu == true }
    /// Tandoor hat es nicht angelegt, weil es dort schon ein Rezept mit diesem Namen gibt.
    var uebersprungen: Bool { versand != nil && !inTandoor && !mussGesendetWerden }

    func mussEinsortiertWerden(in buch: Kochbuch?) -> Bool {
        guard let buch, let versand else { return false }
        return versand.buch != buch
    }
}

struct Importergebnis: Equatable {
    /// Ein Rezept aus dem Importprotokoll. Übersprungene stehen dort auch, ihre id gibt es danach aber nicht mehr.
    struct Eintrag: Equatable, Decodable {
        var id: Int
        var name: String
        var neu = true
        enum CodingKeys: CodingKey { case id, name }
    }

    var neu = 0
    var vorhanden: [String] = []
    var fehler: String?
    var protokoll: [Eintrag] = []
    var kochbuecher: [Einsortiert] = []

    mutating func dazu(_ teil: Importergebnis) {
        neu += teil.neu
        vorhanden += teil.vorhanden
        protokoll += teil.protokoll
        kochbuecher += teil.kochbuecher
        if let fehler = teil.fehler { fehlerDazu(fehler) }
    }

    mutating func fehlerDazu(_ text: String) {
        fehler = [fehler, text].compactMap { $0 }.joined(separator: "\n")
    }

    /// Liest das Protokoll. Die Sätze darin sind je nach Spracheinstellung übersetzt, der Aufbau bleibt gleich:
    /// je Rezept "12 - Name", Fehlerblöcke mit "ERROR", dann übersprungene Namen, am Ende die Zahl neuer Rezepte.
    static func auswerten(_ text: String, namen: [String]) -> Importergebnis {
        let zeilen = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let neu = zeilen.last?.firstMatch(of: #/\d+/#).flatMap { Int($0.output) } ?? 0
        var protokoll = zeilen.compactMap { zeile in
            zeile.firstMatch(of: #/^(\d+) - (.+)$/#).flatMap { treffer in
                Int(treffer.1).map { Eintrag(id: $0, name: String(treffer.2)) }
            }
        }
        if neu < namen.count, let zeile = zeilen.dropLast().last, !zeile.hasPrefix("---"), zeile.firstMatch(of: #/^\d+ - /#) == nil {
            var uebersprungen = uebersprungene(zeile, protokoll.map(\.name))
            // Von gleichen Namen im Paket legt Tandoor höchstens den ersten an, übersprungen sind immer die letzten
            for i in protokoll.indices.reversed() where uebersprungen[protokoll[i].name, default: 0] > 0 {
                uebersprungen[protokoll[i].name]! -= 1
                protokoll[i].neu = false
            }
        }
        let vorhanden = protokoll.filter { !$0.neu }.map(\.name)
        var fehler: String?
        if let anfang = zeilen.firstIndex(where: { $0.hasPrefix("ERROR") }) {
            fehler = zeilen[anfang...].dropLast(vorhanden.isEmpty ? 1 : 2).filter { !$0.hasPrefix("---") }.prefix(4).joined(separator: "\n")
        }
        return Importergebnis(neu: neu, vorhanden: vorhanden, fehler: fehler, protokoll: protokoll)
    }

    /// Zählt die Namen in "…: Suppe, Rote Suppe, Suppe", jeden höchstens so oft, wie er im Paket war. Nur ganze Namen zählen, sonst gälte
    /// "Suppe" wegen "Rote Suppe" als übersprungen. Die längsten zuerst, weil ein Name auch Kommas enthalten kann.
    /// Gleiche Regel wie in tandoor.py.
    private static func uebersprungene(_ zeile: String, _ namen: [String]) -> [String: Int] {
        let anfang = zeile.range(of: ": ")
        var rest = anfang.map { ", \(zeile[$0.upperBound...]), " } ?? zeile, gefunden: [String: Int] = [:]
        for name in namen.sorted(by: { $0.count > $1.count }) {      // jeder Eintrag sucht seinen eigenen Fund
            guard let fund = rest.range(of: anfang == nil ? name : ", \(name), ") else { continue }
            rest.replaceSubrange(fund, with: anfang == nil ? "\0" : ", \0, ")
            gefunden[name, default: 0] += 1
        }
        return gefunden
    }

    /// Ordnet das Protokoll den gesendeten Rezepten zu. Was nicht darin steht, ist nicht angekommen.
    func versand(fuer rezepte: [Ergebnis]) -> [UUID: Versand] {
        var rest = protokoll
        // Unbekannter Aufbau des Protokolls, aber alle sind neu angelegt: dann nur der Name, ohne id
        if rest.isEmpty, fehler == nil, neu == rezepte.count { rest = rezepte.map { Eintrag(id: 0, name: $0.tandoorName) } }
        var ergebnis: [UUID: Versand] = [:]
        for rezept in rezepte {
            guard let i = rest.firstIndex(where: { $0.name == rezept.tandoorName }) else { continue }
            let eintrag = rest.remove(at: i)
            ergebnis[rezept.id] = Versand(id: eintrag.id, name: eintrag.name, neu: eintrag.neu)
        }
        return ergebnis
    }
}

extension [Ergebnis] {
    /// Dieselben Ergebnisse mit den angeglichenen Rezepten. Die Namen bleiben, über sie läuft die Zuordnung zum Importprotokoll.
    func mit(_ rezepte: [Rezept]) -> [Ergebnis]? {
        guard rezepte.count == count else { return nil }
        return zip(self, rezepte).map { ergebnis, rezept in
            var neu = ergebnis
            neu.recipe = rezept
            neu.recipe.name = ergebnis.recipe.name
            return neu
        }
    }
}

/// Was beim Einsortieren in ein Kochbuch herauskam.
struct Einsortiert: Equatable {
    var buch: Kochbuch
    var angelegt = false
    var dazu = 0
    var schonDrin = 0
    var drin: Set<String> = []      // Namen der Rezepte, die jetzt im Buch stehen
    var offen: [String] = []
    var fehler: String?
}

/// Teilt Rezepte auf mehrere kleine Importe auf. So lehnt kein Webserver die Datei als zu groß ab, und bricht
/// die Verbindung ab, fehlen nur die Rezepte ab dem laufenden Paket.
struct Paketversand {
    /// Nicht kleiner als nötig: Tandoor nimmt nur eine begrenzte Zahl von Importen pro Stunde an.
    var hoechstens = 10
    var bytes = 10_000_000

    /// So viele Rezepte vom Anfang passen in ein Paket, mindestens eins.
    func anzahl(_ rezepte: ArraySlice<Ergebnis>) -> Int {
        var summe = 0, anzahl = 0
        for rezept in rezepte.prefix(hoechstens) {
            summe += (rezept.photo?.utf8.count ?? 0) * 3 / 4 + 5_000       // das Bild liegt als Base64 vor
            if anzahl > 0, summe > bytes { break }
            anzahl += 1
        }
        return anzahl
    }

    /// Sendet Paket für Paket. Nach jedem erfährt `angekommen`, welche Rezepte in Tandoor sind und wie viele erledigt sind.
    /// Ein Fehler beendet den Versand, das bis dahin Erreichte bleibt im Ergebnis.
    @MainActor
    func senden(_ rezepte: [Ergebnis], importieren: ([Ergebnis]) async throws -> Importergebnis,
                angekommen: ([UUID: Versand], Int) -> Void) async -> (ergebnis: Importergebnis, abbruch: Error?) {
        var paket = self, gesamt = Importergebnis(), rest = rezepte[...]
        while !rest.isEmpty {
            let teil = Array(rest.prefix(paket.anzahl(rest)))
            do {
                let stand = try await importieren(teil)
                gesamt.dazu(stand)
                rest = rest.dropFirst(teil.count)
                angekommen(stand.versand(fuer: teil), rezepte.count - rest.count)
            } catch let fehler as TandoorFehler where fehler.zuGross {
                if teil.count > 1 {
                    paket.hoechstens = teil.count / 2
                } else {        // auch allein zu groß: die übrigen trotzdem senden
                    gesamt.fehlerDazu("„\(teil[0].tandoorName)“ ist zu groß für den Webserver vor Tandoor. Mit einem kleineren Bild oder ohne Bild klappt es vielleicht.")
                    rest = rest.dropFirst()
                }
            } catch {
                return (gesamt, error)
            }
        }
        return (gesamt, nil)
    }
}

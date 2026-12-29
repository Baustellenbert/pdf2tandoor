import Foundation

/// Ein Rezept, das schon in Tandoor ist. Die Felder kommen so aus der Engine (tandoor.py).
struct VorhandenesRezept: Decodable, Identifiable {
    var id: Int
    var name: String
    var gleich: Bool            // genau derselbe Name, dann überspringt Tandoor das neue
    var adresse: URL
    var bild_daten: String?
    var portionen: Int
    var minuten: Int
    var zutaten: [String]
    var schritte: [String]
    var werte: [Naehrwert]?
    var funde: [Fund]?

    var kurz: String { "\(zutaten.count) Zutaten, \(portionen) Portion\(portionen == 1 ? "" : "en")" + (minuten > 0 ? ", \(minuten) min" : "") }
}

struct Naehrwert: Decodable, Equatable {
    var name: String
    var einheit: String
    var portion: Double
    var vollstaendig: Bool

    var text: String { "\(vollstaendig ? "" : "mindestens ")\(portion.formatted(.number.precision(.fractionLength(0...1)))) \(einheit)" }
}

struct Fund: Decodable, Equatable {
    var art: String
    var text: String
}

struct Pruefung: Decodable {
    struct Rezept: Decodable, Identifiable {
        var id: Int
        var name: String
        var funde: [Fund]
    }
    var anzahl: Int
    var rezepte: [Rezept]
    var zutaten: [[String]]
    var einheiten: [[String]]
}

/// Was sich an Nährwerten ergänzen ließe (naehrwerte.py). Was der Nutzer ändert, steht direkt darin.
struct NaehrwertVorschlag: Decodable {
    struct Eintrag: Decodable, Hashable { var fdc_id: Int; var text: String }
    struct Zutat: Decodable, Identifiable {
        var food: Int
        var name: String
        var fdc_id: Int?
        var auswahl: [Eintrag]
        var id: Int { food }
    }
    struct Gewicht: Decodable, Identifiable {
        var food: Int
        var name: String
        var einheit: String?
        var zutaten: [Int]
        var gramm: Double?
        var id: [Int] { zutaten }
    }
    var neue_arten: [String]
    var zutaten: [Zutat]
    var gewichte: [Gewicht]
    var teilweise: [String]

    var leer: Bool { zutaten.isEmpty && gewichte.isEmpty }

    /// Was davon einzutragen ist. Ohne Auswahl oder Gewicht bleibt eine Zutat, wie sie ist.
    func auftrag(rezept: Int) -> NaehrwertAuftrag {
        NaehrwertAuftrag(id: rezept, zutaten: zutaten.compactMap { z in z.fdc_id.map { .init(food: z.food, fdc_id: $0) } },
                         gewichte: gewichte.compactMap { g in
                             guard let gramm = g.gramm, gramm > 0 else { return nil }
                             return .init(food: g.food, zutaten: g.zutaten, gramm: gramm)
                         })
    }
}

struct NaehrwertAuftrag: Encodable, Equatable {
    struct Zutat: Encodable, Equatable { var food: Int; var fdc_id: Int }
    struct Gewicht: Encodable, Equatable { var food: Int; var zutaten: [Int]; var gramm: Double }
    var id: Int
    var zutaten: [Zutat]
    var gewichte: [Gewicht]
}

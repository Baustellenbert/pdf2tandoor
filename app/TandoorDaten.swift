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
    /// Nach Wichtigkeit: erst, was beim Kochen fehlt, dann Unordnung, zuletzt, was nur schöner wäre.
    static let arten: [(art: String, name: String)] = [
        ("zutaten", "Zutaten fehlen"), ("anleitung", "Keine Zubereitung"), ("menge", "Mengen unklar"), ("zeichen", "Kaputte Zeichen"),
        ("doppelt", "Vielleicht doppelt"), ("zuordnung", "Zutaten nicht auf Schritte verteilt"), ("naehrwerte", "Nährwerte unvollständig"),
        ("zeit", "Keine Zeitangabe"), ("bild", "Kein Bild"), ("tags", "Keine Schlagwörter"),
    ]

    var art: String
    var text: String

    static func rang(_ art: String) -> Int { arten.firstIndex { $0.art == art } ?? arten.count }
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

    var ordentlich: Bool { rezepte.isEmpty && zutaten.isEmpty && einheiten.isEmpty }

    /// Was vorkommt und bei wie vielen Rezepten, das Wichtigste zuerst.
    var arten: [(art: String, name: String, anzahl: Int)] {
        var zahlen: [String: Int] = [:]
        for art in rezepte.flatMap({ Set($0.funde.map(\.art)) }) { zahlen[art, default: 0] += 1 }
        return zahlen.sorted { (Fund.rang($0.key), $0.key) < (Fund.rang($1.key), $1.key) }
            .map { zahl in (zahl.key, Fund.arten.first(where: { $0.art == zahl.key })?.name ?? zahl.key, zahl.value) }
    }

    /// Übernimmt den neuen Stand eines Rezepts. Ob es doppelt ist, weiß nur die Prüfung aller Rezepte, das bleibt deshalb stehen.
    mutating func auffrischen(_ rezept: VorhandenesRezept) {
        guard let funde = rezept.funde, let i = rezepte.firstIndex(where: { $0.id == rezept.id }) else { return }
        rezepte[i].name = rezept.name
        rezepte[i].funde = rezepte[i].funde.filter { $0.art == "doppelt" } + funde
    }

    /// Nach dem Zusammenführen gibt es eine Schreibweise weniger.
    mutating func entfernen(_ paar: Namen.Paar) {
        func ohne(_ gruppen: [[String]]) -> [[String]] { gruppen.map { $0.filter { $0 != paar.weg.name } }.filter { $0.count > 1 } }
        switch paar.art {
        case .zutat: zutaten = ohne(zutaten)
        case .einheit: einheiten = ohne(einheiten)
        }
    }
}

/// Zahlen so, wie man sie auf Deutsch schreibt.
enum Zahl {
    static func text(_ zahl: Double, stellen: ClosedRange<Int> = 0...2) -> String {
        zahl.formatted(.number.grouping(.never).precision(.fractionLength(stellen)).locale(Locale(identifier: "de_DE")))
    }

    /// Ein Betrag mit Einheit. Geld hat immer zwei Stellen, sehr kleine Werte mehr, sonst stünde dort 0.
    static func text(_ zahl: Double, _ einheit: String) -> String {
        let geld = ["€", "EUR", "Euro", "$", "£", "CHF"].contains(einheit)
        return "\(text(zahl, stellen: (geld ? 2 : 0)...(abs(zahl) < 0.1 ? 4 : 2))) \(einheit)".trimmingCharacters(in: .whitespaces)
    }

    /// Eine Eingabe größer als 0, mit Komma oder Punkt. „1.500“ sind eineinhalbtausend.
    static func lesen(_ eingabe: String) -> Double? {
        var text = eingabe.trimmingCharacters(in: .whitespaces)
        if text.contains(",") || text.range(of: #"^[1-9]\d{0,2}(\.\d{3})+$"#, options: .regularExpression) != nil {
            text = text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        }
        return Double(text).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
    }
}

extension Sequence where Element: Identifiable {
    /// Jede id nur einmal, der erste Eintrag gilt. Tandoor kann beim Blättern denselben Eintrag auf zwei Seiten liefern.
    func entdoppelt() -> [Element] {
        var gesehen = Set<Element.ID>()
        return filter { gesehen.insert($0.id).inserted }
    }
}

extension Array where Element == String {
    /// Aufzählung, die auch bei vielen Namen kurz bleibt: „Mehl, Zucker … und 23 weitere“.
    func gekuerzt(_ hoechstens: Int = 8) -> String {
        // Einen einzelnen Namen wegzulassen, spart nichts
        guard count > hoechstens + 1 else { return joined(separator: ", ") }
        return prefix(hoechstens).joined(separator: ", ") + " … und \(count - hoechstens) weitere"
    }
}

/// Angaben einer Zutat, die nicht je 100 g gelten, zum Beispiel ein Preis je Stück.
struct Umrechnung: Decodable, Identifiable {
    struct Wert: Decodable, Equatable { var name: String; var einheit: String; var vorher: Double }
    enum CodingKeys: CodingKey { case food, name, menge, einheit, gramm, geschaetzt, werte }

    var food: Int
    var name: String
    var menge: Double
    var einheit: String
    var gramm: Double? { didSet { if !moeglich { bestaetigt = false } } }      // so viel wiegt 1 Einheit
    var geschaetzt: Bool
    var werte: [Wert]
    var bestaetigt = false      // setzt der Nutzer
    var id: Int { food }

    var moeglich: Bool { menge > 0 && (gramm ?? 0) > 0 }

    func nachher(_ wert: Wert) -> Double? {
        guard moeglich, let gramm else { return nil }
        return wert.vorher * 100 / (menge * gramm)
    }

    func vorherText(_ wert: Wert) -> String { "\(Zahl.text(wert.vorher, wert.einheit)) je \(menge == 1 ? "" : Zahl.text(menge) + " ")\(einheit)" }
    func nachherText(_ wert: Wert) -> String? { nachher(wert).map { "\(Zahl.text($0, wert.einheit)) je 100 g" } }
    var gewichtText: String? { gramm.map { "1 \(einheit) = \(Zahl.text($0)) g" } }

    /// Alles in einem Satz: „Zwiebel: 0,30 € je Stück → 0,38 € je 100 g (1 Stück = 80 g)“.
    func text(_ wert: Wert) -> String {
        guard let nachher = nachherText(wert), let gewichtText else { return "\(name): \(vorherText(wert)), ohne Gewicht nicht umzurechnen" }
        return "\(name): \(vorherText(wert)) → \(nachher) (\(gewichtText))"
    }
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
    var umrechnungen: [Umrechnung]?
    var grenze: String?         // die US-Datenbank nimmt nichts mehr an, der Vorschlag ist unvollständig

    var leer: Bool { zutaten.isEmpty && gewichte.isEmpty && (umrechnungen ?? []).isEmpty }

    /// Was davon einzutragen ist. Ohne Auswahl, Gewicht oder Bestätigung bleibt eine Zutat, wie sie ist.
    func auftrag(rezept: Int) -> NaehrwertAuftrag {
        NaehrwertAuftrag(id: rezept, zutaten: zutaten.compactMap { z in z.fdc_id.map { .init(food: z.food, fdc_id: $0) } },
                         gewichte: gewichte.compactMap { g in
                             guard let gramm = g.gramm, gramm > 0 else { return nil }
                             return .init(food: g.food, zutaten: g.zutaten, gramm: gramm)
                         },
                         umrechnungen: (umrechnungen ?? []).compactMap { u in
                             guard u.bestaetigt, u.moeglich, let gramm = u.gramm else { return nil }
                             return .init(food: u.food, gramm: gramm, einheit: u.einheit)
                         })
    }
}

struct NaehrwertAuftrag: Encodable, Equatable {
    struct Zutat: Encodable, Equatable { var food: Int; var fdc_id: Int }
    struct Gewicht: Encodable, Equatable { var food: Int; var zutaten: [Int]; var gramm: Double }
    struct Umrechnung: Encodable, Equatable { var food: Int; var gramm: Double; var einheit: String }      // gilt nur, solange die Einheit noch stimmt
    var id: Int
    var zutaten: [Zutat]
    var gewichte: [Gewicht]
    var umrechnungen: [Umrechnung] = []

    var leer: Bool { zutaten.isEmpty && gewichte.isEmpty && umrechnungen.isEmpty }
}

/// Zutaten und Einheiten in Tandoor, denen die Mehrzahl fehlt oder die es doppelt gibt.
struct Namen: Decodable {
    enum Art: String, Codable {
        case zutat, einheit
        var text: String { self == .zutat ? "Zutat" : "Einheit" }
    }
    struct Mehrzahl: Decodable, Identifiable {
        // Zutaten und Einheiten zählt Tandoor getrennt, darum ist die Nummer allein nicht eindeutig
        enum CodingKeys: String, CodingKey { case art, nummer = "id", name, plural }
        var art: Art
        var nummer: Int
        var name: String
        var plural: String
        var gewaehlt = false
        var id: String { "\(art.rawValue)-\(nummer)" }

        var auftrag: Auftrag { Auftrag(art: art, id: nummer, name: name, plural: plural.trimmingCharacters(in: .whitespacesAndNewlines)) }
        struct Auftrag: Encodable, Equatable { var art: Art; var id: Int; var name: String; var plural: String }
    }
    struct Paar: Decodable, Identifiable {
        struct Eintrag: Decodable, Equatable { var id: Int; var name: String }
        var art: Art
        var ziel: Eintrag       // bleibt
        var weg: Eintrag        // verschwindet
        var plural: String?
        var name: String?       // so heißt ziel danach: Bleibt „Zwiebeln“ wegen seiner Nährwerte, wird daraus „Zwiebel“
        var hinweis: String?
        var nameDanach: String { name ?? ziel.name }
        var id: String { "\(art.rawValue)-\(ziel.id)-\(weg.id)" }

        var auftrag: Auftrag { Auftrag(art: art, ziel: ziel.id, weg: weg.id, ziel_name: ziel.name, weg_name: weg.name, plural: plural) }
        struct Auftrag: Encodable, Equatable { var art: Art; var ziel: Int; var weg: Int; var ziel_name: String; var weg_name: String; var plural: String? }
    }
    var mehrzahl: [Mehrzahl]
    var zusammen: [Paar]
    var hinweise: [String]?     // zum Beispiel, was sich nicht zusammenführen lässt

    var leer: Bool { mehrzahl.isEmpty && zusammen.isEmpty && (hinweise ?? []).isEmpty }
    /// Angehakt und ausgefüllt.
    var gewaehlte: [Mehrzahl] { mehrzahl.filter { $0.gewaehlt && !$0.auftrag.plural.isEmpty } }

    /// Der verschwundene Eintrag darf in keinem anderen Vorschlag mehr stehen. Die Mehrzahl des verbliebenen ist jetzt eingetragen.
    mutating func zusammengefuehrt(_ paar: Paar) {
        zusammen.removeAll { $0.art == paar.art && [$0.ziel.id, $0.weg.id].contains(paar.weg.id) }
        for i in zusammen.indices where zusammen[i].art == paar.art && zusammen[i].ziel.id == paar.ziel.id { zusammen[i].ziel.name = paar.nameDanach }
        mehrzahl.removeAll { $0.art == paar.art && ($0.nummer == paar.weg.id || $0.nummer == paar.ziel.id && paar.plural != nil) }
    }
}

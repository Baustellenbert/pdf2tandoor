import Foundation

// Feldnamen wie in Tandoors recipe.json

struct Benannt: Codable, Equatable {
    var name: String
    var plural_name: String?    // nur bei Zutaten und Einheiten, name ist dort die Einzahl
}

/// Liest Mengen, wie man sie tippt: „1/2“, „1½“, „1.500“, „2-3“. Gleiche Regeln wie parse_amount in zutaten.py.
enum Menge {
    /// Bei „2-3“ zählt die kleinere Zahl, die Spanne steht dann in notiz. nil, wenn es keine Menge ist.
    static func lesen(_ text: String) -> (betrag: Double, notiz: String?)? {
        let original = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // „1½“ -> „1 1/2“
        var klar = original.map { zeichen in
            let zerlegt = String(zeichen).precomposedStringWithCompatibilityMapping
            return zerlegt.contains("\u{2044}") && zerlegt.count > 1 ? " \(zerlegt)" : String(zeichen)
        }.joined()
        for strich in ["\u{2044}", "\u{2215}", "\u{FF0F}"] { klar = klar.replacingOccurrences(of: strich, with: "/") }
        klar = klar.replacing(#/ ?\/ ?/#) { _ in "/" }.trimmingCharacters(in: .whitespaces).replacing(#/^ca\.? ?/#) { _ in "" }
        // „1-1/2“ ist anderthalb, keine Spanne
        klar = klar.replacing(#/^([0-9]+) ?- ?([0-9]+\/[0-9]+)$/#) { "\($0.1) \($0.2)" }
        let teile = klar.replacing(#/ ?(?:–|—|bis) ?/#) { _ in "-" }.split(separator: "-", omittingEmptySubsequences: false).map { zahl(String($0)) }
        guard (1...2).contains(teile.count), let erste = teile[0], let zweite = teile[teile.count - 1] else { return nil }
        return (min(erste, zweite), teile.count == 2 ? original : nil)
    }

    /// Was in das Mengenfeld darf. Leer heißt: ohne Menge.
    static func gueltig(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) || lesen(text) != nil }

    private static func zahl(_ text: String) -> Double? {
        let woerter = text.split(separator: " ")
        if woerter.count == 2, woerter[0].wholeMatch(of: #/[0-9]+/#) != nil, let ganz = Double(woerter[0]), let rest = bruch(woerter[1]) { return gerundet(ganz + rest) }
        guard woerter.count == 1 else { return nil }
        if let bruch = bruch(woerter[0]) { return gerundet(bruch) }
        if woerter[0].wholeMatch(of: #/[1-9][0-9]{0,2}(?:\.[0-9]{3})+(?:,[0-9]+)?/#) != nil {        // deutscher Tausenderpunkt
            return gerundet(Double(woerter[0].replacing(".", with: "").replacing(",", with: ".")))
        }
        guard woerter[0].wholeMatch(of: #/[0-9]+(?:[.,][0-9]+)?/#) != nil else { return nil }
        return gerundet(Double(woerter[0].replacing(",", with: ".")))
    }

    private static func bruch(_ text: Substring) -> Double? {
        guard let treffer = text.wholeMatch(of: #/([0-9]+)\/([0-9]+)/#), let oben = Double(treffer.1), let unten = Double(treffer.2), unten > 0 else { return nil }
        return oben / unten
    }

    private static func gerundet(_ zahl: Double?) -> Double? {
        guard let zahl, zahl.isFinite else { return nil }
        return (zahl * 10_000).rounded() / 10_000
    }
}

struct Zutat: Codable, Equatable, Identifiable {
    var id = UUID()
    var food: Benannt?
    var unit: Benannt?
    var amount: Double
    var note: String
    var order: Int
    var is_header: Bool
    var no_amount: Bool

    enum CodingKeys: CodingKey { case food, unit, amount, note, order, is_header, no_amount }

    // Tandoor verlangt food und unit auch dann, wenn sie leer sind. Swift ließe sie sonst weg.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(food, forKey: .food)
        try c.encode(unit, forKey: .unit)
        try c.encode(amount, forKey: .amount)
        try c.encode(note, forKey: .note)
        try c.encode(order, forKey: .order)
        try c.encode(is_header, forKey: .is_header)
        try c.encode(no_amount, forKey: .no_amount)
    }

    /// Die Menge als Text. Eine Spanne wie „2-3“ steht in der Notiz und erscheint auch hier. Ungültiges ändert nichts, siehe Menge.gueltig.
    var mengeText: String {
        get {
            if let spanne { return notizTeile[spanne] }
            return no_amount ? "" : amount.formatted(.number.grouping(.never).precision(.fractionLength(0...4)).locale(Locale(identifier: "de_DE")))
        }
        set {
            guard newValue != mengeText, Menge.gueltig(newValue) else { return }
            let gelesen = Menge.lesen(newValue)
            var teile = notizTeile
            if let spanne { teile.remove(at: spanne) }
            if let neue = gelesen?.notiz { teile.insert(neue, at: 0) }
            note = teile.filter { !$0.isEmpty }.joined(separator: ", ")
            amount = gelesen?.betrag ?? 0
            no_amount = gelesen == nil
        }
    }
    /// Ob ein getippter Text schon genau diese Menge meint, etwa „1/2“ bei 0,5.
    func entspricht(menge text: String) -> Bool {
        var probe = self
        probe.mengeText = text
        return Menge.gueltig(text) && probe == self
    }
    private var notizTeile: [String] { note.components(separatedBy: ", ") }
    private var spanne: Int? {
        no_amount || is_header ? nil : notizTeile.firstIndex { Menge.lesen($0).map { $0.notiz != nil && $0.betrag == amount } ?? false }
    }

    // Mehrzahl wie in Tandoor: nur mit Menge, und nicht bei genau 1. Wer den Text ändert, gibt den Namen neu vor.
    var einheitText: String {
        get { unit.map(angezeigt) ?? "" }
        set { if newValue != einheitText { unit = newValue.isEmpty ? nil : Benannt(name: newValue) } }
    }
    var nameText: String {
        get { food.map(angezeigt) ?? "" }
        set { if newValue != nameText { food = Benannt(name: newValue) } }
    }
    private func angezeigt(_ was: Benannt) -> String {
        guard !no_amount, amount != 1, let mehrzahl = was.plural_name, !mehrzahl.isEmpty else { return was.name }
        return mehrzahl
    }

    /// Eine neue, noch leere Zutat, die die App anbietet.
    static var leer: Zutat {
        Zutat(food: Benannt(name: ""), unit: nil, amount: 0, note: "", order: 0, is_header: false, no_amount: true)
    }
}

struct Schritt: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var instruction: String
    var ingredients: [Zutat]
    var time: Int
    var order: Int
    var show_as_header: Bool
    var show_ingredients_table: Bool

    enum CodingKeys: CodingKey { case name, instruction, ingredients, time, order, show_as_header, show_ingredients_table }
}

struct Rezept: Codable, Equatable {
    var name: String
    var description: String
    var keywords: [Benannt]
    var steps: [Schritt]
    var working_time: Int
    var waiting_time: Int
    var `internal`: Bool
    var servings: Int
    var servings_text: String
    var source_url: String?     // bei Rezepten aus Links

    /// So heißt in tags.py der Tag, zu dem die Engine einen Schritt mit Ersatz für das Fleisch anhängt.
    static let vorschlag = "vegetarisch möglich"

    mutating func tagHinzufuegen(_ text: String) {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !keywords.contains(where: { $0.name.lowercased() == name.lowercased() }) else { return }
        keywords.append(Benannt(name: name))
    }

    mutating func tagEntfernen(_ name: String) {
        keywords.removeAll { $0.name == name }
        // Ohne den Tag ergibt auch der Schritt mit dem Vorschlag keinen Sinn
        if name == Self.vorschlag {
            for index in steps.indices.reversed() where steps[index].name.hasPrefix("Vorschlag: ") {
                schrittEntfernen(index)
            }
        }
    }

    /// Zutaten zeigt die App nur dann nach Schritten getrennt, wenn eine davon nicht im ersten Schritt steht.
    var zutatenGetrennt: Bool {
        steps.indices.contains { $0 > 0 && !steps[$0].ingredients.isEmpty }
    }

    /// Wie der Schritt in Menüs und Überschriften heißt, z. B. „Schritt 2: Soße“.
    func schrittTitel(_ index: Int) -> String {
        let name = steps[index].name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Schritt \(index + 1)" : "Schritt \(index + 1): \(name)"
    }

    func schrittVon(zutat id: UUID) -> Int? {
        steps.firstIndex { $0.ingredients.contains { $0.id == id } }
    }

    /// Hängt eine Zutat ans Ende eines anderen Schritts.
    mutating func zutatVerschieben(_ id: UUID, nach ziel: Int) {
        guard steps.indices.contains(ziel), let von = schrittVon(zutat: id), von != ziel,
              let i = steps[von].ingredients.firstIndex(where: { $0.id == id }) else { return }
        let zutat = steps[von].ingredients.remove(at: i)
        steps[ziel].ingredients.append(zutat)
        ordnen()
    }

    /// Tauscht eine Zutat im Schritt mit der Nachbarzutat: richtung -1 nach oben, 1 nach unten.
    mutating func zutatRuecken(_ id: UUID, um richtung: Int) {
        guard let s = schrittVon(zutat: id), let i = steps[s].ingredients.firstIndex(where: { $0.id == id }),
              steps[s].ingredients.indices.contains(i + richtung) else { return }
        steps[s].ingredients.swapAt(i, i + richtung)
        ordnen()
    }

    mutating func zutatEntfernen(_ id: UUID) {
        for s in steps.indices { steps[s].ingredients.removeAll { $0.id == id } }
    }

    /// Legt alle Zutaten wieder in den ersten Schritt, Gruppen wie „Für den Teig“ bleiben zusammen.
    mutating func zutatenZusammenlegen() {
        var ohne: [Zutat] = [], gruppen: [(kopf: Zutat, zutaten: [Zutat])] = []
        for schritt in steps {
            var gruppe: Int?
            for zutat in schritt.ingredients {
                if zutat.is_header {
                    gruppe = gruppen.firstIndex { $0.kopf.note == zutat.note }
                    if gruppe == nil {
                        gruppen.append((zutat, []))
                        gruppe = gruppen.count - 1
                    }
                } else if let gruppe {
                    gruppen[gruppe].zutaten.append(zutat)
                } else {
                    ohne.append(zutat)
                }
            }
        }
        for s in steps.indices { steps[s].ingredients = [] }
        guard !steps.isEmpty else { return }
        steps[0].ingredients = ohne + gruppen.flatMap { [$0.kopf] + $0.zutaten }
        ordnen()
    }

    /// Legt eine leere Zutat ans Ende des Schritts an.
    mutating func zutatAnlegen(in schritt: Int) {
        guard steps.indices.contains(schritt) else { return }
        steps[schritt].ingredients.append(.leer)
        ordnen()
    }

    /// Entfernt einen Schritt. Seine Zutaten wandern an das Ende des davorliegenden Schritts,
    /// beim ersten Schritt an den Anfang des nächsten. So geht nichts verloren.
    @discardableResult
    mutating func schrittEntfernen(_ index: Int) -> Bool {
        guard steps.count > 1, steps.indices.contains(index) else { return false }
        let zutaten = steps.remove(at: index).ingredients
        if index > 0 {
            steps[index - 1].ingredients += zutaten
        } else {
            steps[0].ingredients = zutaten + steps[0].ingredients
        }
        ordnen()
        return true
    }

    /// Schritte und Zutaten durchnummerieren, damit die Reihenfolge stimmt.
    mutating func ordnen() {
        for s in steps.indices {
            steps[s].order = s
            for i in steps[s].ingredients.indices { steps[s].ingredients[i].order = i }
        }
    }
}

struct TagGruppe: Codable, Equatable, Identifiable {
    var name: String
    var tags: [String]
    var id: String { name }
}

/// Woher ein Bild aus dem Netz stammt. Die Felder kommen so aus der Engine (bilder.py).
struct BildQuelle: Codable, Equatable {
    var quelle: String
    var titel: String
    var urheber: String
    var lizenz: String
    var lizenz_url: String
    var seite: String
    var suchbegriff: String

    var seiteURL: URL? { URL(string: seite).flatMap { $0.scheme == "https" ? $0 : nil } }
    var lizenzURL: URL? { URL(string: lizenz_url).flatMap { $0.scheme == "https" ? $0 : nil } }
}

struct Ergebnis: Codable, Equatable, Identifiable {
    var id = UUID()
    var recipe: Rezept
    var photo: String?
    var photo_source: BildQuelle?      // gesetzt, wenn das Bild aus dem Netz stammt
    var hints: [String]
    var tag_info: String
    var modell: String?                // welches Modell gelesen hat
    var berichtigt: [String]?          // was die Engine selbst berichtigt hat, nur zur Kenntnis
    var stellen: [Stelle]?             // unsichere Zahlen, noch unbeantwortet
    var abgehakt: [String]?            // Hinweise, die der Nutzer geprüft hat
    var versand: Versand?              // gesetzt, sobald das Rezept in Tandoor ist. Die Engine kennt das Feld nicht.

    enum CodingKeys: CodingKey { case recipe, photo, photo_source, hints, tag_info, modell, berichtigt, stellen, abgehakt }

    /// Für den Export: leere Zutaten entfernen, Reihenfolge neu nummerieren, nichts mitgeben, was nur die App braucht.
    var bereinigt: Ergebnis {
        var neu = self
        (neu.berichtigt, neu.stellen, neu.abgehakt) = (nil, nil, nil)
        for s in neu.recipe.steps.indices {
            neu.recipe.steps[s].ingredients.removeAll {
                !$0.is_header && $0.nameText.trimmingCharacters(in: .whitespaces).isEmpty
            }
        }
        neu.recipe.ordnen()
        return neu
    }

    func mitSchlagwort(_ wort: String?) -> Ergebnis {
        guard let wort, !recipe.keywords.contains(where: { $0.name == wort }) else { return self }
        var neu = self
        neu.recipe.keywords.append(Benannt(name: wort))
        return neu
    }
}

/// Ein Tandoor-Kochbuch. Ohne id ist es nur ein Name: Gibt es das Buch in Tandoor nicht, entsteht es beim Senden.
struct Kochbuch: Codable, Equatable {
    var id: Int?
    var name: String

    init(id: Int? = nil, name: String) {
        self.id = id
        self.name = name
    }

    /// Aus einer Eingabe, so begrenzt, wie Tandoor den Namen annimmt.
    init?(eingabe: String) {
        let name = String(eingabe.split(whereSeparator: \.isWhitespace).joined(separator: " ").unicodeScalars.prefix(128))
        guard !name.isEmpty else { return nil }
        self.init(name: name)
    }

    func heisst(_ anderer: String) -> Bool { name.compare(anderer, options: .caseInsensitive) == .orderedSame }

    /// Das Importformat kennt keine Kochbücher, im ZIP steht der Name deshalb als Schlagwort (höchstens 64 Zeichen).
    var schlagwort: String {
        let text = "Kochbuch: \(name)"
        return text.unicodeScalars.count <= 64 ? text : String(text.unicodeScalars.prefix(63)) + "…"
    }

    // MARK: Auswahl merken

    private static let schluessel = "kochbuch"

    static var gemerkt: Kochbuch? {
        UserDefaults.standard.data(forKey: schluessel).flatMap { try? JSONDecoder().decode(Kochbuch.self, from: $0) }
    }

    static func merken(_ buch: Kochbuch?) {
        UserDefaults.standard.set(buch.flatMap { try? JSONEncoder().encode($0) }, forKey: schluessel)
    }
}

extension Kochbuch {
    /// Sucht erst nach der id, dann nach dem Namen. So findet die App auch ein inzwischen umbenanntes Buch.
    static func finden(_ buch: Kochbuch, in buecher: [Kochbuch]) -> Kochbuch? {
        if let id = buch.id, let treffer = buecher.first(where: { $0.id == id }) { return treffer }
        return buecher.first { $0.name == buch.name } ?? buecher.first { $0.heisst(buch.name) }
    }
}

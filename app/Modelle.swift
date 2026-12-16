import Foundation

// Feldnamen wie in Tandoors recipe.json

struct Benannt: Codable, Equatable {
    var name: String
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

    var mengeText: String {
        get { no_amount ? "" : amount.formatted(.number.grouping(.never).precision(.fractionLength(0...4)).locale(Locale(identifier: "de_DE"))) }
        set {
            let text = newValue.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            if text.isEmpty {
                amount = 0
                no_amount = true
            } else if let zahl = Double(text), zahl >= 0, zahl.isFinite {
                amount = zahl
                no_amount = false
            }
        }
    }
    var einheitText: String {
        get { unit?.name ?? "" }
        set { unit = newValue.isEmpty ? nil : Benannt(name: newValue) }
    }
    var nameText: String {
        get { food?.name ?? "" }
        set { food = Benannt(name: newValue) }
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

    enum CodingKeys: CodingKey { case recipe, photo, photo_source, hints, tag_info }

    /// Für den Export: leere Zutaten entfernen, Reihenfolge neu nummerieren.
    var bereinigt: Ergebnis {
        var neu = self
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

struct Antwort: Codable {
    var results: [Ergebnis]?
    var vocabulary: [TagGruppe]?
    var error: String?
}

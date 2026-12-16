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
        if name == Self.vorschlag { steps.removeAll { $0.name.hasPrefix("Vorschlag: ") && $0.ingredients.isEmpty } }
    }
}

struct TagGruppe: Codable, Equatable, Identifiable {
    var name: String
    var tags: [String]
    var id: String { name }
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
            for i in neu.recipe.steps[s].ingredients.indices { neu.recipe.steps[s].ingredients[i].order = i }
        }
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

import Foundation

// Hinweise abhaken und unsichere Zahlen beantworten

/// Eine Zahl, die sich auf der Vorlage auf zwei Arten lesen lässt.
struct Stelle: Codable, Equatable, Identifiable {
    var hinweis: String         // genau so steht er in hints
    var alt: String             // steht im Rezept
    var neu: String             // was es auch heißen könnte
    var zeile: String
    var bild: String?           // vergrößerter Ausschnitt, JPEG als Base64

    var id: String { [hinweis, zeile, alt, neu].joined(separator: "\n") }
}

extension Ergebnis {
    // MARK: Hinweise prüfen

    var offeneHinweise: [String] { hints.filter { abgehakt?.contains($0) != true } }

    mutating func hinweisSetzen(_ hinweis: String, geprueft: Bool) {
        let andere = (abgehakt ?? []).filter { $0 != hinweis }
        abgehakt = geprueft ? andere + [hinweis] : andere
    }

    func stellen(zu hinweis: String) -> [Stelle] { (stellen ?? []).filter { $0.hinweis == hinweis } }

    /// Trägt die Zahl ein, die der Nutzer auf dem Ausschnitt erkennt, und hakt den Hinweis ab.
    /// false, wenn nicht eindeutig ist, wo sie hingehört. Dann bleibt alles, wie es ist.
    mutating func beantworten(_ stelle: Stelle, mit wert: String) -> Bool {
        guard wert == stelle.alt || recipe.zahlErsetzen(stelle.alt, durch: wert, zeile: stelle.zeile) else { return false }
        stellen?.removeAll { $0 == stelle }
        if stellen(zu: stelle.hinweis).isEmpty { hinweisSetzen(stelle.hinweis, geprueft: true) }
        return true
    }

    /// Die Zutat, um deren Menge oder Notiz es geht. nil, wenn das nicht eindeutig ist oder die Zahl in der Anleitung steht.
    func zutat(zu stelle: Stelle) -> UUID? {
        var probe = self
        guard probe.beantworten(stelle, mit: stelle.neu) else { return nil }
        return zip(recipe.steps.flatMap(\.ingredients), probe.recipe.steps.flatMap(\.ingredients)).first { $0 != $1 }?.0.id
    }
}

extension Rezept {
    /// Ersetzt eine Zahl an der Stelle, die zur Zeile der Vorlage passt: erst die Zutat, die dort steht, dann die Anleitung
    /// mit genau dieser Zeile, zuletzt die einzige Stelle im Rezept, an der die Zahl vorkommt.
    fileprivate mutating func zahlErsetzen(_ alt: String, durch neu: String, zeile: String) -> Bool {
        let betrag = Menge.lesen(alt)?.betrag
        var mengen: [(s: Int, i: Int)] = [], notizen: [(s: Int, i: Int)] = []
        for s in steps.indices {
            for (i, zutat) in steps[s].ingredients.enumerated() {
                if !zutat.is_header, !zutat.no_amount, zutat.amount == betrag { mengen.append((s, i)) }
                else if Self.treffer(alt, in: zutat.note).count == 1 { notizen.append((s, i)) }
            }
        }
        func genannt(_ muster: (String) -> String) -> [(s: Int, i: Int)] {
            mengen.filter { stelle in
                let food = steps[stelle.s].ingredients[stelle.i].food
                return [food?.name, food?.plural_name].contains { name in
                    guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return false }
                    return zeile.range(of: muster(NSRegularExpression.escapedPattern(for: name)), options: [.regularExpression, .caseInsensitive]) != nil
                }
            }
        }
        // Ganze Wörter zuerst, sonst gälte „Mehl“ auch bei „125 g Mandelmehl“
        let ganze = genannt { "(?<!\\p{L})\($0)(?!\\p{L})" }
        let passend = ganze.isEmpty ? genannt { $0 } : ganze
        if passend.count == 1 { return mengeSetzen(neu, passend[0]) }

        let satz = steps.indices.filter { !zeile.isEmpty && steps[$0].instruction.components(separatedBy: zeile).count == 2 }
        if passend.isEmpty, satz.count == 1, let neueZeile = Self.ersetzt(alt, durch: neu, in: zeile) {
            steps[satz[0]].instruction = steps[satz[0]].instruction.replacingOccurrences(of: zeile, with: neueZeile)
            return true
        }

        let anleitungen = steps.indices.flatMap { s in Self.treffer(alt, in: steps[s].instruction).map { _ in s } }
        guard mengen.count + notizen.count + anleitungen.count == 1 else { return false }
        if let menge = mengen.first { return mengeSetzen(neu, menge) }
        if let notiz = notizen.first, let text = Self.ersetzt(alt, durch: neu, in: steps[notiz.s].ingredients[notiz.i].note) {
            steps[notiz.s].ingredients[notiz.i].note = text
        } else if let s = anleitungen.first, let text = Self.ersetzt(alt, durch: neu, in: steps[s].instruction) {
            steps[s].instruction = text
        }
        return true
    }

    private mutating func mengeSetzen(_ neu: String, _ stelle: (s: Int, i: Int)) -> Bool {
        guard Menge.lesen(neu) != nil else { return false }
        steps[stelle.s].ingredients[stelle.i].mengeText = neu
        return true
    }

    /// Die Zahl als Ganzes, also „125“ weder in „1250“ noch in „1,125“.
    private static func treffer(_ zahl: String, in text: String) -> [Range<String.Index>] {
        guard !zahl.isEmpty, let muster = try? NSRegularExpression(pattern: "(?<![0-9]|[0-9][.,/])\(NSRegularExpression.escapedPattern(for: zahl))(?![0-9]|[.,/][0-9])") else { return [] }
        return muster.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }

    private static func ersetzt(_ alt: String, durch neu: String, in text: String) -> String? {
        let gefunden = treffer(alt, in: text)
        return gefunden.count == 1 ? text.replacingCharacters(in: gefunden[0], with: neu) : nil
    }
}

import Foundation

// Was die Oberfläche zu einem Eintrag sagt. Ohne Ansichten, damit es sich testen lässt (tests/versand).

extension Auftrag {
    /// Steht als Symbol hinter dem Eintrag in der Liste.
    enum Zeichen { case wartet, liest, angehalten, fehler, pruefen, schonDa, bereit, teilweise, uebersprungen, kochbuchFehlt, inTandoor }

    /// Mehrere zugleich, damit „Gibt es schon“ ein „Bitte prüfen“ nicht verdrängt.
    func zeichen(schonDa: Bool) -> [Zeichen] {
        switch stand {
        case .wartet: return [.wartet]
        case .laeuft: return [.liest]
        case .angehalten: return [.angehalten]
        case .fehler: return [.fehler]
        case .fertig: break
        }
        switch sendestand {
        case .inTandoor: return [erledigt ? .inTandoor : .kochbuchFehlt]
        case .uebersprungen: return [.uebersprungen]
        case .offen, .teilweise:
            var alle: [Zeichen] = []
            if ergebnisse.contains(where: { $0.mussGesendetWerden && !$0.offeneHinweise.isEmpty }) { alle.append(.pruefen) }
            if schonDa { alle.append(.schonDa) }
            if sendestand == .teilweise { alle.append(.teilweise) }
            return alle.isEmpty ? [.bereit] : alle
        }
    }

    /// Die zweite Zeile in der Liste. pausiert: Das Lesen wartet auf LM Studio.
    func untertitel(pausiert: Bool) -> String {
        switch stand {
        case .wartet: return pausiert ? "Wartet auf LM Studio" : "Wartet"
        case .laeuft: return fortschritt ?? "Wird gelesen …"
        case .angehalten: return "Angehalten"
        case .fehler: return "Nicht gelesen"
        case .fertig: break
        }
        return switch sendestand {
        case .offen: titel
        case .teilweise: "Teilweise in Tandoor · \(titel)"
        case .uebersprungen: ergebnisse.contains(where: \.inTandoor) ? "Teils übersprungen, Name gibt es schon" : "Übersprungen, Name gibt es schon"
        case .inTandoor: erledigt ? "In Tandoor · \(titel)" : "In Tandoor, noch nicht im Kochbuch"
        }
    }

    /// Die Fassungen mit dem Namen ihres Modells. Hat eins mehrmals gelesen, steht dabei, das wievielte Mal.
    func fassungsNamen(_ name: (String) -> String) -> [(id: UUID, name: String)] {
        var zaehler: [String: Int] = [:]
        return fassungen.map { fassung in
            let text = fassung.modell.map(name) ?? "Unbekanntes Modell"
            let nummer = zaehler[text, default: 0] + 1
            zaehler[text] = nummer
            return (fassung.id, nummer == 1 ? text : "\(text) (\(nummer). Mal)")
        }
    }
}

extension Sendeplan {
    /// Aufschrift des Hauptknopfs. offen: So viele Einträge sind noch nicht gelesen.
    func beschriftung(offen: Int) -> String { offen > 0 && !senden.isEmpty ? "Fertige senden (\(senden.count))" : "An Tandoor senden" }
}

extension Versand {
    /// Wo das Rezept in Tandoor steht. nil, wenn seine Nummer nicht bekannt ist.
    func adresse(in tandoor: URL) -> URL? { neu && id > 0 ? URL(string: "\(tandoor.absoluteString)/recipe/\(id)") : nil }
}

enum Dauer {
    static func seit(_ beginn: Date, jetzt: Date) -> String {
        let minuten = Int((jetzt.timeIntervalSince(beginn) / 60 + 0.01).rounded(.down))     // die Uhr der Ansicht tickt nicht auf die Sekunde genau
        return minuten < 1 ? "gerade begonnen" : minuten == 1 ? "seit 1 Minute" : "seit \(minuten) Minuten"
    }
}

/// Das Modell, mit dem die Engine Gesprochenes in Videos mitschreibt (videos.py).
enum Spracherkennung {
    static let modell = "large-v3-turbo"

    /// Ob es schon heruntergeladen ist. Die Datei erscheint erst, wenn sie vollständig ist.
    static func vorhanden(in ablage: URL) -> Bool {
        let wurzel = ablage.appendingPathComponent("whisper")
        func inhalt(_ ordner: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: nil)) ?? [] }
        return inhalt(wurzel).filter { $0.lastPathComponent.hasSuffix("faster-whisper-\(modell)") }
            .flatMap { inhalt($0.appendingPathComponent("snapshots")) }
            .contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent("model.bin").path) }
    }
}

// MARK: Nach dem Senden

extension Importergebnis {
    var titel: String {
        switch neu {
        case 0: kochbuecher.contains { $0.dazu > 0 } ? "Kochbuch ergänzt" : "Nichts importiert"
        case 1: "1 Rezept importiert"
        default: "\(neu) Rezepte importiert"
        }
    }

    var text: String {
        var teile: [String] = []
        if !vorhanden.isEmpty { teile.append("In Tandoor gibt es schon Rezepte mit diesem Namen, sie wurden übersprungen: \(vorhanden.gekuerzt())") }
        if let fehler { teile.append("Nicht alles hat geklappt:\n\(fehler)") }
        return (teile + kochbuecher.map(\.text)).joined(separator: "\n\n")
    }
}

extension Einsortiert {
    var text: String {
        var zahlen: [String] = []
        if dazu > 0 { zahlen.append("\(dazu) Rezept\(dazu == 1 ? "" : "e") einsortiert") }
        if schonDrin > 0 { zahlen.append("\(schonDrin) \(schonDrin == 1 ? "war" : "waren") schon drin") }
        var saetze = zahlen.isEmpty ? [] : ["Kochbuch „\(buch.name)“\(angelegt ? " (neu angelegt)" : ""): \(zahlen.joined(separator: ", "))."]
        if !offen.isEmpty { saetze.append("Nicht ins Kochbuch „\(buch.name)“ gelegt: \(offen.gekuerzt()).") }
        if let fehler { saetze.append("\(fehler)\nDie Rezepte selbst sind in Tandoor. Sende sie einfach noch einmal, dann holt die App nur das Einsortieren nach.") }
        return saetze.joined(separator: "\n")
    }
}

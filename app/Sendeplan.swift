import Foundation

// Was gesendet werden soll und was der Nutzer davor wissen muss. Ohne Netz und Oberfläche (tests/versand).

enum SendeAuswahl: Equatable { case alle, auftrag(UUID), rezept(UUID) }

struct Sendeplan: Equatable {
    /// Noch nicht in Tandoor, in der Reihenfolge der Liste.
    var senden: [Ergebnis] = []
    /// Alles Ausgewählte, auch schon Gesendetes, das noch ins Kochbuch gehört.
    var betroffen: Set<UUID> = []
    var leer: Bool { betroffen.isEmpty }

    /// Nur fertige Aufträge. Was noch gelesen wird, hält den Rest nicht auf.
    init(_ auftraege: [Auftrag], _ auswahl: SendeAuswahl) {
        for auftrag in auftraege where auftrag.stand == .fertig {
            for ergebnis in auftrag.ergebnisse {
                switch auswahl {
                case .alle: break
                case .auftrag(let id): if auftrag.id != id { continue }
                case .rezept(let id): if ergebnis.id != id { continue }
                }
                if ergebnis.mussGesendetWerden { senden.append(ergebnis) }
                if ergebnis.mussGesendetWerden || ergebnis.mussEinsortiertWerden(in: auftrag.kochbuch) { betroffen.insert(ergebnis.id) }
            }
        }
    }
}

/// Was es in Tandoor unter einem Namen schon gibt.
struct Nachgesehen {
    var name: String
    var rezepte: [VorhandenesRezept]
}

enum SendeAntwort: Equatable {
    case nurNeue            // ohne die, zu denen es schon etwas Ähnliches gibt
    case auchAehnliche      // alles, was Tandoor annimmt
}

/// Die eine Frage vor dem Senden: Dubletten, laufende Bildsuche und offene Hinweise zusammen.
struct SendeFrage: Equatable {
    struct Rezept: Equatable, Identifiable {
        var id: UUID
        var name: String
        var vorhanden: Int?         // Nummer des gleichnamigen Rezepts in Tandoor
    }

    let plan: Sendeplan
    var gleich: [Rezept] = []       // gleicher Name, Tandoor überspringt sie
    var aehnlich: [Rezept] = []
    var ohneBild: [String] = []     // dafür wird noch ein Bild gesucht
    var ungeprueft: [String] = []   // mit offenen Hinweisen
    var nichtNachgesehen: String?   // warum unklar ist, ob es die Rezepte schon gibt

    /// nil, wenn es nichts zu fragen gibt.
    init?(_ plan: Sendeplan, gefunden: [UUID: Nachgesehen], suchtBild: (UUID) -> Bool, fehler: String?) {
        self.plan = plan
        nichtNachgesehen = fehler
        var namen: Set<String> = []
        for ergebnis in plan.senden {
            let name = ergebnis.tandoorName
            let vorhanden = gefunden[ergebnis.id].flatMap { $0.name == name ? $0.rezepte : nil } ?? []
            if let treffer = vorhanden.first(where: \.gleich) {
                gleich.append(Rezept(id: ergebnis.id, name: name, vorhanden: treffer.id))
            } else if !vorhanden.isEmpty {
                aehnlich.append(Rezept(id: ergebnis.id, name: name))
            } else if namen.contains(name) {        // zweimal in der Liste, das erste legt Tandoor an
                gleich.append(Rezept(id: ergebnis.id, name: name))
            }
            namen.insert(name)
            if suchtBild(ergebnis.id) { ohneBild.append(name) }
            if !ergebnis.offeneHinweise.isEmpty { ungeprueft.append(name) }
        }
        if gleich.isEmpty, aehnlich.isEmpty, ohneBild.isEmpty, ungeprueft.isEmpty, fehler == nil { return nil }
    }

    /// Die sinnvollen Antworten, dazu gehört immer „Abbrechen“.
    var antworten: [SendeAntwort] { aehnlich.isEmpty ? [.auchAehnliche] : [.nurNeue, .auchAehnliche] }

    /// Was bei dieser Antwort hinausgeht. Gleichnamige bleiben hier, Tandoor würde sie doch nur überspringen.
    func senden(_ antwort: SendeAntwort) -> [Ergebnis] {
        let ohne = Set((gleich.filter { $0.vorhanden != nil } + (antwort == .nurNeue ? aehnlich : [])).map(\.id))
        return plan.senden.filter { !ohne.contains($0.id) }
    }

    func beschriftung(_ antwort: SendeAntwort) -> String {
        let anzahl = senden(antwort).count - gleich.filter { $0.vorhanden == nil }.count
        if anzahl == 0 { return "Überspringen" }
        if aehnlich.isEmpty { return gleich.isEmpty ? "Trotzdem senden" : anzahl == 1 ? "1 neues senden" : "\(anzahl) neue senden" }
        return antwort == .nurNeue ? "Nur neue senden (\(anzahl))" : "Auch ähnliche senden (\(anzahl))"
    }

    var titel: String {
        !gleich.isEmpty || !aehnlich.isEmpty ? "Gibt es schon in Tandoor?" : nichtNachgesehen != nil ? "Ohne Nachsehen senden?" : "Trotzdem senden?"
    }

    var text: String {
        func liste(_ namen: [String]) -> String { namen.map { "„\($0)“" }.joined(separator: ", ") }
        var teile: [String] = []
        if let nichtNachgesehen { teile.append("Ob es die Rezepte in Tandoor schon gibt, ließ sich nicht nachsehen: \(nichtNachgesehen)") }
        if !gleich.isEmpty { teile.append("Gleicher Name, Tandoor überspringt sie: \(liste(gleich.map(\.name))). Willst du beide behalten, ändere vorher den Namen.") }
        if !aehnlich.isEmpty { teile.append("Ähnlicher Name: \(liste(aehnlich.map(\.name))). Das vorhandene steht oben beim jeweiligen Rezept.") }
        if !ohneBild.isEmpty { teile.append("Hier wird noch ein Bild gesucht, sie gehen sonst ohne Bild hinaus: \(liste(ohneBild)).") }
        if !ungeprueft.isEmpty { teile.append("Hier sind noch Hinweise zu prüfen: \(liste(ungeprueft)).") }
        return teile.joined(separator: "\n\n")
    }
}

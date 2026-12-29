import Foundation

/// Entscheidet, was als Nächstes gelesen wird und was aus dem Ergebnis folgt. Immer ein Auftrag nach dem anderen.
/// Kennt weder Engine noch LM Studio, damit es sich testen lässt (tests/versand).
struct Warteschlange {
    enum Folge: Equatable {
        case gelesen
        case gescheitert
        case fassungBleibt(String)      // Neulesen gescheitert, mit Grund
        case wartet                     // das Modell fehlt gerade, es geht später von selbst weiter
        case verworfen                  // inzwischen abgebrochen oder entfernt
    }
    static let versuche = 3             // so oft darf das Modell bei einem Auftrag ausfallen, bis er als gescheitert gilt

    private(set) var laufend: UUID?
    /// Warum gerade nichts gelesen wird, obwohl etwas wartet.
    private(set) var pausiert: String?
    /// Das laufende Lesen ist abgebrochen, sein Ergebnis zählt nicht mehr.
    private(set) var verworfen = false
    private var ausfaelle: [UUID: Int] = [:]

    /// Belegt die Schlange mit dem nächsten Auftrag. nil, wenn nichts zu tun ist oder schon etwas läuft.
    mutating func naechster(_ auftraege: [Auftrag]) -> UUID? {
        guard laufend == nil, pausiert == nil, let auftrag = auftraege.first(where: { $0.stand == .wartet }) else { return nil }
        (laufend, verworfen) = (auftrag.id, false)
        return auftrag.id
    }

    /// Nach dem Blick zu LM Studio: Gibt den Auftrag zum Lesen frei. nil, wenn das Modell fehlt oder es ihn nicht mehr gibt.
    mutating func beginnen(_ auftraege: inout [Auftrag], modellFehlt: String?) -> Auftrag? {
        guard !verworfen, let i = auftraege.firstIndex(where: { $0.id == laufend }) else {
            laufend = nil
            return nil
        }
        if let modellFehlt {
            (laufend, pausiert) = (nil, modellFehlt)
            return nil
        }
        (auftraege[i].stand, auftraege[i].begonnen) = (.laeuft, .now)
        return auftraege[i]
    }

    /// Trägt ein, was beim Lesen herauskam, und gibt die Schlange frei.
    mutating func beenden(_ auftraege: inout [Auftrag], _ ausgang: Result<[Ergebnis], Error>) -> Folge {
        let id = laufend
        laufend = nil
        guard !verworfen, let id, let i = auftraege.firstIndex(where: { $0.id == id }) else { return .verworfen }
        switch ausgang {
        case .success(let ergebnisse):
            ausfaelle[id] = nil
            _ = auftraege[i].gelesen(ergebnisse, .fertig)
            return .gelesen
        case .failure(let fehler):
            let art = (fehler as? WerkzeugFehler)?.art
            if art == .modell {
                ausfaelle[id, default: 0] += 1
                if ausfaelle[id]! < Self.versuche {
                    (auftraege[i].stand, auftraege[i].fortschritt, auftraege[i].anteil) = (.wartet, nil, nil)
                    pausiert = fehler.localizedDescription
                    return .wartet
                }
            }
            ausfaelle[id] = nil
            return auftraege[i].gelesen([], .fehler(fehler.localizedDescription), art: art).map { .fassungBleibt($0) } ?? .gescheitert
        }
    }

    /// Hält einen wartenden oder laufenden Auftrag an. true, wenn dafür das laufende Lesen enden muss.
    mutating func anhalten(_ id: UUID, _ auftraege: inout [Auftrag]) -> Bool {
        if let i = auftraege.firstIndex(where: { $0.id == id }) { auftraege[i].anhalten() }
        return verwerfen([id])
    }

    /// Das Ergebnis des laufenden Lesens zählt nicht mehr, falls es zu einem dieser Aufträge gehört.
    mutating func verwerfen(_ ids: Set<UUID>) -> Bool {
        guard let laufend, ids.contains(laufend) else { return false }
        verworfen = true
        return true
    }

    /// Noch einmal lesen: nach einem Fehler, nach dem Anhalten oder mit einem anderen Modell.
    mutating func wiederholen(_ ids: Set<UUID>, _ auftraege: inout [Auftrag], modell: String? = nil) {
        for i in auftraege.indices where ids.contains(auftraege[i].id) && !auftraege[i].istOffen {
            (auftraege[i].stand, auftraege[i].fehlerArt) = (.wartet, nil)
            if let modell { auftraege[i].modell = modell }
            ausfaelle[auftraege[i].id] = nil
        }
    }

    /// Hebt die Pause auf, sobald das Modell wieder da ist. true, wenn es weitergehen kann.
    mutating func fortsetzen(modellFehlt: String?) -> Bool {
        guard pausiert != nil else { return false }
        pausiert = modellFehlt
        return pausiert == nil
    }
}

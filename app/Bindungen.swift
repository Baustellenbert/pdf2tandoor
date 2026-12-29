import SwiftUI

// Bindungen über die id statt über die Stelle in der Liste. Verschwindet ein Eintrag, während ein Feld noch darauf zugreift,
// zeigt es seinen letzten Stand, und Änderungen verpuffen. Über die Stelle stürzte die App dann ab.

extension Ablage {
    func bindung(_ zuletzt: Ergebnis) -> Binding<Ergebnis> {
        Binding(get: {
            for auftrag in self.auftraege {
                for fassung in auftrag.fassungen {
                    if let ergebnis = fassung.ergebnisse.first(where: { $0.id == zuletzt.id }) { return ergebnis }
                }
            }
            return zuletzt
        }, set: { neu in self.ergebnisAendern(zuletzt.id) { $0 = neu } })
    }

    /// true, solange etwas zu zeigen ist. Beim Schließen wird es geleert.
    func zeigt<Wert>(_ was: ReferenceWritableKeyPath<Ablage, Wert?>) -> Binding<Bool> {
        Binding(get: { self[keyPath: was] != nil }, set: { if !$0 { self[keyPath: was] = nil } })
    }
}

extension Binding where Value: MutableCollection, Value.Element: Identifiable {
    func element(_ zuletzt: Value.Element) -> Binding<Value.Element> {
        Binding<Value.Element>(get: { wrappedValue.first { $0.id == zuletzt.id } ?? zuletzt }, set: { neu in
            if let i = wrappedValue.firstIndex(where: { $0.id == zuletzt.id }) { wrappedValue[i] = neu }
        })
    }
}

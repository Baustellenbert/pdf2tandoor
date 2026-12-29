import SwiftUI

/// Die Menüs der App. Was gerade nicht geht, ist ausgegraut.
struct Menues: Commands {
    @ObservedObject var ablage: Ablage
    @ObservedObject var bilder: BildSucher
    @ObservedObject var sammlung: Sammlung

    var body: some Commands {
        CommandGroup(after: .appSettings) {
            Button("Tandoor verbinden …") { ablage.zugangOffen = true }.disabled(verdeckt)
        }
        CommandGroup(after: .newItem) {
            hinzufuegen
            Divider()
            versenden
            Divider()
            aufraeumen
            Divider()
            tandoor
        }
        ImportFromDevicesCommands()
    }

    private var hinzufuegen: some View {
        Group {
            Button("Dateien hinzufügen …") { ablage.dateienOffen = true }.keyboardShortcut("o")
            Button("Links oder Text hinzufügen …") { ablage.linkOffen = true }.keyboardShortcut("l")
            Button("Aus der Zwischenablage hinzufügen") { ablage.einfuegen() }.keyboardShortcut("v", modifiers: [.command, .shift])
            Button("Kochbuch wählen …") { ablage.kochbuchOffen = true }.keyboardShortcut("k").disabled(ablage.sendet)
        }
        .disabled(verdeckt)
    }

    private var versenden: some View {
        let plan = Sendeplan(ablage.auftraege, .alle)
        return Group {
            Button(plan.beschriftung(offen: ablage.offen)) { ablage.sendenNachEingabe() }.keyboardShortcut(.return)
                .disabled(plan.leer || ablage.sendet)
            Button("Als ZIP sichern …") { ablage.zipNachEingabe() }.keyboardShortcut("s")
                .disabled(ablage.anzahlRezepte == 0 || ablage.sendet)
        }
        .disabled(verdeckt)
    }

    private var aufraeumen: some View {
        Group {
            Button("Alle fehlgeschlagenen erneut versuchen") { ablage.allesErneut() }.disabled(!ablage.auftraege.contains(where: \.gescheitert))
            Button("Gesendete entfernen") { ablage.gesendeteEntfernen() }.disabled(!ablage.auftraege.contains(where: \.erledigt))
        }
        .disabled(verdeckt)
    }

    private var tandoor: some View {
        Group {
            Button("Bilder für Tandoor …") { bilder.offen = true }.keyboardShortcut("b")
            Button("Rezepte in Tandoor prüfen …") { sammlung.offen = true }.keyboardShortcut("p", modifiers: [.command, .shift])
            Button("Openverse-Konto …") { bilder.kontoOffen = true }
            Toggle("Bilder im Netz suchen", isOn: $bilder.imNetz)
        }
        .disabled(verdeckt)
    }

    /// Über dem Hauptfenster liegt ein Blatt oder eine Frage. ⌘⏎ und Co. sollen dann nicht dahinter wirken.
    private var verdeckt: Bool {
        let blaetter = [ablage.zugangOffen, ablage.linkOffen, ablage.dateienOffen, ablage.kochbuchOffen, !ablage.seitenFragen.isEmpty,
                        bilder.offen, bilder.kontoOffen, sammlung.offen]
        let fragen = [bilder.hinweisOffen, bilder.meldung != nil, ablage.bilderFrage != nil, ablage.sendeFrage != nil,
                      ablage.gesendet != nil, ablage.gesichert != nil, ablage.meldung != nil]
        return blaetter.contains(true) || fragen.contains(true)
    }
}

extension Ablage {
    /// Zahlenfelder übernehmen ihre Eingabe erst beim Verlassen. ⌘⏎ und ⌘S verlassen sie nicht von selbst.
    private func nachEingabe(_ danach: @escaping @MainActor () -> Void) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        Task { danach() }
    }
    func sendenNachEingabe(_ auswahl: SendeAuswahl = .alle) { nachEingabe { self.senden(auswahl) } }
    func zipNachEingabe() { nachEingabe { self.sichern() } }
}

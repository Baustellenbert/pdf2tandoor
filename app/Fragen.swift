import SwiftUI

/// Rückfragen und Meldungen des Hauptfensters.
struct Fragen: ViewModifier {
    @EnvironmentObject var ablage: Ablage
    @EnvironmentObject var bilder: BildSucher

    func body(content: Content) -> some View {
        content
            .modifier(SendeFragen())
            .bildHinweise(bilder)
            .confirmationDialog("Gehören die \(ablage.bilderFrage?.count ?? 0) Bilder zu einem Rezept?", isPresented: ablage.zeigt(\.bilderFrage)) {
                Button("Jedes Bild ist ein Rezept") { ablage.bilderUebernehmen(zusammen: false) }
                Button("Alle zusammen sind eins") { ablage.bilderUebernehmen(zusammen: true) }
                Button("Abbrechen", role: .cancel) { ablage.bilderFrage = nil }
            }
            .alert("Hinweis", isPresented: ablage.zeigt(\.meldung)) {
                Button("OK") {}
            } message: { Text(ablage.meldung ?? "") }
    }
}

/// Vor und nach dem Senden oder Sichern.
private struct SendeFragen: ViewModifier {
    @EnvironmentObject var ablage: Ablage

    func body(content: Content) -> some View {
        content
            .confirmationDialog(ablage.sendeFrage?.titel ?? "", isPresented: ablage.zeigt(\.sendeFrage), presenting: ablage.sendeFrage) { frage in
                ForEach(frage.antworten, id: \.self) { antwort in
                    Button(frage.beschriftung(antwort)) { ablage.sendenBeantwortet(frage, antwort) }
                }
                Button("Abbrechen", role: .cancel) { ablage.sendeFrage = nil }
            } message: { Text($0.text) }
            .alert(ablage.gesendet?.titel ?? "", isPresented: ablage.zeigt(\.gesendet)) {
                Button("Tandoor öffnen") { if let url = Zugang.gemerkteAdresse { NSWorkspace.shared.open(url) } }
                Button("OK", role: .cancel) {}
            } message: { Text(ablage.gesendet?.text ?? "") }
            .alert("Importdatei gespeichert", isPresented: ablage.zeigt(\.gesichert)) {
                Button("Im Finder zeigen") { [url = ablage.gesichert] in
                    if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text("In Tandoor auf „Importieren“ gehen, erst „App“, dann „Tandoor“ wählen und das ZIP hochladen, ohne es zu entpacken.\(schlagwortText)")
            }
    }

    private var schlagwortText: String {
        let woerter = Set(ablage.auftraege.filter { !$0.ergebnisse.isEmpty }.compactMap { $0.kochbuch?.schlagwort }).sorted()
        return woerter.isEmpty ? "" : "\n\nDas ZIP-Format kennt keine Kochbücher. Die Rezepte tragen stattdessen das Schlagwort \(woerter.map { "„\($0)“" }.joined(separator: " oder "))."
    }
}

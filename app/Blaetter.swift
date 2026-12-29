import SwiftUI

/// Die Fenster, die sich über das Hauptfenster legen.
struct Blaetter: ViewModifier {
    @EnvironmentObject var ablage: Ablage
    @EnvironmentObject var bilder: BildSucher
    @EnvironmentObject var sammlung: Sammlung

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $ablage.zugangOffen) { ZugangAnsicht() }
            .sheet(isPresented: $ablage.linkOffen) { LinkAnsicht() }
            .sheet(isPresented: $ablage.kochbuchOffen) { KochbuchAnsicht() }
            .sheet(isPresented: $bilder.offen) { NachruestAnsicht() }
            .sheet(isPresented: $bilder.kontoOffen) { OpenverseAnsicht() }
            .sheet(isPresented: $sammlung.offen) { SammlungAnsicht() }
            .sheet(item: .init(get: { ablage.seitenFragen.first }, set: { _ in })) { SeitenAnsicht(frage: $0).interactiveDismissDisabled() }
    }
}

/// Fragt bei langen PDFs, welche Seiten gelesen werden sollen.
struct SeitenAnsicht: View {
    @EnvironmentObject var ablage: Ablage
    let frage: SeitenFrage
    @State private var eingabe = ""

    private var auswahl: String? { SeitenFrage.auswahl(eingabe, anzahl: frage.anzahl) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Welche Seiten lesen?").font(.title2.bold())
            Text("„\(frage.datei.lastPathComponent)“ hat \(frage.anzahl) Seiten. Pro Rezept dauert das Lesen etwa 1 bis 2 Minuten, ein ganzes Kochbuch also Stunden.")
                .fixedSize(horizontal: false, vertical: true)
            TextField("Seiten", text: $eingabe, prompt: Text("z. B. 12-15, 20")).labelsHidden()
            Group {
                if eingabe.isEmpty || auswahl != nil {
                    Text("Gemeint ist die Seite in der PDF, nicht die gedruckte Seitenzahl.").foregroundStyle(.secondary)
                } else {
                    HinweisText("Bitte Seiten von 1 bis \(frage.anzahl) angeben, z. B. 12-15, 20.")
                }
            }
            .font(.caption)
            HStack {
                Button("Alle Seiten lesen") { ablage.seitenBeantwortet(frage, seiten: nil) }
                Spacer()
                Button("Abbrechen") { ablage.seitenFragen.removeAll { $0 == frage } }.keyboardShortcut(.cancelAction)
                Button("Lesen") { ablage.seitenBeantwortet(frage, seiten: auswahl) }
                    .keyboardShortcut(.defaultAction).disabled(auswahl == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

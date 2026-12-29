import SwiftUI

struct AuftragListe: View {
    @EnvironmentObject var ablage: Ablage

    var body: some View {
        List(selection: $ablage.auswahl) {
            ForEach(ablage.auftraege) { auftrag in
                AuftragZeile(auftrag: auftrag, zeichen: auftrag.zeichen(schonDa: auftrag.ergebnisse.contains { !ablage.vorhandene($0).isEmpty }))
                    .contextMenu { AuftragMenue(ablage: ablage, auftrag: auftrag) }
            }
        }
        .onDeleteCommand { if let auswahl = ablage.auswahl { ablage.entfernen(auswahl) } }
        .navigationSplitViewColumnWidth(min: 220, ideal: 280)
        .safeAreaInset(edge: .top) { KochbuchKnopf() }
        .safeAreaInset(edge: .bottom) { ModellLeiste() }
    }
}

struct AuftragZeile: View {
    @EnvironmentObject var ablage: Ablage
    let auftrag: Auftrag
    let zeichen: [Auftrag.Zeichen]

    private var namen: [String] { auftrag.ergebnisse.map(\.recipe.name) }

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(namen.isEmpty ? auftrag.titel : namen.gekuerzt()).lineLimit(1)
                stand.font(.caption)
                if let buch = auftrag.kochbuch {
                    Label(buch.name, systemImage: "book.closed").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            ForEach(zeichen, id: \.self) { ZeichenBild(zeichen: $0) }
        }
        .help(auftrag.adresse ?? (namen + [auftrag.titel]).gekuerzt())
    }

    private var stand: some View {
        HStack(spacing: 4) {
            Text(auftrag.untertitel(pausiert: ablage.pausiert != nil)).foregroundStyle(.secondary).lineLimit(1)
            if auftrag.stand == .angehalten { nochmal("Jetzt lesen") }
            if auftrag.gescheitert { nochmal("Erneut versuchen") }
        }
    }

    private func nochmal(_ text: String) -> some View {
        Group {
            Text("·").foregroundStyle(.secondary)
            Button(text) { ablage.wiederholen(auftrag.id) }.buttonStyle(.link).fixedSize()
        }
    }
}

private struct ZeichenBild: View {
    let zeichen: Auftrag.Zeichen

    var body: some View {
        if zeichen == .liest {
            ProgressView().controlSize(.small).accessibilityLabel("Wird gelesen")
        } else {
            Image(systemName: aussehen.symbol).foregroundStyle(aussehen.farbe).help(aussehen.text).accessibilityLabel(aussehen.text)
        }
    }

    private var aussehen: (symbol: String, farbe: Color, text: String) {
        switch zeichen {
        case .wartet: ("clock", .secondary, "Wartet")
        case .liest: ("hourglass", .secondary, "Wird gelesen")
        case .angehalten: ("pause.circle", .secondary, "Angehalten")
        case .fehler: ("xmark.octagon.fill", .red, "Nicht gelesen")
        case .pruefen: ("exclamationmark.triangle.fill", .orange, "Bitte prüfen")
        case .schonDa: ("doc.on.doc.fill", .orange, "Gibt es wohl schon in Tandoor")
        case .bereit: ("checkmark.circle.fill", .green, "Bereit zum Senden")
        case .teilweise: ("paperplane", .orange, "Teilweise in Tandoor")
        case .uebersprungen: ("arrow.uturn.right.circle.fill", .orange, "Übersprungen, den Namen gibt es schon in Tandoor")
        case .kochbuchFehlt: ("book.closed.fill", .orange, "In Tandoor, aber noch nicht im Kochbuch. Noch einmal senden holt das nach")
        case .inTandoor: ("paperplane.circle.fill", .green, "In Tandoor")
        }
    }
}

/// Rechtsklick auf einen Eintrag.
struct AuftragMenue: View {
    @ObservedObject var ablage: Ablage
    let auftrag: Auftrag

    var body: some View {
        if auftrag.istOffen { Button("Lesen abbrechen") { ablage.lesenAbbrechen(auftrag.id) } }
        if auftrag.stand == .angehalten { Button("Jetzt lesen") { ablage.wiederholen(auftrag.id) } }
        if auftrag.gescheitert { Button("Erneut versuchen") { ablage.wiederholen(auftrag.id) } }
        if !Sendeplan([auftrag], .auftrag(auftrag.id)).leer {
            Button("Dieses senden") { ablage.sendenNachEingabe(.auftrag(auftrag.id)) }.disabled(ablage.sendet)
        }
        if auftrag.gesendet { Button("Noch einmal senden") { ablage.erneutSenden(auftrag.id) }.disabled(ablage.sendet) }
        OriginalKnopf(originale: ablage.vorlage(auftrag))
        Divider()
        Button("Entfernen") { ablage.entfernen(auftrag.id) }
    }
}

extension Ablage {
    /// Woraus ein Eintrag gelesen wurde, soweit noch vorhanden: Link, Kopien der Dateien oder das nach dem Senden Aufgehobene.
    func vorlage(_ auftrag: Auftrag) -> [URL] {
        let da = auftrag.originale.filter { !$0.isFileURL || FileManager.default.fileExists(atPath: $0.path) }
        return da.isEmpty ? auftrag.ergebnisse.compactMap(\.versand).first { $0.neu }.map { originale($0.id) } ?? [] : da
    }
}

struct OriginalKnopf: View {
    let originale: [URL]

    var body: some View {
        if let erstes = originale.first {
            Button(erstes.isFileURL ? "Original ansehen" : "Link öffnen") { originale.forEach { NSWorkspace.shared.open($0) } }
                .help(erstes.isFileURL ? "Die Vorlage öffnen, aus der gelesen wurde" : erstes.absoluteString)
        }
    }
}

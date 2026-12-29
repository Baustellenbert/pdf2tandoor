import SwiftUI

/// Rechts im Hauptfenster: was gerade geschieht, was schiefging oder die gelesenen Rezepte.
struct AuftragAnsicht: View {
    @EnvironmentObject var ablage: Ablage
    let auftrag: Auftrag

    var body: some View {
        switch auftrag.stand {
        case .wartet: wartet
        case .laeuft: LeseAnsicht(auftrag: auftrag)
        case .angehalten: angehalten
        case .fehler(let text): FehlerAnsicht(auftrag: auftrag, text: text)
        case .fertig:
            Form {
                ForEach(auftrag.ergebnisse) { RezeptFelder(ergebnis: ablage.bindung($0), auftrag: auftrag) }
                GelesenAbschnitt(auftrag: auftrag)
            }
            .formStyle(.grouped)
        }
    }

    private var wartet: some View {
        ContentUnavailableView {
            Label(auftrag.titel, systemImage: "clock")
        } description: {
            Text(ablage.pausiert.map { "\($0)\nDanach liest die App von selbst weiter." } ?? "Kommt gleich dran")
        } actions: {
            if ablage.modellStand == .aus { LMStudioKnopf() }
            Button("Lesen abbrechen") { ablage.lesenAbbrechen(auftrag.id) }
        }
    }

    private var angehalten: some View {
        ContentUnavailableView {
            Label(auftrag.titel, systemImage: "pause.circle")
        } description: { Text("Angehalten") } actions: {
            Button("Jetzt lesen") { ablage.wiederholen(auftrag.id) }.buttonStyle(.borderedProminent)
            OriginalKnopf(originale: ablage.vorlage(auftrag))
            Button("Entfernen") { ablage.entfernen(auftrag.id) }
        }
    }
}

/// Während die Engine liest. Wie lange es noch dauert, weiß niemand, darum steht nur da, seit wann.
private struct LeseAnsicht: View {
    @EnvironmentObject var ablage: Ablage
    let auftrag: Auftrag

    var body: some View {
        VStack(spacing: 12) {
            if let anteil = auftrag.anteil {
                ProgressView(value: min(1, max(0, anteil))).frame(width: 260).accessibilityLabel("Fortschritt")
            } else {
                ProgressView().accessibilityHidden(true)
            }
            Text(auftrag.titel).font(.headline).multilineTextAlignment(.center).help(auftrag.adresse ?? auftrag.titel)
            Text(auftrag.fortschritt ?? "Wird gelesen …").foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let begonnen = auftrag.begonnen {
                TimelineView(.periodic(from: begonnen, by: 60)) { uhr in
                    Text(Dauer.seit(begonnen, jetzt: uhr.date)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !auftrag.ergebnisse.isEmpty { Text("Die bisherige Fassung bleibt erhalten.").font(.caption).foregroundStyle(.secondary) }
            Button("Lesen abbrechen") { ablage.lesenAbbrechen(auftrag.id) }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FehlerAnsicht: View {
    @EnvironmentObject var ablage: Ablage
    let auftrag: Auftrag
    let text: String

    var body: some View {
        ContentUnavailableView {
            Label(auftrag.titel, systemImage: "xmark.octagon")
        } description: {
            Text(erklaerung).textSelection(.enabled)
        } actions: {
            if auftrag.fehlerArt == .anmeldung { BrowserWahl().frame(maxWidth: 380) }
            Button("Erneut versuchen") { ablage.wiederholen(auftrag.id) }.buttonStyle(.borderedProminent)
            OriginalKnopf(originale: ablage.vorlage(auftrag))
            Button("Entfernen") { ablage.entfernen(auftrag.id) }
        }
        .help(auftrag.adresse ?? "")
    }

    private var erklaerung: String {
        switch auftrag.fehlerArt {
        case .anmeldung: "Die Plattform zeigt das nur, wenn man angemeldet ist, oder sie bremst gerade. Wähle einen Browser, in dem du dort angemeldet bist, und versuch es erneut."
        case .kein_rezept: "\(text)\n\nEs geht auch ein Bildschirmfoto vom Rezept oder der kopierte Text. Füge beides mit ⌘V ein."
        case .netz: "\(text)\n\nSteht die Verbindung wieder, versuch es erneut."
        case .modell, nil: text
        }
    }
}

/// Am Ende der Rezepte: welches Modell gelesen hat, die anderen Fassungen und noch einmal lesen.
private struct GelesenAbschnitt: View {
    @EnvironmentObject var ablage: Ablage
    let auftrag: Auftrag

    var body: some View {
        let fassungen = auftrag.fassungsNamen(name)
        Section {
            if fassungen.count > 1 {
                Picker("Gelesen mit", selection: fassung) {
                    ForEach(fassungen, id: \.id) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                .help("Jede Fassung behält deine Änderungen. Gesendet wird die gewählte.")
            } else {
                LabeledContent("Gelesen mit") { Text(fassungen.first?.name ?? "") }
            }
            LabeledContent("Noch einmal lesen") { neuLesen }
        }
        .disabled(ablage.sendet)
    }

    private var fassung: Binding<UUID?> {
        Binding(get: { auftrag.aktiveFassung }, set: { neu in
            if let neu, let i = ablage.auftraege.firstIndex(where: { $0.id == auftrag.id }) { ablage.auftraege[i].wechseln(zu: neu) }
        })
    }

    @ViewBuilder private var neuLesen: some View {
        let andere = ablage.modelle.filter { $0.geeignet && $0.schluessel != auftrag.ergebnisse.first?.modell }
        if andere.isEmpty {
            Text(ablage.modelle.isEmpty ? "LM Studio antwortet nicht" : "Kein weiteres Modell in LM Studio").foregroundStyle(.secondary)
        } else {
            Menu("Mit anderem Modell lesen") {
                ForEach(andere) { modell in
                    Button(modell.beschriftung) { ablage.neuLesen(auftrag.id, mit: modell.schluessel) }
                }
            }
            .fixedSize()
            .help("Die bisherige Fassung bleibt, du kannst danach zwischen allen wechseln")
        }
    }

    private func name(_ schluessel: String) -> String { ablage.modelle.first { $0.schluessel == schluessel }?.name ?? schluessel }
}

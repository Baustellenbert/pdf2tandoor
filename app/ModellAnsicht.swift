import SwiftUI

extension SprachModell {
    var beschriftung: String { zusatz.isEmpty ? name : "\(name) (\(zusatz))" }
}

/// Steht immer unter der Liste: welches Modell liest, und was fehlt, wenn es nicht geht.
struct ModellLeiste: View {
    @EnvironmentObject var ablage: Ablage
    @State private var adresseOffen = false
    @State private var adresse = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            stand
            auswahl
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .alert("Adresse von LM Studio", isPresented: $adresseOffen) {
            TextField("Adresse", text: $adresse, prompt: Text(verbatim: LMStudio.standard))
            Button("Übernehmen") { ablage.lmStudioAdresseSetzen(adresse) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Normalerweise \(LMStudio.standard). Läuft LM Studio auf einem anderen Rechner, gehen die Rezepttexte und Fotos dorthin.")
        }
    }

    @ViewBuilder private var stand: some View {
        if let problem {
            HinweisText(problem)
            if ablage.pausiert != nil { Text("Danach liest die App von selbst weiter.").font(.caption).foregroundStyle(.secondary) }
            if ablage.modellStand == .aus { LMStudioKnopf() }
        } else if ablage.gewaehltesModell?.siehtBilder == false {
            Text("Dieses Modell versteht keine Bilder. Rezepte liest es, Fotos kann es nicht aussuchen.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var problem: String? {
        switch ablage.modellStand {
        case .unbekannt, .bereit: ablage.pausiert
        case .aus: ablage.pausiert ?? "LM Studio antwortet nicht"
        case .zuAlt: "LM Studio ist zu alt. Die App braucht Version 0.4 oder neuer."
        case .ohneModell: ablage.modelle.contains(where: \.geeignet) ? "Bitte ein Modell wählen"
            : "In LM Studio gibt es noch kein passendes Modell. Lade dort eins herunter, am besten mit Bildverständnis."
        }
    }

    private var auswahl: some View {
        Menu {
            Picker("Modell", selection: $ablage.modell) {
                ForEach(ablage.modelle.filter(\.geeignet)) { Text($0.beschriftung).tag($0.schluessel) }
            }
            .pickerStyle(.inline)
            ForEach(ablage.modelle.filter { !$0.geeignet }) { modell in
                Button(modell.beschriftung) {}.disabled(true)
            }
            Divider()
            Button("Liste aktualisieren") { Task { await ablage.modellPruefen() } }
            Button("Adresse von LM Studio …") {
                adresse = ablage.lmStudioAdresse.absoluteString
                adresseOffen = true
            }
        } label: {
            Label(ablage.gewaehltesModell?.name ?? (ablage.modell.isEmpty ? "Modell wählen" : ablage.modell), systemImage: "cpu")
        }
        .help("Modell in LM Studio, das die Rezepte liest")
        .disabled(ablage.auftraege.contains { $0.stand == .laeuft })
    }
}

/// Startet LM Studio oder führt zum Herunterladen.
struct LMStudioKnopf: View {
    @EnvironmentObject var ablage: Ablage

    var body: some View {
        if ablage.lmStudioStartet {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text("LM Studio wird gestartet …").foregroundStyle(.secondary)
            }
        } else if ablage.lmStudioProgramm != nil {
            Button("LM Studio starten") { ablage.lmStudioStarten() }
        } else {
            Button("LM Studio herunterladen") { NSWorkspace.shared.open(URL(string: "https://lmstudio.ai")!) }
                .help("LM Studio ist kostenlos und führt das Sprachmodell auf deinem Mac aus")
        }
    }
}

import SwiftUI

/// Steht immer unter der Liste: welches Modell liest, und was fehlt, wenn es nicht geht.
struct ModellLeiste: View {
    @EnvironmentObject var ablage: Ablage
    @State private var adresseOffen = false
    @State private var adresse = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch ablage.modellStand {
            case .aus:
                Label("LM Studio antwortet nicht", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Button("LM Studio starten") { ablage.lmStudioStarten() }
            case .zuAlt:
                Label("LM Studio ist zu alt. Die App braucht Version 0.4 oder neuer.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .ohneModell:
                Label(ablage.modelle.contains(where: \.geeignet) ? "Bitte ein Modell wählen"
                      : "In LM Studio gibt es noch kein passendes Modell. Lade dort eins herunter, am besten mit Bildverständnis.",
                      systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .bereit where ablage.gewaehltesModell?.siehtBilder == false:
                Text("Dieses Modell versteht keine Bilder. Rezepte liest es, Fotos kann es nicht aussuchen.").font(.caption).foregroundStyle(.secondary)
            default: EmptyView()
            }
            Menu {
                Picker("Modell", selection: Binding(get: { ablage.modell }, set: { ablage.modell = $0 })) {
                    ForEach(ablage.modelle.filter(\.geeignet)) { modell in
                        Text(modell.zusatz.isEmpty ? modell.name : "\(modell.name) (\(modell.zusatz))").tag(modell.schluessel)
                    }
                }
                .pickerStyle(.inline)
                ForEach(ablage.modelle.filter { !$0.geeignet }) { modell in
                    Button("\(modell.name) (\(modell.zusatz))") {}.disabled(true)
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
        .fixedSize(horizontal: false, vertical: true)
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert("Adresse von LM Studio", isPresented: $adresseOffen) {
            TextField("Adresse", text: $adresse, prompt: Text(verbatim: LMStudio.standard))
            Button("Übernehmen") { ablage.lmStudioAdresseSetzen(adresse) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Normalerweise \(LMStudio.standard). Läuft LM Studio auf einem anderen Rechner, gehen die Rezepttexte und Fotos dorthin.")
        }
    }
}

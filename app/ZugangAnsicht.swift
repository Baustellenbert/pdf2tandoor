import SwiftUI

/// Fragt Adresse und Token ab, prüft beides und merkt es sich erst danach.
struct ZugangAnsicht: View {
    @Environment(\.dismiss) private var schliessen
    @State private var eingabe = Zugang.gemerkteAdresse?.absoluteString ?? ""
    @State private var token = ""
    @State private var prueft = false
    @State private var fehler: String?
    private let verbunden = Zugang.gemerkteAdresse != nil

    private var adresse: URL? { Zugang.adresse(aus: eingabe) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Mit Tandoor verbinden").font(.title2.bold())
            Form {
                TextField("Adresse", text: $eingabe, prompt: Text(verbatim: "https://tandoor.example.org"))
                SecureField("API-Token", text: $token, prompt: Text(verbunden ? "Zum Ändern neu eingeben" : "tda_…"))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Den Token legst du in Tandoor unter Einstellungen → API mit „Neu“ an. Lass den Scope auf „read write“ und kopier den Token sofort, Tandoor zeigt ihn nur einmal.")
                if let adresse {
                    Link("API-Einstellungen in Tandoor öffnen", destination: URL(string: adresse.absoluteString + "/settings/api")!)
                }
                if let adresse, Zugang(adresse: adresse, token: "").unverschluesseltNachAussen {
                    Label("Diese Adresse ist unverschlüsselt. Token und Rezepte sind unterwegs lesbar. Nimm besser https.", systemImage: "lock.open")
                        .foregroundStyle(.orange)
                }
                if let fehler {
                    Label(fehler, systemImage: "xmark.octagon.fill").foregroundStyle(.red).textSelection(.enabled)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                if verbunden {
                    Button("Verbindung entfernen", role: .destructive) {
                        Zugang.vergessen()
                        AppDelegate.ablage.verbindungGeaendert()
                        schliessen()
                    }
                }
                Spacer()
                if prueft { ProgressView().controlSize(.small) }
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Verbinden") { verbinden() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(adresse == nil || token.isEmpty || prueft)
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    private func verbinden() {
        guard let adresse else { return }
        let zugang = Zugang(adresse: adresse, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        prueft = true
        fehler = nil
        Task {
            defer { prueft = false }
            do {
                try await Tandoor(zugang).pruefen()
                try zugang.merken()
                AppDelegate.ablage.verbindungGeaendert()
                schliessen()
            } catch {
                fehler = error.localizedDescription
            }
        }
    }
}

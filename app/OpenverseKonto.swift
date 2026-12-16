import Foundation
import Security
import SwiftUI

/// Freiwilliges Konto bei Openverse (Client-ID und Secret). Ohne Konto gilt das anonyme Limit,
/// mit Konto ein höheres. Die Zugangsdaten liegen im Schlüsselbund und gehen nur an api.openverse.org.
struct OpenverseKonto: Equatable {
    var kennung: String
    var geheimnis: String

    private static let dienst = Bundle.main.bundleIdentifier ?? "local.rezept2tandoor"
    private static var suche: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: dienst, kSecAttrAccount as String: "Openverse"]
    }

    static func laden() -> OpenverseKonto? {
        var frage = suche
        frage[kSecReturnData as String] = true
        var treffer: CFTypeRef?
        guard SecItemCopyMatching(frage as CFDictionary, &treffer) == errSecSuccess, let daten = treffer as? Data,
              let teile = String(data: daten, encoding: .utf8)?.split(separator: "\n", maxSplits: 1).map(String.init),
              teile.count == 2, !teile[0].isEmpty, !teile[1].isEmpty else { return nil }
        return OpenverseKonto(kennung: teile[0], geheimnis: teile[1])
    }

    func merken() throws {
        SecItemDelete(Self.suche as CFDictionary)
        var eintrag = Self.suche
        eintrag[kSecValueData as String] = Data("\(kennung)\n\(geheimnis)".utf8)
        eintrag[kSecAttrLabel as String] = "Rezept2Tandoor: Openverse-Konto"
        let status = SecItemAdd(eintrag as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw TandoorFehler("Die Zugangsdaten lassen sich nicht im Schlüsselbund sichern (Fehler \(status)).")
        }
    }

    static func vergessen() { SecItemDelete(suche as CFDictionary) }

    /// Die Zugangsdaten für die Engine. Über die Umgebung, damit sie in keiner Prozessliste stehen.
    var umgebung: [String: String] { ["OPENVERSE_CLIENT_ID": kennung, "OPENVERSE_CLIENT_SECRET": geheimnis] }

    struct Pruefung: Decodable {
        var ok: Bool
        var grund: String
        var verifiziert: Bool?
        var modell: String?
    }

    /// Lässt die Engine ein Token holen. Gespeichert wird erst, wenn das klappt.
    func pruefen() async -> Pruefung {
        let umgebung = ProcessInfo.processInfo.environment.merging(self.umgebung) { $1 }
        return await Task.detached { () -> Pruefung in
            let p = Process()
            p.executableURL = Bundle.main.resourceURL!.appendingPathComponent("werkzeug/rezept2tandoor")
            p.arguments = ["--openverse-pruefen"]
            p.environment = umgebung
            let aus = Pipe()
            p.standardOutput = aus
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            do {
                try p.run()
                let daten = aus.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if let antwort = try? JSONDecoder().decode(Pruefung.self, from: daten) { return antwort }
                return Pruefung(ok: false, grund: "Die Prüfung hat nichts Verständliches geliefert.")
            } catch {
                return Pruefung(ok: false, grund: "Die Prüfung ließ sich nicht starten: \(error.localizedDescription)")
            }
        }.value
    }
}

/// Fenster "Openverse-Konto": anmelden, prüfen, abmelden.
struct OpenverseAnsicht: View {
    @EnvironmentObject var sucher: BildSucher
    @Environment(\.dismiss) private var schliessen
    @State private var kennung = OpenverseKonto.laden()?.kennung ?? ""
    @State private var geheimnis = ""
    @State private var prueft = false
    @State private var fehler: String?
    @State private var erfolg: String?
    private let angemeldet = OpenverseKonto.laden() != nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Openverse-Konto").font(.title2.bold())
            Text("Ohne Konto darf die App Openverse nur eingeschränkt fragen (100 Anfragen pro Minute und 1000 am Tag, geteilt mit allen im selben Netz). Mit einem kostenlosen Konto sind die Grenzen höher. Das ist freiwillig: Commons funktioniert auch ohne.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Client-ID", text: $kennung)
                SecureField("Client-Secret", text: $geheimnis, prompt: Text(angemeldet ? "Zum Ändern neu eingeben" : ""))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("So kommst du an die Zugangsdaten: Bei Openverse registrierst du die App mit einem Namen und deiner E-Mail-Adresse und bestätigst die Mail. Die Anleitung steht in der README unter „Openverse-Konto“. Die Zugangsdaten liegen im Schlüsselbund und gehen nur an api.openverse.org.")
                Link("Openverse-Dokumentation öffnen", destination: URL(string: "https://api.openverse.org/v1/")!)
                if let erfolg { Label(erfolg, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                if let fehler { Label(fehler, systemImage: "xmark.octagon.fill").foregroundStyle(.red).textSelection(.enabled) }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                if angemeldet {
                    Button("Abmelden", role: .destructive) {
                        OpenverseKonto.vergessen()
                        sucher.kontoGeaendert()
                        schliessen()
                    }
                }
                Spacer()
                if prueft { ProgressView().controlSize(.small) }
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Anmelden") { anmelden() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(kennung.trimmingCharacters(in: .whitespaces).isEmpty || geheimnis.isEmpty || prueft)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private func anmelden() {
        let konto = OpenverseKonto(kennung: kennung.trimmingCharacters(in: .whitespacesAndNewlines),
                                   geheimnis: geheimnis.trimmingCharacters(in: .whitespacesAndNewlines))
        prueft = true
        fehler = nil
        erfolg = nil
        Task {
            let antwort = await konto.pruefen()
            prueft = false
            guard antwort.ok else { fehler = antwort.grund; return }
            do {
                try konto.merken()
            } catch {
                fehler = error.localizedDescription
                return
            }
            sucher.kontoGeaendert()
            if antwort.verifiziert == false {
                erfolg = "Angemeldet, aber Openverse hält die E-Mail-Adresse noch für unbestätigt. Höhere Grenzen gibt es erst nach der Bestätigung."
                geheimnis = ""
            } else {
                schliessen()
            }
        }
    }
}

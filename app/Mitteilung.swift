import AppKit
import UserNotifications

/// Was die App nach außen zeigt, während sie im Hintergrund liest: Zahl am Dock, wacher Mac und eine Mitteilung am Ende.
@MainActor
final class Mitteilung {
    private var wach: NSObjectProtocol?

    /// offen: so viele Aufträge stehen aus. liest: gerade läuft einer, dann soll der Mac nicht einschlafen.
    func stand(offen: Int, liest: Bool) {
        NSApplication.shared.dockTile.badgeLabel = offen > 0 ? String(offen) : nil
        if liest, wach == nil {
            wach = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Rezepte werden gelesen")
            // Jetzt fragen, solange noch jemand davorsitzt. macOS fragt nur beim ersten Mal wirklich
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        } else if !liest, let aktiv = wach {
            ProcessInfo.processInfo.endActivity(aktiv)
            wach = nil
        }
    }

    /// Meldet sich nur, wenn gerade ein anderes Programm vorn ist.
    func fertig(rezepte: Int, fehler: Int) {
        guard !NSApplication.shared.isActive, rezepte + fehler > 0 else { return }
        Task {
            let zentrale = UNUserNotificationCenter.current(), inhalt = UNMutableNotificationContent()
            inhalt.title = "Alles gelesen"
            inhalt.body = Self.text(rezepte: rezepte, fehler: fehler)
            inhalt.sound = .default
            do {
                guard await zentrale.notificationSettings().authorizationStatus == .authorized else { throw CocoaError(.featureUnsupported) }
                try await zentrale.add(UNNotificationRequest(identifier: "gelesen", content: inhalt, trigger: nil))
            } catch {
                // Nicht erlaubt, oder macOS lehnt sie bei der nur lokal signierten App ab
                NSApplication.shared.requestUserAttention(.informationalRequest)
            }
        }
    }

    private static func text(rezepte: Int, fehler: Int) -> String {
        [rezepte == 1 ? "1 Rezept ist bereit." : rezepte > 1 ? "\(rezepte) Rezepte sind bereit." : nil,
         fehler == 1 ? "1 Eintrag hat nicht geklappt." : fehler > 1 ? "\(fehler) Einträge haben nicht geklappt." : nil].compactMap { $0 }.joined(separator: " ")
    }
}

import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum Beenden { case nein, fragt, laeuft }

    @MainActor static let ablage = Ablage()
    private var beenden = Beenden.nein

    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.servicesProvider = self }

    func application(_ application: NSApplication, open urls: [URL]) {
        Self.ablage.annehmen(urls)
    }

    /// Menü „Dienste“ in jeder App, siehe NSServices in Info.plist. Ohne Link gilt der markierte Text als Rezept.
    @MainActor @objc func rezeptLesen(_ inhalt: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        Self.ablage.linkAnnehmen(inhalt.string(forType: .URL) ?? inhalt.string(forType: .string) ?? "")
    }

    /// ⌘V, wenn weder ein Textfeld noch eine Ansicht zuständig ist: Hier endet die Suche von macOS nach einem Empfänger.
    @MainActor @objc func paste(_ sender: Any?) {
        if NSApp.keyWindow?.sheetParent == nil { Self.ablage.einfuegen() }
    }

    // MARK: Beenden

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch beenden {        // ein zweites ⌘Q
        case .fragt: return .terminateCancel
        case .laeuft: return .terminateLater
        case .nein: beenden = .fragt
        }
        let ablage = Self.ablage
        // Die Liste steht nach dem nächsten Start wieder da, Angefangenes liest die App dann neu
        let ungesichert = !ablage.listeSichern() && !ablage.auftraege.isEmpty
        let gruende = [ungesichert ? "Die Liste lässt sich nicht sichern. Die gelesenen Rezepte gehen sonst verloren." : nil, ablage.grundGegenBeenden].compactMap { $0 }
        guard gruende.isEmpty || trotzdem(gruende.joined(separator: "\n\n")) else {
            beenden = .nein
            return .terminateCancel
        }
        beenden = .laeuft
        Task {
            await ablage.beenden()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { Self.ablage.aufraeumen() }

    @MainActor private func trotzdem(_ grund: String) -> Bool {
        let frage = NSAlert()
        frage.messageText = "Wirklich beenden?"
        frage.informativeText = grund
        frage.addButton(withTitle: "Abbrechen")
        frage.addButton(withTitle: "Trotzdem beenden")
        return frage.runModal() == .alertSecondButtonReturn
    }
}

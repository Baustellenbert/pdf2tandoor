import SwiftUI

@main
struct Rezept2TandoorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Rezept2Tandoor", id: "haupt") {
            Hauptfenster().environmentObject(AppDelegate.ablage)
                .environmentObject(AppDelegate.ablage.bilder).environmentObject(AppDelegate.ablage.nachruesten)
                .environmentObject(AppDelegate.ablage.sammlung)
        }
        .defaultSize(width: 980, height: 700)
        .commands { Menues(ablage: AppDelegate.ablage, bilder: AppDelegate.ablage.bilder, sammlung: AppDelegate.ablage.sammlung) }
        Settings { EinstellungenAnsicht().environmentObject(AppDelegate.ablage) }
    }
}

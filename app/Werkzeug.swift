import Foundation

struct WerkzeugFehler: LocalizedError {
    let errorDescription: String?
}

/// Die mitgelieferte Engine: rezept2tandoor.py mit eigenem Python, beides gebaut von bauen.sh.
enum Werkzeug {
    static func prozess(_ argumente: [String], umgebung: [String: String] = [:]) -> Process {
        let ordner = Bundle.main.resourceURL!
        let p = Process()
        p.executableURL = ordner.appendingPathComponent("python/bin/python3")
        // Ohne die Python-Einstellungen des Nutzers (-E, -s) und ohne in die signierte App zu schreiben (-B)
        p.arguments = ["-E", "-s", "-B", ordner.appendingPathComponent("engine/rezept2tandoor.py").path] + argumente
        if !umgebung.isEmpty { p.environment = ProcessInfo.processInfo.environment.merging(umgebung) { $1 } }
        p.standardError = FileHandle.nullDevice
        return p
    }
}

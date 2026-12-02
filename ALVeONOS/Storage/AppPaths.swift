import Foundation

/// Emplacements sur disque.
/// - `Documents/Models`, `Documents/Projects` et `Documents/Skills` sont visibles dans l'app Fichiers (UIFileSharingEnabled) :
///   on peut y déposer un .gguf ou des fichiers de projet à la main.
/// - Les données internes (mémoire, conversations, benchmarks) sont dans Application Support, hors de vue.
enum AppPaths {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ALVEON", isDirectory: true)
    }

    static var models: URL { documents.appendingPathComponent("Models", isDirectory: true) }
    static var projects: URL { documents.appendingPathComponent("Projects", isDirectory: true) }
    static var skills: URL { documents.appendingPathComponent("Skills", isDirectory: true) }
    static var memory: URL { support.appendingPathComponent("Memory", isDirectory: true) }
    static var chats: URL { support.appendingPathComponent("Chats", isDirectory: true) }
    static var benchmarks: URL { support.appendingPathComponent("benchmarks.json") }

    static func prepare() {
        for dir in [models, projects, skills, memory, chats] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}

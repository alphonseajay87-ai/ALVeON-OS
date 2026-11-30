import Foundation

struct MemoryItem: Codable, Identifiable, Equatable {
    var id: String
    var text: String
    var tags: [String]
    /// nil = souvenir global ; sinon réservé à ce projet.
    var project: String?
    var date: Date
}

/// Mémoire persistante locale. Stockée en JSON, consultable et supprimable depuis l'interface.
@MainActor
final class MemoryStore: ObservableObject {
    @Published private(set) var items: [MemoryItem] = []

    private let fileURL: URL

    init(fileURL: URL = AppPaths.memory.appendingPathComponent("memory.json")) {
        self.fileURL = fileURL
        load()
    }

    @discardableResult
    func add(text: String, tags: [String] = [], project: String? = nil) -> MemoryItem? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        // Évite les doublons exacts.
        if let existing = items.first(where: { $0.text.caseInsensitiveCompare(clean) == .orderedSame && $0.project == project }) {
            return existing
        }
        let item = MemoryItem(
            id: String(UUID().uuidString.prefix(6)).lowercased(),
            text: String(clean.prefix(500)), tags: tags, project: project, date: Date())
        items.insert(item, at: 0)
        save()
        return item
    }

    func remove(id: String) {
        items.removeAll { $0.id == id }
        save()
    }

    func item(id: String) -> MemoryItem? { items.first { $0.id == id } }

    /// Recherche par mots-clés (sans accents ni casse). Les souvenirs du projet courant passent en premier.
    func search(query: String, project: String?, limit: Int = 5) -> [MemoryItem] {
        let words = Self.words(query)
        let visible = items.filter { $0.project == nil || $0.project == project }
        guard !words.isEmpty else { return Array(visible.prefix(limit)) }

        let scored: [(MemoryItem, Double)] = visible.map { item in
            let haystack = Self.words(item.text + " " + item.tags.joined(separator: " "))
            let overlap = Double(words.intersection(haystack).count)
            let projectBonus = (item.project != nil && item.project == project) ? 0.5 : 0
            return (item, overlap > 0 ? overlap + projectBonus : 0)
        }
        return scored.filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 || ($0.1 == $1.1 && $0.0.date > $1.0.date) }
            .prefix(limit).map { $0.0 }
    }

    static func words(_ text: String) -> Set<String> {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let parts = folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
        return Set(parts.filter { $0.count >= 3 })
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([MemoryItem].self, from: data) else { return }
        items = decoded
    }

    private func save() {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

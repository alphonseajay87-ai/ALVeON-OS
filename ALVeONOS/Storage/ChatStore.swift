import Foundation

struct PlanStep: Codable, Identifiable, Equatable {
    enum Status: String, Codable { case pending, in_progress, done }
    var id = UUID()
    var title: String
    var status: Status = .pending
}

struct Conversation: Codable, Equatable {
    var messages: [ChatMessage] = []
    var plan: [PlanStep] = []
}

/// Une conversation persistante par projet.
enum ChatStore {
    private static func fileURL(project: String) -> URL {
        let safe = ProjectStore.sanitize(project).replacingOccurrences(of: " ", with: "_")
        return AppPaths.chats.appendingPathComponent("\(safe).json")
    }

    static func load(project: String) -> Conversation {
        guard let data = try? Data(contentsOf: fileURL(project: project)),
              let conv = try? JSONDecoder().decode(Conversation.self, from: data) else { return Conversation() }
        return conv
    }

    static func save(_ conversation: Conversation, project: String) {
        AppPaths.prepare()
        if let data = try? JSONEncoder().encode(conversation) {
            try? data.write(to: fileURL(project: project), options: .atomic)
        }
    }

    static func delete(project: String) {
        try? FileManager.default.removeItem(at: fileURL(project: project))
    }
}

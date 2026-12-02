import Foundation

struct Project: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var url: URL { AppPaths.projects.appendingPathComponent(name, isDirectory: true) }
    var sandbox: ProjectSandbox { ProjectSandbox(root: url) }
}

/// Un projet = un dossier dans Documents/Projects (visible dans l'app Fichiers).
@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [Project] = []
    @Published var selected: Project?

    static let contextFileName = "PROJECT.md"

    init() {
        AppPaths.prepare()
        refresh()
        if projects.isEmpty { _ = create(name: "Mon premier projet") }
        selected = selected ?? projects.first
    }

    func refresh() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: AppPaths.projects, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        projects = urls
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { Project(name: $0.lastPathComponent) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if let s = selected, !projects.contains(s) { selected = projects.first }
    }

    @discardableResult
    func create(name rawName: String) -> Project? {
        let name = Self.sanitize(rawName)
        guard !name.isEmpty else { return nil }

        var final = name
        var n = 2
        while FileManager.default.fileExists(atPath: AppPaths.projects.appendingPathComponent(final).path) {
            final = "\(name) \(n)"
            n += 1
        }
        let project = Project(name: final)
        try? FileManager.default.createDirectory(at: project.url, withIntermediateDirectories: true)

        let starter = "# \(final)\n\nDécrivez ici le projet : objectif, langage, conventions.\nL'agent lit ce fichier au début de chaque conversation.\n"
        try? starter.write(to: project.url.appendingPathComponent(Self.contextFileName), atomically: true, encoding: .utf8)

        refresh()
        selected = project
        return project
    }

    func delete(_ project: Project) {
        try? FileManager.default.removeItem(at: project.url)
        ChatStore.delete(project: project.name)
        refresh()
        selected = selected ?? projects.first
    }

    nonisolated static func sanitize(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\0")
        let cleaned = name.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return String(cleaned.prefix(60))
    }

    func contextText(for project: Project, limit: Int = 2000) -> String {
        let url = project.url.appendingPathComponent(Self.contextFileName)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return String(text.prefix(limit))
    }
}

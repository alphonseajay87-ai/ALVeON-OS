import Foundation

struct ToolSpec {
    let name: String
    let signature: String
    let description: String
    let needsApproval: Bool
}

struct ToolResult {
    var output: String
    var isError: Bool = false
}

struct ApprovalRequest: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
}

enum ToolCatalog {
    static let all: [ToolSpec] = [
        ToolSpec(name: "list_files", signature: "list_files(path=\".\")",
                 description: "Liste le contenu d'un dossier du projet.", needsApproval: false),
        ToolSpec(name: "read_file", signature: "read_file(path, start_line?, end_line?)",
                 description: "Lit un fichier texte (lignes numérotées).", needsApproval: false),
        ToolSpec(name: "search_files", signature: "search_files(query, path=\".\")",
                 description: "Cherche un texte dans les fichiers du projet.", needsApproval: false),
        ToolSpec(name: "write_file", signature: "write_file(path, content)",
                 description: "Crée ou remplace un fichier entier. Demande l'accord de l'utilisateur.", needsApproval: true),
        ToolSpec(name: "edit_file", signature: "edit_file(path, old, new)",
                 description: "Remplace un extrait unique `old` par `new` dans un fichier. Préféré à write_file pour les petites modifications. Demande l'accord de l'utilisateur.", needsApproval: true),
        ToolSpec(name: "make_dir", signature: "make_dir(path)",
                 description: "Crée un dossier.", needsApproval: false),
        ToolSpec(name: "delete_file", signature: "delete_file(path)",
                 description: "Supprime un fichier ou dossier. Demande l'accord de l'utilisateur.", needsApproval: true),
        ToolSpec(name: "update_plan", signature: "update_plan(steps=[{\"title\", \"status\"}])",
                 description: "Définit ou met à jour la liste des étapes d'une tâche (status : pending, in_progress, done).", needsApproval: false),
        ToolSpec(name: "memory_save", signature: "memory_save(text, tags?, scope=\"project\"|\"global\")",
                 description: "Retient un fait durable (préférence, décision, information utile).", needsApproval: false),
        ToolSpec(name: "memory_search", signature: "memory_search(query)",
                 description: "Cherche dans la mémoire persistante.", needsApproval: false),
        ToolSpec(name: "use_skill", signature: "use_skill(name, file?)",
                 description: "Charge les instructions d'un skill installé (ou l'un de ses fichiers annexes). À appeler avant de suivre un skill.", needsApproval: false),
        ToolSpec(name: "memory_forget", signature: "memory_forget(id)",
                 description: "Oublie un souvenir. Demande l'accord de l'utilisateur.", needsApproval: true),
    ]

    static func spec(named name: String) -> ToolSpec? { all.first { $0.name == name } }
}

/// Exécute les outils dans le bac à sable du projet courant.
@MainActor
final class ToolExecutor {
    let sandbox: ProjectSandbox
    let memory: MemoryStore
    let projectName: String
    let skills: SkillStore?
    var onPlanUpdate: ([PlanStep]) -> Void = { _ in }

    static let maxOutputChars = 12_000
    static let defaultReadLines = 250

    init(sandbox: ProjectSandbox, memory: MemoryStore, projectName: String, skills: SkillStore? = nil) {
        self.skills = skills
        self.sandbox = sandbox
        self.memory = memory
        self.projectName = projectName
    }

    // MARK: Approbation

    /// Retourne une demande d'accord pour les actions qui modifient ou suppriment, nil sinon.
    func approvalRequest(for call: ToolCall) -> ApprovalRequest? {
        guard let spec = ToolCatalog.spec(named: call.name), spec.needsApproval else { return nil }

        switch call.name {
        case "write_file":
            let path = call.string("path", "file_path", "filename") ?? "?"
            let content = call.string("content", "text", "contents") ?? ""
            let newLines = content.split(separator: "\n", omittingEmptySubsequences: false).count
            let kind: String
            if sandbox.exists(path), let old = try? sandbox.readText(path) {
                let oldLines = old.split(separator: "\n", omittingEmptySubsequences: false).count
                kind = "Remplace le fichier existant (\(oldLines) → \(newLines) lignes)."
            } else {
                kind = "Nouveau fichier (\(newLines) lignes)."
            }
            return ApprovalRequest(title: "Écrire \(path)", detail: kind + "\n\n" + Self.preview(content, lines: 14))

        case "edit_file":
            let path = call.string("path", "file_path", "filename") ?? "?"
            let old = call.string("old", "old_string", "search") ?? ""
            let new = call.string("new", "new_string", "replace") ?? ""
            let detail = Self.preview(old.split(separator: "\n", omittingEmptySubsequences: false).map { "- \($0)" }.joined(separator: "\n"), lines: 8)
                + "\n" + Self.preview(new.split(separator: "\n", omittingEmptySubsequences: false).map { "+ \($0)" }.joined(separator: "\n"), lines: 8)
            return ApprovalRequest(title: "Modifier \(path)", detail: detail)

        case "delete_file":
            let path = call.string("path", "file_path", "filename") ?? "?"
            return ApprovalRequest(title: "Supprimer \(path)", detail: "Cette suppression est définitive.")

        case "memory_forget":
            let id = call.string("id") ?? "?"
            let text = memory.item(id: id)?.text ?? "(souvenir introuvable)"
            return ApprovalRequest(title: "Oublier le souvenir \(id)", detail: text)

        default:
            return ApprovalRequest(title: call.summary, detail: "")
        }
    }

    private static func preview(_ text: String, lines: Int) -> String {
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        let head = all.prefix(lines).joined(separator: "\n")
        return all.count > lines ? head + "\n… (+\(all.count - lines) lignes)" : head
    }

    // MARK: Exécution

    func run(_ call: ToolCall) -> ToolResult {
        do {
            let output = try execute(call)
            return ToolResult(output: Self.cap(output))
        } catch {
            return ToolResult(output: "Erreur : \(error.localizedDescription)", isError: true)
        }
    }

    private struct ToolError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func execute(_ call: ToolCall) throws -> String {
        switch call.name {
        case "list_files":
            let path = call.string("path", "dir", "directory") ?? "."
            let entries = try sandbox.list(path)
            if entries.isEmpty { return "Dossier vide : \(path)" }
            let lines = entries.map { e -> String in
                e.isDirectory ? "\(e.name)/" : "\(e.name) (\(ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file)))"
            }
            return "Dossier \(path) — \(entries.count) éléments :\n" + lines.joined(separator: "\n")

        case "read_file":
            guard let path = call.string("path", "file_path", "filename") else { throw ToolError(message: "paramètre `path` manquant") }
            let text = try sandbox.readText(path)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            let start = max(1, call.int("start_line", "start") ?? 1)
            let requestedEnd = call.int("end_line", "end") ?? (start + Self.defaultReadLines - 1)
            let end = min(lines.count, max(start, requestedEnd))
            guard start <= lines.count else { return "\(path) : \(lines.count) lignes, start_line hors limites." }
            let body = (start...end).map { n -> String in
                let num = String(n)
                return String(repeating: " ", count: max(0, 4 - num.count)) + num + " | " + String(lines[n - 1])
            }.joined(separator: "\n")
            let remaining = lines.count - end
            return "\(path) (lignes \(start)-\(end) sur \(lines.count))\n" + body
                + (remaining > 0 ? "\n[… \(remaining) lignes restantes — utilise start_line=\(end + 1)]" : "")

        case "search_files":
            guard let query = call.string("query", "pattern", "text") else { throw ToolError(message: "paramètre `query` manquant") }
            let hits = try sandbox.search(query: query, path: call.string("path") ?? ".")
            if hits.isEmpty { return "Aucun résultat pour « \(query) »." }
            return hits.map { "\($0.path):\($0.line): \($0.text)" }.joined(separator: "\n")

        case "write_file":
            guard let path = call.string("path", "file_path", "filename") else { throw ToolError(message: "paramètre `path` manquant") }
            guard let content = call.string("content", "text", "contents") else { throw ToolError(message: "paramètre `content` manquant") }
            let existed = sandbox.exists(path)
            try sandbox.write(path, content: content)
            return "\(existed ? "Fichier remplacé" : "Fichier créé") : \(path) (\(content.utf8.count) octets)"

        case "edit_file":
            guard let path = call.string("path", "file_path", "filename") else { throw ToolError(message: "paramètre `path` manquant") }
            guard let old = call.string("old", "old_string", "search"),
                  let new = call.string("new", "new_string", "replace") else {
                throw ToolError(message: "paramètres `old` et `new` requis")
            }
            try sandbox.replace(path, old: old, new: new)
            return "Fichier modifié : \(path)"

        case "make_dir":
            guard let path = call.string("path", "dir") else { throw ToolError(message: "paramètre `path` manquant") }
            try sandbox.makeDirectory(path)
            return "Dossier créé : \(path)"

        case "delete_file":
            guard let path = call.string("path", "file_path", "filename") else { throw ToolError(message: "paramètre `path` manquant") }
            try sandbox.delete(path)
            return "Supprimé : \(path)"

        case "update_plan":
            let steps = Self.parsePlan(call.arguments["steps"] ?? call.arguments["plan"])
            guard !steps.isEmpty else { throw ToolError(message: "paramètre `steps` manquant ou vide") }
            onPlanUpdate(steps)
            let done = steps.filter { $0.status == .done }.count
            return "Plan mis à jour : \(done)/\(steps.count) étapes terminées."

        case "memory_save":
            guard let text = call.string("text", "content", "fact") else { throw ToolError(message: "paramètre `text` manquant") }
            let tags = (call.arguments["tags"] as? [String]) ?? (call.string("tags")?.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? [])
            let global = (call.string("scope") ?? "project").lowercased() == "global"
            guard let item = memory.add(text: text, tags: tags, project: global ? nil : projectName) else {
                throw ToolError(message: "texte vide")
            }
            return "Souvenir enregistré [\(item.id)] (\(global ? "global" : "projet \(projectName)"))."

        case "memory_search":
            guard let query = call.string("query", "text") else { throw ToolError(message: "paramètre `query` manquant") }
            let found = memory.search(query: query, project: projectName, limit: 8)
            if found.isEmpty { return "Aucun souvenir trouvé pour « \(query) »." }
            return found.map { "[\($0.id)] \($0.text)" }.joined(separator: "\n")

        case "memory_forget":
            guard let id = call.string("id") else { throw ToolError(message: "paramètre `id` manquant") }
            guard memory.item(id: id) != nil else { throw ToolError(message: "souvenir \(id) introuvable") }
            memory.remove(id: id)
            return "Souvenir \(id) oublié."

        case "use_skill":
            guard let name = call.string("name", "skill") else { throw ToolError(message: "paramètre `name` manquant") }
            guard let store = skills else { throw ToolError(message: "skills indisponibles") }
            guard let skill = store.find(name: name), skill.enabled else {
                let list = store.enabledSkills.map(\.name).joined(separator: ", ")
                throw ToolError(message: "skill « \(name) » introuvable ou désactivé. Skills disponibles : " + (list.isEmpty ? "aucun" : list))
            }
            if let file = call.string("file", "path") {
                return "Skill \(skill.name) — fichier \(file)\n" + (try store.readFile(skill, path: file))
            }
            var out = "Skill « \(skill.name) » — suis ces instructions :\n" + store.instructions(skill)
            let annex = store.annexFiles(skill)
            if !annex.isEmpty {
                out += "\n\nFichiers annexes (lisibles avec use_skill(name, file)) : " + annex.joined(separator: ", ")
            }
            return out

        default:
            throw ToolError(message: "outil inconnu : \(call.name). Outils disponibles : "
                            + ToolCatalog.all.map(\.name).joined(separator: ", "))
        }
    }

    static func parsePlan(_ raw: Any?) -> [PlanStep] {
        guard let array = raw as? [Any] else { return [] }
        return array.compactMap { element -> PlanStep? in
            if let s = element as? String { return PlanStep(title: s) }
            guard let d = element as? [String: Any],
                  let title = (d["title"] ?? d["step"] ?? d["task"]) as? String else { return nil }
            let status = PlanStep.Status(rawValue: ((d["status"] as? String) ?? "pending").replacingOccurrences(of: "-", with: "_")) ?? .pending
            return PlanStep(title: title, status: status)
        }
    }

    static func cap(_ text: String) -> String {
        guard text.count > maxOutputChars else { return text }
        return String(text.prefix(maxOutputChars)) + "\n[… sortie tronquée]"
    }
}

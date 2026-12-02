import Foundation

// MARK: - Modèle

struct Skill: Identifiable, Equatable {
    var id: String { folderName }
    var folderName: String
    var name: String
    var description: String
    var enabled: Bool
}

// MARK: - Lecture de SKILL.md (frontmatter + corps)

enum SkillParser {
    struct Parsed: Equatable {
        var name: String?
        var description: String?
        var body: String
    }

    static let mainFileNames = ["SKILL.md", "skill.md", "Skill.md"]

    static func parse(_ text: String) -> Parsed {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return Parsed(name: nil, description: nil, body: normalized)
        }
        let header = Array(lines[1..<end])
        let body = lines[(end + 1)...].joined(separator: "\n")
        let values = parseHeader(header)
        return Parsed(name: values["name"], description: values["description"], body: body)
    }

    private static func parseHeader(_ lines: [String]) -> [String: String] {
        var values: [String: String] = [:]
        var i = 0
        while i < lines.count {
            let line = lines[i]
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else {
                i += 1
                continue
            }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)

            if [">", "|", ">-", "|-", ">+", "|+"].contains(value) {
                // Valeur sur plusieurs lignes indentées.
                var parts: [String] = []
                var j = i + 1
                while j < lines.count && (lines[j].hasPrefix(" ") || lines[j].hasPrefix("\t") || lines[j].isEmpty) {
                    let t = lines[j].trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty { parts.append(t) }
                    j += 1
                }
                value = parts.joined(separator: " ")
                i = j
            } else {
                i += 1
            }
            values[key] = unquote(value)
        }
        return values
    }

    private static func unquote(_ s: String) -> String {
        guard s.count >= 2 else { return s }
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    /// Description de secours : première ligne de texte qui n'est pas un titre.
    static func fallbackDescription(_ body: String) -> String {
        for raw in body.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("---") { continue }
            return String(line.prefix(160))
        }
        return "Aucune description."
    }

    /// Forme normalisée pour comparer des noms : minuscules, sans accents, tirets.
    static func slug(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var out = ""
        var lastDash = false
        for ch in folded {
            if ch.isLetter || ch.isNumber {
                out.append(ch)
                lastDash = false
            } else if !lastDash && !out.isEmpty {
                out.append("-")
                lastDash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return String(out.prefix(60))
    }

    static func folderSlug(_ text: String) -> String {
        let s = slug(text)
        return s.isEmpty ? "skill" : s
    }
}

// MARK: - Stockage

/// Les skills sont des dossiers `Documents/Skills/<nom>/SKILL.md` (visibles dans l'app Fichiers).
/// Un skill est un mode d'emploi en texte : l'agent le lit avec l'outil `use_skill`. Les scripts qu'il contient ne sont jamais exécutés.
@MainActor
final class SkillStore: ObservableObject {
    @Published private(set) var skills: [Skill] = []
    @Published var message: String?
    @Published private(set) var isWorking = false

    /// Taille maximale des instructions renvoyées à l'agent (le contexte d'un petit modèle est court).
    nonisolated static let maxBodyChars = 3500

    private let root: URL
    private let defaults: UserDefaults
    private let enabledKey = "alveon.enabledSkills"
    private let seededKey = "alveon.skillsSeeded"

    init(root: URL = AppPaths.skills, defaults: UserDefaults = .standard) {
        self.root = root
        self.defaults = defaults
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        seedIfNeeded()
        refresh()
    }

    var enabledSkills: [Skill] { skills.filter { $0.enabled } }

    // MARK: Lecture

    func refresh() {
        let enabled = Set(defaults.stringArray(forKey: enabledKey) ?? [])
        let dirs = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []

        var found: [Skill] = []
        for dir in dirs {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let text = Self.readMainFile(in: dir) else { continue }
            let parsed = SkillParser.parse(text)
            let folder = dir.lastPathComponent
            found.append(Skill(
                folderName: folder,
                name: parsed.name ?? folder,
                description: parsed.description ?? SkillParser.fallbackDescription(parsed.body),
                enabled: enabled.contains(folder)))
        }
        skills = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func find(name: String) -> Skill? {
        let key = SkillParser.slug(name)
        guard !key.isEmpty else { return nil }
        return skills.first { SkillParser.slug($0.folderName) == key || SkillParser.slug($0.name) == key }
    }

    /// « /revue-de-code corrige ce fichier » → le skill nommé, s'il existe et s'il est activé.
    func matchSlash(_ text: String) -> Skill? {
        guard text.hasPrefix("/") else { return nil }
        let token = text.dropFirst().prefix(while: { !$0.isWhitespace })
        guard !token.isEmpty, let skill = find(name: String(token)), skill.enabled else { return nil }
        return skill
    }

    func directory(of skill: Skill) -> URL {
        root.appendingPathComponent(skill.folderName, isDirectory: true)
    }

    func mainText(_ skill: Skill) -> String {
        Self.readMainFile(in: directory(of: skill)) ?? ""
    }

    /// Instructions du skill sans le frontmatter, tronquées pour tenir dans le contexte.
    func instructions(_ skill: Skill, maxChars: Int = SkillStore.maxBodyChars) -> String {
        let body = SkillParser.parse(mainText(skill)).body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.count > maxChars else { return body }
        return String(body.prefix(maxChars)) + "\n[… skill tronqué : trop long pour le contexte]"
    }

    /// Fichiers annexes du skill (chemins relatifs), hors SKILL.md.
    func annexFiles(_ skill: Skill, limit: Int = 40) -> [String] {
        let base = directory(of: skill).standardizedFileURL
        guard let walker = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }

        var out: [String] = []
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            var rel = url.standardizedFileURL.path
            if rel.hasPrefix(base.path + "/") { rel = String(rel.dropFirst(base.path.count + 1)) }
            if SkillParser.mainFileNames.contains(rel) { continue }
            out.append(rel)
            if out.count >= limit { break }
        }
        return out.sorted()
    }

    /// Lit un fichier annexe. Le chemin est confiné au dossier du skill.
    func readFile(_ skill: Skill, path: String) throws -> String {
        try ProjectSandbox(root: directory(of: skill)).readText(path)
    }

    // MARK: Activation / suppression

    func setEnabled(_ skill: Skill, _ on: Bool) {
        setEnabled(folder: skill.folderName, on)
        refresh()
    }

    private func setEnabled(folder: String, _ on: Bool) {
        var set = Set(defaults.stringArray(forKey: enabledKey) ?? [])
        if on { set.insert(folder) } else { set.remove(folder) }
        defaults.set(Array(set), forKey: enabledKey)
    }

    func delete(_ skill: Skill) {
        try? FileManager.default.removeItem(at: directory(of: skill))
        setEnabled(folder: skill.folderName, false)
        refresh()
    }

    // MARK: Import depuis Fichiers

    /// Importe des dossiers (ou des fichiers .md) choisis dans l'app Fichiers. Les skills importés sont activés.
    @discardableResult
    func importItems(_ urls: [URL]) -> Int {
        var count = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            count += importItem(url)
        }
        refresh()
        message = count > 0
            ? "\(count) skill(s) importé(s) et activé(s)."
            : "Aucun SKILL.md trouvé dans la sélection."
        return count
    }

    private func importItem(_ url: URL) -> Int {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }

        if !isDir.boolValue {
            guard url.pathExtension.lowercased() == "md",
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return 0 }
            let parsed = SkillParser.parse(text)
            let folder = uniqueFolder(SkillParser.folderSlug(parsed.name ?? url.deletingPathExtension().lastPathComponent))
            let dir = root.appendingPathComponent(folder, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try text.write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            } catch {
                return 0
            }
            setEnabled(folder: folder, true)
            return 1
        }

        var imported = 0
        for dir in Self.findSkillDirs(in: url, depth: 3).prefix(20) {
            let folder = uniqueFolder(SkillParser.folderSlug(dir.lastPathComponent))
            if Self.copyTree(from: dir, to: root.appendingPathComponent(folder, isDirectory: true)) {
                setEnabled(folder: folder, true)
                imported += 1
            }
        }
        return imported
    }

    /// Dossiers qui contiennent un SKILL.md : le dossier lui-même, sinon ses sous-dossiers (jusqu'à `depth` niveaux).
    static func findSkillDirs(in dir: URL, depth: Int) -> [URL] {
        if readMainFile(in: dir) != nil { return [dir] }
        guard depth > 0 else { return [] }
        let subs = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        var out: [URL] = []
        for sub in subs where (try? sub.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            out.append(contentsOf: findSkillDirs(in: sub, depth: depth - 1))
        }
        return out
    }

    /// Copie un dossier de skill avec des limites (200 fichiers, 1 Mo chacun), sans liens symboliques ni fichiers cachés.
    static func copyTree(from src: URL, to dst: URL) -> Bool {
        let fm = FileManager.default
        do { try fm.createDirectory(at: dst, withIntermediateDirectories: true) } catch { return false }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let walker = fm.enumerator(at: src, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return false }

        let base = src.standardizedFileURL.path
        var copied = 0
        for case let item as URL in walker {
            let values = try? item.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true { continue }

            var rel = item.standardizedFileURL.path
            guard rel.hasPrefix(base + "/") else { continue }
            rel = String(rel.dropFirst(base.count + 1))
            let target = dst.appendingPathComponent(rel)

            if values?.isDirectory == true {
                try? fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard values?.isRegularFile == true, (values?.fileSize ?? 0) <= 1_000_000, copied < 200 else { continue }
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try fm.copyItem(at: item, to: target)
                copied += 1
            } catch {
                continue
            }
        }
        return readMainFile(in: dst) != nil
    }

    // MARK: Téléchargement depuis GitHub (uniquement sur demande de l'utilisateur)

    func installFromGitHub(_ input: String) async {
        guard !isWorking else { return }
        guard let ref = GitHubRef.parse(input) else {
            message = "Adresse GitHub non reconnue. Exemple : https://github.com/utilisateur/depot/tree/main/skills/nom-du-skill"
            return
        }
        isWorking = true
        message = nil
        defer { isWorking = false }
        do {
            let files = try await GitHubSkillFetcher.fetch(ref)
            let folder = try installDownloaded(preferredName: ref.skillName, files: files)
            message = "« \(folder) » téléchargé. Il est désactivé : ouvrez-le pour le relire, puis activez-le."
        } catch {
            message = error.localizedDescription
        }
    }

    /// Écrit des fichiers téléchargés dans un nouveau dossier de skill. Le skill reste **désactivé** jusqu'à relecture.
    func installDownloaded(preferredName: String, files: [(path: String, data: Data)]) throws -> String {
        guard files.contains(where: { SkillParser.mainFileNames.contains($0.path) }) else {
            throw SkillInstallError.noSkillFile
        }
        let folder = uniqueFolder(SkillParser.folderSlug(preferredName))
        let dir = root.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let sandbox = ProjectSandbox(root: dir)
        do {
            for file in files {
                // Le bac à sable refuse « .. », les chemins absolus et les liens : un dépôt hostile ne peut pas écrire ailleurs.
                guard let text = String(data: file.data, encoding: .utf8) else { continue }
                try sandbox.write(file.path, content: text)
            }
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        refresh()
        return folder
    }

    // MARK: Utilitaires

    private func uniqueFolder(_ base: String) -> String {
        var name = base
        var n = 2
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) {
            name = "\(base)-\(n)"
            n += 1
        }
        return name
    }

    static func readMainFile(in dir: URL) -> String? {
        for name in SkillParser.mainFileNames {
            if let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) { return text }
        }
        return nil
    }

    // MARK: Skills fournis (courts, pensés pour un petit modèle)

    private func seedIfNeeded() {
        guard !defaults.bool(forKey: seededKey) else { return }
        defaults.set(true, forKey: seededKey)

        var enabled = Set(defaults.stringArray(forKey: enabledKey) ?? [])
        for sample in Self.samples {
            let dir = root.appendingPathComponent(sample.folder, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: dir.path) else { continue }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? sample.text.write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            enabled.insert(sample.folder)
        }
        defaults.set(Array(enabled), forKey: enabledKey)
    }

    static let samples: [(folder: String, text: String)] = [
        ("revue-de-code", """
        ---
        name: revue-de-code
        description: Relire un fichier de code et proposer des corrections ciblées (bugs, sécurité, lisibilité).
        ---
        # Revue de code

        1. Si l'utilisateur n'a pas dit quel fichier relire, demande-le. Sinon lis-le avec read_file.
        2. Relis le code et note au maximum 5 problèmes, du plus grave au moins grave : bugs, sécurité, lisibilité.
        3. Pour chaque problème, donne : le numéro de ligne, ce qui ne va pas, et la correction proposée (un court extrait de code).
        4. Termine par une phrase de bilan.
        5. Ne modifie le fichier (edit_file) que si l'utilisateur le demande.
        """),
        ("readme-projet", """
        ---
        name: readme-projet
        description: Écrire ou mettre à jour le README.md d'un projet à partir de ses fichiers.
        ---
        # README du projet

        1. Utilise list_files, puis read_file sur PROJECT.md et sur les fichiers principaux.
        2. Si un README.md existe déjà, lis-le et garde ce qui est encore juste.
        3. Écris un README court : titre, description en 2 phrases, comment lancer ou utiliser, structure des dossiers.
        4. Enregistre avec write_file (l'utilisateur devra autoriser).
        5. N'invente rien : si une information manque, écris « à compléter ».
        """),
    ]
}

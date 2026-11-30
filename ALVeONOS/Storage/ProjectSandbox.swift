import Foundation

enum SandboxError: LocalizedError {
    case outsideProject(String)
    case notFound(String)
    case isDirectory(String)
    case notText(String)
    case tooLarge(String)
    case notUnique(String, Int)
    case cannotDeleteRoot

    var errorDescription: String? {
        switch self {
        case .outsideProject(let p): return "Chemin refusé (hors du projet) : \(p)"
        case .notFound(let p): return "Introuvable : \(p)"
        case .isDirectory(let p): return "\(p) est un dossier, pas un fichier."
        case .notText(let p): return "\(p) n'est pas un fichier texte UTF-8."
        case .tooLarge(let p): return "\(p) est trop volumineux (> 1 Mo)."
        case .notUnique(let p, let n):
            return n == 0 ? "Texte à remplacer introuvable dans \(p)." : "Le texte à remplacer apparaît \(n) fois dans \(p) : il doit être unique."
        case .cannotDeleteRoot: return "Impossible de supprimer la racine du projet."
        }
    }
}

struct SandboxEntry: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var isDirectory: Bool
    var size: Int64
}

struct SearchHit: Equatable {
    var path: String
    var line: Int
    var text: String
}

/// Toutes les opérations de fichiers de l'agent passent par ici : impossible de sortir du dossier du projet
/// (chemins absolus, `..` et liens symboliques sont refusés).
struct ProjectSandbox {
    let root: URL
    static let maxFileBytes = 1_000_000

    init(root: URL) {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
    }

    // MARK: Résolution des chemins

    func resolve(_ path: String) throws -> URL {
        let cleaned = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("/") || cleaned.hasPrefix("~") || cleaned.contains("\0") {
            throw SandboxError.outsideProject(path)
        }
        let comps = cleaned.split(separator: "/").map(String.init)
        if comps.contains("..") { throw SandboxError.outsideProject(path) }

        var url = root
        for c in comps where c != "." && !c.isEmpty { url.appendPathComponent(c) }

        // Anti-évasion par lien symbolique : on résout l'ancêtre existant le plus profond.
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path) && probe.path != root.path {
            probe.deleteLastPathComponent()
        }
        let real = probe.resolvingSymlinksInPath()
        guard real.path == root.path || real.path.hasPrefix(root.path + "/") else {
            throw SandboxError.outsideProject(path)
        }
        return url
    }

    func relativePath(of url: URL) -> String {
        let p = url.standardizedFileURL.path
        if p == root.path { return "." }
        if p.hasPrefix(root.path + "/") { return String(p.dropFirst(root.path.count + 1)) }
        return url.lastPathComponent
    }

    // MARK: Lecture

    func list(_ path: String = ".") throws -> [SandboxEntry] {
        let url = try resolve(path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { throw SandboxError.notFound(path) }
        guard isDir.boolValue else { throw SandboxError.notFound("\(path) n'est pas un dossier") }

        let items = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [.skipsHiddenFiles])
        return items.map { item -> SandboxEntry in
            let v = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            return SandboxEntry(name: item.lastPathComponent, isDirectory: v?.isDirectory ?? false, size: Int64(v?.fileSize ?? 0))
        }
        .sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    func readText(_ path: String) throws -> String {
        let url = try resolve(path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { throw SandboxError.notFound(path) }
        if isDir.boolValue { throw SandboxError.isDirectory(path) }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > Self.maxFileBytes { throw SandboxError.tooLarge(path) }
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else { throw SandboxError.notText(path) }
        return text
    }

    func exists(_ path: String) -> Bool {
        guard let url = try? resolve(path) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func search(query: String, path: String = ".", limit: Int = 40) throws -> [SearchHit] {
        let base = try resolve(path)
        let needle = query.lowercased()
        guard !needle.isEmpty else { return [] }
        var hits: [SearchHit] = []

        guard let walker = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return [] }

        for case let url as URL in walker {
            if hits.count >= limit { break }
            guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  v.isRegularFile == true, (v.fileSize ?? 0) <= Self.maxFileBytes,
                  let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { continue }

            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if line.lowercased().contains(needle) {
                    hits.append(SearchHit(path: relativePath(of: url), line: i + 1, text: String(line.prefix(160))))
                    if hits.count >= limit { break }
                }
            }
        }
        return hits
    }

    // MARK: Écriture (l'approbation de l'utilisateur est gérée plus haut, dans l'agent)

    func write(_ path: String, content: String) throws {
        let url = try resolve(path)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            throw SandboxError.isDirectory(path)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Remplace `old` par `new`, uniquement si `old` apparaît exactement une fois.
    @discardableResult
    func replace(_ path: String, old: String, new: String) throws -> String {
        let text = try readText(path)
        let count = old.isEmpty ? 0 : text.components(separatedBy: old).count - 1
        guard count == 1 else { throw SandboxError.notUnique(path, count) }
        let updated = text.replacingOccurrences(of: old, with: new)
        try write(path, content: updated)
        return updated
    }

    func makeDirectory(_ path: String) throws {
        let url = try resolve(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func delete(_ path: String) throws {
        let url = try resolve(path)
        if url.standardizedFileURL.path == root.path { throw SandboxError.cannotDeleteRoot }
        guard FileManager.default.fileExists(atPath: url.path) else { throw SandboxError.notFound(path) }
        try FileManager.default.removeItem(at: url)
    }
}

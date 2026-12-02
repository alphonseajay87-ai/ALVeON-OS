import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Adresse GitHub

/// Adresse d'un dossier de skill sur GitHub.
/// Formes acceptées : `https://github.com/o/r`, `.../tree/<branche>/<dossier>`, `.../blob/<branche>/<dossier>/SKILL.md`, `o/r`.
/// (Une branche dont le nom contient « / » n'est pas gérée.)
struct GitHubRef: Equatable {
    var owner: String
    var repo: String
    var ref: String?
    /// Dossier dans le dépôt ("" = racine).
    var path: String

    var skillName: String {
        path.split(separator: "/").last.map(String.init) ?? repo
    }

    static func parse(_ input: String) -> GitHubRef? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        let lower = s.lowercased()
        let hadScheme = lower.hasPrefix("https://") || lower.hasPrefix("http://")
        if lower.hasPrefix("https://") { s = String(s.dropFirst(8)) } else if lower.hasPrefix("http://") { s = String(s.dropFirst(7)) }
        if s.lowercased().hasPrefix("www.") { s = String(s.dropFirst(4)) }
        if s.lowercased().hasPrefix("github.com/") {
            s = String(s.dropFirst("github.com/".count))
        } else if hadScheme {
            return nil   // autre site que GitHub
        }
        if let cut = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = String(s[..<cut]) }

        let parts = s.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }

        let owner = parts[0]
        var repo = parts[1]
        if repo.hasSuffix(".git") { repo = String(repo.dropLast(4)) }
        guard isValidName(owner), isValidName(repo) else { return nil }

        var ref: String?
        var path = ""
        if parts.count >= 4, parts[2] == "tree" || parts[2] == "blob" {
            ref = parts[3]
            var rest = Array(parts.dropFirst(4))
            if parts[2] == "blob", let last = rest.last, last.lowercased().hasSuffix(".md") { rest.removeLast() }
            path = rest.joined(separator: "/")
        } else if parts.count > 2 {
            return nil
        }
        guard !path.contains("..") else { return nil }
        return GitHubRef(owner: owner, repo: repo, ref: ref, path: path)
    }

    private static func isValidName(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }
    }
}

// MARK: - Erreurs

enum SkillInstallError: LocalizedError {
    case noSkillFile
    case notFound
    case rateLimited
    case http(Int)
    case notAFolder
    case tooBig

    var errorDescription: String? {
        switch self {
        case .noSkillFile:
            return "Pas de fichier SKILL.md à la racine de ce dossier. Donnez l'adresse du dossier d'un skill, par exemple …/tree/main/skills/nom-du-skill."
        case .notFound: return "Dossier introuvable sur GitHub (dépôt privé, branche ou chemin incorrect ?)."
        case .rateLimited: return "GitHub limite les requêtes sans compte. Réessayez dans une heure."
        case .http(let code): return "Erreur GitHub (code \(code))."
        case .notAFolder: return "Cette adresse pointe vers un fichier, pas vers un dossier de skill."
        case .tooBig: return "Ce skill est trop volumineux (limite : 60 fichiers, 2 Mo)."
        }
    }
}

// MARK: - Téléchargement

/// Seule fonction réseau de l'app : télécharge les fichiers texte d'un dossier GitHub public.
/// Elle n'est appelée que lorsque l'utilisateur colle une adresse et appuie sur « Télécharger ». Aucune donnée de l'app n'est envoyée.
enum GitHubSkillFetcher {
    typealias HTTPGet = (URL) async throws -> (Data, Int)

    static let maxFiles = 60
    static let maxFileBytes = 300_000
    static let maxTotalBytes = 2_000_000
    static let maxDepth = 4

    private final class Collector {
        var files: [(path: String, data: Data)] = []
        var total = 0
    }

    private struct Entry {
        var name: String
        var path: String
        var type: String
        var size: Int
        var downloadURL: String?
    }

    static func fetch(_ ref: GitHubRef, get: HTTPGet = GitHubSkillFetcher.liveGet) async throws -> [(path: String, data: Data)] {
        let collector = Collector()
        try await walk(ref, dir: ref.path, depth: 0, get: get, collector: collector)
        guard collector.files.contains(where: { SkillParser.mainFileNames.contains($0.path) }) else {
            throw SkillInstallError.noSkillFile
        }
        return collector.files
    }

    private static func walk(_ ref: GitHubRef, dir: String, depth: Int, get: HTTPGet, collector: Collector) async throws {
        let entries = try await list(ref, dir: dir, get: get)
        for entry in entries {
            if entry.name.hasPrefix(".") { continue }

            if entry.type == "dir" {
                guard depth < maxDepth else { continue }
                try await walk(ref, dir: entry.path, depth: depth + 1, get: get, collector: collector)
            } else if entry.type == "file" {
                guard entry.size <= maxFileBytes, let raw = entry.downloadURL, let url = URL(string: raw) else { continue }
                guard collector.files.count < maxFiles, collector.total + entry.size <= maxTotalBytes else {
                    throw SkillInstallError.tooBig
                }
                let (data, status) = try await get(url)
                guard status == 200 else { throw SkillInstallError.http(status) }
                collector.total += data.count
                collector.files.append((path: relativePath(entry.path, base: ref.path), data: data))
            }
        }
    }

    static func relativePath(_ path: String, base: String) -> String {
        if base.isEmpty { return path }
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
    }

    private static func list(_ ref: GitHubRef, dir: String, get: HTTPGet) async throws -> [Entry] {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "api.github.com"
        comps.path = "/repos/\(ref.owner)/\(ref.repo)/contents" + (dir.isEmpty ? "" : "/" + dir)
        if let r = ref.ref { comps.queryItems = [URLQueryItem(name: "ref", value: r)] }
        guard let url = comps.url else { throw SkillInstallError.notFound }

        let (data, status) = try await get(url)
        switch status {
        case 200: break
        case 404: throw SkillInstallError.notFound
        case 403, 429: throw SkillInstallError.rateLimited
        default: throw SkillInstallError.http(status)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw SkillInstallError.http(status) }
        guard let array = json as? [[String: Any]] else { throw SkillInstallError.notAFolder }

        return array.compactMap { d -> Entry? in
            guard let name = d["name"] as? String, let path = d["path"] as? String, let type = d["type"] as? String else { return nil }
            return Entry(name: name, path: path, type: type, size: (d["size"] as? Int) ?? 0, downloadURL: d["download_url"] as? String)
        }
    }

    static let liveGet: HTTPGet = { url in
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ALVeON-OS", forHTTPHeaderField: "User-Agent")
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, Int), Error>) in
            URLSession.shared.dataTask(with: request) { data, response, error in
                if let error {
                    cont.resume(throwing: error)
                    return
                }
                cont.resume(returning: (data ?? Data(), (response as? HTTPURLResponse)?.statusCode ?? 0))
            }.resume()
        }
    }
}

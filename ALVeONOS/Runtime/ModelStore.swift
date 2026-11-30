import Foundation

struct ModelRecord: Identifiable, Hashable {
    var id: String { fileName }
    var fileName: String
    var displayName: String
    var sizeBytes: Int64
    var architecture: String?
    var contextTrain: Int?

    var url: URL { AppPaths.models.appendingPathComponent(fileName) }
    var sizeText: String { ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) }
}

enum ModelImportError: LocalizedError {
    case notEnoughSpace(needed: Int64, available: Int64)
    case copyFailed(String)

    var errorDescription: String? {
        switch self {
        case .notEnoughSpace(let needed, let available):
            let f = { (v: Int64) in ByteCountFormatter.string(fromByteCount: v, countStyle: .file) }
            return "Espace insuffisant : \(f(needed)) nécessaires, \(f(available)) disponibles."
        case .copyFailed(let why): return "Copie impossible : \(why)"
        }
    }
}

/// Gère les modèles GGUF stockés sur l'iPhone : import via Fichiers, validation, liste, suppression.
@MainActor
final class ModelStore: ObservableObject {
    @Published private(set) var models: [ModelRecord] = []
    @Published var importProgress: Double?
    @Published var message: String?
    @Published var activeFileName: String? {
        didSet { UserDefaults.standard.set(activeFileName, forKey: "alveon.activeModel") }
    }

    init() {
        AppPaths.prepare()
        activeFileName = UserDefaults.standard.string(forKey: "alveon.activeModel")
        refresh()
    }

    var activeModel: ModelRecord? { models.first { $0.fileName == activeFileName } }

    /// Relit le dossier Models (prend aussi en compte les fichiers déposés à la main via l'app Fichiers).
    func refresh() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: AppPaths.models, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var found: [ModelRecord] = []
        for url in urls where url.pathExtension.lowercased() == "gguf" {
            guard let meta = try? GGUFReader.read(url: url) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
            found.append(ModelRecord(
                fileName: url.lastPathComponent,
                displayName: meta.name ?? url.deletingPathExtension().lastPathComponent,
                sizeBytes: size,
                architecture: meta.architecture,
                contextTrain: meta.contextLength
            ))
        }
        models = found.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        if let active = activeFileName, !models.contains(where: { $0.fileName == active }) {
            activeFileName = nil
        }
    }

    /// Importe un .gguf choisi dans le sélecteur de fichiers : validation, puis copie par blocs (jamais en entier en RAM).
    func importModel(from source: URL) async {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        message = nil
        importProgress = 0

        do {
            let meta = try GGUFReader.read(url: source)
            let size = (try source.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0

            let free = (try? AppPaths.documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage ?? 0
            if free > 0 && free < size + 200_000_000 {
                throw ModelImportError.notEnoughSpace(needed: size, available: free)
            }

            let dest = uniqueDestination(for: source.lastPathComponent)
            try await Self.copyInChunks(from: source, to: dest, total: size) { [weak self] p in
                Task { @MainActor in self?.importProgress = p }
            }

            refresh()
            let imported = dest.lastPathComponent
            if activeFileName == nil { activeFileName = imported }

            let ram = Int64(ProcessInfo.processInfo.physicalMemory)
            if size > Int64(Double(ram) * 0.5) {
                message = "Modèle importé (\(meta.architecture ?? "?")), mais gros pour cet appareil : risque de fermeture par iOS. Testez-le dans Benchmark."
            } else {
                message = "Modèle importé et validé (\(meta.architecture ?? "?"))."
            }
        } catch {
            message = error.localizedDescription
        }
        importProgress = nil
    }

    func delete(_ model: ModelRecord) {
        try? FileManager.default.removeItem(at: model.url)
        if activeFileName == model.fileName { activeFileName = nil }
        refresh()
    }

    private func uniqueDestination(for name: String) -> URL {
        var dest = AppPaths.models.appendingPathComponent(name)
        var n = 1
        let base = dest.deletingPathExtension().lastPathComponent
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = AppPaths.models.appendingPathComponent("\(base)-\(n).gguf")
            n += 1
        }
        return dest
    }

    nonisolated private static func copyInChunks(
        from src: URL, to dst: URL, total: Int64, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            FileManager.default.createFile(atPath: dst.path, contents: nil)
            let reader = try FileHandle(forReadingFrom: src)
            let writer = try FileHandle(forWritingTo: dst)
            defer { try? reader.close(); try? writer.close() }

            var copied: Int64 = 0
            var lastReport = Date.distantPast
            do {
                while true {
                    let chunk: Data? = try autoreleasepool { try reader.read(upToCount: 8 * 1024 * 1024) }
                    guard let chunk, !chunk.isEmpty else { break }
                    try writer.write(contentsOf: chunk)
                    copied += Int64(chunk.count)
                    if Date().timeIntervalSince(lastReport) > 0.2 {
                        lastReport = Date()
                        if total > 0 { progress(Double(copied) / Double(total)) }
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: dst)
                throw ModelImportError.copyFailed(error.localizedDescription)
            }
            progress(1)
        }.value
    }
}

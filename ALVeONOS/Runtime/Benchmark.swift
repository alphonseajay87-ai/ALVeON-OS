import Foundation
import os

enum Diagnostics {
    /// Mémoire réellement comptée par iOS pour l'app (celle qui déclenche la fermeture en cas de dépassement).
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// Mémoire encore disponible avant que iOS ferme l'app.
    static func availableMemoryMB() -> Double {
        Double(os_proc_available_memory()) / 1_048_576
    }

    static func thermalText() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "tiède"
        case .serious: return "chaud"
        case .critical: return "critique"
        @unknown default: return "?"
        }
    }
}

/// Prompt fixe (~250 tokens) : mêmes conditions pour tous les modèles.
enum BenchmarkPrompt {
    static let text: String = {
        let snippet = """
        func fibonacci(_ n: Int) -> Int {
            if n < 2 { return n }
            return fibonacci(n - 1) + fibonacci(n - 2)
        }
        """
        return "Voici du code Swift :\n" + Array(repeating: snippet, count: 6).joined(separator: "\n\n")
            + "\n\nRéécris cette fonction de façon itérative et explique brièvement."
    }()
}

struct BenchmarkResult: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var modelName: String
    var sizeMB: Double
    var contextSize: Int
    var loadSeconds: Double
    var promptTokens: Int
    var promptTPS: Double
    var generatedTokens: Int
    var generationTPS: Double
    var footprintMB: Double
    var availableMB: Double
    var thermal: String
    var success: Bool
    var error: String?
}

/// Mesure, sur l'appareil, le temps de chargement, la vitesse (prompt et génération) et la mémoire de chaque modèle.
@MainActor
final class BenchmarkRunner: ObservableObject {
    @Published private(set) var results: [BenchmarkResult] = []
    @Published private(set) var status: String?
    @Published private(set) var isRunning = false

    private var task: Task<Void, Never>?

    init() { load() }

    func run(models: [ModelRecord], contexts: [Int] = [2048, 4096]) {
        guard !isRunning else { return }
        isRunning = true
        task = Task { [weak self] in
            guard let self else { return }
            for model in models {
                for ctx in contexts {
                    if Task.isCancelled { break }
                    self.status = "\(model.displayName) — contexte \(ctx)…"
                    let r = await Self.measure(model: model, contextSize: ctx)
                    self.results.insert(r, at: 0)
                    self.save()
                    try? await Task.sleep(nanoseconds: 1_500_000_000) // laisse l'appareil refroidir un peu
                }
            }
            self.status = nil
            self.isRunning = false
        }
    }

    func cancel() {
        task?.cancel()
        status = "Annulation…"
    }

    func clear() {
        results = []
        save()
    }

    nonisolated private static func measure(model: ModelRecord, contextSize: Int) async -> BenchmarkResult {
        var result = BenchmarkResult(
            modelName: model.displayName, sizeMB: Double(model.sizeBytes) / 1_048_576,
            contextSize: contextSize, loadSeconds: 0, promptTokens: 0, promptTPS: 0,
            generatedTokens: 0, generationTPS: 0, footprintMB: 0, availableMB: 0,
            thermal: Diagnostics.thermalText(), success: false, error: nil
        )

        let engine = EngineFactory.make()
        var config = EngineConfig()
        config.contextSize = contextSize

        do {
            let t0 = Date()
            try await engine.load(modelURL: model.url, config: config)
            result.loadSeconds = Date().timeIntervalSince(t0)

            var params = GenerationParams()
            params.temperature = 0
            params.maxTokens = 64

            let messages = [ChatMessage(role: .user, content: BenchmarkPrompt.text)]
            var stats = GenerationStats()
            for try await event in engine.generate(messages: messages, params: params) {
                if case .finished(let s) = event { stats = s }
            }

            result.promptTokens = stats.promptTokens
            result.promptTPS = stats.promptTokensPerSecond
            result.generatedTokens = stats.generatedTokens
            result.generationTPS = stats.generationTokensPerSecond
            result.footprintMB = Diagnostics.footprintMB()
            result.availableMB = Diagnostics.availableMemoryMB()
            result.thermal = Diagnostics.thermalText()
            result.success = true
        } catch {
            result.error = error.localizedDescription
        }

        await engine.unload()
        return result
    }

    private func load() {
        guard let data = try? Data(contentsOf: AppPaths.benchmarks),
              let decoded = try? JSONDecoder().decode([BenchmarkResult].self, from: data) else { return }
        results = decoded
    }

    private func save() {
        AppPaths.prepare()
        if let data = try? JSONEncoder().encode(results) {
            try? data.write(to: AppPaths.benchmarks, options: .atomic)
        }
    }
}

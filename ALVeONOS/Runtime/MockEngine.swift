import Foundation

/// Moteur factice : sert aux tests et à l'interface sur simulateur, ou si llama.xcframework est absent.
/// Il simule aussi un appel d'outil pour tester la boucle d'agent sans modèle.
final class MockEngine: InferenceEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var loaded = false
    private var storedInfo: LoadedModelInfo?
    private var ctxSize = 4096

    var info: LoadedModelInfo? { lock.lock(); defer { lock.unlock() }; return storedInfo }
    var isLoaded: Bool { lock.lock(); defer { lock.unlock() }; return loaded }
    var contextSize: Int { lock.lock(); defer { lock.unlock() }; return ctxSize }

    func load(modelURL: URL, config: EngineConfig) async throws {
        lock.lock()
        loaded = true
        ctxSize = config.contextSize
        storedInfo = LoadedModelInfo(name: modelURL.deletingPathExtension().lastPathComponent,
                                     path: modelURL.path, contextTrain: 32768, sizeBytes: 0)
        lock.unlock()
    }

    func unload() async {
        lock.lock(); loaded = false; storedInfo = nil; lock.unlock()
    }

    func tokenCount(_ text: String) -> Int { max(1, text.utf8.count / 3) }

    func generate(messages: [ChatMessage], params: GenerationParams) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let reply = Self.script(for: messages)
                let started = Date()
                var count = 0
                for word in reply.split(separator: " ", omittingEmptySubsequences: false) {
                    if Task.isCancelled { break }
                    continuation.yield(.text(String(word) + " "))
                    count += 1
                    try? await Task.sleep(nanoseconds: 8_000_000)
                }
                var stats = GenerationStats()
                stats.generatedTokens = count
                stats.generationSeconds = Date().timeIntervalSince(started)
                continuation.yield(.finished(stats))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func script(for messages: [ChatMessage]) -> String {
        guard let last = messages.last else { return "Bonjour." }
        if last.content.contains("<tool_response>") || last.role == .tool {
            return "Terminé. J'ai bien reçu le résultat de l'outil."
        }
        let q = last.content.lowercased()
        if q.contains("fichiers") || q.contains("files") {
            return "Je regarde le projet.\n<tool_call>\n{\"name\": \"list_files\", \"arguments\": {\"path\": \".\"}}\n</tool_call>"
        }
        if q.contains("crée") || q.contains("cree") || q.contains("create") {
            return "Je crée le fichier.\n<tool_call>\n{\"name\": \"write_file\", \"arguments\": {\"path\": \"hello.txt\", \"content\": \"Bonjour depuis ALVéON OS\"}}\n</tool_call>"
        }
        return "Moteur factice : aucun vrai modèle n'est chargé. Importez un fichier GGUF dans l'onglet Modèles."
    }
}

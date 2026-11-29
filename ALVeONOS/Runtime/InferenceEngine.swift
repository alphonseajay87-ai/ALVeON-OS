import Foundation

// MARK: - Types partagés

enum ChatRole: String, Codable {
    case system, user, assistant, tool
}

struct ChatMessage: Codable, Identifiable, Equatable {
    var id = UUID()
    var role: ChatRole
    var content: String
    var date = Date()
    /// Renseigné pour les messages `tool` : nom de l'outil exécuté (affichage).
    var toolName: String?
    var isError: Bool = false

    init(role: ChatRole, content: String, toolName: String? = nil, isError: Bool = false) {
        self.role = role
        self.content = content
        self.toolName = toolName
        self.isError = isError
    }
}

struct GenerationParams {
    var temperature: Float = 0.3
    var topP: Float = 0.9
    var topK: Int32 = 40
    var minP: Float = 0.05
    var repeatPenalty: Float = 1.1
    var maxTokens: Int = 1024
    var seed: UInt32 = 0xFFFF_FFFF
    /// Séquences d'arrêt. Le texte de la séquence est inclus dans la sortie, puis la génération s'arrête.
    var stop: [String] = []
}

struct EngineConfig: Codable, Equatable {
    var contextSize: Int = 4096
    var batchSize: Int = 512
    var threads: Int = 4
    /// 0 = CPU uniquement, 99 = tout sur GPU Metal (ignoré sur simulateur).
    var gpuLayers: Int = 99
    /// Qwen3 : ajoute /no_think pour couper le raisonnement long (plus rapide sur téléphone).
    var disableThinking: Bool = true
}

struct LoadedModelInfo: Equatable {
    var name: String
    var path: String
    var contextTrain: Int
    var sizeBytes: Int64
}

struct GenerationStats {
    var promptTokens = 0
    var reusedTokens = 0
    var generatedTokens = 0
    var promptSeconds = 0.0
    var generationSeconds = 0.0

    var promptTokensPerSecond: Double {
        promptSeconds > 0 ? Double(max(promptTokens - reusedTokens, 0)) / promptSeconds : 0
    }
    var generationTokensPerSecond: Double {
        generationSeconds > 0 ? Double(generatedTokens) / generationSeconds : 0
    }
}

enum EngineError: LocalizedError {
    case notLoaded
    case loadFailed(String)
    case contextFailed
    case tokenizeFailed
    case decodeFailed(Int32)
    case contextOverflow(needed: Int, available: Int)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notLoaded: return "Aucun modèle n'est chargé."
        case .loadFailed(let why): return "Impossible de charger le modèle : \(why)"
        case .contextFailed: return "Impossible de créer le contexte (mémoire insuffisante ? essayez un contexte plus petit)."
        case .tokenizeFailed: return "Échec de la tokenisation."
        case .decodeFailed(let code): return "Échec du décodage (code \(code))."
        case .contextOverflow(let needed, let available):
            return "Contexte dépassé : \(needed) tokens nécessaires, \(available) disponibles."
        case .cancelled: return "Génération annulée."
        }
    }
}

/// Événement de flux : du texte, puis les statistiques à la fin.
enum GenerationEvent {
    case text(String)
    case finished(GenerationStats)
}

// MARK: - Protocole du runtime (indépendant du modèle)

/// Tout moteur d'inférence (llama.cpp, MLX plus tard, moteur factice pour les tests) implémente ce protocole.
/// Le reste de l'app (agent, UI, benchmark) ne dépend que de lui.
protocol InferenceEngine: AnyObject, Sendable {
    var info: LoadedModelInfo? { get }
    var isLoaded: Bool { get }

    func load(modelURL: URL, config: EngineConfig) async throws
    func unload() async

    /// Génère la suite de la conversation. Le moteur applique le gabarit de chat du modèle.
    func generate(messages: [ChatMessage], params: GenerationParams) -> AsyncThrowingStream<GenerationEvent, Error>

    /// Nombre de tokens d'un texte (estimation si le moteur ne sait pas compter).
    func tokenCount(_ text: String) -> Int

    /// Taille de contexte réellement utilisée.
    var contextSize: Int { get }
}

enum EngineFactory {
    static func make() -> InferenceEngine {
        #if canImport(llama)
        return LlamaEngine()
        #else
        return MockEngine()
        #endif
    }
}

/// Jeton d'annulation thread-safe.
final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return flag
    }
    func cancel() {
        lock.lock(); flag = true; lock.unlock()
    }
}

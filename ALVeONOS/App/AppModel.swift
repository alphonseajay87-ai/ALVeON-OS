import Foundation
import SwiftUI

/// État global : moteur d'inférence, chargement du modèle, réglages, agents par projet.
@MainActor
final class AppModel: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading(String)
        case ready(String)
        case failed(String)
    }

    let engine: InferenceEngine = EngineFactory.make()

    @Published private(set) var loadState: LoadState = .idle
    @Published var config: EngineConfig {
        didSet { Self.save(config, key: Self.configKey) }
    }
    @Published var temperature: Double {
        didSet { UserDefaults.standard.set(temperature, forKey: "alveon.temperature") }
    }
    @Published var maxTokens: Int {
        didSet { UserDefaults.standard.set(maxTokens, forKey: "alveon.maxTokens") }
    }

    private static let configKey = "alveon.engineConfig"
    private static let loadingFlagKey = "alveon.loadInProgress"
    private var runners: [String: AgentRunner] = [:]

    /// Vrai si le dernier chargement de modèle n'a pas abouti (iOS a fermé l'app faute de mémoire).
    let previousLoadCrashed: Bool

    init() {
        let defaults = UserDefaults.standard
        config = Self.load(key: Self.configKey) ?? EngineConfig()
        temperature = defaults.object(forKey: "alveon.temperature") as? Double ?? 0.3
        maxTokens = defaults.object(forKey: "alveon.maxTokens") as? Int ?? 1024
        previousLoadCrashed = defaults.bool(forKey: Self.loadingFlagKey)
        if previousLoadCrashed { defaults.set(false, forKey: Self.loadingFlagKey) }
    }

    var isReady: Bool { if case .ready = loadState { return true } else { return false } }

    // MARK: Modèle

    func loadModel(_ record: ModelRecord) async {
        guard !runners.values.contains(where: { $0.isRunning }) else { return }
        loadState = .loading(record.displayName)
        UserDefaults.standard.set(true, forKey: Self.loadingFlagKey)   // levé seulement si le chargement se termine
        do {
            try await engine.load(modelURL: record.url, config: config)
            loadState = .ready(record.displayName)
        } catch {
            loadState = .failed(error.localizedDescription)
        }
        UserDefaults.standard.set(false, forKey: Self.loadingFlagKey)
    }

    func unloadModel() async {
        await engine.unload()
        loadState = .idle
    }

    // MARK: Agents

    func runner(for project: Project, memory: MemoryStore, projects: ProjectStore, skills: SkillStore) -> AgentRunner {
        let runner: AgentRunner
        if let existing = runners[project.name] {
            runner = existing
        } else {
            runner = AgentRunner(project: project, engine: engine, memory: memory, projectStore: projects, skills: skills)
            runners[project.name] = runner
        }
        runner.params.temperature = Float(temperature)
        runner.params.maxTokens = maxTokens
        return runner
    }

    func forgetRunner(for project: Project) {
        runners[project.name] = nil
    }

    // MARK: Persistance de la configuration

    private static func save(_ config: EngineConfig, key: String) {
        if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data, forKey: key) }
    }

    private static func load(key: String) -> EngineConfig? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(EngineConfig.self, from: data)
    }
}

import Foundation

/// Boucle d'agent pour un projet : prompt → génération → appel d'outil (avec accord si nécessaire) → résultat → …
@MainActor
final class AgentRunner: ObservableObject {
    @Published private(set) var conversation: Conversation
    @Published private(set) var streamingText = ""
    @Published private(set) var isRunning = false
    @Published private(set) var lastStats: GenerationStats?
    @Published var pendingApproval: ApprovalRequest?
    @Published var errorText: String?

    var params = GenerationParams()
    let maxSteps = 8

    private let engine: InferenceEngine
    private let memory: MemoryStore
    private let projectStore: ProjectStore
    private let skills: SkillStore
    private let project: Project
    private let executor: ToolExecutor
    private var approvalContinuation: CheckedContinuation<Bool, Never>?
    private var task: Task<Void, Never>?

    init(project: Project, engine: InferenceEngine, memory: MemoryStore, projectStore: ProjectStore, skills: SkillStore) {
        self.skills = skills
        self.project = project
        self.engine = engine
        self.memory = memory
        self.projectStore = projectStore
        self.conversation = ChatStore.load(project: project.name)
        self.executor = ToolExecutor(sandbox: project.sandbox, memory: memory, projectName: project.name, skills: skills)
        self.executor.onPlanUpdate = { [weak self] steps in
            self?.conversation.plan = steps
        }
    }

    var projectName: String { project.name }

    // MARK: Commandes

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning else { return }
        guard engine.isLoaded else {
            errorText = "Aucun modèle chargé. Importez un modèle GGUF dans l'onglet Modèles."
            return
        }
        task = Task { await self.loop(userText: trimmed) }
    }

    func stop() {
        task?.cancel()
        resolveApproval(false)
    }

    func resolveApproval(_ approved: Bool) {
        pendingApproval = nil
        approvalContinuation?.resume(returning: approved)
        approvalContinuation = nil
    }

    func clearConversation() {
        guard !isRunning else { return }
        conversation = Conversation()
        persist()
    }

    // MARK: Boucle

    private func loop(userText: String) async {
        isRunning = true
        errorText = nil
        conversation.messages.append(ChatMessage(role: .user, content: userText))
        persist()
        defer {
            streamingText = ""
            isRunning = false
            persist()
        }

        // « /nom-du-skill demande » : le skill est ajouté au prompt système pour ce tour (uniquement s'il est activé).
        let forced = skills.matchSlash(userText)
        var steps = 0
        var budgetScale = 1.0
        var overflowRetries = 0

        while steps < maxSteps && !Task.isCancelled {
            let messages = buildPrompt(query: userText, forced: forced, budgetScale: budgetScale)
            var p = params
            p.stop = ["</tool_call>"]

            var full = ""
            do {
                for try await event in engine.generate(messages: messages, params: p) {
                    switch event {
                    case .text(let t):
                        full += t
                        streamingText = full
                    case .finished(let stats):
                        lastStats = stats
                    }
                }
            } catch EngineError.contextOverflow where overflowRetries < 2 {
                overflowRetries += 1
                budgetScale *= 0.6
                continue
            } catch EngineError.cancelled {
                break
            } catch {
                errorText = error.localizedDescription
                break
            }
            streamingText = ""
            steps += 1

            let parsed = ToolCallParser.parse(full)
            let trimmedFull = full.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedFull.isEmpty {
                // Arrêt demandé avant le moindre texte : rien à afficher. Sinon, le modèle n'a rien produit.
                if !Task.isCancelled {
                    errorText = "Le modèle a renvoyé une réponse vide. Réessayez ou reformulez."
                }
                break
            }
            conversation.messages.append(ChatMessage(role: .assistant, content: trimmedFull))
            persist()

            // Arrêt demandé : on garde le texte déjà produit mais on n'exécute aucun outil.
            if Task.isCancelled { break }

            guard let call = parsed.calls.first else { break }   // pas d'outil : la réponse est finale

            let result = await execute(call)
            conversation.messages.append(
                ChatMessage(role: .tool, content: result.output, toolName: call.summary, isError: result.isError))
            persist()
        }

        if steps >= maxSteps && errorText == nil {
            errorText = "Limite de \(maxSteps) étapes atteinte. Dites « continue » pour poursuivre."
        }
    }

    private func execute(_ call: ToolCall) async -> ToolResult {
        if let request = executor.approvalRequest(for: call) {
            let approved = await requestApproval(request)
            if !approved {
                return ToolResult(output: "L'utilisateur a refusé cette action. Propose une alternative ou demande ce qu'il souhaite.", isError: true)
            }
        }
        return executor.run(call)
    }

    private func requestApproval(_ request: ApprovalRequest) async -> Bool {
        if Task.isCancelled { return false }
        pendingApproval = request
        return await withCheckedContinuation { cont in
            approvalContinuation = cont
        }
    }

    private func buildPrompt(query: String, forced: Skill?, budgetScale: Double) -> [ChatMessage] {
        let topLevel = ((try? project.sandbox.list(".")) ?? []).map { $0.isDirectory ? "\($0.name)/" : $0.name }
        let systemText = AgentPrompt.system(
            projectName: project.name,
            projectContext: projectStore.contextText(for: project),
            topLevelFiles: topLevel,
            memories: memory.search(query: query, project: project.name, limit: 5),
            plan: conversation.plan,
            skills: skills.enabledSkills,
            activeSkill: forced.map { (name: $0.name, text: skills.instructions($0)) })

        let reserve = params.maxTokens + 64
        let budget = Int(Double(max(512, engine.contextSize - reserve)) * budgetScale)
        return ContextBudget.trim(
            system: ChatMessage(role: .system, content: systemText),
            history: conversation.messages,
            maxTokens: budget,
            estimate: { max(1, $0.utf8.count / 3) })
    }

    private func persist() {
        ChatStore.save(conversation, project: project.name)
    }
}

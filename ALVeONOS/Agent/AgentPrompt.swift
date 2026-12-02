import Foundation

enum AgentPrompt {
    /// Prompt système compact (les petits modèles se perdent dans les prompts longs).
    static func system(
        projectName: String,
        projectContext: String,
        topLevelFiles: [String],
        memories: [MemoryItem],
        plan: [PlanStep],
        skills: [Skill] = [],
        activeSkill: (name: String, text: String)? = nil,
        now: Date = Date()
    ) -> String {
        let tools = ToolCatalog.all.map { "- \($0.signature) : \($0.description)" }.joined(separator: "\n")

        var s = """
        Tu es ALVéON, un agent de code et assistant personnel. Tu fonctionnes 100 % hors-ligne sur l'iPhone de l'utilisateur, sans internet.
        Réponds dans la langue de l'utilisateur, de façon concise et précise.

        # Outils
        Pour agir sur le projet, réponds avec UN SEUL bloc, puis arrête-toi et attends le résultat :
        <tool_call>
        {"name": "nom_de_l_outil", "arguments": {"parametre": "valeur"}}
        </tool_call>
        Le résultat arrive ensuite dans <tool_response>. N'invente jamais un résultat d'outil.
        Outils :
        \(tools)

        # Règles
        - Lis un fichier (read_file) avant de le modifier. Pour un petit changement, utilise edit_file.
        - Les modifications et suppressions demandent l'accord de l'utilisateur : fais-les quand même, le système demandera.
        - Pour une tâche de 3 étapes ou plus, commence par update_plan, puis mets-le à jour en avançant.
        - Enregistre avec memory_save uniquement les faits durables que l'utilisateur partage ou demande de retenir.
        - Si tu n'as pas besoin d'outil, réponds directement sans bloc <tool_call>.
        - Tu ne peux pas accéder à internet ni exécuter de code : dis-le si on te le demande.

        # Contexte
        Date : \(Self.dateFormatter.string(from: now))
        Projet courant : \(projectName)
        """

        if !topLevelFiles.isEmpty {
            s += "\nFichiers à la racine : " + topLevelFiles.prefix(40).joined(separator: ", ")
        }
        let ctx = projectContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ctx.isEmpty {
            s += "\n\n# Contexte du projet (PROJECT.md)\n\(ctx)"
        }
        if !memories.isEmpty {
            s += "\n\n# Souvenirs pertinents\n" + memories.map { "- [\($0.id)] \($0.text)" }.joined(separator: "\n")
        }
        if !skills.isEmpty {
            s += "\n\n# Skills installés\nUn skill est un mode d'emploi. Si la demande correspond à l'un d'eux, appelle d'abord use_skill(name), puis suis ses instructions.\n"
                + skills.prefix(20).map { "- \($0.name) : \($0.description)" }.joined(separator: "\n")
        }
        if let active = activeSkill {
            s += "\n\n# Skill actif : \(active.name)\nL'utilisateur a demandé ce skill. Suis ces instructions :\n\(active.text)"
        }
        if !plan.isEmpty {
            s += "\n\n# Plan en cours\n" + plan.map { "- [\($0.status.rawValue)] \($0.title)" }.joined(separator: "\n")
        }
        return s
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .full
        return f
    }()
}

/// Découpe l'historique pour qu'il tienne dans la fenêtre de contexte du modèle.
enum ContextBudget {
    /// Garde le système et les messages les plus récents ; l'historique conservé commence par un message utilisateur.
    static func trim(
        system: ChatMessage,
        history: [ChatMessage],
        maxTokens: Int,
        estimate: (String) -> Int
    ) -> [ChatMessage] {
        let systemCost = estimate(system.content) + 8
        var budget = maxTokens - systemCost
        var kept: [ChatMessage] = []

        for message in history.reversed() {
            let cost = estimate(message.content) + 8
            if cost > budget {
                // Le message le plus récent est toujours conservé (tronqué si nécessaire).
                if kept.isEmpty {
                    var cut = message
                    let allowedChars = max(200, budget * 3)
                    cut.content = String(message.content.prefix(allowedChars)) + "\n[… tronqué]"
                    kept.append(cut)
                }
                break
            }
            budget -= cost
            kept.append(message)
        }

        var ordered = Array(kept.reversed())
        // Un historique ne doit pas commencer par une réponse d'assistant ou d'outil orpheline.
        while let first = ordered.first, first.role != .user, ordered.count > 1 {
            ordered.removeFirst()
        }
        return [system] + ordered
    }
}
